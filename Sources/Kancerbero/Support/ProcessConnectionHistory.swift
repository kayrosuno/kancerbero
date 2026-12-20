import Foundation
import KancerberoCore
import KancerberoFilterContract

struct ProcessConnectionEndpoint: Hashable, Sendable {
    var address: String
    var port: UInt16

    var display: String {
        guard port > 0 else { return address.isEmpty ? "—" : address }
        if address.contains(":"), !address.hasPrefix("[") {
            return "[\(address)]:\(port)"
        }
        return "\(address):\(port)"
    }

    fileprivate var normalizedKey: String {
        let host = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(host):\(port)"
    }
}

enum ProcessConnectionHistorySource: Sendable {
    case filter
    case networkStatistics
}

struct ProcessConnectionHistoryEntry: Identifiable, Equatable, Sendable {
    let id: String
    let pid: Int32
    let processPath: String
    let processName: String
    let local: ProcessConnectionEndpoint?
    let remote: ProcessConnectionEndpoint?
    let transport: String
    let startedAt: Date
    /// Nil while the connection is still open.
    let endedAt: Date?
    let bytesReceived: UInt64
    let bytesSent: UInt64
    /// Filter verdict for entries observed by the extension; nil for entries
    /// reconstructed from NetworkStatistics.
    let outcome: FilterFlowState?
    let source: ProcessConnectionHistorySource

    init(flow: FlowRecord) {
        self.id = "filter-\(flow.id.uuidString)"
        self.pid = flow.pid
        self.processPath = flow.executablePath
        self.processName = flow.processName
        self.local = flow.local.map {
            ProcessConnectionEndpoint(address: $0.address, port: $0.port)
        }
        self.remote = flow.remote.map {
            ProcessConnectionEndpoint(address: $0.address, port: $0.port)
        }
        self.transport = ProcessConnectionHistory.normalizedTransport(flow.transport)
        self.startedAt = flow.startedAt
        self.endedAt = flow.endedAt
        self.bytesReceived = flow.bytesIn
        self.bytesSent = flow.bytesOut
        self.outcome = flow.state
        self.source = .filter
    }

    init(source item: KBNStatSource,
         startedAt: Date,
         endedAt: Date?,
         processPath: String) {
        let suffix = endedAt.map { String(Int($0.timeIntervalSince1970 * 1_000)) } ?? "open"
        self.id = "nstat-\(item.id)-\(suffix)"
        self.pid = item.pid
        self.processPath = processPath
        self.processName = item.processName
        self.local = ProcessConnectionEndpoint(address: item.local.address,
                                               port: item.local.port)
        self.remote = ProcessConnectionEndpoint(address: item.remote.address,
                                                port: item.remote.port)
        self.transport = ProcessConnectionHistory.normalizedTransport(item.provider)
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.bytesReceived = item.counters.rxBytes
        self.bytesSent = item.counters.txBytes
        self.outcome = nil
        self.source = .networkStatistics
    }

    var isOpen: Bool { endedAt == nil }

    var stateLabel: String {
        if let outcome {
            return outcome.rawValue.capitalized
        }
        if endedAt == nil {
            return String(localized: "Active", comment: "Connection history state for open NetworkStatistics entries")
        }
        return String(localized: "Closed", comment: "Connection history state for NetworkStatistics entries")
    }

    fileprivate var dedupKey: String {
        let localKey = local?.normalizedKey ?? "—"
        let remoteKey = remote?.normalizedKey ?? "—"
        return "\(pid)|\(localKey)|\(remoteKey)|\(transport)"
    }
}

struct ProcessConnectionHistoryGroup: Identifiable, Equatable, Sendable {
    let id: String
    let pid: Int32
    let name: String
    let path: String
    let entries: [ProcessConnectionHistoryEntry]
    let lastActivityAt: Date
    let hasOpenConnection: Bool
    let totalBytesReceived: UInt64
    let totalBytesSent: UInt64

    var connectionCount: Int { entries.count }
}

enum ProcessConnectionHistory {
    static let maxEntriesPerProcess = 200
    static let maxTotalEntries = 2_000
    /// NetworkStatistics disappearance is polled, so its end time can lag the
    /// filter's exact timestamp by a few seconds.
    private static let overlapTolerance: TimeInterval = 5

    static func normalizedTransport(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("tcp") { return "TCP" }
        if lower.contains("udp") { return "UDP" }
        if lower.contains("unix") { return "UNIX" }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "—" : trimmed.uppercased()
    }

    /// Combines open and closed flows from the filter extension with the
    /// connections observed by AppModel, removing duplicates and sorting open
    /// connections first, then the most recent closed ones. Pass `pid: nil` to
    /// merge every process in the session.
    static func entries(filterHistory: [FlowRecord],
                        filterFlows: [FlowRecord],
                        networkSources: [KBNStatSource],
                        networkHistory: [ProcessConnectionHistoryEntry],
                        pid: Int32?,
                        processPath: String,
                        networkStartDate: (KBNStatSource) -> Date,
                        networkPath: ((KBNStatSource) -> String)? = nil) -> [ProcessConnectionHistoryEntry] {
        let closedFilter = filterHistory.filter {
            matches($0, pid: pid, processPath: processPath)
        }.map(ProcessConnectionHistoryEntry.init(flow:))

        let openFilter = filterFlows.filter {
            matches($0, pid: pid, processPath: processPath)
        }.map(ProcessConnectionHistoryEntry.init(flow:))

        let openNetwork = networkSources.filter { source in
            guard source.pid > 0, isConnectionInProgress(source) else { return false }
            if let pid { return source.pid == pid }
            return true
        }.map { item in
            ProcessConnectionHistoryEntry(
                source: item,
                startedAt: networkStartDate(item),
                endedAt: nil,
                processPath: networkPath?(item) ?? processPath)
        }

        let closedNetwork = networkHistory.filter { entry in
            guard entry.source == .networkStatistics else { return false }
            if let pid { return entry.pid == pid }
            return true
        }

        var kept: [ProcessConnectionHistoryEntry] = []
        var keptByKey: [String: [ProcessConnectionHistoryEntry]] = [:]
        var seenIDs = Set<String>()
        for candidate in closedFilter + openFilter + openNetwork + closedNetwork {
            guard seenIDs.insert(candidate.id).inserted else { continue }
            let key = candidate.dedupKey
            if keptByKey[key, default: []].contains(where: { overlaps($0, candidate) }) {
                continue
            }
            keptByKey[key, default: []].append(candidate)
            kept.append(candidate)
        }

        return kept.sorted {
            if $0.isOpen != $1.isOpen { return $0.isOpen }
            if $0.isOpen { return $0.startedAt > $1.startedAt }
            let leftEnd = $0.endedAt ?? .distantPast
            let rightEnd = $1.endedAt ?? .distantPast
            if leftEnd != rightEnd { return leftEnd > rightEnd }
            return $0.startedAt > $1.startedAt
        }
    }

    private static func matches(_ flow: FlowRecord,
                                pid: Int32?,
                                processPath: String) -> Bool {
        if let pid, flow.pid != pid { return false }
        if !processPath.isEmpty, !flow.executablePath.isEmpty {
            return flow.executablePath == processPath
        }
        return true
    }

    /// Groups merged entries by process identity so exited processes remain
    /// listed. Process paths distinguish PID reuse; name is the fallback when
    /// the executable path was never resolved.
    static func groups(from entries: [ProcessConnectionHistoryEntry]) -> [ProcessConnectionHistoryGroup] {
        var buckets: [String: [ProcessConnectionHistoryEntry]] = [:]
        for entry in entries {
            let identity = entry.processPath.isEmpty
                ? "name:\(entry.processName)"
                : "path:\(entry.processPath)"
            let key = "\(entry.pid)|\(identity)"
            buckets[key, default: []].append(entry)
        }

        let groups = buckets.map { key, list in
            let name = list.first { !$0.processName.isEmpty }?.processName ?? ""
            let path = list.first { !$0.processPath.isEmpty }?.processPath ?? ""
            let lastActivity = list.compactMap { $0.endedAt ?? $0.startedAt }.max() ?? .distantPast
            let received = list.reduce(UInt64(0)) { $0 &+ $1.bytesReceived }
            let sent = list.reduce(UInt64(0)) { $0 &+ $1.bytesSent }
            return ProcessConnectionHistoryGroup(
                id: key,
                pid: list[0].pid,
                name: name,
                path: path,
                entries: list,
                lastActivityAt: lastActivity,
                hasOpenConnection: list.contains(where: \.isOpen),
                totalBytesReceived: received,
                totalBytesSent: sent)
        }

        return groups.sorted { lhs, rhs in
            if lhs.hasOpenConnection != rhs.hasOpenConnection {
                return lhs.hasOpenConnection
            }
            if lhs.lastActivityAt != rhs.lastActivityAt {
                return lhs.lastActivityAt > rhs.lastActivityAt
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private static func isConnectionInProgress(_ source: KBNStatSource) -> Bool {
        if source.tcpState == "Listen" { return false }
        return source.remote.port != 0
    }

    static func isDuplicate(_ lhs: ProcessConnectionHistoryEntry,
                            _ rhs: ProcessConnectionHistoryEntry) -> Bool {
        guard lhs.dedupKey == rhs.dedupKey else { return false }
        return overlaps(lhs, rhs)
    }

    private static func overlaps(_ lhs: ProcessConnectionHistoryEntry,
                                 _ rhs: ProcessConnectionHistoryEntry) -> Bool {
        let lhsEnd = lhs.endedAt.map { $0.addingTimeInterval(overlapTolerance) } ?? .distantFuture
        let rhsEnd = rhs.endedAt.map { $0.addingTimeInterval(overlapTolerance) } ?? .distantFuture
        let lhsStart = lhs.startedAt.addingTimeInterval(-overlapTolerance)
        let rhsStart = rhs.startedAt.addingTimeInterval(-overlapTolerance)
        return lhsStart <= rhsEnd && rhsStart <= lhsEnd
    }

    /// Keeps the newest entries within both the per-process and global caps.
    static func trimmed(_ entries: [ProcessConnectionHistoryEntry],
                        maxPerProcess: Int = maxEntriesPerProcess,
                        maxTotal: Int = maxTotalEntries) -> [ProcessConnectionHistoryEntry] {
        var perProcess: [Int32: Int] = [:]
        var kept: [ProcessConnectionHistoryEntry] = []
        for entry in entries.sorted(by: {
            ($0.endedAt ?? .distantFuture) > ($1.endedAt ?? .distantFuture)
        }) {
            let count = perProcess[entry.pid, default: 0]
            guard count < maxPerProcess, kept.count < maxTotal else { continue }
            perProcess[entry.pid] = count + 1
            kept.append(entry)
        }
        return kept
    }

    /// NStat exposes an absolute start timestamp in nanoseconds. Prefer it
    /// when it maps to a plausible wall-clock instant; otherwise fall back to
    /// the first poll that observed the connection.
    static func estimatedStartDate(for source: KBNStatSource,
                                   firstSeenAt: Date,
                                   endedAt: Date) -> Date {
        let startNanoseconds = source.startNanoseconds
        guard startNanoseconds > 0 else { return firstSeenAt }
        let uptimeNanoseconds = UInt64((ProcessInfo.processInfo.systemUptime * 1_000_000_000).rounded())
        guard startNanoseconds <= uptimeNanoseconds else { return firstSeenAt }
        let age = Double(uptimeNanoseconds - startNanoseconds) / 1_000_000_000
        let maxAge: TimeInterval = 30 * 24 * 60 * 60
        guard age.isFinite, age >= 0, age <= maxAge else { return firstSeenAt }
        let candidate = endedAt.addingTimeInterval(-age)
        guard candidate <= endedAt.addingTimeInterval(1) else { return firstSeenAt }
        return candidate
    }
}
