import Foundation

@main
enum DiskSpaceSharingTests {
    static func item(_ id: String, _ kind: KBDiskItemKind,
                     children: [KBDiskItem] = []) -> KBDiskItem {
        KBDiskItem(kind: kind, name: id, deviceIdentifier: id, content: nil,
                   fileSystem: "apfs", mountPoint: nil, sizeBytes: 100,
                   usedBytes: nil, freeBytes: nil, availableBytes: nil,
                   volumeUUID: id, mediaUUID: nil, volumeGroupUUID: nil,
                   roles: [], isInternal: false, isRemovable: false,
                   isWritable: true, isEncrypted: false, isLocked: false,
                   deviceModel: nil, deviceProtocol: nil, busName: nil,
                   parentID: nil, children: children)
    }

    static func main() {
        let volume = item("disk3s1", .apfsVolume)
        let otherVolume = item("disk3s5", .apfsVolume)
        let snapshot = item("disk3s1s1", .snapshot)

        precondition(item("disk3", .apfsContainer,
                          children: [volume, otherVolume]).hasSharedFreeSpace)
        precondition(item("disk3", .apfsContainer,
                          children: [volume, otherVolume, snapshot]).hasSharedFreeSpace)
        precondition(!item("disk3", .apfsContainer,
                           children: [volume]).hasSharedFreeSpace)
        precondition(!item("disk3", .apfsContainer).hasSharedFreeSpace)
        precondition(!item("disk3", .apfsContainer,
                           children: [volume, snapshot]).hasSharedFreeSpace)
        precondition(!item("disk0", .physicalDisk,
                           children: [volume]).hasSharedFreeSpace)
        precondition(!item("disk0s2", .partition,
                           children: [volume]).hasSharedFreeSpace)
        precondition(!item("disk3s1", .apfsVolume).hasSharedFreeSpace)
        precondition(!item("disk3s1", .snapshot).hasSharedFreeSpace)

        print("Disk space sharing: ok")
    }
}
