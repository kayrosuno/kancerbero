import AppKit

/// Opens the main app from the login item. URL routes prefer an already
/// running instance; the bundle fallback handles a missing/cold app.
enum AppLauncher {
    static func open(_ route: AppRoute) {
        if NSWorkspace.shared.open(route.url) {
            return
        }
        openApplication()
    }

    static func openApplication() {
        guard let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "uno.kayros.kancerbero") else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    /// Opens the app's Settings window without presenting the main window.
    /// A running instance handles the URL; a cold launch starts in
    /// settings-only mode so the dashboard stays suppressed.
    static func openSettings() {
        let bundleID = "uno.kayros.kancerbero"
        if isRunning(bundleID) {
            AppWindowRequest.send(.settings)
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: bundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["--settings-only"]
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    /// Asks the app to enable or disable the network filter in the background,
    /// without presenting any window.
    static func setFilterEnabled(_ enabled: Bool) {
        let bundleID = "uno.kayros.kancerbero"
        if !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty {
            FilterPowerRequest.send(enabled: enabled)
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: bundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = [enabled ? "--filter-on" : "--filter-off"]
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    /// Opens the app's System status window without presenting the main window.
    static func openSystemStatus() {
        let bundleID = "uno.kayros.kancerbero"
        if isRunning(bundleID) {
            AppWindowRequest.send(.systemStatus)
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: bundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["--system-status-only"]
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    private static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { !$0.isTerminated }
            .isEmpty
    }
}
