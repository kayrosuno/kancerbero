import AppKit
import SwiftUI
import KancerberoCore

struct ApplicationsView: View {
    @Binding var tab: ApplicationsTab
    @Environment(ApplicationsModel.self) private var model
    @Environment(AppModel.self) private var appModel
    @Environment(UIState.self) private var ui
    @AppStorage(KBPreferences.tabAnimationsKey)
    private var tabAnimations = KBPreferences.tabAnimationsDefault
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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

    private var pillAnimation: Animation? {
        KBPreferences.tabAnimation(stored: tabAnimations,
                                   reduceMotion: reduceMotion,
                                   duration: 0.28)
    }

    private var tabTransition: AnyTransition {
        KBPreferences.enabled(stored: tabAnimations, reduceMotion: reduceMotion)
            ? .opacity
            : .identity
    }

    var body: some View {
        VStack(spacing: 14) {
            CollapsibleSectionHeader(
                section: .applications,
                title: "Applications",
                subtitle: "Apps, widgets & plugins"
            )

            HStack(spacing: 12) {
                PillTabBar(selection: $tab, selectionAnimation: pillAnimation)
                Spacer(minLength: 8)
            }

            Group {
                switch tab {
                case .inventory:
                    inventoryContent
                case .homebrew:
                    homebrewContent
                }
            }
            .id(tab)
            .transition(tabTransition)
        }
        .padding(.horizontal, KBTheme.contentPadding)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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

    private var inventoryContent: some View {
        @Bindable var model = model
        return VStack(spacing: 14) {
#if APP_STORE
            AppStoreLimitationNotice(
                text: "Privileged removal, system launchd items and other users' data are unavailable in the Mac App Store version.")
#endif

            if !ui.cardsCollapsed(for: .applications) {
                summary
                    .transition(.opacity)
            }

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
        .task {
#if !APP_STORE
            appModel.refreshFullDiskAccess()
#endif
            if model.bundles.isEmpty {
                await model.refresh()
            }
        }
    }

    @ViewBuilder
    private var homebrewContent: some View {
#if APP_STORE
        VStack(spacing: 10) {
            AppStoreLimitationNotice(
                text: "Homebrew integration is unavailable in the Mac App Store version: "
                    + "the sandbox cannot run brew or read /opt/homebrew.")
            ContentUnavailableView(
                "Homebrew unavailable",
                systemImage: "shippingbox",
                description: Text("Use the Developer ID version to inspect Homebrew applications and packages."))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
#else
        HomebrewView()
#endif
    }

    // MARK: - Summary

    private var summary: some View {
        HStack(spacing: 8) {
            SummaryCard(
                title: "Applications",
                value: KBFormat.compactCount(model.visibleCount(of: .application)),
                caption: "installed apps",
                systemImage: "app.dashed",
                tint: Color(red: 0.20, green: 0.70, blue: 0.62),
                action: { toggleKind(.application) },
                isSelected: model.kindFilter.contains(.application),
                filterHint: "Toggle applications",
                helpText: "Applications: app bundles in /Applications and ~/Applications. "
                    + "Click to include or exclude them from the table.",
                singleLine: true
            )
            .frame(width: KBTheme.compactSummaryCardWidth)

            SummaryCard(
                title: "Widgets",
                value: KBFormat.compactCount(model.visibleCount(of: .widget)),
                caption: "widget extensions",
                systemImage: "square.grid.2x2.fill",
                tint: Color(red: 0.62, green: 0.42, blue: 0.95),
                action: { toggleKind(.widget) },
                isSelected: model.kindFilter.contains(.widget),
                filterHint: "Toggle widgets",
                helpText: "Widgets: widget extensions installed by applications. "
                    + "Click to include or exclude them from the table.",
                singleLine: true
            )
            .frame(width: KBTheme.compactSummaryCardWidth)

            SummaryCard(
                title: "Plugins",
                value: KBFormat.compactCount(model.visibleCount(of: .plugin)),
                caption: "plug-ins and panels",
                systemImage: "puzzlepiece.extension",
                tint: Color(red: 0.33, green: 0.57, blue: 0.94),
                action: { toggleKind(.plugin) },
                isSelected: model.kindFilter.contains(.plugin),
                filterHint: "Toggle plugins",
                helpText: "Plugins: plug-ins and extension panels installed by applications. "
                    + "Click to include or exclude them from the table.",
                singleLine: true
            )
            .frame(width: KBTheme.compactSummaryCardWidth)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
