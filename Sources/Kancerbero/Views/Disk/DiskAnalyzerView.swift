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

    @State private var tableSnapshot: KBDiskScanSnapshot?
    @State private var listedFiles: [String: [KBDiskFile]] = [:]
    @State private var trashSelection: Set<String> = []
    @State private var trashedPaths: Set<String> = []
    @State private var pendingTrash: AnalyzerTrashRequest?
    @State private var trashError: String?
    @State private var trashErrorDialog: AnalyzerTrashError?
    @State private var pendingSelectionSwitch: PendingTrashSelection?

    var body: some View {
        VStack(spacing: 14) {
            controls

            if case .failed(let message) = disk.scanState {
                banner(message, icon: "exclamationmark.triangle.fill", tint: .orange)
            }

            if let trashError {
                trashErrorBanner(trashError)
                    .sheet(item: $trashErrorDialog) { error in
                        AnalyzerTrashErrorSheet(error: error) {
                            trashErrorDialog = nil
                        }
                    }
            }

            if disk.isScanning {
                progressCard
            }

            if let snapshot = disk.activeSnapshot {
                if snapshot.cancelled {
                    banner(String(localized: "Scan cancelled. Showing partial results.", comment: "Disk analyzer banner"),
                           icon: "stop.circle", tint: Color.secondary)
                }
                if !snapshot.isPartial {
                    let denied = !disk.deniedPaths.isEmpty
                    let cloudOnly = !snapshot.cancelled
                        && snapshot.truncation.treeTruncated
                        && snapshot.truncation.reasons.isSubset(
                            of: [.cloudStorage, .cloudPlaceholders, .cloudTimeout,
                                 .networkMounts, .externalMounts])
                    if (denied || cloudOnly) && !ui.disk.analyzerNoticesDismissed {
                        noticesBanner(snapshot, denied: denied, cloud: cloudOnly)
                    }
                    if !snapshot.cancelled, snapshot.truncation.treeTruncated,
                       !cloudOnly {
                        banner(truncationMessage(snapshot),
                               icon: "square.stack.3d.down.right",
                               tint: .yellow)
                    }
                }
                if !snapshot.isPartial, snapshot.mounts.rootCategory == .network {
                    banner("Scanning a network volume; this can be slow.",
                           icon: "wifi", tint: .orange)
                }
                panelSplit(panelSnapshot: disk.scanSnapshot ?? tableSnapshot) {
                    mapCard(snapshot)
                }
            } else {
                panelSplit(panelSnapshot: nil) {
                    emptyMapCard
                }
            }
        }
        .onChange(of: disk.isScanning) { _, scanning in
            if scanning {
                ui.disk.analyzerNoticesDismissed = false
                trashSelection = []
                trashedPaths = []
                pendingTrash = nil
                trashError = nil
                trashErrorDialog = nil
            }
        }
        .sheet(isPresented: Binding(
            get: { pendingTrash != nil },
            set: { if !$0 { pendingTrash = nil } }
        )) {
            if let request = pendingTrash {
                AnalyzerTrashConfirmSheet(
                    request: request,
                    byteUnitSystem: byteUnitSystem,
                    onCancel: { pendingTrash = nil },
                    onConfirm: {
                        pendingTrash = nil
                        Task { await performTrash(request) }
                    }
                )
            }
        }
        .confirmationDialog(
            "Clear the previous selection?",
            isPresented: Binding(
                get: { pendingSelectionSwitch != nil },
                set: { if !$0 { pendingSelectionSwitch = nil } }
            ),
            presenting: pendingSelectionSwitch
        ) { pending in
            Button("Clear and Select") {
                trashSelection = [pending.path]
                pendingSelectionSwitch = nil
            }
            Button("Cancel", role: .cancel) {
                pendingSelectionSwitch = nil
            }
        } message: { _ in
            Text("The checked items are in another folder. Selecting this item clears the previous selection.")
        }
        .task(id: disk.isScanning) {
            guard disk.isScanning else {
                tableSnapshot = disk.scanSnapshot
                return
            }
            while !Task.isCancelled && disk.isScanning {
                tableSnapshot = disk.activeSnapshot
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .task(id: fileListKey) {
            await loadListedFilesIfNeeded()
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
                scanPauseButton
                Button("Stop") { disk.cancelScan() }
                    .buttonStyle(.bordered)
                    .tint(.red)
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
                .frame(width: 280)
                .onSubmit { scan() }

            Button("Choose…") { chooseFolder() }
                .buttonStyle(.bordered)

            if disk.isScanning {
                scanPauseButton
                Button("Stop") { disk.cancelScan() }
                    .buttonStyle(.bordered)
                    .tint(.red)
            } else {
                Button("Scan") { scan() }
                    .buttonStyle(.borderedProminent)
                    .tint(AppSection.disk.tint)
            }
#endif

            scanTimeLabel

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

    @ViewBuilder
    private var scanTimeLabel: some View {
        if disk.isScanning {
            Text(scanDurationText(disk.scanProgress?.elapsed ?? 0))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
        } else if let snapshot = disk.scanSnapshot {
            Text("Total \(scanDurationText(snapshot.duration))")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
        }
    }

    private func scanDurationText(_ seconds: Double) -> String {
        if seconds >= 60 {
            let total = Int(seconds.rounded())
            return String(format: "%dm %02ds", total / 60, total % 60)
        }
        return String(format: "%.1f s", seconds)
    }

    private var scanPauseButton: some View {
        Button(disk.isScanPaused ? "Resume" : "Pause") {
            if disk.isScanPaused {
                disk.resumeScan()
            } else {
                disk.pauseScan()
            }
        }
        .buttonStyle(.bordered)
        .tint(disk.isScanPaused ? .green : .orange)
        .help(disk.isScanPaused ? "Continue the scan" : "Pause the scan")
    }

    private var progressCard: some View {
        HStack(spacing: 10) {
            if disk.isScanPaused {
                Image(systemName: "pause.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(disk.scanProgress?.path ?? disk.scanRootPath)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if disk.isScanPaused {
                    Text("Paused")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                } else if let progress = disk.scanProgress {
                    Text("\(KBFormat.compactCount(progress.files)) files · \(KBFormat.compactCount(progress.folders)) folders · \(KBFormat.bytes(progress.bytes, units: byteUnitSystem))")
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

            scanPauseButton
            Button("Stop") { disk.cancelScan() }
                .buttonStyle(.bordered)
                .tint(.red)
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

    private var focusBinding: Binding<DiskAnalyzerFocus> {
        Binding(get: { ui.disk.analyzerFocus },
                set: { ui.disk.analyzerFocus = $0 })
    }

    private func parentFolder(of path: String) -> String {
        (path as NSString).deletingLastPathComponent
    }

    private func toggleTrashSelection(_ path: String, _ checked: Bool) {
        if checked {
            if let existing = trashSelection.first,
               parentFolder(of: existing) != parentFolder(of: path) {
                pendingSelectionSwitch = PendingTrashSelection(path: path)
                return
            }
            trashSelection.insert(path)
        } else {
            trashSelection.remove(path)
        }
    }

    private func trashCandidates(for paths: Set<String>,
                                 in snapshot: KBDiskScanSnapshot) -> [AnalyzerTrashCandidate] {
        var items: [AnalyzerTrashCandidate] = []
        for path in paths {
            let name: String
            let size: UInt64
            if let node = snapshot.root.node(at: path) {
                name = node.name
                size = node.allocatedBytes
            } else if let file = snapshot.file(at: path)
                        ?? snapshot.largestFiles.first(where: { $0.path == path })
                        ?? listedFiles.values.flatMap({ $0 }).first(where: { $0.path == path }) {
                name = file.name
                size = file.allocatedBytes
            } else {
                name = (path as NSString).lastPathComponent
                size = 0
            }
            items.append(AnalyzerTrashCandidate(path: path, name: name, sizeBytes: size))
        }
        return items.sorted {
            $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
    }

    private func trashButtonTitle(in snapshot: KBDiskScanSnapshot) -> String {
        guard !trashSelection.isEmpty else { return "Move to Trash" }
        let items = trashCandidates(for: trashSelection, in: snapshot)
        let total = items.reduce(UInt64(0)) { $0 &+ $1.sizeBytes }
        return "Move to Trash (\(items.count) · \(KBFormat.bytes(total, units: byteUnitSystem)))"
    }

    private func requestTrash(in snapshot: KBDiskScanSnapshot) {
        let paths = trashSelection
        guard !paths.isEmpty else { return }
        pendingTrash = AnalyzerTrashRequest(
            items: trashCandidates(for: paths, in: snapshot))
    }

    private func performTrash(_ request: AnalyzerTrashRequest) async {
        var failed: [String] = []
        var removed: [String] = []
        for item in request.items {
            let path = item.path
            let error = await Task.detached(priority: .userInitiated) { () -> String? in
                do {
                    try FileManager.default.trashItem(
                        at: URL(fileURLWithPath: path), resultingItemURL: nil)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }.value
            if let error {
                failed.append("\(item.name): \(error)")
            } else {
                removed.append(path)
            }
        }
        if !removed.isEmpty {
            trashedPaths.formUnion(removed)
            SystemSoundPlayer.playMoveToTrash()
            if let selected = disk.selectedNodeID, removed.contains(selected) {
                disk.selectedNodeID = nil
            }
        }
        trashSelection = []
        if !failed.isEmpty {
            let message = failed.joined(separator: "\n")
            trashError = message
            trashErrorDialog = AnalyzerTrashError(message: message)
        }
    }

    private func trashErrorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "trash.slash.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 6)
            Button {
                trashError = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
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

    private var fileListKey: String? {
        guard let node = disk.currentNode else { return nil }
        return "\(node.path)|\(disk.isScanning)"
    }

    private func filesForTable(_ node: KBDiskNode,
                               snapshot: KBDiskScanSnapshot) -> [KBDiskFile] {
        let retained = snapshot.files(in: node.path)
        let limit = onDemandFileLimit
        let expected = min(node.directFileCount, limit)
        if !snapshot.isPartial, retained.count >= expected {
            return retained
        }
        return listedFiles[node.path] ?? retained
    }

    private var onDemandFileLimit: Int {
        max(1, disk.scanOptions.maxFilesRetainedPerDirectory)
    }

    private func loadListedFilesIfNeeded() async {
        guard let node = disk.currentNode,
              let snapshot = disk.activeSnapshot else { return }
        let retained = snapshot.files(in: node.path)
        let limit = onDemandFileLimit
        let expected = min(node.directFileCount, limit)
        if !snapshot.isPartial, retained.count >= expected { return }

        let path = node.path
        let files = await Task.detached(priority: .utility) {
            DiskScanner.directFiles(in: path, limit: limit)
        }.value
        guard !Task.isCancelled else { return }
        listedFiles = [path: files]
    }

    private func panelSplit<Left: View>(
        panelSnapshot: KBDiskScanSnapshot?,
        @ViewBuilder left: () -> Left
    ) -> some View {
        let leftContent = left()
        return GeometryReader { proxy in
            let available = max(0, proxy.size.width
                                - DiskAnalyzerPanelSplit.dividerWidth)
            let fraction = DiskAnalyzerPanelSplit.clampedFraction(
                ui.disk.analyzerRightFraction, availableWidth: available)
            let rightWidth = (available * fraction)
                .rounded(.toNearestOrAwayFromZero)
            let leftWidth = max(0, available - rightWidth)

            HStack(spacing: 0) {
                leftContent
                    .frame(width: leftWidth, height: proxy.size.height)

                PanelResizeDivider(
                    height: proxy.size.height,
                    width: DiskAnalyzerPanelSplit.dividerWidth,
                    fraction: fraction,
                    availableWidth: available,
                    accessibilityLabel: "Resize analyzer panels",
                    help: "Drag to resize the map and tables",
                    clamp: {
                        DiskAnalyzerPanelSplit.clampedFraction(
                            $0, availableWidth: available)
                    },
                    onResize: { ui.disk.analyzerRightFraction = $0 }
                )

                rightColumn(panelSnapshot: panelSnapshot)
                    .frame(width: rightWidth, height: proxy.size.height)
            }
            .frame(width: proxy.size.width, height: proxy.size.height,
                   alignment: .leading)
        }
    }

    private func rightColumn(panelSnapshot: KBDiskScanSnapshot?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            PillTabBar(selection: focusBinding)
            if let panelSnapshot {
                rightPanel(panelSnapshot)
            } else {
                scanningPanel
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func chipDetail(_ snapshot: KBDiskScanSnapshot) -> String {
        switch ui.disk.analyzerFocus {
        case .scanned:
            return String(localized: "\(KBFormat.bytes(snapshot.root.allocatedBytes, units: byteUnitSystem)) scanned",
                          comment: "Disk analyzer chip detail")
        case .files:
            return String(localized: "\(snapshot.root.fileCount.formatted()) files scanned",
                          comment: "Disk analyzer chip detail")
        case .folders:
            return String(localized: "\(snapshot.root.folderCount.formatted()) folders scanned",
                          comment: "Disk analyzer chip detail")
        case .denied:
            return String(localized: "\(snapshot.deniedPaths.count) denied paths",
                          comment: "Disk analyzer chip detail")
        }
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
                    },
                    excludedPaths: trashedPaths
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

            Text("\(KBFormat.bytes(snapshot.root.allocatedBytes, units: byteUnitSystem)) · \(snapshot.root.fileCount.formatted()) files · \(snapshot.root.folderCount.formatted()) folders")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)

            if snapshot.isPartial {
                if disk.isScanPaused {
                    Image(systemName: "pause.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text("paused")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.mini)
                    Text("scanning…")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private var scanningPanel: some View {
        VStack(spacing: 10) {
            if disk.isScanning && !disk.isScanPaused {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: disk.isScanPaused
                      ? "pause.circle" : "list.bullet.rectangle")
                    .font(.system(size: 22))
                    .foregroundStyle(.tertiary)
            }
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
            DeniedPathsList(paths: snapshot.isPartial
                            ? snapshot.deniedPaths : disk.deniedPaths)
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
                    files: filesForTable(node, snapshot: snapshot),
                    titleDetail: chipDetail(snapshot),
                    trashSelection: trashSelection,
                    trashButtonTitle: trashButtonTitle(in: snapshot),
                    excludedPaths: trashedPaths,
                    onToggleSelection: toggleTrashSelection,
                    onTrash: { requestTrash(in: snapshot) }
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
                            files: filesForTable(node, snapshot: snapshot),
                            titleDetail: chipDetail(snapshot),
                            trashSelection: trashSelection,
                            trashButtonTitle: trashButtonTitle(in: snapshot),
                            excludedPaths: trashedPaths,
                            onToggleSelection: toggleTrashSelection,
                            onTrash: { requestTrash(in: snapshot) }
                        )
                        .frame(height: children)

                        DiskAnalyzerDivider(
                            availableHeight: available,
                            currentHeight: largest,
                            onResize: { ui.disk.analyzerLargestFilesHeight = $0 }
                        )
                        .frame(height: DiskAnalyzerSplit.dividerHeight)

                        DiskLargestFilesTable(
                            files: snapshot.largestFiles,
                            selection: selection,
                            trashSelection: trashSelection,
                            trashButtonTitle: trashButtonTitle(in: snapshot),
                            excludedPaths: trashedPaths,
                            onToggleSelection: toggleTrashSelection,
                            onTrash: { requestTrash(in: snapshot) }
                        )
                        .frame(height: largest)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var emptyMapCard: some View {
        emptyState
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

    private func noticesBanner(_ snapshot: KBDiskScanSnapshot,
                               denied: Bool,
                               cloud: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                if denied {
                    noticeLine(icon: "lock.fill", tint: .orange,
                               text: deniedMessage)
                }
                if cloud {
                    noticeLine(icon: "icloud", tint: .blue,
                               text: truncationMessage(snapshot))
                }
            }
            Spacer(minLength: 6)
            if denied {
#if APP_STORE
                Button("Why?") {
                    openWindow(id: AppStoreLimitationsWindow.id)
                }
                .buttonStyle(.link)
                .font(.system(size: 10))
#else
                Button("Open Settings") {
                    appModel.openFullDiskAccessSettings()
                }
                .buttonStyle(.link)
                .font(.system(size: 10))
#endif
            }
            Button {
                ui.disk.analyzerNoticesDismissed = true
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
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

    private var deniedMessage: String {
#if APP_STORE
        String(localized: "\(disk.deniedPaths.count) paths are protected by macOS or outside the selected folder. Choose a wider folder to scan them.", comment: "Disk analyzer denied banner")
#else
        String(localized: "\(disk.deniedPaths.count) paths could not be read. Grant Full Disk Access to scan them.", comment: "Disk analyzer denied banner")
#endif
    }

    private func noticeLine(icon: String, tint: Color, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(text)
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


private struct AnalyzerTrashCandidate: Identifiable {
    let path: String
    let name: String
    let sizeBytes: UInt64

    var id: String { path }
}

private struct AnalyzerTrashRequest: Identifiable {
    let id = UUID()
    let items: [AnalyzerTrashCandidate]
}


private struct PendingTrashSelection: Identifiable {
    let path: String
    var id: String { path }
}


private struct AnalyzerTrashConfirmSheet: View {
    let request: AnalyzerTrashRequest
    let byteUnitSystem: KBByteUnitSystem
    let onCancel: () -> Void
    let onConfirm: () -> Void

    private var totalBytes: UInt64 {
        request.items.reduce(UInt64(0)) { $0 &+ $1.sizeBytes }
    }

    private var title: String {
        request.items.count == 1
            ? String(localized: "Move 1 item to the Trash?", comment: "Analyzer trash confirmation")
            : String(localized: "Move \(request.items.count) items to the Trash?", comment: "Analyzer trash confirmation")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))

            Text("\(request.items.count) items · \(KBFormat.bytes(totalBytes, units: byteUnitSystem)) total")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(request.items) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(item.path)
                                .font(.system(size: 11, design: .monospaced))
                                .fixedSize(horizontal: true, vertical: false)
                            Text(KBFormat.bytes(item.sizeBytes, units: byteUnitSystem))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                }
                .padding(10)
            }
            .frame(maxWidth: .infinity)
            .frame(height: min(max(CGFloat(request.items.count) * 20 + 24, 60), 320))
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.quaternary.opacity(0.25))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(.quaternary.opacity(0.5), lineWidth: 1)
            }

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Move to Trash", action: onConfirm)
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 600)
    }
}


private struct AnalyzerTrashError: Identifiable {
    let id = UUID()
    let message: String
}

private struct AnalyzerTrashErrorSheet: View {
    let error: AnalyzerTrashError
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Some items could not be moved to the Trash",
                  systemImage: "trash.slash.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.orange)

            ScrollView([.vertical, .horizontal]) {
                Text(error.message)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(10)
            }
            .frame(maxWidth: .infinity)
            .frame(height: min(max(CGFloat(error.message.split(separator: "\n").count) * 18 + 30, 80), 320))
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.quaternary.opacity(0.25))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(.quaternary.opacity(0.5), lineWidth: 1)
            }

            HStack {
                Spacer()
                Button("OK", action: onClose)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 600)
    }
}
