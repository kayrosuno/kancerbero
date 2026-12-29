import Darwin
import Dispatch
import Foundation

/// Thread-safe pause/cancel gate shared between the UI and a running scan.
/// The scanner blocks at its checkpoints while paused and is woken by
/// `resume()` or `cancel()`.
public final class KBDiskScanControl: @unchecked Sendable {
    private let condition = NSCondition()
    private var paused = false
    private var cancelled = false

    public init() {}

    public func pause() {
        condition.lock()
        paused = true
        condition.broadcast()
        condition.unlock()
    }

    public func resume() {
        condition.lock()
        paused = false
        condition.broadcast()
        condition.unlock()
    }

    public func cancel() {
        condition.lock()
        cancelled = true
        paused = false
        condition.broadcast()
        condition.unlock()
    }

    public var isPaused: Bool {
        condition.lock()
        defer { condition.unlock() }
        return paused
    }

    public var isCancelled: Bool {
        condition.lock()
        defer { condition.unlock() }
        return cancelled
    }

    /// Blocks while paused. Returns false when the scan was cancelled.
    func checkpoint() -> Bool {
        condition.lock()
        defer { condition.unlock() }
        while paused && !cancelled {
            condition.wait()
        }
        if cancelled || Task.isCancelled { return false }
        return true
    }
}

/// Directory-size scanner built on `getattrlistbulk`, the same mechanism Disk
/// Inspector uses. One C call per directory keeps cancellation responsive and
/// avoids crossing the Swift/C boundary once per entry.
public enum DiskScanner {
    private enum EntryFlag {
        static let directory: UInt32 = 1 << 0
        static let symlink: UInt32 = 1 << 1
        static let mountPoint: UInt32 = 1 << 2
    }

    private static let vdir: UInt32 = 2
    private static let vlnk: UInt32 = 5

    private static let packageSuffixes: [String] = [
        ".app", ".appex", ".bundle", ".plugin", ".kext", ".framework",
        ".pkg", ".webplugin", ".wdgt", ".fs", ".downloads", ".photoslibrary",
        ".dictionary", ".xcodeproj", ".playground", ".docset", ".prefpane",
        ".qlgenerator", ".mdimporter", ".saver"
    ]

    struct DiskEntry: Sendable {
        let name: String
        let flags: UInt32
        let mountStatus: UInt32
        let totalSize: UInt64
        let allocSize: UInt64
        let stFlags: UInt32

        init(_ entry: kb_disk_entry) {
            name = KBInterop.string(entry.name)
            flags = entry.flags
            mountStatus = entry.mount_status
            totalSize = entry.total_size
            allocSize = entry.alloc_size
            stFlags = entry.st_flags
        }

        init(name: String,
             flags: UInt32,
             mountStatus: UInt32 = 0,
             totalSize: UInt64,
             allocSize: UInt64,
             stFlags: UInt32 = 0) {
            self.name = name
            self.flags = flags
            self.mountStatus = mountStatus
            self.totalSize = totalSize
            self.allocSize = allocSize
            self.stFlags = stFlags
        }
    }

    enum CloudListResult: Sendable {
        case success([DiskEntry])
        case failure(Int32)
    }

    typealias CloudLister = @Sendable (String) -> CloudListResult
    typealias MountClassifier = @Sendable (String) -> KBDiskMountCategory?

    private enum CloudListingOutcome {
        case entries([DiskEntry])
        case failure(Int32)
        case timedOut
        case budgetExhausted
        case frozen
        case cancelled
    }

    private struct DirectoryListing {
        let entries: [DiskEntry]?
        let base: UnsafeMutablePointer<kb_disk_entry>?
        let count: Int
        let error: Int32?
        let cloudOutcome: CloudListingOutcome?

        func entry(at index: Int) -> DiskEntry {
            if let entries { return entries[index] }
            return DiskEntry(base![index])
        }

        func free() {
            if let base { kb_disk_entries_free(base) }
        }
    }

    private final class CloudCallGate: @unchecked Sendable {
        private let lock = NSLock()
        private var busy = false

        func tryBegin() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !busy else { return false }
            busy = true
            return true
        }

        func end() {
            lock.lock()
            busy = false
            lock.unlock()
        }
    }

    private final class CloudListingBox: @unchecked Sendable {
        let semaphore = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var result: CloudListResult?

        func store(_ value: CloudListResult) {
            lock.lock()
            result = value
            lock.unlock()
            semaphore.signal()
        }

        func take() -> CloudListResult? {
            lock.lock()
            defer { lock.unlock() }
            let value = result
            result = nil
            return value
        }
    }

    private static let cloudQueue = DispatchQueue(
        label: "uno.kayros.kancerbero.disk-cloud", qos: .utility)
    private static let cloudGate = CloudCallGate()

    private struct CountTotals {
        var allocated: UInt64 = 0
        var logical: UInt64 = 0
        var files = 0
        var folders = 0
    }

    private struct CountDirectory {
        let path: String
        let depth: Int
        let allocated: UInt64
    }

    private struct Frame {
        let name: String
        let path: String
        let depth: Int
        let isPackage: Bool
        let isHidden: Bool
        let isMountPoint: Bool

        var allocated: UInt64
        var logical: UInt64 = 0
        var fileCount: Int = 0
        var folderCount: Int = 0
        var accessDenied: Bool = false
        var truncated: Bool = false
        var skipReason: KBDiskNodeSkipReason?
        var listed: Bool = false
        var children: [KBDiskNode] = []
        var pending: [Frame] = []
        /// Direct files retained for the Contents table, largest first.
        var files: [KBDiskFile] = []
        /// Files counted through a count-only folded subtree; they are part of
        /// `fileCount` but not direct files of this directory.
        var truncatedFileCount: Int = 0
        var didFoldCountOnly = false
    }

    private struct LargestFiles {
        let limit: Int
        let includeHidden: Bool
        private(set) var items: [KBDiskFile] = []

        mutating func consider(_ file: KBDiskFile) {
            guard includeHidden || !file.isHidden else { return }
            DiskScanner.insertRanked(file, into: &items, limit: limit)
        }
    }

    /// Sorted descending insertion with a hard cap. Returns true when a new
    /// slot was allocated (the array grew); a replacement returns false.
    @discardableResult
    private static func insertRanked(_ file: KBDiskFile,
                                     into items: inout [KBDiskFile],
                                     limit: Int) -> Bool {
        guard limit > 0 else { return false }
        if items.count >= limit {
            guard let last = items.last,
                  file.allocatedBytes > last.allocatedBytes else { return false }
            items.removeLast()
            let index = items.firstIndex { $0.allocatedBytes < file.allocatedBytes }
                ?? items.endIndex
            items.insert(file, at: index)
            return false
        }
        let index = items.firstIndex { $0.allocatedBytes < file.allocatedBytes }
            ?? items.endIndex
        items.insert(file, at: index)
        return true
    }

    private static func nanoseconds(_ seconds: TimeInterval) -> UInt64 {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        let maxSeconds = Double(UInt64.max / 1_000_000_000)
        return UInt64(min(seconds, maxSeconds) * 1_000_000_000)
    }

    private static func copyCloudEntries(_ path: String) -> CloudListResult {
        var pointer: UnsafeMutablePointer<kb_disk_entry>?
        var count = 0
        let code = kb_disk_list_directory(path, &pointer, &count)
        guard code == 0 else { return .failure(code) }
        guard let base = pointer, count > 0 else { return .success([]) }
        defer { kb_disk_entries_free(base) }

        var entries: [DiskEntry] = []
        entries.reserveCapacity(count)
        for index in 0..<count {
            entries.append(DiskEntry(base[index]))
        }
        return .success(entries)
    }

    /// Lists the direct regular files of one directory on demand, without
    /// touching a scan. Used by the Contents table when the focused folder's
    /// files were not retained in the snapshot (partial scans or retention
    /// caps). Returns at most `limit` files, largest allocated size first.
    public static func directFiles(in directory: String,
                                   showHidden: Bool = true,
                                   limit: Int = 200) -> [KBDiskFile] {
        guard limit > 0 else { return [] }
        var pointer: UnsafeMutablePointer<kb_disk_entry>?
        var count = 0
        guard kb_disk_list_directory(directory, &pointer, &count) == 0,
              let pointer else { return [] }
        defer { kb_disk_entries_free(pointer) }

        var files: [KBDiskFile] = []
        files.reserveCapacity(min(count, limit))
        for index in 0..<count {
            let entry = DiskEntry(pointer[index])
            let name = entry.name
            guard !name.isEmpty else { continue }
            if (entry.flags & EntryFlag.directory) != 0 { continue }
            if !showHidden && name.hasPrefix(".") { continue }
            files.append(KBDiskFile(
                name: name,
                path: join(directory, name),
                allocatedBytes: entry.allocSize,
                logicalBytes: entry.totalSize,
                isHidden: name.hasPrefix(".")
            ))
        }
        files.sort { $0.allocatedBytes > $1.allocatedBytes }
        return Array(files.prefix(limit))
    }

    public static func scan(
        rootPath: String,
        options: KBDiskScanOptions,
        control: KBDiskScanControl = KBDiskScanControl(),
        partial: @escaping @Sendable (KBDiskScanSnapshot) -> Void = { _ in },
        progress: @escaping @Sendable (KBDiskScanProgress) -> Void
    ) -> KBDiskScanSnapshot {
        scan(rootPath: rootPath,
             options: options,
             partial: partial,
             progress: progress,
             cloudLister: nil,
             mountClassifier: nil,
             control: control)
    }

    static func scan(
        rootPath: String,
        options: KBDiskScanOptions,
        partial: @escaping @Sendable (KBDiskScanSnapshot) -> Void = { _ in },
        progress: @escaping @Sendable (KBDiskScanProgress) -> Void,
        cloudLister: CloudLister?,
        mountClassifier: MountClassifier?,
        control: KBDiskScanControl? = nil
    ) -> KBDiskScanSnapshot {
        let control = control ?? KBDiskScanControl()
        let startedAt = Date()
        let startedUptime = DispatchTime.now().uptimeNanoseconds
        let root = (rootPath as NSString).standardizingPath
        let normalizedRoot = root.isEmpty ? "/" : root
        let rootName = normalizedRoot == "/"
            ? "/"
            : (normalizedRoot as NSString).lastPathComponent

        let extraCloudRoots = options.cloudRootPaths
        let cloudWalkEnabled = options.includeCloudStorage
            || DiskCloudPolicy.isInCloud(normalizedRoot, extraRoots: extraCloudRoots)
        var cloudSummary = KBDiskCloudSummary.none
        var mountSummary = KBDiskMountSummary.none
        var cloudFrozen = false
        var cloudDeadlineNanos: UInt64?

        var cloudSkippedItems: Int {
            cloudSummary.skippedRootCount
                + cloudSummary.datalessFileCount
                + cloudSummary.datalessDirectoryCount
                + cloudSummary.skippedDirectoryCount
        }

        func classifyMount(_ path: String) -> KBDiskMountCategory? {
            if let mountClassifier { return mountClassifier(path) }
            guard let info = DiskMountPolicy.mountInfo(at: path) else { return nil }
            return DiskMountPolicy.category(path: path,
                                            fileSystemType: info.fileSystemType,
                                            flags: info.flags)
        }

        func mountAllowed(_ category: KBDiskMountCategory?) -> Bool {
            guard let category else { return options.crossMountPoints }
            if options.includeNetworkMounts || options.includeExternalMounts {
                switch category {
                case .network:
                    return options.includeNetworkMounts
                case .external, .other:
                    return options.includeExternalMounts
                case .system:
                    return false
                }
            }
            return options.crossMountPoints
        }

        func recordSkippedMount(_ path: String, category: KBDiskMountCategory?) {
            switch category {
            case .network:
                mountSummary.skippedNetworkCount += 1
                if mountSummary.skippedNetworkPaths.count < 50 {
                    mountSummary.skippedNetworkPaths.append(path)
                }
                if mountClassifier == nil,
                   let info = DiskMountPolicy.mountInfo(at: path) {
                    mountSummary.networkFileSystemTypes.insert(info.fileSystemType)
                }
            case .external, .other:
                mountSummary.skippedExternalCount += 1
                if mountSummary.skippedExternalPaths.count < 50 {
                    mountSummary.skippedExternalPaths.append(path)
                }
            case .system, .none:
                break
            }
        }

        mountSummary.rootCategory = classifyMount(normalizedRoot)

        var stack: [Frame] = [Frame(
            name: rootName,
            path: normalizedRoot,
            depth: 0,
            isPackage: false,
            isHidden: false,
            isMountPoint: false,
            allocated: 0
        )]
        var largestFiles = LargestFiles(
            limit: options.largestFilesLimit,
            includeHidden: options.includeHiddenInLargestFiles)
        var filesByDirectory: [String: [KBDiskFile]] = [:]
        var retainedFiles = 0
        var deniedPaths: [String] = []
        var scannedFiles = 0
        var scannedFolders = 0
        var scannedBytes: UInt64 = 0
        var retainedNodes = 1
        var nodeLimitTruncated = false
        var depthLimitTruncated = false
        var omittedSubtreeCount = 0
        var nodeLimitedNodeCount = 0
        var depthTruncatedLeafCount = 0
        var cancelled = false
        var scanError: String?
        var lastProgress = startedUptime
        var lastPartial = startedUptime

        func timedCloudList(_ path: String) -> CloudListingOutcome {
            if Task.isCancelled { return .cancelled }
            if cloudFrozen { return .frozen }

            let timeout = options.cloudDirectoryTimeout.isFinite
                ? max(0, options.cloudDirectoryTimeout)
                : 2.0
            if timeout == 0 {
                cloudFrozen = true
                cloudSummary.frozen = true
                return .timedOut
            }

            if options.cloudTimeBudget.isFinite {
                if options.cloudTimeBudget <= 0 {
                    cloudFrozen = true
                    cloudSummary.frozen = true
                    cloudSummary.budgetExhausted = true
                    return .budgetExhausted
                }
                let now = DispatchTime.now().uptimeNanoseconds
                if cloudDeadlineNanos == nil {
                    cloudDeadlineNanos = now &+ Self.nanoseconds(options.cloudTimeBudget)
                }
                if now >= cloudDeadlineNanos! {
                    cloudFrozen = true
                    cloudSummary.frozen = true
                    cloudSummary.budgetExhausted = true
                    return .budgetExhausted
                }
            }

            guard Self.cloudGate.tryBegin() else {
                cloudFrozen = true
                cloudSummary.frozen = true
                return .frozen
            }

            let box = CloudListingBox()
            let start = DispatchTime.now().uptimeNanoseconds
            let lister = cloudLister
            Self.cloudQueue.async {
                let result = lister?(path) ?? Self.copyCloudEntries(path)
                // Release the gate before signalling: the scan thread can
                // immediately start the next cloud directory after a success.
                Self.cloudGate.end()
                box.store(result)
            }

            let deadline = start &+ Self.nanoseconds(timeout)
            while true {
                if Task.isCancelled { return .cancelled }
                let now = DispatchTime.now().uptimeNanoseconds
                if now >= deadline {
                    cloudSummary.listingTime += timeout
                    cloudFrozen = true
                    cloudSummary.frozen = true
                    return .timedOut
                }
                let slice = min(deadline - now, 100_000_000)
                if box.semaphore.wait(timeout: .now() + .nanoseconds(Int(slice))) == .success {
                    cloudSummary.listingTime += Double(now &- start) / 1_000_000_000
                    guard let result = box.take() else { return .failure(EIO) }
                    switch result {
                    case .success(let entries):
                        return .entries(entries)
                    case .failure(let code):
                        return .failure(code)
                    }
                }
            }
        }

        func listDirectory(_ path: String, inCloud: Bool) -> DirectoryListing {
            if inCloud {
                switch timedCloudList(path) {
                case .entries(let entries):
                    return DirectoryListing(entries: entries, base: nil,
                                            count: entries.count,
                                            error: nil, cloudOutcome: nil)
                case .failure(let code):
                    return DirectoryListing(entries: nil, base: nil,
                                            count: 0, error: code,
                                            cloudOutcome: nil)
                case .timedOut:
                    return DirectoryListing(entries: nil, base: nil,
                                            count: 0, error: nil,
                                            cloudOutcome: .timedOut)
                case .budgetExhausted:
                    return DirectoryListing(entries: nil, base: nil,
                                            count: 0, error: nil,
                                            cloudOutcome: .budgetExhausted)
                case .frozen:
                    return DirectoryListing(entries: nil, base: nil,
                                            count: 0, error: nil,
                                            cloudOutcome: .frozen)
                case .cancelled:
                    return DirectoryListing(entries: nil, base: nil,
                                            count: 0, error: nil,
                                            cloudOutcome: .cancelled)
                }
            }

            var pointer: UnsafeMutablePointer<kb_disk_entry>?
            var count = 0
            let result = kb_disk_list_directory(path, &pointer, &count)
            if result != 0 {
                return DirectoryListing(entries: nil, base: nil,
                                        count: 0, error: result,
                                        cloudOutcome: nil)
            }
            return DirectoryListing(entries: nil, base: pointer,
                                    count: count, error: nil,
                                    cloudOutcome: nil)
        }

        func reportProgress(path: String) {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now &- lastProgress >= 100_000_000 else { return }
            lastProgress = now
            progress(KBDiskScanProgress(
                path: path,
                files: scannedFiles,
                folders: scannedFolders,
                bytes: scannedBytes,
                denied: deniedPaths.count,
                elapsed: Double(now &- startedUptime) / 1_000_000_000,
                cloudSkippedItems: cloudSkippedItems,
                cloudFrozen: cloudSummary.frozen
            ))
        }

        func denied(_ path: String, code: Int32) {
            if deniedPaths.count < 50 {
                deniedPaths.append(path)
            }
            if normalizedRoot == path {
                scanError = nil
            }
            _ = code
        }

        func closeFrame(_ frame: Frame) -> KBDiskNode {
            var children = frame.children
            var aggregatedChildren = 0

            if children.count > options.maxChildrenRetained && options.maxChildrenRetained > 0 {
                children.sort { $0.allocatedBytes > $1.allocatedBytes }
                let kept = Array(children.prefix(options.maxChildrenRetained))
                let omitted = children.dropFirst(options.maxChildrenRetained)

                var aggregateAllocated: UInt64 = 0
                var aggregateLogical: UInt64 = 0
                var aggregateFiles = 0
                var aggregateFolders = 0
                for child in omitted {
                    aggregateAllocated &+= child.allocatedBytes
                    aggregateLogical &+= child.logicalBytes
                    aggregateFiles += child.fileCount
                    aggregateFolders += child.folderCount
                }
                aggregatedChildren = omitted.count

                let aggregate = KBDiskNode(
                    name: "Other",
                    path: join(frame.path, ".other-\(omitted.count)"),
                    isDirectory: true,
                    isPackage: false,
                    isHidden: false,
                    isMountPoint: false,
                    accessDenied: false,
                    isAggregate: true,
                    allocatedBytes: aggregateAllocated,
                    logicalBytes: aggregateLogical,
                    fileCount: aggregateFiles,
                    folderCount: aggregateFolders,
                    children: [],
                    aggregatedChildren: omitted.count,
                    truncated: false
                )
                children = kept + [aggregate]
            } else {
                children.sort { $0.allocatedBytes > $1.allocatedBytes }
            }

            return KBDiskNode(
                name: frame.name,
                path: frame.path,
                isDirectory: true,
                isPackage: frame.isPackage,
                isHidden: frame.isHidden,
                isMountPoint: frame.isMountPoint,
                accessDenied: frame.accessDenied,
                isAggregate: false,
                allocatedBytes: frame.allocated,
                logicalBytes: frame.logical,
                fileCount: frame.fileCount,
                folderCount: frame.folderCount,
                children: children,
                aggregatedChildren: aggregatedChildren,
                truncated: frame.truncated,
                truncatedFileCount: frame.truncatedFileCount,
                skipReason: frame.skipReason
            )
        }

        func attach(_ node: KBDiskNode, to parentIndex: Int) {
            stack[parentIndex].children.append(node)
            stack[parentIndex].allocated &+= node.allocatedBytes
            stack[parentIndex].logical &+= node.logicalBytes
            stack[parentIndex].fileCount += node.fileCount
            stack[parentIndex].folderCount += node.folderCount
        }

        /// Builds a snapshot of the tree discovered so far without touching the
        /// real stack: it folds the open chain with `closeFrame` (which is pure)
        /// and adds the in-progress child to each ancestor. Frames still in
        /// `pending` are not visited yet, so they are intentionally omitted.
        func partialNode(at index: Int) -> KBDiskNode {
            var frame = stack[index]
            if index + 1 < stack.count {
                let child = partialNode(at: index + 1)
                frame.children.append(child)
                frame.allocated &+= child.allocatedBytes
                frame.logical &+= child.logicalBytes
                frame.fileCount += child.fileCount
                frame.folderCount += child.folderCount
            }
            return closeFrame(frame)
        }

        func currentTruncation() -> KBDiskScanTruncation {
            var reasons: Set<KBDiskTruncationReason> = []
            if nodeLimitTruncated { reasons.insert(.nodeLimit) }
            if depthLimitTruncated { reasons.insert(.depthLimit) }
            if cloudSummary.skippedRootCount > 0 { reasons.insert(.cloudStorage) }
            if cloudSummary.datalessFileCount + cloudSummary.datalessDirectoryCount > 0 {
                reasons.insert(.cloudPlaceholders)
            }
            if cloudSummary.skippedDirectoryCount > 0
                || cloudSummary.timedOutDirectoryCount > 0
                || cloudSummary.budgetExhausted
                || cloudSummary.frozen {
                reasons.insert(.cloudTimeout)
            }
            if mountSummary.skippedNetworkCount > 0 { reasons.insert(.networkMounts) }
            if mountSummary.skippedExternalCount > 0 { reasons.insert(.externalMounts) }
            return KBDiskScanTruncation(
                treeTruncated: !reasons.isEmpty,
                omittedSubtreeCount: omittedSubtreeCount,
                truncatedNodeCount: nodeLimitedNodeCount + depthTruncatedLeafCount,
                reasons: reasons)
        }

        func emitPartial(force: Bool = false) {
            guard !stack.isEmpty else { return }
            let now = DispatchTime.now().uptimeNanoseconds
            guard force || now &- lastPartial >= 400_000_000 else { return }
            if Task.isCancelled || control.isPaused { return }
            lastPartial = now

            partial(KBDiskScanSnapshot(
                root: partialNode(at: 0),
                largestFiles: largestFiles.items,
                deniedPaths: deniedPaths,
                options: options,
                generatedAt: Date(),
                duration: Double(now &- startedUptime) / 1_000_000_000,
                cancelled: false,
                error: nil,
                isPartial: true,
                truncation: currentTruncation(),
                cloud: cloudSummary,
                mounts: mountSummary
            ))
        }

        /// Folds a count-only subtree into the retained frame that discovered
        /// it. The frame's visible children stay unchanged; the totals and the
        /// truncated-file marker carry the omitted contents.
        func foldCountOnly(_ totals: CountTotals, into index: Int) {
            if !stack[index].didFoldCountOnly {
                stack[index].didFoldCountOnly = true
                nodeLimitedNodeCount += 1
            }
            stack[index].allocated &+= totals.allocated
            stack[index].logical &+= totals.logical
            stack[index].fileCount += totals.files
            stack[index].folderCount += totals.folders
            stack[index].truncatedFileCount += totals.files
            stack[index].truncated = true
            omittedSubtreeCount += 1
            nodeLimitTruncated = true
        }

        /// Traverses a directory subtree after the visible-node cap, counting
        /// files, folders and bytes without retaining nodes. The boundary
        /// directory's own allocation is passed in because its entry was
        /// already counted by the retained parent.
        func scanCountOnly(path: String, depth: Int,
                           ownAllocated: UInt64) -> CountTotals {
            var totals = CountTotals()
            var pending = [CountDirectory(path: path, depth: depth,
                                          allocated: ownAllocated)]
            while let directory = pending.popLast() {
                if cancelled { break }
                if !control.checkpoint() {
                    cancelled = true
                    break
                }

                totals.allocated &+= directory.allocated
                if directory.depth >= options.maxDepth {
                    depthLimitTruncated = true
                    depthTruncatedLeafCount += 1
                    continue
                }

                let inCloudListing = cloudWalkEnabled
                    && DiskCloudPolicy.isInCloud(directory.path,
                                                 extraRoots: extraCloudRoots)
                let listing = listDirectory(directory.path, inCloud: inCloudListing)

                if let outcome = listing.cloudOutcome {
                    switch outcome {
                    case .cancelled:
                        cancelled = true
                    case .timedOut, .budgetExhausted, .frozen:
                        cloudSummary.skippedDirectoryCount += 1
                        cloudSummary.frozen = true
                        if case .timedOut = outcome {
                            cloudSummary.timedOutDirectoryCount += 1
                        }
                        if case .budgetExhausted = outcome {
                            cloudSummary.budgetExhausted = true
                        }
                    case .entries, .failure:
                        break
                    }
                    if cancelled { break }
                    if listing.count == 0 { continue }
                }

                if let result = listing.error {
                    denied(directory.path, code: result)
                    continue
                }
                guard listing.count > 0 else {
                    reportProgress(path: directory.path)
                    emitPartial()
                    continue
                }
                defer { listing.free() }

                for index in 0..<listing.count {
                    if index & 0x1FF == 0 && !control.checkpoint() {
                        cancelled = true
                        break
                    }

                    let entry = listing.entry(at: index)
                    let name = entry.name
                    guard !name.isEmpty else { continue }
                    let childPath = join(directory.path, name)
                    let isDirectory = (entry.flags & EntryFlag.directory) != 0
                    let isMountPoint = (entry.flags & EntryFlag.mountPoint) != 0
                    let isDataless = DiskCloudPolicy.isDataless(stFlags: entry.stFlags)
                    let isCloudRootPath = DiskCloudPolicy.isCloudRoot(
                        childPath, extraRoots: extraCloudRoots)

                    if inCloudListing && isDataless && !isCloudRootPath {
                        if isDirectory {
                            scannedFolders += 1
                            totals.folders += 1
                            cloudSummary.datalessDirectoryCount += 1
                            totals.allocated &+= entry.allocSize
                        } else {
                            cloudSummary.datalessFileCount += 1
                        }
                        reportProgress(path: directory.path)
                        emitPartial()
                        continue
                    }

                    scannedBytes &+= entry.allocSize

                    if isDirectory {
                        scannedFolders += 1
                        totals.folders += 1

                        if !cloudWalkEnabled && isCloudRootPath && childPath != normalizedRoot {
                            cloudSummary.skippedRootCount += 1
                            if cloudSummary.skippedRootPaths.count < 50 {
                                cloudSummary.skippedRootPaths.append(childPath)
                            }
                            totals.allocated &+= entry.allocSize
                            reportProgress(path: directory.path)
                            emitPartial()
                            continue
                        }

                        if isMountPoint {
                            let category = classifyMount(childPath)
                            if !mountAllowed(category) {
                                recordSkippedMount(childPath, category: category)
                                totals.allocated &+= entry.allocSize
                                reportProgress(path: directory.path)
                                emitPartial()
                                continue
                            }
                        }

                        if directory.depth + 1 >= options.maxDepth {
                            totals.allocated &+= entry.allocSize
                            depthLimitTruncated = true
                            depthTruncatedLeafCount += 1
                            continue
                        }
                        pending.append(CountDirectory(
                            path: childPath,
                            depth: directory.depth + 1,
                            allocated: entry.allocSize))
                    } else {
                        scannedFiles += 1
                        totals.files += 1
                        totals.allocated &+= entry.allocSize
                        totals.logical &+= entry.totalSize
                        largestFiles.consider(KBDiskFile(
                            name: name,
                            path: childPath,
                            allocatedBytes: entry.allocSize,
                            logicalBytes: entry.totalSize,
                            isHidden: name.hasPrefix(".")))
                    }
                    reportProgress(path: directory.path)
                    emitPartial()
                }
                if cancelled { break }
            }
            return totals
        }

        emitPartial(force: true)

        while let currentIndex = stack.indices.last {
            if cancelled { break }
            if !control.checkpoint() {
                cancelled = true
                break
            }

            if !stack[currentIndex].listed {
                stack[currentIndex].listed = true
                let frame = stack[currentIndex]

                if frame.depth >= options.maxDepth {
                    stack[currentIndex].truncated = true
                    depthLimitTruncated = true
                    depthTruncatedLeafCount += 1
                    continue
                }

                let inCloudListing = cloudWalkEnabled
                    && DiskCloudPolicy.isInCloud(frame.path,
                                                 extraRoots: extraCloudRoots)
                let listing = listDirectory(frame.path, inCloud: inCloudListing)

                if let outcome = listing.cloudOutcome {
                    switch outcome {
                    case .cancelled:
                        cancelled = true
                        continue
                    case .timedOut, .budgetExhausted, .frozen:
                        cloudSummary.skippedDirectoryCount += 1
                        cloudSummary.frozen = true
                        if case .timedOut = outcome {
                            cloudSummary.timedOutDirectoryCount += 1
                        }
                        if case .budgetExhausted = outcome {
                            cloudSummary.budgetExhausted = true
                        }
                        stack[currentIndex].truncated = true
                        stack[currentIndex].skipReason = .cloudTimeout
                        reportProgress(path: frame.path)
                        emitPartial()
                        continue
                    case .entries, .failure:
                        break
                    }
                }

                if let result = listing.error {
                    stack[currentIndex].accessDenied = true
                    stack[currentIndex].truncated = result != EACCES && result != EPERM
                    denied(frame.path, code: result)
                    if frame.depth == 0 && result != EACCES && result != EPERM {
                        scanError = "Cannot scan \(frame.path): \(errorText(result))"
                    }
                    continue
                }

                guard listing.count > 0 else {
                    reportProgress(path: frame.path)
                    emitPartial()
                    continue
                }
                defer { listing.free() }

                stack[currentIndex].pending.removeAll(keepingCapacity: true)

                for index in 0..<listing.count {
                    if index & 0x1FF == 0 && !control.checkpoint() {
                        cancelled = true
                        break
                    }

                    let entry = listing.entry(at: index)
                    let name = entry.name
                    guard !name.isEmpty else { continue }
                    let childPath = join(frame.path, name)
                    let flags = entry.flags
                    let hidden = name.hasPrefix(".")
                    let isDirectory = (flags & EntryFlag.directory) != 0
                    let isMountPoint = (flags & EntryFlag.mountPoint) != 0
                    let isDataless = DiskCloudPolicy.isDataless(stFlags: entry.stFlags)
                    let isCloudRootPath = DiskCloudPolicy.isCloudRoot(
                        childPath, extraRoots: extraCloudRoots)

                    if inCloudListing && isDataless && !isCloudRootPath {
                        if isDirectory {
                            scannedFolders += 1
                            stack[currentIndex].folderCount += 1
                            cloudSummary.datalessDirectoryCount += 1
                            if retainedNodes < options.maxNodes {
                                retainedNodes += 1
                                let node = KBDiskNode(
                                    name: name,
                                    path: childPath,
                                    isDirectory: true,
                                    isPackage: isPackageName(name),
                                    isHidden: hidden,
                                    isMountPoint: isMountPoint,
                                    accessDenied: false,
                                    isAggregate: false,
                                    allocatedBytes: entry.allocSize,
                                    logicalBytes: 0,
                                    fileCount: 0,
                                    folderCount: 0,
                                    children: [],
                                    aggregatedChildren: 0,
                                    truncated: true,
                                    skipReason: .dataless
                                )
                                attach(node, to: currentIndex)
                            } else {
                                stack[currentIndex].allocated &+= entry.allocSize
                            }
                        } else {
                            cloudSummary.datalessFileCount += 1
                        }
                        reportProgress(path: frame.path)
                        emitPartial()
                        continue
                    }

                    scannedBytes &+= entry.allocSize

                    if isDirectory {
                        scannedFolders += 1
                        let package = isPackageName(name)

                        if !cloudWalkEnabled && isCloudRootPath && childPath != normalizedRoot {
                            stack[currentIndex].folderCount += 1
                            cloudSummary.skippedRootCount += 1
                            if cloudSummary.skippedRootPaths.count < 50 {
                                cloudSummary.skippedRootPaths.append(childPath)
                            }
                            if retainedNodes < options.maxNodes {
                                retainedNodes += 1
                                let node = KBDiskNode(
                                    name: name,
                                    path: childPath,
                                    isDirectory: true,
                                    isPackage: package,
                                    isHidden: hidden,
                                    isMountPoint: isMountPoint,
                                    accessDenied: false,
                                    isAggregate: false,
                                    allocatedBytes: entry.allocSize,
                                    logicalBytes: 0,
                                    fileCount: 0,
                                    folderCount: 0,
                                    children: [],
                                    aggregatedChildren: 0,
                                    truncated: true,
                                    skipReason: .cloudStorage
                                )
                                attach(node, to: currentIndex)
                            } else {
                                stack[currentIndex].allocated &+= entry.allocSize
                            }
                            reportProgress(path: frame.path)
                            emitPartial()
                            continue
                        }

                        if isMountPoint {
                            let category = classifyMount(childPath)
                            if !mountAllowed(category) {
                                stack[currentIndex].folderCount += 1
                                recordSkippedMount(childPath, category: category)
                                let reason: KBDiskNodeSkipReason?
                                switch category {
                                case .network: reason = .networkMount
                                case .external, .other: reason = .externalMount
                                case .system, .none: reason = .systemMount
                                }
                                if retainedNodes < options.maxNodes {
                                    retainedNodes += 1
                                    let node = KBDiskNode(
                                        name: name,
                                        path: childPath,
                                        isDirectory: true,
                                        isPackage: package,
                                        isHidden: hidden,
                                        isMountPoint: true,
                                        accessDenied: false,
                                        isAggregate: false,
                                        allocatedBytes: entry.allocSize,
                                        logicalBytes: 0,
                                        fileCount: 0,
                                        folderCount: 0,
                                        children: [],
                                        aggregatedChildren: 0,
                                        truncated: true,
                                        skipReason: reason
                                    )
                                    attach(node, to: currentIndex)
                                } else {
                                    stack[currentIndex].allocated &+= entry.allocSize
                                }
                                reportProgress(path: frame.path)
                                emitPartial()
                                continue
                            }
                        }

                        if frame.depth + 1 >= options.maxDepth {
                            let node = KBDiskNode(
                                name: name,
                                path: childPath,
                                isDirectory: true,
                                isPackage: package,
                                isHidden: hidden,
                                isMountPoint: isMountPoint,
                                accessDenied: false,
                                isAggregate: false,
                                allocatedBytes: entry.allocSize,
                                logicalBytes: 0,
                                fileCount: 0,
                                folderCount: 0,
                                children: [],
                                aggregatedChildren: 0,
                                truncated: true
                            )
                            stack[currentIndex].folderCount += 1
                            stack[currentIndex].truncated = true
                            depthLimitTruncated = true
                            depthTruncatedLeafCount += 1
                            attach(node, to: currentIndex)
                            continue
                        }

                        if retainedNodes >= options.maxNodes {
                            // The parent already counts this directory once;
                            // the helper adds only the omitted descendants.
                            stack[currentIndex].folderCount += 1
                            let totals = scanCountOnly(
                                path: childPath,
                                depth: frame.depth + 1,
                                ownAllocated: entry.allocSize)
                            foldCountOnly(totals, into: currentIndex)
                            if cancelled { break }
                            continue
                        }

                        retainedNodes += 1
                        stack[currentIndex].folderCount += 1
                        stack[currentIndex].pending.append(Frame(
                            name: name,
                            path: childPath,
                            depth: frame.depth + 1,
                            isPackage: package,
                            isHidden: hidden,
                            isMountPoint: isMountPoint,
                            allocated: entry.allocSize
                        ))
                    } else {
                        scannedFiles += 1
                        stack[currentIndex].fileCount += 1
                        stack[currentIndex].allocated &+= entry.allocSize
                        stack[currentIndex].logical &+= entry.totalSize
                        let file = KBDiskFile(
                            name: name,
                            path: childPath,
                            allocatedBytes: entry.allocSize,
                            logicalBytes: entry.totalSize,
                            isHidden: hidden
                        )

                        if options.retainDirectoryFiles {
                            // First-come global pool. A directory already at
                            // its local cap may still replace its smallest
                            // entry; directories reached after the pool is
                            // exhausted retain nothing.
                            let atLocalCap =
                                options.maxFilesRetainedPerDirectory > 0
                                && stack[currentIndex].files.count
                                    >= options.maxFilesRetainedPerDirectory
                            if retainedFiles < options.maxRetainedFiles || atLocalCap {
                                if Self.insertRanked(
                                    file,
                                    into: &stack[currentIndex].files,
                                    limit: options.maxFilesRetainedPerDirectory
                                ) {
                                    retainedFiles += 1
                                }
                            }
                        }

                        largestFiles.consider(file)
                    }

                    reportProgress(path: frame.path)
                    emitPartial()
                }

                if cancelled {
                    break
                }

                reportProgress(path: frame.path)
                emitPartial()
                continue
            }

            // Process one child at a time so the parent stays directly below it
            // on the stack. Pushing all siblings at once would attach a closing
            // child to its previous sibling instead of its parent.
            if let child = stack[currentIndex].pending.popLast() {
                stack.append(child)
                continue
            }

            // The directory and all its children are complete: close it.
            let frame = stack.removeLast()
            if !frame.files.isEmpty {
                filesByDirectory[frame.path] = frame.files
            }
            let node = closeFrame(frame)
            if let parentIndex = stack.indices.last {
                attach(node, to: parentIndex)
            } else {
                let finalProgress = KBDiskScanProgress(
                    path: node.path,
                    files: scannedFiles,
                    folders: scannedFolders,
                    bytes: scannedBytes,
                    denied: deniedPaths.count,
                    elapsed: Date().timeIntervalSince(startedAt),
                    cloudSkippedItems: cloudSkippedItems,
                    cloudFrozen: cloudSummary.frozen
                )
                progress(finalProgress)
                return KBDiskScanSnapshot(
                    root: node,
                    largestFiles: largestFiles.items,
                    deniedPaths: deniedPaths,
                    options: options,
                    generatedAt: Date(),
                    duration: Date().timeIntervalSince(startedAt),
                    cancelled: cancelled,
                    error: scanError,
                    filesByDirectory: filesByDirectory,
                    truncation: currentTruncation(),
                    cloud: cloudSummary,
                    mounts: mountSummary
                )
            }
        }

        // Cancelled or stopped: close any open frames bottom-up.
        var rootNode: KBDiskNode?
        while let frame = stack.popLast() {
            if !frame.files.isEmpty {
                filesByDirectory[frame.path] = frame.files
            }
            let node = closeFrame(frame)
            if let parentIndex = stack.indices.last {
                attach(node, to: parentIndex)
            } else {
                rootNode = node
            }
        }

        let fallback = KBDiskNode(
            name: rootName,
            path: normalizedRoot,
            isDirectory: true,
            isPackage: false,
            isHidden: false,
            isMountPoint: false,
            accessDenied: true,
            isAggregate: false,
            allocatedBytes: 0,
            logicalBytes: 0,
            fileCount: 0,
            folderCount: 0,
            children: [],
            aggregatedChildren: 0,
            truncated: true
        )

        let finalNode = rootNode ?? fallback
        progress(KBDiskScanProgress(
            path: finalNode.path,
            files: scannedFiles,
            folders: scannedFolders,
            bytes: scannedBytes,
            denied: deniedPaths.count,
            elapsed: Date().timeIntervalSince(startedAt),
            cloudSkippedItems: cloudSkippedItems,
            cloudFrozen: cloudSummary.frozen
        ))

        return KBDiskScanSnapshot(
            root: finalNode,
            largestFiles: largestFiles.items,
            deniedPaths: deniedPaths,
            options: options,
            generatedAt: Date(),
            duration: Date().timeIntervalSince(startedAt),
            cancelled: cancelled,
            error: scanError,
            filesByDirectory: filesByDirectory,
            truncation: currentTruncation(),
            cloud: cloudSummary,
            mounts: mountSummary
        )
    }

    private static func join(_ parent: String, _ name: String) -> String {
        parent == "/" ? "/" + name : parent + "/" + name
    }

    private static func isPackageName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return packageSuffixes.contains { lower.hasSuffix($0) }
    }

    private static func errorText(_ code: Int32) -> String {
        String(cString: strerror(code))
    }
}
