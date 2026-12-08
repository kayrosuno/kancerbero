import Foundation

/// Victim selection for the bounded flow table. Foundation-only and generic
/// so the standalone tests can exercise it without NetworkExtension.
enum FlowEviction {
    /// Oldest record that is not protected. Returns nil when every record is
    /// protected, which also makes the caller fall back to not recording.
    static func oldestEvictable<Record>(
        in records: [UUID: Record],
        startedAt: (Record) -> Date,
        protecting protected: Set<UUID>
    ) -> UUID? {
        records.lazy
            .filter { !protected.contains($0.key) }
            .min { startedAt($0.value) < startedAt($1.value) }?
            .key
    }
}
