import Foundation

/// Cloud-storage detection shared by the scanner and its standalone tests.
/// The policy is purely lexical: it recognizes Apple's two public cloud roots
/// and their `/System/Volumes/Data` aliases without resolving symlinks.
public enum DiskCloudPolicy {
    /// Mirrors SF_DATALESS in <sys/stat.h> and KB_DISK_SF_DATALESS in KBDisk.h.
    public static let datalessFlag: UInt32 = 0x4000_0000

    public static func isDataless(stFlags: UInt32) -> Bool {
        stFlags & datalessFlag != 0
    }

    public static func normalized(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        let standardized = (expanded as NSString).standardizingPath
        return standardized.isEmpty ? "/" : standardized
    }

    private static func components(_ path: String) -> [String] {
        normalized(path)
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
    }

    /// True when `path` itself is one of the named cloud roots.
    public static func isCloudRoot(_ path: String,
                                   extraRoots: [String] = []) -> Bool {
        let candidate = normalized(path)
        if extraRoots.contains(where: { normalized($0) == candidate }) {
            return true
        }
        let parts = components(candidate)
        guard parts.count >= 2, parts[parts.count - 2] == "Library" else {
            return false
        }
        let leaf = parts[parts.count - 1]
        return leaf == "Mobile Documents" || leaf == "CloudStorage"
    }

    /// True when `path` is a cloud root or lies anywhere below one.
    public static func isInCloud(_ path: String,
                                 extraRoots: [String] = []) -> Bool {
        let candidate = normalized(path)
        for root in extraRoots.map(normalized) {
            if candidate == root || candidate.hasPrefix(root + "/") {
                return true
            }
        }
        let parts = components(candidate)
        guard parts.count >= 2 else { return false }
        for index in 1..<parts.count where parts[index - 1] == "Library" {
            if parts[index] == "Mobile Documents" || parts[index] == "CloudStorage" {
                return true
            }
        }
        return false
    }
}
