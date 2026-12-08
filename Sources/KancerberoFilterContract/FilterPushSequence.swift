import Foundation

/// App-side checker for the extension's monotonic push counter. The counter is
/// optional on the wire so an app can talk to an older staged extension.
public struct FilterPushSequenceTracker: Sendable, Equatable {
    public private(set) var last: UInt64?

    public init(last: UInt64? = nil) {
        self.last = last
    }

    /// Returns true when `sequence` skips a value. nil disables tracking; the
    /// first non-nil value is the baseline. A lower value is also a gap: it
    /// means the extension restarted its counter.
    @discardableResult
    public mutating func observe(_ sequence: UInt64?) -> Bool {
        guard let sequence else { return false }
        defer { last = sequence }
        guard let previous = last else { return false }
        return sequence != previous &+ 1
    }

    public mutating func reset(to sequence: UInt64? = nil) {
        last = sequence
    }
}
