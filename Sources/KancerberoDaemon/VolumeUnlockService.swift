import Foundation
import KancerberoCore
import os

private let logger = Logger(subsystem: "uno.kayros.kancerbero", category: "daemon.unlock")

/// Process-wide throttle for `unlockVolume`. Each XPC connection gets its own
/// `DaemonService`, so a per-connection limiter could be multiplied by opening
/// more connections; a passphrase endpoint must be limited globally.
final class UnlockRateLimiter: @unchecked Sendable {
    static let shared = UnlockRateLimiter()

    private let lock = NSLock()
    private var timestamps: [Date] = []
    private var inFlight = false

    private init() {}

    func allow() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !inFlight else { return false }
        let cutoff = Date().addingTimeInterval(-60)
        timestamps.removeAll { $0 < cutoff }
        guard timestamps.count < 5 else { return false }
        timestamps.append(Date())
        inFlight = true
        return true
    }

    func finish() {
        lock.lock()
        inFlight = false
        lock.unlock()
    }
}

/// Privileged fallback for unlocking an encrypted APFS volume. The device is
/// re-derived from the daemon's own inventory; nothing the client sends is
/// passed through to `diskutil` except the validated BSD name.
enum VolumeUnlockService {
    static func unlock(_ request: KBUnlockVolumeRequest,
                       peer: PeerIdentity) -> KBUnlockVolumeResult {
        var request = request
        // Best effort: the XPC transport copies are not scrubable, but this
        // local copy is.
        defer { request.passphrase.resetBytes(in: 0..<request.passphrase.count) }
        let device = request.deviceIdentifier
        guard VolumeUnlockPolicy.isValidDeviceIdentifier(device) else {
            return result(.invalid, "Invalid volume identifier.", device, nil)
        }
        guard VolumeUnlockPolicy.isValidPassphrase(request.passphrase) else {
            return result(.invalid, "Invalid password payload.", device, nil)
        }

        let inventory = DiskInventoryCollector().snapshot()
        guard let item = inventory.allItems.first(where: { $0.id == device }) else {
            return result(.notFound, "The volume is no longer available.", device,
                          request.volumeUUID)
        }
        if let expected = request.volumeUUID, let actual = item.volumeUUID,
           expected != actual {
            return result(.invalid, "The volume changed before it could be unlocked.",
                          device, item.volumeUUID)
        }
        if item.mountPoint != nil || item.isLocked == false {
            return result(.alreadyUnlocked, "The volume is already unlocked.",
                          device, item.volumeUUID)
        }
        guard item.isLockedEncryptedVolume else {
            return result(.notEncrypted,
                          "The volume is not an encrypted APFS volume.", device,
                          item.volumeUUID)
        }
        guard !VolumeUnlockPolicy.isBootRole(item.roles) else {
            return result(.invalid, "The boot volume group cannot be unlocked here.",
                          device, item.volumeUUID)
        }

        let outcome = VolumeUnlockRunner.unlockAPFSVolume(
            deviceIdentifier: device, passphrase: request.passphrase)
        var message = outcome.message
        if message.isEmpty, !outcome.ok {
            message = "The volume could not be unlocked."
        }
        logger.notice("unlock device=\(device, privacy: .public) uuid=\(item.volumeUUID ?? "?", privacy: .public) ok=\(outcome.ok) code=\(outcome.code.rawValue, privacy: .public) peer=\(peer.pid)")
        return KBUnlockVolumeResult(ok: outcome.ok, code: outcome.code.rawValue,
                                    message: message, deviceIdentifier: device,
                                    volumeUUID: item.volumeUUID)
    }

    private static func result(_ code: KBVolumeUnlockCode, _ message: String,
                               _ device: String, _ uuid: String?)
        -> KBUnlockVolumeResult {
        logger.notice("unlock rejected device=\(device, privacy: .public) code=\(code.rawValue, privacy: .public)")
        return KBUnlockVolumeResult(ok: code == .alreadyUnlocked,
                                    code: code.rawValue, message: message,
                                    deviceIdentifier: device, volumeUUID: uuid)
    }
}
