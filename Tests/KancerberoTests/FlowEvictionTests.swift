import Foundation

/// Standalone checks for the flow-table eviction policy. There is no test
/// target in the Xcode project, so compile this file with FlowEviction.swift:
///
///     xcrun swiftc -parse-as-library \
///       Sources/KancerberoFilter/FlowEviction.swift \
///       Tests/KancerberoTests/FlowEvictionTests.swift \
///       -o "$TMPDIR/kancerbero-flow-eviction-tests"
///     "$TMPDIR/kancerbero-flow-eviction-tests"
@main
enum FlowEvictionTests {
    static func main() {
        struct TestRecord {
            let startedAt: Date
        }

        func record(_ seconds: TimeInterval) -> TestRecord {
            TestRecord(startedAt: Date(timeIntervalSince1970: seconds))
        }

        func expect(_ condition: Bool, _ message: String) {
            guard condition else {
                print("FAIL: \(message)")
                exit(1)
            }
        }

        let empty: [UUID: TestRecord] = [:]
        let old = UUID(), middle = UUID(), newest = UUID()
        let flows: [UUID: TestRecord] = [
            old: record(1_000),
            middle: record(1_001),
            newest: record(1_002)
        ]

        expect(FlowEviction.oldestEvictable(in: empty,
                                            startedAt: { $0.startedAt },
                                            protecting: []) == nil,
               "empty table has no victim")

        expect(FlowEviction.oldestEvictable(in: flows,
                                            startedAt: { $0.startedAt },
                                            protecting: []) == old,
               "oldest flow is evicted first")

        expect(FlowEviction.oldestEvictable(in: flows,
                                            startedAt: { $0.startedAt },
                                            protecting: [old]) == middle,
               "paused oldest flow is skipped")

        expect(FlowEviction.oldestEvictable(in: flows,
                                            startedAt: { $0.startedAt },
                                            protecting: [old, middle, newest]) == nil,
               "all protected flows means no victim")

        expect(FlowEviction.oldestEvictable(in: flows,
                                            startedAt: { $0.startedAt },
                                            protecting: [UUID()]) == old,
               "unknown protected IDs do not affect selection")

        print("FlowEvictionTests: all checks passed")
    }
}
