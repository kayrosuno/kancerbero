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
    var lastError: String?

    private var client: FilterXPCClient?
    private var reconnectTask: Task<Void, Never>?
    private var rulePushTask: Task<Void, Never>?
    private var storeObserver: DarwinNotificationObserver?
    private var runtimeObserver: DarwinNotificationObserver?
    private var legacyCleanupDone = false
    private var connecting = false
    private var lastSnapshotRequest = Date.distantPast

    private static let snapshotMinimumInterval: TimeInterval = 1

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
        guard reconnectTask == nil else { return }
        loadStore()
        reloadRuntimeState()
        storeObserver = FilterRuleStore.observe { [weak self] in
            self?.reloadFromStore()
        }
        runtimeObserver = FilterRuntimeState.observe { [weak self] in
            self?.reloadRuntimeState()
        }

        reconnectTask = Task { [weak self] in
            guard let self else { return }
            await self.cleanupLegacyOwnershipIfNeeded()
            if self.anyConfigEnabled {
                await self.connect()
            }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                self.reloadRuntimeState()
                if self.anyConfigEnabled && !self.isConnected && !self.connecting {
                    await self.connect()
                }
            }
        }
    }

    func stop() {
        reconnectTask?.cancel()
        reconnectTask = nil
        storeObserver = nil
        runtimeObserver = nil
        client?.disconnect()
        client = nil
        isConnected = false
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
        filterConfigEnabled = FilterRuntimeState.filterEnabled
        dnsConfigEnabled = FilterRuntimeState.dnsEnabled
        if let build = FilterRuntimeState.extensionBuild {
            runningExtensionBuild = build
        }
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
        }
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
                self.isConnected = connected
                if !connected { self.runningExtensionBuild = nil }
            })
        self.client = client

        guard await client.connect() else {
            isConnected = false
            return
        }
        isConnected = true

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
        status = snapshot.status
        pending = snapshot.pending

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
    }

    private func apply(_ push: FilterPush) {
        if let status = push.status {
            self.status = status
            if status.ruleCount != rules.count {
                requestSnapshotSoon()
            }
        }
        if !push.pending.isEmpty || !push.resolved.isEmpty {
            let resolved = Set(push.resolved)
            if !resolved.isEmpty {
                pending.removeAll { resolved.contains($0.id) }
            }
            for request in push.pending {
                if let index = pending.firstIndex(where: { $0.id == request.id }) {
                    pending[index] = request
                } else {
                    pending.append(request)
                }
            }
        }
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
    }

    func decide(_ request: FilterRequest, allow: Bool) async {
        pending.removeAll { $0.id == request.id }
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
    }

    func removeRule(id: FilterRule.ID) {
        guard let rule = rules.first(where: { $0.id == id }) else { return }
        rules.removeAll { $0.executablePath == rule.executablePath }
        remembered.removeAll { $0.executablePath == rule.executablePath }
        FilterRuleStore.save(storeSnapshot)
        schedulePushRules()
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
        if enabled && !isConnected && !connecting {
            Task { [weak self] in
                await self?.connect()
            }
        }
    }
}
