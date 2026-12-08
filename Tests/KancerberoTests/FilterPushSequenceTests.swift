import Foundation

/// Standalone checks for the filter push sequence tracker. Compile alongside
/// FilterPushSequence.swift:
///
///     xcrun swiftc -parse-as-library \
///       Sources/KancerberoFilterContract/FilterPushSequence.swift \
///       Tests/KancerberoTests/FilterPushSequenceTests.swift \
///       -o "$TMPDIR/kancerbero-push-sequence-tests"
///     "$TMPDIR/kancerbero-push-sequence-tests"
@main
enum FilterPushSequenceTests {
    static func main() {
        func expect(_ condition: Bool, _ message: String) {
            guard condition else {
                print("FAIL: \(message)")
                exit(1)
            }
        }

        var tracker = FilterPushSequenceTracker()

        expect(!tracker.observe(nil), "nil sequence disables tracking")
        expect(tracker.last == nil, "nil sequence does not set a baseline")

        expect(!tracker.observe(1), "first sequence is the baseline")
        expect(tracker.last == 1, "baseline is stored")
        expect(!tracker.observe(2), "consecutive sequence is contiguous")
        expect(tracker.last == 2, "baseline advances")

        expect(tracker.observe(4), "a skipped sequence is a gap")
        expect(tracker.last == 4, "baseline advances after a gap")
        expect(!tracker.observe(5), "push after a gap is contiguous")

        tracker.reset()
        expect(tracker.last == nil, "reset clears the baseline")
        expect(!tracker.observe(7), "first value after reset is a baseline")

        tracker.reset(to: 10)
        expect(tracker.last == 10, "reset seeds an explicit baseline")
        expect(!tracker.observe(11), "explicit baseline is contiguous")

        expect(tracker.observe(3), "a lower value means the extension restarted")
        expect(tracker.last == 3, "restart baseline is adopted")

        tracker.reset(to: nil)
        expect(!tracker.observe(1), "nil reset disables tracking again")

        print("FilterPushSequenceTests: all checks passed")
    }
}
