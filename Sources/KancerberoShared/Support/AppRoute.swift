import Foundation

/// Routes the menu bar agent uses to open the app. Both targets share the raw
/// values so the URL scheme cannot drift.
enum AppRoute: String, CaseIterable, Sendable {
    case main
    case filter
    case rules
    case settings
    case systemStatus = "system-status"
    case filterOn = "filter-on"
    case filterOff = "filter-off"
    case setup

    var url: URL {
        URL(string: "kancerbero://\(rawValue)")!
    }

    static func from(_ url: URL) -> AppRoute? {
        guard url.scheme?.lowercased() == "kancerbero" else { return nil }
        guard let host = url.host?.lowercased() else { return nil }
        return AppRoute(rawValue: host)
    }
}
