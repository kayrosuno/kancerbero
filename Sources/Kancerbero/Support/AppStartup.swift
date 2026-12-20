import AppKit
import SwiftUI
import KancerberoFilterContract

/// One-shot app startup shared by the main window and the standalone Settings
/// window, so Settings works without the dashboard ever being created.
@MainActor
enum AppStartup {
    private static var started = false

    static func run(model: AppModel,
                    disk: DiskModel,
                    filter: FilterModel,
                    dockIcon: DockIconController) async {
        guard !started else { return }
        started = true

#if !APP_STORE
        if CommandLine.arguments.contains("--register-service") {
            await model.registerDaemonService(openApprovalSettings: false)
            print("service status: \(model.serviceStatus)")
        } else if CommandLine.arguments.contains("--unregister-service") {
            await model.unregisterDaemonService()
            print("service status: \(model.serviceStatus)")
        }
#endif
        model.start()
        // Privileged fallback for unlocking encrypted volumes; the app tries
        // in-process first and only escalates on a privilege failure.
        disk.unlockEscalation = { request in
            await model.unlockVolume(request)
        }
        filter.start()
        dockIcon.start(model: model)
        ApplicationLog.shared.launch(model: model, filter: filter, store: .shared)
        Task {
            await filter.refreshActivationState()
            ApplicationLog.shared.recordStateChange("startup")
        }
        await ScreenshotMode.runIfRequested(model: model)
    }
}


/// App-wide references to the models owned by `KancerberoApp`, so AppKit entry
/// points can run headless actions (filter power, standalone windows) against
/// the same instances the UI uses.
@MainActor
final class AppServices {
    static let shared = AppServices()

    private var model: AppModel?
    private var disk: DiskModel?
    private var filterModel: FilterModel?
    private var dockIcon: DockIconController?

    func configure(model: AppModel,
                   disk: DiskModel,
                   filter: FilterModel,
                   dockIcon: DockIconController) {
        self.model = model
        self.disk = disk
        self.filterModel = filter
        self.dockIcon = dockIcon
    }

    func startIfNeeded() async {
        guard let model, let disk, let filterModel, let dockIcon else { return }
        await AppStartup.run(model: model, disk: disk,
                             filter: filterModel, dockIcon: dockIcon)
    }

    func setFilterEnabled(_ enabled: Bool) async {
        await startIfNeeded()
        guard let filterModel else { return }
        if enabled {
            await filterModel.enableFilter()
        } else {
            await filterModel.disableFilter()
        }
    }
}

/// Minimal filter power path for a cold headless launch: updates the logical
/// switch in the shared store, prepares the app-owned NE configuration when
/// needed and publishes the runtime state, without starting the app models,
/// Dock icon, notifications or the filter XPC client.
@MainActor
final class HeadlessFilterPower {
    private let controller = FilterController(host: .app)

    func setEnabled(_ enabled: Bool) async {
        FilterRuleStore.migrateFilterActiveIfNeeded()
        if let payload = FilterRuleStore.load() {
            if payload.snapshot.filterActive != enabled {
                var snapshot = payload.snapshot
                snapshot.filterActive = enabled
                FilterRuleStore.save(snapshot)
            }
        } else {
            FilterRuleStore.save(FilterRuleSnapshot(filterActive: enabled))
        }

        await controller.refresh()
        if enabled, !controller.state.isEnabled, controller.isSupported {
            await controller.enable()
        }
        FilterRuntimeState.publish(filterEnabled: controller.state.isEnabled,
                                   dnsEnabled: FilterRuntimeState.dnsEnabled,
                                   extensionBuild: FilterRuntimeState.extensionBuild)
    }
}

/// Captures SwiftUI's `openWindow` action so AppKit entry points (URL routes,
/// cold settings-only launches) can present the main window.
@MainActor
final class AppWindowBridge {
    static let shared = AppWindowBridge()

    var openWindow: OpenWindowAction?

    func openMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = MainWindowRegistry.shared.window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        openWindow?(id: MainWindow.id)
    }

    /// Opens an independent window before activating the app. Activating an
    /// app with no visible windows makes SwiftUI reopen the main WindowGroup,
    /// so the window must exist first. `completion` runs after activation.
    func open(_ windowID: String, completion: (@MainActor () -> Void)? = nil) {
        openWindow?(id: windowID)
        waitForVisibleWindowThenActivate(attempts: 20, completion: completion)
    }

    /// Activates the app only once SwiftUI has actually ordered a window in,
    /// so activating an app with no visible windows does not make the main
    /// WindowGroup appear alongside the requested independent window.
    private func waitForVisibleWindowThenActivate(attempts: Int,
                                                  completion: (@MainActor () -> Void)?) {
        Task { @MainActor in
            if NSApp.windows.contains(where: \.isVisible) || attempts == 0 {
                NSApp.activate(ignoringOtherApps: true)
                completion?()
            } else {
                try? await Task.sleep(for: .milliseconds(25))
                waitForVisibleWindowThenActivate(attempts: attempts - 1,
                                                 completion: completion)
            }
        }
    }
}

private struct AppWindowBridgeModifier: ViewModifier {
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onAppear {
            AppWindowBridge.shared.openWindow = openWindow
        }
    }
}

extension View {
    func registerAppWindowBridge() -> some View {
        modifier(AppWindowBridgeModifier())
    }
}
