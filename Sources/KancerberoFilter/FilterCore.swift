import Foundation
import NetworkExtension
import os
import Darwin
import KancerberoFilterContract

/// All provider state lives behind this serial queue. `NEFilterDataProvider`
/// callbacks arrive on framework queues, so every mutation is funnelled here.
final class FilterCore: NSObject, @unchecked Sendable, KancerberoFilterXPC {
    /// Both providers of this system extension run in the same process and
    /// share one Mach service, so they must also share this object.
    static let shared = FilterCore()

    private let queue = DispatchQueue(label: "uno.kayros.kancerbero.filter.core")
    private let log = Logger(subsystem: "uno.kayros.kancerbero.filter", category: "core")

    private weak var filterProvider: FilterDataProvider?
    private weak var dnsProvider: DNSProxyProvider?
    private let dns = DNSProxyEngine()
    private var rules: [FilterRule] = []
    private var remembered: [RememberedDecision] = []
    private var blockAllNewConnections = false
    /// Logical user-facing switch. The content-filter configuration stays
    /// enabled so the login item can toggle this without launching the app;
    /// while false every flow is allowed without observing or recording.
    private var filterActive = true
    private var flows: [UUID: FlowRecord] = [:]
    private var lastReport: [UUID: (inbound: UInt64, outbound: UInt64)] = [:]
    private var paused: [UUID: NEFilterFlow] = [:]
    private var pending: [UUID: FilterRequest] = [:]
    private var clients: [ObjectIdentifier: NSXPCConnection] = [:]
    private var history: [FlowRecord] = []
    private var dirtyFlows: Set<UUID> = []
    private var removedFlows: Set<UUID> = []
    private var newHistory: [FlowRecord] = []
    private var startedAt: Date?
    /// Counters for this extension session. `processedFlows` counts every new
    /// flow the filter sees; `allowedFlows` counts every flow it lets through
    /// (explicitly allowed or with no matching rule) and `deniedFlows` every
    /// rejected flow.
    private var processedFlows = 0
    private var allowedFlows = 0
    private var deniedFlows = 0
    private var lastError: String?
    /// Monotonic counter for broadcast pushes. The app uses a gap to request a
    /// fresh snapshot after a lost push.
    private var pushSequence: UInt64 = 0

    private var listener: NSXPCListener?
    private var listenerDelegate: FilterListenerDelegate?
    /// One-shot coalescing timer for flow reports and DNS deltas. It exists
    /// only while there is something to send, so an idle extension does not
    /// wake four times a second.
    private var flushTimer: DispatchSourceTimer?
    /// What the connected clients already know. Pushes carry `status` and
    /// `pending` only when these change, instead of repeating them every tick.
    private var lastDeliveredStatus: FilterStatus?
    private var lastDeliveredPending: [FilterRequest]?

    static let flushCoalesceDelay: TimeInterval = 0.25

    private let maxFlows = 2_000
    private let maxHistory = 200
    private let maxPaused = 32
    private let tcpApprovalTimeout: TimeInterval = 60
    private let udpApprovalTimeout: TimeInterval = 8

    // MARK: - Lifecycle

    private override init() {
        super.init()
        dns.onDelta = { [weak self] in
            guard let self else { return }
            self.queue.async { [weak self] in
                self?.scheduleFlushLocked()
            }
        }
    }

    func startFilter(provider: FilterDataProvider) {
        queue.sync {
            self.filterProvider = provider
            self.activateLockedIfNeeded()
            self.log.info("filter provider attached (\(self.rules.count, privacy: .public) rules)")
        }
    }

    func stopFilter() {
        queue.sync {
            let dropped = self.dropAllPausedLocked(reason: "filter stopped")
            self.filterProvider = nil
            self.flushLocked(resolved: dropped)
            self.deactivateLockedIfIdle()
            self.log.info("filter provider detached")
        }
    }

    func startDNS(provider: DNSProxyProvider) {
        queue.sync {
            self.dnsProvider = provider
            self.dns.start()
            self.activateLockedIfNeeded()
            if !self.clients.isEmpty {
                self.deliverLocked(FilterPush(status: self.statusLocked()))
            }
            self.log.info("DNS proxy provider attached")
        }
    }

    func stopDNS() {
        queue.sync {
            self.dnsProvider = nil
            self.dns.stop()
            self.flushLocked()
            if !self.clients.isEmpty {
                self.deliverLocked(FilterPush(status: self.statusLocked()))
            }
            self.deactivateLockedIfIdle()
            self.log.info("DNS proxy provider detached")
        }
    }

    /// Entry point for `DNSProxyProvider`. Returns false when no DNS provider
    /// is attached or the session limit was reached.
    func acceptDNSFlow(_ flow: NEAppProxyFlow,
                       initialRemoteEndpoint: Network.NWEndpoint?,
                       resolvers: [DNSResolver]) -> Bool {
        let attached = queue.sync { self.dnsProvider != nil }
        guard attached else { return false }
        return dns.accept(flow: flow,
                          initialRemoteEndpoint: initialRemoteEndpoint,
                          resolvers: resolvers)
    }

    /// Starts the shared XPC listener and cache on the first provider attach.
    /// Must be called on `queue`. The flush timer is armed on demand.
    private func activateLockedIfNeeded() {
        guard listener == nil else { return }
        startedAt = Date()
        processedFlows = 0
        allowedFlows = 0
        deniedFlows = 0
        lastDeliveredStatus = nil
        lastDeliveredPending = nil
        loadCacheLocked()
        startListenerLocked()
    }

    /// Tears the shared infrastructure down only when no provider remains.
    /// Must be called on `queue`.
    private func deactivateLockedIfIdle() {
        guard filterProvider == nil && dnsProvider == nil else { return }
        flushTimer?.cancel()
        flushTimer = nil
        lastDeliveredStatus = nil
        lastDeliveredPending = nil
        listener?.invalidate()
        listener = nil
        listenerDelegate = nil
        clients.removeAll()
        dns.reset()
        startedAt = nil
        processedFlows = 0
        allowedFlows = 0
        deniedFlows = 0
        log.info("network extension idle")
    }

    // MARK: - Provider callbacks

    func handleNewFlow(_ flow: NEFilterFlow) -> NEFilterNewFlowVerdict {
        queue.sync {
            // Filter switched off: pass everything through untouched, without
            // reporting or counting it. The provider stays attached so the
            // login item can switch it back on without the app running.
            guard filterActive else { return .allow() }
            let flowID = flow.identifier
            let identity = FilterProcessIdentity.resolve(flow)
            let endpoints = FilterFlowEndpoints.describe(flow)
            // The DNS proxy relays upstream DNS from this same process. Do not
            // filter or record our own relay, even with "block all" armed, or
            // enabling the block would also break name resolution.
            let ownPath = Bundle.main.executablePath ?? CommandLine.arguments.first ?? ""
            let isOwnRelay = identity.pid == getpid()
                || (!identity.path.isEmpty && identity.path == ownPath)
            let rule = isOwnRelay || identity.path.isEmpty
                ? nil
                : rules.first(where: { $0.executablePath == identity.path })

            var state: FilterFlowState = .observing
            var reason: String?
            var verdict: NEFilterNewFlowVerdict

            func remember(_ record: inout FlowRecord) {
                if flows[flowID] == nil {
                    while flows.count >= maxFlows {
                        // Every slot is held by an approval-paused flow.
                        // Unreachable with maxPaused << maxFlows, but keeps the
                        // old fallback and avoids an infinite loop.
                        guard evictOldestFlowLocked() else {
                            log.error("not recording flow \(flowID.uuidString, privacy: .public): flow table full with no evictable flow")
                            return
                        }
                    }
                }
                record.state = state
                record.deniedReason = reason
                record.ruleID = blockAllNewConnections ? nil : rule?.id
                flows[flowID] = record
                dirtyFlows.insert(flowID)
                removedFlows.remove(flowID)
            }

            if isOwnRelay {
                state = .allowed
                verdict = .allow()
            } else if blockAllNewConnections {
                // Global override: deny every new flow before rules and
                // remembered decisions get a chance to allow it.
                state = .denied
                reason = "block all"
                verdict = .drop()
            } else if let rule {
                switch rule.policy {
                case .allow:
                    state = .allowed
                    verdict = .allow()
                case .deny:
                    state = .denied
                    reason = "rule"
                    verdict = .drop()
                case .ask:
                    let destinationKeys = endpoints.remote?.destinationKeys ?? []
                    if let decision = rememberedDecisionLocked(path: identity.path,
                                                                keys: destinationKeys) {
                        state = decision.allow ? .allowed : .denied
                        reason = decision.allow ? nil : "remembered"
                        verdict = decision.allow ? .allow() : .drop()
                    } else if clients.isEmpty {
                        state = .denied
                        reason = "no app"
                        verdict = .drop()
                    } else if paused.count >= maxPaused {
                        state = .denied
                        reason = "too many pending"
                        verdict = .drop()
                    } else {
                        state = .pending
                        let deadline = Date().addingTimeInterval(endpoints.isUDP
                                                                ? udpApprovalTimeout
                                                                : tcpApprovalTimeout)
                        let request = FilterRequest(id: flowID,
                                                    pid: identity.pid,
                                                    executablePath: identity.path,
                                                    processName: identity.name,
                                                    local: endpoints.local,
                                                    remote: endpoints.remote,
                                                    transport: endpoints.transport,
                                                    deadline: deadline,
                                                    delegated: identity.delegated)
                        pending[flowID] = request
                        paused[flowID] = flow
                        scheduleExpiryLocked(flowID, after: deadline.timeIntervalSinceNow)
                        verdict = .pause()
                        log.info("paused flow \(flowID.uuidString, privacy: .public) for \(identity.name, privacy: .public)")
                    }
                }
            } else {
                state = .observing
                verdict = .allow()
            }

            if !isOwnRelay {
                processedFlows += 1
                // `.observing` is a flow with no matching rule that was let
                // through; it counts as allowed too.
                if state == .allowed || state == .observing { allowedFlows += 1 }
                if state == .denied { deniedFlows += 1 }
                verdict.shouldReport = true
                verdict.statisticsReportFrequency = .medium
                var record = FlowRecord(id: flowID,
                                        pid: identity.pid,
                                        executablePath: identity.path,
                                        processName: identity.name,
                                        local: endpoints.local,
                                        remote: endpoints.remote,
                                        transport: endpoints.transport,
                                        state: state,
                                        delegated: identity.delegated)
                remember(&record)
            }

            if state == .pending {
                flushLocked()
            } else {
                scheduleFlushLocked()
            }
            return verdict
        }
    }

    /// Values are extracted before hopping queues because `NEFilterReport`
    /// and `NEFilterFlow` are not `Sendable`.
    func handleReport(flowID: UUID, inbound: UInt64, outbound: UInt64, closed: Bool) {
        queue.async {
            guard var record = self.flows[flowID] else { return }
            self.accumulateLocked(&record, inbound: inbound, outbound: outbound, final: closed)
            if closed {
                record.endedAt = Date()
                self.flows.removeValue(forKey: flowID)
                self.lastReport.removeValue(forKey: flowID)
                self.history.append(record)
                if self.history.count > self.maxHistory {
                    self.history.removeFirst(self.history.count - self.maxHistory)
                }
                self.newHistory.append(record)
                self.removedFlows.insert(flowID)
                self.dirtyFlows.remove(flowID)
            } else {
                self.flows[flowID] = record
                self.dirtyFlows.insert(flowID)
            }
            self.scheduleFlushLocked()
        }
    }

    // MARK: - XPC service

    func send(_ envelope: Data, reply: @escaping (Data) -> Void) {
        let response = queue.sync { self.handleLocked(envelope) }
        reply(response)
    }

    func attach(connection: NSXPCConnection) {
        queue.sync {
            self.clients[ObjectIdentifier(connection)] = connection
            self.log.info("client connected (\(self.clients.count, privacy: .public))")
            let pending = self.pending.values.sorted { $0.startedAt < $1.startedAt }
            self.deliverLocked(FilterPush(status: self.statusLocked(), pending: pending))
            self.lastDeliveredPending = pending
        }
    }

    func detach(connectionID: ObjectIdentifier) {
        queue.async {
            self.clients.removeValue(forKey: connectionID)
            self.log.info("client disconnected (\(self.clients.count, privacy: .public))")
            if self.clients.isEmpty {
                self.flushTimer?.cancel()
                self.flushTimer = nil
                self.lastDeliveredStatus = nil
                self.lastDeliveredPending = nil
                self.dropAllPausedLocked(reason: "app disconnected")
            } else {
                // clientCount is part of FilterStatus; tell the remaining ones.
                self.scheduleFlushLocked()
            }
        }
    }

    private func handleLocked(_ data: Data) -> Data {
        do {
            let envelope = try FilterCodec.decodeEnvelope(data)
            guard envelope.schemaVersion == FilterVersion.schema else {
                return FilterCodec.envelope(.helloAck,
                                            value: FilterAck(ok: false, message: "schema mismatch"))
            }
            switch envelope.kind {
            case .hello:
                return FilterCodec.envelope(.helloAck,
                                            value: FilterAck(ok: true, message: FilterVersion.build))
            case .setRules:
                let snapshot = try FilterCodec.decodePayload(FilterRuleSnapshot.self, from: envelope)
                let previousActive = filterActive
                rules = snapshot.rules
                remembered = snapshot.remembered
                blockAllNewConnections = snapshot.blockAllNewConnections
                filterActive = snapshot.filterActive
                saveCacheLocked()
                let blockLabel = blockAllNewConnections ? "on" : "off"
                log.info("setRules: \(self.rules.count, privacy: .public) rules, global block \(blockLabel, privacy: .public), filter \(self.filterActive ? "on" : "off", privacy: .public)")

                // Arming the global block resolves any flow already paused for
                // approval; the resolved IDs let the app close its sheet.
                var dropped = blockAllNewConnections
                    ? dropAllPausedLocked(reason: "block all")
                    : []
                if previousActive != filterActive {
                    applyFilterActiveTransitionLocked(from: previousActive, resolved: &dropped)
                    flushLocked(resolved: dropped)
                } else {
                    flushLocked(resolved: dropped)
                }
                // The message lets the app detect a stale extension build. Old
                // extensions report their marketing version (or nothing), so a
                // build-number mismatch means the staged copy is outdated.
                return FilterCodec.envelope(.setRulesAck,
                                            value: FilterAck(ok: true, message: FilterVersion.build))
            case .decide:
                let message = try FilterCodec.decodePayload(FilterDecisionMessage.self, from: envelope)
                applyDecisionLocked(message)
                return FilterCodec.envelope(.decideAck, value: FilterAck(ok: true))
            case .snapshotRequest:
                return FilterCodec.envelope(.snapshot, value: snapshotLocked())
            case .clearDNS:
                let removed = dns.clear()
                if !clients.isEmpty {
                    deliverLocked(FilterPush(status: statusLocked(),
                                             removedDNS: removed))
                }
                return FilterCodec.envelope(.clearDNS, value: FilterAck(ok: true))
            default:
                return FilterCodec.envelope(.helloAck,
                                            value: FilterAck(ok: false, message: "unsupported"))
            }
        } catch {
            lastError = String(describing: error)
            log.error("xpc error: \(String(describing: error), privacy: .public)")
            return FilterCodec.envelope(.helloAck,
                                        value: FilterAck(ok: false, message: String(describing: error)))
        }
    }

    private func snapshotLocked() -> FilterSnapshot {
        FilterSnapshot(status: statusLocked(),
                       rules: rules,
                       remembered: remembered,
                       flows: Array(flows.values),
                       pending: pending.values.sorted { $0.startedAt < $1.startedAt },
                       history: history,
                       dnsQueries: dns.snapshot(limit: 500),
                       sequence: pushSequence)
    }

    // MARK: - Decisions

    private func applyDecisionLocked(_ message: FilterDecisionMessage) {
        guard let flow = paused.removeValue(forKey: message.flowID) else {
            pending.removeValue(forKey: message.flowID)
            return
        }
        pending.removeValue(forKey: message.flowID)

        // A decision can race the global block; while it is on, nothing is
        // allowed and no remembered allow/deny is stored.
        let allow = message.allow && !blockAllNewConnections
        if allow { allowedFlows += 1 } else { deniedFlows += 1 }
        let verdict: NEFilterNewFlowVerdict = allow ? .allow() : .drop()
        verdict.shouldReport = true
        verdict.statisticsReportFrequency = .medium
        filterProvider?.resumeFlow(flow, with: verdict)

        if var record = flows[message.flowID] {
            record.state = allow ? .allowed : .denied
            record.deniedReason = allow ? nil
                : (blockAllNewConnections ? "block all" : "user")
            flows[message.flowID] = record
            dirtyFlows.insert(message.flowID)
        }

        if !blockAllNewConnections,
           let path = message.executablePath, !path.isEmpty {
            switch message.remember {
            case .none:
                break
            case .app:
                addRememberedLocked(path: path, destination: nil, allow: message.allow)
            case .destination:
                let keys = message.destinationKeys ?? [message.destinationKey].compactMap { $0 }
                for key in keys {
                    addRememberedLocked(path: path, destination: key, allow: message.allow)
                }
            }
        }

        flushLocked(resolved: [message.flowID])
    }

    private func addRememberedLocked(path: String, destination: String?, allow: Bool) {
        let already = remembered.contains {
            $0.executablePath == path && $0.destination == destination && $0.allow == allow
        }
        guard !already else { return }
        remembered.append(RememberedDecision(executablePath: path,
                                             destination: destination,
                                             allow: allow))
        saveCacheLocked()
    }

    private func rememberedDecisionLocked(path: String, keys: [String]) -> RememberedDecision? {
        let candidates = remembered.filter { $0.executablePath == path }
        if let specific = candidates.first(where: { decision in
            guard let destination = decision.destination else { return false }
            return keys.contains(destination)
        }) {
            return specific
        }
        return candidates.first { $0.destination == nil }
    }

    private func scheduleExpiryLocked(_ id: UUID, after seconds: TimeInterval) {
        queue.asyncAfter(deadline: .now() + max(0, seconds)) { [weak self] in
            self?.expireLocked(id)
        }
    }

    private func expireLocked(_ id: UUID) {
        guard let flow = paused.removeValue(forKey: id) else { return }
        pending.removeValue(forKey: id)
        deniedFlows += 1
        let verdict: NEFilterNewFlowVerdict = .drop()
        verdict.shouldReport = true
        verdict.statisticsReportFrequency = .medium
        filterProvider?.resumeFlow(flow, with: verdict)
        if var record = flows[id] {
            record.state = .denied
            record.deniedReason = "timeout"
            flows[id] = record
            dirtyFlows.insert(id)
        }
        log.info("approval timed out for flow \(id.uuidString, privacy: .public)")
        flushLocked(resolved: [id])
    }

    @discardableResult
    private func dropAllPausedLocked(reason: String) -> [UUID] {
        let dropped = Array(paused.keys)
        deniedFlows += dropped.count
        for (id, flow) in paused {
            let verdict: NEFilterNewFlowVerdict = .drop()
            verdict.shouldReport = true
            verdict.statisticsReportFrequency = .medium
            filterProvider?.resumeFlow(flow, with: verdict)
            if var record = flows[id] {
                record.state = .denied
                record.deniedReason = reason
                flows[id] = record
                dirtyFlows.insert(id)
            }
        }
        paused.removeAll()
        pending.removeAll()
        return dropped
    }

    /// Applies the logical on/off switch. Turning it off resolves paused
    /// approvals and clears the live flow table so the app removes every row;
    /// turning it on starts a fresh session with zeroed counters.
    private func applyFilterActiveTransitionLocked(from previous: Bool,
                                                   resolved: inout [UUID]) {
        guard previous != filterActive else { return }
        if !filterActive {
            resolved.append(contentsOf: dropAllPausedLocked(reason: "filter off"))
            for id in flows.keys {
                removedFlows.insert(id)
            }
            flows.removeAll()
            lastReport.removeAll()
            dirtyFlows.removeAll()
            pending.removeAll()
            processedFlows = 0
            allowedFlows = 0
            deniedFlows = 0
        } else {
            processedFlows = 0
            allowedFlows = 0
            deniedFlows = 0
            dirtyFlows.removeAll()
            removedFlows.removeAll()
            newHistory.removeAll()
        }
    }

    // MARK: - Flows and statistics

    private func accumulateLocked(_ record: inout FlowRecord,
                                  inbound: UInt64,
                                  outbound: UInt64,
                                  final: Bool) {
        let last = lastReport[record.id] ?? (0, 0)
        if final {
            record.bytesIn = max(record.bytesIn, inbound)
            record.bytesOut = max(record.bytesOut, outbound)
        } else {
            record.bytesIn += inbound >= last.inbound ? inbound - last.inbound : inbound
            record.bytesOut += outbound >= last.outbound ? outbound - last.outbound : outbound
        }
        lastReport[record.id] = (inbound, outbound)
    }

    /// Makes room in the bounded flow table by dropping the oldest flow that
    /// is not waiting for approval. The ID travels to the app through
    /// `removedFlows` so the row disappears; only closed flows go to `history`.
    private func evictOldestFlowLocked() -> Bool {
        guard let id = FlowEviction.oldestEvictable(
            in: flows,
            startedAt: { $0.startedAt },
            protecting: Set(paused.keys)
        ) else {
            log.error("flow table at cap with no evictable flow")
            return false
        }
        flows.removeValue(forKey: id)
        lastReport.removeValue(forKey: id)
        dirtyFlows.remove(id)
        removedFlows.insert(id)
        log.debug("evicted flow \(id.uuidString, privacy: .public) at the \(self.maxFlows, privacy: .public)-flow cap")
        return true
    }

    // MARK: - Push

    /// Coalesces flow reports and DNS deltas into one push. The timer is
    /// created only when there is work and fires once, so an idle extension
    /// does not wake periodically.
    private func scheduleFlushLocked() {
        guard !clients.isEmpty else {
            dirtyFlows.removeAll()
            removedFlows.removeAll()
            newHistory.removeAll()
            dns.discardDeltas()
            return
        }
        guard flushTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Self.flushCoalesceDelay)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.flushTimer?.cancel()
            self.flushTimer = nil
            self.flushLocked()
        }
        timer.resume()
        flushTimer = timer
    }

    private func flushLocked(resolved: [UUID] = []) {
        guard !clients.isEmpty else {
            dirtyFlows.removeAll()
            removedFlows.removeAll()
            newHistory.removeAll()
            dns.discardDeltas()
            return
        }
        let currentPending = pending.values.sorted { $0.startedAt < $1.startedAt }
        let status = statusLocked()
        let statusChanged = status != lastDeliveredStatus
        let pendingChanged = currentPending != lastDeliveredPending
        let delta = dns.drain(limit: 64)
        let changedFlows = dirtyFlows.compactMap { flows[$0] }
        let removed = Array(removedFlows)
        let history = newHistory
        dirtyFlows.removeAll()
        removedFlows.removeAll()
        newHistory.removeAll()

        guard statusChanged || pendingChanged || !resolved.isEmpty
                || !changedFlows.isEmpty || !removed.isEmpty || !history.isEmpty
                || !delta.upserts.isEmpty || !delta.removed.isEmpty else {
            return
        }
        let push = FilterPush(status: statusChanged ? status : nil,
                              pending: pendingChanged ? currentPending : [],
                              resolved: resolved,
                              flows: changedFlows,
                              removedFlows: removed,
                              history: history,
                              dns: delta.upserts.isEmpty ? nil : delta.upserts,
                              removedDNS: delta.removed.isEmpty ? nil : delta.removed)
        deliverLocked(push)
        lastDeliveredPending = currentPending
    }

    private func deliverLocked(_ push: FilterPush) {
        guard !clients.isEmpty else { return }
        if let status = push.status {
            lastDeliveredStatus = status
        }
        // Consume the number even if encoding fails: the next successful push
        // then shows a gap and the app refetches a snapshot.
        pushSequence &+= 1
        var sequenced = push
        sequenced.sequence = pushSequence
        guard let payload = try? FilterCodec.encode(sequenced) else {
            log.error("push \(self.pushSequence, privacy: .public) failed to encode; next push will report a gap")
            return
        }
        let envelope = FilterCodec.envelope(.push, payload: payload)
        for connection in clients.values {
            (connection.remoteObjectProxy as? KancerberoFilterClientXPC)?.receive(envelope)
        }
    }

    // MARK: - Status and rules persistence

    private func statusLocked() -> FilterStatus {
        FilterStatus(version: FilterVersion.current,
                     startedAt: startedAt,
                     ruleCount: rules.count,
                     clientCount: clients.count,
                     pausedFlows: paused.count,
                     observedFlows: flows.count,
                     processedFlows: processedFlows,
                     allowedFlows: allowedFlows,
                     deniedFlows: deniedFlows,
                     lastError: lastError,
                     dnsLastError: dns.errorDescription,
                     dnsProxyRunning: dnsProvider != nil,
                     filterActive: filterActive)
    }

    private var cacheURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                                  in: .userDomainMask).first else {
            return nil
        }
        let directory = base.appendingPathComponent("KancerberoFilter", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory,
                                                    withIntermediateDirectories: true)
        } catch {
            return nil
        }
        return directory.appendingPathComponent("rules.plist")
    }

    private func loadCacheLocked() {
        guard let url = cacheURL, let data = try? Data(contentsOf: url) else { return }
        guard let snapshot = try? PropertyListDecoder().decode(FilterRuleSnapshot.self, from: data) else {
            return
        }
        rules = snapshot.rules
        remembered = snapshot.remembered
        blockAllNewConnections = snapshot.blockAllNewConnections
        filterActive = snapshot.filterActive
    }

    private func saveCacheLocked() {
        guard let url = cacheURL else { return }
        let snapshot = FilterRuleSnapshot(rules: rules,
                                          remembered: remembered,
                                          blockAllNewConnections: blockAllNewConnections,
                                          filterActive: filterActive)
        guard let data = try? PropertyListEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }

    // MARK: - Mach service

    private func startListenerLocked() {
        let listener = NSXPCListener(machServiceName: FilterXPCNames.machService)
        let delegate = FilterListenerDelegate(core: self)
        listener.delegate = delegate
        listener.setConnectionCodeSigningRequirement(FilterXPCNames.clientRequirement)
        listener.resume()
        self.listener = listener
        self.listenerDelegate = delegate
    }
}

final class FilterListenerDelegate: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    private let core: FilterCore

    init(core: FilterCore) {
        self.core = core
    }

    func listener(_ listener: NSXPCListener,
                  shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = NSXPCInterface(with: KancerberoFilterXPC.self)
        newConnection.exportedObject = core
        newConnection.remoteObjectInterface = NSXPCInterface(with: KancerberoFilterClientXPC.self)

        let identifier = ObjectIdentifier(newConnection)
        newConnection.invalidationHandler = { [weak core] in
            core?.detach(connectionID: identifier)
        }
        newConnection.resume()
        core.attach(connection: newConnection)
        return true
    }
}
