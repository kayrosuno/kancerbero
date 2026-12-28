import Foundation
import Network
import NetworkExtension
import os
import KancerberoFilterContract

/// A batch of DNS changes to include in one `FilterPush`.
struct DNSDelta: Sendable {
    var upserts: [DNSQueryRecord]
    var removed: [UUID]
}

/// Owns DNS capture state on its own serial queue so a slow DNS relay never
/// blocks the filter's flow verdicts. Sessions call into this object; the
/// filter core only drains snapshots and deltas.
final class DNSProxyEngine: @unchecked Sendable {
    private let queue: DispatchQueue
    private let log = Logger(subsystem: "uno.kayros.kancerbero.filter", category: "dns")

    private var records: [UUID: DNSQueryRecord] = [:]
    private var dirty: Set<UUID> = []
    private var removed: Set<UUID> = []
    private var pendingSince: [UUID: Date] = [:]
    private var sessions: [UUID: DNSFlowSession] = [:]
    private var sweepTimer: DispatchSourceTimer?
    private var lastError: String?
    private var running = false
    /// Called on the DNS queue whenever records change, so the filter core can
    /// coalesce a push without keeping a periodic timer alive.
    var onDelta: (() -> Void)?

    private let maxRecords = 500
    private let maxSessions = 512
    private let pendingTimeout: TimeInterval = 5

    init(queue: DispatchQueue = DispatchQueue(label: "uno.kayros.kancerbero.filter.dns")) {
        self.queue = queue
    }

    // MARK: - State for the filter core

    var errorDescription: String? { queue.sync { lastError } }
    var sessionCount: Int { queue.sync { sessions.count } }

    func start() {
        queue.sync {
            running = true
            lastError = nil
            if !pendingSince.isEmpty { ensureSweepTimerLocked() }
        }
    }

    func stop() {
        queue.sync {
            running = false
            for session in sessions.values { session.stop() }
            sessions.removeAll()
            markPendingLocked(.unanswered)
            sweepTimer?.cancel()
            sweepTimer = nil
        }
    }

    func reset() {
        queue.sync {
            running = false
            for session in sessions.values { session.stop() }
            sessions.removeAll()
            records.removeAll()
            dirty.removeAll()
            removed.removeAll()
            pendingSince.removeAll()
            sweepTimer?.cancel()
            sweepTimer = nil
            lastError = nil
        }
    }

    func noteError(_ message: String) {
        queue.async {
            self.lastError = message
            self.onDelta?()
        }
    }

    /// Drops incremental deltas without touching the records. Safe while no app
    /// is connected because the reconnect snapshot is authoritative; keeps the
    /// eviction set from growing without bound with the app closed.
    func discardDeltas() {
        queue.sync {
            dirty.removeAll()
            removed.removeAll()
        }
    }

    // MARK: - Sessions

    /// Accepts a DNS flow and creates its relay session. Returns false when the
    /// session limit is reached; the caller then lets the system terminate it.
    func accept(flow: NEAppProxyFlow,
                initialRemoteEndpoint: Network.NWEndpoint?,
                resolvers: [DNSResolver]) -> Bool {
        queue.sync {
            guard running, sessions.count < maxSessions else {
                lastError = "Too many DNS flows"
                log.error("DNS session limit reached")
                return false
            }
            let id = UUID()
            let session = DNSFlowSession(id: id,
                                         flow: flow,
                                         initialRemoteEndpoint: initialRemoteEndpoint,
                                         resolvers: resolvers,
                                         queue: queue,
                                         engine: self)
            sessions[id] = session
            session.start()
            return true
        }
    }

    func sessionFinished(_ id: UUID) {
        queue.async { self.sessions.removeValue(forKey: id) }
    }

    // MARK: - Records

    func enqueueQuery(_ record: DNSQueryRecord) {
        queue.async { self.upsertLocked(record) }
    }

    func upsert(_ record: DNSQueryRecord) {
        queue.async { self.upsertLocked(record) }
    }

    func markFailed(_ ids: [UUID]) {
        queue.async { self.markLocked(ids, status: .failed) }
    }

    func markUnanswered(_ ids: [UUID]) {
        queue.async { self.markLocked(ids, status: .unanswered) }
    }

    /// Returns at most `limit` changed records plus the IDs evicted or cleared.
    func drain(limit: Int = 64) -> DNSDelta {
        queue.sync {
            let ids = Array(dirty.prefix(limit))
            let upserts = ids.compactMap { records[$0] }
            dirty.subtract(ids)
            let removedIDs = Array(removed)
            removed.removeAll()
            return DNSDelta(upserts: upserts, removed: removedIDs)
        }
    }

    func snapshot(limit: Int = 500) -> [DNSQueryRecord] {
        queue.sync {
            records.values
                .sorted { $0.startedAt > $1.startedAt }
                .prefix(limit)
                .map { $0 }
        }
    }

    /// Clears the store and returns every ID the app should drop.
    func clear() -> [UUID] {
        queue.sync {
            let ids = Array(records.keys)
            records.removeAll()
            dirty.removeAll()
            pendingSince.removeAll()
            removed.formUnion(ids)
            let result = Array(removed)
            removed.removeAll()
            stopSweepTimerIfIdleLocked()
            onDelta?()
            return result
        }
    }

    // MARK: - Queue-confined helpers

    private func upsertLocked(_ record: DNSQueryRecord) {
        if let existing = records[record.id],
           existing.status == .answered,
           record.status == .pending {
            // A late pending copy must not downgrade an answered record.
            return
        }
        records[record.id] = record
        dirty.insert(record.id)
        removed.remove(record.id)
        if record.status == .pending {
            pendingSince[record.id] = pendingSince[record.id] ?? Date()
            ensureSweepTimerLocked()
        } else {
            pendingSince.removeValue(forKey: record.id)
            stopSweepTimerIfIdleLocked()
        }
        pruneLocked()
        onDelta?()
    }

    private func markLocked(_ ids: [UUID], status: DNSQueryStatus) {
        var changed = false
        for id in ids {
            guard var record = records[id], record.status == .pending else { continue }
            record.status = status
            records[id] = record
            dirty.insert(id)
            pendingSince.removeValue(forKey: id)
            changed = true
        }
        stopSweepTimerIfIdleLocked()
        if changed { onDelta?() }
    }

    private func markPendingLocked(_ status: DNSQueryStatus) {
        let ids = records.compactMap { $0.value.status == .pending ? $0.key : nil }
        for id in ids {
            guard var record = records[id] else { continue }
            record.status = status
            records[id] = record
            dirty.insert(id)
        }
        pendingSince.removeAll()
        stopSweepTimerIfIdleLocked()
        if !ids.isEmpty { onDelta?() }
    }

    private func pruneLocked() {
        while records.count > maxRecords {
            guard let oldest = records.min(by: { $0.value.startedAt < $1.value.startedAt })
            else { break }
            records.removeValue(forKey: oldest.key)
            dirty.remove(oldest.key)
            pendingSince.removeValue(forKey: oldest.key)
            removed.insert(oldest.key)
        }
    }

    private func ensureSweepTimerLocked() {
        guard sweepTimer == nil, !pendingSince.isEmpty else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.5, repeating: 0.5)
        timer.setEventHandler { [weak self] in
            self?.sweepLocked()
        }
        timer.resume()
        sweepTimer = timer
    }

    private func stopSweepTimerIfIdleLocked() {
        guard pendingSince.isEmpty else { return }
        sweepTimer?.cancel()
        sweepTimer = nil
    }

    private func sweepLocked() {
        let now = Date()
        let expired = pendingSince.compactMap { (id, since) -> UUID? in
            now.timeIntervalSince(since) >= pendingTimeout ? id : nil
        }
        if expired.isEmpty {
            stopSweepTimerIfIdleLocked()
            return
        }
        for id in expired {
            guard var record = records[id], record.status == .pending else {
                pendingSince.removeValue(forKey: id)
                continue
            }
            record.status = .unanswered
            records[id] = record
            dirty.insert(id)
            pendingSince.removeValue(forKey: id)
        }
        stopSweepTimerIfIdleLocked()
        onDelta?()
    }
}
