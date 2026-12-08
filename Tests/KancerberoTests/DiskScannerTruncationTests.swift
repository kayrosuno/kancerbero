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
}
