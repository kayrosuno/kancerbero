import Foundation
import Darwin

/// Bounds and limits for the DNS wire parser. The extension runs as root and
/// parses untrusted network data, so every limit here is enforced before any
/// memory access or allocation that depends on attacker-controlled values.
struct DNSLimits: Sendable, Equatable {
    var maxMessageLength = 65_535
    var maxQuestions = 8
    var maxAnswers = 32
    var maxNameLength = 255
    var maxLabelLength = 63
    var maxPointerJumps = 64
    var maxTXTStrings = 16
    var maxTXTStringLength = 255

    static let `default` = DNSLimits()
}

enum DNSMessageError: Error, Equatable {
    case truncated
    case tooManyRecords
    case badLabel
    case nameTooLong
    case pointerLoop
    case badPointer
    case badRecordData
    case messageTooLarge
    case emptyFrame
}

struct DNSQuestion: Equatable, Sendable {
    /// Canonical name without the trailing dot; the root is "".
    var name: String
    var type: UInt16
    var dnsClass: UInt16
}

enum DNSRData: Equatable, Sendable {
    case a(String)
    case aaaa(String)
    case name(String)
    case srv(priority: UInt16, weight: UInt16, port: UInt16, target: String)
    case txt([String])
    case raw(type: UInt16, length: Int)

    /// Value shown in the DNS table; nil for record types we do not decode.
    var displayValue: String? {
        switch self {
        case .a(let value), .aaaa(let value):
            return value
        case .name(let value):
            return value.isEmpty ? "." : value
        case .srv(_, _, let port, let target):
            let host = target.isEmpty ? "." : target
            return "\(host):\(port)"
        case .txt(let strings):
            return strings.isEmpty ? nil : strings.joined(separator: " ")
        case .raw:
            return nil
        }
    }
}

struct DNSResourceRecord: Equatable, Sendable {
    var name: String
    var type: UInt16
    var dnsClass: UInt16
    var ttl: UInt32
    var data: DNSRData
}

struct DNSMessage: Equatable, Sendable {
    var id: UInt16
    var flags: UInt16
    var questions: [DNSQuestion]
    var answers: [DNSResourceRecord]

    var isResponse: Bool { flags & 0x8000 != 0 }
    var opcode: UInt8 { UInt8((flags >> 11) & 0x0F) }
    var rcode: UInt8 { UInt8(flags & 0x0F) }
    var isTruncated: Bool { flags & 0x0200 != 0 }
    var isRecursionDesired: Bool { flags & 0x0100 != 0 }

    var canonicalQuestion: String {
        DNSMessageParser.canonicalName(questions.first?.name ?? "")
    }
}

enum DNSMessageParser {
    // MARK: - Parsing

    static func parse(_ data: Data,
                      limits: DNSLimits = .default) throws -> DNSMessage {
        guard data.count <= limits.maxMessageLength else {
            throw DNSMessageError.messageTooLarge
        }
        let bytes = [UInt8](data)
        guard bytes.count >= 12 else { throw DNSMessageError.truncated }

        let id = readUInt16(bytes, 0)
        let flags = readUInt16(bytes, 2)
        let questionCount = Int(readUInt16(bytes, 4))
        let answerCount = Int(readUInt16(bytes, 6))

        guard questionCount <= limits.maxQuestions,
              answerCount <= limits.maxAnswers else {
            throw DNSMessageError.tooManyRecords
        }

        var offset = 12
        var questions: [DNSQuestion] = []
        questions.reserveCapacity(questionCount)
        for _ in 0..<questionCount {
            let (name, next) = try readName(bytes,
                                            at: offset,
                                            limits: limits)
            offset = next
            guard offset + 4 <= bytes.count else {
                throw DNSMessageError.truncated
            }
            let type = readUInt16(bytes, offset)
            let dnsClass = readUInt16(bytes, offset + 2)
            offset += 4
            questions.append(DNSQuestion(name: name,
                                         type: type,
                                         dnsClass: dnsClass))
        }

        var answers: [DNSResourceRecord] = []
        answers.reserveCapacity(answerCount)
        for _ in 0..<answerCount {
            let (name, next) = try readName(bytes,
                                            at: offset,
                                            limits: limits)
            offset = next
            guard offset + 10 <= bytes.count else {
                throw DNSMessageError.truncated
            }
            let type = readUInt16(bytes, offset)
            let dnsClass = readUInt16(bytes, offset + 2)
            let ttl = readUInt32(bytes, offset + 4)
            let rdataLength = Int(readUInt16(bytes, offset + 8))
            offset += 10
            let rdataStart = offset
            guard rdataStart + rdataLength <= bytes.count else {
                throw DNSMessageError.truncated
            }
            let data = try readRData(bytes,
                                     type: type,
                                     start: rdataStart,
                                     length: rdataLength,
                                     limits: limits)
            offset = rdataStart + rdataLength
            answers.append(DNSResourceRecord(name: name,
                                             type: type,
                                             dnsClass: dnsClass,
                                             ttl: ttl,
                                             data: data))
        }

        return DNSMessage(id: id,
                          flags: flags,
                          questions: questions,
                          answers: answers)
    }

    private static func readRData(_ bytes: [UInt8],
                                  type: UInt16,
                                  start: Int,
                                  length: Int,
                                  limits: DNSLimits) throws -> DNSRData {
        let end = start + length
        switch type {
        case 1: // A
            guard length == 4 else { throw DNSMessageError.badRecordData }
            return .a("\(bytes[start]).\(bytes[start + 1]).\(bytes[start + 2]).\(bytes[start + 3])")

        case 28: // AAAA
            guard length == 16 else { throw DNSMessageError.badRecordData }
            return .aaaa(ipv6String(Array(bytes[start..<end])))

        case 2, 5, 12: // NS, CNAME, PTR
            let (name, next) = try readName(bytes, at: start, limits: limits)
            guard next <= end else { throw DNSMessageError.badRecordData }
            return .name(name)

        case 33: // SRV
            guard length >= 7 else { throw DNSMessageError.badRecordData }
            let priority = readUInt16(bytes, start)
            let weight = readUInt16(bytes, start + 2)
            let port = readUInt16(bytes, start + 4)
            let (target, next) = try readName(bytes,
                                              at: start + 6,
                                              limits: limits)
            guard next <= end else { throw DNSMessageError.badRecordData }
            return .srv(priority: priority,
                        weight: weight,
                        port: port,
                        target: target)

        case 16: // TXT
            var offset = start
            var strings: [String] = []
            while offset < end {
                guard strings.count < limits.maxTXTStrings else {
                    throw DNSMessageError.tooManyRecords
                }
                let length = Int(bytes[offset])
                offset += 1
                guard offset + length <= end else {
                    throw DNSMessageError.badRecordData
                }
                guard length <= limits.maxTXTStringLength else {
                    throw DNSMessageError.badRecordData
                }
                let text = String(decoding: bytes[offset..<offset + length],
                                  as: UTF8.self)
                strings.append(text)
                offset += length
            }
            return .txt(strings)

        default:
            return .raw(type: type, length: length)
        }
    }

    /// Reads a possibly compressed name. Returns the canonical name and the
    /// offset immediately after the name at its original position.
    private static func readName(_ bytes: [UInt8],
                                 at start: Int,
                                 limits: DNSLimits) throws -> (String, Int) {
        guard start >= 0 else { throw DNSMessageError.badPointer }
        var offset = start
        var nextOffset: Int?
        var labels: [String] = []
        var expandedBytes = 0
        var jumps = 0
        var visited: Set<Int> = []

        while true {
            guard offset < bytes.count else { throw DNSMessageError.truncated }
            let lengthByte = bytes[offset]

            if lengthByte == 0 {
                if nextOffset == nil { nextOffset = offset + 1 }
                break
            }

            if lengthByte & 0xC0 == 0xC0 {
                guard offset + 1 < bytes.count else {
                    throw DNSMessageError.truncated
                }
                let pointer = (Int(lengthByte & 0x3F) << 8) | Int(bytes[offset + 1])
                if nextOffset == nil { nextOffset = offset + 2 }
                guard pointer < bytes.count else {
                    throw DNSMessageError.badPointer
                }
                jumps += 1
                guard jumps <= limits.maxPointerJumps,
                      visited.insert(pointer).inserted else {
                    throw DNSMessageError.pointerLoop
                }
                offset = pointer
                continue
            }

            guard lengthByte & 0xC0 == 0 else {
                throw DNSMessageError.badLabel
            }
            let labelLength = Int(lengthByte)
            guard labelLength > 0,
                  labelLength <= limits.maxLabelLength else {
                throw DNSMessageError.badLabel
            }
            guard offset + 1 + labelLength <= bytes.count else {
                throw DNSMessageError.truncated
            }
            expandedBytes += labelLength + 1
            guard expandedBytes <= limits.maxNameLength else {
                throw DNSMessageError.nameTooLong
            }
            labels.append(String(decoding: bytes[offset + 1..<offset + 1 + labelLength],
                                 as: UTF8.self))
            offset += 1 + labelLength
        }

        guard let nextOffset else { throw DNSMessageError.truncated }
        return (labels.joined(separator: "."), nextOffset)
    }

    // MARK: - Helpers

    /// Lowercase, no trailing dot, whitespace trimmed. Used for matching and
    /// for the table's search.
    static func canonicalName(_ name: String) -> String {
        var value = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        while value.hasSuffix(".") { value.removeLast() }
        return value
    }

    /// True when a response can be paired with the given query. The first
    /// question identifies the transaction; the ID guards against late or
    /// unrelated responses.
    static func matches(response: DNSMessage, query: DNSMessage) -> Bool {
        guard response.isResponse, query.id == response.id,
              let queryQuestion = query.questions.first,
              let responseQuestion = response.questions.first else {
            return false
        }
        return canonicalName(queryQuestion.name) == canonicalName(responseQuestion.name)
            && queryQuestion.type == responseQuestion.type
            && queryQuestion.dnsClass == responseQuestion.dnsClass
    }

    /// Builds a SERVFAIL response that preserves the transaction id and the
    /// question section. Not used by 0.3; kept for a future failure policy.
    static func makeServFail(forQuery data: Data,
                             limits: DNSLimits = .default) throws -> Data {
        let query = try parse(data, limits: limits)
        guard !query.isResponse else { throw DNSMessageError.badRecordData }

        var response = Data()
        appendUInt16(query.id, to: &response)
        let flags: UInt16 = 0x8000 | (query.flags & 0x0100) | 2 // QR | RD | SERVFAIL
        appendUInt16(flags, to: &response)
        appendUInt16(UInt16(query.questions.count), to: &response)
        appendUInt16(0, to: &response) // ANCOUNT
        appendUInt16(0, to: &response) // NSCOUNT
        appendUInt16(0, to: &response) // ARCOUNT
        for question in query.questions {
            response.append(try encodeName(question.name, limits: limits))
            appendUInt16(question.type, to: &response)
            appendUInt16(question.dnsClass, to: &response)
        }
        return response
    }

    /// Wraps a DNS message in the two-byte length prefix used by DNS over TCP.
    static func tcpFrame(_ message: Data) throws -> Data {
        guard message.count <= 65_535 else {
            throw DNSMessageError.messageTooLarge
        }
        var frame = Data()
        appendUInt16(UInt16(message.count), to: &frame)
        frame.append(message)
        return frame
    }

    private static func encodeName(_ name: String,
                                   limits: DNSLimits) throws -> Data {
        let canonical = canonicalName(name)
        var result = Data()
        if canonical.isEmpty {
            result.append(0)
            return result
        }
        var total = 1
        for label in canonical.split(separator: ".", omittingEmptySubsequences: false) {
            let bytes = Array(label.utf8)
            guard !bytes.isEmpty,
                  bytes.count <= limits.maxLabelLength else {
                throw DNSMessageError.badLabel
            }
            total += 1 + bytes.count
            guard total <= limits.maxNameLength else {
                throw DNSMessageError.nameTooLong
            }
            result.append(UInt8(bytes.count))
            result.append(contentsOf: bytes)
        }
        result.append(0)
        return result
    }

    private static func readUInt16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
    }

    private static func readUInt32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }

    private static func appendUInt16(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(value >> 8))
        data.append(UInt8(value & 0xFF))
    }

    /// RFC 5952 formatting: lowercase, no leading zeros, the first longest
    /// run of two or more zero groups compressed.
    private static func ipv6String(_ bytes: [UInt8]) -> String {
        precondition(bytes.count == 16)
        var groups: [UInt16] = []
        groups.reserveCapacity(8)
        var index = 0
        while index < 16 {
            groups.append((UInt16(bytes[index]) << 8) | UInt16(bytes[index + 1]))
            index += 2
        }

        var bestStart = -1
        var bestLength = 0
        var runStart = -1
        var runLength = 0
        for (position, group) in groups.enumerated() {
            if group == 0 {
                if runStart < 0 { runStart = position }
                runLength += 1
                if runLength > bestLength {
                    bestStart = runStart
                    bestLength = runLength
                }
            } else {
                runStart = -1
                runLength = 0
            }
        }

        let hex = groups.map { String($0, radix: 16) }

        if bestLength < 2 {
            return hex.joined(separator: ":")
        }
        let before = hex[..<bestStart].joined(separator: ":")
        let after = hex[(bestStart + bestLength)...].joined(separator: ":")
        if before.isEmpty && after.isEmpty { return "::" }
        if before.isEmpty { return "::\(after)" }
        if after.isEmpty { return "\(before)::" }
        return "\(before)::\(after)"
    }
}

/// Reassembles DNS-over-TCP messages from a byte stream with two-byte
/// big-endian length prefixes.
struct DNSTCPFramer {
    private(set) var buffer = Data()
    var maxBufferLength = 128 * 1024

    mutating func reset() {
        buffer.removeAll(keepingCapacity: false)
    }

    mutating func append(_ data: Data) throws -> [Data] {
        guard buffer.count + data.count <= maxBufferLength else {
            throw DNSMessageError.messageTooLarge
        }
        buffer.append(data)

        var frames: [Data] = []
        while buffer.count >= 2 {
            let start = buffer.startIndex
            let length = (Int(buffer[start]) << 8) | Int(buffer[start + 1])
            guard length > 0 else { throw DNSMessageError.emptyFrame }
            let total = 2 + length
            guard buffer.count >= total else { break }
            let bodyStart = buffer.index(start, offsetBy: 2)
            let bodyEnd = buffer.index(bodyStart, offsetBy: length)
            frames.append(Data(buffer[bodyStart..<bodyEnd]))
            buffer.removeSubrange(start..<bodyEnd)
        }
        return frames
    }
}
