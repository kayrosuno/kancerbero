import Foundation

/// Visibility preference shared by the app and the menu bar login item.
enum MenuBarPreferences {
    static let showIconKey = "showMenuBarIcon"
    static let showIconDefault = true
    static let visibilityChangedNotification = "uno.kayros.kancerbero.menuBarVisibility.changed"

    /// Reads the shared value, migrating the legacy app-local preference once.
    static var showIcon: Bool {
        get {
            let defaults = AppGroupDefaults.shared
            if let value = defaults.object(forKey: showIconKey) as? Bool {
                return value
            }
            let legacy = UserDefaults.standard.object(forKey: showIconKey) as? Bool
            let value = legacy ?? showIconDefault
            defaults.set(value, forKey: showIconKey)
            defaults.synchronize()
            return value
        }
        set {
            AppGroupDefaults.shared.set(newValue, forKey: showIconKey)
            AppGroupDefaults.shared.synchronize()
            CFNotificationCenterPostNotification(
                CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName(visibilityChangedNotification as CFString),
                nil, nil, true)
        }
    }
}
