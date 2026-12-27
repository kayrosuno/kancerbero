import Foundation
import Observation

@MainActor
@Observable
final class SetupModel {
    enum Step: String, CaseIterable, Identifiable {
        case welcome
        case daemon
        case menuBar = "menu-bar"
        case networkExtension = "network-extension"
        case optional
        case finish

        var id: String { rawValue }

        /// Steps shown by this build. The Mac App Store variant has no root
        /// daemon; its login item of the menu bar replaces that step.
        static var activeSteps: [Step] {
#if APP_STORE
            return [.welcome, .menuBar, .networkExtension, .optional, .finish]
#else
            return [.welcome, .daemon, .networkExtension, .optional, .finish]
#endif
        }

        var title: String {
            switch self {
            case .welcome: return String(localized: "Welcome", comment: "Setup step")
            case .daemon: return String(localized: "Background service", comment: "Setup step")
            case .menuBar: return String(localized: "Menu bar icon", comment: "Setup step")
            case .networkExtension: return String(localized: "Network extension", comment: "Setup step")
            case .optional: return String(localized: "Optional access", comment: "Setup step")
            case .finish: return String(localized: "Finish", comment: "Setup step")
            }
        }

        var symbol: String {
            switch self {
            case .welcome: return "sparkles"
            case .daemon: return "gearshape.2"
            case .menuBar: return "menubar.rectangle"
            case .networkExtension: return "network.badge.shield.half.filled"
            case .optional: return "lock.shield"
            case .finish: return "checkmark.seal"
            }
        }
    }

    var step: Step = .welcome
    private(set) var lastRefreshAt: Date?
    private(set) var isWorking = false
    private(set) var didComplete = false
    private var attemptsStarted = false
    private var presentedOrigin: SetupOrigin = .manual

    init(arguments: [String] = CommandLine.arguments) {
        if let index = arguments.firstIndex(of: "--setup-step"),
           index + 1 < arguments.count,
           let requested = Step(rawValue: arguments[index + 1]),
           Step.activeSteps.contains(requested) {
            step = requested
        }
    }

    var isFirstStep: Bool { step == Step.activeSteps.first }
    var isLastStep: Bool { step == Step.activeSteps.last }

    func select(_ step: Step) {
        guard Step.activeSteps.contains(step) else { return }
        self.step = step
        InstallStateStore.shared.setOnboardingStep(step.rawValue)
    }

    func goBack() {
        let steps = Step.activeSteps
        guard let index = steps.firstIndex(of: step), index > 0 else { return }
        select(steps[index - 1])
    }

    func goNext() {
        let steps = Step.activeSteps
        guard let index = steps.firstIndex(of: step),
              index + 1 < steps.count else { return }
        select(steps[index + 1])
    }

    func windowDidAppear(model: AppModel, filter: FilterModel) {
        let origin = SetupLaunch.pendingOrigin
        SetupLaunch.pendingOrigin = .manual
        presentedOrigin = origin
        if origin == .auto {
            InstallStateStore.shared.markOnboardingShown()
        }
        InstallStateStore.shared.setOnboardingStep(step.rawValue)
        KBLog.info("setup presented origin=\(origin) step=\(step.rawValue)",
                   category: .onboarding)

        if origin == .auto, !attemptsStarted {
            attemptsStarted = true
            Task { [weak self] in
                await self?.beginAttempts(model: model, filter: filter)
            }
        }
    }

    func windowDidDisappear() {
        guard !didComplete else { return }
        guard presentedOrigin != .diagnostic else { return }
        InstallStateStore.shared.markOnboardingSkipped()
        KBLog.info("setup closed without finishing", category: .onboarding)
    }

    func beginAttempts(model: AppModel, filter: FilterModel) async {
        isWorking = true
        defer { isWorking = false }
        KBLog.notice("setup starting automatic attempts", category: .onboarding)

#if APP_STORE
        model.refreshMenuBarServiceStatus()
        await filter.refreshActivationState()

        if model.canManageMenuBarService,
           model.menuBarServiceDesired,
           model.menuBarHelperPresent,
           model.menuBarServiceStatus == .notRegistered {
            await model.registerMenuBarService(openApprovalSettings: false)
        }
#else
        model.refreshServiceStatus()
        await filter.refreshActivationState()

        if model.canManageDaemonService,
           model.serviceStatus == .notRegistered,
           model.daemonHelperPresent,
           model.daemonPlistPresent {
            await model.registerDaemonService(openApprovalSettings: false)
        }
#endif

        if filter.controller.isSupported {
            if filter.controller.state.isEnabled {
                if !filter.isConnected {
                    await filter.connect()
                }
            } else {
                await filter.enableFilter()
            }
        }

        InstallStateStore.shared.recordSnapshot(model: model, filter: filter,
                                                reason: "setup.attempts")
        KBLog.notice("setup automatic attempts finished", category: .onboarding)
    }

    func refreshNow(model: AppModel, filter: FilterModel,
                    recheckPending: Bool = false) async {
#if APP_STORE
        model.refreshMenuBarServiceStatus()
#else
        model.refreshDaemonSetupState()
        model.refreshFullDiskAccess()
#endif
        await filter.refreshActivationState(recheckPending: recheckPending)
        InstallStateStore.shared.recordSnapshot(model: model, filter: filter,
                                                reason: "setup.poll")
        lastRefreshAt = Date()
    }

    /// Returns the warnings shown on the finish step before completing.
    static func warnings(model: AppModel, filter: FilterModel) -> [String] {
        var warnings: [String] = []
#if APP_STORE
        if model.menuBarServiceDesired,
           (!model.menuBarHelperPresent || model.menuBarServiceStatus != .enabled) {
            warnings.append(String(localized: "The menu bar icon is not enabled.", comment: "Setup warning"))
        }
#else
        if !model.usingDaemon {
            warnings.append(String(localized: "The background service is not connected.", comment: "Setup warning"))
        }
#endif
        if !(filter.controller.state.isEnabled && filter.isConnected) {
            warnings.append(String(localized: "The network extension is not running.", comment: "Setup warning"))
        }
        if !model.appIsInApplications {
            warnings.append(String(localized: "Kancerbero is not in /Applications.", comment: "Setup warning"))
        }
        return warnings
    }

    func finish(model: AppModel, filter: FilterModel) -> [String] {
        let warnings = Self.warnings(model: model, filter: filter)
        InstallStateStore.shared.markOnboardingCompleted(withWarnings: !warnings.isEmpty)
        InstallStateStore.shared.recordSnapshot(model: model, filter: filter,
                                                reason: "setup.finish")
        didComplete = true
        KBLog.notice("setup finished warnings=\(warnings.count)", category: .onboarding)
        return warnings
    }

    // MARK: - Actions

    func registerDaemon(model: AppModel) {
        Task { await model.registerDaemonService() }
    }

    func retryDaemon(model: AppModel) {
        model.retryDaemonConnection()
    }

    func registerMenuBar(model: AppModel) {
        Task { await model.enableMenuBarService() }
    }

    func enableFilter(filter: FilterModel) {
        Task { await filter.enableFilter() }
    }

    func checkAgain(model: AppModel, filter: FilterModel) {
        Task { await refreshNow(model: model, filter: filter, recheckPending: true) }
    }

    func enableDNS(filter: FilterModel) {
        Task { _ = await filter.enableDNSCapture() }
    }
}
