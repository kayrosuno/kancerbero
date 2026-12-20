import Foundation
import KancerberoFilterContract

/// Legacy handover flag from the experimental agent-owned NE configuration.
/// macOS never started the content-filter provider for the login item, so the
/// app is again the only `NEFilterManager` owner. The login item reads
/// `agentOwned` at launch to delete its stale configuration and then clears it.
enum FilterOwnership {
    static let agentOwnedKey = "filterOwnership.agentOwned"
    static let desiredEnabledKey = "filterOwnership.desiredEnabled"

    static var defaults: UserDefaults { AppGroupDefaults.shared }

    static var isAgentOwned: Bool { defaults.bool(forKey: agentOwnedKey) }
    /// Last on/off intent recorded by the legacy login-item ownership. Read
    /// once during the `filterActive` store migration.
    static var desiredEnabled: Bool { defaults.bool(forKey: desiredEnabledKey) }

    static func clearLegacyAgentOwned() {
        let defaults = defaults
        defaults.set(false, forKey: agentOwnedKey)
        defaults.synchronize()
    }
}
