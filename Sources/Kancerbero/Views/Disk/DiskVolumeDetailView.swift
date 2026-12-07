import SwiftUI
import KancerberoCore

struct DiskVolumeDetailView: View {
    let item: KBDiskItem
    let inventory: KBDiskInventorySnapshot?
    var onSelectItem: ((String) -> Void)? = nil
    var isMaximized = false
    var onToggleMaximize: (() -> Void)? = nil
    let onAnalyze: (String) -> Void
    let onClose: () -> Void

    @Environment(\.byteUnitSystem) private var byteUnitSystem
    @State private var freeSelectionContainerID: String?
    @State private var hidesDetailSelection = false
    @State private var headerBlockHeight: CGFloat = 39

    private var usage: KBDiskSpaceUsage { item.spaceUsage }

    /// A container with no mounted volume reports used/free as 0 in the
    /// inventory; treat it as unknown in the stats.
    private var containerSpaceUnknown: Bool {
        item.kind == .apfsContainer && !usage.isKnown
    }

    private var usedText: String {
        containerSpaceUnknown
            ? "—"
            : (usage.usedBytes.map { KBFormat.bytes($0, units: byteUnitSystem) } ?? "—")
    }

    private var freeText: String {
        if containerSpaceUnknown { return "—" }
        if item.kind == .apfsVolume || item.kind == .snapshot {
            return item.freeBytes.map {
                KBFormat.bytes($0, units: byteUnitSystem)
            } ?? "—"
        }
        return usage.freeBytes.map {
            KBFormat.bytes($0, units: byteUnitSystem)
        } ?? "—"
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                content(viewportHeight: proxy.size.height)
            }
            .background {
                RoundedRectangle(cornerRadius: KBTheme.cardRadius,
                                 style: .continuous)
                    .fill(.regularMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: KBTheme.cardRadius,
                                         style: .continuous)
                            .fill(LinearGradient(
                                colors: [diskTint.opacity(0.07),
                                         softTeal.opacity(0.035),
                                         .clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing))
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: KBTheme.cardRadius,
                                 style: .continuous)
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
        }
    }

    private func content(viewportHeight: CGFloat) -> some View {
        let chartHeight = max(
            0,
            viewportHeight - 28 - headerBlockHeight - 14 - 6)
        return VStack(alignment: .leading, spacing: 14) {
            header
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: DetailHeaderBlockHeightKey.self,
                            value: proxy.size.height)
                    }
                }
            if let inventory {
                VolumeHierarchyChart(
                    item: item,
                    inventory: inventory,
                    isMaximized: isMaximized,
                    onSelectItem: onSelectItem,
                    onAnalyze: onAnalyze,
                    stats: heroStats,
                    usageFraction: item.volumeUsedFraction,
                    availableHeight: chartHeight,
                    selectedFreeContainerID: $freeSelectionContainerID,
                    detailSelectionHidden: $hidesDetailSelection)
            }
        }
        .padding(14)
        .onPreferenceChange(DetailHeaderBlockHeightKey.self) {
            headerBlockHeight = $0
        }
        .contentShape(Rectangle())
        .onTapGesture {
            // Clicking outside the treemap and the bar removes the detail's
            // selection highlight; the panel and its data stay visible.
            hidesDetailSelection = true
            freeSelectionContainerID = nil
        }
        .contextMenu {
            DiskItemContextMenu(item: item, onAnalyze: onAnalyze)
        }
    }

    private var diskTint: Color { AppSection.disk.tint }

    private var softTeal: Color {
        Color(.sRGB, red: 0.200, green: 0.702, blue: 0.620, opacity: 1)
    }

    /// Control strip only; the disk name and the informational chips live in
    /// the shared header above both Volumes cards.
    private var header: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)

            if let onToggleMaximize {
                DiskExpandButton(isMaximized: isMaximized,
                                 subject: "Details panel") {
                    onToggleMaximize()
                }
            }

            Button {
                onClose()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Close inspector")
            .accessibilityLabel("Close inspector")
        }
    }

    private var capacityTitle: LocalizedStringKey {
        switch item.kind {
        case .physicalDisk: return "Disk capacity"
        case .partition: return "Partition capacity"
        case .apfsContainer: return "Container capacity"
        case .apfsVolume, .snapshot: return "Container capacity"
        }
    }

    private var heroStats: [VolumeHierarchyStat] {
        [
            VolumeHierarchyStat(
                id: "capacity",
                title: capacityTitle,
                value: KBFormat.bytes(item.sizeBytes, units: byteUnitSystem),
                subtitle: capacitySubtitle),
            VolumeHierarchyStat(
                id: "free",
                title: item.kind == .apfsVolume || item.kind == .snapshot
                    ? "Free (container)" : "Free",
                value: freeText),
            VolumeHierarchyStat(
                id: "used",
                title: "Used",
                value: usedText)
        ]
    }

    /// Capacity context shown as the subtitle of the Capacity stat: who the
    /// space is shared with, plus the partial-usage caveat when it applies.
    private var capacityNotes: [String] {
        var notes: [String] = []
        switch item.kind {
        case .apfsContainer:
            let volumes = containerVolumes
            if volumes.isEmpty {
                notes.append(String(localized: "No volumes in this container.", comment: "Disk volume detail note"))
            } else {
                notes.append(String(localized: "Shared with \(volumes.count) volumes", comment: "Disk volume detail note"))
            }
        case .apfsVolume, .snapshot:
            if let container = inventory?.apfsContainer(enclosing: item) {
                let others = siblingVolumes(of: container)
                if others.isEmpty {
                    notes.append(String(localized: "Shared with \(container.deviceIdentifier)", comment: "Disk volume detail note"))
                } else {
                    notes.append(String(localized: "Shared with \(container.deviceIdentifier) and \(others.count) other volumes", comment: "Disk volume detail note"))
                }
            }
        case .physicalDisk, .partition:
            break
        }
        if usage.isPartial && !containerSpaceUnknown {
            notes.append(String(localized: "Usage is partial: some volumes are not mounted.", comment: "Disk volume detail note"))
        }
        return notes
    }

    private var capacitySubtitle: String? {
        let notes = capacityNotes
        return notes.isEmpty ? nil : notes.joined(separator: "\n")
    }

    private var containerVolumes: [KBDiskItem] {
        item.children
            .filter { $0.kind == .apfsVolume }
            .sorted { ($0.usedBytes ?? 0) > ($1.usedBytes ?? 0) }
    }

    private func siblingVolumes(of container: KBDiskItem) -> [KBDiskItem] {
        container.children
            .filter {
                $0.kind == .apfsVolume
                    && $0.deviceIdentifier != item.deviceIdentifier
            }
            .sorted { ($0.usedBytes ?? 0) > ($1.usedBytes ?? 0) }
    }
}

private struct DetailHeaderBlockHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
