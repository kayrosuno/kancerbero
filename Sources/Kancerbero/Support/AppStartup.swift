import AppKit
import SwiftUI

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

    func open(_ windowID: String) {
        NSApp.activate(ignoringOtherApps: true)
        openWindow?(id: windowID)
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
