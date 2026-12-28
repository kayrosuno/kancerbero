import AppKit
import Foundation
import Observation
import KancerberoFilterContract

/// State for the login-item menu bar agent. It talks to the same system
/// extension as the app and keeps the connection alive while the agent runs,
/// so "ask" flows still have a client when Kancerbero.app is closed.
///
/// The app owns the `NEFilterManager` configuration and keeps it enabled; the
/// logical on/off switch lives in the shared rule store (`filterActive`) and is
/// enforced by the extension. The agent can therefore enable or disable
/// filtering by updating the store and pushing it over XPC, without launching
/// or messaging Kancerbero.app.
@MainActor
@Observable
final class MenuBarAgentModel {
    private(set) var rules: [FilterRule] = []
    private(set) var remembered: [RememberedDecision] = []
    private(set) var pending: [FilterRequest] = []
    private(set) var status: FilterStatus?
    private(set) var blockAllNewConnections = false
    private(set) var filterActive = false
    private(set) var isConnected = false
    private(set) var runningExtensionBuild: String?
    /// Published by the app: its NE filter configuration is enabled. The
    /// extension is expected to be attached when this is true.
    private(set) var filterConfigEnabled = false
    private(set) var dnsConfigEnabled = false
    /// Small equatable slice the menu bar label observes, so status counter
    /// changes do not redraw the `NSStatusItem`.
    private(set) var badge = MenuBarBadge()
    var lastError: String?

    private var client: FilterXPCClient?
    private var started = false
    private var reconnectTask: Task<Void, Never>?
    private var reconnectDelay: TimeInterval = MenuBarAgentModel.initialReconnectDelay
    private var rulePushTask: Task<Void, Never>?
    private var storeObserver: DarwinNotificationObserver?
    private var runtimeObserver: DarwinNotificationObserver?
    private var legacyCleanupDone = false
    private var connecting = false
    private var lastSnapshotRequest = Date.distantPast

    private static let snapshotMinimumInterval: TimeInterval = 1
    private static let initialReconnectDelay: TimeInterval = 5
    private static let maximumReconnectDelay: TimeInterval = 60

    var filterHealth: FilterHealth {
        guard filterActive else { return .disabled }
        guard filterConfigEnabled else { return .configuredNotRunning }
        return isConnected ? .running : .configuredNotRunning
    }

    /// The panel can show an accurate DNS state from the app's runtime record
    /// plus the extension's `dnsProxyRunning` status.
    var dnsState: DNSProxyController.DNSProxyState {
        guard dnsConfigEnabled else { return .disabled }
        return status?.dnsProxyRunning == true ? .enabled : .notInstalled
    }

    var dnsCapturing: Bool { dnsState.isCapturing }
    var isDNSBusy: Bool { false }

    var menuBarStatus: MenuBarStatus { MenuBarStatus(model: self) }

    var anyConfigEnabled: Bool {
        filterConfigEnabled || dnsConfigEnabled || filterActive
    }

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true
        loadStore()
        reloadRuntimeState()
        storeObserver = FilterRuleStore.observe { [weak self] in
            self?.reloadFromStore()
        }
        runtimeObserver = FilterRuntimeState.observe { [weak self] in
            guard let self else { return }
            self.reloadRuntimeState()
            self.scheduleReconnect(immediate: true)
        }

        reconnectTask = Task { [weak self] in
            guard let self else { return }
            await self.cleanupLegacyOwnershipIfNeeded()
            guard !Task.isCancelled else { return }
            self.reconnectTask = nil
            if self.anyConfigEnabled {
                await self.connect()
                guard !Task.isCancelled else { return }
                if self.isConnected {
                    self.reconnectDelay = Self.initialReconnectDelay
                } else {
                    self.scheduleReconnect()
                }
            }
        }
    }

    func stop() {
        started = false
        reconnectTask?.cancel()
        reconnectTask = nil
        storeObserver = nil
        runtimeObserver = nil
        client?.disconnect()
        client = nil
        isConnected = false
        updateBadge()
    }

    /// Retries the extension connection with exponential backoff instead of
    /// polling every few seconds. Notifications wake it immediately.
    private func scheduleReconnect(immediate: Bool = false) {
        guard started, !isConnected, reconnectTask == nil else { return }
        guard anyConfigEnabled else { return }
        let delay = immediate ? 0 : reconnectDelay
        reconnectDelay = min(max(reconnectDelay * 2, Self.initialReconnectDelay),
                             Self.maximumReconnectDelay)
        reconnectTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
            }
            guard !Task.isCancelled, let self else { return }
            self.reconnectTask = nil
            guard self.anyConfigEnabled, !self.isConnected else { return }
            if self.connecting {
                self.scheduleReconnect()
                return
            }
            await self.connect()
            if self.isConnected {
                self.reconnectDelay = Self.initialReconnectDelay
            } else {
                self.scheduleReconnect()
            }
        }
    }

    // MARK: - Runtime state and store

    /// Removes the stale configuration created when the login item briefly
    /// owned `NEFilterManager`. Only the owning signing app can delete it.
    private func cleanupLegacyOwnershipIfNeeded() async {
        guard !legacyCleanupDone else { return }
        legacyCleanupDone = true
        guard FilterOwnership.isAgentOwned else { return }
        let legacy = FilterController(host: .loginItem)
        await legacy.disable()
        if case .failed = legacy.state {
            FilterLog.warning("could not remove legacy login-item filter configuration")
            return
        }
        FilterOwnership.clearLegacyAgentOwned()
        FilterLog.notice("removed legacy login-item filter configuration")
        reloadRuntimeState()
    }

    private func reloadRuntimeState() {
        let configEnabled = FilterRuntimeState.filterEnabled
        if filterConfigEnabled != configEnabled { filterConfigEnabled = configEnabled }
        let dnsEnabled = FilterRuntimeState.dnsEnabled
        if dnsConfigEnabled != dnsEnabled { dnsConfigEnabled = dnsEnabled }
        if let build = FilterRuntimeState.extensionBuild,
           runningExtensionBuild != build {
            runningExtensionBuild = build
        }
        updateBadge()
    }

    private func loadStore() {
        FilterRuleStore.migrateFilterActiveIfNeeded()
        guard let payload = FilterRuleStore.load() else { return }
        rules = payload.snapshot.rules
        remembered = payload.snapshot.remembered
        blockAllNewConnections = payload.snapshot.blockAllNewConnections
        filterActive = payload.snapshot.filterActive
    }

    private func reloadFromStore() {
        guard let payload = FilterRuleStore.load() else { return }
        if payload.snapshot.rules != rules {
            rules = payload.snapshot.rules
        }
        if payload.snapshot.remembered != remembered {
            remembered = payload.snapshot.remembered
        }
        if payload.snapshot.blockAllNewConnections != blockAllNewConnections {
            blockAllNewConnections = payload.snapshot.blockAllNewConnections
        }
        if payload.snapshot.filterActive != filterActive {
            filterActive = payload.snapshot.filterActive
            if !filterActive {
                pending.removeAll()
            }
            if isConnected {
                schedulePushRules()
            }
            scheduleReconnect(immediate: true)
        }
        updateBadge()
    }

    private var storeSnapshot: FilterRuleSnapshot {
        FilterRuleSnapshot(rules: rules,
                           remembered: remembered,
                           blockAllNewConnections: blockAllNewConnections,
                           filterActive: filterActive)
    }

    // MARK: - Connection

    func connect() async {
        guard !connecting else { return }
        connecting = true
        defer { connecting = false }

        client?.disconnect()
        let client = FilterXPCClient()
        client.configure(
            onPush: { [weak self] push in self?.apply(push) },
            onConnectionChange: { [weak self] connected in
                guard let self else { return }
                if self.isConnected != connected {
                    self.isConnected = connected
                }
                if !connected {
                    self.runningExtensionBuild = nil
                    self.updateBadge()
                    self.scheduleReconnect()
                } else {
                    self.reconnectDelay = Self.initialReconnectDelay
                    self.reconnectTask?.cancel()
                    self.reconnectTask = nil
                    self.updateBadge()
                }
            })
        self.client = client

        guard await client.connect() else {
            isConnected = false
            updateBadge()
            return
        }
        isConnected = true
        reconnectDelay = Self.initialReconnectDelay
        updateBadge()

        if FilterRuleStore.isInitialized {
            await pushRules()
        }
        if let snapshot = await fetchSnapshot() {
            apply(snapshot)
        }
    }

    private func fetchSnapshot() async -> FilterSnapshot? {
        guard let client else { return nil }
        guard let reply = await client.request(FilterCodec.envelope(.snapshotRequest)),
              let envelope = try? FilterCodec.decodeEnvelope(reply) else { return nil }
        return try? FilterCodec.decodePayload(FilterSnapshot.self, from: envelope)
    }

    private func apply(_ snapshot: FilterSnapshot) {
        if status != snapshot.status { status = snapshot.status }
        if pending != snapshot.pending { pending = snapshot.pending }

        if !FilterRuleStore.isInitialized {
            rules = snapshot.rules
            remembered = snapshot.remembered
            if let active = snapshot.status.filterActive {
                filterActive = active
            }
            // `FilterSnapshot` carries rules/decisions but not the block-all
            // flag; that lives in the shared store and is pushed via setRules.
            FilterRuleStore.save(storeSnapshot, postNotification: false)
        }
        // Once the shared store is initialized it is the source of truth for
        // rules: adopting them from a snapshot could resurrect a rule the
        // standalone rules window just deleted or undo a policy change.
        updateBadge()
    }

    private func apply(_ push: FilterPush) {
        if let status = push.status {
            if self.status != status { self.status = status }
            if status.ruleCount != rules.count {
                requestSnapshotSoon()
            }
        }
        if !push.pending.isEmpty || !push.resolved.isEmpty {
            let resolved = Set(push.resolved)
            if !resolved.isEmpty {
                let remaining = pending.filter { !resolved.contains($0.id) }
                if remaining.count != pending.count { pending = remaining }
            }
            for request in push.pending {
                if let index = pending.firstIndex(where: { $0.id == request.id }) {
                    if pending[index] != request { pending[index] = request }
                } else {
                    pending.append(request)
                }
            }
        }
        updateBadge()
    }

    private func updateBadge() {
        let next = MenuBarBadge(status: menuBarStatus)
        if next != badge { badge = next }
    }

    private func requestSnapshotSoon() {
        guard Date().timeIntervalSince(lastSnapshotRequest) >= Self.snapshotMinimumInterval else { return }
        lastSnapshotRequest = Date()
        Task { [weak self] in
            guard let self else { return }
            if let snapshot = await self.fetchSnapshot() {
                self.apply(snapshot)
            }
        }
    }

    private func pushRules() async {
        guard let client, client.isConnected else { return }
        let previous = rulePushTask
        let task = Task { [weak self] in
            await previous?.value
            guard let self, let client = self.client, client.isConnected else { return }
            guard let reply = await client.request(
                FilterCodec.envelope(.setRules, value: self.storeSnapshot)),
                  let envelope = try? FilterCodec.decodeEnvelope(reply),
                  let ack = try? FilterCodec.decodePayload(FilterAck.self, from: envelope),
                  ack.ok else { return }
            self.runningExtensionBuild = ack.message
        }
        rulePushTask = task
        await task.value
    }

    private func schedulePushRules() {
        let previous = rulePushTask
        rulePushTask = Task { [weak self] in
            await previous?.value
            guard let self, let client = self.client, client.isConnected else { return }
            guard let reply = await client.request(
                FilterCodec.envelope(.setRules, value: self.storeSnapshot)),
                  let envelope = try? FilterCodec.decodeEnvelope(reply),
                  let ack = try? FilterCodec.decodePayload(FilterAck.self, from: envelope),
                  ack.ok else { return }
            self.runningExtensionBuild = ack.message
        }
    }

    // MARK: - Actions

    func refreshNow() {
        reloadRuntimeState()
        Task { [weak self] in
            guard let self else { return }
            if self.anyConfigEnabled && !self.isConnected && !self.connecting {
                await self.connect()
                if !self.isConnected { self.scheduleReconnect() }
            } else if let snapshot = await self.fetchSnapshot() {
                self.apply(snapshot)
            }
        }
    }

    func setBlockAllNewConnections(_ enabled: Bool) {
        guard blockAllNewConnections != enabled else { return }
        blockAllNewConnections = enabled
        FilterRuleStore.save(storeSnapshot)
        schedulePushRules()
        updateBadge()
    }

    func decide(_ request: FilterRequest, allow: Bool) async {
        pending.removeAll { $0.id == request.id }
        updateBadge()
        let message = FilterDecisionMessage(flowID: request.id,
                                            allow: allow,
                                            remember: .none,
                                            executablePath: request.executablePath)
        _ = await client?.request(FilterCodec.envelope(.decide, value: message))
    }

    func setPolicy(_ policy: FilterPolicy, forRuleID id: FilterRule.ID) {
        guard let index = rules.firstIndex(where: { $0.id == id }),
              rules[index].policy != policy else { return }
        rules[index].policy = policy
        FilterRuleStore.save(storeSnapshot)
        schedulePushRules()
        updateBadge()
    }

    func removeRule(id: FilterRule.ID) {
        guard let rule = rules.first(where: { $0.id == id }) else { return }
        rules.removeAll { $0.executablePath == rule.executablePath }
        remembered.removeAll { $0.executablePath == rule.executablePath }
        FilterRuleStore.save(storeSnapshot)
        schedulePushRules()
        updateBadge()
    }

    func removeRemembered(id: RememberedDecision.ID) {
        guard remembered.contains(where: { $0.id == id }) else { return }
        remembered.removeAll { $0.id == id }
        FilterRuleStore.save(storeSnapshot)
        schedulePushRules()
    }

    func openRoute(_ route: AppRoute) {
        AppLauncher.open(route)
    }

    /// Logical filter switch: persists in the shared store and pushes it to
    /// the extension. Never launches or messages the main app.
    func setFilterEnabled(_ enabled: Bool) {
        lastError = nil
        guard filterActive != enabled else { return }
        filterActive = enabled
        if !enabled {
            pending.removeAll()
        }
        FilterRuleStore.save(storeSnapshot)
        schedulePushRules()
        updateBadge()
        if enabled && !isConnected && !connecting {
            Task { [weak self] in
                await self?.connect()
                if let self, !self.isConnected { self.scheduleReconnect() }
            }
        }
    }
}
