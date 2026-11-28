import Foundation
import Security

/// Stores encrypted-volume passphrases in the user's login Keychain, one
/// generic-password item per volume. The item belongs to the app's signing
/// identity, so it is not readable by other applications and survives app
/// updates that keep the same Team ID and bundle identifier.
public enum VolumePassphraseStore {
    public static let service = "uno.kayros.kancerbero.volume-passphrase"

    private static func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]
    }

    public static func passphrase(for account: String) -> Data? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, !data.isEmpty else { return nil }
        return data
    }

    @discardableResult
    public static func save(_ passphrase: Data, for account: String) -> Bool {
        var attributes = baseQuery(account: account)
        attributes[kSecValueData as String] = passphrase
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecSuccess { return true }
        guard status == errSecDuplicateItem else { return false }
        let update: [String: Any] = [kSecValueData as String: passphrase]
        return SecItemUpdate(baseQuery(account: account) as CFDictionary,
                             update as CFDictionary) == errSecSuccess
    }

    public static func remove(for account: String) {
        SecItemDelete(baseQuery(account: account) as CFDictionary)
    }
}
