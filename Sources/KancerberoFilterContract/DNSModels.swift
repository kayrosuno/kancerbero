import Foundation

/// A DNS query observed by the DNS proxy extension, optionally updated with
/// the answer. All fields are Foundation-only so the app and the extension can
/// share the type over XPC.
public enum DNSQueryStatus: String, Codable, Sendable {
    case pending
    case answered
    case failed
    case unanswered
}

public struct DNSQueryRecord: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID
    /// Canonical query name without the trailing dot.
    public var name: String
    /// Record type label ("A", "AAAA", "HTTPS", …).
    public var type: String
    public var typeCode: UInt16
    /// "udp" or "tcp".
    public var transport: String
    public var resolver: FilterEndpoint?
    public var pid: Int32
    public var processName: String
    public var executablePath: String
    public var startedAt: Date
    public var answeredAt: Date?
    public var latencyMilliseconds: Int?
    public var rcode: Int?
    public var answers: [String]
    public var status: DNSQueryStatus

    public init(id: UUID = UUID(),
                name: String,
                type: String,
                typeCode: UInt16,
                transport: String,
                resolver: FilterEndpoint? = nil,
                pid: Int32 = -1,
                processName: String = "Unknown",
                executablePath: String = "",
                startedAt: Date = Date(),
                answeredAt: Date? = nil,
                latencyMilliseconds: Int? = nil,
                rcode: Int? = nil,
                answers: [String] = [],
                status: DNSQueryStatus = .pending) {
        self.id = id
        self.name = name
        self.type = type
        self.typeCode = typeCode
        self.transport = transport
        self.resolver = resolver
        self.pid = pid
        self.processName = processName
        self.executablePath = executablePath
        self.startedAt = startedAt
        self.answeredAt = answeredAt
        self.latencyMilliseconds = latencyMilliseconds
        self.rcode = rcode
        self.answers = answers
        self.status = status
    }

    // MARK: - Presentation helpers

    public var normalizedName: String {
        var value = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while value.hasSuffix(".") { value.removeLast() }
        return value.isEmpty ? "." : value
    }

    public var isFailure: Bool {
        status == .failed || status == .unanswered || (rcode ?? 0) != 0
    }

    public var answerSummary: String {
        guard let first = answers.first else { return "—" }
        return answers.count > 1 ? "\(first) +\(answers.count - 1)" : first
    }

    public var answerHelp: String {
        answers.isEmpty ? "No answer" : answers.joined(separator: ", ")
    }

    public var latencyText: String {
        if let latencyMilliseconds { return "\(latencyMilliseconds) ms" }
        switch status {
        case .pending: return "pending"
        case .unanswered: return "timeout"
        case .failed: return "failed"
        case .answered: return "—"
        }
    }

    public var rcodeText: String {
        guard let rcode else { return "—" }
        return DNSRecordType.rcodeLabel(for: rcode)
    }

    public var transportLabel: String { transport.uppercased() }
}

public enum DNSRecordType {
    /// Human-readable label for a DNS record type code.
    public static func label(for code: UInt16) -> String {
        switch code {
        case 1: return "A"
        case 2: return "NS"
        case 5: return "CNAME"
        case 6: return "SOA"
        case 12: return "PTR"
        case 15: return "MX"
        case 16: return "TXT"
        case 28: return "AAAA"
        case 33: return "SRV"
        case 35: return "NAPTR"
        case 43: return "DS"
        case 46: return "RRSIG"
        case 47: return "NSEC"
        case 48: return "DNSKEY"
        case 64: return "SVCB"
        case 65: return "HTTPS"
        case 99: return "SPF"
        case 252: return "AXFR"
        case 255: return "ANY"
        default: return "TYPE\(code)"
        }
    }

    /// Human-readable label for a DNS response code.
    public static func rcodeLabel(for code: Int) -> String {
        switch code {
        case 0: return "NOERROR"
        case 1: return "FORMERR"
        case 2: return "SERVFAIL"
        case 3: return "NXDOMAIN"
        case 4: return "NOTIMP"
        case 5: return "REFUSED"
        case 6: return "YXDOMAIN"
        case 7: return "YXRRSET"
        case 8: return "NXRRSET"
        case 9: return "NOTAUTH"
        case 10: return "NOTZONE"
        default: return "RCODE \(code)"
        }
    }
}
