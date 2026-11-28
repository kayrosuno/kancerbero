import Foundation

@main
enum VolumeUnlockPolicyTests {
    static func item(_ id: String, kind: KBDiskItemKind = .apfsVolume,
                     locked: Bool? = true, encrypted: Bool? = true,
                     roles: [String] = [], mount: String? = nil,
                     volumeUUID: String? = nil,
                     mediaUUID: String? = nil) -> KBDiskItem {
        KBDiskItem(kind: kind, name: id, deviceIdentifier: id, content: nil,
                   fileSystem: "apfs", mountPoint: mount, sizeBytes: 100,
                   usedBytes: nil, freeBytes: nil, availableBytes: nil,
                   volumeUUID: volumeUUID, mediaUUID: mediaUUID,
                   volumeGroupUUID: nil, roles: roles, isInternal: false,
                   isRemovable: true, isWritable: true, isEncrypted: encrypted,
                   isLocked: locked, deviceModel: nil, deviceProtocol: nil,
                   busName: nil, parentID: nil, children: [])
    }

    static func plist(_ dictionary: [String: Any]) -> Data {
        (try? PropertyListSerialization.data(fromPropertyList: dictionary,
                                             format: .xml, options: 0)) ?? Data()
    }

    static func main() {
        // Device identifiers: volume BSD names only, no paths or shell text.
        precondition(VolumeUnlockPolicy.isValidDeviceIdentifier("disk4s2"))
        precondition(VolumeUnlockPolicy.isValidDeviceIdentifier("disk10s11"))
        precondition(!VolumeUnlockPolicy.isValidDeviceIdentifier("disk4"))
        precondition(!VolumeUnlockPolicy.isValidDeviceIdentifier("disk4s0"))
        precondition(!VolumeUnlockPolicy.isValidDeviceIdentifier("disk4s"))
        precondition(!VolumeUnlockPolicy.isValidDeviceIdentifier("disk04s2"))
        precondition(!VolumeUnlockPolicy.isValidDeviceIdentifier("/dev/disk4s2"))
        precondition(!VolumeUnlockPolicy.isValidDeviceIdentifier("disk4s2; rm -rf /"))
        precondition(!VolumeUnlockPolicy.isValidDeviceIdentifier("disk-1s2"))
        precondition(!VolumeUnlockPolicy.isValidDeviceIdentifier(""))

        // Passphrase bounds.
        precondition(!VolumeUnlockPolicy.isValidPassphrase(Data()))
        precondition(VolumeUnlockPolicy.isValidPassphrase(Data("a".utf8)))
        precondition(VolumeUnlockPolicy.isValidPassphrase(
            Data(repeating: 0x61, count: 1024)))
        precondition(!VolumeUnlockPolicy.isValidPassphrase(
            Data(repeating: 0x61, count: 1025)))

        // Boot roles.
        precondition(VolumeUnlockPolicy.isBootRole(["Data"]))
        precondition(VolumeUnlockPolicy.isBootRole(["preboot"]))
        precondition(!VolumeUnlockPolicy.isBootRole([]))
        precondition(!VolumeUnlockPolicy.isBootRole(["Backup"]))

        // Unlockable state.
        precondition(VolumeUnlockPolicy.canUnlock(item("disk4s1"), isProtected: false))
        precondition(!VolumeUnlockPolicy.canUnlock(item("disk4s1", locked: false),
                                                   isProtected: false))
        precondition(!VolumeUnlockPolicy.canUnlock(item("disk4s1", encrypted: false),
                                                   isProtected: false))
        precondition(!VolumeUnlockPolicy.canUnlock(item("disk4s1", locked: nil),
                                                   isProtected: false))
        precondition(!VolumeUnlockPolicy.canUnlock(
            item("disk4s1", kind: .partition), isProtected: false))
        precondition(!VolumeUnlockPolicy.canUnlock(
            item("disk4s1", roles: ["System"]), isProtected: false))
        precondition(!VolumeUnlockPolicy.canUnlock(item("disk4s1"), isProtected: true))

        // Result classification from diskutil.
        precondition(VolumeUnlockPolicy.classify(plist: Data(), stderr: "",
                                                 status: 0) == .success)

        func classify(_ text: String) -> KBVolumeUnlockOutcome {
            VolumeUnlockPolicy.classify(plist: Data(),
                                        stderr: "Error: \(text)", status: 1)
        }
        precondition(classify("The given passphrase was incorrect.").code
                     == .wrongPassphrase)
        precondition(classify("Could not find a user for this volume.").code
                     == .wrongPassphrase)
        precondition(classify("Ownership of the affected disks is required.").code
                     == .notPrivileged)
        precondition(classify("The disk is not an APFS volume.").code == .notEncrypted)
        precondition(classify("Could not find disk: disk9s1.").code == .notFound)
        precondition(classify("Something unexpected happened.").code == .failed)

        let already = VolumeUnlockPolicy.classify(plist: Data(),
                                                  stderr: "Volume is already unlocked.",
                                                  status: 1)
        precondition(already.ok && already.code == .alreadyUnlocked)

        let coded = VolumeUnlockPolicy.classify(
            plist: plist(["ErrorCode": -69573,
                          "ErrorMessage": "The given passphrase was incorrect."]),
            stderr: "", status: 1)
        precondition(coded.code == .wrongPassphrase)
        precondition(coded.message == "The given passphrase was incorrect.")

        // Real `diskutil -plist` payloads (macOS 27).
        let wrongPlist = plist(["Success": false,
                                "DiskManagementErrorCode": -69591,
                                "LocalizedUnlockDispositionMessage":
                                    "Your account has not been unlocked."])
        let wrong = VolumeUnlockPolicy.classify(plist: wrongPlist, stderr: "",
                                                status: 1)
        precondition(wrong.code == .wrongPassphrase)
        precondition(wrong.message == "The password was incorrect.")

        let successPlist = plist(["Success": true, "DiskManagementErrorCode": 0,
                                  "LocalizedUnlockDispositionMessage":
                                    "Your account has been unlocked."])
        precondition(VolumeUnlockPolicy.classify(plist: successPlist, stderr: "",
                                                 status: 0) == .success)

        let alreadyPlist = plist(["Success": false,
                                  "DiskManagementErrorCode": -69589])
        let alreadyOutcome = VolumeUnlockPolicy.classify(plist: alreadyPlist,
                                                         stderr: "", status: 1)
        precondition(alreadyOutcome.ok && alreadyOutcome.code == .alreadyUnlocked)

        let plainPlist = plist(["Success": false,
                                "DiskManagementErrorCode": -69593])
        precondition(VolumeUnlockPolicy.classify(plist: plainPlist, stderr: "",
                                                 status: 1).code == .notEncrypted)

        // Text-only diagnostics (no plist): bogus device and ownership.
        precondition(classify("Could not find APFS Volume disk99s9").code
                     == .notFound)
        precondition(classify("Ownership of the affected disks is required.").code
                     == .notPrivileged)

        // Long stderr is trimmed to its first line and capped.
        let long = VolumeUnlockPolicy.classify(
            plist: Data(), stderr: String(repeating: "x", count: 400) + "\nsecond",
            status: 1)
        precondition(long.message.count == 200)
        precondition(!long.message.contains("\n"))

        print("VolumeUnlockPolicyTests: ok")
    }
}
