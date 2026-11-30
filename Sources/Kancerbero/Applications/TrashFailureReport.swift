import Foundation
import KancerberoCore

/// Human-readable report for a removal operation with failed items. It lists
/// every failure with its path, message and code, and includes the Full Disk
/// Access guidance when the failures were caused by protected app data.
struct TrashFailureReport: Identifiable {
    let id = UUID()
    let movedCount: Int
    let failures: [KBTrashResult]
    let fullDiskAccessGuidance: String?
    let createdAt: Date

    init(results: [KBTrashResult],
         fullDiskAccessGuidance: String? = nil,
         createdAt: Date = .now) {
        self.movedCount = results.lazy.filter { $0.ok }.count
        self.failures = results.filter { !$0.ok }
        self.fullDiskAccessGuidance = fullDiskAccessGuidance
        self.createdAt = createdAt
    }

    var title: String {
        failures.count == 1
            ? "1 item could not be removed"
            : "\(failures.count) items could not be removed"
    }

    var summary: String {
        "\(movedCount) moved to the Trash · \(failures.count) failed"
    }

    /// Full copyable report: header, summary, every failure in result order and
    /// the Full Disk Access guidance when applicable.
    var text: String {
        var lines: [String] = [
            "Kancerbero · Removal report",
            createdAt.formatted(date: .abbreviated, time: .standard),
            summary,
            ""
        ]
        for (index, failure) in failures.enumerated() {
            lines.append("\(index + 1). \(failure.path)")
            let message = (failure.message?.isEmpty == false ? failure.message : nil)
                ?? "Unknown error"
            lines.append("   Error: \(message)")
            lines.append("   Code: \(failure.code ?? "—")")
            lines.append("")
        }
        if let fullDiskAccessGuidance {
            lines.append(fullDiskAccessGuidance)
        }
        return lines.joined(separator: "\n")
    }
}
