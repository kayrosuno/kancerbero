import Darwin
import Foundation

/// Standalone checks for DiskScanner's count-only traversal and truncation
/// reporting. Compile with the C bridge:
///
///     clang -c -I Sources/KancerberoC/include \
///       Sources/KancerberoC/kb_disk_scan.c -o "$TMPDIR/kb_disk_scan.o"
///     xcrun swiftc -parse-as-library \
///       -import-objc-header Sources/KancerberoCore/KancerberoCore-Bridging-Header.h \
///       -I Sources/KancerberoC/include \
///       Sources/KancerberoCore/Models/KBDiskModels.swift \
///       Sources/KancerberoCore/Models/KBDiskSpaceUsage.swift \
///       Sources/KancerberoCore/Collectors/DiskCloudPolicy.swift \
///       Sources/KancerberoCore/Collectors/DiskMountPolicy.swift \
///       Sources/KancerberoCore/Collectors/DiskScanner.swift \
///       Tests/KancerberoTests/DiskScannerTestSupport.swift \
///       Tests/KancerberoTests/DiskScannerTruncationTests.swift \
///       "$TMPDIR/kb_disk_scan.o" -o "$TMPDIR/kb-disk-scanner-tests"
///     "$TMPDIR/kb-disk-scanner-tests"
@main
enum DiskScannerTruncationTests {
    static func main() {
        testNodeLimitedScanCompletesTotals()
        testUnlimitedScanIsNotTruncated()
        testDepthLimitIsReported()
        testCloudRootsSkippedByDefault()
        testIncludeCloudStorageCountsCloudFiles()
        testCloudDatalessEntriesAreSkipped()
        testCloudBudgetFreezesExpansion()
        testCloudDirectoryTimeoutFreezesExpansion()
        testMountToggles()
        testPolicyClassification()
        print("DiskScannerTruncationTests: all checks passed")
    }

    private static func expect(_ condition: Bool, _ message: String) {
        guard condition else {
            print("FAIL: \(message)")
            exit(1)
        }
    }

    private static func makeTree(_ name: String) -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("kancerbero-disk-\(name)-\(UUID().uuidString)",
                                    isDirectory: true)
        try! FileManager.default.createDirectory(at: root,
                                                 withIntermediateDirectories: true)
        return root
    }

    private static func write(_ path: String, bytes: Int) {
        let url = URL(fileURLWithPath: path)
        try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try! Data(repeating: 0x41, count: bytes).write(to: url)
    }

    private static func directoryNodeCount(_ node: KBDiskNode) -> Int {
        1 + node.children.reduce(0) { $0 + directoryNodeCount($1) }
    }

    private static func buildKnownTree(_ root: URL) -> URL {
        let rootPath = root.path
        write("\(rootPath)/direct1.bin", bytes: 16)
        write("\(rootPath)/direct2.bin", bytes: 32)

        write("\(rootPath)/a/a1.bin", bytes: 64)
        write("\(rootPath)/a/aa/aa1.bin", bytes: 128)
        write("\(rootPath)/a/aa/large.bin", bytes: 2_000_000)
        write("\(rootPath)/a/ab/ab1.bin", bytes: 256)

        write("\(rootPath)/b/b1.bin", bytes: 512)
        write("\(rootPath)/b/ba/ba1.bin", bytes: 1_024)
        write("\(rootPath)/b/bb/bb1.bin", bytes: 2_048)

        write("\(rootPath)/c/c1.bin", bytes: 4_096)
        write("\(rootPath)/c/ca/ca1.bin", bytes: 8_192)
        write("\(rootPath)/c/cb/cb1.bin", bytes: 16_384)
        return root
    }

    private static func scan(_ root: URL, maxNodes: Int, maxDepth: Int = 64) -> KBDiskScanSnapshot {
        var options = KBDiskScanOptions()
        options.maxNodes = maxNodes
        options.maxDepth = maxDepth
        options.maxChildrenRetained = 1_000
        options.largestFilesLimit = 10
        return DiskScanner.scan(rootPath: root.path, options: options) { _ in }
    }

    private static func scan(_ root: URL,
                             options: KBDiskScanOptions,
                             cloudLister: DiskScanner.CloudLister? = nil,
                             mountClassifier: DiskScanner.MountClassifier? = nil)
        -> KBDiskScanSnapshot {
        DiskScanner.scan(rootPath: root.path,
                         options: options,
                         partial: { _ in },
                         progress: { _ in },
                         cloudLister: cloudLister,
                         mountClassifier: mountClassifier)
    }

    private static func cloudOptions() -> KBDiskScanOptions {
        var options = KBDiskScanOptions()
        options.maxChildrenRetained = 1_000
        options.largestFilesLimit = 10
        return options
    }

    private static func buildCloudTree(_ root: URL) {
        let path = root.path
        write("\(path)/local.bin", bytes: 16)
        write("\(path)/Library/Mobile Documents/cloud.bin", bytes: 4_096)
        write("\(path)/Library/CloudStorage/cloud2.bin", bytes: 2_048)
    }

    private static func testNodeLimitedScanCompletesTotals() {
        let root = buildKnownTree(makeTree("limited"))
        defer { try? FileManager.default.removeItem(at: root) }

        let snapshot = scan(root, maxNodes: 2)

        expect(snapshot.root.folderCount == 9, "count-only folder total is complete")
        expect(snapshot.root.fileCount == 12, "count-only file total is complete")
        expect(snapshot.root.directFileCount == 2, "count-only files are not direct root files")
        expect(directoryNodeCount(snapshot.root) <= 2, "visible tree respects maxNodes")
        expect(snapshot.truncation.treeTruncated, "tree is reported as truncated")
        expect(snapshot.truncation.reasons.contains(.nodeLimit), "node limit reason is reported")
        expect(snapshot.truncation.omittedSubtreeCount > 0, "omitted subtrees are counted")
        expect(snapshot.largestFiles.contains { $0.name == "large.bin" },
               "a deep file still reaches Largest files")
    }

    private static func testUnlimitedScanIsNotTruncated() {
        let root = buildKnownTree(makeTree("unlimited"))
        defer { try? FileManager.default.removeItem(at: root) }

        let snapshot = scan(root, maxNodes: 500_000)

        expect(!snapshot.truncation.treeTruncated, "small tree is not truncated")
        expect(snapshot.truncation.reasons.isEmpty, "small tree has no truncation reasons")
        expect(snapshot.root.folderCount == 9, "unlimited folder total")
        expect(snapshot.root.fileCount == 12, "unlimited file total")
        expect(snapshot.root.children.count == 3, "unlimited tree keeps every child")
        expect(directoryNodeCount(snapshot.root) == 10, "unlimited tree has every directory node")
    }

    private static func testDepthLimitIsReported() {
        let root = makeTree("depth")
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.path
        write("\(path)/direct.bin", bytes: 16)
        write("\(path)/a/a.bin", bytes: 32)
        write("\(path)/a/b/b.bin", bytes: 64)
        write("\(path)/a/b/c/c.bin", bytes: 128)

        let snapshot = scan(root, maxNodes: 500_000, maxDepth: 2)

        expect(snapshot.truncation.reasons.contains(.depthLimit),
               "depth limit reason is reported")
        expect(snapshot.root.fileCount == 2, "files below the depth limit are not counted")
        expect(snapshot.root.folderCount == 2, "folders below the depth limit are not counted")
        let bPath = "\(path)/a/b"
        expect(snapshot.root.node(at: bPath)?.truncated == true,
               "the depth-capped directory is marked truncated")
    }

    private static func testCloudRootsSkippedByDefault() {
        let root = makeTree("cloud-default")
        defer { try? FileManager.default.removeItem(at: root) }
        buildCloudTree(root)

        let snapshot = scan(root, options: cloudOptions())
        let mobile = "\(root.path)/Library/Mobile Documents"
        let cloudStorage = "\(root.path)/Library/CloudStorage"

        expect(snapshot.root.fileCount == 1, "cloud files are not counted by default")
        expect(snapshot.root.folderCount == 3, "cloud roots are counted as folders")
        expect(snapshot.cloud.skippedRootCount == 2, "both cloud roots are reported")
        expect(snapshot.truncation.reasons.contains(.cloudStorage), "cloud skip reason")
        expect(snapshot.root.node(at: mobile)?.skipReason == .cloudStorage,
               "skipped cloud root is visible")
        expect(snapshot.root.node(at: mobile)?.children.isEmpty == true,
               "skipped cloud root is not descended")
        expect(snapshot.root.node(at: cloudStorage)?.skipReason == .cloudStorage,
               "CloudStorage is skipped too")
    }

    private static func testIncludeCloudStorageCountsCloudFiles() {
        let root = makeTree("cloud-include")
        defer { try? FileManager.default.removeItem(at: root) }
        buildCloudTree(root)

        var options = cloudOptions()
        options.includeCloudStorage = true
        let snapshot = scan(root, options: options)

        expect(snapshot.root.fileCount == 3, "downloaded cloud files are counted")
        expect(snapshot.root.folderCount == 3, "cloud folders are traversed")
        expect(snapshot.cloud.skippedRootCount == 0, "no default cloud root skip")
        expect(!snapshot.truncation.reasons.contains(.cloudStorage),
               "no cloud-skip reason in include mode")
    }

    private static func testCloudDatalessEntriesAreSkipped() {
        let root = makeTree("cloud-dataless")
        defer { try? FileManager.default.removeItem(at: root) }
        buildCloudTree(root)

        var options = cloudOptions()
        options.includeCloudStorage = true
        let mobile = "\(root.path)/Library/Mobile Documents"
        let snapshot = scan(root, options: options) { path in
            guard path == mobile else { return .success([]) }
            return .success([
                DiskScanner.DiskEntry(
                    name: "placeholder.bin", flags: 0,
                    totalSize: 1_000_000, allocSize: 0,
                    stFlags: DiskCloudPolicy.datalessFlag),
                DiskScanner.DiskEntry(
                    name: "downloaded.bin", flags: 0,
                    totalSize: 32, allocSize: 32)
            ])
        }

        expect(snapshot.cloud.datalessFileCount == 1, "placeholder is reported")
        expect(snapshot.truncation.reasons.contains(.cloudPlaceholders),
               "placeholder reason is reported")
        expect(snapshot.root.fileCount == 2, "only local and downloaded files count")
        expect(!snapshot.largestFiles.contains { $0.name == "placeholder.bin" },
               "placeholders are not ranked")
    }

    private static func testCloudBudgetFreezesExpansion() {
        let root = makeTree("cloud-budget")
        defer { try? FileManager.default.removeItem(at: root) }
        buildCloudTree(root)

        var options = cloudOptions()
        options.includeCloudStorage = true
        options.cloudTimeBudget = 0
        let snapshot = scan(root, options: options)

        expect(snapshot.cloud.frozen, "cloud expansion freezes")
        expect(snapshot.cloud.budgetExhausted, "zero budget is reported")
        expect(snapshot.cloud.skippedDirectoryCount >= 2,
               "both cloud roots are unexpanded")
        expect(snapshot.truncation.reasons.contains(.cloudTimeout), "timeout reason")
        expect(snapshot.root.fileCount == 1, "local sibling still counted")
    }

    private static func testCloudDirectoryTimeoutFreezesExpansion() {
        let root = makeTree("cloud-timeout")
        defer { try? FileManager.default.removeItem(at: root) }
        buildCloudTree(root)

        var options = cloudOptions()
        options.includeCloudStorage = true
        options.cloudDirectoryTimeout = 0.05
        options.cloudTimeBudget = 10
        let mobile = "\(root.path)/Library/Mobile Documents"
        let snapshot = scan(root, options: options) { path in
            if path == mobile {
                Thread.sleep(forTimeInterval: 0.5)
            }
            return .success([])
        }
        Thread.sleep(forTimeInterval: 0.6)

        expect(snapshot.cloud.frozen, "timeout freezes cloud expansion")
        expect(snapshot.cloud.timedOutDirectoryCount == 1,
               "one directory actually timed out")
        expect(snapshot.truncation.reasons.contains(.cloudTimeout), "timeout reason")
        expect(snapshot.root.fileCount == 1, "rest of the scan continues")
    }

    private static func testMountToggles() {
        let root = makeTree("mount-toggles")
        defer { try? FileManager.default.removeItem(at: root) }
        let rootPath = root.path

        var options = cloudOptions()
        options.cloudRootPaths = [rootPath]
        let lister: DiskScanner.CloudLister = { path in
            switch path {
            case rootPath:
                return .success([
                    DiskScanner.DiskEntry(name: "local.bin", flags: 0,
                                          totalSize: 16, allocSize: 16),
                    DiskScanner.DiskEntry(name: "nas", flags: 5,
                                          mountStatus: 1,
                                          totalSize: 0, allocSize: 0),
                    DiskScanner.DiskEntry(name: "usb", flags: 5,
                                          mountStatus: 1,
                                          totalSize: 0, allocSize: 0)
                ])
            case rootPath + "/nas":
                return .success([
                    DiskScanner.DiskEntry(name: "inside-nas.bin", flags: 0,
                                          totalSize: 32, allocSize: 32)
                ])
            case rootPath + "/usb":
                return .success([
                    DiskScanner.DiskEntry(name: "inside-usb.bin", flags: 0,
                                          totalSize: 32, allocSize: 32)
                ])
            default:
                return .success([])
            }
        }
        let classifier: DiskScanner.MountClassifier = { path in
            if path == rootPath + "/nas" { return .network }
            if path == rootPath + "/usb" { return .external }
            return nil
        }

        let off = scan(root, options: options,
                       cloudLister: lister, mountClassifier: classifier)
        expect(off.root.fileCount == 1, "NAS and USB are skipped by default")
        expect(off.mounts.skippedNetworkCount == 1, "NAS skip is reported")
        expect(off.mounts.skippedExternalCount == 1, "USB skip is reported")
        expect(off.truncation.reasons.contains(.networkMounts), "NAS reason")
        expect(off.truncation.reasons.contains(.externalMounts), "USB reason")
        expect(off.root.node(at: rootPath + "/nas")?.skipReason == .networkMount,
               "NAS leaf carries its reason")

        options.includeNetworkMounts = true
        let nas = scan(root, options: options,
                       cloudLister: lister, mountClassifier: classifier)
        expect(nas.root.fileCount == 2, "NAS is traversed when enabled")
        expect(nas.mounts.skippedNetworkCount == 0, "no NAS skip when enabled")
        expect(nas.mounts.skippedExternalCount == 1, "USB remains skipped")

        options.includeExternalMounts = true
        let both = scan(root, options: options,
                        cloudLister: lister, mountClassifier: classifier)
        expect(both.root.fileCount == 3, "USB is traversed when enabled too")
        expect(both.mounts.skippedExternalCount == 0, "no USB skip when enabled")
    }

    private static func testPolicyClassification() {
        expect(DiskCloudPolicy.isCloudRoot("/Users/a/Library/Mobile Documents"),
               "Mobile Documents is a cloud root")
        expect(DiskCloudPolicy.isCloudRoot("/Users/a/Library/CloudStorage"),
               "CloudStorage is a cloud root")
        expect(DiskCloudPolicy.isInCloud(
            "/System/Volumes/Data/Users/a/Library/Mobile Documents/x"),
               "the Data alias is recognized")
        expect(DiskCloudPolicy.isDataless(stFlags: 0x4000_0000),
               "SF_DATALESS is detected")
        expect(!DiskCloudPolicy.isDataless(stFlags: 0), "normal flags are not dataless")

        expect(DiskMountPolicy.category(path: "/Volumes/NAS",
                                        fileSystemType: "smbfs",
                                        flags: 0) == .network,
               "smbfs is a NAS mount")
        let removable = UInt32(MNT_LOCAL) | UInt32(MNT_REMOVABLE)
        expect(DiskMountPolicy.category(path: "/Volumes/USB",
                                        fileSystemType: "exfat",
                                        flags: removable) == .external,
               "removable /Volumes is USB")
        expect(DiskMountPolicy.category(path: "/System/Volumes/Data",
                                        fileSystemType: "apfs",
                                        flags: UInt32(MNT_LOCAL)) == .system,
               "system volumes are system")
        expect(DiskMountPolicy.category(path: "/Users/a",
                                        fileSystemType: "apfs",
                                        flags: UInt32(MNT_LOCAL)) == .other,
               "ordinary directories are other")
    }
}
