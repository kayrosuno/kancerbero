import Foundation

/// Result codes shared by the in-process unlock and the daemon fallback.
/// Raw values are part of the XPC payload, so keep them stable.
public enum KBVolumeUnlockCode: String, Sendable {
    case ok
    case wrongPassphrase = "passphrase"
    case notPrivileged = "privileged"
    case notEncrypted = "notencrypted"
    case alreadyUnlocked = "unlocked"
    case notFound = "notfound"
    case invalid = "invalid"
    case timeout = "timeout"
    case unavailable = "unavailable"
    case failed
}

public struct KBVolumeUnlockOutcome: Sendable, Equatable {
    public let ok: Bool
    public let code: KBVolumeUnlockCode
    public let message: String

    public init(ok: Bool, code: KBVolumeUnlockCode, message: String = "") {
        self.ok = ok
        self.code = code
        self.message = message
    }

    public static let success = KBVolumeUnlockOutcome(ok: true, code: .ok)
}

/// Pure policy and result classification for unlocking encrypted APFS
/// volumes. Kept free of I/O so the rules can be tested standalone.
public enum VolumeUnlockPolicy {
    /// APFS passphrases are far below this; the cap only bounds the payload.
    public static let maximumPassphraseBytes = 1024

    private static let bootRoles: Set<String> = [
        "system", "data", "preboot", "recovery", "vm", "hardware", "update",
        "xart"
    ]

    /// Volume BSD names only (`disk4s2`). Whole disks never reach `diskutil
    /// apfs unlockVolume`.
    public static func isValidDeviceIdentifier(_ identifier: String) -> Bool {
        guard identifier.hasPrefix("disk") else { return false }
        let parts = identifier.dropFirst(4).split(separator: "s",
                                                  omittingEmptySubsequences: false)
        guard parts.count == 2,
              let disk = Int(parts[0]), disk >= 0,
              let slice = Int(parts[1]), slice > 0,
              String(disk) == parts[0], String(slice) == parts[1] else { return false }
        return true
    }

    public static func isBootRole(_ roles: [String]) -> Bool {
        roles.contains { bootRoles.contains($0.lowercased()) }
    }

    public static func isValidPassphrase(_ data: Data) -> Bool {
        !data.isEmpty && data.count <= maximumPassphraseBytes
    }

    /// Whether `item` is an encrypted, locked APFS volume that can be
    /// unlocked from its current state. Boot-critical roles and anything the
    /// caller considers protected are rejected.
    public static func canUnlock(_ item: KBDiskItem, isProtected: Bool) -> Bool {
        item.kind == .apfsVolume
            && item.isLocked == true
            && item.isEncrypted != false
            && !isBootRole(item.roles)
            && !isProtected
    }

    /// Maps a `diskutil apfs unlockVolume -plist` run to an outcome. With
    /// `-plist`, diskutil reports `Success` and a `DiskManagementErrorCode`
    /// on stdout; the passphrase never appears in the output, so the message
    /// can be shown to the user once trimmed and capped.
    public static func classify(plist: Data, stderr: String,
                                status: Int32) -> KBVolumeUnlockOutcome {
        let info = plistInfo(plist)
        if info.success == true || (info.success == nil && info.code == nil
                                    && status == 0) {
            return .success
        }

        switch info.code {
        case 0:
            return .success
        case -69589:
            return KBVolumeUnlockOutcome(
                ok: true, code: .alreadyUnlocked,
                message: String(localized: "The volume is already unlocked.",
                                comment: "Volume unlock result"))
        case -69591:
            return KBVolumeUnlockOutcome(
                ok: false, code: .wrongPassphrase,
                message: String(localized: "The password was incorrect.",
                                comment: "Volume unlock result"))
        case -69593:
            return KBVolumeUnlockOutcome(
                ok: false, code: .notEncrypted,
                message: String(localized: "The volume is not encrypted.",
                                comment: "Volume unlock result"))
        default:
            break
        }

        let message = info.message ?? firstLine(stderr)
        let text = message.lowercased()

        let code: KBVolumeUnlockCode
        if text.contains("already unlocked") {
            code = .alreadyUnlocked
        } else if text.contains("not an apfs") || text.contains("not encrypted")
                    || text.contains("is not encrypted") {
            code = .notEncrypted
        } else if text.contains("ownership of") || text.contains("privilege")
                    || text.contains("not permitted")
                    || text.contains("permission denied") {
            code = .notPrivileged
        } else if text.contains("could not find apfs")
                    || text.contains("could not find disk")
                    || text.contains("could not find volume")
                    || text.contains("does not exist")
                    || text.contains("not found") || text.contains("no such") {
            code = .notFound
        } else if text.contains("incorrect")
                    || text.contains("could not find a user")
                    || text.contains("crypto user")
                    || (text.contains("passphrase")
                        && (text.contains("invalid") || text.contains("not valid")
                            || text.contains("fail"))) {
            code = .wrongPassphrase
        } else {
            code = .failed
        }

        return KBVolumeUnlockOutcome(
            ok: code == .alreadyUnlocked, code: code,
            message: message.isEmpty
                ? String(localized: "The volume could not be unlocked.",
                         comment: "Volume unlock result")
                : message)
    }

    private static func plistInfo(_ data: Data)
        -> (success: Bool?, code: Int?, message: String?) {
        guard !data.isEmpty,
              let object = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil),
              let dictionary = object as? [String: Any] else {
            return (nil, nil, nil)
        }
        let success = dictionary["Success"] as? Bool
        let code = (dictionary["DiskManagementErrorCode"] as? Int)
            ?? (dictionary["ErrorCode"] as? Int)
        let message = (dictionary["LocalizedUnlockDispositionMessage"] as? String)
            ?? (dictionary["ErrorMessage"] as? String)
        return (success, code, message)
    }

    private static func firstLine(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let line = trimmed.split(separator: "\n").first else { return "" }
        let value = String(line).trimmingCharacters(in: .whitespaces)
        return value.count > 200 ? String(value.prefix(200)) : value
    }
}
