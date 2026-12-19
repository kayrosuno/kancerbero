import AppKit
import Foundation
import Observation
import KancerberoFilterContract

/// State for the login-item menu bar agent. It talks to the same system
/// extension as the app and keeps the connection alive while the agent runs,
/// so "ask" flows still have a client when Kancerbero.app is closed.
///
/// NE preferences are per signing app. Until the helper-owned configuration
/// migration is validated with a signed build, the app remains the owner of
/// `NEFilterManager`/`NEDNSProxyManager` and publishes its runtime state; the
/// agent mirrors it and routes power changes back to the app.
@MainActor
@Observable
final class MenuBarAgentModel {
    private(set) var rules: [FilterRule] = []
    private(set) var remembered: [RememberedDecision] = []
    private(set) var pending: [FilterRequest] = []
    private(set) var status: FilterStatus?
    private(set) var blockAllNewConnections = false
    private(set) var isConnected = false
    private(set) var runningExtensionBuild: String?
    private(set) var filterConfigEnabled = false
    private(set) var dnsConfigEnabled = false
    var lastError: String?

    private var client: FilterXPCClient?
    private let controller = FilterController(host: .loginItem)
    private var reconnectTask: Task<Void, Never>?
    private var rulePushTask: Task<Void, Never>?
    private var storeObserver: DarwinNotificationObserver?
    private var runtimeObserver: DarwinNotificationObserver?
    private var powerObserver: DarwinNotificationObserver?
    private var connecting = false
    private var lastSnapshotRequest = Date.distantPast

    private static let snapshotMinimumInterval: TimeInterval = 1

    var filterHealth: FilterHealth {
        guard filterConfigEnabled else { return .disabled }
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
        filterConfigEnabled || dnsConfigEnabled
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
        powerObserver = DarwinNotificationObserver(
            name: FilterPowerRequest.requestNotification
        ) { [weak self] in
            self?.handlePowerRequest()
        }

        reconnectTask = Task { [weak self] in
            guard let self else { return }
            if FilterOwnership.isAgentOwned {
                await self.refreshOwnedFilter(applyDesired: true)
            }
            if self.anyConfigEnabled {
                await self.connect()
            }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if FilterOwnership.isAgentOwned {
                    await self.refreshOwnedFilter(applyDesired: false)
                }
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

    /// Bundle that embeds the filter extension. The login item runs from
    /// `Kancerbero.app/Contents/Library/LoginItems/KancerberoMenuBar.app`, so
    /// ascending four levels reaches the host app. A standalone helper (e.g.
    /// launched from a test build directory) falls back to LaunchServices.
    private var extensionHostBundleURL: URL {
        let ownBundle = Bundle.main.bundleURL
        let enclosingApp = ownBundle
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let enclosingExtension = ExtensionEntitlements.extensionURL(
            bundleIdentifier: FilterXPCNames.extensionBundleIdentifier,
            in: enclosingApp)
        if FileManager.default.fileExists(atPath: enclosingExtension.path) {
            return enclosingApp
        }
        return NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "uno.kayros.kancerbero") ?? ownBundle
    }

    private var extensionInstalled: Bool {
        FileManager.default.fileExists(
            atPath: ExtensionEntitlements.extensionURL(
                bundleIdentifier: FilterXPCNames.extensionBundleIdentifier,
                in: extensionHostBundleURL).path)
    }

    private func refreshOwnedFilter(applyDesired: Bool) async {
        await controller.refresh()
        if applyDesired,
           !controller.state.isEnabled,
           FilterOwnership.desiredEnabled,
           extensionInstalled {
            await controller.enable()
        }
        filterConfigEnabled = controller.state.isEnabled
        FilterRuntimeState.publish(
            filterEnabled: controller.state.isEnabled,
            dnsEnabled: FilterRuntimeState.dnsEnabled,
            extensionBuild: runningExtensionBuild ?? FilterRuntimeState.extensionBuild)
    }

    private func publishOwnedFilterState() {
        FilterRuntimeState.publish(
            filterEnabled: controller.state.isEnabled,
            dnsEnabled: FilterRuntimeState.dnsEnabled,
            extensionBuild: runningExtensionBuild ?? FilterRuntimeState.extensionBuild)
    }

    private func handlePowerRequest() {
        guard FilterOwnership.isAgentOwned,
              let enabled = FilterPowerRequest.consume() else { return }
        Task { [weak self] in
            await self?.applyOwnedFilter(enabled)
        }
    }

    private func applyOwnedFilter(_ enabled: Bool) async {
        guard controller.isSupported else {
            openRoute(.setup)
            return
        }
        if enabled && !extensionInstalled {
            openRoute(.setup)
            return
        }
        await controller.refresh()
        if enabled {
            if !controller.state.isEnabled {
                await controller.enable()
            }
        } else {
            await controller.disable()
        }
        FilterOwnership.setDesiredEnabled(controller.state.isEnabled)
        filterConfigEnabled = controller.state.isEnabled
        publishOwnedFilterState()
        if filterConfigEnabled {
            if !isConnected && !connecting {
                await connect()
            }
        } else if !dnsConfigEnabled {
            client?.disconnect()
            client = nil
            isConnected = false
        }
    }

    private func reloadRuntimeState() {
        if FilterOwnership.isAgentOwned {
            filterConfigEnabled = controller.state.isEnabled
            if controller.state.isEnabled != FilterRuntimeState.filterEnabled {
                publishOwnedFilterState()
            }
        } else {
            filterConfigEnabled = FilterRuntimeState.filterEnabled
        }
        dnsConfigEnabled = FilterRuntimeState.dnsEnabled
        if let build = FilterRuntimeState.extensionBuild {
            runningExtensionBuild = build
        }
    }

    private func loadStore() {
        guard let payload = FilterRuleStore.load() else { return }
        rules = payload.snapshot.rules
        remembered = payload.snapshot.remembered
        blockAllNewConnections = payload.snapshot.blockAllNewConnections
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
    }

    private var storeSnapshot: FilterRuleSnapshot {
        FilterRuleSnapshot(rules: rules,
                           remembered: remembered,
                           blockAllNewConnections: blockAllNewConnections)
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

    func setFilterEnabled(_ enabled: Bool) {
        lastError = nil
        if FilterOwnership.isAgentOwned {
            Task { [weak self] in
                await self?.applyOwnedFilter(enabled)
            }
        } else {
            AppLauncher.setFilterEnabled(enabled)
        }
    }
}
