import Foundation
import Observation

extension Notification.Name {
    static let kbOpenRoute = Notification.Name("kancerbero.openRoute")
}

/// Cross-process entry point for the menu bar login item. The agent opens a
/// `kancerbero://` URL; the app stores it until a SwiftUI scene can act on it.
@MainActor
@Observable
final class AppRouter {
    static let shared = AppRouter()

    private(set) var pendingRoute: AppRoute?

    private init() {}

    func handle(_ url: URL) {
        guard let route = AppRoute.from(url) else { return }
        enqueue(route)
    }

    func enqueue(_ route: AppRoute) {
        pendingRoute = route
        NotificationCenter.default.post(name: .kbOpenRoute, object: route.rawValue)
    }

    @discardableResult
    func consume() -> AppRoute? {
        let route = pendingRoute
        pendingRoute = nil
        return route
    }
}
