import Foundation
import KancerberoFilterContract

/// Runtime record the app publishes so the login-item agent can show the real
/// filter/DNS state without touching the app's own NE configuration.
///
/// Network Extension preferences are per signing app. Until the helper-owned
/// configuration migration is validated with a signed build, the app remains
/// the NE configuration owner and the agent mirrors this record.
enum FilterRuntimeState {
    static let filterEnabledKey = "filterRuntime.filterEnabled"
    static let dnsEnabledKey = "filterRuntime.dnsEnabled"
    static let extensionBuildKey = "filterRuntime.extensionBuild"
    static let changedNotification = "uno.kayros.kancerbero.filterRuntime.changed"

    static var defaults: UserDefaults { AppGroupDefaults.shared }

    static var filterEnabled: Bool { defaults.bool(forKey: filterEnabledKey) }
    static var dnsEnabled: Bool { defaults.bool(forKey: dnsEnabledKey) }
    static var extensionBuild: String? { defaults.string(forKey: extensionBuildKey) }

    static func publish(filterEnabled: Bool,
                        dnsEnabled: Bool,
                        extensionBuild: String?) {
        let defaults = defaults
        let oldFilter = defaults.bool(forKey: filterEnabledKey)
        let oldDNS = defaults.bool(forKey: dnsEnabledKey)
        let oldBuild = defaults.string(forKey: extensionBuildKey) ?? ""
        guard oldFilter != filterEnabled
                || oldDNS != dnsEnabled
                || oldBuild != (extensionBuild ?? "") else { return }

        defaults.set(filterEnabled, forKey: filterEnabledKey)
        defaults.set(dnsEnabled, forKey: dnsEnabledKey)
        if let extensionBuild {
            defaults.set(extensionBuild, forKey: extensionBuildKey)
        } else {
            defaults.removeObject(forKey: extensionBuildKey)
        }
        defaults.synchronize()
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(changedNotification as CFString),
            nil, nil, true)
    }

    static func observe(_ handler: @escaping @MainActor () -> Void) -> DarwinNotificationObserver {
        DarwinNotificationObserver(name: changedNotification, handler: handler)
    }
}
