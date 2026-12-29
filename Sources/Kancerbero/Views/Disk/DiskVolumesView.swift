import AppKit
import SwiftUI
import KancerberoCore

struct DiskVolumesView: View {
    @Environment(DiskModel.self) private var disk
    @Environment(UIState.self) private var ui
    @Environment(\.byteUnitSystem) private var byteUnitSystem
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onAnalyze: (String) -> Void

    private var selection: Binding<String?> {
        Binding(
            get: { disk.selectedItemID },
            set: { newValue in
                disk.select(newValue)
                syncDeviceTab(with: newValue)
            }
        )
    }

    private var layoutAnimation: Animation? {
        reduceMotion ? nil : .snappy(duration: 0.28)
    }

    private var effectiveMaximized: DiskVolumesPanel? {
        guard let requested = ui.disk.maximizedVolumesPanel else { return nil }
        switch requested {
        case .tree:
            return .tree
        case .details:
            return disk.selectedItem == nil ? nil : .details
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                volumesLayout(height: proxy.size.height)
            }
        }
        .animation(layoutAnimation, value: disk.selectedItemID)
        .animation(layoutAnimation, value: effectiveMaximized)
        .task {
            await disk.refreshInventory()
            reconcileTree()
        }
        .onChange(of: disk.inventory?.generatedAt) { _, _ in
            reconcileTree()
        }
        .onChange(of: ui.disk.volumesFocus) { _, _ in
            reconcileDevices()
            reconcileSelection()
        }
        .onChange(of: disk.selectedItemID) { _, _ in
            reconcileMaximize()
        }
        .onDisappear {
            ui.disk.maximizedVolumesPanel = nil
        }
    }

    /// Physical disk table above both panels, separated by a draggable
    /// divider whose position the user controls.
    @ViewBuilder
    private func volumesLayout(height: CGFloat) -> some View {
        let devices = disk.inventory.map { visibleDisks($0) } ?? []
        if !devices.isEmpty {
            let available = max(0, height
                                   - DiskVolumesSplit.dividerHeight)
            let tableHeight = ui.disk.volumesDiskTableHeight.map {
                DiskVolumesSplit.clampedDiskTableHeight(
                    $0, availableHeight: available)
            } ?? DiskVolumesSplit.fittedDiskTableHeight(
                diskCount: devices.count, availableHeight: available)
            VStack(spacing: 0) {
                DiskDeviceTable(disks: devices,
                                selection: deviceSelection(devices))
                    .frame(height: tableHeight)

                HorizontalPanelResizeDivider(
                    availableHeight: available,
                    currentHeight: tableHeight,
                    dragDirection: 1,
                    accessibilityLabel: "Resize disk table",
                    help: "Drag to resize the disk table and panels",
                    clamp: {
                        DiskVolumesSplit.clampedDiskTableHeight(
                            $0, availableHeight: available)
                    },
                    onResize: { ui.disk.volumesDiskTableHeight = $0 }
                )
                .frame(height: DiskVolumesSplit.dividerHeight)

                panelContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            panelContent
        }
    }

    @ViewBuilder
    private var panelContent: some View {
        if let maximized = effectiveMaximized {
            maximizedCard(maximized)
                .transition(.opacity)
        } else {
            GeometryReader { proxy in
                columns(width: proxy.size.width, height: proxy.size.height)
            }
        }
    }

    // MARK: - Layout

    @ViewBuilder
    private func columns(width: CGFloat, height: CGFloat) -> some View {
        let hasSelection = disk.selectedItem != nil
        let available = hasSelection
            ? max(0, width - DiskVolumesSplit.dividerWidth)
            : width
        let fraction = DiskVolumesSplit.clampedFraction(
            ui.disk.volumesSplitFraction,
            availableWidth: available)
        let treeWidth = hasSelection
            ? (available * fraction).rounded(.toNearestOrAwayFromZero)
            : width
        let detailWidth = max(0, available - treeWidth)

        HStack(spacing: 0) {
            treeCard(isMaximized: false)
                .frame(width: treeWidth, height: height)

            if let item = disk.selectedItem {
                PanelResizeDivider(
                    height: height,
                    width: DiskVolumesSplit.dividerWidth,
                    fraction: fraction,
                    availableWidth: available,
                    accessibilityLabel: "Resize disk panels",
                    help: "Drag to resize the panels",
                    clamp: { DiskVolumesSplit.clampedFraction($0, availableWidth: available) },
                    onResize: { ui.disk.volumesSplitFraction = $0 }
                )
                detailCard(item: item, isMaximized: false)
                    .frame(width: detailWidth, height: height)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .frame(width: width, height: height, alignment: .leading)
    }

    @ViewBuilder
    private func maximizedCard(_ panel: DiskVolumesPanel) -> some View {
        switch panel {
        case .tree:
            treeCard(isMaximized: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .details:
            if let item = disk.selectedItem {
                detailCard(item: item, isMaximized: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func detailCard(item: KBDiskItem, isMaximized: Bool) -> some View {
        DiskVolumeDetailView(
            item: item,
            inventory: disk.inventory,
            onSelectItem: selectItem,
            isMaximized: isMaximized,
            onToggleMaximize: { toggleMaximize(.details) },
            onAnalyze: onAnalyze,
            onClose: closeInspector
        )
    }

    private func treeCard(isMaximized: Bool) -> some View {
        let active = disk.inventory.flatMap { activeDisk(in: $0) }
        return VStack(spacing: 0) {
            treeControlStrip(isMaximized: isMaximized, active: active)

            Divider().opacity(0.5)

            if let inventory = disk.inventory {
                if let active {
                    volumeTree(disk: active)
                } else if !inventory.items.isEmpty {
                    ContentUnavailableView(
                        "No matching items",
                        systemImage: "line.3.horizontal.decrease.circle",
                        description: Text("No disks match this filter.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if disk.isLoadingInventory {
                    ProgressView("Reading disks…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView(
                        "No disks",
                        systemImage: "internaldrive",
                        description: Text(disk.inventoryError
                                          ?? String(localized: "No mounted volumes were found.", comment: "Disk volumes empty state"))
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if disk.isLoadingInventory {
                ProgressView("Reading disks…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(
                    "No disks",
                    systemImage: "internaldrive",
                    description: Text(disk.inventoryError ?? "No mounted volumes were found.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: KBTheme.cardRadius, style: .continuous)
                .fill(.regularMaterial)
        }
        .overlay {
            RoundedRectangle(cornerRadius: KBTheme.cardRadius, style: .continuous)
                .strokeBorder(.quaternary.opacity(0.5), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.06), radius: 10, y: 4)
    }

    /// Left panel title with the active disk's informational chips.
    private func treeControlStrip(isMaximized: Bool,
                                  active: KBDiskItem?) -> some View {
        HStack(spacing: 8) {
            if let active {
                ScrollView(.horizontal, showsIndicators: false) {
                    DiskVolumesHeader(
                        disk: active,
                        capacityText: treeCapacityText(active),
                        usedText: treeUsedText(active),
                        freeText: treeFreeText(active))
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
            Spacer(minLength: 0)
            DiskExpandButton(isMaximized: isMaximized, subject: "Volumes panel") {
                toggleMaximize(.tree)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    // MARK: - Tree

    /// Single disclosure tree for the active disk.
    private func volumeTree(disk diskItem: KBDiskItem) -> some View {
        GeometryReader { proxy in
            let visibleWidth = max(0, proxy.size.width - 12)
            let layout = columnLayout(availableWidth: visibleWidth)
            let rows = treeRows(for: diskItem)

            ScrollView(.vertical) {
                ScrollView(.horizontal) {
                    VStack(spacing: 0) {
                        tableHeader(layout: layout)
                        Divider().opacity(0.5)
                        ForEach(Array(rows.enumerated()), id: \.element.id) { pair in
                            tableRow(pair.element, index: pair.offset,
                                     layout: layout)
                        }
                    }
                    .frame(width: layout.tableWidth, alignment: .topLeading)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
            .padding(6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func columnLayout(availableWidth: CGFloat) -> VolumeColumnLayout {
        let stored = ui.disk.volumeColumnWidths
        let name = DiskVolumeColumnWidths.clamp(
            stored.name, to: DiskVolumeColumnWidths.nameRange)
        let disk = DiskVolumeColumnWidths.clamp(
            stored.disk, to: DiskVolumeColumnWidths.diskRange)
        let type = DiskVolumeColumnWidths.clamp(
            stored.type, to: DiskVolumeColumnWidths.typeRange)
        let size = DiskVolumeColumnWidths.clamp(
            stored.size, to: DiskVolumeColumnWidths.sizeRange)
        let used = DiskVolumeColumnWidths.clamp(
            stored.used, to: DiskVolumeColumnWidths.usedRange)
        let free = DiskVolumeColumnWidths.clamp(
            stored.free, to: DiskVolumeColumnWidths.freeRange)
        let mounted = DiskVolumeColumnWidths.clamp(
            stored.mounted, to: DiskVolumeColumnWidths.mountedRange)
        let mountMinimum = DiskVolumeColumnWidths.clamp(
            stored.mountMinimum, to: DiskVolumeColumnWidths.mountMinimumRange)

        let fixed = name + disk + type + size + used + free + mounted
        let chrome = VolumeColumnMetrics.spacing * 7
            + VolumeColumnMetrics.horizontalPadding * 2
        let mount = max(mountMinimum, availableWidth - fixed - chrome)

        return VolumeColumnLayout(
            name: name,
            disk: disk,
            type: type,
            size: size,
            used: used,
            free: free,
            mounted: mounted,
            mount: mount
        )
    }

    private func tableHeader(layout: VolumeColumnLayout) -> some View {
        HStack(spacing: VolumeColumnMetrics.spacing) {
            headerCell(
                "Name", width: layout.name, alignment: .leading,
                resize: VolumeColumnResize(
                    range: DiskVolumeColumnWidths.nameRange
                ) { value in
                    ui.disk.volumeColumnWidths.name = value
                })
            headerCell(
                "Disk", width: layout.disk, alignment: .leading,
                resize: VolumeColumnResize(
                    range: DiskVolumeColumnWidths.diskRange
                ) { value in
                    ui.disk.volumeColumnWidths.disk = value
                })
            headerCell(
                "Type", width: layout.type, alignment: .leading,
                resize: VolumeColumnResize(
                    range: DiskVolumeColumnWidths.typeRange
                ) { value in
                    ui.disk.volumeColumnWidths.type = value
                })
            headerCell(
                "Size", width: layout.size, alignment: .trailing,
                resize: VolumeColumnResize(
                    range: DiskVolumeColumnWidths.sizeRange
                ) { value in
                    ui.disk.volumeColumnWidths.size = value
                })
            headerCell(
                "Used", width: layout.used, alignment: .center,
                resize: VolumeColumnResize(
                    range: DiskVolumeColumnWidths.usedRange
                ) { value in
                    ui.disk.volumeColumnWidths.used = value
                })
            headerCell(
                "Free", width: layout.free, alignment: .center,
                resize: VolumeColumnResize(
                    range: DiskVolumeColumnWidths.freeRange
                ) { value in
                    ui.disk.volumeColumnWidths.free = value
                })
            headerCell(
                "Mounted", width: layout.mounted, alignment: .center,
                resize: VolumeColumnResize(
                    range: DiskVolumeColumnWidths.mountedRange
                ) { value in
                    ui.disk.volumeColumnWidths.mounted = value
                })
            Text("Mount")
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: layout.mount, alignment: .leading)
        }
        .font(.system(size: 10.5, weight: .semibold))
        .textCase(.uppercase)
        .tracking(0.4)
        .foregroundStyle(Color.primary.opacity(0.75))
        .padding(.horizontal, VolumeColumnMetrics.horizontalPadding)
        .padding(.vertical, 6)
        .frame(width: layout.tableWidth)
        .background(.quaternary.opacity(0.12))
    }

    private func headerCell(_ title: LocalizedStringKey, width: CGFloat,
                            alignment: Alignment,
                            resize: VolumeColumnResize? = nil) -> some View {
        Text(title)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 2)
            .frame(width: width, alignment: alignment)
            .overlay(alignment: .trailing) {
                if let resize {
                    VolumeColumnResizeHandle(
                        title: title,
                        width: width,
                        range: resize.range,
                        onResize: resize.set
                    )
                }
            }
    }

    private func tableRow(_ row: VisibleRow, index: Int,
                          layout: VolumeColumnLayout) -> some View {
        let item = row.item
        let depth = min(row.depth, DiskVolumeTreeMetrics.maxDepth)
        let isRoot = item.kind == .physicalDisk
        let selected = disk.selectedItemID == item.deviceIdentifier
        let focused = ui.disk.volumesFocus != nil
        let expanded = ui.disk.expanded.contains(item.deviceIdentifier)
        let indent = CGFloat(depth) * DiskVolumeTreeMetrics.indentWidth

        let content = HStack(alignment: .center,
                             spacing: VolumeColumnMetrics.spacing) {
            HStack(alignment: .center, spacing: 4) {
                Color.clear
                    .frame(width: indent + DiskVolumeTreeMetrics.disclosureSize,
                           height: DiskVolumeTreeMetrics.disclosureSize)

                Image(systemName: kindIcon(item.kind))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(kindTint(item.kind))
                    .frame(width: 14)

                Text(treeName(item))
                    .font(.system(size: isRoot ? 13 : 12.5,
                                  weight: isRoot ? .semibold : .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(treeName(item))
            }
            .frame(width: layout.name, alignment: .leading)

            Text(item.deviceIdentifier)
                .font(.system(size: 10.5, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: layout.disk, alignment: .leading)

            Text(typeLabel(item))
                .font(.system(size: 10.5))
                .lineLimit(1)
                .minimumScaleFactor(0.9)
                .frame(width: layout.type, alignment: .leading)
                .help(typeHelp(item))

            Text(KBFormat.bytes(item.sizeBytes, units: byteUnitSystem))
                .font(.system(size: 10.5))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(width: layout.size, alignment: .trailing)
                .help(item.kind == .apfsVolume
                      ? "The volume's size is its container's capacity"
                      : "Capacity")

            VStack(alignment: .trailing, spacing: 2) {
                Text(treeUsedText(item))
                    .font(.system(size: 9.5))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if let fraction = usageFraction(for: item) {
                    CapacityBar(
                        fraction: fraction,
                        tint: DiskPalette.tint(for: item.kind),
                        height: 3,
                        outline: DiskPalette.ink.opacity(0.25),
                        accessibilityLabel: item.kind == .apfsVolume
                            ? "Share of container used" : "Capacity used")
                        .frame(width: 36)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: layout.used, alignment: .trailing)
            .help(usedHelp(item))

            Text(treeFreeText(item))
                .font(.system(size: 10.5))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(width: layout.free, alignment: .trailing)
                .help(freeHelp(item))

            Text(mountedText(item))
                .font(.system(size: 10.5))
                .foregroundStyle(mountedColor(item))
                .lineLimit(1)
                .frame(width: layout.mounted, alignment: .center)
                .help(mountedHelp(item))

            Text(item.mountPoint ?? "—")
                .font(.system(size: 10, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: layout.mount, alignment: .leading)
                .help(item.mountPoint
                      ?? String(localized: "No mount point", comment: "Disk volume mount point"))
        }
        .padding(.horizontal, VolumeColumnMetrics.horizontalPadding)
        .padding(.vertical, 4)
        .frame(width: layout.tableWidth)
        .background(alignment: .leading) {
            VolumeTreeGuides(depth: depth)
        }
        .background {
            if selected {
                Color.accentColor.opacity(0.14)
            } else if isRoot {
                Color.primary.opacity(0.05)
            } else if index.isMultiple(of: 2) {
                Color.secondary.opacity(0.04)
            }
        }
        .contentShape(Rectangle())

        return Button {
            selection.wrappedValue = item.deviceIdentifier
        } label: {
            content
        }
        .buttonStyle(.plain)
        .contextMenu {
            DiskItemContextMenu(item: item, onAnalyze: onAnalyze)
        }
        .overlay(alignment: .leading) {
            if !item.children.isEmpty && !focused {
                Button {
                    toggle(item.deviceIdentifier)
                } label: {
                    Text(expanded ? "−" : "+")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .frame(width: DiskVolumeTreeMetrics.disclosureSize,
                               height: DiskVolumeTreeMetrics.disclosureSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .padding(.leading,
                         VolumeColumnMetrics.horizontalPadding + indent)
                .help(expanded
                      ? "Collapse \(treeName(item))"
                      : "Expand \(treeName(item))")
                .accessibilityLabel(
                    expanded
                        ? "Collapse \(treeName(item))"
                        : "Expand \(treeName(item))")
                .accessibilityHint("Shows nested items")
            }
        }
        .accessibilityLabel(rowAccessibilityLabel(item))
        .accessibilityHint("Shows details")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func treeName(_ item: KBDiskItem) -> String {
        item.name.isEmpty ? item.deviceIdentifier : item.name
    }

    private func treeUsedText(_ item: KBDiskItem) -> String {
        guard let used = item.spaceUsage.usedBytes else { return "—" }
        return KBFormat.bytes(used, units: byteUnitSystem)
    }

    private func treeCapacityText(_ item: KBDiskItem) -> String {
        guard item.sizeBytes > 0 else { return "—" }
        return KBFormat.bytes(item.sizeBytes, units: byteUnitSystem)
    }

    private func treeFreeText(_ item: KBDiskItem) -> String {
        guard item.kind != .apfsVolume, item.kind != .snapshot else {
            return "—"
        }
        guard let free = item.spaceUsage.freeBytes else { return "—" }
        return KBFormat.bytes(free, units: byteUnitSystem)
    }

    private func usedHelp(_ item: KBDiskItem) -> String {
        guard let fraction = usageFraction(for: item) else {
            return String(localized: "Usage unavailable", comment: "Disk volume help")
        }
        return item.kind == .apfsVolume
            ? String(localized: "Bar: share of the container's used space (\(KBFormat.percent(fraction)))", comment: "Disk volume help")
            : String(localized: "Bar: used / capacity (\(KBFormat.percent(fraction)))", comment: "Disk volume help")
    }

    private func freeHelp(_ item: KBDiskItem) -> String {
        if item.kind == .apfsVolume || item.kind == .snapshot {
            return String(localized: "Free space is shared with the APFS container; see the container row.", comment: "Disk volume help")
        }
        if item.spaceUsage.isPartial {
            return String(localized: "Aggregated free space; some volumes are not mounted, so the value is partial.", comment: "Disk volume help")
        }
        return String(localized: "Free space", comment: "Disk volume help")
    }

    private func kindShortName(_ kind: KBDiskItemKind) -> String {
        switch kind {
        case .physicalDisk: return String(localized: "Disk", comment: "Disk kind, short")
        case .partition: return String(localized: "Partition", comment: "Disk kind, short")
        case .apfsContainer: return String(localized: "Container", comment: "Disk kind, short")
        case .apfsVolume: return String(localized: "Volume", comment: "Disk kind, short")
        case .snapshot: return String(localized: "Snapshot", comment: "Disk kind, short")
        }
    }

    private func typeLabel(_ item: KBDiskItem) -> String {
        let kind = kindShortName(item.kind)
        guard let fileSystem = fileSystemLabel(displayFileSystem(for: item)) else {
            return kind
        }
        return "\(kind) \(fileSystem)"
    }

    private func typeHelp(_ item: KBDiskItem) -> String {
        guard let fileSystem = displayFileSystem(for: item), !fileSystem.isEmpty else {
            return item.kind.displayName
        }
        return "\(item.kind.displayName) · \(fileSystem)"
    }

    /// Partitions that host an APFS container do not report their own
    /// filesystem; reuse the container's so Type reads "Partition APFS".
    private func displayFileSystem(for item: KBDiskItem) -> String? {
        if let fileSystem = item.fileSystem {
            return fileSystem
        }
        guard item.kind == .partition else { return nil }
        return item.children.first { $0.kind == .apfsContainer }?.fileSystem
    }

    private func fileSystemLabel(_ fileSystem: String?) -> String? {
        guard let fileSystem else { return nil }
        let trimmed = fileSystem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        switch trimmed.lowercased() {
        case "apfs": return "APFS"
        case "hfs": return "HFS"
        case "msdos": return "MS-DOS"
        case "exfat": return "exFAT"
        case "ntfs": return "NTFS"
        default: return trimmed.uppercased()
        }
    }

    private func isMountable(_ kind: KBDiskItemKind) -> Bool {
        kind == .apfsVolume || kind == .snapshot
    }

    private func mountStatus(_ item: KBDiskItem) -> Bool? {
        guard isMountable(item.kind) else { return nil }
        return item.mountPoint?.isEmpty == false
    }

    private func mountedText(_ item: KBDiskItem) -> String {
        guard let mounted = mountStatus(item) else { return "—" }
        return mounted
            ? String(localized: "Yes", comment: "Disk mounted state")
            : String(localized: "No", comment: "Disk mounted state")
    }

    private func mountedColor(_ item: KBDiskItem) -> Color {
        guard let mounted = mountStatus(item) else {
            return Color.secondary.opacity(0.6)
        }
        return mounted ? .primary : .secondary
    }

    private func mountedHelp(_ item: KBDiskItem) -> String {
        guard let mounted = mountStatus(item) else {
            return String(localized: "This object type does not report a mount state", comment: "Disk volume help")
        }
        guard mounted else {
            return String(localized: "Not mounted", comment: "Disk volume help")
        }
        let path = item.mountPoint ?? String(localized: "unknown path", comment: "Disk volume help")
        return String(localized: "Mounted at \(path)", comment: "Disk volume help")
    }

    private func mountedAccessibilityText(_ item: KBDiskItem) -> String {
        guard let mounted = mountStatus(item) else {
            return String(localized: "not applicable", comment: "Disk mount accessibility value")
        }
        return mounted
            ? String(localized: "yes", comment: "Disk mount accessibility value")
            : String(localized: "no", comment: "Disk mount accessibility value")
    }

    private func rowAccessibilityLabel(_ item: KBDiskItem) -> String {
        let percent = usageFraction(for: item).map(KBFormat.percent)
        let used = percent.map { "\(treeUsedText(item)) (\($0))" }
            ?? treeUsedText(item)
        let fileSystem = displayFileSystem(for: item)
            .map { ", filesystem \($0)" } ?? ""
        return "\(treeName(item)), device \(item.deviceIdentifier), "
            + "type \(item.kind.displayName)\(fileSystem), "
            + "size \(KBFormat.bytes(item.sizeBytes, units: byteUnitSystem)), "
            + "used \(used), free \(treeFreeText(item)), "
            + "mounted \(mountedAccessibilityText(item)), "
            + "mount \(item.mountPoint ?? "none")"
    }

    private func kindIcon(_ kind: KBDiskItemKind) -> String {
        switch kind {
        case .physicalDisk: return "internaldrive"
        case .partition: return "square.split.2x1"
        case .apfsContainer: return "square.stack.3d.up"
        case .apfsVolume: return "externaldrive.fill"
        case .snapshot: return "clock.arrow.circlepath"
        }
    }

    private func kindTint(_ kind: KBDiskItemKind) -> Color {
        switch kind {
        case .physicalDisk: return Color(red: 0.94, green: 0.56, blue: 0.18)
        case .partition: return Color(red: 0.55, green: 0.45, blue: 0.92)
        case .apfsContainer: return Color(red: 0.16, green: 0.62, blue: 0.94)
        case .apfsVolume: return Color(red: 0.20, green: 0.70, blue: 0.62)
        case .snapshot: return Color(red: 0.90, green: 0.42, blue: 0.25)
        }
    }

    // MARK: - Navigation

    private func toggleMaximize(_ panel: DiskVolumesPanel) {
        withAnimation(layoutAnimation) {
            ui.disk.maximizedVolumesPanel =
                ui.disk.maximizedVolumesPanel == panel ? nil : panel
        }
    }

    private func selectItem(_ id: String) {
        guard let inventory = disk.inventory,
              let item = inventory.allItems.first(where: {
                  $0.deviceIdentifier == id
              }) else { return }

        if ui.disk.volumesFocus != nil {
            ui.disk.volumesFocus = nil
        }
        revealInTree(item)
        syncDeviceTab(with: id)
        withAnimation(layoutAnimation) {
            disk.select(id)
        }
    }

    private func closeInspector() {
        withAnimation(layoutAnimation) {
            disk.select(nil)
            ui.disk.maximizedVolumesPanel = nil
        }
    }

    private func reconcileMaximize() {
        // The inventory loads asynchronously, so the selected item cannot be
        // resolved yet on the first pass. Clearing here would drop a
        // `--volumes-maximized details` set before the row appears.
        guard disk.inventory != nil else { return }
        if ui.disk.maximizedVolumesPanel == .details,
           disk.selectedItem == nil {
            ui.disk.maximizedVolumesPanel = nil
        }
    }

    private func revealInTree(_ item: KBDiskItem) {
        guard let inventory = disk.inventory else { return }
        func expandAncestors(of id: String, in items: [KBDiskItem]) -> Bool {
            for candidate in items {
                if candidate.deviceIdentifier == id { return true }
                if expandAncestors(of: id, in: candidate.children) {
                    ui.disk.expanded.insert(candidate.deviceIdentifier)
                    return true
                }
            }
            return false
        }
        _ = expandAncestors(of: item.deviceIdentifier, in: inventory.items)
    }

    // MARK: - Tree helpers

    private struct VisibleRow: Identifiable {
        var id: String { item.deviceIdentifier }
        let item: KBDiskItem
        let depth: Int
    }

    private func visibleRows(_ items: [KBDiskItem]) -> [VisibleRow] {
        var rows: [VisibleRow] = []
        func visit(_ item: KBDiskItem, depth: Int) {
            rows.append(VisibleRow(item: item, depth: depth))
            guard ui.disk.expanded.contains(item.deviceIdentifier) else { return }
            for child in item.children {
                visit(child, depth: depth + 1)
            }
        }
        for item in items { visit(item, depth: 0) }
        return rows
    }

    private func visibleDisks(_ inventory: KBDiskInventorySnapshot) -> [KBDiskItem] {
        guard let focus = ui.disk.volumesFocus else {
            return inventory.items
        }
        if focus == .disks { return inventory.items }
        return inventory.items.filter {
            !focusedRows(for: $0, focus: focus).isEmpty
        }
    }

    /// Rows for the active tab: the physical disk is the tree root, and the
    /// focus filters add their flat rows underneath it.
    private func treeRows(for diskItem: KBDiskItem) -> [VisibleRow] {
        let root = VisibleRow(item: diskItem, depth: 0)
        guard let focus = ui.disk.volumesFocus else {
            return visibleRows([diskItem])
        }
        if focus == .disks { return [root] }
        return [root] + focusedRows(for: diskItem, focus: focus)
    }

    private func focusedRows(for diskItem: KBDiskItem,
                             focus: DiskVolumesFocus) -> [VisibleRow] {
        var descendants: [KBDiskItem] = []
        func visit(_ node: KBDiskItem) {
            descendants.append(node)
            for child in node.children { visit(child) }
        }
        for child in diskItem.children { visit(child) }

        let filtered: [KBDiskItem]
        switch focus {
        case .disks:
            return []
        case .containers:
            filtered = descendants
                .filter { $0.kind == .apfsContainer }
                .sorted { $0.sizeBytes > $1.sizeBytes }
        case .volumes:
            filtered = descendants
                .filter { $0.mountPoint?.isEmpty == false }
                .sorted { $0.sizeBytes > $1.sizeBytes }
        case .capacity:
            filtered = descendants
                .filter { $0.kind != .snapshot }
                .sorted { $0.sizeBytes > $1.sizeBytes }
        case .free:
            filtered = descendants
                .filter { $0.freeBytes != nil }
                .sorted { ($0.freeBytes ?? 0) < ($1.freeBytes ?? 0) }
        }
        return filtered.map { VisibleRow(item: $0, depth: 0) }
    }

    private func expandVolumesIfNeeded() {
        guard !ui.disk.didExpandVolumesOnce, disk.inventory != nil else { return }
        expandAll()
        ui.disk.didExpandVolumesOnce = true
    }

    private func pruneExpanded() {
        guard let inventory = disk.inventory else { return }
        let ids = Set(inventory.allItems.map(\.deviceIdentifier))
        ui.disk.expanded.formIntersection(ids)
    }

    private func reconcileTree() {
        pruneExpanded()
        expandVolumesIfNeeded()
        reconcileDevices()
        reconcileSelection()
        reconcileMaximize()
    }

    // MARK: - Disk tabs

    private func deviceSelection(_ devices: [KBDiskItem]) -> Binding<String?> {
        let fallback = disk.inventory.flatMap {
            defaultDisk(in: $0, devices: devices)
        }?.deviceIdentifier
        return Binding(
            get: { ui.disk.volumesDiskID ?? fallback },
            set: { newValue in
                guard let newValue else { return }
                selectDisk(newValue)
            })
    }

    /// Switches tabs. Keeps the selection when it already belongs to that
    /// disk; otherwise selects the disk root so both panels stay meaningful.
    private func selectDisk(_ identifier: String) {
        guard let inventory = disk.inventory,
              let device = inventory.rootDisk(containing: identifier) else {
            return
        }
        let rootID = device.deviceIdentifier
        ui.disk.volumesDiskID = rootID

        let selectionInside = disk.selectedItem.map { item in
            inventory.rootDisk(containing: item.deviceIdentifier)?.deviceIdentifier
                == rootID
        } ?? false
        if !selectionInside {
            disk.select(rootID)
        }
    }

    private func syncDeviceTab(with identifier: String?) {
        guard let identifier, let inventory = disk.inventory,
              let root = inventory.rootDisk(containing: identifier) else { return }
        if ui.disk.volumesDiskID != root.deviceIdentifier {
            ui.disk.volumesDiskID = root.deviceIdentifier
        }
    }

    private func defaultDisk(in inventory: KBDiskInventorySnapshot,
                             devices: [KBDiskItem]) -> KBDiskItem? {
        if let boot = inventory.bootDisk,
           let match = devices.first(where: {
               $0.deviceIdentifier == boot.deviceIdentifier
           }) {
            return match
        }
        return devices.first(where: { $0.isInternal == true }) ?? devices.first
    }

    private func activeDisk(in inventory: KBDiskInventorySnapshot) -> KBDiskItem? {
        let devices = visibleDisks(inventory)
        if let identifier = ui.disk.volumesDiskID,
           let match = devices.first(where: {
               $0.deviceIdentifier == identifier
           }) {
            return match
        }
        return defaultDisk(in: inventory, devices: devices)
    }

    private func reconcileDevices() {
        guard let inventory = disk.inventory, !inventory.items.isEmpty else {
            ui.disk.volumesDiskID = nil
            return
        }
        let devices = visibleDisks(inventory)
        guard !devices.isEmpty else {
            ui.disk.volumesDiskID = nil
            return
        }
        let ids = Set(devices.map(\.deviceIdentifier))

        // `--volumes-disk` wins once, over the initial selection.
        if let pending = ui.disk.pendingVolumesDiskID {
            ui.disk.pendingVolumesDiskID = nil
            if let root = inventory.rootDisk(containing: pending),
               ids.contains(root.deviceIdentifier) {
                ui.disk.volumesDiskID = root.deviceIdentifier
                let selectionInside = disk.selectedItem.map { item in
                    inventory.rootDisk(containing: item.deviceIdentifier)?
                        .deviceIdentifier == root.deviceIdentifier
                } ?? false
                if !selectionInside {
                    disk.select(root.deviceIdentifier)
                }
                return
            }
        }

        if let identifier = ui.disk.volumesDiskID, ids.contains(identifier) {
            return
        }

        if let selected = disk.selectedItemID,
           let root = inventory.rootDisk(containing: selected),
           ids.contains(root.deviceIdentifier) {
            ui.disk.volumesDiskID = root.deviceIdentifier
            return
        }
        if let boot = inventory.bootDisk,
           ids.contains(boot.deviceIdentifier) {
            ui.disk.volumesDiskID = boot.deviceIdentifier
            return
        }
        ui.disk.volumesDiskID = defaultDisk(in: inventory, devices: devices)?
            .deviceIdentifier
    }

    private func reconcileSelection() {
        guard let inventory = disk.inventory,
              let selected = disk.selectedItemID else { return }
        guard let active = activeDisk(in: inventory) else {
            disk.select(nil)
            return
        }

        let visible: Bool
        if let focus = ui.disk.volumesFocus {
            if focus == .disks {
                visible = selected == active.deviceIdentifier
            } else {
                visible = selected == active.deviceIdentifier
                    || focusedRows(for: active, focus: focus).contains {
                        $0.item.deviceIdentifier == selected
                    }
            }
        } else {
            visible = active.item(withID: selected) != nil
        }
        if !visible {
            disk.select(nil)
        }
    }

    private func toggle(_ identifier: String) {
        if ui.disk.expanded.contains(identifier) {
            ui.disk.expanded.remove(identifier)
        } else {
            ui.disk.expanded.insert(identifier)
        }
    }

    private func expandAll() {
        guard let inventory = disk.inventory else { return }
        var identifiers = Set<String>()
        func visit(_ item: KBDiskItem) {
            if !item.children.isEmpty {
                identifiers.insert(item.deviceIdentifier)
            }
            for child in item.children { visit(child) }
        }
        for item in inventory.items { visit(item) }
        ui.disk.expanded.formUnion(identifiers)
    }

    /// Volumes report their share of the container's used space; the rest of
    /// the rows keep used / capacity.
    private func usageFraction(for item: KBDiskItem) -> Double? {
        guard item.kind == .apfsVolume,
              let inventory = disk.inventory,
              let container = inventory.apfsContainer(enclosing: item) else {
            return item.volumeUsedFraction
        }

        if let containerUsed = container.spaceUsage.usedBytes,
           containerUsed > 0,
           let used = item.usedBytes {
            return min(1, Double(used) / Double(containerUsed))
        }

        let siblings = container.children.filter { $0.kind == .apfsVolume }
        var sum: UInt64 = 0
        for sibling in siblings {
            guard let used = sibling.usedBytes else { continue }
            let (next, overflow) = sum.addingReportingOverflow(used)
            sum = overflow ? UInt64.max : next
        }
        guard let used = item.usedBytes, sum > 0 else { return nil }
        return min(1, Double(used) / Double(sum))
    }
}

// MARK: - Column metrics

private enum VolumeColumnMetrics {
    static let spacing: CGFloat = 5
    static let horizontalPadding: CGFloat = 6
    static let handleWidth: CGFloat = 9
}

/// Faint vertical rules, one per ancestor level, that make the dependency
/// between a row and its parents readable.
private struct VolumeTreeGuides: View {
    let depth: Int

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<max(0, depth), id: \.self) { _ in
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 1)
                    .frame(width: DiskVolumeTreeMetrics.indentWidth,
                           alignment: .center)
            }
        }
        .padding(.leading, VolumeColumnMetrics.horizontalPadding)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct VolumeColumnLayout {
    let name: CGFloat
    let disk: CGFloat
    let type: CGFloat
    let size: CGFloat
    let used: CGFloat
    let free: CGFloat
    let mounted: CGFloat
    let mount: CGFloat

    var tableWidth: CGFloat {
        name + disk + type + size + used + free + mounted + mount
            + VolumeColumnMetrics.spacing * 7
            + VolumeColumnMetrics.horizontalPadding * 2
    }
}

private struct VolumeColumnResize {
    let range: ClosedRange<CGFloat>
    let set: (CGFloat) -> Void
}

private struct VolumeColumnResizeHandle: View {
    let title: LocalizedStringKey
    let width: CGFloat
    let range: ClosedRange<CGFloat>
    let onResize: (CGFloat) -> Void

    @State private var startWidth: CGFloat?
    @State private var hovering = false

    var body: some View {
        Rectangle()
            .fill(hovering
                  ? Color.accentColor.opacity(0.8)
                  : Color.primary.opacity(0.18))
            .frame(width: 0.75)
            .frame(width: VolumeColumnMetrics.handleWidth, alignment: .trailing)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let base = startWidth ?? width
                        if startWidth == nil {
                            startWidth = width
                        }
                        let next = DiskVolumeColumnWidths.clamp(
                            base + value.translation.width, to: range)
                        if next != width {
                            onResize(next)
                        }
                    }
                    .onEnded { _ in
                        startWidth = nil
                    }
            )
            .onHover { inside in
                hovering = inside
                if inside {
                    NSCursor.resizeLeftRight.set()
                } else {
                    NSCursor.arrow.set()
                }
            }
            .help(Text("Drag to resize the \(Text(title)) column"))
            .accessibilityLabel(Text("Resize \(Text(title)) column"))
            .accessibilityHint("Drag left or right")
    }
}


