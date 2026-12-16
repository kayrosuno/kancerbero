import Foundation
import KancerberoFilterContract

/// Non-activating command from the login item to the running app: asks it to
/// enable or disable the network filter without going through LaunchServices
/// (opening a URL would bring the app to the foreground).
enum FilterPowerRequest {
    static let requestedEnabledKey = "filterPower.requestedEnabled"
    static let requestNotification = "uno.kayros.kancerbero.filterPower.request"

    static var defaults: UserDefaults { AppGroupDefaults.shared }

    static func send(enabled: Bool) {
        let defaults = defaults
        defaults.set(enabled, forKey: requestedEnabledKey)
        defaults.synchronize()
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(requestNotification as CFString),
            nil, nil, true)
    }

    static func consume() -> Bool? {
        let defaults = defaults
        guard defaults.object(forKey: requestedEnabledKey) != nil else { return nil }
        let enabled = defaults.bool(forKey: requestedEnabledKey)
        defaults.removeObject(forKey: requestedEnabledKey)
        defaults.synchronize()
        return enabled
    }
}
