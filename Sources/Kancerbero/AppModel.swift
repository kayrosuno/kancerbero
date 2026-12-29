import AppKit
import Foundation
import Observation
import os
import ServiceManagement
import SwiftUI
import KancerberoCore

@MainActor
@Observable
final class AppModel {
    var interfaces: [KBInterfaceInfo] = []
    var interfaceRates: [UInt32: KBRates] = [:]
    var processes: [KBProcessInfo] = []
    var sources: [KBNStatSource] = []
    /// Session-only history of connections that disappeared between samples.
    private(set) var connectionHistory: [ProcessConnectionHistoryEntry] = []
    var mode: KBMode = .localDegraded
    var privcheck: Int32 = -1
    var lastError: String?
    var lastUpdate: Date?
    var isPaused = false {
        didSet {
            guard oldValue != isPaused else { return }
            if !isPaused && !usingDaemon {
                wakeRefreshLoop()
            }
        }
    }
    var interval: TimeInterval = KBPreferences.startupInterval {
        didSet {
            guard oldValue != interval else { return }
            // Keep the collected history: samples carry their own timestamps,
            // so the chart's time axis stays correct across cadence changes.
            syncDaemonSubscription(force: true)
            if !usingDaemon {
                wakeRefreshLoop()
            }
        }
    }
    var usingDaemon = false
    var daemonVersion: String?
    var daemonBuild: String?
    /// True while the app is replacing an older running daemon after an update.
    var daemonNeedsUpdate = false
    var daemonUpdateMessage: String?
    /// The connected daemon advertises `trashItems`. Older daemons decode the
    /// capability as nil, which reads as false here.
    var daemonSupportsTrash = false
    /// The connected daemon handles privileged process signals.
    var daemonSupportsKill = false
    /// The connected daemon can unlock encrypted APFS volumes.
    var daemonSupportsUnlock = false
    /// TCC Full Disk Access for this process. Independent from `hasFullDataAccess`
    /// (which describes root/daemon access) and refreshed on demand.
    private(set) var fullDiskAccess: KBFullDiskAccessStatus = .unknown
    var rxHistory: [Double] = []
    var txHistory: [Double] = []
    /// Packet-rate histories, aligned tick-by-tick with the byte histories.
    var rxPacketHistory: [Double] = []
    var txPacketHistory: [Double] = []
    /// Timestamps of the traffic samples, parallel to `rxHistory`/`txHistory`.
    var sampleDates: [Date] = []
    var systemDaemons: [KBDaemonService] = []
    var localDaemons: [KBDaemonService] = []
    var daemonServicesError: String?
    var daemonLastUpdate: Date?
    var daemonActionInFlight = false
    var daemonActionMessage: String?
    var daemonIsRoot = false
    var socketInventory: KBSocketInventory?
    var processInventory: [ProcessInventoryRow] = []
    var hostMetrics: KBHostMetrics?
    var cpuProcessRows: [CPUProcessRow] = []
    /// Rows shown by the process tables (CPU, Memory, Energy, Disk I/O).
    /// With hundreds of processes SwiftUI's NSTableView recalculates automatic
    /// row heights on every change, so the table refreshes at a calmer cadence
    /// while the collector, histories and summary cards stay on the user's
    /// interval.
    private(set) var processTableRows: [CPUProcessRow] = []
    var userNames: [UInt32: String] = [:]
    /// Session-only reverse-DNS cache keyed by the address exactly as it
    /// appears in `KBEndpoint.address` / `FilterEndpoint.address`. Misses are
    /// cached separately so a failed PTR query is not retried every tick.
    private(set) var hostNames: [String: String] = [:]
    var cpuUsageHistory: [Double] = []
    var cpuUserHistory: [Double] = []
    var cpuSystemHistory: [Double] = []
    var cpuNiceHistory: [Double] = []
    /// Recent per-core usage, indexed by `KBCoreCPU.index`. Each row is a
    /// ring-trimmed history used by the Cores card equalizer.
    private(set) var coreUsageHistory: [[Double]] = []
    var loadHistory: [Double] = []
    var threadHistory: [Double] = []
    var memoryUsageHistory: [Double] = []
    /// Stacked composition history as percentages of physical memory. The five
    /// arrays are appended together so their indices stay aligned.
    var memoryAppHistory: [Double] = []
    var memoryWiredHistory: [Double] = []
    var memoryCompressedHistory: [Double] = []
    var memoryCachedHistory: [Double] = []
    var memoryFreeHistory: [Double] = []
    /// style memory pressure (0...100) and raw kernel level.
    var memoryPressureHistory: [Int] = []
    var memoryPressureLevelHistory: [Int] = []
    var gpuUsageHistory: [Double] = []
    var energyUsageHistory: [Double] = []
    var wakeupHistory: [Double] = []
    /// Twelve-hour battery charge graph from libsystemstats
    /// Monitor's Energy tab shows it. Refreshed at most once a minute.
    var batteryChargeGraph: KBBatteryChargeGraph?
    var diskReadRate: Double = 0
    var diskWriteRate: Double = 0
    var diskReadOpsRate: Double = 0
    var diskWriteOpsRate: Double = 0
    var diskReadHistory: [Double] = []
    var diskWriteHistory: [Double] = []
    var diskReadOpsHistory: [Double] = []
    var diskWriteOpsHistory: [Double] = []
    var diskReadTotalBytes: UInt64 = 0
    var diskWriteTotalBytes: UInt64 = 0
    var diskReadOperationsTotal: UInt64 = 0
    var diskWriteOperationsTotal: UInt64 = 0
    /// Baselines for the disk I/O rates (host-wide, no privileges).
    private var previousDiskIO: DiskIOReading?
    /// Baselines for the per-process disk fallback used with old daemons.
    private var previousProcessIO: [KBProcessKey: (read: UInt64, written: UInt64)] = [:]
    /// Baselines for the local energy fallback used with old daemons.
    private var previousProcessEnergy: [KBProcessKey: (energy: UInt64, wakeups: UInt64)] = [:]
    /// Baselines for the local GPU fallback used with old daemons.
    private var previousProcessGPU: [KBProcessKey: UInt64] = [:]
    private var daemonUpdateRestartInFlight = false
    var serviceStatus: SMAppService.Status = .notRegistered
    var serviceError: String?
    /// True when SMAppService rejected registration because macOS disabled the
    /// background item. The UI then sends the user to Login Items instead of
    /// offering another register attempt.
    var serviceNeedsApproval = false
    var serviceActionInFlight = false

    var menuBarServiceStatus: SMAppService.Status = .notRegistered
    var menuBarServiceError: String?
    var menuBarServiceNeedsApproval = false
    var menuBarServiceActionInFlight = false

    static let menuBarServiceIdentifier = "uno.kayros.kancerbero.menubar"

    private var serviceStatusLabel: String {
        switch serviceStatus {
        case .notRegistered: return "notRegistered"
        case .enabled: return "enabled"
        case .requiresApproval: return "requiresApproval"
        case .notFound: return "notFound"
        @unknown default: return "unknown"
        }
    }
    /// Whether a `KancerberoDaemon` process is visible in the process table.
    /// `SMAppService.Status.enabled` only means "registered and eligible to
    /// run"; a job whose signature is rejected never becomes a process.
    var daemonProcessRunning = false
    var daemonProcessPID: Int32?
    /// Last XPC connection failure, surfaced in System status instead of being
    /// silently swallowed by the retry loop.
    var daemonConnectionError: String?
    /// True when the daemon snapshot is missing processes that macOS sees
    /// (typically because an older daemon truncated the list).
    var daemonProcessesIncomplete = false
    var daemonReportedProcessCount = 0
    var daemonLocalProcessCount = 0
    private var daemonIncompleteStreak = 0
    private var daemonCompleteStreak = 0

    var daemonEntries: [DaemonListEntry] {
        DaemonDeduplicator.entries(system: systemDaemons, local: localDaemons)
    }

    var allDaemons: [KBDaemonService] {
        daemonEntries.map(\.service)
    }

    var canControlSystem: Bool { usingDaemon && daemonIsRoot }

    var isLive: Bool {
        guard let lastUpdate else { return false }
        return Date().timeIntervalSince(lastUpdate) < max(3.0, interval * 2.5)
    }

    /// Live/paused/loading/unavailable state shared by the sidebar header,
    /// status bar and statistics cards.
    var liveStatus: LiveStatus {
        if isPaused { return .paused }
        if isLive { return .live }
        if lastUpdate == nil {
            return lastError == nil ? .loading : .unavailable
        }
        if lastError != nil { return .unavailable }
        return .paused
    }

    private let collector = CollectionActor()
    private var daemonSource: DaemonMetricsSource?
    private var signalingKeys: Set<KBProcessKey> = []
    private var task: Task<Void, Never>?
    private var sleepTask: Task<Void, Never>?
    private var batteryGraphFetchedAt = Date.distantPast
    private var batteryGraphFetchInFlight = false
    /// Section the dashboard is showing. Drives `collectionNeeds` so a tick
    /// does not pay for the GPU registry, the power assertions or the socket
    /// scan while a view that does not display them is on screen.
    @ObservationIgnored private var visibleSection: AppSection = .networking
    /// Hide/unhide and window visibility notifications that wake the sleep so a
    /// visibility change is reflected without waiting for the background tick.
    @ObservationIgnored private var visibilityObservers: [NSObjectProtocol] = []
    /// Last interval and needs sent to the daemon, so an unchanged state does
    /// not resubscribe on every tick.
    @ObservationIgnored private var lastSubscribedInterval: TimeInterval = 0
    @ObservationIgnored private var lastSubscribedNeeds: KBCollectionNeeds?
    /// Cadence the local collector used for the current tick, so rate
    /// validation uses the real sleep interval also in the 10 s background mode.
    @ObservationIgnored private var localCadence: TimeInterval = KBPreferences.startupIntervalDefault
    @ObservationIgnored private var lastServiceStatusRefresh = Date.distantPast
    @ObservationIgnored private var lastProcessTableRowsAt = Date.distantPast
    @ObservationIgnored private var lastProcessTableRowsSection: AppSection?
    /// Set by `DockIconController.start(model:)`; updated once per applied
    /// snapshot instead of polling the style on a timer.
    @ObservationIgnored weak var dockIconController: DockIconController?
    /// Bumped for every `apply` so a slow off-main computation drops its result
    /// when a newer snapshot already landed.
    @ObservationIgnored private var applySequence: UInt64 = 0
    private static let daemonServicePlist = "uno.kayros.kancerbero.daemon.service.plist"

    private var daemonService: SMAppService {
        .daemon(plistName: Self.daemonServicePlist)
    }

    private var menuBarService: SMAppService {
        .loginItem(identifier: Self.menuBarServiceIdentifier)
    }

    private var menuBarHelperURL: URL {
        Bundle.main.bundleURL
            .appendingPathComponent("Contents/Library/LoginItems", isDirectory: true)
            .appendingPathComponent("KancerberoMenuBar.app", isDirectory: true)
    }

    private var menuBarHelperExecutableURL: URL {
        menuBarHelperURL
            .appendingPathComponent("Contents/MacOS", isDirectory: true)
            .appendingPathComponent("KancerberoMenuBar")
    }

    var menuBarHelperPresent: Bool {
        FileManager.default.isExecutableFile(atPath: menuBarHelperExecutableURL.path)
    }

    /// Registration is only meaningful from an installed, signed app (the same
    /// rule as the daemon). Debug builds run the helper manually for UI tests.
    private var menuBarRegistrationAllowed: Bool {
        #if DEBUG
        return false
        #else
        return appIsInApplications
        #endif
    }

    var canManageMenuBarService: Bool {
        menuBarRegistrationAllowed && menuBarHelperPresent
    }

    var menuBarServiceDesired: Bool {
        UserDefaults.standard.object(forKey: KBPreferences.menuBarIconKey) as? Bool ?? true
    }
    private enum SampleSource {
        case local
        case daemon
    }

    private var previousSourceCounters: [String: KBCounters] = [:]
    private var previousInterfaceCounters: [UInt32: KBCounters] = [:]
    private var previousTimestamp: UInt64 = 0
    private var lastSampleSource: SampleSource?
    @ObservationIgnored private var trackedConnections: [String: TrackedConnection] = [:]
    /// Session-only exit dates keyed by "pid|path"; used by the connection
    /// history window to show when an exited process last ran.
    private(set) var processExitDates: [String: Date] = [:]
    @ObservationIgnored private var trackedProcessPaths: [KBProcessKey: String] = [:]
    /// Last monotonic time each source moved bytes (RX or TX). Kept here, not
    /// on KBNStatSource, so local and daemon snapshots share the same policy
    /// without touching the wire format or the schema.
    private var lastActivityNanoseconds: [String: UInt64] = [:]
    /// Sources that moved data within the configured active window.
    private(set) var activeSourceIDs: Set<String> = []
    private var daemonConnecting = false
    private var lastDaemonAttempt = Date.distantPast
    private var lastFullDiskAccessProbe = Date.distantPast
    private var fullDiskAccessProbeInFlight = false
    /// Set when a trash attempt was directly denied by macOS. Keeps the state
    /// at `.denied` if the heuristic probe cannot find a test path.
    private var observedFullDiskAccessDenial = false
    /// Incremented whenever the daemon connection is replaced so late callbacks
    /// from the previous connection cannot overwrite the new one.
    private var daemonGeneration = 0
    private var daemonConnectTask: Task<Void, Never>?
    private var resolvingUIDs: Set<UInt32> = []
    private var unresolvedHostNames: Set<String> = []
    private var resolvingHostNames: Set<String> = []
    private var registrationCheckTask: Task<Void, Never>?
    private var menuBarAgentFallbackTask: Task<Void, Never>?
    private static let daemonFingerprintKey = "daemon.registrationFingerprint"
    /// Last daemon build connected by this app and last bundled daemon build
    /// seen on launch; used to retry automatically after an app update.
    private static let lastConnectedDaemonBuildKey = "daemon.lastConnectedBuild"
    private static let lastBundledDaemonBuildKey = "daemon.lastBundledBuild"
    private var bundledDaemonBuildChanged = false
    private var automaticDaemonUpdateAttemptedBuild: String?
    /// Bumped when the embedded daemon layout or BundleProgram changes. The app
    /// repairs the registration once after such an update.
    private static let daemonLayoutVersionKey = "daemon.registrationLayoutVersion"
    private static let currentDaemonLayoutVersion = 2
    private static let smErrorOperationNotPermitted = 1
    private static let smErrorJobNotFound = 6
    private static let smErrorAlreadyRegistered = 12
    /// Set when the user explicitly disables the background service, so the
    /// automatic recovery on launch does not override that decision.
    private static let autoRegisterDisabledKey = "daemon.autoRegisterDisabled"
    private let logger = Logger(subsystem: "uno.kayros.kancerbero", category: "daemon.lifecycle")
    private let permissionsLogger = Logger(subsystem: "uno.kayros.kancerbero",
                                           category: "permissions")

    var isRoot: Bool { geteuid() == 0 }

    /// Client for privileged trash requests; nil while the daemon is not in use.
    var daemonTrashClient: DaemonMetricsSource? {
        usingDaemon ? daemonSource : nil
    }

    var isConnectingToDaemon: Bool { daemonConnecting }

    var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? KBVersion.current
    }

    var appBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            ?? KBVersion.build
    }

    /// Identity of the daemon binary embedded in this app bundle (not the
    /// daemon that may be running from an older build).
    var bundledDaemonVersion: String { KBVersion.daemonVersion }
    var bundledDaemonBuild: String { KBVersion.daemonBuild }

    private var embeddedFilterBundle: Bundle? {
        let url = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Library/SystemExtensions/uno.kayros.kancerbero.filter.systemextension",
                                    isDirectory: true)
        return Bundle(url: url)
    }

    /// Identity of the filter extension embedded in this app bundle.
    var embeddedFilterVersion: String {
        embeddedFilterBundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String ?? "unknown"
    }

    var embeddedFilterBuild: String {
        embeddedFilterBundle?.object(forInfoDictionaryKey: "CFBundleVersion")
            as? String ?? "unknown"
    }

    var appBundlePath: String {
        Bundle.main.bundleURL.path
    }

    var appIsInApplications: Bool {
        appBundlePath.hasPrefix("/Applications/")
    }

    private var daemonBundleDirectory: URL {
        Bundle.main.bundleURL
            .appendingPathComponent("Contents/Library/LaunchDaemons", isDirectory: true)
    }

    private var daemonExecutableURL: URL {
        Bundle.main.bundleURL
            .appendingPathComponent("Contents/MacOS", isDirectory: true)
            .appendingPathComponent("KancerberoDaemon")
    }

    /// The daemon can only own the shared background-item identity when it is
    /// registered from the installed app. Development builds (and builds run
    /// from `build/`) must never register it.
    private var daemonRegistrationAllowed: Bool {
        #if DEBUG
        return false
        #else
        return appIsInApplications
        #endif
    }

    var canManageDaemonService: Bool { daemonRegistrationAllowed }

    /// Identity of the registration inputs: the daemon executable and its
    /// launchd plist. SMAppService must be re-registered when either changes,
    /// so the app stores this value after registering and compares it later.
    private var daemonFingerprint: String {
        func stamp(_ url: URL) -> String {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            else { return "0:0:0" }
            let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            let inode = (attributes[.systemFileNumber] as? NSNumber)?.int64Value ?? 0
            let mtime = Int((attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
            return "\(size):\(inode):\(mtime)"
        }
        let plist = daemonBundleDirectory.appendingPathComponent(Self.daemonServicePlist)
        return "\(Self.daemonServicePlist)|\(stamp(daemonExecutableURL))|\(stamp(plist))"
    }

    var daemonHelperPresent: Bool {
        FileManager.default.isExecutableFile(atPath: daemonExecutableURL.path)
    }

    var daemonPlistPresent: Bool {
        FileManager.default.fileExists(
            atPath: daemonBundleDirectory.appendingPathComponent(Self.daemonServicePlist).path)
    }

    var hasFullDataAccess: Bool {
        (usingDaemon && daemonIsRoot) || isRoot
    }

    private var helperMissingMessage: String {
        String(localized: "The background helper is missing from this app bundle. Reinstall a complete signed build in /Applications.", comment: "Background service message")
    }

    private var registrationLocationMessage: String {
        String(localized: "The background daemon can only be registered from the installed app in /Applications.", comment: "Background service message")
    }

    private var approvalRequiredMessage: String {
        String(localized: "macOS has disabled the background item. Enable Kancerbero in System Settings → General → Login Items & Extensions → Allow in the Background, then try again. If it still fails, run sudo sfltool resetbtm and restart the Mac.", comment: "Background service message")
    }

    var modeDescription: String {
        if usingDaemon {
            switch mode {
            case .daemonFull: return String(localized: "Daemon (full access)", comment: "Collection mode")
            case .daemonRestricted: return String(localized: "Daemon (restricted)", comment: "Collection mode")
            default: return String(localized: "Daemon", comment: "Collection mode")
            }
        }
        switch mode {
        case .localFullNStat: return String(localized: "Local (NetworkStatistics)", comment: "Collection mode")
        case .localDegraded: return String(localized: "Local (degraded)", comment: "Collection mode")
        case .interfacesOnly: return String(localized: "Interfaces only", comment: "Collection mode")
        default: return String(localized: "Local", comment: "Collection mode")
        }
    }

    var systemRates: KBRates {
        var result = KBRates.zero
        for item in interfaces where !item.isLoopback && item.kind != .tunnel {
            if let rate = interfaceRates[item.id] {
                result.rxBytesPerSecond += rate.rxBytesPerSecond
                result.txBytesPerSecond += rate.txBytesPerSecond
                result.rxPacketsPerSecond += rate.rxPacketsPerSecond
                result.txPacketsPerSecond += rate.txPacketsPerSecond
            }
        }
        return result
    }

    /// Cumulative interface counters over the same interface set as
    /// `systemRates` (no loopback or tunnels). Use the rate deltas, never these
    /// totals, to compute speeds.
    var systemCounters: KBCounters {
        var result = KBCounters.zero
        for item in interfaces where !item.isLoopback && item.kind != .tunnel {
            result = result + item.counters
        }
        return result
    }

    func start() {
        guard task == nil else { return }
        let defaults = UserDefaults.standard
        let lastBundledBuild = defaults.string(forKey: Self.lastBundledDaemonBuildKey)
        let bundledBuild = KBVersion.daemonBuild
        bundledDaemonBuildChanged = lastBundledBuild != nil
            && lastBundledBuild != bundledBuild
        defaults.set(bundledBuild, forKey: Self.lastBundledDaemonBuildKey)
#if !APP_STORE
        refreshServiceStatus()
        refreshFullDiskAccess(force: true)
#endif
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
#if !APP_STORE
                if Date().timeIntervalSince(self.lastServiceStatusRefresh) > 30 {
                    self.refreshServiceStatus()
                }
#endif
                if !self.isPaused && !self.usingDaemon {
                    await self.refreshOnce()
                }
#if !APP_STORE
                if !self.usingDaemon && !self.daemonConnecting,
                   Date().timeIntervalSince(self.lastDaemonAttempt) > 30 {
                    self.lastDaemonAttempt = Date()
                    self.connectDaemon()
                }
#endif
                self.syncDaemonSubscription()
                if Task.isCancelled { return }
                await self.sleepForRefreshInterval(self.effectiveInterval)
            }
        }
        registerVisibilityObservers()
#if !APP_STORE
        connectDaemon()
#endif
        refreshBatteryChargeGraph(force: true)
        refreshMenuBarServiceStatus()
        ensureMenuBarServiceRegistered()
#if !APP_STORE
        scheduleRegistrationHealthCheck()
#endif
    }

    // MARK: - Visibility, cadence and collection needs

    /// Called by the dashboard whenever the selected section changes. Only the
    /// extra work that section displays is requested from the collector.
    func setVisibleSection(_ section: AppSection) {
        guard visibleSection != section else { return }
        visibleSection = section
        syncDaemonSubscription(force: true)
        if section == .energy {
            refreshBatteryChargeGraph()
        }
        if !isPaused && !usingDaemon {
            wakeRefreshLoop()
        }
    }

    /// The dashboard window is on screen (not hidden and not fully covered by
    /// another app). The Dock tile keeps its own timer, so a hidden dashboard
    /// can slow down unless a live Dock icon is configured.
    private var isDashboardVisible: Bool {
        if NSApp.isHidden { return false }
        guard let window = MainWindowRegistry.shared.window else { return false }
        return window.isVisible && window.occlusionState.contains(.visible)
    }

    private var usesLiveDockIcon: Bool {
        let raw = UserDefaults.standard.string(forKey: KBPreferences.dockIconStyleKey)
            ?? KBPreferences.dockIconStyleDefault
        let style = DockIconStyle(rawValue: raw) ?? .applicationIcon
        return style != .applicationIcon
    }

    /// Cadence for the current visibility. The user's selection is honored
    /// while the dashboard is visible or a live Dock icon is on; with no window
    /// on screen the loop slows down instead of sampling at full rate forever.
    private var effectiveInterval: TimeInterval {
        if isPaused { return 0.5 }
        if isDashboardVisible || usesLiveDockIcon { return interval }
        return max(interval, KBPreferences.backgroundInterval)
    }

    /// Extra work the visible UI is going to display. Hidden or backgrounded,
    /// only the base metrics are collected.
    private var collectionNeeds: KBCollectionNeeds {
        guard isDashboardVisible else { return [] }
        switch visibleSection {
        case .networking: return [.socketInventory]
        case .cpu: return [.processGPU, .temperature]
        case .memory: return [.processGPU]
        case .energy: return [.processGPU, .powerAssertions]
        default: return []
        }
    }

    /// Keeps the daemon subscription aligned with the current cadence and
    /// needs. Does nothing while the app collects locally.
    private func syncDaemonSubscription(force: Bool = false) {
        guard usingDaemon, let source = daemonSource else { return }
        let wantedInterval = effectiveInterval
        let wantedNeeds = collectionNeeds
        guard force || wantedInterval != lastSubscribedInterval
                || wantedNeeds != lastSubscribedNeeds else { return }
        lastSubscribedInterval = wantedInterval
        lastSubscribedNeeds = wantedNeeds
        source.updateSubscription(interval: wantedInterval, needs: wantedNeeds)
    }

    /// The loop sleeps at the background cadence while the dashboard is hidden;
    /// these notifications wake it so showing the window or switching back to
    /// the app is reflected immediately.
    private func registerVisibilityObservers() {
        guard visibilityObservers.isEmpty else { return }
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            NSApplication.didHideNotification,
            NSApplication.didUnhideNotification,
            NSApplication.didBecomeActiveNotification,
            NSWindow.didBecomeKeyNotification,
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
            NSWindow.willCloseNotification,
        ]
        for name in names {
            let token = center.addObserver(forName: name, object: nil,
                                           queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.visibilityDidChange()
                }
            }
            visibilityObservers.append(token)
        }
    }

    private func visibilityDidChange() {
        syncDaemonSubscription()
        if !isPaused && !usingDaemon {
            wakeRefreshLoop()
        }
    }

    /// Sleeps in an unstructured task so an interval or pause change can cancel
    /// just the sleep without cancelling the polling loop.
    private func sleepForRefreshInterval(_ seconds: TimeInterval) async {
        let sleeper = Task {
            do {
                try await Task.sleep(for: .seconds(seconds))
            } catch {
                // Cancelled by wakeRefreshLoop or stop().
            }
        }
        sleepTask = sleeper
        await sleeper.value
        sleepTask = nil
    }

    private func wakeRefreshLoop() {
        sleepTask?.cancel()
    }

    /// Reads the 12-hour battery graph off the main actor. The private
    /// systemstats call is serialized in C; here we also avoid overlapping
    /// refresh tasks. A failed read keeps the last good graph. Only the Energy
    /// section displays it, so the periodic read waits for that view.
    func refreshBatteryChargeGraph(force: Bool = false) {
        guard !batteryGraphFetchInFlight else { return }
        guard force || visibleSection == .energy else { return }
        guard force || Date().timeIntervalSince(batteryGraphFetchedAt) > 300 else { return }
        batteryGraphFetchedAt = Date()
        batteryGraphFetchInFlight = true
        Task { [weak self] in
            let graph = await Task.detached(priority: .utility) {
                BatteryChargeGraphReader.current()
            }.value
            guard let self else { return }
            self.batteryGraphFetchInFlight = false
            if let graph {
                self.batteryChargeGraph = graph
            }
        }
    }

    func refreshServiceStatus() {
        lastServiceStatusRefresh = Date()
        let previous = serviceStatus
        serviceStatus = daemonService.status
        if serviceStatus == .enabled {
            serviceNeedsApproval = false
        }
        updateDaemonProcessState()
        if previous != serviceStatus {
            KBLog.notice("service status \(serviceStatusLabel)", category: .daemon)
        }
    }

    /// Cheap polling used by the setup assistant: refreshes the registration
    /// state and retries a registered-but-not-connected daemon, throttled so
    /// repeated 2 s polls do not hammer XPC.
    func refreshDaemonSetupState() {
        refreshServiceStatus()
        guard !usingDaemon, !daemonConnecting, serviceStatus == .enabled else { return }
        guard Date().timeIntervalSince(lastDaemonAttempt) >= 3 else { return }
        lastDaemonAttempt = Date()
        connectDaemon()
    }

    /// Refreshes the TCC Full Disk Access state off the main actor. The probe is
    /// heuristic (see `KBFullDiskAccessProbe`) and throttled so repeated view
    /// appearances do not cause extra TCC checks.
    func refreshFullDiskAccess(force: Bool = false) {
        guard !fullDiskAccessProbeInFlight else { return }
        let now = Date()
        guard force || now.timeIntervalSince(lastFullDiskAccessProbe) >= 1 else { return }
        lastFullDiskAccessProbe = now
        fullDiskAccessProbeInFlight = true

        Task { [weak self] in
            let status = await Task.detached(priority: .utility) {
                KBFullDiskAccessProbe.current()
            }.value
            guard let self else { return }
            self.fullDiskAccessProbeInFlight = false

            // A real trash denial is stronger evidence than an inconclusive
            // probe on a profile without Safari/Mail/Messages data.
            let resolved: KBFullDiskAccessStatus =
                status == .unknown && self.observedFullDiskAccessDenial ? .denied : status
            if resolved == .granted {
                self.observedFullDiskAccessDenial = false
            }
            if self.fullDiskAccess != resolved {
                self.fullDiskAccess = resolved
                self.permissionsLogger.notice(
                    "full disk access: \(resolved.rawValue, privacy: .public)")
            }
        }
    }

    /// Called when a trash operation is denied by macOS even through the root
    /// helper. The probe may not find a test path, but the denial is definitive.
    func noteFullDiskAccessDenied() {
        observedFullDiskAccessDenial = true
        lastFullDiskAccessProbe = .distantPast
        if fullDiskAccess != .denied {
            fullDiskAccess = .denied
            permissionsLogger.notice("full disk access: denied (observed)")
        }
    }

    /// The daemon runs as root, so `launchctl print system/<label>` is not
    /// available to an unprivileged app. The process table is: libproc exposes
    /// the name of every process without privileges.
    private func updateDaemonProcessState() {
        let executablePath = daemonExecutableURL.path
        let match = processes.first {
            $0.name == "KancerberoDaemon" || (!executablePath.isEmpty && $0.path == executablePath)
        }
        daemonProcessPID = match?.pid
        daemonProcessRunning = match != nil
    }

    func registerDaemonService(openApprovalSettings: Bool = true) async {
#if APP_STORE
        serviceError = AppStoreLimitations.daemonUnavailable
        return
#endif
        guard daemonRegistrationAllowed else {
            serviceError = registrationLocationMessage
            KBLog.warning("daemon registration skipped: \(serviceError ?? "not allowed")",
                          category: .daemon)
            return
        }
        guard !serviceActionInFlight else { return }
        serviceActionInFlight = true
        defer { serviceActionInFlight = false }
        UserDefaults.standard.set(false, forKey: Self.autoRegisterDisabledKey)
        await registerDaemonServiceInternal(openApprovalSettings: openApprovalSettings)
    }

    private func registerDaemonServiceInternal(openApprovalSettings: Bool = true) async {
        serviceError = nil
        serviceNeedsApproval = false
        guard daemonRegistrationAllowed else {
            serviceError = registrationLocationMessage
            return
        }
        guard daemonHelperPresent && daemonPlistPresent else {
            serviceError = helperMissingMessage
            return
        }
        let plistName = Self.daemonServicePlist
        KBLog.notice("daemon registration attempt", category: .daemon)
        var alreadyRegistered = false
        do {
            try await Task.detached(priority: .userInitiated) {
                try SMAppService.daemon(plistName: plistName).register()
            }.value
            KBLog.notice("daemon register() returned success", category: .daemon)
        } catch {
            let nsError = error as NSError
            logger.error("register failed: domain=\(nsError.domain, privacy: .public) code=\(nsError.code) \(nsError.localizedDescription, privacy: .public)")
            KBLog.error("daemon register() failed", error: nsError, category: .daemon)
            switch nsError.code {
            case Self.smErrorAlreadyRegistered:
                // The registration exists. Let the connection attempt decide
                // whether launchd bootstrapped the job.
                alreadyRegistered = true
            case Self.smErrorOperationNotPermitted:
                serviceNeedsApproval = true
                serviceError = approvalRequiredMessage
            default:
                serviceError = nsError.localizedDescription
            }
        }
        if !alreadyRegistered && serviceError == nil {
            UserDefaults.standard.set(daemonFingerprint, forKey: Self.daemonFingerprintKey)
            UserDefaults.standard.set(false, forKey: Self.autoRegisterDisabledKey)
        }
        refreshServiceStatus()
        KBLog.notice("daemon service status=\(serviceStatusLabel) "
                     + "approval=\(serviceNeedsApproval) "
                     + "process=\(daemonProcessRunning)",
                     category: .daemon)
        if serviceStatus == .requiresApproval {
            if openApprovalSettings {
                openLoginItemsSettings()
            }
        } else if serviceStatus == .enabled {
            lastDaemonAttempt = .distantPast
            connectDaemon()
        }

        // The menu bar login item is registered together with the daemon.
        if menuBarServiceDesired {
            await registerMenuBarService(openApprovalSettings: false)
        }
    }

    func unregisterDaemonService() async {
#if APP_STORE
        serviceError = AppStoreLimitations.daemonUnavailable
        return
#endif
        guard daemonRegistrationAllowed else {
            serviceError = registrationLocationMessage
            return
        }
        guard !serviceActionInFlight else { return }
        serviceActionInFlight = true
        defer { serviceActionInFlight = false }
        KBLog.notice("daemon unregister requested", category: .daemon)
        // Explicit user action: don't let the launch-time recovery re-enable it.
        UserDefaults.standard.set(true, forKey: Self.autoRegisterDisabledKey)
        await unregisterDaemonServiceInternal()
    }

    private func unregisterDaemonServiceInternal() async {
        daemonGeneration += 1
        daemonConnectTask?.cancel()
        daemonConnectTask = nil
        daemonSource?.stop()
        daemonSource = nil
        usingDaemon = false
        daemonIsRoot = false
        daemonSupportsTrash = false
        daemonSupportsKill = false
        daemonSupportsUnlock = false
        serviceError = nil
        serviceNeedsApproval = false
        let plistName = Self.daemonServicePlist
        do {
            try await Task.detached(priority: .userInitiated) {
                try SMAppService.daemon(plistName: plistName).unregister()
            }.value
        } catch {
            let nsError = error as NSError
            logger.error("unregister failed: domain=\(nsError.domain, privacy: .public) code=\(nsError.code) \(nsError.localizedDescription, privacy: .public)")
            KBLog.error("daemon unregister failed", error: nsError, category: .daemon)
            if nsError.code != Self.smErrorJobNotFound {
                serviceError = nsError.localizedDescription
            }
        }
        UserDefaults.standard.removeObject(forKey: Self.daemonFingerprintKey)
        refreshServiceStatus()
        KBLog.notice("daemon unregister completed", category: .daemon)
    }

    /// Removes and re-adds the service registration so macOS can ask for
    /// approval again. Privileged collection pauses until it is approved.
    func repairDaemonService(openApprovalSettings: Bool = true) async {
#if APP_STORE
        serviceError = AppStoreLimitations.daemonUnavailable
        return
#endif
        guard daemonRegistrationAllowed else {
            serviceError = registrationLocationMessage
            return
        }
        guard !serviceActionInFlight else { return }
        serviceActionInFlight = true
        defer { serviceActionInFlight = false }
        KBLog.notice("daemon repair requested", category: .daemon)
        guard daemonHelperPresent && daemonPlistPresent else {
            serviceError = helperMissingMessage
            return
        }
        await unregisterDaemonServiceInternal()
        // unregister() and an immediate register() race in smd: the background
        // item can stay disabled and register() then fails with Code 1.
        try? await Task.sleep(for: .milliseconds(750))
        await registerDaemonServiceInternal(openApprovalSettings: openApprovalSettings)
    }

    /// SMAppService requires the registration to be refreshed when the daemon
    /// executable or its plist changes. After an in-place app update the old
    /// registration can stay "enabled" in Login Items while launchd refuses to
    /// spawn the new binary. Check once per launch, after the first connection
    /// attempt, and repair without user action when the daemon is not running.
    private func scheduleRegistrationHealthCheck() {
        registrationCheckTask?.cancel()
        registrationCheckTask = Task { [weak self] in
            // Wait for the first connection attempt to settle: when the
            // registered daemon is missing or was rejected, the XPC handshake
            // can block for ~20 s.
            for _ in 0..<30 {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled else { return }
                if !self.daemonConnecting { break }
            }
            guard let self, !Task.isCancelled else { return }
            await self.evaluateDaemonRegistration()
        }
    }

    private func evaluateDaemonRegistration() async {
        #if !DEBUG && !APP_STORE
        guard daemonRegistrationAllowed,
              !serviceActionInFlight,
              daemonHelperPresent,
              daemonPlistPresent,
              !daemonConnecting,
              !daemonUpdateRestartInFlight else { return }

        guard !usingDaemon else { return }
        refreshServiceStatus()

        // Register the new service once on launch unless the user explicitly
        // disabled it.
        if serviceStatus == .notRegistered,
           !UserDefaults.standard.bool(forKey: Self.autoRegisterDisabledKey) {
            logger.notice("background service not registered; registering")
            KBLog.notice("auto-registering background service", category: .daemon)
            await registerDaemonService(openApprovalSettings: false)
            return
        }

        guard serviceStatus == .enabled else { return }
        if bundledDaemonBuildChanged {
            await restartDaemonForUpdate()
            return
        }
        let layoutVersion = UserDefaults.standard.integer(forKey: Self.daemonLayoutVersionKey)
        guard layoutVersion < Self.currentDaemonLayoutVersion else { return }

        // The daemon moved from Contents/Library/LaunchDaemons to Contents/MacOS.
        // Re-register once so launchd resolves the new BundleProgram. This is
        // never done on every launch and never repeats the unregister/register
        // cycle if the item is disabled.
        logger.notice("daemon registration layout changed; repairing once")
        await repairDaemonService()
        #endif
    }

    func retryDaemonConnection() {
#if APP_STORE
        serviceError = AppStoreLimitations.daemonUnavailable
        return
#endif
        serviceError = nil
        serviceNeedsApproval = false
        refreshServiceStatus()
        guard !daemonConnecting, !usingDaemon else { return }
        if serviceStatus != .enabled {
            serviceError = String(localized: "Enable and approve the background service first.", comment: "Background service message")
            return
        }
        lastDaemonAttempt = .distantPast
        connectDaemon()
    }

    // MARK: - Menu bar login item

    func refreshMenuBarServiceStatus() {
        menuBarServiceStatus = menuBarService.status
        if menuBarServiceStatus == .enabled {
            menuBarServiceNeedsApproval = false
        }
    }

    /// Called at launch and when the daemon is (re)registered. Debug builds
    /// skip this: SMAppService needs a signed app in /Applications.
    func ensureMenuBarServiceRegistered() {
        refreshMenuBarServiceStatus()
        guard menuBarRegistrationAllowed, menuBarHelperPresent,
              menuBarServiceDesired, !menuBarServiceActionInFlight else { return }
        switch menuBarServiceStatus {
        case .notRegistered:
            Task { await registerMenuBarService(openApprovalSettings: false) }
        case .enabled:
            // launchd owns this login item; a blind NSWorkspace launch creates
            // a second process (and a second menu bar icon).
            scheduleMenuBarAgentFallback(after: .seconds(2))
        default:
            break
        }
    }

    /// Explicitly enables the menu bar login item from setup or a repair flow:
    /// records the preference so later launches keep it registered, then asks
    /// macOS to register it.
    func enableMenuBarService(openApprovalSettings: Bool = true) async {
        UserDefaults.standard.set(true, forKey: KBPreferences.menuBarIconKey)
        await registerMenuBarService(openApprovalSettings: openApprovalSettings)
    }

    func registerMenuBarService(openApprovalSettings: Bool = true) async {
        guard menuBarHelperPresent else {
            menuBarServiceError = String(localized: "The menu bar helper is missing from this build.",
                                         comment: "Menu bar service error")
            return
        }
        // Debug/not-installed builds cannot register with SMAppService, but the
        // embedded helper can still be launched for UI testing.
        guard menuBarRegistrationAllowed else {
            startMenuBarAgent()
            return
        }
        guard !menuBarServiceActionInFlight else { return }
        menuBarServiceActionInFlight = true
        defer { menuBarServiceActionInFlight = false }

        menuBarServiceError = nil
        menuBarServiceNeedsApproval = false
        let identifier = Self.menuBarServiceIdentifier
        do {
            try await Task.detached(priority: .userInitiated) {
                try SMAppService.loginItem(identifier: identifier).register()
            }.value
        } catch {
            let nsError = error as NSError
            switch nsError.code {
            case Self.smErrorAlreadyRegistered:
                break
            case Self.smErrorOperationNotPermitted:
                menuBarServiceNeedsApproval = true
                menuBarServiceError = String(
                    localized: "Approve the menu bar login item in System Settings → General → Login Items & Extensions.",
                    comment: "Menu bar service error")
            default:
                menuBarServiceError = nsError.localizedDescription
            }
        }
        refreshMenuBarServiceStatus()
        if menuBarServiceStatus == .requiresApproval {
            if openApprovalSettings { openLoginItemsSettings() }
        } else if menuBarServiceStatus == .enabled {
            // register() normally starts the login item; fall back if smd did
            // not, without spawning a duplicate when it did.
            scheduleMenuBarAgentFallback(after: .milliseconds(500))
        }
    }

    func unregisterMenuBarService() async {
        guard menuBarRegistrationAllowed else {
            terminateMenuBarAgent()
            return
        }
        guard !menuBarServiceActionInFlight else { return }
        menuBarServiceActionInFlight = true
        defer { menuBarServiceActionInFlight = false }

        menuBarServiceError = nil
        menuBarServiceNeedsApproval = false
        let identifier = Self.menuBarServiceIdentifier
        do {
            try await Task.detached(priority: .userInitiated) {
                try SMAppService.loginItem(identifier: identifier).unregister()
            }.value
        } catch {
            let nsError = error as NSError
            if nsError.code != Self.smErrorJobNotFound {
                menuBarServiceError = nsError.localizedDescription
            }
        }
        terminateMenuBarAgent()
        await waitForMenuBarAgentExit()
        refreshMenuBarServiceStatus()
    }

    /// Removes and re-adds the menu bar login item registration so macOS can
    /// ask for approval again. Used by the App Store repair flow; the root
    /// daemon is not involved.
    func repairMenuBarService(openApprovalSettings: Bool = true) async {
        guard menuBarHelperPresent else {
            menuBarServiceError = String(localized: "The menu bar helper is missing from this build.",
                                         comment: "Menu bar service error")
            return
        }
        guard menuBarRegistrationAllowed else {
            startMenuBarAgent()
            return
        }
        guard !menuBarServiceActionInFlight else { return }
        menuBarServiceActionInFlight = true
        KBLog.notice("menu bar login item repair requested", category: .daemon)
        menuBarServiceError = nil
        menuBarServiceNeedsApproval = false
        let identifier = Self.menuBarServiceIdentifier
        do {
            try await Task.detached(priority: .userInitiated) {
                try SMAppService.loginItem(identifier: identifier).unregister()
            }.value
        } catch {
            let nsError = error as NSError
            if nsError.code != Self.smErrorJobNotFound {
                menuBarServiceError = nsError.localizedDescription
            }
        }
        terminateMenuBarAgent()
        await waitForMenuBarAgentExit()
        refreshMenuBarServiceStatus()
        menuBarServiceActionInFlight = false
        // unregister() and an immediate register() race in smd, as with the daemon.
        try? await Task.sleep(for: .milliseconds(750))
        await registerMenuBarService(openApprovalSettings: openApprovalSettings)
    }

    private var menuBarAgentIsRunning: Bool {
        !NSRunningApplication
            .runningApplications(withBundleIdentifier: Self.menuBarServiceIdentifier)
            .isEmpty
    }

    func startMenuBarAgent() {
        guard menuBarHelperPresent, !menuBarAgentIsRunning else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: menuBarHelperURL,
                                           configuration: configuration)
    }

    /// Coalesced, guarded launch after a delay. smd and LaunchServices are
    /// independent launch domains, so give the login item time to appear
    /// before deciding it is missing.
    private func scheduleMenuBarAgentFallback(after delay: Duration) {
        menuBarAgentFallbackTask?.cancel()
        guard menuBarServiceDesired, !menuBarAgentIsRunning else {
            menuBarAgentFallbackTask = nil
            return
        }
        menuBarAgentFallbackTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled,
                  self.menuBarServiceDesired,
                  self.menuBarServiceStatus == .enabled,
                  !self.menuBarAgentIsRunning else { return }
            self.startMenuBarAgent()
        }
    }

    func terminateMenuBarAgent() {
        menuBarAgentFallbackTask?.cancel()
        menuBarAgentFallbackTask = nil
        for application in NSRunningApplication
            .runningApplications(withBundleIdentifier: Self.menuBarServiceIdentifier) {
            application.terminate()
        }
    }

    /// terminate() is asynchronous; a quick off/on would otherwise see the old
    /// process as running and skip the new launch (and collide with its lock).
    private func waitForMenuBarAgentExit() async {
        for _ in 0..<10 {
            if !menuBarAgentIsRunning { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func openFullDiskAccessSettings() {
        // Let the next activation refresh run immediately after Settings closes.
        lastFullDiskAccessProbe = .distantPast
        let candidates = [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
                + "?Privacy_AllFiles",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        ]
        for raw in candidates {
            guard let url = URL(string: raw) else { continue }
            if NSWorkspace.shared.open(url) { return }
        }
    }

    func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    func openApplicationsFolder() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications"))
    }

    func stop() {
        sleepTask?.cancel()
        sleepTask = nil
        task?.cancel()
        task = nil
        for observer in visibilityObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        visibilityObservers.removeAll()
        daemonGeneration += 1
        daemonConnectTask?.cancel()
        daemonConnectTask = nil
        daemonSource?.stop()
        daemonSource = nil
        usingDaemon = false
        daemonIsRoot = false
        daemonSupportsTrash = false
        daemonSupportsKill = false
        daemonSupportsUnlock = false
        Task { await collector.stop() }
    }

    func refreshNow() {
        if usingDaemon, let source = daemonSource {
            let generation = daemonGeneration
            Task {
                let snapshot = await Task.detached(priority: .userInitiated) {
                    try? source.requestSnapshot()
                }.value
                guard let snapshot,
                      self.daemonGeneration == generation,
                      self.usingDaemon else { return }
                await self.apply(snapshot, source: .daemon)
            }
        } else {
            Task { await refreshOnce() }
        }
    }

    func refreshDaemons() async {
        let uid = getuid()
        let useDaemon = usingDaemon
        let source = daemonSource

        let localTask = Task.detached(priority: .utility) {
            () -> ([KBDaemonService], String?) in
            let gui = DaemonsCollector(domain: .gui, uid: uid).snapshot()
            let user = DaemonsCollector(domain: .user, uid: uid).snapshot()
            return (gui.services + user.services, gui.error ?? user.error)
        }

        let systemTask = Task.detached(priority: .utility) {
            () -> ([KBDaemonService], String?) in
            if useDaemon, let source {
                do {
                    let snapshot = try source.requestDaemonServices()
                    return (snapshot.services, nil)
                } catch let caught {
                    let fallback = DaemonsCollector(domain: .system, uid: uid).snapshot()
                    return (fallback.services, fallback.error ?? caught.localizedDescription)
                }
            }
            let fallback = DaemonsCollector(domain: .system, uid: uid).snapshot()
            return (fallback.services, fallback.error)
        }

        let local = await localTask.value
        localDaemons = local.0
        // Let the table settle between the two updates; the system list is
        // larger and used to trigger a re-entrant NSTableView layout warning.
        try? await Task.sleep(for: .milliseconds(250))
        let system = await systemTask.value
        systemDaemons = system.0
        daemonServicesError = local.1 ?? system.1
        daemonLastUpdate = Date()
    }

    func performDaemonAction(_ request: KBDaemonActionRequest) async -> KBDaemonActionResult {
        daemonActionInFlight = true
        defer { daemonActionInFlight = false }

        let result: KBDaemonActionResult
        if request.domain == .system {
            guard usingDaemon, canControlSystem, let source = daemonSource else {
                let message = usingDaemon
                    ? String(localized: "The daemon is not running as root; system services are read-only.", comment: "Daemon action message")
                    : String(localized: "Install the root daemon to control system services.", comment: "Daemon action message")
                daemonActionMessage = message
                return KBDaemonActionResult(ok: false, message: message)
            }
            do {
                result = try await Task.detached(priority: .userInitiated) {
                    try source.performDaemonAction(request)
                }.value
            } catch {
                result = KBDaemonActionResult(ok: false, message: error.localizedDescription)
            }
        } else {
            result = await Task.detached(priority: .userInitiated) {
                let run = LaunchctlRunner.action(request)
                let snapshot = DaemonsCollector(domain: request.domain).snapshot()
                let message = run.ok
                    ? "\(request.action.rawValue) \(request.label)"
                    : (run.stderr.isEmpty
                       ? "launchctl failed"
                       : run.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
                return KBDaemonActionResult(ok: run.ok, message: message, snapshot: snapshot)
            }.value
        }

        daemonActionMessage = result.ok
            ? "\(request.action.rawValue.capitalized) \(request.label)"
            : result.message
        await refreshDaemons()
        return result
    }

    func killAvailability(for process: KBProcessInfo) -> ProcessKillAvailability {
        if signalingKeys.contains(process.id) {
            return ProcessKillAvailability(
                status: .disabled,
                reason: String(localized: "A kill request is already in progress.", comment: "Process kill availability"))
        }
        if process.startTimeUS == 0 {
            return ProcessKillAvailability(
                status: .disabled,
                reason: String(localized: "Process identity is unavailable; wait for the next refresh.", comment: "Process kill availability"))
        }
        let context = KBProcessSignalContext(
            localUID: isRoot ? 0 : UInt32(getuid()),
            daemonPID: daemonProcessPID,
            clientPID: getpid(),
            isRoot: isRoot)
        switch KBProcessSignalPolicy.decide(target: .init(process: process),
                                            context: context) {
        case .refused(let reason):
            return ProcessKillAvailability(status: .disabled,
                                           reason: reason.uiMessage)
        case .allowed(requiresAdministrator: false):
            return ProcessKillAvailability(status: .enabled, reason: nil)
        case .allowed(requiresAdministrator: true):
#if APP_STORE
            return ProcessKillAvailability(
                status: .disabled,
                reason: String(localized: "Killing another user's process is unavailable in the Mac App Store version.", comment: "Process kill availability"))
#else
            guard usingDaemon, daemonSupportsKill, daemonIsRoot else {
                return ProcessKillAvailability(
                    status: .disabled,
                    reason: String(localized: "Killing another user's or a root process requires the root background daemon (enable it in System status).", comment: "Process kill availability"))
            }
            return ProcessKillAvailability(
                status: .needsAdministrator,
                reason: String(localized: "macOS will ask for an administrator password.", comment: "Process kill availability"))
#endif
        }
    }

    func signalProcess(_ process: KBProcessInfo,
                       signal: KBProcessSignal) async -> KBProcessSignalResult {
        let availability = killAvailability(for: process)
        guard availability.isEnabled else {
            return KBProcessSignalResult(
                ok: false, code: KBProcessSignalCode.invalid,
                message: availability.reason, pid: process.pid,
                startTimeUS: process.startTimeUS)
        }
        signalingKeys.insert(process.id)
        defer { signalingKeys.remove(process.id) }

        let request = KBProcessSignalRequest(
            pid: process.pid, startTimeUS: process.startTimeUS,
            expectedUID: process.uid,
            expectedPath: process.path.isEmpty ? nil : process.path,
            signal: signal)

        if availability.status == .needsAdministrator {
            guard usingDaemon, daemonSupportsKill, daemonIsRoot,
                  let source = daemonSource else {
                return KBProcessSignalResult(
                    ok: false, code: KBProcessSignalCode.daemon,
                    message: String(localized: "The root background daemon is required.", comment: "Process signal message"),
                    pid: process.pid, startTimeUS: process.startTimeUS)
            }
            NSApp.activate(ignoringOtherApps: true)
            let name = process.name
            return await Task.detached(priority: .userInitiated) {
                do {
                    return try ProcessKillClient.signal(request, client: source,
                                                        processName: name)
                } catch ProcessKillAuthorizationError.canceled {
                    return KBProcessSignalResult(
                        ok: false, code: KBProcessSignalCode.canceled,
                        message: String(localized: "Authorization was canceled.", comment: "Process signal message"),
                        pid: request.pid, startTimeUS: request.startTimeUS)
                } catch {
                    return KBProcessSignalResult(
                        ok: false, code: KBProcessSignalCode.authorization,
                        message: error.localizedDescription,
                        pid: request.pid, startTimeUS: request.startTimeUS)
                }
            }.value
        }

        let daemonPID = daemonProcessPID
        return await Task.detached(priority: .userInitiated) {
            ProcessSignaler.signalLocally(request, clientPID: getpid(),
                                          daemonPID: daemonPID)
        }.value
    }

    /// Privileged unlock fallback through the root daemon. Returns nil when
    /// the daemon cannot perform it, so the caller keeps the local error.
    func unlockVolume(_ request: KBUnlockVolumeRequest) async
        -> KBUnlockVolumeResult? {
        guard usingDaemon, daemonSupportsUnlock, daemonIsRoot,
              let source = daemonSource else { return nil }
        return await Task.detached(priority: .userInitiated) {
            try? source.unlockVolume(request)
        }.value
    }

    func detail(for process: KBProcessInfo) async -> KBProcessDetail {
        let pid = process.pid
        if usingDaemon, let source = daemonSource {
            if let detail = try? await Task.detached(priority: .userInitiated, operation: {
                try source.requestDetail(pid: pid)
            }).value {
                return detail
            }
        }
        return await Task.detached {
            let vm = ProcessVMInfoReader.current(pid: pid)
            do {
                let sockets = try SocketCollector.snapshot(pid: pid)
                let files = try OpenFileCollector.snapshot(pid: pid)
                let openFiles = files.map {
                    KBOpenFileSample(fd: $0.fd, type: $0.typeName, path: $0.path,
                                     size: Int64(clamping: $0.size))
                }
                return KBProcessDetail(process: process, sockets: sockets,
                                       openFiles: openFiles,
                                       privateMemoryBytes: vm?.privateBytes,
                                       sharedMemoryBytes: vm?.sharedBytes)
            } catch {
                return KBProcessDetail(process: process, restricted: true,
                                       source: "libproc", processGone: true,
                                       privateMemoryBytes: vm?.privateBytes,
                                       sharedMemoryBytes: vm?.sharedBytes)
            }
        }.value
    }

    private func connectDaemon() {
#if APP_STORE
        return
#endif
        guard !daemonConnecting else { return }
        daemonConnecting = true
        lastDaemonAttempt = Date()
        daemonGeneration += 1
        let generation = daemonGeneration
        daemonConnectTask?.cancel()
        let requestedInterval = effectiveInterval
        let requestedNeeds = collectionNeeds
        let privileged = serviceStatus == .enabled
        daemonConnectTask = Task { [weak self] in
            let source = DaemonMetricsSource()
            source.onCollection = { [weak self] snapshot in
                Task { @MainActor in
                    guard let self, self.daemonGeneration == generation,
                          !self.isPaused else { return }
                    self.usingDaemon = true
                    await self.apply(snapshot, source: .daemon,
                                      needs: self.lastSubscribedNeeds ?? [])
                }
            }
            source.onInvalidate = { [weak self] in
                Task { @MainActor in
                    guard let self, self.daemonGeneration == generation else { return }
                    self.usingDaemon = false
                    self.daemonVersion = nil
                    self.daemonBuild = nil
                    self.daemonIsRoot = false
                    self.daemonSupportsTrash = false
                    self.daemonSupportsKill = false
                    self.daemonSupportsUnlock = false
                    self.daemonConnectionError = String(localized: "Daemon connection closed.", comment: "Daemon connection message")
                    KBLog.warning("daemon XPC disconnected", category: .xpc)
                }
            }
            do {
                let hello = try await Task.detached(priority: .utility) {
                    do {
                        return try source.start(interval: requestedInterval,
                                                needs: requestedNeeds,
                                                privileged: privileged)
                    } catch {
                        if privileged {
                            return try source.start(interval: requestedInterval,
                                                    needs: requestedNeeds,
                                                    privileged: false)
                        }
                        throw error
                    }
                }.value
                guard let self else {
                    source.stop()
                    return
                }
                guard self.daemonGeneration == generation else {
                    source.stop()
                    return
                }
                self.daemonSource = source
                self.daemonVersion = hello.daemonVersion
                self.daemonBuild = hello.daemonBuild
                if hello.daemonBuild == nil
                    || hello.daemonBuild != KBVersion.daemonBuild {
                    // Run outside daemonConnectTask: the restart resets and
                    // cancels that task while it is still on this stack.
                    Task { await self.checkDaemonBuild(hello) }
                }
                self.daemonIsRoot = hello.capabilities.root
                self.daemonSupportsTrash = hello.capabilities.trash ?? false
                self.daemonSupportsKill = hello.capabilities.kill ?? false
                self.daemonSupportsUnlock = hello.capabilities.unlock ?? false
                self.usingDaemon = true
                self.serviceNeedsApproval = false
                self.serviceError = nil
                UserDefaults.standard.set(hello.daemonBuild ?? "",
                                          forKey: Self.lastConnectedDaemonBuildKey)
                if hello.daemonBuild == KBVersion.daemonBuild {
                    // The daemon embedded in this bundle answered. Record the
                    // layout migration only after a successful handshake.
                    UserDefaults.standard.set(Self.currentDaemonLayoutVersion,
                                              forKey: Self.daemonLayoutVersionKey)
                    self.bundledDaemonBuildChanged = false
                }
                self.daemonConnecting = false
                self.daemonConnectionError = nil
                KBLog.notice("daemon connected version=\(hello.daemonVersion) "
                             + "build=\(hello.daemonBuild ?? "—") "
                             + "root=\(hello.capabilities.root)",
                             category: .daemon)
                self.lastSubscribedInterval = requestedInterval
                self.lastSubscribedNeeds = requestedNeeds
                if self.effectiveInterval != requestedInterval
                    || self.collectionNeeds != requestedNeeds {
                    self.syncDaemonSubscription(force: true)
                }
            } catch {
                source.stop()
                let message = error.localizedDescription
                guard let self, self.daemonGeneration == generation else { return }
                self.daemonConnecting = false
                self.daemonConnectionError = message
                self.logger.error("daemon connection failed: \(message, privacy: .public)")
                KBLog.error("daemon connection failed: \(message)", category: .daemon)
                let schemaMismatch: Bool
                if let collectionError = error as? KBCollectionError,
                   case .schemaMismatch = collectionError {
                    schemaMismatch = true
                } else {
                    schemaMismatch = false
                }
                if schemaMismatch || self.shouldAutomaticallyReplaceDaemon() {
                    // The old daemon cannot handshake or the app bundle brought
                    // a different daemon build; replace it automatically.
                    Task { await self.restartDaemonForUpdate() }
                }
            }
        }
    }

    /// Restarts the installed background service without an administrator prompt
    /// and reconnects. `KeepAlive.SuccessfulExit=false` makes launchd relaunch
    /// the daemon after the self-requested SIGTERM. Used when the running daemon
    /// predates the trash API or when a stale helper must be replaced.
    func restartDaemonService() async {
#if APP_STORE
        serviceError = AppStoreLimitations.daemonUnavailable
        return
#endif
        let previous = daemonSource
        resetDaemonConnection()
        if let previous {
            await Self.stopDaemon(previous)
        }

        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            // The stop request can fail (for example a daemon too old to control
            // services). Retry against the daemon that just answered.
            if usingDaemon, (!daemonSupportsTrash || !daemonIsRoot),
               let stale = daemonSource {
                await Self.stopDaemon(stale)
                resetDaemonConnection()
                continue
            }
            if !usingDaemon && !daemonConnecting {
                connectDaemon()
            }
            if usingDaemon && daemonSupportsTrash && daemonIsRoot {
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// True when service registration is active and the daemon build bundled
    /// in this app changed while a previous daemon was still present/running.
    private func shouldAutomaticallyReplaceDaemon() -> Bool {
        guard serviceStatus == .enabled else { return false }
        if bundledDaemonBuildChanged { return true }
        guard daemonProcessRunning else { return false }
        let defaults = UserDefaults.standard
        let bundled = KBVersion.daemonBuild
        if let lastConnected = defaults.string(forKey: Self.lastConnectedDaemonBuildKey),
           lastConnected != bundled {
            return true
        }
        if let lastBundled = defaults.string(forKey: Self.lastBundledDaemonBuildKey),
           lastBundled != bundled {
            return true
        }
        return false
    }

    /// Called after a successful handshake when the running daemon reports a
    /// version or build different from the app that just replaced the bundle.
    private func checkDaemonBuild(_ hello: KBHelloResponse) async {
        guard !daemonUpdateRestartInFlight, serviceStatus == .enabled else { return }
        // The daemon has its own recorded build. The host app's marketing
        // version changes on every day/build and must not restart it.
        let missingBuild = hello.daemonBuild == nil
        let buildMismatch = hello.daemonBuild != nil
            && hello.daemonBuild != KBVersion.daemonBuild
        guard missingBuild || buildMismatch else {
            daemonNeedsUpdate = false
            daemonUpdateMessage = nil
            return
        }
        logger.notice("stale daemon \(hello.daemonVersion, privacy: .public)/\(hello.daemonBuild ?? "?", privacy: .public); restarting")
        await restartDaemonForUpdate()
    }

    /// Stops the old daemon through the existing `daemonAction` self-stop. The
    /// launchd job relaunches from the newly installed bundle because the plist
    /// keeps `KeepAlive.SuccessfulExit = false`. If that fails (a daemon too old
    /// to control services), re-register the service as a fallback.
    private func restartDaemonForUpdate() async {
        guard serviceStatus == .enabled, !daemonUpdateRestartInFlight,
              automaticDaemonUpdateAttemptedBuild != KBVersion.daemonBuild else { return }
        automaticDaemonUpdateAttemptedBuild = KBVersion.daemonBuild
        daemonUpdateRestartInFlight = true
        defer { daemonUpdateRestartInFlight = false }
        daemonNeedsUpdate = true
        daemonUpdateMessage = String(localized: "Updating the background service…", comment: "Daemon update message")

        for _ in 0..<2 {
            let previous = daemonSource
            resetDaemonConnection()
            if let previous {
                await Self.stopDaemon(previous)
            }

            let deadline = Date().addingTimeInterval(15)
            while Date() < deadline {
                if !usingDaemon && !daemonConnecting {
                    connectDaemon()
                }
                if usingDaemon, daemonBuild == KBVersion.daemonBuild {
                    UserDefaults.standard.set(daemonFingerprint,
                                              forKey: Self.daemonFingerprintKey)
                    daemonNeedsUpdate = false
                    daemonUpdateMessage = String(localized: "Background service updated.", comment: "Daemon update message")
                    return
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }

        logger.notice("daemon self-stop did not replace the service; repairing registration")
        await repairDaemonService(openApprovalSettings: false)

        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            if !usingDaemon && !daemonConnecting {
                connectDaemon()
            }
            if usingDaemon, daemonBuild == KBVersion.daemonBuild {
                daemonNeedsUpdate = false
                daemonUpdateMessage = "Background service updated."
                return
            }
            try? await Task.sleep(for: .milliseconds(500))
        }

        daemonNeedsUpdate = false
        daemonUpdateMessage = String(localized: "The background service could not be updated. Restart your Mac.", comment: "Daemon update message")
        serviceError = daemonUpdateMessage
        logger.error("daemon still stale after update restart attempts")
    }

    private func resetDaemonConnection() {
        daemonGeneration += 1
        daemonConnectTask?.cancel()
        daemonConnectTask = nil
        daemonSource?.stop()
        daemonSource = nil
        usingDaemon = false
        daemonIsRoot = false
        daemonVersion = nil
        daemonBuild = nil
        daemonSupportsTrash = false
        daemonSupportsKill = false
        daemonSupportsUnlock = false
        daemonConnectionError = nil
        daemonConnecting = false
        lastDaemonAttempt = .distantPast
        lastSubscribedInterval = 0
        lastSubscribedNeeds = nil
    }

    /// Sends the self-stop and waits briefly so XPC delivers it before the
    /// connection is invalidated. The daemon usually dies before replying.
    private static func stopDaemon(_ source: DaemonMetricsSource) async {
        let request = KBDaemonActionRequest(label: KancerberoXPCNames.machService,
                                            domain: .system, action: .stop)
        let task = Task.detached(priority: .userInitiated) {
            _ = try? source.performDaemonAction(request)
        }
        try? await Task.sleep(for: .milliseconds(300))
        _ = await task.value
        source.stop()
    }

    private func refreshOnce() async {
        let needs = collectionNeeds
        let cadence = effectiveInterval
        localCadence = cadence
        let snapshot = await collector.refresh(cadence: cadence, needs: needs)
        // The daemon may have connected while the local collection was running;
        // never mix a local baseline into the daemon stream.
        guard !usingDaemon else { return }
        await apply(snapshot, source: .local, needs: needs)
    }

    private func apply(_ snapshot: KBCollectionSnapshot, source: SampleSource,
                       needs: KBCollectionNeeds = .all) async {
        applySequence &+= 1
        let sequence = applySequence
        if lastSampleSource != source {
            // Local and daemon snapshots are independent sample streams. Sharing
            // their counter baselines at launch can make a delta negative and
            // turn one tick into a GB/s spike.
            previousTimestamp = 0
            previousSourceCounters = [:]
            previousInterfaceCounters = [:]
            previousProcessEnergy = [:]
            previousProcessIO = [:]
            previousProcessGPU = [:]
            lastActivityNanoseconds = [:]
            activeSourceIDs = []
            trackedConnections = [:]
            trackedProcessPaths = [:]
            lastSampleSource = source
        }

        let now = snapshot.monotonicNanoseconds
        let elapsed = previousTimestamp == 0 || now <= previousTimestamp
            ? 0
            : Double(now - previousTimestamp) / 1_000_000_000.0
        let activeCadence: TimeInterval
        if source == .daemon {
            activeCadence = lastSubscribedInterval > 0 ? lastSubscribedInterval : effectiveInterval
        } else {
            activeCadence = localCadence
        }
        let validInterval = RateTiming.isValidGap(elapsed, cadence: activeCadence)

        if let io = DiskIOReader.current() {
            if validInterval, let previous = previousDiskIO {
                diskReadRate = io.bytesRead >= previous.bytesRead
                    ? Double(io.bytesRead - previous.bytesRead) / elapsed : 0
                diskWriteRate = io.bytesWritten >= previous.bytesWritten
                    ? Double(io.bytesWritten - previous.bytesWritten) / elapsed : 0
                diskReadOpsRate = io.readOperations >= previous.readOperations
                    ? Double(io.readOperations - previous.readOperations) / elapsed : 0
                diskWriteOpsRate = io.writeOperations >= previous.writeOperations
                    ? Double(io.writeOperations - previous.writeOperations) / elapsed : 0
            } else {
                diskReadRate = 0
                diskWriteRate = 0
                diskReadOpsRate = 0
                diskWriteOpsRate = 0
            }
            diskReadTotalBytes = io.bytesRead
            diskWriteTotalBytes = io.bytesWritten
            diskReadOperationsTotal = io.readOperations
            diskWriteOperationsTotal = io.writeOperations
            previousDiskIO = io
        }

        var sources = snapshot.sources
        var rates: [UInt32: KBRates] = [:]

        // Activity is tracked independently of the rate window: a flow that
        // moved bytes during a pause is still "active" for the configured
        // active window.
        for index in sources.indices {
            let id = sources[index].id
            guard let previous = previousSourceCounters[id] else { continue }
            let delta = sources[index].counters.positiveDelta(from: previous)
            if delta.rxBytes > 0 || delta.txBytes > 0 {
                lastActivityNanoseconds[id] = now
            }
        }

        if validInterval {
            for index in sources.indices {
                let id = sources[index].id
                if let previous = previousSourceCounters[id] {
                    let delta = sources[index].counters.positiveDelta(from: previous)
                    sources[index].rates = KBRates(
                        rxBytesPerSecond: Double(delta.rxBytes) / elapsed,
                        txBytesPerSecond: Double(delta.txBytes) / elapsed,
                        rxPacketsPerSecond: Double(delta.rxPackets) / elapsed,
                        txPacketsPerSecond: Double(delta.txPackets) / elapsed
                    )
                }
            }
            for item in snapshot.interfaces {
                if let previous = previousInterfaceCounters[item.id] {
                    let delta = item.counters.positiveDelta(from: previous)
                    rates[item.id] = KBRates(
                        rxBytesPerSecond: Double(delta.rxBytes) / elapsed,
                        txBytesPerSecond: Double(delta.txBytes) / elapsed,
                        rxPacketsPerSecond: Double(delta.rxPackets) / elapsed,
                        txPacketsPerSecond: Double(delta.txPackets) / elapsed
                    )
                }
            }
        }

        sources.sort {
            ($0.counters.rxBytes + $0.counters.txBytes) > ($1.counters.rxBytes + $1.counters.txBytes)
        }

        var sourceCounters: [String: KBCounters] = [:]
        for source in sources { sourceCounters[source.id] = source.counters }
        previousSourceCounters = sourceCounters

        let activeWindow =
            UInt64(KBPreferences.activeWindowSeconds) * 1_000_000_000
        lastActivityNanoseconds = lastActivityNanoseconds.filter {
            sourceCounters[$0.key] != nil
        }
        activeSourceIDs = Set(lastActivityNanoseconds.compactMap { id, stamp in
            now >= stamp && now - stamp <= activeWindow ? id : nil
        })

        var interfaceCounters: [UInt32: KBCounters] = [:]
        for item in snapshot.interfaces { interfaceCounters[item.id] = item.counters }
        previousInterfaceCounters = interfaceCounters
        previousTimestamp = now

        interfaces = snapshot.interfaces
        interfaceRates = rates
        var patchedProcesses = snapshot.processes
        if validInterval {
            var baseline: [KBProcessKey: (energy: UInt64, wakeups: UInt64)] = [:]
            for index in patchedProcesses.indices {
                guard var usage = patchedProcesses[index].usage else { continue }
                if usage.energyWatts == nil,
                   (patchedProcesses[index].uid == UInt32(getuid()) || isRoot),
                   let reading = ProcessEnergyReader.current(pid: patchedProcesses[index].pid) {
                    let key = patchedProcesses[index].id
                    usage.energyNanojoules = reading.energy
                    usage.interruptWakeups = reading.wakeups
                    usage.packageIdleWakeups = 0
                    if let prior = previousProcessEnergy[key],
                       reading.energy >= prior.energy {
                        usage.energyWatts = Double(reading.energy - prior.energy)
                            / 1_000_000_000 / elapsed
                        usage.wakeupsPerSecond = reading.wakeups >= prior.wakeups
                            ? Double(reading.wakeups - prior.wakeups) / elapsed
                            : 0
                    } else {
                        usage.energyWatts = 0
                        usage.wakeupsPerSecond = 0
                    }
                    baseline[key] = (reading.energy, reading.wakeups)
                }
                patchedProcesses[index].usage = usage
            }
            previousProcessEnergy = baseline
        }
        if validInterval {
            var ioBaseline: [KBProcessKey: (read: UInt64, written: UInt64)] = [:]
            for index in patchedProcesses.indices {
                guard var usage = patchedProcesses[index].usage else { continue }
                if usage.diskBytesReadPerSecond == nil,
                   (patchedProcesses[index].uid == UInt32(getuid()) || isRoot),
                   let reading = ProcessIOReader.current(pid: patchedProcesses[index].pid) {
                    let key = patchedProcesses[index].id
                    usage.diskBytesRead = reading.read
                    usage.diskBytesWritten = reading.written
                    usage.logicalWrites = reading.writes
                    if let prior = previousProcessIO[key], reading.read >= prior.read {
                        usage.diskBytesReadPerSecond =
                            Double(reading.read - prior.read) / elapsed
                        usage.diskBytesWrittenPerSecond = reading.written >= prior.written
                            ? Double(reading.written - prior.written) / elapsed : 0
                    } else {
                        usage.diskBytesReadPerSecond = 0
                        usage.diskBytesWrittenPerSecond = 0
                    }
                    ioBaseline[key] = (reading.read, reading.written)
                }
                patchedProcesses[index].usage = usage
            }
            previousProcessIO = ioBaseline
        }
        // A daemon built before the GPU fields existed leaves them nil. The
        // registry is readable without privileges, so fill them locally.
        if usingDaemon, needs.contains(.processGPU), patchedProcesses.contains(where: {
            $0.usage != nil && $0.usage?.gpuTimeNanoseconds == nil
        }) {
            var gpuBaseline: [KBProcessKey: UInt64] = [:]
            if let gpuTimes = ProcessGPUUsageReader.current() {
                for index in patchedProcesses.indices {
                    guard var usage = patchedProcesses[index].usage else { continue }
                    let key = patchedProcesses[index].id
                    let current = gpuTimes[patchedProcesses[index].pid] ?? 0
                    if usage.gpuTimeNanoseconds == nil {
                        usage.gpuTimeNanoseconds = current
                        if validInterval, let prior = previousProcessGPU[key] {
                            usage.gpuPercent = ProcessGPURate.percent(
                                current: current, previous: prior, elapsed: elapsed)
                        } else {
                            usage.gpuPercent = 0
                        }
                        gpuBaseline[key] = current
                    }
                    patchedProcesses[index].usage = usage
                }
            }
            previousProcessGPU = validInterval ? gpuBaseline : [:]
        }
        if !validInterval {
            // Baselines only advance inside a valid window; clear them after a
            // pause or source switch so the next real tick cannot divide a
            // multi-second delta by one cadence.
            previousProcessEnergy = [:]
            previousProcessIO = [:]
            previousProcessGPU = [:]
        }
        if needs.contains(.powerAssertions),
           patchedProcesses.contains(where: {
               $0.usage != nil && $0.usage?.preventingSleep == nil
           }), let sleeping = PowerAssertionsReader.current() {
            for index in patchedProcesses.indices {
                guard var usage = patchedProcesses[index].usage else { continue }
                let pid = patchedProcesses[index].pid
                usage.preventingSleep = sleeping.contains(pid)
                patchedProcesses[index].usage = usage
            }
        }

        // A daemon built before the full KERN_PROC_ALL enumeration can report
        // far fewer processes. Merge the identities macOS sees so every table
        // matches as Activity Monitor/btop; missing counters stay restricted.
        if usingDaemon {
            let reported = patchedProcesses.count
            let metadata = ProcessCollector.metadataSnapshot()
            let existing = Set(patchedProcesses.map(\.pid))
            let missing = metadata.filter { !existing.contains($0.pid) }
            daemonReportedProcessCount = reported
            daemonLocalProcessCount = metadata.count
            // The daemon snapshot and this local metadata snapshot are taken a
            // moment apart, so normal process churn always leaves a few PIDs in
            // `missing`. Only flag a genuinely old/truncating daemon when it
            // reports fewer processes than macOS for several snapshots in a row.
            let missingThreshold = max(8, metadata.count / 20)
            let significantMissing = !metadata.isEmpty
                && reported < metadata.count
                && missing.count >= missingThreshold
            if significantMissing {
                daemonIncompleteStreak += 1
                daemonCompleteStreak = 0
                if daemonIncompleteStreak >= 3 {
                    daemonProcessesIncomplete = true
                }
            } else {
                daemonCompleteStreak += 1
                daemonIncompleteStreak = 0
                if daemonCompleteStreak >= 2 {
                    daemonProcessesIncomplete = false
                }
            }
            if !missing.isEmpty {
                patchedProcesses.append(contentsOf: missing)
                patchedProcesses.sort { $0.pid < $1.pid }
            }
            // Older daemons predate processGroupID; kinfo_proc still exposes it
            // locally for every process, including other users' rows.
            var pgids: [Int32: Int32] = [:]
            for process in metadata {
                if let pgid = process.processGroupID {
                    pgids[process.pid] = pgid
                }
            }
            if !pgids.isEmpty {
                for index in patchedProcesses.indices
                where patchedProcesses[index].processGroupID == nil {
                    patchedProcesses[index].processGroupID =
                        pgids[patchedProcesses[index].pid]
                }
            }
        } else {
            daemonProcessesIncomplete = false
            daemonIncompleteStreak = 0
            daemonCompleteStreak = 0
            daemonReportedProcessCount = patchedProcesses.count
            daemonLocalProcessCount = patchedProcesses.count
        }
        let timestamp = snapshot.generatedAt
        // The rows, the process inventory and the connection history walk
        // every process and every flow; they are derived off the main actor so
        // the UI stays responsive, and dropped if a newer snapshot landed while
        // they were being computed.
        let thermalCoreCount: Int? = {
            guard usingDaemon, needs.contains(.temperature),
                  let measured = snapshot.hostMetrics,
                  measured.cpu.packageTemperatureCelsius == nil,
                  measured.cpu.cores.allSatisfy({ $0.temperatureCelsius == nil })
            else { return nil }
            let count = measured.cpu.coreCount > 0
                ? measured.cpu.coreCount : measured.cpu.cores.count
            return count > 0 ? count : nil
        }()
        let derivedInputs = ApplyDerivedInputs(
            processes: patchedProcesses,
            sources: sources,
            socketInventory: snapshot.socketInventory,
            timestamp: timestamp,
            trackedConnections: trackedConnections,
            trackedProcessPaths: trackedProcessPaths,
            processExitDates: processExitDates,
            thermalCoreCount: thermalCoreCount
        )
        let derived = await Task.detached(priority: .userInitiated) {
            ApplyDerived.compute(derivedInputs)
        }.value
        guard sequence == applySequence else { return }

        processes = patchedProcesses
        updateDaemonProcessState()
        self.sources = sources
        socketInventory = snapshot.socketInventory
        trackedConnections = derived.trackedConnections
        trackedProcessPaths = derived.trackedProcessPaths
        if derived.processExitDatesChanged {
            processExitDates = derived.processExitDates
        }
        if !derived.closedConnections.isEmpty {
            connectionHistory = ProcessConnectionHistory.trimmed(
                connectionHistory + derived.closedConnections)
        }
        // Pressure, GPU and battery are host-wide and readable without
        // privileges: fill them in when the daemon predates these fields.
        var host = snapshot.hostMetrics
        if var measured = host,
           measured.memory.pressurePercent == nil
            || measured.memory.pressureLevel == nil
            || measured.gpu == nil
            || measured.power == nil {
            let local = MemoryPressureReader.current()
            if measured.memory.pressurePercent == nil {
                measured.memory.pressurePercent = local.percent
            }
            if measured.memory.pressureLevel == nil {
                measured.memory.pressureLevel = local.level
            }
            if measured.gpu == nil {
                measured.gpu = GPUStatsReader.current()
            }
            if measured.power == nil {
                measured.power = PowerStatsReader.current()
            }
            host = measured
        }
        if var measured = host {
            measured.cpu.taskCount = patchedProcesses.count
            measured.cpu.threadCount = patchedProcesses.reduce(0) {
                $0 + ($1.usage?.threads ?? 0)
            }
            measured.cpu.threadsRestricted = patchedProcesses.reduce(0) {
                $0 + ($1.usage == nil ? 1 : 0)
            }
            // Temperature is read off the main actor (IOHID can take tens of
            // milliseconds) when the CPU section needs it. The daemon root does
            // not own a HID session, so the app fills it locally.
            if usingDaemon,
               let thermal = derived.thermal,
               measured.cpu.packageTemperatureCelsius == nil,
               measured.cpu.cores.allSatisfy({ $0.temperatureCelsius == nil }) {
                if measured.cpu.packageTemperatureCelsius == nil {
                    measured.cpu.packageTemperatureCelsius = thermal.packageCelsius
                }
                if measured.cpu.temperatureSource == nil {
                    measured.cpu.temperatureSource = thermal.source
                }
                for index in measured.cpu.cores.indices
                where measured.cpu.cores[index].temperatureCelsius == nil {
                    let core = measured.cpu.cores[index]
                    measured.cpu.cores[index].temperatureCelsius =
                        thermal.coreCelsius[core.index] ?? thermal.coreCelsius[index]
                }
            }
            host = measured
        }
        hostMetrics = host
        cpuProcessRows = derived.cpuRows
        let tableCadence = derived.cpuRows.count > 400 ? max(interval, 5.0) : interval
        if lastProcessTableRowsAt == .distantPast
            || lastProcessTableRowsSection != visibleSection
            || timestamp.timeIntervalSince(lastProcessTableRowsAt) >= tableCadence - 0.05 {
            processTableRows = derived.cpuRows
            lastProcessTableRowsAt = timestamp
            lastProcessTableRowsSection = visibleSection
        }
        resolveUserNames(for: patchedProcesses.map(\.uid))
        processInventory = derived.inventory
        if !usingDaemon {
            mode = snapshot.mode
        } else if snapshot.mode == .localFullNStat {
            mode = isRoot ? .daemonFull : .daemonRestricted
        } else {
            mode = snapshot.mode
        }
        privcheck = snapshot.privcheck
        lastError = snapshot.error
        lastUpdate = snapshot.generatedAt
        recordHistory(validRates: validInterval)
        refreshBatteryChargeGraph()
        dockIconController?.modelDidUpdate()
    }

    /// Rate histories are windows of fixed-size value arrays. When the elapsed
    /// gap is not a real sampling window (first sample, wake from sleep, source
    /// switch) skip the rate series instead of appending artificial zeros; the
    /// baselines were refreshed so the next tick is valid again.
    private func recordHistory(validRates: Bool) {
        let rates = systemRates
        if validRates {
            rxHistory.append(rates.rxBytesPerSecond)
            txHistory.append(rates.txBytesPerSecond)
            rxPacketHistory.append(rates.rxPacketsPerSecond)
            txPacketHistory.append(rates.txPacketsPerSecond)
            sampleDates.append(lastUpdate ?? Date())
        }

        if let host = hostMetrics {
            cpuUsageHistory.append(host.cpu.totalUsagePercent)
            cpuUserHistory.append(host.cpu.userPercent)
            cpuSystemHistory.append(host.cpu.systemPercent)
            cpuNiceHistory.append(host.cpu.nicePercent)
            if !host.cpu.cores.isEmpty {
                let usage = host.cpu.cores.map { core -> Double in
                    let value = core.usagePercent
                    return value.isFinite ? min(max(value, 0), 100) : 0
                }
                var next = coreUsageHistory
                if next.count > usage.count {
                    next.removeLast(next.count - usage.count)
                }
                while next.count < usage.count {
                    next.append([])
                }
                for index in usage.indices {
                    next[index].append(usage[index])
                    trim(&next[index], limit: 30)
                }
                coreUsageHistory = next
            }
            loadHistory.append(host.cpu.load1)
            threadHistory.append(Double(host.cpu.threadCount))
            let memory = host.memory
            memoryUsageHistory.append(memory.activityMonitorUsedFraction * 100)
            let total = max(Double(memory.totalBytes), 1)
            memoryAppHistory.append(Double(memory.appMemoryBytes) / total * 100)
            memoryWiredHistory.append(Double(memory.wiredBytes) / total * 100)
            memoryCompressedHistory.append(Double(memory.compressedBytes) / total * 100)
            memoryCachedHistory.append(Double(memory.cachedFileBytes) / total * 100)
            memoryFreeHistory.append(Double(memory.activityMonitorFreeBytes) / total * 100)
            if let pressure = host.memory.pressurePercent {
                memoryPressureHistory.append(pressure)
                memoryPressureLevelHistory.append(host.memory.pressureLevel ?? 0)
            }
            if let utilization = host.gpu?.utilizationPercent {
                gpuUsageHistory.append(utilization)
            }
        }

        if validRates {
            energyUsageHistory.append(processes.reduce(0.0) {
                $0 + ($1.usage?.energyWatts ?? 0)
            })
            wakeupHistory.append(processes.reduce(0.0) {
                $0 + ($1.usage?.wakeupsPerSecond ?? 0)
            })
            diskReadHistory.append(diskReadRate)
            diskWriteHistory.append(diskWriteRate)
            diskReadOpsHistory.append(diskReadOpsRate)
            diskWriteOpsHistory.append(diskWriteOpsRate)
        }

        let limit = 60
        // Traffic and Disk activity graphs display twice the samples.
        let graphLimit = 120
        trim(&rxHistory, limit: graphLimit)
        trim(&txHistory, limit: graphLimit)
        trim(&rxPacketHistory, limit: graphLimit)
        trim(&txPacketHistory, limit: graphLimit)
        trim(&sampleDates, limit: graphLimit)
        trim(&cpuUsageHistory, limit: limit)
        trim(&cpuUserHistory, limit: limit)
        trim(&cpuSystemHistory, limit: limit)
        trim(&cpuNiceHistory, limit: limit)
        trim(&loadHistory, limit: limit)
        trim(&threadHistory, limit: limit)
        trim(&memoryUsageHistory, limit: limit)
        trim(&memoryAppHistory, limit: limit)
        trim(&memoryWiredHistory, limit: limit)
        trim(&memoryCompressedHistory, limit: limit)
        trim(&memoryCachedHistory, limit: limit)
        trim(&memoryFreeHistory, limit: limit)
        trim(&memoryPressureHistory, limit: limit)
        trim(&memoryPressureLevelHistory, limit: limit)
        trim(&gpuUsageHistory, limit: limit)
        trim(&energyUsageHistory, limit: limit)
        trim(&wakeupHistory, limit: limit)
        trim(&diskReadHistory, limit: graphLimit)
        trim(&diskWriteHistory, limit: graphLimit)
        trim(&diskReadOpsHistory, limit: graphLimit)
        trim(&diskWriteOpsHistory, limit: graphLimit)
    }

    /// Clears every graph history (Dock icon "Clear History").
    func clearHistories() {
        rxHistory.removeAll()
        txHistory.removeAll()
        rxPacketHistory.removeAll()
        txPacketHistory.removeAll()
        sampleDates.removeAll()
        cpuUsageHistory.removeAll()
        cpuUserHistory.removeAll()
        cpuSystemHistory.removeAll()
        cpuNiceHistory.removeAll()
        coreUsageHistory.removeAll()
        loadHistory.removeAll()
        threadHistory.removeAll()
        memoryUsageHistory.removeAll()
        memoryAppHistory.removeAll()
        memoryWiredHistory.removeAll()
        memoryCompressedHistory.removeAll()
        memoryCachedHistory.removeAll()
        memoryFreeHistory.removeAll()
        memoryPressureHistory.removeAll()
        memoryPressureLevelHistory.removeAll()
        gpuUsageHistory.removeAll()
        energyUsageHistory.removeAll()
        wakeupHistory.removeAll()
        diskReadHistory.removeAll()
        diskWriteHistory.removeAll()
        diskReadOpsHistory.removeAll()
        diskWriteOpsHistory.removeAll()
        processTableRows = cpuProcessRows
        dockIconController?.modelDidUpdate()
    }

    private func trim<Element>(_ values: inout [Element], limit: Int) {
        if values.count > limit {
            values.removeFirst(values.count - limit)
        }
    }

    /// `getpwuid_r` can block on directory-service accounts, so resolve only
    /// unknown uids on a detached task and cache both hits and misses.
    private func resolveUserNames(for uids: [UInt32]) {
        let known = Set(userNames.keys)
        let missing = Set(uids).subtracting(known).subtracting(resolvingUIDs)
        guard !missing.isEmpty else { return }
        let targets = Array(missing)
        resolvingUIDs.formUnion(targets)

        Task { [weak self] in
            let resolved = await Task.detached(priority: .utility) {
                var names: [UInt32: String] = [:]
                for uid in targets {
                    if let name = UserCollector.name(for: uid) {
                        names[uid] = name
                    }
                }
                return names
            }.value

            guard let self else { return }
            for uid in targets {
                self.userNames[uid] = resolved[uid] ?? String(uid)
            }
            self.resolvingUIDs.subtract(targets)
        }
    }

    func userName(for uid: UInt32) -> String {
        userNames[uid] ?? String(uid)
    }

    // MARK: - Connection history

    func processExitDate(pid: Int32, path: String) -> Date? {
        if let exact = processExitDates["\(pid)|\(path)"] { return exact }
        guard path.isEmpty else { return nil }
        let prefix = "\(pid)|"
        return processExitDates.compactMap { key, date in
            key.hasPrefix(prefix) ? date : nil
        }.max()
    }

    /// Estimated wall-clock start for a currently open NetworkStatistics
    /// source, using the same heuristic as closed connections.
    func connectionStartDate(for source: KBNStatSource) -> Date {
        let now = Date()
        return ProcessConnectionHistory.estimatedStartDate(
            for: source,
            firstSeenAt: trackedConnections[source.id]?.firstSeenAt ?? now,
            endedAt: now)
    }

    // MARK: - Reverse DNS

    func hostName(for address: String) -> String? {
        hostNames[address]
    }

    func hostName(for endpoint: KBEndpoint) -> String? {
        guard endpoint.family == 4 || endpoint.family == 6 else { return nil }
        return hostNames[endpoint.address]
    }

    /// Starts bounded reverse lookups for addresses that are not cached, not
    /// cached as unresolved, and not already in flight. Results are applied one
    /// by one on the main actor so cells switch from the IP to the hostname as
    /// each query finishes.
    func requestHostNames(_ addresses: [String]) {
        let targets = Set(addresses.filter {
            HostNameResolver.isResolvableAddress($0)
                && hostNames[$0] == nil
                && !unresolvedHostNames.contains($0)
                && !resolvingHostNames.contains($0)
        })
        guard !targets.isEmpty else { return }

        let batch = targets.sorted()
        resolvingHostNames.formUnion(batch)

        // Unstructured on purpose: switching tabs or filtering must not cancel
        // lookups whose results still improve the session cache.
        Task { [weak self] in
            guard let self else { return }
            await withTaskGroup(of: (address: String, name: String?).self) { group in
                var pending = batch.makeIterator()
                for _ in 0..<HostNameResolver.maxConcurrentLookups {
                    guard let address = pending.next() else { break }
                    group.addTask {
                        (address, await HostNameResolver.hostNameAsync(for: address))
                    }
                }
                for await result in group {
                    self.applyHostName(result.name, for: result.address)
                    if let address = pending.next() {
                        group.addTask {
                            (address, await HostNameResolver.hostNameAsync(for: address))
                        }
                    }
                }
            }
            self.resolvingHostNames.subtract(batch)
        }
    }

    private func applyHostName(_ name: String?, for address: String) {
        if let name, !name.isEmpty {
            hostNames[address] = name
        } else {
            unresolvedHostNames.insert(address)
        }
    }
}

// MARK: - Off-main snapshot derivation

/// Connection tracked between samples, keyed by `KBNStatSource.id`.
private struct TrackedConnection: Sendable {
    var source: KBNStatSource
    var firstSeenAt: Date
    var processPath: String
}

/// Inputs for the per-snapshot work that does not need the main actor.
private struct ApplyDerivedInputs: Sendable {
    var processes: [KBProcessInfo]
    var sources: [KBNStatSource]
    var socketInventory: KBSocketInventory?
    var timestamp: Date
    var trackedConnections: [String: TrackedConnection]
    var trackedProcessPaths: [KBProcessKey: String]
    var processExitDates: [String: Date]
    var thermalCoreCount: Int? = nil
}

private struct ApplyDerivedOutputs: Sendable {
    var cpuRows: [CPUProcessRow]
    var inventory: [ProcessInventoryRow]
    var trackedConnections: [String: TrackedConnection]
    var trackedProcessPaths: [KBProcessKey: String]
    var processExitDates: [String: Date]
    var processExitDatesChanged: Bool
    var closedConnections: [ProcessConnectionHistoryEntry]
    var thermal: KBThermalReading? = nil
}

/// Builds the table rows, the networked-process inventory and the connection
/// history from one snapshot. Pure: safe on any thread, no shared state.
private enum ApplyDerived {
    static func compute(_ inputs: ApplyDerivedInputs) -> ApplyDerivedOutputs {
        let cpuRows = inputs.processes.map { CPUProcessRow(process: $0) }
        let inventory = ProcessInventoryBuilder.build(
            processes: inputs.processes,
            sources: inputs.sources,
            socketInventory: inputs.socketInventory
        )
        let (exitDates, exitDatesChanged, trackedPaths) = processExits(inputs)
        let (closed, connections) = closedConnections(inputs)
        return ApplyDerivedOutputs(
            cpuRows: cpuRows,
            inventory: inventory,
            trackedConnections: connections,
            trackedProcessPaths: trackedPaths,
            processExitDates: exitDates,
            processExitDatesChanged: exitDatesChanged,
            closedConnections: closed
        )
    }

    /// Tracks processes that disappear from the sampled inventory so the
    /// connection history window can show an exit day and time.
    private static func processExits(_ inputs: ApplyDerivedInputs)
        -> (dates: [String: Date], changed: Bool, tracked: [KBProcessKey: String]) {
        let timestamp = inputs.timestamp
        let currentKeys = Set(inputs.processes.map(\.id))
        var updated = inputs.processExitDates
        var changed = false
        if !inputs.trackedProcessPaths.isEmpty {
            for (key, path) in inputs.trackedProcessPaths
            where !currentKeys.contains(key) {
                updated["\(key.pid)|\(path)"] = timestamp
            }
            if updated.count > 2_000 {
                let newest = updated.sorted { $0.value > $1.value }.prefix(2_000)
                updated = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
            }
            changed = updated != inputs.processExitDates
        }
        var next: [KBProcessKey: String] = [:]
        next.reserveCapacity(inputs.processes.count)
        for process in inputs.processes {
            next[process.id] = process.path
        }
        return (updated, changed, next)
    }

    /// Records connections that were present in the previous sample and are
    /// gone now, with their last cumulative counters as the sent/received
    /// totals. The baseline is cleared whenever the SampleSource changes so a
    /// local ↔ daemon switch does not look like every flow closed at once.
    private static func closedConnections(_ inputs: ApplyDerivedInputs)
        -> (closed: [ProcessConnectionHistoryEntry], tracked: [String: TrackedConnection]) {
        let timestamp = inputs.timestamp
        var pathsByPID: [Int32: String] = [:]
        for process in inputs.processes where !process.path.isEmpty {
            pathsByPID[process.pid] = process.path
        }
        var currentByID: [String: KBNStatSource] = [:]
        for source in inputs.sources where source.pid > 0 {
            currentByID[source.id] = source
        }
        var closed: [ProcessConnectionHistoryEntry] = []
        for (id, tracked) in inputs.trackedConnections where currentByID[id] == nil {
            let startedAt = ProcessConnectionHistory.estimatedStartDate(
                for: tracked.source,
                firstSeenAt: tracked.firstSeenAt,
                endedAt: timestamp)
            closed.append(ProcessConnectionHistoryEntry(
                source: tracked.source,
                startedAt: startedAt,
                endedAt: timestamp,
                processPath: pathsByPID[tracked.source.pid] ?? tracked.processPath))
        }
        var next: [String: TrackedConnection] = [:]
        next.reserveCapacity(currentByID.count)
        for (id, source) in currentByID {
            let previous = inputs.trackedConnections[id]
            next[id] = TrackedConnection(
                source: source,
                firstSeenAt: previous?.firstSeenAt ?? timestamp,
                processPath: pathsByPID[source.pid] ?? previous?.processPath ?? "")
        }
        return (closed, next)
    }
}

