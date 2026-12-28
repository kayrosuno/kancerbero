import AppKit
import Foundation
import Observation
import UserNotifications
import KancerberoCore
import KancerberoFilterContract

/// UI-facing model for the network filter: rules, live flows, pending
/// approvals and the extension lifecycle.
@MainActor
@Observable
final class FilterModel {
    private(set) var rules: [FilterRule] = []
    private(set) var remembered: [RememberedDecision] = []
    private(set) var flows: [FlowRecord] = []
    private(set) var pending: [FilterRequest] = []
    /// Logical on/off switch enforced by the extension. The app-owned NE
    /// configuration stays enabled so the login item can flip this without
    /// launching the app.
    private(set) var filterActive = false
    /// Recent DNS queries captured by the extension's DNS proxy. Session-only.
    private(set) var dnsQueries: [DNSQueryRecord] = []
    /// Global override pushed to the extension; it is not a `FilterRule`.
    private(set) var blockAllNewConnections = false
    /// False when the running extension reports a different build, e.g. the
    /// app was updated but the system extension was not replaced.
    private(set) var extensionIsCurrent = true
    /// Build reported by the filter extension while answering `setRules`.
    /// Nil when the extension is not connected.
    private(set) var runningExtensionBuild: String?
    private(set) var history: [FlowRecord] = []
    private(set) var status: FilterStatus?
    private(set) var isConnected = false
    /// True while the XPC `hello` handshake is in flight, so views can disable
    /// Retry and avoid duplicate probes.
    var isConnecting: Bool { connecting }
    private(set) var isBusy = false
    private(set) var isDNSBusy = false
    var lastError: String?

    let controller = FilterController()
    let dns = DNSProxyController()

    private var client: FilterXPCClient?
    /// Requests decided locally whose confirmation from the extension has not
    /// arrived yet. Pushes generated before the decision must not resurrect them.
    private var locallyResolved: Set<UUID> = []
    private var connecting = false
    private var reconnectTask: Task<Void, Never>?
    private var reconnectBackoffTask: Task<Void, Never>?
    private var reconnectDelay: TimeInterval = FilterModel.initialReconnectDelay
    private var lastApprovalRecheck = Date.distantPast
    private var notificationAuthorized = false
    private var pushSequence = FilterPushSequenceTracker()
    private var isResyncing = false
    private var resyncRequestedWhileBusy = false
    private var resyncAttempts = 0
    private var lastResyncAt = Date.distantPast
    private var storeObserver: FilterRuleStoreObserver?

    private static let resyncMinimumInterval: TimeInterval = 2
    private static let maxResyncAttempts = 2
    private static let initialReconnectDelay: TimeInterval = 5
    private static let maximumReconnectDelay: TimeInterval = 60
    private static let maintenanceInterval: TimeInterval = 60

    /// Persisted build of the extension that was last confirmed current.
    private static let activatedExtensionBuildKey = "filter.lastActivatedExtensionBuild"
    private static let maxAutomaticExtensionUpdateAttempts = 2
    private static let automaticExtensionUpdateRetryDelay: TimeInterval = 60
    private var automaticExtensionUpdateAttempts = 0
    private var automaticExtensionUpdateBuild: String?
    private var lastAutomaticExtensionUpdateAt = Date.distantPast
    private var extensionUpdateRetryTask: Task<Void, Never>?

    /// Serializes rule pushes so two quick changes cannot arrive out of order.
    private var rulePushTask: Task<Void, Never>?

    var recentBlocks: [FlowRecord] {
        history.filter { $0.state == .denied }.prefix(20).map { $0 }
    }

    /// True when blocking is armed but the connected extension predates the
    /// feature and therefore ignores the flag.
    var blockAllNeedsExtensionUpdate: Bool {
        blockAllNewConnections && filterHealth == .running && !extensionIsCurrent
    }

    /// True when the staged extension is older than the app's bundled one.
    var extensionNeedsUpdate: Bool {
        !extensionIsCurrent && filterHealth == .running
    }

    /// True when macOS accepted the new extension but will only run it after a
    /// reboot.
    var extensionRequiresReboot: Bool { controller.requiresReboot }

    func updateExtension() {
        automaticExtensionUpdateAttempts = 0
        automaticExtensionUpdateBuild = nil
        lastAutomaticExtensionUpdateAt = .distantPast
        controller.ensureInstalled()
    }

    /// Re-submits the system-extension activation request and refreshes the
    /// shared configuration/XPC connection. Used by the App Store repair
    /// flow; it does not uninstall the extension or discard the saved rules.
    func repairExtension() async {
        KBLog.notice("filter repair requested", category: .filter)
        automaticExtensionUpdateAttempts = 0
        automaticExtensionUpdateBuild = nil
        lastAutomaticExtensionUpdateAt = .distantPast
        await refreshActivationState(recheckPending: true)
        guard controller.isSupported, !controller.requiresReboot else { return }
        if filterActive && !controller.state.isEnabled {
            controller.installAndEnable()
        } else {
            controller.ensureInstalled()
        }
        await dns.refresh()
        syncDNSContext()
        if anyCaptureEnabled, !isConnected, !connecting {
            await connect()
        }
    }

    /// Re-reads the extension/filter state and connects when possible. Setup
    /// surfaces call this while polling; with `recheckPending`, an approval
    /// that was granted outside the in-flight request gets a new activation
    /// request (throttled) so macOS can complete it.
    func refreshActivationState(recheckPending: Bool = false) async {
        if recheckPending,
           controller.state == .requiresApproval,
           !controller.requiresReboot,
           !controller.isActivating,
           Date().timeIntervalSince(lastApprovalRecheck) > 8 {
            lastApprovalRecheck = Date()
            KBLog.info("rechecking pending extension approval", category: .filter)
            controller.installAndEnable()
        } else {
            await controller.refresh(preservingPendingApproval: true)
        }
        prepareConfigurationIfNeeded()
        await dns.refresh()
        syncDNSContext()
        if controller.state.isEnabled, !isConnected, !connecting {
            await connect()
        }
    }

    /// The login item can only toggle filtering while the app-owned NE
    /// configuration is enabled. Once the extension is installed (the store
    /// exists), repair a missing configuration so the panel works with the app
    /// closed. Fresh installs still go through the setup assistant.
    private func prepareConfigurationIfNeeded() {
        guard controller.state == .disabled,
              controller.isSupported,
              controller.canInstallExtension,
              FilterRuleStore.isInitialized,
              !controller.requiresReboot,
              !controller.isActivating else { return }
        KBLog.info("preparing app-owned filter configuration for background toggle",
                   category: .filter)
        controller.installAndEnable()
    }

    var watchedCount: Int { rules.count }

    func start() {
        loadPersistence()
        storeObserver = FilterRuleStore.observe { [weak self] in
            self?.reloadFromStore()
        }
        dns.start()
        controller.onActivationOutcome = { [weak self] outcome in
            self?.handleActivationOutcome(outcome)
        }
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            guard let self else { return }
            await self.controller.refresh()
            await self.dns.refresh()
            self.syncDNSContext()
            self.evaluateAutomaticExtensionUpdate()
            if self.anyCaptureEnabled {
                if self.controller.state.isEnabled {
                    // Repair installs where the filter configuration survived
                    // but the system extension was never activated.
                    self.controller.ensureInstalled()
                }
                await self.connect()
            }
            if self.anyCaptureEnabled && !self.isConnected {
                self.scheduleReconnect()
            }
            // Low-frequency safety net for changes made outside the app (for
            // example disabling the configuration in System Settings). The
            // old 3 s loop refreshed DNS every 15 s; state changes now reconnect
            // immediately through the XPC callback and app activation.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.maintenanceInterval))
                guard !Task.isCancelled else { return }
                await self.dns.refresh()
                self.prepareConfigurationIfNeeded()
                self.syncDNSContext()
                if self.anyCaptureEnabled && !self.isConnected && !self.connecting {
                    await self.connect()
                }
            }
        }
    }

    /// Retries the extension connection with exponential backoff instead of
    /// polling. A successful connection resets the delay.
    private func scheduleReconnect() {
        guard anyCaptureEnabled, !isConnected, reconnectBackoffTask == nil else { return }
        let delay = reconnectDelay
        reconnectDelay = min(max(reconnectDelay * 2, Self.initialReconnectDelay),
                             Self.maximumReconnectDelay)
        reconnectBackoffTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.reconnectBackoffTask = nil
            guard self.anyCaptureEnabled, !self.isConnected else { return }
            if self.connecting {
                self.scheduleReconnect()
                return
            }
            await self.connect()
        }
    }

    func stop() {
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectBackoffTask?.cancel()
        reconnectBackoffTask = nil
        extensionUpdateRetryTask?.cancel()
        extensionUpdateRetryTask = nil
        controller.onActivationOutcome = nil
        storeObserver = nil
        dns.stop()
        client?.disconnect()
        client = nil
        isConnected = false
        runningExtensionBuild = nil
    }

    /// The XPC connection is shared by both providers. Connect whenever either
    /// manager is on so the app receives DNS pushes even with the filter off.
    private var anyCaptureEnabled: Bool {
        controller.state.isEnabled || dns.isManagerEnabled
    }

    // MARK: - Filter lifecycle

    func enableFilter() async {
        guard controller.isSupported else { return }
        KBLog.info("enableFilter requested state=\(controller.state.title)",
                   category: .filter)
        isBusy = true
        defer { isBusy = false }
        requestNotificationAuthorization()

        setFilterActive(true)
        switch controller.state {
        case .enabled:
            if !isConnected && !connecting {
                await connect()
            }
        case .unsupported:
            return
        case .disabled, .failed, .notInstalled, .requiresApproval, .activating:
            // Never enable NEFilterManager before macOS has activated the
            // extension. While `.activating`, this upgrades the pending
            // request's intent instead of submitting a duplicate.
            controller.installAndEnable()
        }
        syncDNSContext()
    }

    func disableFilter() async {
        KBLog.info("disableFilter requested", category: .filter)
        isBusy = true
        defer { isBusy = false }
        // Keep the NE configuration attached so the login item can turn the
        // filter back on without the app; only the logical switch changes.
        setFilterActive(false)
        locallyResolved.formUnion(pending.map(\.id))
        pending.removeAll()
        flows.removeAll()
    }

    private func setFilterActive(_ enabled: Bool) {
        guard filterActive != enabled else { return }
        filterActive = enabled
        persistSnapshot()
        schedulePushRules()
    }

    func uninstallFilter() async {
        KBLog.notice("uninstallFilter requested", category: .filter)
        isBusy = true
        defer { isBusy = false }
        // Remove the DNS proxy configuration first so it never points at a
        // bundle that is about to disappear.
        if dns.isManagerEnabled {
            await dns.disable()
        }
        await dns.removeConfiguration()
        dnsQueries.removeAll()
        setFilterActive(false)
        await controller.uninstall()
        client?.disconnect()
        client = nil
        isConnected = false
        runningExtensionBuild = nil
        extensionIsCurrent = true
        automaticExtensionUpdateAttempts = 0
        automaticExtensionUpdateBuild = nil
        extensionUpdateRetryTask?.cancel()
        extensionUpdateRetryTask = nil
        UserDefaults.standard.removeObject(forKey: Self.activatedExtensionBuildKey)
        flows.removeAll()
        pending.removeAll()
        syncDNSContext()
    }

    // MARK: - DNS capture

    /// Enables DNS capture independently of the content filter. The shared
    /// system extension must be installed first; this asks the filter
    /// controller to activate it without enabling `NEFilterManager`.
    @discardableResult
    func enableDNSCapture() async -> Bool {
        guard dns.isSupported else {
            lastError = String(localized: "This build does not carry the DNS proxy entitlement.", comment: "DNS error")
            KBLog.warning("DNS capture unsupported in this build", category: .filter)
            return false
        }
        KBLog.info("enableDNSCapture requested", category: .filter)
        isDNSBusy = true
        defer { isDNSBusy = false }

        if !controller.state.isEnabled {
            let installed = await controller.ensureExtensionInstalled()
            syncDNSContext()
            if !installed {
                return false
            }
        }

        let enabled = await dns.enable()
        if enabled {
            await connect()
        }
        syncDNSContext()
        return enabled
    }

    @discardableResult
    func disableDNSCapture() async -> Bool {
        KBLog.info("disableDNSCapture requested", category: .filter)
        isDNSBusy = true
        defer { isDNSBusy = false }
        let disabled = await dns.disable()
        syncDNSContext()
        if disabled && !controller.state.isEnabled {
            client?.disconnect()
            client = nil
            isConnected = false
            runningExtensionBuild = nil
        }
        return disabled
    }

    func retryDNSConnection() async {
        isDNSBusy = true
        defer { isDNSBusy = false }
        await dns.refresh()
        if dns.isManagerEnabled {
            await connect()
        }
        syncDNSContext()
    }

    func clearDNSQueries() {
        dnsQueries.removeAll()
        Task { [weak self] in
            guard let client = self?.client else { return }
            _ = await client.request(FilterCodec.envelope(.clearDNS))
        }
    }

    // MARK: - DNS metrics

    func dnsQueriesLastMinute(at now: Date = Date()) -> Int {
        let cutoff = now.addingTimeInterval(-60)
        return dnsQueries.reduce(0) { $0 + ($1.startedAt >= cutoff ? 1 : 0) }
    }

    var dnsUniqueDomains: Int {
        Set(dnsQueries.map(\.normalizedName)).count
    }

    var dnsFailures: Int {
        dnsQueries.reduce(0) { $0 + ($1.isFailure ? 1 : 0) }
    }

    func recentDNSQueries(limit: Int) -> [DNSQueryRecord] {
        Array(dnsQueries.prefix(limit))
    }

    func filteredDNSQueries(search: String) -> [DNSQueryRecord] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return dnsQueries }
        return dnsQueries.filter { record in
            record.normalizedName.contains(query)
                || record.processName.lowercased().contains(query)
                || record.executablePath.lowercased().contains(query)
                || record.type.lowercased().contains(query)
                || record.rcodeText.lowercased().contains(query)
                || record.answers.contains { $0.lowercased().contains(query) }
                || record.transportLabel.lowercased().contains(query)
        }
    }

    /// Feeds the DNS controller with the shared extension/XPC state.
    private func syncDNSContext() {
        dns.updateExtensionContext(
            supported: dns.isSupported,
            requiresApproval: controller.state == .requiresApproval,
            activating: controller.state == .activating || controller.isActivating,
            connected: isConnected,
            providerRunning: status?.dnsProxyRunning)
        FilterRuntimeState.publish(filterEnabled: controller.state.isEnabled,
                                   dnsEnabled: dns.isManagerEnabled,
                                   extensionBuild: runningExtensionBuild)
    }

    // MARK: - Rules

    func isWatched(_ process: KBProcessInfo) -> Bool {
        guard !process.path.isEmpty else { return false }
        return rules.contains { $0.executablePath == process.path }
    }

    func policy(for process: KBProcessInfo) -> FilterPolicy? {
        guard !process.path.isEmpty else { return nil }
        return rules.first { $0.executablePath == process.path }?.policy
    }

    func watch(_ process: KBProcessInfo) {
        guard !process.path.isEmpty else { return }
        if let index = rules.firstIndex(where: { $0.executablePath == process.path }) {
            if rules[index].policy != .ask {
                rules[index].policy = .ask
            }
        } else {
            rules.append(FilterRule(executablePath: process.path,
                                    bundleID: Bundle(path: process.path)?.bundleIdentifier,
                                    displayName: process.name,
                                    policy: .ask))
        }
        persistSnapshot()
        schedulePushRules()
    }

    func unwatch(_ process: KBProcessInfo) {
        guard !process.path.isEmpty else { return }
        removeRule(atPath: process.path)
    }

    func setPolicy(_ policy: FilterPolicy, for process: KBProcessInfo) {
        guard !process.path.isEmpty else { return }
        if let index = rules.firstIndex(where: { $0.executablePath == process.path }) {
            rules[index].policy = policy
        } else {
            rules.append(FilterRule(executablePath: process.path,
                                    bundleID: Bundle(path: process.path)?.bundleIdentifier,
                                    displayName: process.name,
                                    policy: policy))
        }
        persistSnapshot()
        schedulePushRules()
    }

    /// Changes the policy of an existing rule addressed by `FilterRule.id`.
    /// FilterRulesView has neither `KBProcessInfo` nor `AppModel`, so it
    /// cannot use the process-based overload.
    func setPolicy(_ policy: FilterPolicy, forRuleID id: FilterRule.ID) {
        guard let index = rules.firstIndex(where: { $0.id == id }),
              rules[index].policy != policy else { return }
        rules[index].policy = policy
        persistSnapshot()
        schedulePushRules()
    }

    func isWatched(path: String) -> Bool {
        rules.contains { $0.executablePath == path }
    }

    func removeRule(id: UUID) {
        guard let rule = rules.first(where: { $0.id == id }) else { return }
        removeRule(atPath: rule.executablePath)
    }

    func removeRemembered(id: UUID) {
        guard remembered.contains(where: { $0.id == id }) else { return }
        remembered.removeAll { $0.id == id }
        persistSnapshot()
        schedulePushRules()
    }

    private func removeRule(atPath path: String) {
        rules.removeAll { $0.executablePath == path }
        remembered.removeAll { $0.executablePath == path }
        persistSnapshot()
        schedulePushRules()
    }

    /// Arms or disarms the global "deny every new connection" override. It is
    /// persisted locally and pushed inside the rule snapshot; it never becomes
    /// a `FilterRule`.
    func setBlockAllNewConnections(_ enabled: Bool) {
        guard blockAllNewConnections != enabled else { return }
        blockAllNewConnections = enabled
        persistSnapshot()

        if enabled {
            // The extension resolves paused flows when it receives the flag.
            // Hide them now so an approval sheet cannot outlive the toggle and
            // ignore any push that was already in flight.
            locallyResolved.formUnion(pending.map(\.id))
            pending.removeAll()
        }
        schedulePushRules()
    }

    /// Chains each push behind the previous one: `setRules` carries the whole
    /// snapshot, so out-of-order delivery could leave the extension armed
    /// while the UI shows the opposite.
    private func schedulePushRules() {
        let previous = rulePushTask
        rulePushTask = Task { [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled else { return }
            await self.pushRules()
        }
    }

    // MARK: - Approvals

    func decide(_ request: FilterRequest,
                allow: Bool,
                remember: FilterRemember) async {
        pending.removeAll { $0.id == request.id }
        locallyResolved.insert(request.id)

        // A click can race the global block; mirror the extension and neither
        // allow nor persist a remembered decision while it is armed.
        let effectiveAllow = allow && !blockAllNewConnections
        let effectiveRemember: FilterRemember = blockAllNewConnections ? .none : remember

        if effectiveRemember != .none, !request.executablePath.isEmpty {
            // Remember an "app + destination" decision under every key the
            // endpoint can be reported with (`host:port` and `address:port`),
            // otherwise the next flow may not match and asks again.
            let keys: [String?]
            if effectiveRemember == .destination {
                let destinations = request.remote?.destinationKeys ?? []
                keys = destinations.isEmpty ? [nil] : destinations.map { Optional($0) }
            } else {
                keys = [nil]
            }
            for key in keys {
                remembered.removeAll {
                    $0.executablePath == request.executablePath && $0.destination == key
                }
                remembered.append(RememberedDecision(executablePath: request.executablePath,
                                                     destination: key,
                                                     allow: effectiveAllow))
            }
            persistSnapshot()
        }

        let message = FilterDecisionMessage(flowID: request.id,
                                            allow: effectiveAllow,
                                            remember: effectiveRemember,
                                            destinationKey: request.remote?.destinationKey,
                                            destinationKeys: request.remote?.destinationKeys,
                                            executablePath: request.executablePath)
        _ = await client?.request(FilterCodec.envelope(.decide, value: message))
        if effectiveRemember != .none {
            schedulePushRules()
        }
    }

    // MARK: - Connection

    func connect() async {
        guard !connecting else { return }
        connecting = true
        defer { connecting = false }

        client?.disconnect()
        runningExtensionBuild = nil
        pushSequence.reset()
        isResyncing = false
        resyncRequestedWhileBusy = false
        resyncAttempts = 0
        lastResyncAt = .distantPast
        let client = FilterXPCClient()
        client.configure(
            onPush: { [weak self] push in
                self?.apply(push)
            },
            onConnectionChange: { [weak self] connected in
                guard let self else { return }
                let changed = self.isConnected != connected
                self.isConnected = connected
                if !connected {
                    self.runningExtensionBuild = nil
                    self.pushSequence.reset()
                    self.isResyncing = false
                    self.resyncRequestedWhileBusy = false
                    self.scheduleReconnect()
                } else {
                    self.reconnectDelay = Self.initialReconnectDelay
                    self.reconnectBackoffTask?.cancel()
                    self.reconnectBackoffTask = nil
                }
                if changed {
                    KBLog.notice("filter XPC \(connected ? "connected" : "disconnected")",
                                 category: .xpc)
                }
                self.syncDNSContext()
            },
            onDecodeFailure: { [weak self] in
                self?.requestSnapshotResync()
            }
        )
        self.client = client

        guard await client.connect() else {
            isConnected = false
            syncDNSContext()
            scheduleReconnect()
            return
        }
        isConnected = true
        reconnectDelay = Self.initialReconnectDelay
        reconnectBackoffTask?.cancel()
        reconnectBackoffTask = nil
        syncDNSContext()
        if FilterRuleStore.isInitialized {
            await pushRules()
        }

        if let snapshot = await fetchSnapshot(client: client) {
            if !applySnapshot(snapshot, from: client) {
                requestSnapshotResync()
            }
        } else {
            requestSnapshotResync()
        }
    }

    private func fetchSnapshot(client: FilterXPCClient) async -> FilterSnapshot? {
        guard let reply = await client.request(FilterCodec.envelope(.snapshotRequest)),
              let envelope = try? FilterCodec.decodeEnvelope(reply) else { return nil }
        return try? FilterCodec.decodePayload(FilterSnapshot.self, from: envelope)
    }

    /// Returns false when a push newer than the snapshot was already applied.
    private func applySnapshot(_ snapshot: FilterSnapshot,
                               from client: FilterXPCClient) -> Bool {
        guard self.client === client else { return true }
        if let sequence = snapshot.sequence, let last = pushSequence.last, sequence < last {
            return false
        }
        apply(snapshot)
        if let sequence = snapshot.sequence {
            pushSequence.reset(to: sequence)
        }
        return true
    }

    private func requestSnapshotResync() {
        if isResyncing {
            resyncRequestedWhileBusy = true
            return
        }
        guard client != nil else { return }
        isResyncing = true
        Task { [weak self] in
            guard let self else { return }
            let wait = Self.resyncMinimumInterval
                - Date().timeIntervalSince(self.lastResyncAt)
            if wait > 0 {
                try? await Task.sleep(for: .seconds(wait))
            }
            guard let client = self.client, client.isConnected else {
                self.isResyncing = false
                return
            }
            self.lastResyncAt = Date()
            // Gaps seen while waiting are covered by this snapshot; only gaps
            // during the round trip need another pass.
            self.resyncRequestedWhileBusy = false
            let snapshot = await self.fetchSnapshot(client: client)
            let applied = snapshot.map { self.applySnapshot($0, from: client) } ?? false
            self.isResyncing = false
            if applied {
                self.resyncAttempts = 0
                if self.resyncRequestedWhileBusy {
                    self.requestSnapshotResync()
                }
            } else if self.resyncAttempts < Self.maxResyncAttempts {
                self.resyncAttempts += 1
                self.requestSnapshotResync()
            } else {
                self.resyncAttempts = 0
                KBLog.error("filter snapshot resync retries exhausted", category: .xpc)
            }
        }
    }

    private func pushRules() async {
        guard let client, client.isConnected else { return }
        let snapshot = FilterRuleSnapshot(rules: rules,
                                          remembered: remembered,
                                          blockAllNewConnections: blockAllNewConnections,
                                          filterActive: filterActive)
        guard let reply = await client.request(FilterCodec.envelope(.setRules, value: snapshot)),
              let envelope = try? FilterCodec.decodeEnvelope(reply),
              let ack = try? FilterCodec.decodePayload(FilterAck.self, from: envelope),
              ack.ok else { return }
        // Compare against the build of the filter embedded in this app, not the
        // app's own build (which changes on every host build).
        let expected = FilterVersion.expectedBuild
        extensionIsCurrent = ack.message == expected
        runningExtensionBuild = ack.message
        if extensionIsCurrent {
            recordActivatedExtensionBuild(expected)
        } else {
            requestAutomaticExtensionUpdate(
                reason: "running extension build \(ack.message) differs from \(expected)")
        }
    }

    // MARK: - Automatic extension updates

    private func recordActivatedExtensionBuild(_ build: String) {
        guard !build.isEmpty else { return }
        UserDefaults.standard.set(build, forKey: Self.activatedExtensionBuildKey)
    }

    /// At launch, replace a previously activated extension when the app bundle
    /// brought a newer build. Skipped when the extension was never used or when
    /// macOS already staged the update for a reboot.
    private func evaluateAutomaticExtensionUpdate() {
        let expected = FilterVersion.expectedBuild
        guard !expected.isEmpty,
              controller.canInstallExtension,
              !controller.requiresReboot else { return }
        let stored = UserDefaults.standard.string(forKey: Self.activatedExtensionBuildKey)
        let previouslyUsed = stored != nil || anyCaptureEnabled || FilterRuleStore.isInitialized
        guard previouslyUsed else { return }
        if let stored, !stored.isEmpty, stored != expected {
            requestAutomaticExtensionUpdate(
                reason: "stored extension build \(stored) differs from \(expected)")
        } else if stored == nil, controller.state.isEnabled {
            requestAutomaticExtensionUpdate(
                reason: "enabled filter configuration without a recorded extension build")
        }
    }

    private func requestAutomaticExtensionUpdate(reason: String) {
        let expected = FilterVersion.expectedBuild
        guard !expected.isEmpty,
              controller.canInstallExtension,
              !controller.requiresReboot,
              !controller.isActivating else { return }
        if automaticExtensionUpdateBuild != expected {
            automaticExtensionUpdateBuild = expected
            automaticExtensionUpdateAttempts = 0
            lastAutomaticExtensionUpdateAt = .distantPast
        }
        guard automaticExtensionUpdateAttempts < Self.maxAutomaticExtensionUpdateAttempts else {
            return
        }
        let now = Date()
        if automaticExtensionUpdateAttempts > 0,
           now.timeIntervalSince(lastAutomaticExtensionUpdateAt)
               < Self.automaticExtensionUpdateRetryDelay - 1 {
            scheduleExtensionUpdateRetryIfNeeded()
            return
        }
        automaticExtensionUpdateAttempts += 1
        lastAutomaticExtensionUpdateAt = now
        KBLog.notice("automatic filter extension update attempt "
                     + "\(self.automaticExtensionUpdateAttempts) reason=\(reason)",
                     category: .filter)
        controller.ensureInstalled()
    }

    private func scheduleExtensionUpdateRetryIfNeeded() {
        guard automaticExtensionUpdateAttempts < Self.maxAutomaticExtensionUpdateAttempts,
              automaticExtensionUpdateBuild == FilterVersion.expectedBuild,
              !controller.requiresReboot,
              !controller.isActivating else { return }
        extensionUpdateRetryTask?.cancel()
        extensionUpdateRetryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.automaticExtensionUpdateRetryDelay))
            guard !Task.isCancelled else { return }
            self?.requestAutomaticExtensionUpdate(reason: "retry after failure")
        }
    }

    private func handleActivationOutcome(_ outcome: FilterController.ActivationOutcome) {
        switch outcome {
        case .completed:
            KBLog.notice("filter extension activation completed; reconnecting",
                         category: .filter)
            automaticExtensionUpdateAttempts = 0
            automaticExtensionUpdateBuild = nil
            lastAutomaticExtensionUpdateAt = .distantPast
            extensionUpdateRetryTask?.cancel()
            extensionUpdateRetryTask = nil
            recordActivatedExtensionBuild(FilterVersion.expectedBuild)
            Task { [weak self] in
                await self?.refreshAfterExtensionActivation()
            }
        case .willCompleteAfterReboot:
            automaticExtensionUpdateAttempts = Self.maxAutomaticExtensionUpdateAttempts
            extensionUpdateRetryTask?.cancel()
            extensionUpdateRetryTask = nil
            KBLog.warning("filter extension update requires a reboot", category: .filter)
        case .requiresApproval:
            automaticExtensionUpdateAttempts = Self.maxAutomaticExtensionUpdateAttempts
            extensionUpdateRetryTask?.cancel()
            extensionUpdateRetryTask = nil
            KBLog.notice("filter extension update requires user approval", category: .filter)
        case .failed(let message):
            KBLog.error("filter extension update failed: \(message)", category: .filter)
            scheduleExtensionUpdateRetryIfNeeded()
        }
    }

    private func refreshAfterExtensionActivation() async {
        await controller.refresh()
        syncDNSContext()
        guard anyCaptureEnabled else { return }
        client?.disconnect()
        client = nil
        isConnected = false
        runningExtensionBuild = nil
        if !connecting {
            await connect()
        }
    }

    // MARK: - Applying extension state

    private func apply(_ snapshot: FilterSnapshot) {
        status = snapshot.status
        if !snapshot.status.version.isEmpty,
           !FilterVersion.expectedMarketing.isEmpty,
           snapshot.status.version != FilterVersion.expectedMarketing,
           runningExtensionBuild == nil {
            extensionIsCurrent = false
            requestAutomaticExtensionUpdate(
                reason: "running extension version \(snapshot.status.version) differs from \(FilterVersion.expectedMarketing)")
        }
        if !FilterRuleStore.isInitialized || rules.isEmpty {
            rules = snapshot.rules
            remembered = snapshot.remembered
            if !FilterRuleStore.isInitialized,
               let active = snapshot.status.filterActive {
                filterActive = active
            }
            persistSnapshot(postNotification: false)
        }
        flows = snapshot.flows
        // The snapshot is authoritative: if the extension still lists a request,
        // the decision never reached it and it must be shown again.
        locallyResolved.removeAll()
        pending = snapshot.pending
        history = Array(snapshot.history.reversed())
        dnsQueries = Array((snapshot.dnsQueries ?? [])
            .sorted { $0.startedAt > $1.startedAt }
            .prefix(500))
        announcePendingIfNeeded()
        syncDNSContext()
    }

    private func apply(_ push: FilterPush) {
        if pushSequence.observe(push.sequence) {
            KBLog.notice("filter push sequence gap; requesting snapshot", category: .xpc)
            requestSnapshotResync()
        }
        var dnsContextChanged = false
        if let status = push.status {
            let previous = self.status
            dnsContextChanged = previous?.dnsProxyRunning != status.dnsProxyRunning
                || previous?.filterActive != status.filterActive
            if previous != status {
                self.status = status
            }
        }

        for request in push.pending {
            // Ignore stale pushes that still list requests already decided here;
            // the extension confirms them through `resolved`.
            guard !locallyResolved.contains(request.id) else { continue }
            if let index = pending.firstIndex(where: { $0.id == request.id }) {
                if pending[index] != request { pending[index] = request }
            } else {
                pending.append(request)
            }
        }
        let resolved = Set(push.resolved)
        if !resolved.isEmpty {
            pending.removeAll { resolved.contains($0.id) }
            locallyResolved.subtract(resolved)
        }

        for flow in push.flows {
            if let index = flows.firstIndex(where: { $0.id == flow.id }) {
                if flows[index] != flow { flows[index] = flow }
            } else {
                flows.append(flow)
            }
        }
        let removed = Set(push.removedFlows)
        if !removed.isEmpty {
            flows.removeAll { removed.contains($0.id) }
        }

        if let removedDNS = push.removedDNS, !removedDNS.isEmpty {
            let removedIDs = Set(removedDNS)
            dnsQueries.removeAll { removedIDs.contains($0.id) }
        }
        if let updates = push.dns, !updates.isEmpty {
            for record in updates {
                if let index = dnsQueries.firstIndex(where: { $0.id == record.id }) {
                    dnsQueries[index] = record
                } else {
                    dnsQueries.append(record)
                }
            }
            dnsQueries.sort { $0.startedAt > $1.startedAt }
            if dnsQueries.count > 500 {
                dnsQueries.removeLast(dnsQueries.count - 500)
            }
        }

        if !push.history.isEmpty {
            history.insert(contentsOf: push.history.reversed(), at: 0)
            if history.count > 200 {
                history.removeLast(history.count - 200)
            }
        }

        if !push.pending.isEmpty {
            announcePendingIfNeeded()
        }
        if dnsContextChanged {
            syncDNSContext()
        }
    }

    private func announcePendingIfNeeded() {
        guard !pending.isEmpty, !NSApp.isActive else { return }
        NSApp.activate(ignoringOtherApps: true)
        NSApp.requestUserAttention(.criticalRequest)
        postNotification()
    }

    private func requestNotificationAuthorization() {
        guard !notificationAuthorized else { return }
        notificationAuthorized = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func postNotification() {
        guard !pending.isEmpty else { return }
        let content = UNMutableNotificationContent()
        if let request = pending.first {
            let destination = request.remote?.display
                ?? String(localized: "the network", comment: "Network destination")
            content.title = String(localized: "Network connection waiting", comment: "Notification title")
            content.body = String(
                localized: "\(request.processName) wants to connect to \(destination)",
                comment: "Notification body")
        } else {
            content.title = String(localized: "Network connection waiting", comment: "Notification title")
        }
        content.sound = .default
        let notification = UNNotificationRequest(identifier: "kancerbero-filter-pending-\(UUID().uuidString)",
                                                 content: content,
                                                 trigger: nil)
        UNUserNotificationCenter.current().add(notification)
    }

    // MARK: - Persistence

    private func loadPersistence() {
        FilterRuleStore.migrateFromLegacyIfNeeded()
        FilterRuleStore.migrateFilterActiveIfNeeded()
        if let payload = FilterRuleStore.load() {
            rules = payload.snapshot.rules
            remembered = payload.snapshot.remembered
            blockAllNewConnections = payload.snapshot.blockAllNewConnections
            filterActive = payload.snapshot.filterActive
        } else {
            // Debug/ad-hoc fallback when no shared suite is available yet.
            let defaults = UserDefaults.standard
            if let data = defaults.data(forKey: FilterRuleStore.legacyRulesKey),
               let value = try? JSONDecoder().decode([FilterRule].self, from: data) {
                rules = value
            }
            if let data = defaults.data(forKey: FilterRuleStore.legacyRememberedKey),
               let value = try? JSONDecoder().decode([RememberedDecision].self, from: data) {
                remembered = value
            }
            blockAllNewConnections = defaults.bool(forKey: FilterRuleStore.legacyBlockAllKey)
        }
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
        var activeChanged = false
        if payload.snapshot.filterActive != filterActive {
            filterActive = payload.snapshot.filterActive
            activeChanged = true
        }
        if activeChanged {
            if !filterActive {
                locallyResolved.formUnion(pending.map(\.id))
                pending.removeAll()
                flows.removeAll()
            }
            // The login item may have toggled while disconnected; make sure
            // the extension has the latest snapshot.
            if isConnected {
                schedulePushRules()
            }
        }
    }

    private func persistSnapshot(postNotification: Bool = true) {
        FilterRuleStore.save(FilterRuleSnapshot(rules: rules,
                                                remembered: remembered,
                                                blockAllNewConnections: blockAllNewConnections,
                                                filterActive: filterActive),
                             postNotification: postNotification)
    }
}
