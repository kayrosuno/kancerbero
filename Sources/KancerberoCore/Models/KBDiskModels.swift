import Foundation

public struct KBDiskScanOptions: Sendable, Hashable {
    /// Descend into bundles and treat their contents as part of the bundle size.
    public var descendPackages: Bool
    /// Follow directories that are mount points of another file system.
    /// Legacy master switch: when the category flags below are both off and
    /// this is true, all mount points are followed (old behavior).
    public var crossMountPoints: Bool
    public var maxDepth: Int
    /// Children retained per directory; the rest are folded into an "Other" node.
    public var maxChildrenRetained: Int
    /// Global cap on retained directory nodes. Directories beyond the cap are
    /// still traversed and counted; their totals are folded into the nearest
    /// retained directory and reported as truncated.
    public var maxNodes: Int
    public var largestFilesLimit: Int
    public var includeHiddenInLargestFiles: Bool
    /// Retain a bounded per-directory file list for the Contents table.
    public var retainDirectoryFiles: Bool
    /// Files retained per directory, largest by allocated size.
    public var maxFilesRetainedPerDirectory: Int
    /// Global cap on retained file rows across the whole scan.
    public var maxRetainedFiles: Int
    /// Follow iCloud Drive and ~/Library/CloudStorage.
    public var includeCloudStorage: Bool
    /// Follow network mounts (SMB, AFP, NFS, WebDAV, ...).
    public var includeNetworkMounts: Bool
    /// Follow USB and other external/removable volumes.
    public var includeExternalMounts: Bool
    /// Per-directory timeout for cloud listings.
    public var cloudDirectoryTimeout: TimeInterval
    /// Total wall-clock budget for cloud listings.
    public var cloudTimeBudget: TimeInterval
    /// Additional cloud roots for unusual setups and tests.
    public var cloudRootPaths: [String]

    public init(descendPackages: Bool = true,
                crossMountPoints: Bool = false,
                maxDepth: Int = 40,
                maxChildrenRetained: Int = 200,
                maxNodes: Int = 1_000_000,
                largestFilesLimit: Int = 100,
                includeHiddenInLargestFiles: Bool = false,
                retainDirectoryFiles: Bool = true,
                maxFilesRetainedPerDirectory: Int = 200,
                maxRetainedFiles: Int = 100_000,
                includeCloudStorage: Bool = false,
                includeNetworkMounts: Bool = false,
                includeExternalMounts: Bool = false,
                cloudDirectoryTimeout: TimeInterval = 2.0,
                cloudTimeBudget: TimeInterval = 10.0,
                cloudRootPaths: [String] = []) {
        self.descendPackages = descendPackages
        self.crossMountPoints = crossMountPoints
        self.maxDepth = maxDepth
        self.maxChildrenRetained = maxChildrenRetained
        self.maxNodes = maxNodes
        self.largestFilesLimit = largestFilesLimit
        self.includeHiddenInLargestFiles = includeHiddenInLargestFiles
        self.retainDirectoryFiles = retainDirectoryFiles
        self.maxFilesRetainedPerDirectory = maxFilesRetainedPerDirectory
        self.maxRetainedFiles = maxRetainedFiles
        self.includeCloudStorage = includeCloudStorage
        self.includeNetworkMounts = includeNetworkMounts
        self.includeExternalMounts = includeExternalMounts
        self.cloudDirectoryTimeout = cloudDirectoryTimeout
        self.cloudTimeBudget = cloudTimeBudget
        self.cloudRootPaths = cloudRootPaths
    }
}

public enum KBDiskNodeSkipReason: String, Sendable, Hashable {
    case cloudStorage
    case cloudTimeout
    case dataless
    case networkMount
    case externalMount
    case systemMount
}

public struct KBDiskCloudSummary: Sendable, Hashable {
    public var skippedRootCount: Int
    public var skippedRootPaths: [String]
    public var datalessFileCount: Int
    public var datalessDirectoryCount: Int
    public var skippedDirectoryCount: Int
    public var timedOutDirectoryCount: Int
    public var frozen: Bool
    public var budgetExhausted: Bool
    public var listingTime: TimeInterval

    public init(skippedRootCount: Int = 0,
                skippedRootPaths: [String] = [],
                datalessFileCount: Int = 0,
                datalessDirectoryCount: Int = 0,
                skippedDirectoryCount: Int = 0,
                timedOutDirectoryCount: Int = 0,
                frozen: Bool = false,
                budgetExhausted: Bool = false,
                listingTime: TimeInterval = 0) {
        self.skippedRootCount = skippedRootCount
        self.skippedRootPaths = skippedRootPaths
        self.datalessFileCount = datalessFileCount
        self.datalessDirectoryCount = datalessDirectoryCount
        self.skippedDirectoryCount = skippedDirectoryCount
        self.timedOutDirectoryCount = timedOutDirectoryCount
        self.frozen = frozen
        self.budgetExhausted = budgetExhausted
        self.listingTime = listingTime
    }

    public static let none = KBDiskCloudSummary()

    public var hasSkips: Bool {
        skippedRootCount > 0 || datalessFileCount > 0
            || datalessDirectoryCount > 0 || skippedDirectoryCount > 0
    }
}

public struct KBDiskMountSummary: Sendable, Hashable {
    public var skippedNetworkCount: Int
    public var skippedExternalCount: Int
    public var skippedNetworkPaths: [String]
    public var skippedExternalPaths: [String]
    public var networkFileSystemTypes: Set<String>
    public var rootCategory: KBDiskMountCategory?

    public init(skippedNetworkCount: Int = 0,
                skippedExternalCount: Int = 0,
                skippedNetworkPaths: [String] = [],
                skippedExternalPaths: [String] = [],
                networkFileSystemTypes: Set<String> = [],
                rootCategory: KBDiskMountCategory? = nil) {
        self.skippedNetworkCount = skippedNetworkCount
        self.skippedExternalCount = skippedExternalCount
        self.skippedNetworkPaths = skippedNetworkPaths
        self.skippedExternalPaths = skippedExternalPaths
        self.networkFileSystemTypes = networkFileSystemTypes
        self.rootCategory = rootCategory
    }

    public static let none = KBDiskMountSummary()

    public var hasSkips: Bool {
        skippedNetworkCount > 0 || skippedExternalCount > 0
    }
}

public struct KBDiskNode: Sendable, Identifiable {
    public var id: String { path }

    public let name: String
    public let path: String
    public let isDirectory: Bool
    public let isPackage: Bool
    public let isHidden: Bool
    public let isMountPoint: Bool
    public let accessDenied: Bool
    public let isAggregate: Bool
    public let allocatedBytes: UInt64
    public let logicalBytes: UInt64
    public let fileCount: Int
    public let folderCount: Int
    public let children: [KBDiskNode]
    public let aggregatedChildren: Int
    public let truncated: Bool
    /// Files included in `fileCount` whose directory subtrees were traversed
    /// in count-only mode and therefore have no child node. They are not
    /// direct files of this directory.
    public let truncatedFileCount: Int
    /// Why this node was not traversed even though it exists.
    public let skipReason: KBDiskNodeSkipReason?

    public init(name: String,
                path: String,
                isDirectory: Bool,
                isPackage: Bool,
                isHidden: Bool,
                isMountPoint: Bool,
                accessDenied: Bool,
                isAggregate: Bool,
                allocatedBytes: UInt64,
                logicalBytes: UInt64,
                fileCount: Int,
                folderCount: Int,
                children: [KBDiskNode],
                aggregatedChildren: Int,
                truncated: Bool,
                truncatedFileCount: Int = 0,
                skipReason: KBDiskNodeSkipReason? = nil) {
        self.name = name
        self.path = path
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.isHidden = isHidden
        self.isMountPoint = isMountPoint
        self.accessDenied = accessDenied
        self.isAggregate = isAggregate
        self.allocatedBytes = allocatedBytes
        self.logicalBytes = logicalBytes
        self.fileCount = fileCount
        self.folderCount = folderCount
        self.children = children
        self.aggregatedChildren = aggregatedChildren
        self.truncated = truncated
        self.truncatedFileCount = truncatedFileCount
        self.skipReason = skipReason
    }

    /// Depth-first lookup by path. The tree is pruned, so a missing path means
    /// it was folded into an aggregate node or the scan was truncated.
    public func node(at path: String) -> KBDiskNode? {
        if self.path == path { return self }
        for child in children {
            if path == child.path { return child }
            if path.hasPrefix(child.path + "/"), let found = child.node(at: path) {
                return found
            }
        }
        return nil
    }

    /// Parent chain from the root to `path`, inclusive.
    public func lineage(to path: String) -> [KBDiskNode] {
        if self.path == path { return [self] }
        for child in children where path == child.path || path.hasPrefix(child.path + "/") {
            let line = child.lineage(to: path)
            if !line.isEmpty { return [self] + line }
        }
        return []
    }

    /// Files directly inside this directory (not in child directories).
    /// Files are never `children`, so `fileCount` minus child subtrees is exact
    /// even when directories were folded into an aggregate or truncated.
    public var directFileCount: Int {
        let nested = children.reduce(0) { $0 + $1.fileCount }
        return max(0, fileCount - nested - truncatedFileCount)
    }
}

extension KBDiskNode {
    /// A display-only node for a file row or wedge. Never inserted into the
    /// tree: files are not tree nodes and the scanner only attaches directories.
    public init(displayFile file: KBDiskFile) {
        self.init(name: file.name,
                  path: file.path,
                  isDirectory: false,
                  isPackage: false,
                  isHidden: file.isHidden,
                  isMountPoint: false,
                  accessDenied: false,
                  isAggregate: false,
                  allocatedBytes: file.allocatedBytes,
                  logicalBytes: file.logicalBytes,
                  fileCount: 1,
                  folderCount: 0,
                  children: [],
                  aggregatedChildren: 0,
                  truncated: false)
    }
}

public struct KBDiskFile: Sendable, Identifiable, Hashable {
    public var id: String { path }

    public let name: String
    public let path: String
    public let allocatedBytes: UInt64
    public let logicalBytes: UInt64
    public let isHidden: Bool

    public init(name: String,
                path: String,
                allocatedBytes: UInt64,
                logicalBytes: UInt64,
                isHidden: Bool) {
        self.name = name
        self.path = path
        self.allocatedBytes = allocatedBytes
        self.logicalBytes = logicalBytes
        self.isHidden = isHidden
    }
}

public struct KBDiskScanProgress: Sendable, Hashable {
    public let path: String
    public let files: Int
    public let folders: Int
    public let bytes: UInt64
    public let denied: Int
    public let elapsed: TimeInterval
    public let cloudSkippedItems: Int
    public let cloudFrozen: Bool

    public init(path: String, files: Int, folders: Int, bytes: UInt64,
                denied: Int, elapsed: TimeInterval,
                cloudSkippedItems: Int = 0, cloudFrozen: Bool = false) {
        self.path = path
        self.files = files
        self.folders = folders
        self.bytes = bytes
        self.denied = denied
        self.elapsed = elapsed
        self.cloudSkippedItems = cloudSkippedItems
        self.cloudFrozen = cloudFrozen
    }
}

public enum KBDiskTruncationReason: String, Sendable, Hashable, CaseIterable {
    case nodeLimit
    case depthLimit
    case cloudStorage
    case cloudPlaceholders
    case cloudTimeout
    case networkMounts
    case externalMounts
}

/// Describes what a scan could not represent in the visible tree. With a node
/// limit, totals are still complete because the scanner counts omitted
/// subtrees without retaining them; with a depth limit, contents below the
/// limit are not counted.
public struct KBDiskScanTruncation: Sendable, Hashable {
    public let treeTruncated: Bool
    /// Directories whose subtrees were traversed in count-only mode.
    public let omittedSubtreeCount: Int
    /// Visible nodes flagged truncated (node-limited frames and depth leaves).
    public let truncatedNodeCount: Int
    public let reasons: Set<KBDiskTruncationReason>

    public init(treeTruncated: Bool = false,
                omittedSubtreeCount: Int = 0,
                truncatedNodeCount: Int = 0,
                reasons: Set<KBDiskTruncationReason> = []) {
        self.treeTruncated = treeTruncated
        self.omittedSubtreeCount = omittedSubtreeCount
        self.truncatedNodeCount = truncatedNodeCount
        self.reasons = reasons
    }

    public static let none = KBDiskScanTruncation()
}

public struct KBDiskScanSnapshot: Sendable {
    public let root: KBDiskNode
    public let largestFiles: [KBDiskFile]
    public let deniedPaths: [String]
    public let options: KBDiskScanOptions
    public let generatedAt: Date
    public let duration: TimeInterval
    public let cancelled: Bool
    public let error: String?
    /// True for the intermediate snapshots emitted while a scan is running.
    public let isPartial: Bool
    /// Files retained per scanned directory, keyed by the directory's exact
    /// path and sorted by descending allocated size. Empty on partial
    /// snapshots: the right panel only mounts for the final snapshot, and
    /// sharing a growing dictionary with the main actor would force a CoW
    /// copy on every later insertion.
    public let filesByDirectory: [String: [KBDiskFile]]
    public let truncation: KBDiskScanTruncation
    public let cloud: KBDiskCloudSummary
    public let mounts: KBDiskMountSummary

    public init(root: KBDiskNode,
                largestFiles: [KBDiskFile],
                deniedPaths: [String],
                options: KBDiskScanOptions,
                generatedAt: Date,
                duration: TimeInterval,
                cancelled: Bool,
                error: String?,
                isPartial: Bool = false,
                filesByDirectory: [String: [KBDiskFile]] = [:],
                truncation: KBDiskScanTruncation = .none,
                cloud: KBDiskCloudSummary = .none,
                mounts: KBDiskMountSummary = .none) {
        self.root = root
        self.largestFiles = largestFiles
        self.deniedPaths = deniedPaths
        self.options = options
        self.generatedAt = generatedAt
        self.duration = duration
        self.cancelled = cancelled
        self.error = error
        self.isPartial = isPartial
        self.filesByDirectory = filesByDirectory
        self.truncation = truncation
        self.cloud = cloud
        self.mounts = mounts
    }

    /// Direct files retained for `directory` (empty when the cap was reached
    /// before that directory was scanned or retention is disabled).
    public func files(in directory: String) -> [KBDiskFile] {
        filesByDirectory[directory] ?? []
    }

    /// Lookup by full path: one dictionary lookup by the parent path plus a
    /// scan bounded by the per-directory cap, independent of tree size.
    public func file(at path: String) -> KBDiskFile? {
        let parent = (path as NSString).deletingLastPathComponent
        return filesByDirectory[parent]?.first { $0.path == path }
    }
}

public enum KBDiskItemKind: String, Sendable, Hashable, CaseIterable {
    case physicalDisk
    case partition
    case apfsContainer
    case apfsVolume
    case snapshot

    public var displayName: String {
        switch self {
        case .physicalDisk: return String(localized: "Physical disk", comment: "Disk item kind")
        case .partition: return String(localized: "Partition", comment: "Disk item kind")
        case .apfsContainer: return String(localized: "APFS container", comment: "Disk item kind")
        case .apfsVolume: return String(localized: "APFS volume", comment: "Disk item kind")
        case .snapshot: return String(localized: "Snapshot", comment: "Disk item kind")
        }
    }
}

public struct KBDiskItem: Sendable, Identifiable {
    public var id: String { deviceIdentifier }

    public let kind: KBDiskItemKind
    public let name: String
    public let deviceIdentifier: String
    public let content: String?
    public let fileSystem: String?
    public let mountPoint: String?
    public let sizeBytes: UInt64
    public let usedBytes: UInt64?
    public let freeBytes: UInt64?
    public let availableBytes: UInt64?
    public let volumeUUID: String?
    public let mediaUUID: String?
    public let volumeGroupUUID: String?
    public let roles: [String]
    public let isInternal: Bool?
    public let isRemovable: Bool?
    public let isWritable: Bool?
    public let isEncrypted: Bool?
    /// APFS volume locked (encrypted and not unlocked). Nil when the media
    /// does not report it, which is the case for non-APFS filesystems.
    public let isLocked: Bool?
    public let deviceModel: String?
    public let deviceProtocol: String?
    public let busName: String?
    public let parentID: String?
    public let children: [KBDiskItem]

    public init(kind: KBDiskItemKind,
                name: String,
                deviceIdentifier: String,
                content: String?,
                fileSystem: String?,
                mountPoint: String?,
                sizeBytes: UInt64,
                usedBytes: UInt64?,
                freeBytes: UInt64?,
                availableBytes: UInt64?,
                volumeUUID: String?,
                mediaUUID: String?,
                volumeGroupUUID: String?,
                roles: [String],
                isInternal: Bool?,
                isRemovable: Bool?,
                isWritable: Bool?,
                isEncrypted: Bool?,
                isLocked: Bool?,
                deviceModel: String?,
                deviceProtocol: String?,
                busName: String?,
                parentID: String?,
                children: [KBDiskItem]) {
        self.kind = kind
        self.name = name
        self.deviceIdentifier = deviceIdentifier
        self.content = content
        self.fileSystem = fileSystem
        self.mountPoint = mountPoint
        self.sizeBytes = sizeBytes
        self.usedBytes = usedBytes
        self.freeBytes = freeBytes
        self.availableBytes = availableBytes
        self.volumeUUID = volumeUUID
        self.mediaUUID = mediaUUID
        self.volumeGroupUUID = volumeGroupUUID
        self.roles = roles
        self.isInternal = isInternal
        self.isRemovable = isRemovable
        self.isWritable = isWritable
        self.isEncrypted = isEncrypted
        self.isLocked = isLocked
        self.deviceModel = deviceModel
        self.deviceProtocol = deviceProtocol
        self.busName = busName
        self.parentID = parentID
        self.children = children
    }

    /// Depth-first lookup by device identifier.
    public func item(withID id: String) -> KBDiskItem? {
        if deviceIdentifier == id { return self }
        for child in children {
            if let found = child.item(withID: id) { return found }
        }
        return nil
    }

    public var volumeUsedFraction: Double? {
        guard sizeBytes > 0, let used = spaceUsage.usedBytes else { return nil }
        return min(1, Double(used) / Double(sizeBytes))
    }

    /// Encrypted APFS volume that is currently locked, so it needs a
    /// passphrase before it can be mounted.
    public var isLockedEncryptedVolume: Bool {
        kind == .apfsVolume && isLocked == true && isEncrypted != false
    }

    /// Stable Keychain account for the volume's passphrase. The APFS volume
    /// UUID survives reboots and reinserting the media; the media UUID is the
    /// fallback when the volume UUID is unavailable.
    public var passphraseAccount: String? {
        volumeUUID ?? mediaUUID
    }

    /// APFS container whose free space can be claimed by more than one
    /// volume, so it is shown as shared.
    public var hasSharedFreeSpace: Bool {
        kind == .apfsContainer
            && children.filter { $0.kind == .apfsVolume }.count > 1
    }
}

public struct KBDiskInventorySnapshot: Sendable {
    public let items: [KBDiskItem]
    public let generatedAt: Date
    public let error: String?
    public let source: String

    public init(items: [KBDiskItem],
                generatedAt: Date,
                error: String?,
                source: String) {
        self.items = items
        self.generatedAt = generatedAt
        self.error = error
        self.source = source
    }

    public var allItems: [KBDiskItem] {
        var result: [KBDiskItem] = []
        func visit(_ item: KBDiskItem) {
            result.append(item)
            for child in item.children { visit(child) }
        }
        for item in items { visit(item) }
        return result
    }

    public var mountedVolumes: [KBDiskItem] {
        allItems.filter { $0.mountPoint?.isEmpty == false }
    }

    public var physicalDiskCount: Int { items.count }
}
