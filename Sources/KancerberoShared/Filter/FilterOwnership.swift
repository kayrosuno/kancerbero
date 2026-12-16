import Foundation
import KancerberoFilterContract

/// One-time handover of the content-filter NE configuration from the main app
/// to the menu bar login item. The login item owns its own NEFilterManager
/// configuration once this flag is set.
enum FilterOwnership {
    static let agentOwnedKey = "filterOwnership.agentOwned"
    static let desiredEnabledKey = "filterOwnership.desiredEnabled"

    static var defaults: UserDefaults { AppGroupDefaults.shared }

    static var isAgentOwned: Bool { defaults.bool(forKey: agentOwnedKey) }
    static var desiredEnabled: Bool { defaults.bool(forKey: desiredEnabledKey) }

    static func markAgentOwned(desiredEnabled: Bool) {
        let defaults = defaults
        defaults.set(true, forKey: agentOwnedKey)
        defaults.set(desiredEnabled, forKey: desiredEnabledKey)
        defaults.synchronize()
    }

    static func setDesiredEnabled(_ enabled: Bool) {
        let defaults = defaults
        defaults.set(enabled, forKey: desiredEnabledKey)
        defaults.synchronize()
    }
}
