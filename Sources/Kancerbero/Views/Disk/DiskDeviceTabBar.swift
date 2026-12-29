import AppKit
import SwiftUI
import KancerberoCore

/// Compact scrollable, sortable table of physical disks shown above the
/// Volumes panels. Selecting a row switches the tree and detail panels.
struct DiskDeviceTable: View {
    let disks: [KBDiskItem]
    @Binding var selection: String?

    @Environment(UIState.self) private var ui
    @Environment(\.byteUnitSystem) private var byteUnitSystem
    @State private var sortOrder = [KeyPathComparator(\Row.number)]

    private struct Row: Identifiable {
        let number: Int
        let disk: KBDiskItem
        var id: String { disk.deviceIdentifier }

        var numberSortValue: Int { number }
        var nameSortValue: String { disk.name.lowercased() }
        var idSortValue: String { disk.deviceIdentifier.lowercased() }
        var connectionSortValue: String { disk.volumesConnectionLabel.lowercased() }
        var partitionMapLabel: String {
            guard disk.kind == .physicalDisk,
                  let raw = disk.content, !raw.isEmpty else { return "—" }
            let lowered = raw.lowercased()
            if lowered.contains("guid") {
                return String(localized: "GUID", comment: "Partition map")
            }
            if lowered.contains("fdisk") || lowered.contains("mbr") {
                return String(localized: "MBR", comment: "Partition map")
            }
            if lowered.contains("apple_partition") {
                return String(localized: "Apple", comment: "Partition map")
            }
            return raw.replacingOccurrences(of: "_", with: " ")
        }
        var partitionMapSortValue: String { partitionMapLabel.lowercased() }
        var capacityBytes: UInt64? {
            if disk.sizeBytes > 0 { return disk.sizeBytes }
            let used = usedBytes ?? 0
            let free = freeBytes ?? 0
            return used + free > 0 ? used + free : nil
        }
        var usedBytes: UInt64? { disk.spaceUsage.usedBytes }
        var freeBytes: UInt64? { disk.spaceUsage.freeBytes }
        var capacitySortValue: UInt64 { capacityBytes ?? 0 }
        var usedSortValue: UInt64 { usedBytes ?? 0 }
        var freeSortValue: UInt64 { freeBytes ?? 0 }

        func matches(_ loweredQuery: String) -> Bool {
            nameSortValue.localizedCaseInsensitiveContains(loweredQuery)
                || idSortValue.localizedCaseInsensitiveContains(loweredQuery)
                || connectionSortValue.localizedCaseInsensitiveContains(loweredQuery)
                || partitionMapSortValue.localizedCaseInsensitiveContains(loweredQuery)
        }
    }

    private var diskTint: Color { AppSection.disk.tint }

    private var softTeal: Color {
        Color(.sRGB, red: 0.200, green: 0.702, blue: 0.620, opacity: 1)
    }

    private var search: Binding<String> {
        Binding(
            get: { ui.disk.volumesDiskSearch },
            set: { ui.disk.volumesDiskSearch = $0 }
        )
    }

    private var query: String {
        ui.disk.volumesDiskSearch
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private var rows: [Row] {
        let base = disks.enumerated().map {
            Row(number: $0.offset + 1, disk: $0.element)
        }
        let filtered = query.isEmpty
            ? base
            : base.filter { $0.matches(query) }
        return filtered.sorted(using: sortOrder)
    }

    private func mountedVolumeCount(in disk: KBDiskItem) -> Int {
        var count = disk.mountPoint?.isEmpty == false ? 1 : 0
        func visit(_ item: KBDiskItem) {
            for child in item.children {
                if child.mountPoint?.isEmpty == false { count += 1 }
                visit(child)
            }
        }
        visit(disk)
        return count
    }

    /// Mounted physical volumes under the rows currently shown by the filter.
    private var mountedCounts: (visible: Int, total: Int) {
        var visible = 0
        var total = 0
        for (index, disk) in disks.enumerated() {
            let count = mountedVolumeCount(in: disk)
            total += count
            if query.isEmpty
                || Row(number: index + 1, disk: disk).matches(query) {
                visible += count
            }
        }
        return (visible, total)
    }

    private var diskCountText: String {
        let visible = rows.count
        let total = disks.count
        if query.isEmpty || visible == total {
            return String(localized: "\(visible) disks", comment: "Disk table count")
        }
        return String(localized: "\(visible) of \(total) disks", comment: "Disk table count")
    }

    private var mountedCountText: String {
        let counts = mountedCounts
        if query.isEmpty || counts.visible == counts.total {
            return String(localized: "\(counts.visible) mounted volumes", comment: "Mounted physical volumes count")
        }
        return String(localized: "\(counts.visible) of \(counts.total) mounted volumes", comment: "Mounted physical volumes count")
    }

    private var summaryText: String {
        String(localized: "\(diskCountText) and \(mountedCountText)",
               comment: "Disk and mounted volume table summary")
    }

    private var filesystemsNote: String {
        String(localized: "Volumes counts mounted volumes in the disk inventory; the Filesystems tab also lists network, virtual and synthetic mounts.",
               comment: "Explanation for volume count difference")
    }

    var body: some View {
        VStack(spacing: 8) {
            header
            table
        }
        .padding(6)
        .background {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .fill(.regularMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                        .fill(LinearGradient(
                            colors: [diskTint.opacity(0.07),
                                     softTeal.opacity(0.035),
                                     .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing))
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [diskTint.opacity(0.26),
                                 softTeal.opacity(0.18),
                                 Color.white.opacity(0.05)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing),
                    lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.06), radius: 10, y: 4)
        .accessibilityLabel("Physical disks")
    }

    private var header: some View {
        HStack(spacing: 10) {
            TextField("Filter disks", text: search)
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
            Text(summaryText)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .help(filesystemsNote)
            Spacer(minLength: 8)
        }
    }

    private var table: some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("#", value: \.numberSortValue) { row in
                Text("\(row.number)")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
            }
            .width(min: 24, ideal: 28, max: 34)

            TableColumn("Disk", value: \.nameSortValue) { row in
                Text(row.disk.name.isEmpty ? row.disk.deviceIdentifier : row.disk.name)
                    .lineLimit(1)
                    .help(row.disk.name)
            }
            .width(min: 100, ideal: 160)

            TableColumn("ID", value: \.idSortValue) { row in
                Text(row.disk.deviceIdentifier)
                    .font(.system(size: 11, design: .monospaced))
            }
            .width(min: 62, ideal: 76)

            TableColumn("Connection", value: \.connectionSortValue) { row in
                Text(row.disk.volumesConnectionLabel)
                    .foregroundStyle(.secondary)
            }
            .width(min: 62, ideal: 74)

            TableColumn("Partition Map", value: \.partitionMapSortValue) { row in
                Text(row.partitionMapLabel)
                    .foregroundStyle(.secondary)
                    .help(row.disk.content ?? row.partitionMapLabel)
            }
            .width(min: 74, ideal: 88)

            TableColumn("Capacity", value: \.capacitySortValue) { row in
                Text(row.capacityBytes.map {
                    KBFormat.bytes($0, units: byteUnitSystem)
                } ?? "—")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
            .width(min: 64, ideal: 74)

            TableColumn("Used", value: \.usedSortValue) { row in
                Text(row.usedBytes.map {
                    KBFormat.bytes($0, units: byteUnitSystem)
                } ?? "—")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
            .width(min: 64, ideal: 74)

            TableColumn("Free", value: \.freeSortValue) { row in
                Text(row.freeBytes.map {
                    KBFormat.bytes($0, units: byteUnitSystem)
                } ?? "—")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
            .width(min: 64, ideal: 74)
        }
        .tableStyle(.inset)
        .contextMenu(forSelectionType: Row.ID.self) { ids in
            if ids.count == 1, let id = ids.first,
               let row = rows.first(where: { $0.id == id }) {
                DiskDeviceContextMenu(disk: row.disk)
            }
        }
    }
}

/// Context menu for the physical-disks table: Eject, Copy ID and Get Info.
private struct DiskDeviceContextMenu: View {
    let disk: KBDiskItem

    @Environment(DiskModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    private var target: KBDiskOperationTarget {
        .disk(disk.id, identity: .init(disk))
    }

    private var displayName: String {
        disk.name.isEmpty ? disk.deviceIdentifier : disk.name
    }

    var body: some View {
        Button("Eject") {
            Task { await model.perform(.eject, on: target, name: displayName) }
        }
        .disabled(!model.canPerform(.eject, on: target))

        Button("Copy ID") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(disk.deviceIdentifier,
                                           forType: .string)
        }

        Button("Get Info") {
            openWindow(id: DiskItemInfoWindow.id,
                       value: disk.deviceIdentifier)
        }
    }
}
