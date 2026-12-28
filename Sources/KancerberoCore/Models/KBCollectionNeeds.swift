import Foundation

/// What the caller needs from a collection tick.
///
/// The expensive per-tick work (per-process GPU registry traversal, power
/// assertions, socket inventory) is skipped when the UI that shows it is not
/// visible. The daemon receives the same set in its subscription, so an app
/// that is showing the CPU tab does not make the root helper pay for the
/// socket scan either.
public struct KBCollectionNeeds: OptionSet, Hashable, Sendable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    /// Per-process GPU time from the IOAccelerator registry (CPU table).
    public static let processGPU = KBCollectionNeeds(rawValue: 1 << 0)
    /// Power assertions: which PIDs prevent sleep (Energy table).
    public static let powerAssertions = KBCollectionNeeds(rawValue: 1 << 1)
    /// Socket inventory scan (Networking table).
    public static let socketInventory = KBCollectionNeeds(rawValue: 1 << 2)

    public static let all: KBCollectionNeeds = [.processGPU, .powerAssertions,
                                                .socketInventory]
}

extension KBCollectionNeeds: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(rawValue: try container.decode(UInt8.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
