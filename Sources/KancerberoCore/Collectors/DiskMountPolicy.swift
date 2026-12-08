import Darwin
import Foundation

public enum KBDiskMountCategory: String, Sendable, Hashable {
    case system
    case network
    case external
    case other
}

/// Classifies mount points so the scanner can keep NAS and USB/external
/// volumes behind independent toggles. Network detection uses both the
/// filesystem type and the MNT_LOCAL flag; external detection uses
/// MNT_REMOVABLE and the conventional /Volumes location.
public enum DiskMountPolicy {
    public static let networkFileSystemTypes: Set<String> = [
        "smbfs", "afpfs", "nfs", "webdav", "ftp", "cifs",
        "autofs", "osxfuse", "macfuse"
    ]

    private static let systemPrefixes = [
        "/System/Volumes", "/dev", "/private/var/run",
        "/private/var/vm", "/cores"
    ]

    public static func isNetworkFileSystem(_ fileSystemType: String) -> Bool {
        networkFileSystemTypes.contains(fileSystemType.lowercased())
    }

    public static func category(path: String,
                                fileSystemType: String,
                                flags: UInt32) -> KBDiskMountCategory {
        let normalized = (path as NSString).standardizingPath
        if systemPrefixes.contains(where: {
            normalized == $0 || normalized.hasPrefix($0 + "/")
        }) {
            return .system
        }

        let type = fileSystemType.lowercased()
        let isLocal = (flags & UInt32(MNT_LOCAL)) != 0
        if !isLocal || isNetworkFileSystem(type) {
            return .network
        }

        let isRemovable = (flags & UInt32(MNT_REMOVABLE)) != 0
        if isRemovable || normalized.hasPrefix("/Volumes/") {
            return .external
        }

        return .other
    }

    /// Reads the mounted filesystem type and flags for a path.
    public static func mountInfo(at path: String) -> (fileSystemType: String,
                                                       flags: UInt32)? {
        var info = statfs()
        let result = path.withCString { statfs($0, &info) }
        guard result == 0 else { return nil }
        return (KBInterop.string(info.f_fstypename), info.f_flags)
    }
}
