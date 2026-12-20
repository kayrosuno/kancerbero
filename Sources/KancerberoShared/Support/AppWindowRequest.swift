import Foundation

/// Non-activating request from the login item asking a running app to present
/// an independent window (System Status or Settings). Going through the shared
/// defaults avoids LaunchServices opening/activating the app without its
/// background-only launch arguments.
enum AppWindowRequest {
    static let requestedRouteKey = "appWindow.requestedRoute"
    static let requestNotification = "uno.kayros.kancerbero.appWindow.request"

    static var defaults: UserDefaults { AppGroupDefaults.shared }

    static func send(_ route: AppRoute) {
        let defaults = defaults
        defaults.set(route.rawValue, forKey: requestedRouteKey)
        defaults.synchronize()
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(requestNotification as CFString),
            nil, nil, true)
    }

    static func consume() -> AppRoute? {
        let defaults = defaults
        guard let raw = defaults.string(forKey: requestedRouteKey) else { return nil }
        defaults.removeObject(forKey: requestedRouteKey)
        defaults.synchronize()
        return AppRoute(rawValue: raw)
    }
}
