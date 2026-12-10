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
}
