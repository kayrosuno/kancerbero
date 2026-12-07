import AppKit
import SwiftUI
import KancerberoCore

struct ApplicationsView: View {
    @Binding var tab: ApplicationsTab
    @Environment(ApplicationsModel.self) private var model
    @Environment(HomebrewModel.self) private var homebrew
    @Environment(AppModel.self) private var appModel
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

    private let appTint = Color(red: 0.20, green: 0.70, blue: 0.62)
    private let widgetTint = Color(red: 0.62, green: 0.42, blue: 0.95)
    private let pluginTint = Color(red: 0.33, green: 0.57, blue: 0.94)
    private let formulaTint = Color(red: 0.94, green: 0.56, blue: 0.18)
    private let caskTint = Color(red: 0.60, green: 0.45, blue: 0.90)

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

    /// Big, at-a-glance inventory totals beside the tab pills.
    @ViewBuilder
    private var sectionStats: some View {
        switch tab {
        case .inventory:
            if !model.bundles.isEmpty {
                SectionStatsStrip(
                    accent: AppSection.applications.tint,
                    stats: [
                        SectionStat(id: "apps", value: model.applicationCount,
                                    title: "Apps", systemImage: "app.dashed",
                                    tint: appTint),
                        SectionStat(id: "widgets", value: model.widgetCount,
                                    title: "Widgets",
                                    systemImage: "square.grid.2x2.fill",
                                    tint: widgetTint),
                        SectionStat(id: "plugins", value: model.pluginCount,
                                    title: "Plugins",
                                    systemImage: "puzzlepiece.extension",
                                    tint: pluginTint)
                    ]
                )
            }
        case .homebrew:
            if homebrew.packageCount > 0 {
                SectionStatsStrip(
                    accent: formulaTint,
                    stats: [
                        SectionStat(id: "packages", value: homebrew.packageCount,
                                    title: "Packages",
                                    systemImage: "square.stack.3d.up.fill",
                                    tint: AppSection.applications.tint),
                        SectionStat(id: "formulae", value: homebrew.formulaCount,
                                    title: "Formulae",
                                    systemImage: "terminal.fill",
                                    tint: formulaTint),
                        SectionStat(id: "casks", value: homebrew.caskCount,
                                    title: "Casks",
                                    systemImage: "shippingbox.fill",
                                    tint: caskTint),
                        SectionStat(id: "outdated", value: homebrew.outdatedCount,
                                    title: "Outdated",
                                    systemImage: "arrow.triangle.2.circlepath",
                                    tint: homebrew.outdatedCount > 0 ? .orange : .secondary)
                    ]
                )
            }
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            SectionHeader(
                title: "Applications",
                subtitle: "Apps, widgets & plugins"
            )

            HStack(alignment: .center, spacing: 12) {
                PillTabBar(selection: $tab, selectionAnimation: pillAnimation)
                Spacer(minLength: 8)
                sectionStats
                    .transition(.opacity)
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
                text: String(localized: "Privileged removal, system launchd items and other users' data are unavailable in the Mac App Store version.", comment: "Mac App Store limitation"))
#endif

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
                text: String(localized: "Homebrew integration is unavailable in the Mac App Store version: the sandbox cannot run brew or read /opt/homebrew.", comment: "Mac App Store limitation"))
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
            Text("Remove \(bundle?.name ?? String(localized: "item", comment: "Generic item name"))?")
                .font(.system(size: 20, weight: .semibold))
            Text("\(model.selectedLeftovers.count + 1) items · \(KBFormat.bytes(model.selectedBytes))")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)

            if running {
                Label("The application is running. Its process keeps running until you quit it; some containers may be recreated.",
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
                Label("Apple application: removing it may affect your Mac and requires administrator rights.",
                      systemImage: "exclamationmark.shield")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if helperOutdated {
                Label("The background helper is outdated or not connected; it will restart automatically before removing these items.",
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
        // The Finder convention: the trash sound belongs to the confirmation,
        // not to the outcome, so it plays once even if the move fails later.
        SystemSoundPlayer.playMoveToTrash()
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
                present(.message(String(
                    localized: "The background helper could not be restarted. Start it from System status and try again.",
                    comment: "Application removal error")))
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
                                         String(localized: "the root daemon is not connected",
                                                comment: "Application removal error")])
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

private struct SectionStat: Identifiable {
    let id: String
    let value: Int
    let title: LocalizedStringKey
    let systemImage: String
    let tint: Color
}

/// Large at-a-glance counters shown beside the tab pills. Each number keeps
/// its own tint while the container picks up the selected tab's accent.
private struct SectionStatsStrip: View {
    let accent: Color
    let stats: [SectionStat]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(Array(stats.enumerated()), id: \.element.id) { index, stat in
                if index > 0 {
                    Rectangle()
                        .fill(.quaternary.opacity(0.7))
                        .frame(width: 1, height: 30)
                }

                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: stat.systemImage)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(stat.tint)
                        Text(stat.value.formatted())
                            .font(.system(size: 22, weight: .semibold,
                                          design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                            .contentTransition(.numericText())
                    }
                    Text(stat.title)
                        .font(.system(size: 9, weight: .semibold))
                        .textCase(.uppercase)
                        .tracking(0.6)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(stat.value) \(stat.title)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.regularMaterial)
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: [accent.opacity(0.12), .clear],
                                     startPoint: .topLeading,
                                     endPoint: .bottomTrailing))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [accent.opacity(0.35),
                                 Color.primary.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
        .shadow(color: .black.opacity(0.06), radius: 10, y: 4)
        .accessibilityElement(children: .contain)
    }
}
