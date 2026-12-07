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
        String(localized: "\(failures.count) items could not be removed", comment: "Trash failure title")
    }

    var summary: String {
        String(localized: "\(movedCount) moved to the Trash · \(failures.count) failed", comment: "Trash report summary")
    }

    /// Full copyable report: header, summary, every failure in result order and
    /// the Full Disk Access guidance when applicable.
    var text: String {
        var lines: [String] = [
            String(localized: "Kancerbero · Removal report", comment: "Trash report header"),
            createdAt.formatted(date: .abbreviated, time: .standard),
            summary,
            ""
        ]
        for (index, failure) in failures.enumerated() {
            lines.append("\(index + 1). \(failure.path)")
            let message = (failure.message?.isEmpty == false ? failure.message : nil)
                ?? String(localized: "Unknown error", comment: "Trash report error")
            lines.append(String(localized: "   Error: \(message)", comment: "Trash report line"))
            lines.append(String(localized: "   Code: \(failure.code ?? "—")", comment: "Trash report line"))
            lines.append("")
        }
        if let fullDiskAccessGuidance {
            lines.append(fullDiskAccessGuidance)
        }
        return lines.joined(separator: "\n")
    }
}
