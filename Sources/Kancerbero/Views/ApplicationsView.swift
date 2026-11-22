import AppKit
import SwiftUI
import KancerberoCore

struct ApplicationsView: View {
    @Environment(ApplicationsModel.self) private var model
    @Environment(AppModel.self) private var appModel
    @Environment(UIState.self) private var ui
    @State private var confirming = false
    @State private var confirmationDismissed = true
    @State private var pendingOutcome: TrashOutcome?
    @State private var resultMessage: String?
    @State private var failureReport: TrashFailureReport?
    @State private var isPreparingTrash = false

    private enum TrashOutcome {
        case message(String)
        case failure(TrashFailureReport)
    }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 14) {
            CollapsibleSectionHeader(
                section: .applications,
                title: "Applications",
                subtitle: "Apps, widgets & plugins"
            )

#if APP_STORE
            AppStoreLimitationNotice(
                text: "Privileged removal, system launchd items and other users' data are unavailable in the Mac App Store version.")
#endif

#if !APP_STORE
            if appModel.fullDiskAccess == .denied {
                fullDiskAccessBanner
            }
#endif

            if !ui.cardsCollapsed(for: .applications) {
                summary
                    .transition(.opacity)
            }

            controls

            HStack(spacing: 12) {
                ApplicationsTable(selection: $model.selectedPath)
                if model.selectedBundle != nil {
                    LeftoversPanel(onClose: { model.clearSelection() },
                                   onTrash: { requestConfirmation() })
                        .frame(minWidth: 380, idealWidth: 520, maxWidth: 600)
                        .transition(.move(edge: .trailing))
                }
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, KBTheme.contentPadding)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task {
#if !APP_STORE
            appModel.refreshFullDiskAccess()
#endif
            if model.bundles.isEmpty {
                await model.refresh()
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in
#if !APP_STORE
            appModel.refreshFullDiskAccess()
#endif
        }
        .sheet(isPresented: $confirming, onDismiss: {
            confirmationDismissed = true
            flushPendingOutcome()
        }) {
            confirmation
        }
        .sheet(item: $failureReport) { report in
#if APP_STORE
            TrashFailureSheet(report: report)
#else
            TrashFailureSheet(report: report) {
                appModel.openFullDiskAccessSettings()
            }
#endif
        }
        .alert("Removal finished", isPresented: Binding(
            get: { resultMessage != nil },
            set: { if !$0 { resultMessage = nil } }
        )) {
            Button("OK") { resultMessage = nil }
        } message: {
            Text(resultMessage ?? "")
        }
    }

    private var fullDiskAccessBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.orange)

            Text("Full Disk Access is off. Other apps' containers can't be removed "
                 + "until you enable it.")
                .font(.system(size: 11))
                .lineLimit(1)
                .truncationMode(.tail)
                .help(appModel.fullDiskAccessBannerDetail)

            Spacer(minLength: 6)

            Button("Open Full Disk Access") {
                appModel.openFullDiskAccessSettings()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
        .background {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .fill(Color.orange.opacity(0.08))
        }
        .overlay {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
        }
    }

    // MARK: - Summary

    private var summary: some View {
        LazyVGrid(columns: cardColumns, alignment: .leading, spacing: 8) {
            SummaryCard(
                title: "Applications",
                value: KBFormat.compactCount(model.visibleCount(of: .application)),
                caption: "installed apps",
                systemImage: "app.dashed",
                tint: Color(red: 0.20, green: 0.70, blue: 0.62),
                action: { toggleKind(.application) },
                isSelected: model.kindFilter.contains(.application),
                filterHint: "Toggle applications"
            )
            .hoverHelpPopover(
                "Applications: app bundles in /Applications and ~/Applications. "
                + "Click to include or exclude them from the table.")

            SummaryCard(
                title: "Widgets",
                value: KBFormat.compactCount(model.visibleCount(of: .widget)),
                caption: "widget extensions",
                systemImage: "square.grid.2x2.fill",
                tint: Color(red: 0.62, green: 0.42, blue: 0.95),
                action: { toggleKind(.widget) },
                isSelected: model.kindFilter.contains(.widget),
                filterHint: "Toggle widgets"
            )
            .hoverHelpPopover(
                "Widgets: widget extensions installed by applications. "
                + "Click to include or exclude them from the table.")

            SummaryCard(
                title: "Plugins",
                value: KBFormat.compactCount(model.visibleCount(of: .plugin)),
                caption: "plug-ins and panels",
                systemImage: "puzzlepiece.extension",
                tint: Color(red: 0.33, green: 0.57, blue: 0.94),
                action: { toggleKind(.plugin) },
                isSelected: model.kindFilter.contains(.plugin),
                filterHint: "Toggle plugins"
            )
            .hoverHelpPopover(
                "Plugins: plug-ins and extension panels installed by applications. "
                + "Click to include or exclude them from the table.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Three cards in a single row, capped at 140 pt so widening the window
    /// leaves free space on the right instead of stretching the cards.
    private var cardColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 120, maximum: 140),
                                  spacing: 8), count: 3)
    }

    private func toggleKind(_ kind: KBAppKind) {
        withAnimation(.snappy(duration: 0.2)) {
            var next = model.kindFilter
            if next.contains(kind) {
                next.remove(kind)
            } else {
                next.insert(kind)
            }
            model.kindFilter = next
        }
    }

    // MARK: - Controls

    private var controls: some View {
        HStack(spacing: 10) {
            MultiSelectChipBar(
                selection: scopeSelection,
                label: "Scope",
                options: [.system, .user],
                title: { $0.title },
                tint: { _ in AppSection.applications.tint }
            )

            Spacer(minLength: 8)

            if model.isScanning || model.isTrashing {
                ProgressView().controlSize(.small)
            }
            Button {
                Task { await model.refresh(force: true) }
            } label: {
                Label("Rescan", systemImage: "arrow.clockwise")
            }
            .disabled(model.isScanning || model.isTrashing)
        }
    }

    private var scopeSelection: Binding<Set<KBAppScope>> {
        Binding(
            get: { model.scopeFilter },
            set: { next in
                guard !next.isEmpty else { return }
                model.scopeFilter = next
            }
        )
    }

    private var daemonReady: Bool {
        appModel.daemonTrashClient != nil
            && appModel.daemonSupportsTrash
            && appModel.daemonIsRoot
    }

    // MARK: - Confirmation

    private var confirmation: some View {
        let bundle = model.selectedBundle
        let running = bundle.map { runningApplication(at: $0.path) } ?? false
        let privileged = model.selectedLeftovers.contains(where: \.requiresPrivilege)
        let appNeedsDaemon = bundle.map {
            !$0.isProtected && !FileManager.default.isWritableFile(atPath: $0.path)
        } ?? false
        let protectedAppData = model.selectedLeftovers.contains {
            $0.kind == .container || $0.kind == .groupContainer
                || $0.kind == .appScripts
        }
        let needsDaemon = privileged || appNeedsDaemon || protectedAppData
        let helperOutdated = needsDaemon && !daemonReady
        return VStack(alignment: .leading, spacing: 16) {
            Text("Remove \(bundle?.name ?? "item")?")
                .font(.system(size: 20, weight: .semibold))
            Text("\(model.selectedLeftovers.count + 1) items · \(KBFormat.bytes(model.selectedBytes))")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)

            if running {
                Label("The application is running. Its process keeps running until you quit it; "
                      + "some containers may be recreated.",
                      systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if privileged {
                Label("Some items live in a system location; the root daemon is required.",
                      systemImage: "lock.shield")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if bundle?.isApple == true, bundle?.isProtected == false {
                Label("Apple application: removing it may affect your Mac and "
                      + "requires administrator rights.",
                      systemImage: "exclamationmark.shield")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if helperOutdated {
                Label("The background helper is outdated or not connected; it will "
                      + "restart automatically before removing these items.",
                      systemImage: "arrow.clockwise")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if let bundle, !bundle.isProtected {
                        Text(bundle.path)
                    }
                    ForEach(model.selectedLeftovers) { item in
                        Text(item.path)
                    }
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 220)

            HStack {
                Spacer()
                Button("Cancel") { confirming = false }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isPreparingTrash)
                Button {
                    guard !isPreparingTrash else { return }
                    Task { await performTrash() }
                } label: {
                    Label(isPreparingTrash ? "Restarting helper…" : "Move to Trash",
                          systemImage: isPreparingTrash ? "arrow.clockwise" : "trash")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(model.isTrashing || isPreparingTrash)
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    private func runningApplication(at path: String) -> Bool {
        let target = URL(fileURLWithPath: path).standardizedFileURL.path
        return NSWorkspace.shared.runningApplications.contains {
            $0.bundleURL?.standardizedFileURL.path == target
        }
    }

    private func requestConfirmation() {
        confirmationDismissed = false
        confirming = true
    }

    private func present(_ outcome: TrashOutcome) {
        pendingOutcome = outcome
        flushPendingOutcome()
    }

    /// Presents only after the confirmation sheet has fully dismissed, so the
    /// alert or the report sheet is not dropped by SwiftUI.
    private func flushPendingOutcome() {
        guard !confirming, confirmationDismissed,
              let outcome = pendingOutcome else { return }
        pendingOutcome = nil
        switch outcome {
        case .message(let message):
            resultMessage = message
        case .failure(let report):
            failureReport = report
        }
    }

    private func performTrash() async {
        let bundle = model.selectedBundle
        let appNeedsDaemon = bundle.map {
            !$0.isProtected && !FileManager.default.isWritableFile(atPath: $0.path)
        } ?? false
        let privileged = model.selectedLeftovers.contains(where: \.requiresPrivilege)
        // Containers and app scripts are protected by macOS (TCC App Data) even
        // when the user owns them, so keep a daemon client ready for the retry.
        let protectedAppData = model.selectedLeftovers.contains {
            $0.kind == .container || $0.kind == .groupContainer
                || $0.kind == .appScripts
        }

        if appNeedsDaemon || privileged || protectedAppData,
           !daemonReady {
            isPreparingTrash = true
            await appModel.restartDaemonService()
            isPreparingTrash = false
            guard daemonReady else {
                confirming = false
                present(.message("The background helper could not be restarted. "
                    + "Start it from System status and try again."))
                return
            }
        }

        confirming = false
        // Re-read after the restart: the previous connection was replaced.
        let client = appModel.daemonTrashClient
        let results = await model.trashSelected { items in
            guard let client else {
                throw NSError(domain: "kancerbero.apps", code: 1,
                              userInfo: [NSLocalizedDescriptionKey:
                                         "the root daemon is not connected"])
            }
            return try client.trashItems(items)
        }

        guard !results.isEmpty else { return }

        let failed = results.filter { !$0.ok }
        guard !failed.isEmpty else {
            present(.message("Moved \(results.count) items to the Trash."))
            return
        }

        let permissionDenied = failed.contains {
            $0.code == KBTrashError.permissionCode
                && isProtectedAppDataPath($0.path)
        }
        if permissionDenied {
            appModel.noteFullDiskAccessDenied()
        }
#if APP_STORE
        let guidance: String? = nil
#else
        let guidance = permissionDenied ? appModel.fullDiskAccessAlertGuidance : nil
#endif
        present(.failure(TrashFailureReport(results: results,
                                            fullDiskAccessGuidance: guidance)))
    }

    private func isProtectedAppDataPath(_ path: String) -> Bool {
        let item = KBPathPolicy.normalized(path)
        let home = KBPathPolicy.normalized(NSHomeDirectory())
        return item.hasPrefix(home + "/Library/Containers/")
            || item.hasPrefix(home + "/Library/Group Containers/")
            || item.hasPrefix(home + "/Library/Application Scripts/")
            || item.hasPrefix("/Library/Containers/")
    }
}
