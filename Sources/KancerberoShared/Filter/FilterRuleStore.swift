import Foundation
import KancerberoFilterContract

/// Versioned, atomic rules payload. Keeping rules, remembered decisions and
/// the block-all flag in one blob prevents another process from observing a
/// half-written state.
struct FilterRulePayload: Codable, Equatable {
    var revision: Int
    var snapshot: FilterRuleSnapshot
}

/// Shared persistence for the app and the menu bar agent.
enum FilterRuleStore {
    static let suiteName = FilterXPCNames.appGroup
    static let key = "filterRules.store.v2"
    static let initializedKey = "filterRules.store.initialized"
    static let darwinNotification = "uno.kayros.kancerbero.filterRules.changed"
    static let legacyRulesKey = "filterRules.v1"
    static let legacyRememberedKey = "filterRemembered.v1"
    static let legacyBlockAllKey = "filterBlockAll.v1"
    static let migratedKey = "filterStore.migratedFromStandard.v2"
    static let filterActiveMigratedKey = "filterRules.store.filterActiveMigrated"

    static var defaults: UserDefaults { AppGroupDefaults.shared }

    static var isInitialized: Bool {
        defaults.bool(forKey: initializedKey)
    }

    static func load() -> FilterRulePayload? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? PropertyListDecoder().decode(FilterRulePayload.self, from: data)
    }

    static var hasPersistedState: Bool {
        guard let payload = load() else { return false }
        return !payload.snapshot.rules.isEmpty
            || !payload.snapshot.remembered.isEmpty
            || payload.snapshot.blockAllNewConnections
    }

    @discardableResult
    static func save(_ snapshot: FilterRuleSnapshot,
                     postNotification: Bool = true) -> FilterRulePayload {
        let payload = FilterRulePayload(revision: (load()?.revision ?? 0) + 1,
                                        snapshot: snapshot)
        if let data = try? PropertyListEncoder().encode(payload) {
            defaults.set(data, forKey: key)
            defaults.set(true, forKey: initializedKey)
            defaults.synchronize()
        }
        if postNotification {
            postDidChange()
        }
        return payload
    }

    static func markInitialized() {
        defaults.set(true, forKey: initializedKey)
        defaults.synchronize()
    }

    static func postDidChange() {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(darwinNotification as CFString),
            nil, nil, true)
    }

    /// Seeds the logical `filterActive` switch once for stores written before
    /// it existed. In the legacy agent-owned layout the last intent lives in
    /// `FilterOwnership.desiredEnabled`; otherwise `filterRuntime.filterEnabled`
    /// was the app-published on/off state. Both processes call this at launch;
    /// the shared marker makes it idempotent.
    static func migrateFilterActiveIfNeeded() {
        let defaults = defaults
        guard !defaults.bool(forKey: filterActiveMigratedKey) else { return }
        defaults.set(true, forKey: filterActiveMigratedKey)
        defaults.synchronize()
        guard var snapshot = load()?.snapshot else { return }
        let legacyActive = FilterOwnership.isAgentOwned
            ? FilterOwnership.desiredEnabled
            : FilterRuntimeState.filterEnabled
        guard snapshot.filterActive != legacyActive else { return }
        snapshot.filterActive = legacyActive
        save(snapshot, postNotification: true)
    }

    /// Copies the legacy app-local defaults into the shared store once. The
    /// agent never calls this: only the app owns the migration marker.
    static func migrateFromLegacyIfNeeded() {
        let standard = UserDefaults.standard
        guard !standard.bool(forKey: migratedKey) else { return }

        if !isInitialized {
            let rules = decode([FilterRule].self, from: standard.data(forKey: legacyRulesKey)) ?? []
            let remembered = decode([RememberedDecision].self,
                                    from: standard.data(forKey: legacyRememberedKey)) ?? []
            let blockAll = standard.bool(forKey: legacyBlockAllKey)
            if !rules.isEmpty || !remembered.isEmpty || blockAll {
                save(FilterRuleSnapshot(rules: rules,
                                        remembered: remembered,
                                        blockAllNewConnections: blockAll),
                     postNotification: false)
            }
        }
        standard.set(true, forKey: migratedKey)
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data?) -> T? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    // MARK: - Darwin observation

    static func observe(_ handler: @escaping @MainActor () -> Void) -> DarwinNotificationObserver {
        DarwinNotificationObserver(name: darwinNotification, handler: handler)
    }
}

/// Kept as an alias so callers can name the observer by the store it watches.
typealias FilterRuleStoreObserver = DarwinNotificationObserver
