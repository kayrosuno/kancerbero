import SwiftUI
import KancerberoCore

/// Shared header above the Volumes tree: the active disk's capacity, usage
/// and component counts as a discreet single line of text.
struct DiskVolumesHeader: View {
    let disk: KBDiskItem
    let capacityText: String
    let usedText: String
    let freeText: String

    private var counts: [DiskComponentCount] {
        DiskComponentCount.counts(for: disk)
    }

    private var segments: [String] {
        var result: [String] = [
            String(localized: "Capacity \(capacityText)", comment: "Disk header summary"),
            String(localized: "Used \(usedText)", comment: "Disk header summary"),
            String(localized: "Free \(freeText)", comment: "Disk header summary")
        ]
        for count in counts {
            result.append("\(count.value) \(count.label)")
        }
        return result
    }

    private var summary: String {
        segments.joined(separator: " · ")
    }

    var body: some View {
        Text(verbatim: summary)
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .lineLimit(1)
            .truncationMode(.tail)
            .help(segments.joined(separator: "\n"))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(segments.joined(separator: ", "))
    }
}

/// Partitions, containers and volumes under the disk shown in the header.
private struct DiskComponentCount: Identifiable {
    let id: String
    let value: Int
    let label: String

    static func counts(for disk: KBDiskItem) -> [DiskComponentCount] {
        guard disk.kind == .physicalDisk
            || disk.kind == .partition
            || disk.kind == .apfsContainer else {
            return []
        }

        var partitions = 0
        var containers = 0
        var volumes = 0

        if disk.kind == .apfsContainer {
            // Direct volumes are what the container's chart and shared-space
            // note enumerate; nested volume groups are not separate entries.
            volumes = disk.children.filter { $0.kind == .apfsVolume }.count
        } else {
            func visit(_ node: KBDiskItem) {
                switch node.kind {
                case .partition: partitions += 1
                case .apfsContainer: containers += 1
                case .apfsVolume: volumes += 1
                default: break
                }
                for child in node.children { visit(child) }
            }
            for child in disk.children { visit(child) }
        }

        var result: [DiskComponentCount] = []
        if partitions > 0 {
            result.append(DiskComponentCount(
                id: "partitions", value: partitions,
                label: partitions == 1 ? "partition" : "partitions"))
        }
        if containers > 0 {
            result.append(DiskComponentCount(
                id: "containers", value: containers,
                label: containers == 1 ? "container" : "containers"))
        }
        if volumes > 0 {
            result.append(DiskComponentCount(
                id: "volumes", value: volumes,
                label: volumes == 1 ? "volume" : "volumes"))
        }
        return result
    }
}
