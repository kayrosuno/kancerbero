import Foundation

/// Standalone checks for the DNS wire parser. Compile alongside
/// `Sources/KancerberoFilter/DNSMessage.swift` (no test target is required):
///
///     xcrun swiftc -parse-as-library \
///       Sources/KancerberoFilter/DNSMessage.swift \
///       Tests/KancerberoTests/DNSMessageTests.swift \
///       -o "$TMPDIR/kancerbero-dns-tests"
///     "$TMPDIR/kancerbero-dns-tests"
@main
enum DNSMessageTests {
    static func main() {
        testQuery()
        testResponseA()
        testCompressedAnswers()
        testRecordTypes()
        testNXDomain()
        testMalformedPackets()
        testServFail()
        testMatching()
        testTCPFramer()
        testCanonicalNames()
        print("DNSMessageTests: all checks passed")
    }

    // MARK: - Builders

    private static func u16(_ value: UInt16) -> [UInt8] {
        [UInt8(value >> 8), UInt8(value & 0xFF)]
    }

    private static func u32(_ value: UInt32) -> [UInt8] {
        [UInt8((value >> 24) & 0xFF),
         UInt8((value >> 16) & 0xFF),
         UInt8((value >> 8) & 0xFF),
         UInt8(value & 0xFF)]
    }

    private static func nameBytes(_ name: String) -> [UInt8] {
        var bytes: [UInt8] = []
        for label in name.split(separator: ".") {
            let encoded = Array(label.utf8)
            bytes.append(UInt8(encoded.count))
            bytes.append(contentsOf: encoded)
        }
        bytes.append(0)
        return bytes
    }

    private static func header(id: UInt16 = 0x1234,
                               flags: UInt16,
                               questions: UInt16,
                               answers: UInt16,
                               authority: UInt16 = 0,
                               additional: UInt16 = 0) -> [UInt8] {
        u16(id) + u16(flags) + u16(questions) + u16(answers)
            + u16(authority) + u16(additional)
    }

    private static func packet(_ parts: [UInt8]...) -> Data {
        Data(parts.flatMap { $0 })
    }

    private static func answer(name: [UInt8],
                               type: UInt16,
                               ttl: UInt32 = 300,
                               rdata: [UInt8]) -> [UInt8] {
        name + u16(type) + u16(1) + u32(ttl) + u16(UInt16(rdata.count)) + rdata
    }

    // MARK: - Tests

    private static func testQuery() {
        let data = packet(header(flags: 0x0100, questions: 1, answers: 0),
                          nameBytes("example.com"),
                          u16(1), u16(1))
        let message = try! DNSMessageParser.parse(data)
        precondition(message.id == 0x1234)
        precondition(!message.isResponse)
        precondition(message.questions.count == 1)
        precondition(message.questions[0].name == "example.com")
        precondition(message.questions[0].type == 1)
        precondition(message.questions[0].dnsClass == 1)
        precondition(message.answers.isEmpty)
    }

    private static func testResponseA() {
        let data = packet(header(flags: 0x8180, questions: 1, answers: 1),
                          nameBytes("example.com"),
                          u16(1), u16(1),
                          answer(name: [0xC0, 0x0C],
                                 type: 1,
                                 rdata: [93, 184, 216, 34]))
        let message = try! DNSMessageParser.parse(data)
        precondition(message.isResponse)
        precondition(message.rcode == 0)
        precondition(message.answers.count == 1)
        precondition(message.answers[0].data == .a("93.184.216.34"))
        precondition(message.answers[0].ttl == 300)
    }

    private static func testCompressedAnswers() {
        let cnameTarget = nameBytes("www.example.com")
        let aaaa: [UInt8] = [0x20, 0x01, 0x0D, 0xB8,
                             0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]
        let data = packet(header(flags: 0x8180, questions: 1, answers: 2),
                          nameBytes("example.com"),
                          u16(1), u16(1),
                          answer(name: [0xC0, 0x0C], type: 5, rdata: cnameTarget),
                          answer(name: [0xC0, 0x0C], type: 28, rdata: aaaa))
        let message = try! DNSMessageParser.parse(data)
        precondition(message.answers.count == 2)
        precondition(message.answers[0].data == .name("www.example.com"))
        precondition(message.answers[1].data == .aaaa("2001:db8::1"))
    }

    private static func testRecordTypes() {
        let ptr = packet(header(flags: 0x8180, questions: 1, answers: 1),
                         nameBytes("1.0.0.127.in-addr.arpa"),
                         u16(12), u16(1),
                         answer(name: [0xC0, 0x0C],
                                type: 12,
                                rdata: nameBytes("localhost")))
        let ptrMessage = try! DNSMessageParser.parse(ptr)
        precondition(ptrMessage.answers[0].data == .name("localhost"))

        let ns = packet(header(flags: 0x8180, questions: 1, answers: 1),
                        nameBytes("example.com"), u16(2), u16(1),
                        answer(name: [0xC0, 0x0C],
                               type: 2,
                               rdata: nameBytes("ns1.example.com")))
        let nsMessage = try! DNSMessageParser.parse(ns)
        precondition(nsMessage.answers[0].data == .name("ns1.example.com"))

        let srvData = u16(10) + u16(5) + u16(443) + nameBytes("sip.example.com")
        let srv = packet(header(flags: 0x8180, questions: 1, answers: 1),
                         nameBytes("_sip._tcp.example.com"), u16(33), u16(1),
                         answer(name: [0xC0, 0x0C], type: 33, rdata: srvData))
        let srvMessage = try! DNSMessageParser.parse(srv)
        precondition(srvMessage.answers[0].data
            == .srv(priority: 10, weight: 5, port: 443, target: "sip.example.com"))

        let txtData: [UInt8] = [6] + Array("v=spf1".utf8) + [4] + Array("-all".utf8)
        let txt = packet(header(flags: 0x8180, questions: 1, answers: 1),
                         nameBytes("example.com"), u16(16), u16(1),
                         answer(name: [0xC0, 0x0C], type: 16, rdata: txtData))
        let txtMessage = try! DNSMessageParser.parse(txt)
        precondition(txtMessage.answers[0].data == .txt(["v=spf1", "-all"]))
        precondition(txtMessage.answers[0].data.displayValue == "v=spf1 -all")
    }

    private static func testNXDomain() {
        let data = packet(header(flags: 0x8183, questions: 1, answers: 0),
                          nameBytes("missing.example.com"), u16(1), u16(1))
        let message = try! DNSMessageParser.parse(data)
        precondition(message.rcode == 3)
        precondition(message.answers.isEmpty)
    }

    private static func testMalformedPackets() {
        expectError(.truncated, packet([0, 1, 2]), "short header")

        expectError(.tooManyRecords,
                    packet(header(flags: 0x0100, questions: 9, answers: 0)),
                    "too many questions")

        expectError(.badLabel,
                    packet(header(flags: 0x0100, questions: 1, answers: 0),
                           [0x40], u16(1), u16(1)),
                    "reserved label type")

        let selfPointer = packet(header(flags: 0x0100, questions: 1, answers: 0),
                                 [0xC0, 0x0C], u16(1), u16(1))
        expectError(.pointerLoop, selfPointer, "self pointer")

        let loop = packet(header(flags: 0x0100, questions: 1, answers: 0),
                          [0xC0, 0x0E, 0xC0, 0x0C], u16(1), u16(1))
        expectError(.pointerLoop, loop, "pointer loop")

        let badPointer = packet(header(flags: 0x0100, questions: 1, answers: 0),
                                [0xC0, 0xFF], u16(1), u16(1))
        expectError(.badPointer, badPointer, "pointer out of range")

        var longName: [UInt8] = []
        for _ in 0..<5 {
            longName.append(63)
            longName.append(contentsOf: [UInt8](repeating: 0x61, count: 63))
        }
        longName.append(0)
        expectError(.nameTooLong,
                    packet(header(flags: 0x0100, questions: 1, answers: 0),
                           longName, u16(1), u16(1)),
                    "name over 255 bytes")

        let badRData = packet(header(flags: 0x8180, questions: 1, answers: 1),
                              nameBytes("example.com"), u16(1), u16(1),
                              [0xC0, 0x0C], u16(1), u16(1), u32(60),
                              u16(100), [1, 2, 3, 4])
        expectError(.truncated, badRData, "rdlength past the buffer")

        let nonUTF8 = packet(header(flags: 0x0100, questions: 1, answers: 0),
                             [2, 0xFF, 0xFE, 0], u16(1), u16(1))
        let message = try! DNSMessageParser.parse(nonUTF8)
        precondition(message.questions[0].name.contains("\u{FFFD}"))
    }

    private static func testServFail() {
        let query = packet(header(id: 0xBEEF, flags: 0x0100, questions: 1, answers: 0),
                           nameBytes("example.com"), u16(28), u16(1))
        let reply = try! DNSMessageParser.makeServFail(forQuery: query)
        let message = try! DNSMessageParser.parse(reply)
        precondition(message.id == 0xBEEF)
        precondition(message.isResponse)
        precondition(message.rcode == 2)
        precondition(message.questions.count == 1)
        precondition(message.questions[0].name == "example.com")
        precondition(message.questions[0].type == 28)
        precondition(message.answers.isEmpty)
    }

    private static func testMatching() {
        let queryData = packet(header(id: 7, flags: 0x0100, questions: 1, answers: 0),
                               nameBytes("Example.COM"), u16(1), u16(1))
        let responseData = packet(header(id: 7, flags: 0x8180, questions: 1, answers: 1),
                                  nameBytes("example.com"), u16(1), u16(1),
                                  answer(name: [0xC0, 0x0C], type: 1,
                                         rdata: [1, 2, 3, 4]))
        let query = try! DNSMessageParser.parse(queryData)
        let response = try! DNSMessageParser.parse(responseData)
        precondition(DNSMessageParser.matches(response: response, query: query))

        let otherID = try! DNSMessageParser.parse(
            packet(header(id: 8, flags: 0x8180, questions: 1, answers: 0),
                   nameBytes("example.com"), u16(1), u16(1)))
        precondition(!DNSMessageParser.matches(response: otherID, query: query))

        let otherType = try! DNSMessageParser.parse(
            packet(header(id: 7, flags: 0x8180, questions: 1, answers: 0),
                   nameBytes("example.com"), u16(28), u16(1)))
        precondition(!DNSMessageParser.matches(response: otherType, query: query))

        let notResponse = try! DNSMessageParser.parse(
            packet(header(id: 7, flags: 0x0100, questions: 1, answers: 0),
                   nameBytes("example.com"), u16(1), u16(1)))
        precondition(!DNSMessageParser.matches(response: notResponse, query: query))
    }

    private static func testTCPFramer() {
        let first = Data([0x00, 0x05]) + Data("hello".utf8)
        let second = Data([0x00, 0x03]) + Data("abc".utf8)

        var framer = DNSTCPFramer()
        var frames = try! framer.append(first.prefix(2))
        precondition(frames.isEmpty)
        frames = try! framer.append(first.dropFirst(2) + second)
        precondition(frames.count == 2)
        precondition(String(data: frames[0], encoding: .utf8) == "hello")
        precondition(String(data: frames[1], encoding: .utf8) == "abc")
        precondition(framer.buffer.isEmpty)

        var empty = DNSTCPFramer()
        expectFramerError(.emptyFrame, { _ = try empty.append(Data([0, 0])) },
                          "zero-length frame")

        var small = DNSTCPFramer()
        small.maxBufferLength = 4
        expectFramerError(.messageTooLarge,
                          { _ = try small.append(Data([0, 1, 2, 3, 4])) },
                          "buffer overflow")

        do {
            _ = try DNSMessageParser.tcpFrame(Data(count: 65_536))
            preconditionFailure("expected messageTooLarge")
        } catch let error as DNSMessageError {
            precondition(error == .messageTooLarge)
        } catch {
            preconditionFailure("unexpected error: \(error)")
        }
    }

    private static func testCanonicalNames() {
        precondition(DNSMessageParser.canonicalName("Example.COM.") == "example.com")
        precondition(DNSMessageParser.canonicalName(" . ") == "")
        precondition(DNSMessageParser.canonicalName("a..b") == "a..b")
    }

    // MARK: - Assertions

    private static func expectError(_ expected: DNSMessageError,
                                    _ data: Data,
                                    _ label: String) {
        do {
            _ = try DNSMessageParser.parse(data)
            preconditionFailure("\(label): expected \(expected)")
        } catch let error as DNSMessageError {
            precondition(error == expected, "\(label): expected \(expected), got \(error)")
        } catch {
            preconditionFailure("\(label): unexpected error \(error)")
        }
    }

    private static func expectFramerError(_ expected: DNSMessageError,
                                          _ body: () throws -> Void,
                                          _ label: String) {
        do {
            try body()
            preconditionFailure("\(label): expected \(expected)")
        } catch let error as DNSMessageError {
            precondition(error == expected, "\(label): expected \(expected), got \(error)")
        } catch {
            preconditionFailure("\(label): unexpected error \(error)")
        }
    }
}
