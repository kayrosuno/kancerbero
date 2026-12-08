import AppKit
import SwiftUI
import KancerberoCore

struct DiskAnalyzerView: View {
    @Environment(DiskModel.self) private var disk
    @Environment(UIState.self) private var ui
    @Environment(AppModel.self) private var appModel
    @Environment(\.byteUnitSystem) private var byteUnitSystem
    @Environment(\.openWindow) private var openWindow

    private var pathDraft: Binding<String> {
        Binding(
            get: { ui.disk.analyzerPathDraft ?? disk.scanRootPath },
            set: { ui.disk.analyzerPathDraft = $0 }
        )
    }

    /// Selection shared by the radial map and both right-hand tables.
    private var selection: Binding<String?> {
        Binding(
            get: { disk.selectedNodeID },
            set: { disk.selectNode($0) }
        )
    }

    private var hiddenBinding: Binding<Bool> {
        Binding(get: { disk.showHidden }, set: { disk.showHidden = $0 })
    }

    private var packagesBinding: Binding<Bool> {
        Binding(get: { disk.showPackageContents }, set: { disk.showPackageContents = $0 })
    }

    private var cloudBinding: Binding<Bool> {
        Binding(get: { disk.showCloudStorage }, set: { disk.showCloudStorage = $0 })
    }

    private var nasBinding: Binding<Bool> {
        Binding(get: { disk.showNAS }, set: { disk.showNAS = $0 })
    }

    private var usbBinding: Binding<Bool> {
        Binding(get: { disk.showUSB }, set: { disk.showUSB = $0 })
    }

    var body: some View {
        VStack(spacing: 14) {
            if let snapshot = disk.activeSnapshot,
               !ui.cardsCollapsed(for: .disk) {
                cards(snapshot)
                    .transition(.opacity)
            }

            controls

            if case .failed(let message) = disk.scanState {
                banner(message, icon: "exclamationmark.triangle.fill", tint: .orange)
            }

            if disk.isScanning {
                progressCard
            }

            if let snapshot = disk.activeSnapshot {
                if snapshot.cancelled {
                    banner(String(localized: "Scan cancelled. Showing partial results.", comment: "Disk analyzer banner"),
                           icon: "stop.circle", tint: Color.secondary)
                }
                if !snapshot.isPartial && !disk.deniedPaths.isEmpty {
                    deniedBanner
                }
                if !snapshot.isPartial, !snapshot.cancelled,
                   snapshot.truncation.treeTruncated {
                    let cloudOnly = snapshot.truncation.reasons.isSubset(
                        of: [.cloudStorage, .cloudPlaceholders, .cloudTimeout,
                             .networkMounts, .externalMounts])
                    banner(truncationMessage(snapshot),
                           icon: cloudOnly ? "icloud" : "square.stack.3d.down.right",
                           tint: cloudOnly ? .blue : .yellow)
                }
                if !snapshot.isPartial, snapshot.mounts.rootCategory == .network {
                    banner("Scanning a network volume; this can be slow.",
                           icon: "wifi", tint: .orange)
                }
                HStack(spacing: 12) {
                    mapCard(snapshot)
                    if let final = disk.scanSnapshot {
                        rightPanel(final)
                            .frame(width: 460)
                    } else if disk.isScanning {
                        scanningPanel
                            .frame(width: 460)
                    }
                }
            } else if !disk.isScanning {
                emptyState
            }
        }
        .onAppear {
            if ui.disk.analyzerPathDraft == nil {
                ui.disk.analyzerPathDraft = disk.scanRootPath
            }
        }
        .onChange(of: disk.scanRootPath) { _, newValue in
            ui.disk.analyzerPathDraft = newValue
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
#if APP_STORE
            Group {
                if disk.scanRootPath.isEmpty {
                    Text("No folder chosen")
                } else {
                    Text(verbatim: disk.scanRootPath)
                }
            }
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(disk.scanRootPath.isEmpty ? .secondary : .primary)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)

            Button("Choose Folder…") { chooseFolder() }
                .buttonStyle(.bordered)

            if disk.isScanning {
                Button("Cancel") { disk.cancelScan() }
                    .buttonStyle(.bordered)
            } else {
                Button("Scan Again") {
                    Task { await disk.startScan() }
                }
                .buttonStyle(.borderedProminent)
                .tint(AppSection.disk.tint)
                .disabled(disk.scanRootPath.isEmpty)
            }
#else
            TextField("Folder or volume path", text: pathDraft)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 240)
                .onSubmit { scan() }

            Button("Choose…") { chooseFolder() }
                .buttonStyle(.bordered)

            if disk.isScanning {
                Button("Cancel") { disk.cancelScan() }
                    .buttonStyle(.bordered)
            } else {
                Button("Scan") { scan() }
                    .buttonStyle(.borderedProminent)
                    .tint(AppSection.disk.tint)
            }
#endif

            Spacer(minLength: 6)

            Toggle("Hidden", isOn: hiddenBinding)
                .toggleStyle(.checkbox)
                .help("Show hidden files in the map and tables")
            Toggle("Packages", isOn: packagesBinding)
                .toggleStyle(.checkbox)
                .help("Allow drilling into application bundles and other packages")
            Toggle("Cloud", isOn: cloudBinding)
                .toggleStyle(.checkbox)
                .help("Scan iCloud Drive and cloud storage; items that are not downloaded are skipped and a time limit prevents stalls")
            Toggle("NAS", isOn: nasBinding)
                .toggleStyle(.checkbox)
                .help("Follow network volumes (SMB, AFP, NFS, WebDAV)")
            Toggle("USB", isOn: usbBinding)
                .toggleStyle(.checkbox)
                .help("Follow USB and other external volumes")
        }
    }

    private var progressCard: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)

            VStack(alignment: .leading, spacing: 2) {
                Text(disk.scanProgress?.path ?? disk.scanRootPath)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let progress = disk.scanProgress {
                    Text("\(KBFormat.compactCount(progress.files)) files · \(KBFormat.compactCount(progress.folders)) folders · \(KBFormat.bytes(progress.bytes, units: byteUnitSystem)) · \(String(format: "%.1f", progress.elapsed))s")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    if progress.cloudFrozen {
                        Text("cloud paused")
                            .font(.system(size: 9))
                            .foregroundStyle(.orange)
                    } else if progress.cloudSkippedItems > 0 {
                        Text("\(KBFormat.compactCount(progress.cloudSkippedItems)) cloud skipped")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Starting…")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Button("Cancel") { disk.cancelScan() }
                .buttonStyle(.bordered)
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .fill(.regularMaterial)
        }
        .overlay {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .strokeBorder(.quaternary.opacity(0.5), lineWidth: 1)
        }
    }

    /// Four fixed tracks at the theme minimum, so widening the window leaves
    /// free space to the right instead of stretching the cards.
    private var cardColumns: [GridItem] {
        Array(repeating: GridItem(.fixed(KBTheme.summaryCardMinWidth),
                                  spacing: KBTheme.summaryGridSpacing), count: 4)
    }

    private func cards(_ snapshot: KBDiskScanSnapshot) -> some View {
        LazyVGrid(columns: cardColumns,
                  alignment: .leading,
                  spacing: KBTheme.summaryGridSpacing) {
            SummaryCard(
                title: "Scanned",
                value: KBFormat.bytes(snapshot.root.allocatedBytes, units: byteUnitSystem),
                caption: snapshot.isPartial
                    ? "scanning…"
                    : LocalizedStringKey("\(snapshot.duration, format: .number.precision(.fractionLength(2))) s"),
                systemImage: "chart.pie.fill",
                tint: Color(red: 0.94, green: 0.56, blue: 0.18),
                action: { ui.disk.analyzerFocus = .scanned },
                isSelected: ui.disk.analyzerFocus == .scanned,
                filterHint: "Show the full map and tables"
            )
            SummaryCard(
                title: "Files",
                value: KBFormat.compactCount(snapshot.root.fileCount),
                caption: "counted on disk",
                systemImage: "doc.on.doc",
                tint: Color(red: 0.16, green: 0.62, blue: 0.94),
                action: { toggleFocus(.files) },
                isSelected: ui.disk.analyzerFocus == .files,
                filterHint: "Show only files in the contents table"
            )
            SummaryCard(
                title: "Folders",
                value: KBFormat.compactCount(snapshot.root.folderCount),
                caption: "directories visited",
                systemImage: "folder.fill",
                tint: Color(red: 0.20, green: 0.70, blue: 0.62),
                action: { toggleFocus(.folders) },
                isSelected: ui.disk.analyzerFocus == .folders,
                filterHint: "Show only folders in the contents table"
            )
            SummaryCard(
                title: "Denied",
                value: KBFormat.compactCount(snapshot.deniedPaths.count),
                caption: "paths without permission",
                systemImage: "lock.fill",
                tint: Color(red: 0.62, green: 0.42, blue: 0.95),
                action: { toggleFocus(.denied) },
                isSelected: ui.disk.analyzerFocus == .denied,
                filterHint: "List paths that could not be read"
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func mapCard(_ snapshot: KBDiskScanSnapshot) -> some View {
        VStack(spacing: 0) {
            breadcrumb(snapshot)
            Divider().opacity(0.5)
            if let node = disk.currentNode {
                RadialDiskMap(
                    root: snapshot.root,
                    focus: node,
                    volumeCapacity: volumeCapacity(for: snapshot),
                    showHidden: disk.showHidden,
                    showPackageContents: disk.showPackageContents,
                    selectedPath: disk.selectedNodeID,
                    selectedFile: disk.selectedNodeID.flatMap { selected in
                        snapshot.file(at: selected)
                            ?? snapshot.largestFiles.first { $0.path == selected }
                    },
                    onSelect: { disk.drillDown(to: $0) },
                    onPick: { disk.selectNode($0?.path) },
                    onCenterTap: {
                        guard let node = disk.currentNode,
                              node.id != snapshot.root.id else { return }
                        disk.drillUp()
                    }
                )
                .id(node.id)
                .padding(8)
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

    private func breadcrumb(_ snapshot: KBDiskScanSnapshot) -> some View {
        HStack(spacing: 6) {
            Button {
                disk.drillUp()
            } label: {
                Image(systemName: "chevron.up")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(disk.currentNode?.id == snapshot.root.id)
            .help("Go up one level")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(disk.lineToCurrentNode.enumerated()),
                            id: \.element.id) { index, node in
                        if index > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        Button {
                            disk.focus(on: node)
                        } label: {
                            Text(node.name)
                                .font(.system(size: 11,
                                              weight: index == disk.lineToCurrentNode.count - 1
                                                ? .semibold : .regular))
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer(minLength: 6)

            if let node = disk.currentNode {
                Text("\(KBFormat.compactCount(node.fileCount)) files · \(KBFormat.bytes(node.allocatedBytes, units: byteUnitSystem))")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            if snapshot.isPartial {
                ProgressView().controlSize(.mini)
                Text("scanning…")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private var scanningPanel: some View {
        VStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Contents and largest files appear when the scan finishes")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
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
    }

    @ViewBuilder
    private func rightPanel(_ snapshot: KBDiskScanSnapshot) -> some View {
        if ui.disk.analyzerFocus == .denied {
            DeniedPathsList(paths: disk.deniedPaths)
                .frame(maxHeight: .infinity)
        } else if let node = disk.currentNode {
            if ui.disk.analyzerFocus == .folders {
                DiskChildrenTable(
                    node: node,
                    showHidden: disk.showHidden,
                    showPackageContents: disk.showPackageContents,
                    filter: ui.disk.analyzerFocus,
                    selection: selection,
                    onSelect: { disk.drillDown(to: $0) },
                    files: snapshot.files(in: node.path)
                )
                .frame(maxHeight: .infinity)
            } else {
                GeometryReader { proxy in
                    let available = max(0, proxy.size.height
                                           - DiskAnalyzerSplit.dividerHeight)
                    let largest = DiskAnalyzerSplit.clampedLargestHeight(
                        ui.disk.analyzerLargestFilesHeight,
                        availableHeight: available)
                    let children = max(0, available - largest)

                    VStack(spacing: 0) {
                        DiskChildrenTable(
                            node: node,
                            showHidden: disk.showHidden,
                            showPackageContents: disk.showPackageContents,
                            filter: ui.disk.analyzerFocus,
                            selection: selection,
                            onSelect: { disk.drillDown(to: $0) },
                            files: snapshot.files(in: node.path)
                        )
                        .frame(height: children)

                        DiskAnalyzerDivider(
                            availableHeight: available,
                            currentHeight: largest,
                            onResize: { ui.disk.analyzerLargestFilesHeight = $0 }
                        )
                        .frame(height: DiskAnalyzerSplit.dividerHeight)

                        DiskLargestFilesTable(files: snapshot.largestFiles,
                                              selection: selection)
                            .frame(height: largest)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func toggleFocus(_ newFocus: DiskAnalyzerFocus) {
        withAnimation(.snappy(duration: 0.2)) {
            ui.disk.analyzerFocus = ui.disk.analyzerFocus == newFocus ? .scanned : newFocus
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Analyze disk space", systemImage: "chart.pie")
        } description: {
            Text("Choose a folder or volume and scan it to see its largest folders and files.")
        } actions: {
#if APP_STORE
            Button("Choose Folder…") { chooseFolder() }
                .buttonStyle(.borderedProminent)
                .tint(AppSection.disk.tint)
#else
            Button("Scan Home Folder") {
                Task {
                    await disk.startScan(
                        path: FileManager.default.homeDirectoryForCurrentUser.path
                    )
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(AppSection.disk.tint)
#endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var deniedBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .foregroundStyle(.orange)
#if APP_STORE
            Text("\(disk.deniedPaths.count) paths are protected by macOS or outside the selected folder. Choose a wider folder to scan them.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Why?") {
                openWindow(id: AppStoreLimitationsWindow.id)
            }
            .buttonStyle(.link)
            .font(.system(size: 10))
#else
            Text("\(disk.deniedPaths.count) paths could not be read. Grant Full Disk Access to scan them.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Open Settings") {
                appModel.openFullDiskAccessSettings()
            }
            .buttonStyle(.link)
            .font(.system(size: 10))
#endif
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .fill(.regularMaterial)
        }
        .overlay {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .strokeBorder(.quaternary.opacity(0.5), lineWidth: 1)
        }
    }

    private func truncationMessage(_ snapshot: KBDiskScanSnapshot) -> String {
        var parts: [String] = []
        let truncation = snapshot.truncation
        if truncation.reasons.contains(.nodeLimit) {
            parts.append(String(
                localized: "The folder tree is limited to bound memory; files, folders, sizes and Largest files beyond it are still counted.",
                comment: "Disk analyzer truncation banner"))
        }
        if truncation.reasons.contains(.depthLimit) {
            parts.append(String(
                localized: "Folders deeper than the configured depth limit are not expanded, so their contents are not included in the totals.",
                comment: "Disk analyzer truncation banner"))
        }
        if truncation.reasons.contains(.cloudStorage) {
            parts.append(String(
                localized: "\(snapshot.cloud.skippedRootCount) cloud storage folders were skipped because their contents may not be stored on this Mac. Turn on Cloud to scan them.",
                comment: "Disk analyzer truncation banner"))
        }
        if truncation.reasons.contains(.cloudPlaceholders) {
            let skipped = snapshot.cloud.datalessFileCount
                + snapshot.cloud.datalessDirectoryCount
            parts.append(String(
                localized: "\(skipped) cloud placeholders were skipped because they are not downloaded.",
                comment: "Disk analyzer truncation banner"))
        }
        if truncation.reasons.contains(.cloudTimeout) {
            parts.append(String(
                localized: "Cloud storage stopped responding; \(snapshot.cloud.skippedDirectoryCount) folders were not expanded and their contents are not included.",
                comment: "Disk analyzer truncation banner"))
        }
        if truncation.reasons.contains(.networkMounts) {
            parts.append(String(
                localized: "\(snapshot.mounts.skippedNetworkCount) NAS volumes were skipped. Turn on NAS to scan them.",
                comment: "Disk analyzer truncation banner"))
        }
        if truncation.reasons.contains(.externalMounts) {
            parts.append(String(
                localized: "\(snapshot.mounts.skippedExternalCount) USB or external volumes were skipped. Turn on USB to scan them.",
                comment: "Disk analyzer truncation banner"))
        }
        return parts.joined(separator: " ")
    }

    private func banner(_ message: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(message)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .fill(.regularMaterial)
        }
        .overlay {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .strokeBorder(.quaternary.opacity(0.5), lineWidth: 1)
        }
    }

    private func volumeCapacity(for snapshot: KBDiskScanSnapshot) -> UInt64? {
        guard let volume = disk.volume(for: snapshot.root.path),
              let mount = volume.mountPoint,
              (snapshot.root.path as NSString).standardizingPath == mount else {
            return nil
        }
        return volume.sizeBytes
    }

    private func scan() {
        let path = pathDraft.wrappedValue
        Task { await disk.startScan(path: path) }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Scan"
#if APP_STORE
        if panel.runModal() == .OK, let url = panel.url {
            ui.disk.analyzerPathDraft = url.path
            Task { await disk.startScan(url: url) }
        }
#else
        panel.directoryURL = URL(fileURLWithPath: pathDraft.wrappedValue)
        if panel.runModal() == .OK, let url = panel.url {
            ui.disk.analyzerPathDraft = url.path
            Task { await disk.startScan(path: url.path) }
        }
#endif
    }
}

private struct DeniedPathsList: View {
    let paths: [String]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Denied paths")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                Text("\(paths.count) paths")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)

            Divider().opacity(0.5)

            if paths.isEmpty {
                ContentUnavailableView(
                    "No denied paths",
                    systemImage: "checkmark.shield",
                    description: Text("Every visited path could be read.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(paths, id: \.self) { path in
                    HStack(spacing: 8) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.orange)
                        Text(path)
                            .font(.system(size: 10, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(path)
                        Spacer(minLength: 6)
                        Button("Reveal") {
                            NSWorkspace.shared.activateFileViewerSelecting(
                                [URL(fileURLWithPath: path)]
                            )
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 9))
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        .background {
            RoundedRectangle(cornerRadius: KBTheme.cardRadius, style: .continuous)
                .fill(.regularMaterial)
        }
        .overlay {
            RoundedRectangle(cornerRadius: KBTheme.cardRadius, style: .continuous)
                .strokeBorder(.quaternary.opacity(0.5), lineWidth: 1)
        }
    }
}

/// Horizontal divider between the Analyzer's Contents and Largest files cards.
/// Modeled on `VolumePanelDivider` in DiskVolumesView.
private struct DiskAnalyzerDivider: View {
    let availableHeight: CGFloat
    let currentHeight: CGFloat
    let onResize: (CGFloat) -> Void

    @State private var startHeight: CGFloat?
    @State private var hovering = false

    var body: some View {
        ZStack {
            Color.clear
            Rectangle()
                .fill(hovering
                      ? Color.accentColor.opacity(0.8)
                      : Color.primary.opacity(0.18))
                .frame(height: 1)
            Capsule()
                .fill(hovering
                      ? Color.accentColor.opacity(0.9)
                      : Color.primary.opacity(0.22))
                .frame(width: 36, height: 3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .highPriorityGesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let base = startHeight ?? currentHeight
                    if startHeight == nil {
                        startHeight = currentHeight
                    }
                    // Largest files sits below the divider: dragging down shrinks it.
                    let candidate = base - value.translation.height
                    let next = DiskAnalyzerSplit.clampedLargestHeight(
                        candidate, availableHeight: availableHeight)
                    if next != currentHeight {
                        onResize(next)
                    }
                }
                .onEnded { _ in
                    startHeight = nil
                }
        )
        .onHover { inside in
            hovering = inside
            (inside ? NSCursor.resizeUpDown : NSCursor.arrow).set()
        }
        .onDisappear {
            NSCursor.arrow.set()
        }
        .help("Drag to resize the Analyzer tables")
        .accessibilityLabel("Resize Analyzer tables")
        .accessibilityHint("Drag up or down")
        .accessibilityValue(
            "\(Int((currentHeight / max(availableHeight, 1) * 100).rounded())) percent")
    }
}
