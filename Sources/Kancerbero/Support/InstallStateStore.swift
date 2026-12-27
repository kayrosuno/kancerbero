import Foundation
import KancerberoCore
import ServiceManagement

/// Persists the installation record in Application Support and keeps the last
/// known permission snapshot. This is separate from the file log: the log is
/// an append-only trail; this JSON is the current state.
///
/// The store is intentionally a singleton because the app delegate, RootView
/// and the setup assistant all need it before or outside the SwiftUI
/// environment.
@MainActor
final class InstallStateStore {
    static let shared = InstallStateStore()

    private(set) var state: KBInstallState

    var stateFileURL: URL { fileURL }

    private let fileURL: URL
    private let writeQueue = DispatchQueue(
        label: "uno.kayros.kancerbero.install-state",
        qos: .utility
    )
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    private init() {
        fileURL = Self.makeFileURL()
        state = Self.loadOrCreate(at: fileURL)
        if CommandLine.arguments.contains("--reset-onboarding") {
            state.onboarding = .empty
            save(reason: "reset-onboarding")
            KBLog.notice("onboarding reset from command line", category: .onboarding)
        }
    }

    // MARK: - Launch

    func recordLaunch(appVersion: String,
                      appBuild: String,
                      macOSVersion: String,
                      bundlePath: String,
                      inApplications: Bool) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let isCapture = CommandLine.arguments.contains("--screenshot")
            || CommandLine.arguments.contains("--screenshot-dock")
        if !isCapture, state.lastLaunchPID != pid {
            state.launchCount += 1
            state.lastLaunchPID = pid
        }
        state.lastLaunchAt = Date()
        state.variant = Self.buildVariant
        state.appVersion = appVersion
        state.appBuild = appBuild
        state.macOSVersion = macOSVersion
        state.bundlePath = bundlePath
        state.inApplications = inApplications
        state.logDirectory = KBLog.directory.path
        save(reason: "launch")
    }

    // MARK: - Onboarding

    /// True only for the first launch of an installed release build. Debug
    /// builds do not present the assistant automatically; neither do
    /// diagnostic launches.
    func shouldAutoPresentOnboarding() -> Bool {
#if DEBUG
        return false
#else
        let arguments = CommandLine.arguments
        let isDiagnostic = arguments.contains("--register-service")
            || arguments.contains("--unregister-service")
            || arguments.contains("--screenshot")
            || arguments.contains("--screenshot-dock")
            || arguments.contains("--show-status")
            || arguments.contains("--show-setup")
        guard !isDiagnostic else { return false }
        return state.onboarding.shownAt == nil
            && state.onboarding.completedAt == nil
            && !state.onboarding.migratedExistingUser
#endif
    }

    /// Marks a pre-existing installation so an update does not show the
    /// first-run assistant. `UserDefaults` evidence is checked at load time;
    /// this covers live state (an already registered daemon or filter) once the
    /// models have refreshed.
    func adoptExistingInstallIfNeeded(model: AppModel, filter: FilterModel) {
        guard state.onboarding.shownAt == nil,
              state.onboarding.completedAt == nil,
              !state.onboarding.migratedExistingUser else { return }
        // `.requiresApproval` is not evidence of an existing installation: the
        // app itself can reach it by auto-registering on a fresh launch.
        guard model.serviceStatus == .enabled
                || filter.controller.state.isEnabled
                || filter.dns.isManagerEnabled
                || FilterRuleStore.isInitialized else { return }
        state.onboarding.completedAt = Date()
        state.onboarding.migratedExistingUser = true
        save(reason: "adopt-existing-install")
        KBLog.notice("adopted pre-existing installation; onboarding will not auto-present",
                     category: .onboarding)
    }

    func markOnboardingShown() {
        guard state.onboarding.shownAt == nil else { return }
        state.onboarding.shownAt = Date()
        save(reason: "onboarding-shown")
    }

    func setOnboardingStep(_ step: String) {
        guard state.onboarding.lastStep != step else { return }
        state.onboarding.lastStep = step
        save(reason: "onboarding-step")
    }

    func markOnboardingCompleted(withWarnings: Bool) {
        state.onboarding.completedAt = Date()
        state.onboarding.finishedWithWarnings = withWarnings
        save(reason: "onboarding-completed")
    }

    func markOnboardingSkipped() {
        guard state.onboarding.completedAt == nil else { return }
        state.onboarding.skippedAt = Date()
        save(reason: "onboarding-skipped")
    }

    // MARK: - Permissions

    func recordSnapshot(model: AppModel, filter: FilterModel, reason: String) {
        let snapshot = Self.snapshot(model: model, filter: filter)
        guard snapshot != state.permissions else { return }
        state.permissions = snapshot
        save(reason: reason)
        KBLog.notice(
            "permissions daemon=\(snapshot.daemonService) "
                + "connected=\(snapshot.daemonConnected) "
                + "filter=\(snapshot.filterState) "
                + "filterConnected=\(snapshot.filterConnected) "
                + "dns=\(snapshot.dnsState) fda=\(snapshot.fda) (\(reason))",
            category: .permissions
        )
    }

    func flush() {
        writeQueue.sync {}
    }

    // MARK: - Persistence

    private func save(reason: String) {
        do {
            let data = try encoder.encode(state)
            let fileURL = self.fileURL
            writeQueue.async {
                Self.write(data, to: fileURL)
            }
        } catch {
            KBLog.error("install-state encode failed: \(error.localizedDescription)",
                        category: .app)
        }
    }

    private static func write(_ data: Data, to fileURL: URL) {
        let directory = fileURL.deletingLastPathComponent()
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try data.write(to: fileURL, options: [.atomic])
            try fileManager.setAttributes([.posixPermissions: 0o600],
                                          ofItemAtPath: fileURL.path)
        } catch {
            KBLog.error("install-state write failed: \(error.localizedDescription)",
                        category: .app)
        }
    }

    private static func loadOrCreate(at fileURL: URL) -> KBInstallState {
        let fileManager = FileManager.default
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        if let data = try? Data(contentsOf: fileURL) {
            if var decoded = try? decoder.decode(KBInstallState.self, from: data) {
                // Previous App Store builds shipped without the assistant.
                // Mark those existing installations as migrated so an update
                // does not present the first-run assistant mid-use.
                if decoded.variant == "appStore",
                   decoded.onboarding.shownAt == nil,
                   decoded.onboarding.completedAt == nil,
                   decoded.onboarding.lastStep == nil,
                   !decoded.onboarding.migratedExistingUser,
                   decoded.launchCount > 0 {
                    decoded.onboarding.migratedExistingUser = true
                    KBLog.notice("adopted pre-existing App Store installation",
                                 category: .onboarding)
                }
                return decoded
            }
            let stamp = ISO8601DateFormatter().string(from: Date())
                .replacingOccurrences(of: ":", with: "-")
            let corrupt = fileURL.deletingLastPathComponent()
                .appendingPathComponent("install-state.corrupt-\(stamp).json")
            try? fileManager.moveItem(at: fileURL, to: corrupt)
            KBLog.error("install-state was unreadable; moved to \(corrupt.lastPathComponent)",
                        category: .app)
        }

        let fresh = freshState(hasPriorUse: hasPriorUseEvidence())
        if fresh.onboarding.migratedExistingUser {
            KBLog.notice("created install state for a pre-existing installation",
                         category: .onboarding)
        }
        do {
            let data = try JSONEncoder.iso8601Encoder.encode(fresh)
            try fileManager.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try data.write(to: fileURL, options: [.atomic])
            try fileManager.setAttributes([.posixPermissions: 0o600],
                                          ofItemAtPath: fileURL.path)
        } catch {
            KBLog.error("could not create install-state: \(error.localizedDescription)",
                        category: .app)
        }
        return fresh
    }

    private static func makeFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("Kancerbero", isDirectory: true)
            .appendingPathComponent("install-state.json")
    }

    private static func freshState(hasPriorUse: Bool) -> KBInstallState {
        let now = Date()
        var onboarding = KBOnboardingState.empty
        if hasPriorUse {
            onboarding.completedAt = now
            onboarding.migratedExistingUser = true
        }
        let bundle = Bundle.main
        return KBInstallState(
            variant: buildVariant,
            firstLaunchAt: now,
            lastLaunchAt: now,
            launchCount: 0,
            lastLaunchPID: 0,
            appVersion: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString")
                as? String ?? "—",
            appBuild: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—",
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            bundlePath: bundle.bundlePath,
            inApplications: bundle.bundlePath.hasPrefix("/Applications/"),
            onboarding: onboarding,
            permissions: .unknown,
            logDirectory: KBLog.directory.path
        )
    }

    private static func hasPriorUseEvidence() -> Bool {
        // Do not include NSInitialToolTipDelay: the app writes it on every launch.
        let keys = [
            "daemon.registrationFingerprint",
            "daemon.registrationLayoutVersion",
            "daemon.autoRegisterDisabled",
            "filterRules.v1",
            "filterRemembered.v1",
            "filterBlockAll.v1",
            "selectedSection",
            "networkingTab",
            "diskTab",
            "applicationsTab",
            "appearanceMode",
            "dockIconStyle",
            "startupSamplingInterval",
            "activeConnectionWindowSeconds",
            "diskByteUnitSystem",
            "tabAnimationsEnabled",
            "statusBarTextAnimationsEnabled"
        ]
        let defaults = UserDefaults.standard
        return keys.contains { defaults.object(forKey: $0) != nil }
    }

    private static var buildVariant: String {
#if APP_STORE
        return "appStore"
#elseif DEBUG
        return "debug"
#else
        return "direct"
#endif
    }

    // MARK: - Snapshot mapping

    private static func snapshot(model: AppModel, filter: FilterModel) -> KBPermissionSnapshot {
        KBPermissionSnapshot(
            daemonService: daemonServiceLabel(model.serviceStatus),
            daemonProcessRunning: model.daemonProcessRunning,
            daemonConnected: model.usingDaemon,
            daemonIsRoot: model.daemonIsRoot,
            filterState: filterStateLabel(filter.controller.state),
            filterConnected: filter.isConnected,
            filterRequiresReboot: filter.controller.requiresReboot,
            dnsState: dnsStateLabel(filter.dns.state),
            fda: model.fullDiskAccess.rawValue
        )
    }

    private static func daemonServiceLabel(_ status: SMAppService.Status) -> String {
        switch status {
        case .notRegistered: return "notRegistered"
        case .enabled: return "enabled"
        case .requiresApproval: return "requiresApproval"
        case .notFound: return "notFound"
        @unknown default: return "unknown"
        }
    }

    private static func filterStateLabel(_ state: FilterController.State) -> String {
        switch state {
        case .unsupported: return "unsupported"
        case .notInstalled: return "notInstalled"
        case .requiresApproval: return "requiresApproval"
        case .activating: return "activating"
        case .disabled: return "disabled"
        case .enabled: return "enabled"
        case .failed: return "failed"
        }
    }

    private static func dnsStateLabel(_ state: DNSProxyController.DNSProxyState) -> String {
        switch state {
        case .unsupported: return "unsupported"
        case .notInstalled: return "notInstalled"
        case .requiresApproval: return "requiresApproval"
        case .activating: return "activating"
        case .disabled: return "disabled"
        case .enabled: return "enabled"
        case .failed: return "failed"
        }
    }
}

private extension JSONEncoder {
    static var iso8601Encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}
