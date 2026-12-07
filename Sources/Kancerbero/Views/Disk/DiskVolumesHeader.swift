import SwiftUI
import KancerberoCore

/// Shared header above the Volumes tree and detail cards: the disk name and
/// every informational chip, shown once instead of in both cards.
struct DiskVolumesHeader: View {
    let disk: KBDiskItem
    let capacityText: String
    let usedText: String
    let freeText: String

    private var displayName: String {
        disk.name.isEmpty ? disk.deviceIdentifier : disk.name
    }

    private var mediaLabel: String {
        "\(disk.deviceIdentifier) · \(disk.volumesMediaLabel)"
    }

    private var counts: [DiskComponentCount] {
        DiskComponentCount.counts(for: disk)
    }

    private var tint: Color { AppSection.disk.tint }

    var body: some View {
        HStack(spacing: 8) {
            Text(displayName)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .truncationMode(.middle)
            Text("— \(mediaLabel)")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            chips
                .layoutPriority(1)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            LinearGradient(colors: [tint.opacity(0.16),
                                    tint.opacity(0.06),
                                    .clear],
                           startPoint: .leading, endPoint: .trailing)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(tint.opacity(0.30))
                .frame(height: 1)
        }
        .accessibilityElement(children: .combine)
    }

    private var chips: some View {
        HStack(spacing: 6) {
            DiskHeaderChip(icon: "internaldrive", label: String(localized: "Capacity", comment: "Disk header chip"),
                           value: capacityText,
                           tint: DiskHeaderChip.capacityTint,
                           emphasized: true, help: String(localized: "Disk capacity", comment: "Disk header chip help"))
            DiskHeaderChip(icon: "chart.bar.fill", label: String(localized: "Used", comment: "Disk header chip"),
                           value: usedText, tint: Self.usedTint,
                           help: String(localized: "Used space", comment: "Disk header chip help"))
            DiskHeaderChip(icon: "circle.dashed", label: String(localized: "Free", comment: "Disk header chip"),
                           value: freeText, tint: Self.freeTint,
                           help: String(localized: "Free space", comment: "Disk header chip help"))
            if !counts.isEmpty {
                HStack(spacing: 6) {
                    ForEach(counts) { count in
                        DiskHeaderChip(icon: count.icon,
                                       label: count.label.capitalized,
                                       value: "\(count.value)",
                                       tint: count.tint,
                                       help: "\(count.value) \(count.label)")
                    }
                }
                .padding(.leading, 4)
            }
        }
        .fixedSize()
    }

    private static let usedTint = Color(.sRGB, red: 0.94, green: 0.56,
                                        blue: 0.18, opacity: 1)
    private static let freeTint = Color(.sRGB, red: 0.20, green: 0.70,
                                        blue: 0.62, opacity: 1)
}

/// Partitions, containers and volumes under the disk shown in the header.
private struct DiskComponentCount: Identifiable {
    let id: String
    let value: Int
    let label: String
    let icon: String
    let tint: Color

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
                label: partitions == 1 ? "partition" : "partitions",
                icon: "square.split.2x1",
                tint: Color(red: 0.55, green: 0.45, blue: 0.92)))
        }
        if containers > 0 {
            result.append(DiskComponentCount(
                id: "containers", value: containers,
                label: containers == 1 ? "container" : "containers",
                icon: "square.stack.3d.up",
                tint: Color(red: 0.16, green: 0.62, blue: 0.94)))
        }
        if volumes > 0 {
            result.append(DiskComponentCount(
                id: "volumes", value: volumes,
                label: volumes == 1 ? "volume" : "volumes",
                icon: "externaldrive.fill",
                tint: Color(red: 0.20, green: 0.70, blue: 0.62)))
        }
        return result
    }
}
