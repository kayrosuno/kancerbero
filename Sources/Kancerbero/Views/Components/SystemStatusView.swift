import AppKit
import KancerberoFilterContract
import ServiceManagement
import SwiftUI

/// Identifier of the window scene that hosts `SystemStatusView`.
enum SystemStatusWindow {
    static let id = "system-status"
}

/// Status checklist shown from the Local/Daemon indicators in the sidebar and
/// status bar. Its actions only use public SMAppService/AppKit APIs and the
/// existing AppModel helpers; it never executes sudo commands.
struct SystemStatusView: View {
    @Environment(AppModel.self) private var model
    @Environment(FilterModel.self) private var filter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var colorScheme

    @State private var showRepairConfirmation = false
    @State private var guide: ActivationGuide?

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            rail
                .frame(width: 190, alignment: .topLeading)
                .padding(.leading, 18)
                .padding(.top, 18)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    contentHeader
                    if showsUpdateTip {
                        updateTip
                    }
                    overallBanner
                    if let error = model.serviceError {
                        errorText(error)
                    }
                    checklist
                    if showsSetupSteps {
                        setupSteps
                    }
                }
                .padding(18)
            }
            .scrollIndicators(.visible)
        }
        .background {
            // Designed backdrop instead of the default window background: it
            // gives the elevated cards a stable surface to stand on.
            LinearGradient(
                colors: colorScheme == .dark
                    ? [Color(red: 0.075, green: 0.08, blue: 0.095),
                       Color(red: 0.025, green: 0.027, blue: 0.035)]
                    : [Color(red: 0.97, green: 0.973, blue: 0.98),
                       Color(red: 0.92, green: 0.925, blue: 0.94)],
                startPoint: .top,
                endPoint: .bottom)
            .ignoresSafeArea()
        }
        .frame(minWidth: 1080, idealWidth: 1180, minHeight: 620, maxHeight: .infinity)
        .onAppear {
            model.refreshServiceStatus()
            model.refreshMenuBarServiceStatus()
#if !APP_STORE
            model.refreshFullDiskAccess(force: true)
#endif
            // Refresh without erasing a pending approval or activation error;
            // the controller preserves those transient states.
            Task {
                await filter.refreshActivationState()
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in
#if !APP_STORE
            model.refreshFullDiskAccess()
#endif
            model.refreshServiceStatus()
            model.refreshMenuBarServiceStatus()
            Task {
                await filter.refreshActivationState(recheckPending: true)
            }
        }
        .sheet(item: $guide) { guide in
            ActivationGuideView(guide: guide)
                .environment(model)
                .environment(filter)
        }
        .confirmationDialog(repairConfirmationTitle,
                            isPresented: $showRepairConfirmation,
                            titleVisibility: .visible) {
            Button(repairConfirmationActionTitle) {
                Task { await performRepair() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(repairConfirmationMessage)
        }
    }

    private var repairConfirmationTitle: LocalizedStringKey {
#if APP_STORE
        return "Repair background services?"
#else
        return "Repair background service?"
#endif
    }

    private var repairConfirmationActionTitle: LocalizedStringKey {
#if APP_STORE
        return "Repair"
#else
        return "Unregister and re-register"
#endif
    }

    private var repairConfirmationMessage: LocalizedStringKey {
#if APP_STORE
        return "This re-registers the menu bar login item and requests the network extension activation again. macOS may ask you to approve Kancerbero again in Login Items & Extensions."
#else
        return "This removes and re-adds the background helper. macOS may ask you to approve Kancerbero again in Login Items. Privileged data will pause until it is approved."
#endif
    }

    @MainActor
    private func performRepair() async {
#if APP_STORE
        if model.menuBarHelperPresent {
            await model.repairMenuBarService()
        }
        if filter.controller.isSupported {
            await filter.repairExtension()
        }
        model.refreshMenuBarServiceStatus()
#else
        await model.repairDaemonService()
        model.refreshMenuBarServiceStatus()
#endif
    }

    // MARK: - Header and overview

    /// Left rail: logo, identity, bundled versions, component indicators and
    /// the troubleshooting actions.
    private var rail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                AppLogoView(size: 128)
                Text("System status")
                    .font(.system(size: 20, weight: .semibold, design: .rounded))

                railVersions

#if APP_STORE
                AppStoreLimitationNotice(
                    text: AppStoreLimitations.sandboxedBuildNotice)
#endif

                VStack(alignment: .leading, spacing: 6) {
                    railChip(railDaemonLabel, tint: railDaemonTint)
                    railChip(filter.filterHealth.shortLabel,
                             tint: filter.filterHealth.tint)
                }
                .padding(.top, 2)

                railTroubleshooting
            }
            .padding(.bottom, 18)
        }
    }

    private var railTroubleshooting: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader("Troubleshooting")

            VStack(spacing: 4) {
                primaryActionButton

                if primaryRailAction != .openLoginItems {
                    railAction("Open Login Items") {
                        model.openLoginItemsSettings()
                    }
                    .disabled(model.serviceActionInFlight
                              || model.menuBarServiceActionInFlight)
                }

                if showsExplicitRepair {
                    railAction("Repair…") {
                        showRepairConfirmation = true
                    }
                    .help(repairActionHelp)
                }

#if !APP_STORE
                railAction("Retry connection") {
                    model.retryDaemonConnection()
                }
                .disabled(!canRetryConnection)
#endif

                railAction("Refresh status") {
                    model.refreshServiceStatus()
                    model.refreshMenuBarServiceStatus()
#if !APP_STORE
                    model.refreshFullDiskAccess(force: true)
#endif
                    Task {
                        await filter.refreshActivationState(recheckPending: true)
                    }
                }

                railAction("Setup guide…") {
                    SetupLaunch.pendingOrigin = .manual
                    openWindow(id: SetupWindow.id)
                }

                railAction("Open logs folder") {
                    KBLog.revealInFinder()
                }

                railAction("Reveal app in Finder") {
                    model.revealAppInFinder()
                }

                if !model.appIsInApplications {
                    railAction("Open Applications folder") {
                        model.openApplicationsFolder()
                    }
                }

                if model.serviceActionInFlight
                    || model.menuBarServiceActionInFlight
                    || filter.controller.isActivating {
                    ProgressView().controlSize(.small)
                }
            }

#if APP_STORE
            Text("Repair re-registers the menu bar login item and requests the network extension activation again. macOS may ask you to approve Kancerbero again in Login Items & Extensions.")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !model.appIsInApplications || !model.menuBarHelperPresent {
                Text("Kancerbero cannot reinstall itself. Quit it, replace Kancerbero.app in /Applications with a complete signed build, reopen it, then repair.")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
#else
            Text("Repair removes and re-adds the background helper. macOS may ask you to approve Kancerbero again in Login Items; privileged data pauses until it is approved.")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !model.appIsInApplications
                || !model.daemonHelperPresent
                || !model.daemonPlistPresent
                || model.serviceStatus == .notFound {
                Text("Kancerbero cannot reinstall itself. Quit it, replace Kancerbero.app in /Applications with a complete signed build, reopen it, then repair the background service.")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
#endif
        }
    }

    private var repairActionHelp: String {
#if APP_STORE
        return String(localized: "Re-register the menu bar login item and request the network extension activation again; macOS may ask for approval again.", comment: "System status help")
#else
        return String(localized: "Remove and re-add the background helper; macOS may ask for approval again.", comment: "System status help")
#endif
    }

    /// Full-width rail button: compact enough for the 190 pt panel and easy to
    /// scan as a vertical action list.
    @ViewBuilder
    private func railAction(_ title: LocalizedStringKey,
                            prominent: Bool = false,
                            action: @escaping () -> Void) -> some View {
        if prominent {
            Button(action: action) {
                railActionLabel(title)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .help(title)
        } else {
            Button(action: action) {
                railActionLabel(title)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(title)
        }
    }

    private func railActionLabel(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Versions shipped inside the app bundle, moved into the side panel.
    private var railVersions: some View {
        VStack(alignment: .leading, spacing: 5) {
            sectionHeader("Versions in App Bundle")
            railVersionRow(icon: "app.badge",
                           label: "Kancerbero",
                           value: model.appVersion)
#if APP_STORE
            // The sandboxed build ships no daemon; show that instead of the
            // version of a component the bundle does not contain.
            railVersionRow(icon: "gearshape.2.fill",
                           label: "Daemon",
                           value: String(localized: "Not included", comment: "System status"))
#else
            railVersionRow(icon: "gearshape.2.fill",
                           label: "Daemon",
                           value: model.bundledDaemonVersion)
#endif
            railVersionRow(icon: "shield.lefthalf.filled",
                           label: "Filter",
                           value: model.embeddedFilterVersion)
        }
    }

    private func railVersionRow(icon: String, label: LocalizedStringKey, value: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
                .frame(width: 12)
            Text(label)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .help("\(label): \(value)")
    }

    private func railChip(_ text: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
        }
        .help(text)
    }

    private var railDaemonLabel: String {
#if APP_STORE
        return String(localized: "App Store · Sandboxed", comment: "System status rail")
#else
        guard model.usingDaemon else {
            return String(localized: "Local mode", comment: "System status rail")
        }
        return model.daemonIsRoot
            ? String(localized: "Daemon root", comment: "System status rail")
            : String(localized: "Daemon user", comment: "System status rail")
#endif
    }

    private var railDaemonTint: Color {
#if APP_STORE
        // No daemon in this build: neutral information, not a warning.
        return .blue
#else
        if model.usingDaemon {
            return model.daemonIsRoot ? .green : .orange
        }
        return .orange
#endif
    }

    private var contentHeader: some View {
        HStack(spacing: 8) {
            sectionHeader("Overview")
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain)
            .help("Close")
        }
    }

    /// Shown while either the daemon or the network extension is inactive or
    /// running a build different from the one bundled in this app.
    private var showsUpdateTip: Bool {
#if APP_STORE
        return false
#else
        // Do not hide the tip for transient reconnect attempts: the daemon and
        // filter retry loops flip `isConnecting` periodically while the
        // component is still inactive, which used to make the banner blink.
        let daemonInactive = !model.usingDaemon
        let daemonMismatch = model.usingDaemon
            && (model.daemonBuild != model.bundledDaemonBuild
                || model.daemonVersion != model.bundledDaemonVersion)
        let filterInactive = filter.filterHealth != .running
        let filterMismatch = filter.extensionNeedsUpdate
            || (filter.isConnected && !filter.extensionIsCurrent)
        return daemonInactive || daemonMismatch || filterInactive || filterMismatch
#endif
    }

    private var updateTip: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lightbulb.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text("Tip")
                    .font(.system(size: 13, weight: .semibold))
                Text("If the daemon or the network extension is not running, or its version does not match the app, try turning both off and then on again in System Settings → General → Login Items & Extensions: disable and re-enable Kancerbero under Allow in the Background and Kancerbero Filter under Network Extensions. This usually fixes most problems after an update.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Button("Open Login Items") {
                model.openLoginItemsSettings()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .fill(Color.orange.opacity(0.10))
        }
        .overlay {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }

    private var overallBanner: some View {
        let state = overallState
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: state.level.icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(state.level.color)
            VStack(alignment: .leading, spacing: 3) {
                Text(state.title)
                    .font(.system(size: 13, weight: .semibold))
                Text(state.message)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            if let actionTitle = state.actionTitle, let action = state.action {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            if model.serviceActionInFlight
                || model.menuBarServiceActionInFlight
                || model.isConnectingToDaemon
                || filter.controller.isActivating {
                ProgressView().controlSize(.small)
            }
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .fill(state.level.color.opacity(0.10))
        }
        .overlay {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .strokeBorder(state.level.color.opacity(0.35), lineWidth: 1)
        }
    }

    private var overallState: OverallState {
#if APP_STORE
        // No background service exists in this build, so never report it as
        // missing. The filter still works here and keeps its own warnings.
        if let filterProblem = filterComponentState {
            return filterProblem
        }
        return OverallState(
            level: .info,
            title: String(localized: "Mac App Store version", comment: "System status"),
            message: AppStoreLimitations.sandboxedBuildNotice,
            actionTitle: String(localized: "Why?", comment: "System status"),
            action: { openWindow(id: AppStoreLimitationsWindow.id) })
#else
        if !model.daemonHelperPresent || !model.daemonPlistPresent {
            return OverallState(
                level: .error,
                title: String(localized: "Background helper missing", comment: "System status"),
                message: String(localized: "This app bundle is incomplete. Replace it with a complete signed build in /Applications.", comment: "System status"))
        }
        if model.serviceStatus == .notFound {
            return OverallState(
                level: .error,
                title: String(localized: "Background service unavailable", comment: "System status"),
                message: String(localized: "macOS cannot find the service registration. Repair it or reinstall a signed, notarized build.", comment: "System status"))
        }
        if model.serviceStatus == .requiresApproval {
            return OverallState(
                level: .warning,
                title: String(localized: "Approval required", comment: "System status"),
                message: String(localized: "Allow Kancerbero in System Settings → General → Login Items & Extensions → Allow in the Background.", comment: "System status"))
        }
        if model.serviceNeedsApproval {
            return OverallState(
                level: .error,
                title: String(localized: "Background item disabled", comment: "System status"),
                message: model.serviceError
                    ?? String(localized: "macOS has disabled the background item. Enable Kancerbero in Login Items and try again.", comment: "System status"),
                actionTitle: String(localized: "Open Login Items", comment: "System status"),
                action: { model.openLoginItemsSettings() })
        }
        if model.serviceStatus == .enabled && model.isConnectingToDaemon {
            return OverallState(
                level: .info,
                title: String(localized: "Connecting to background service", comment: "System status"),
                message: String(localized: "The service is registered. Waiting for the daemon to answer.", comment: "System status"))
        }
        if model.serviceStatus == .enabled && !model.usingDaemon {
            if model.daemonProcessRunning {
                let handshake = model.daemonConnectionError
                    ?? String(localized: "Try Retry connection.", comment: "System status")
                return OverallState(
                    level: .warning,
                    title: String(localized: "Daemon not answering", comment: "System status"),
                    message: String(localized: "The background helper process is running but the XPC handshake failed. \(handshake)", comment: "System status"))
            }
            return OverallState(
                level: .error,
                title: String(localized: "Service registered, daemon not running", comment: "System status"),
                message: String(localized: "macOS has the service registered but is not launching the daemon. This usually means its code signature was rejected (AMFI launch constraint). Install the signed, notarized build and use Repair.", comment: "System status"))
        }
        // A healthy daemon is not the whole story: a missing or inactive
        // network extension is a degraded system, so it must not be reported as
        // a green "Full access".
        if let filterProblem = filterComponentState {
            return filterProblem
        }
        if model.usingDaemon && model.daemonIsRoot {
            return OverallState(
                level: .ok,
                title: String(localized: "Full access", comment: "System status"),
                message: String(localized: "The background daemon is connected. Other users' processes, sockets and system services are available.", comment: "System status"))
        }
        if model.isRoot {
            return OverallState(
                level: .ok,
                title: String(localized: "Full access (root)", comment: "System status"),
                message: String(localized: "Kancerbero is running as root; all users' data is available without the background daemon.", comment: "System status"))
        }
        if model.usingDaemon {
            return OverallState(
                level: .warning,
                title: String(localized: "Limited daemon access", comment: "System status"),
                message: String(localized: "The daemon is connected but is not running as root. Some protected data stays restricted.", comment: "System status"))
        }
        return OverallState(
            level: .warning,
            title: String(localized: "Running in local mode", comment: "System status"),
            message: String(localized: "Kancerbero can only see your user's processes and sockets. Enable and approve the background service for full access.", comment: "System status"))
#endif
    }

    /// Overall state contributed by the network filter. Returns `nil` when the
    /// filter is running or was deliberately disabled, so the daemon's access
    /// state stays visible.
    private var filterComponentState: OverallState? {
        switch filter.filterHealth {
        case .configuredNotRunning:
            return OverallState(
                level: .warning,
                title: String(localized: "Network extension not active", comment: "System status"),
                message: String(localized: "The filter is configured in macOS, but the network extension is not running. Turn on Kancerbero Filter in System Settings → General → Login Items & Extensions → Network Extensions.", comment: "System status"),
                actionTitle: String(localized: "How to activate…", comment: "System status"),
                action: { guide = .networkExtension })
        case .requiresApproval, .notInstalled:
            return OverallState(
                level: .warning,
                title: String(localized: "Network extension not active", comment: "System status"),
                message: String(localized: "Install and approve the network extension in System Settings → General → Login Items & Extensions → Network Extensions.", comment: "System status"),
                actionTitle: String(localized: "How to activate…", comment: "System status"),
                action: { guide = .networkExtension })
        case .failed(let message):
            return OverallState(
                level: .warning,
                title: String(localized: "Network extension unavailable", comment: "System status"),
                message: [message, filter.controller.failureGuidance]
                    .compactMap { $0 }
                    .joined(separator: " "),
                actionTitle: String(localized: "How to activate…", comment: "System status"),
                action: { guide = .networkExtension })
        case .unsupported:
            return OverallState(
                level: .warning,
                title: String(localized: "Network extension unavailable", comment: "System status"),
                message: String(localized: "This build cannot host the filter system extension. Use a signed, notarized build installed in /Applications.", comment: "System status"),
                actionTitle: String(localized: "How to activate…", comment: "System status"),
                action: { guide = .networkExtension })
        case .activating:
            return OverallState(
                level: .info,
                title: String(localized: "Activating network extension", comment: "System status"),
                message: String(localized: "Waiting for macOS to activate the system extension.", comment: "System status"))
        case .running, .disabled:
            return nil
        }
    }

    // MARK: - Checklist

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 10) {
            card("Application",
                 version: model.appVersion,
                 versionLevel: model.appIsInApplications ? .ok : .info,
                 versionIsRunning: true) {
                columns {
                    cardColumn {
                        helperRow
                    }
                    cardColumn {
                        applicationRow
                    }
                }
            }

            card("Background Services",
                 version: backgroundVersion,
                 versionLevel: backgroundVersionLevel,
                 versionIsRunning: model.usingDaemon,
                 versionWarning: backgroundVersionMismatch
                     ? String(localized: "Different from bundle", comment: "System status")
                     : nil,
                 versionWarningHelp: backgroundVersionWarningHelp,
                 headerActionTitle: daemonToggleTitle,
                 headerActionDisabled: daemonToggleDisabled,
                 headerAction: daemonToggleAction) {
#if APP_STORE
                // The daemon is not part of this build: one informational row
                // instead of registration/approval/process errors. The menu bar
                // login item is embedded and still reports its real state.
                columns {
                    cardColumn {
                        serviceRow
                    }
                    cardColumn {
                        menuBarRow
                    }
                }
#else
                columns {
                    cardColumn {
                        serviceRow
                        connectionRow
                    }
                    cardColumn {
                        approvalRow
                        daemonProcessRow
                        menuBarRow
                        if model.daemonProcessesIncomplete {
                            processDataRow
                        }
                    }
                }
#endif
            }

            card("Network Filter",
                 version: filterRunningVersion,
                 versionLevel: filterVersionLevel,
                 versionIsRunning: filter.isConnected,
                 versionWarning: filterVersionMismatch
                     ? String(localized: "Different from bundle", comment: "System status")
                     : nil,
                 versionWarningHelp: filterVersionWarningHelp,
                 headerTint: filter.filterHealth == .running ? nil : .blue,
                 headerActionTitle: filterToggleTitle,
                 headerActionDisabled: filterToggleDisabled,
                 headerAction: filterToggleAction) {
                cardColumn {
                    filterExtensionRow
                    filterConfigurationRow
                }
            }

            card("Data Access") {
                columns {
                    cardColumn {
                        dataCollectionRow
                        privilegedRow
                    }
                    cardColumn {
                        trafficAttributionRow
#if !APP_STORE
                        fullDiskAccessRow
#endif
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func card<Content: View>(_ title: LocalizedStringKey,
                                     version: String? = nil,
                                     versionLevel: StatusLevel = .info,
                                     versionIsRunning: Bool = true,
                                     versionWarning: String? = nil,
                                     versionWarningHelp: String? = nil,
                                     headerTint: Color? = nil,
                                     headerActionTitle: String? = nil,
                                     headerActionDisabled: Bool = false,
                                     headerAction: (() -> Void)? = nil,
                                     @ViewBuilder content: () -> Content) -> some View {
        // Cards without a running version (Data Access) get the accent tint.
        // The Network Filter card overrides its header band with blue while
        // the filter is not actually running.
        let tint = headerTint ?? (version == nil ? Color.accentColor : versionLevel.color)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                sectionHeader(title)
                Spacer(minLength: 8)
                if let versionWarning {
                    versionWarningBadge(versionWarning, help: versionWarningHelp ?? versionWarning)
                }
                if let headerActionTitle, let headerAction {
                    Button(headerActionTitle, action: headerAction)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(headerActionDisabled)
                        .fixedSize()
                }
                if let version {
                    versionBadge(version, level: versionLevel, isRunning: versionIsRunning)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background {
                LinearGradient(
                    colors: [tint.opacity(colorScheme == .dark ? 0.26 : 0.16),
                             tint.opacity(colorScheme == .dark ? 0.10 : 0.05)],
                    startPoint: .leading,
                    endPoint: .trailing)
            }
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(tint.opacity(colorScheme == .dark ? 0.22 : 0.12))
                    .frame(height: 0.5)
            }

            VStack(alignment: .leading, spacing: 8) {
                content()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                    .fill(cardFill)
                // Soft accent glow in the corner so the surface reads as lit.
                RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                    .fill(RadialGradient(
                        colors: [Color.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.06),
                                 .clear],
                        center: .topLeading,
                        startRadius: 0,
                        endRadius: 300))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .strokeBorder(cardStroke, lineWidth: 1)
        }
        .compositingGroup()
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.60 : 0.12),
                radius: 14, x: 0, y: 7)
    }

    /// Elevated, opaque surface that stands out from the window background in
    /// both appearances: a lighter top, a deeper base and a bright hairline.
    private var cardFill: LinearGradient {
        LinearGradient(
            colors: colorScheme == .dark
                ? [Color(red: 0.21, green: 0.22, blue: 0.25),
                   Color(red: 0.145, green: 0.15, blue: 0.175)]
                : [Color.white,
                   Color(red: 0.955, green: 0.96, blue: 0.97)],
            startPoint: .top,
            endPoint: .bottom)
    }

    private var cardStroke: LinearGradient {
        LinearGradient(
            colors: colorScheme == .dark
                ? [Color.white.opacity(0.40), Color.white.opacity(0.12)]
                : [Color.black.opacity(0.16), Color.black.opacity(0.06)],
            startPoint: .top,
            endPoint: .bottom)
    }

    /// Compact capsule that carries the running version next to a card title.
    /// It sits on the tinted title band, so the fill is neutral and the level
    /// color stays in the dot and the digits.
    private func versionBadge(_ text: String, level: StatusLevel,
                              isRunning: Bool = true) -> some View {
        let display = isRunning
            ? String(localized: "Running version \(text)", comment: "System status")
            : text
        return HStack(spacing: 4) {
            Circle()
                .fill(level.color)
                .frame(width: 5, height: 5)
            Text(display)
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(level.color)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(Color(nsColor: .controlBackgroundColor)
            .opacity(colorScheme == .dark ? 0.70 : 0.85), in: Capsule())
        .overlay {
            Capsule().strokeBorder(
                Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08),
                lineWidth: 0.5)
        }
        .accessibilityLabel(Text(verbatim: display))
    }

    private func versionWarningBadge(_ text: String, help: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 8, weight: .semibold))
            Text(text)
                .font(.system(size: 9, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(.orange)
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background {
            Capsule().fill(Color.orange.opacity(colorScheme == .dark ? 0.20 : 0.12))
        }
        .overlay {
            Capsule().strokeBorder(Color.orange.opacity(0.45), lineWidth: 0.5)
        }
        .fixedSize()
        .help(Text(verbatim: help))
        .accessibilityLabel(Text(verbatim: "\(text). \(help)"))
    }

    private var applicationRow: some View {
        let inApplications = model.appIsInApplications
        let location = Bundle.main.bundleURL.deletingLastPathComponent().lastPathComponent
        return statusRow(
            inApplications ? .ok : .info,
            title: String(localized: "Application", comment: "System status"),
            value: inApplications
                ? String(localized: "Running", comment: "System status")
                : String(localized: "Development build", comment: "System status"),
            detail: inApplications
                ? String(localized: "Installed in /Applications.", comment: "System status")
                : String(localized: "Development build in \(location).\nInstall in /Applications for production use.", comment: "System status"),
            actionTitle: inApplications
                ? nil
                : String(localized: "Reveal", comment: "System status"),
            action: { model.revealAppInFinder() }
        )
        .help(model.appBundlePath)
    }

    /// Version reported by the daemon process through the XPC handshake.
    private var backgroundVersion: String {
#if APP_STORE
        return String(localized: "Not included", comment: "System status")
#else
        return model.usingDaemon
            ? (model.daemonVersion ?? String(localized: "unknown", comment: "System status"))
            : String(localized: "Not running", comment: "System status")
#endif
    }

    private var backgroundVersionLevel: StatusLevel {
#if APP_STORE
        return .info
#else
        guard model.usingDaemon else { return .warning }
        return model.daemonIsRoot ? .ok : .warning
#endif
    }

    /// Version reported by the running system extension.
    private var filterRunningVersion: String {
        filter.isConnected
            ? (filter.status?.version ?? String(localized: "unknown", comment: "System status"))
            : String(localized: "Not running", comment: "System status")
    }

    private var filterVersionLevel: StatusLevel {
        if filter.isConnected { return .ok }
        if case .failed = filter.filterHealth { return .error }
        return .warning
    }

    private var backgroundVersionMismatch: Bool {
        guard model.usingDaemon else { return false }
        return model.daemonBuild != model.bundledDaemonBuild
            || model.daemonVersion != model.bundledDaemonVersion
    }

    private var backgroundVersionWarningHelp: String? {
        guard backgroundVersionMismatch else { return nil }
        return String(localized: "Bundled version \(model.bundledDaemonVersion) (build \(model.bundledDaemonBuild))",
                      comment: "System status")
    }

    private var filterVersionMismatch: Bool {
        guard filter.isConnected else { return false }
        if !filter.extensionIsCurrent { return true }
        if let runningBuild = filter.runningExtensionBuild,
           runningBuild != FilterVersion.expectedBuild {
            return true
        }
        return filterRunningVersion != model.embeddedFilterVersion
    }

    private var filterVersionWarningHelp: String? {
        guard filterVersionMismatch else { return nil }
        return String(localized: "Bundled version \(model.embeddedFilterVersion) (build \(model.embeddedFilterBuild))",
                      comment: "System status")
    }

    private var daemonToggleTitle: String? {
#if APP_STORE
        return nil
#else
        guard model.serviceStatus != .notFound else { return nil }
        return model.serviceStatus == .enabled
            ? String(localized: "Disable", comment: "System status action")
            : String(localized: "Enable", comment: "System status action")
#endif
    }

    private var daemonToggleDisabled: Bool {
#if APP_STORE
        return true
#else
        return model.serviceActionInFlight
            || !model.canManageDaemonService
            || !model.daemonHelperPresent
            || !model.daemonPlistPresent
#endif
    }

    private var daemonToggleAction: (() -> Void)? {
#if APP_STORE
        return nil
#else
        guard model.serviceStatus != .notFound else { return nil }
        let enabled = model.serviceStatus == .enabled
        return {
            Task {
                if enabled {
                    await model.unregisterDaemonService()
                } else {
                    await model.registerDaemonService()
                }
            }
        }
#endif
    }

    private var filterToggleTitle: String {
        filter.isFilterOn
            ? String(localized: "Disable", comment: "System status action")
            : String(localized: "Enable", comment: "System status action")
    }

    private var filterToggleDisabled: Bool {
        filter.isBusy || !filter.controller.isSupported
    }

    private var filterToggleAction: () -> Void {
        let enabled = filter.isFilterOn
        return {
            Task {
                if enabled {
                    await filter.disableFilter()
                } else {
                    await filter.enableFilter()
                }
            }
        }
    }

    /// Versions shipped inside the app bundle live in the side rail; they are
    /// independent of what may still be running from an older installation.
    /// The build is the last version component, so it is not repeated.

    private var helperRow: some View {
#if APP_STORE
        return statusRow(.info,
                         title: String(localized: "Bundle helper", comment: "System status"),
                         value: String(localized: "Not included", comment: "System status"),
                         detail: AppStoreLimitations.sandboxedBuildNotice)
#else
        let present = model.daemonHelperPresent && model.daemonPlistPresent
        let value: String
        if present {
            value = String(localized: "Present", comment: "System status")
        } else if model.daemonHelperPresent || model.daemonPlistPresent {
            value = String(localized: "Incomplete", comment: "System status")
        } else {
            value = String(localized: "Missing", comment: "System status")
        }
        return statusRow(
            present ? .ok : .error,
            title: String(localized: "Bundle helper", comment: "System status"),
            value: value,
            detail: present
                ? String(localized: "Daemon executable and launchd plist are present.", comment: "System status")
                : String(localized: "The app bundle is missing the daemon executable or plist. Kancerbero cannot reinstall itself; replace the app in /Applications with a complete signed build.", comment: "System status"),
            actionTitle: String(localized: "Reveal", comment: "System status"),
            action: { model.revealAppInFinder() }
        )
#endif
    }

    private var dataCollectionRow: some View {
        let level: StatusLevel
        var detail: String
        if model.isRoot && !model.usingDaemon {
            level = .ok
            detail = String(localized: "The app is running as root; all users' data is visible.", comment: "System status")
        } else if model.usingDaemon && model.daemonIsRoot {
            level = .ok
            detail = String(localized: "The root daemon is collecting all users' processes, sockets and CPU/memory.", comment: "System status")
        } else if model.usingDaemon {
            level = .warning
            detail = String(localized: "The daemon is connected without root; only your user's data is visible.", comment: "System status")
        } else if model.mode == .localFullNStat {
            level = model.lastError == nil ? .ok : .warning
            detail = String(localized: "Local NetworkStatistics. Only your user's processes and sockets are visible.", comment: "System status")
        } else if model.mode == .localDegraded {
            level = .warning
            detail = String(localized: "NetworkStatistics is unavailable. Some connection data may be missing.", comment: "System status")
        } else {
            level = .info
            detail = String(localized: "Waiting for the first collection sample.", comment: "System status")
        }
        if let error = model.lastError {
            detail += "\n\(error)"
        }
        return statusRow(level, title: String(localized: "Data collection", comment: "System status"),
                         value: model.modeDescription, detail: detail)
    }

    private var trafficAttributionRow: some View {
        let level: StatusLevel
        switch model.privcheck {
        case 0: level = .ok
        case 1...: level = .warning
        default: level = .info
        }
        return statusRow(level,
                         title: String(localized: "Per-process traffic", comment: "System status"),
                         value: model.trafficAccessValue,
                         detail: model.trafficAccessDetail)
    }

    private var privilegedRow: some View {
#if APP_STORE
        return statusRow(.info,
                         title: String(localized: "Privileged data", comment: "System status"),
                         value: String(localized: "Your user only", comment: "System status"),
                         detail: AppStoreLimitations.sandboxedBuildNotice)
#else
        let full = model.hasFullDataAccess
        let detail: String
        if model.isRoot && !model.usingDaemon {
            detail = String(localized: "The app is running as root; protected data from other users is visible.", comment: "System status")
        } else if full {
            detail = String(localized: "Processes, CPU/memory counters and protected data owned by other users are visible.", comment: "System status")
        } else {
            detail = String(localized: "Data owned by other users is hidden. Enable and approve the background service to unlock it.", comment: "System status")
        }
        return statusRow(full ? .ok : .warning,
                         title: String(localized: "Privileged data", comment: "System status"),
                         value: full
                             ? String(localized: "Full access", comment: "System status")
                             : String(localized: "Your user only", comment: "System status"),
                         detail: detail)
#endif
    }

    private var fullDiskAccessRow: some View {
        let level: StatusLevel
        let actionTitle: String
        let action: () -> Void

        switch model.fullDiskAccess {
        case .granted:
            level = .ok
            actionTitle = String(localized: "Open Settings", comment: "System status action")
            action = { model.openFullDiskAccessSettings() }
        case .denied:
            level = .warning
            actionTitle = String(localized: "How to activate…", comment: "System status action")
            action = { guide = .fullDiskAccess }
        case .unknown:
            level = .info
            actionTitle = String(localized: "Open Settings", comment: "System status action")
            action = { model.openFullDiskAccessSettings() }
        }

        return statusRow(level,
                         title: String(localized: "Full Disk Access", comment: "System status"),
                         value: model.fullDiskAccessValue,
                         detail: model.fullDiskAccessDetail,
                         actionTitle: actionTitle,
                         action: action)
    }

    private var serviceRow: some View {
#if APP_STORE
        return statusRow(.info,
                         title: String(localized: "Background service", comment: "System status"),
                         value: String(localized: "Not included", comment: "System status"),
                         detail: AppStoreLimitations.sandboxedBuildNotice)
#else
        let level: StatusLevel
        let value: String
        let detail: String
        var actionTitle: String?
        var action: (() -> Void)?
        var actionDisabled = model.serviceActionInFlight
        switch model.serviceStatus {
        case .enabled:
            level = model.daemonProcessRunning ? .ok : .warning
            value = String(localized: "Registered", comment: "System status")
            detail = model.daemonProcessRunning
                ? String(localized: "macOS has the background helper registered and its process is running.", comment: "System status")
                : String(localized: "macOS has the background helper registered, but no daemon process is running.", comment: "System status")
        case .requiresApproval:
            level = .warning
            value = String(localized: "Needs approval", comment: "System status")
            detail = String(localized: "Approve Kancerbero in Login Items → Allow in the Background.", comment: "System status")
        case .notRegistered:
            if model.serviceNeedsApproval {
                level = .error
                value = String(localized: "Disabled", comment: "System status")
                detail = String(localized: "macOS has disabled the background item. Enable Kancerbero in Login Items and try again.", comment: "System status")
            } else {
                level = .warning
                value = String(localized: "Not registered", comment: "System status")
                detail = String(localized: "Enable it to collect other users and control system services.", comment: "System status")
            }
        case .notFound:
            level = .error
            value = String(localized: "Unavailable", comment: "System status")
            detail = String(localized: "The helper or plist is missing, or the app cannot register the service.", comment: "System status")
            if model.daemonHelperPresent && model.daemonPlistPresent {
                actionTitle = String(localized: "Repair…", comment: "System status action")
                action = { showRepairConfirmation = true }
                actionDisabled = actionDisabled
                    || model.isConnectingToDaemon
            } else {
                actionTitle = String(localized: "Reveal", comment: "System status action")
                action = { model.revealAppInFinder() }
                actionDisabled = false
            }
        @unknown default:
            level = .info
            value = String(localized: "Unknown", comment: "System status")
            detail = String(localized: "macOS reported an unfamiliar service state.", comment: "System status")
        }

        return statusRow(level, title: String(localized: "Background service", comment: "System status"),
                         value: value, detail: detail,
                         actionTitle: actionTitle,
                         actionDisabled: actionDisabled,
                         action: action)
#endif
    }

    private var approvalRow: some View {
#if APP_STORE
        return statusRow(.info,
                         title: String(localized: "Login Items approval", comment: "System status"),
                         value: String(localized: "Not needed", comment: "System status"),
                         detail: AppStoreLimitations.sandboxedBuildNotice)
#else
        let level: StatusLevel
        let value: String
        let detail: String
        switch model.serviceStatus {
        case .enabled:
            level = .ok
            value = String(localized: "Approved", comment: "System status")
            detail = String(localized: "Kancerbero is allowed to run in the background.", comment: "System status")
        case .requiresApproval:
            level = .warning
            value = String(localized: "Pending", comment: "System status")
            detail = String(localized: "Turn on Kancerbero under Allow in the Background in Login Items.", comment: "System status")
        case .notRegistered:
            level = .info
            value = String(localized: "Not requested", comment: "System status")
            detail = String(localized: "Register the background service first; macOS will ask for approval afterwards.", comment: "System status")
        case .notFound:
            level = .error
            value = String(localized: "Unavailable", comment: "System status")
            detail = String(localized: "The service cannot be registered, so there is nothing to approve yet.", comment: "System status")
        @unknown default:
            level = .info
            value = String(localized: "Unknown", comment: "System status")
            detail = String(localized: "macOS reported an unfamiliar approval state.", comment: "System status")
        }
        return statusRow(level, title: String(localized: "Login Items approval", comment: "System status"),
                         value: value, detail: detail,
                         actionTitle: String(localized: "Open Login Items", comment: "System status"),
                         actionDisabled: model.serviceActionInFlight,
                         action: { model.openLoginItemsSettings() })
#endif
    }

    private var connectionRow: some View {
#if APP_STORE
        return statusRow(.info,
                         title: String(localized: "Daemon connection", comment: "System status"),
                         value: String(localized: "Local mode", comment: "System status"),
                         detail: AppStoreLimitations.sandboxedBuildNotice)
#else
        let connected = model.usingDaemon
        let connecting = model.isConnectingToDaemon
        let level: StatusLevel
        let value: String
        let detail: String
        if connected {
            level = model.daemonIsRoot ? .ok : .warning
            value = String(localized: "Connected", comment: "System status")
            let version = model.daemonVersion
                ?? String(localized: "unknown", comment: "System status")
            let role = model.daemonIsRoot
                ? String(localized: "root", comment: "System status")
                : String(localized: "non-root", comment: "System status")
            detail = String(localized: "Daemon \(version) · \(role).", comment: "System status")
        } else if connecting {
            level = .info
            value = String(localized: "Connecting…", comment: "System status")
            detail = String(localized: "Waiting for the background service to answer.", comment: "System status")
        } else if model.serviceStatus == .enabled {
            level = .warning
            value = String(localized: "Not connected", comment: "System status")
            if model.daemonProcessRunning {
                detail = model.daemonConnectionError
                    ?? String(localized: "The daemon process is running but the app is not receiving data. Try Retry connection.", comment: "System status")
            } else {
                detail = String(localized: "The service is registered but no daemon process is running. Repair the registration after installing a signed build.", comment: "System status")
            }
        } else {
            level = .info
            value = String(localized: "Not connected", comment: "System status")
            detail = String(localized: "The app is collecting data locally.", comment: "System status")
        }
        let canRetry = !connected && !connecting && !model.serviceActionInFlight
            && model.serviceStatus == .enabled
        return statusRow(level, title: String(localized: "Daemon connection", comment: "System status"),
                         value: value, detail: detail,
                         actionTitle: String(localized: "Retry", comment: "System status"),
                         actionDisabled: !canRetry,
                         action: { model.retryDaemonConnection() })
#endif
    }

    private var menuBarRow: some View {
        let status = model.menuBarServiceStatus
        let level: StatusLevel
        let value: String
        let detail: String
        var actionTitle: String?
        var action: (() -> Void)?
        switch status {
        case .enabled:
            level = .ok
            value = String(localized: "Enabled", comment: "System status")
            detail = String(localized: "The login item runs independently of Kancerbero and keeps the menu bar icon visible.", comment: "System status")
        case .requiresApproval:
            level = .warning
            value = String(localized: "Pending", comment: "System status")
            detail = String(localized: "Approve Kancerbero Menu Bar under Allow in the Background in Login Items.", comment: "System status")
            actionTitle = String(localized: "Open Login Items", comment: "System status action")
            action = { model.openLoginItemsSettings() }
        case .notRegistered:
            level = .info
            value = String(localized: "Not registered", comment: "System status")
            detail = String(localized: "Not registered. Open Settings → Interface → Menu bar and turn on “Show status icon in the menu bar” to enable and register the login item.", comment: "System status")
            actionTitle = String(localized: "Open Interface Settings", comment: "System status action")
            action = {
                SettingsNavigation.select(.interface)
                openWindow(id: SettingsWindow.id)
            }
        case .notFound:
            level = .error
            value = String(localized: "Unavailable", comment: "System status")
            detail = String(localized: "The menu bar helper is missing from this build.", comment: "System status")
        @unknown default:
            level = .info
            value = String(localized: "Unknown", comment: "System status")
            detail = String(localized: "macOS reported an unfamiliar menu bar service state.", comment: "System status")
        }
        return statusRow(level,
                         title: String(localized: "Menu bar icon", comment: "System status"),
                         value: value,
                         detail: detail,
                         actionTitle: actionTitle,
                         actionDisabled: model.menuBarServiceActionInFlight,
                         action: action)
    }

    private var daemonProcessRow: some View {
#if APP_STORE
        return statusRow(.info,
                         title: String(localized: "Daemon process", comment: "System status"),
                         value: String(localized: "Not included", comment: "System status"),
                         detail: AppStoreLimitations.sandboxedBuildNotice)
#else
        let enabled = model.serviceStatus == .enabled
        let running = model.daemonProcessRunning
        let level: StatusLevel = running ? .ok : (enabled ? .error : .info)
        let value: String
        let detail: String
        if running {
            value = model.daemonProcessPID.map {
                String(localized: "Running (pid \($0))", comment: "System status")
            } ?? String(localized: "Running", comment: "System status")
            detail = String(localized: "The background helper process is visible in the process table.", comment: "System status")
        } else if enabled {
            value = String(localized: "Not running", comment: "System status")
            detail = String(localized: "Registered but no KancerberoDaemon process was found. launchd or AMFI may have rejected the executable; reinstall the signed, notarized build and repair the registration.", comment: "System status")
        } else {
            value = String(localized: "Unknown", comment: "System status")
            detail = String(localized: "Register the background service first.", comment: "System status")
        }
        let actionTitle = enabled && !running
            ? String(localized: "Repair…", comment: "System status")
            : nil
        return statusRow(level, title: String(localized: "Daemon process", comment: "System status"),
                         value: value, detail: detail,
                         actionTitle: actionTitle,
                         actionDisabled: model.serviceActionInFlight,
                         action: enabled && !running ? { showRepairConfirmation = true } : nil)
#endif
    }

    private var processDataRow: some View {
#if APP_STORE
        EmptyView()
#else
        statusRow(.warning,
                  title: String(localized: "Process data", comment: "System status"),
                  value: String(localized: "Incomplete", comment: "System status"),
                  detail: String(localized: "The background daemon reports \(model.daemonReportedProcessCount) of \(model.daemonLocalProcessCount) processes. Install the current Kancerbero build and repair the background service to update it; CPU, memory and thread values for the remaining processes stay unavailable until then.", comment: "System status"),
                  actionTitle: String(localized: "Repair…", comment: "System status"),
                  actionDisabled: !canRepair,
                  action: { showRepairConfirmation = true })
#endif
    }

    private var filterExtensionRow: some View {
        let health = filter.filterHealth
        let detail: String
        if filter.controller.isActivating,
           health == .running || health == .configuredNotRunning {
            detail = String(localized: "Repairing the system extension. macOS may ask you to approve it again.", comment: "System status")
        } else {
            detail = health.systemDetail(failureGuidance: filter.controller.failureGuidance)
        }

        let actionTitle: String?
        let action: (() -> Void)?
        switch health {
        case .notInstalled:
            actionTitle = String(localized: "How to activate…", comment: "System status action")
            action = { guide = .networkExtension }
        case .disabled, .requiresApproval, .configuredNotRunning, .failed:
            actionTitle = String(localized: "Open Login Items", comment: "System status action")
            action = { model.openLoginItemsSettings() }
        case .running, .activating, .unsupported:
            actionTitle = nil
            action = nil
        }

        return statusRow(StatusLevel(health.severity),
                         title: String(localized: "Filter extension", comment: "System status"),
                         value: health.systemValue,
                         detail: detail,
                         actionTitle: actionTitle,
                         actionDisabled: filter.isBusy
                            || filter.isConnecting
                            || filter.controller.isActivating,
                         action: action)
    }

    private var filterConfigurationRow: some View {
        let health = filter.filterHealth
        let enabled = filter.isFilterOn
        let level: StatusLevel
        let value: String
        let detail: String
        switch health {
        case .running:
            level = .ok
            value = String(localized: "Enabled", comment: "System status")
            detail = String(localized: "Watched processes ask for approval before each new connection. Other traffic is observed only.", comment: "System status")
        case .configuredNotRunning:
            // Do not paint the saved configuration green while the extension
            // it belongs to is dead.
            level = .info
            value = String(localized: "Enabled (saved)", comment: "System status")
            detail = String(localized: "The filter configuration is saved in macOS. This does not prove the extension was approved; see Filter extension above.", comment: "System status")
        case .disabled:
            level = .info
            value = String(localized: "Disabled", comment: "System status")
            detail = String(localized: "The filter is disabled; Kancerbero keeps monitoring with NetworkStatistics.", comment: "System status")
        default:
            level = .info
            value = enabled
                ? String(localized: "Enabled", comment: "System status")
                : String(localized: "Disabled", comment: "System status")
            detail = enabled
                ? String(localized: "Watched processes ask for approval before each new connection. Other traffic is observed only.", comment: "System status")
                : String(localized: "The filter is disabled; Kancerbero keeps monitoring with NetworkStatistics.", comment: "System status")
        }

        return statusRow(level,
                         title: String(localized: "Filter configuration", comment: "System status"),
                         value: value,
                         detail: detail)
    }

    // MARK: - Setup guidance

    private var showsSetupSteps: Bool {
#if APP_STORE
        let menuBarNeedsSetup = model.menuBarServiceDesired
            && model.menuBarHelperPresent
            && model.menuBarServiceStatus != .enabled
        let filterNeedsSetup: Bool
        switch filter.filterHealth {
        case .disabled, .configuredNotRunning, .notInstalled, .requiresApproval, .failed:
            filterNeedsSetup = true
        case .running, .activating, .unsupported:
            filterNeedsSetup = false
        }
        return menuBarNeedsSetup || filterNeedsSetup
#else
        return !model.hasFullDataAccess
            || !model.daemonHelperPresent
            || !model.daemonPlistPresent
#endif
    }

    private var setupSteps: some View {
        VStack(alignment: .leading, spacing: 7) {
#if APP_STORE
            Text("To enable background services")
                .font(.system(size: 12, weight: .semibold))

            if !model.menuBarHelperPresent {
                Text("Reinstall a complete Kancerbero app first; this bundle is missing its menu bar helper.")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
            } else {
                stepRow(1, "Enable the menu bar icon.",
                        done: model.menuBarServiceStatus != .notRegistered
                            && model.menuBarServiceStatus != .notFound)
                stepRow(2, "Allow Kancerbero Menu Bar in System Settings → General → Login Items & Extensions → Allow in the Background.",
                        done: model.menuBarServiceStatus == .enabled)
                stepRow(3, "Turn on Kancerbero Filter in System Settings → General → Login Items & Extensions → Network Extensions.",
                        done: filter.filterHealth == .running)
                Text("If macOS does not list Kancerbero, use Repair. Repair re-registers the menu bar login item and requests the network extension activation again.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    SetupLaunch.pendingOrigin = .manual
                    openWindow(id: SetupWindow.id)
                } label: {
                    Label("Open setup guide…", systemImage: "sparkles")
                        .font(.system(size: 10))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
#else
            Text("To enable full access")
                .font(.system(size: 12, weight: .semibold))

            if !model.daemonHelperPresent || !model.daemonPlistPresent {
                Text("Reinstall a complete Kancerbero app first; this bundle is missing its helper.")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
            } else {
                stepRow(1, "Enable the background service.",
                        done: model.serviceStatus != .notRegistered
                            && model.serviceStatus != .notFound)
                stepRow(2, "Allow Kancerbero in System Settings → General → Login Items & Extensions → Allow in the Background.",
                        done: model.serviceStatus == .enabled)
                stepRow(3, "Return here and click Retry connection.",
                        done: model.usingDaemon)
                Text("If macOS does not list Kancerbero, use Repair / re-register. A Debug or unsigned build may not be approvable; use a signed, notarized build in /Applications.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
#endif
        }
        // Fill the content width so the tinted panel matches the cards.
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.accentColor.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.16), lineWidth: 1)
        }
    }

    private func stepRow(_ number: Int, _ text: LocalizedStringKey, done: Bool) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(done ? Color.green : Color.secondary)
                .frame(width: 14)
            Text(text)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Actions

    /// The prominent action the Troubleshooting rail offers. One source of
    /// truth for the button and for the secondary list, so the same action is
    /// never drawn twice (the sandboxed build ships no daemon, so
    /// `serviceStatus` stays `.notFound` and cannot decide this).
    private enum PrimaryRailAction: Equatable {
        case none
        case openLoginItems
        case enableMenuBarIcon
        case enableNetworkExtension
        case enableBackgroundService
        case repair
    }

    private var primaryRailAction: PrimaryRailAction {
#if APP_STORE
        if model.menuBarServiceStatus == .notRegistered,
           model.canManageMenuBarService,
           model.menuBarHelperPresent {
            return .enableMenuBarIcon
        }
        if model.menuBarServiceStatus == .requiresApproval
            || model.menuBarServiceNeedsApproval {
            return .openLoginItems
        }
        if filter.filterHealth == .requiresApproval
            || filter.filterHealth == .notInstalled {
            return .openLoginItems
        }
        if filter.filterHealth == .disabled
            || filter.filterHealth == .configuredNotRunning {
            return .enableNetworkExtension
        }
        return .none
#else
        // "Reveal app in Finder" is already in the rail action list.
        guard model.daemonHelperPresent, model.daemonPlistPresent else { return .none }
        switch model.serviceStatus {
        case .notRegistered:
            return model.serviceNeedsApproval ? .openLoginItems : .enableBackgroundService
        case .requiresApproval:
            return .openLoginItems
        case .enabled:
            // Retry connection and Repair… are in the rail.
            return model.usingDaemon || model.daemonProcessRunning ? .none : .repair
        case .notFound:
            return .repair
        @unknown default:
            return .none
        }
#endif
    }

    @ViewBuilder
    private var primaryActionButton: some View {
        switch primaryRailAction {
        case .none:
            EmptyView()
#if APP_STORE
        case .enableMenuBarIcon:
            railAction("Enable menu bar icon", prominent: true) {
                Task { await model.enableMenuBarService() }
            }
            .disabled(model.menuBarServiceActionInFlight)
        case .openLoginItems:
            railAction("Open Login Items", prominent: true) {
                model.openLoginItemsSettings()
            }
            .disabled(model.menuBarServiceActionInFlight || filter.isBusy)
        case .enableNetworkExtension:
            railAction("Enable network extension", prominent: true) {
                Task { await filter.enableFilter() }
            }
            .disabled(filter.isBusy || filter.controller.isActivating)
        case .enableBackgroundService, .repair:
            EmptyView()
#else
        case .openLoginItems:
            railAction("Open Login Items", prominent: true) {
                model.openLoginItemsSettings()
            }
            .disabled(model.serviceActionInFlight)
        case .enableBackgroundService:
            railAction("Enable background service", prominent: true) {
                Task { await model.registerDaemonService() }
            }
            .disabled(model.serviceActionInFlight || !model.canManageDaemonService)
            .help(model.canManageDaemonService
                  ? String(localized: "Register the background helper with macOS.", comment: "System status help")
                  : String(localized: "The background daemon can only be registered from the installed app in /Applications.", comment: "System status help"))
        case .repair:
            railAction("Repair / re-register…", prominent: true) {
                showRepairConfirmation = true
            }
            .disabled(!canRepair)
        case .enableMenuBarIcon, .enableNetworkExtension:
            EmptyView()
#endif
        }
    }

    /// The prominent button already offers a repair in these states, so the
    /// secondary "Repair…" would be a duplicate.
    private var showsExplicitRepair: Bool {
#if APP_STORE
        return canRepair
#else
        guard canRepair, model.serviceStatus != .notFound else { return false }
        guard model.daemonHelperPresent, model.daemonPlistPresent else { return false }
        if model.serviceStatus == .enabled,
           !model.usingDaemon,
           !model.daemonProcessRunning {
            return false
        }
        return true
#endif
    }

    private var canRetryConnection: Bool {
        !model.usingDaemon
            && !model.isConnectingToDaemon
            && !model.serviceActionInFlight
            && model.serviceStatus == .enabled
    }

    private var canRepair: Bool {
#if APP_STORE
        return !model.menuBarServiceActionInFlight
            && !filter.isBusy
            && !filter.controller.isActivating
            && ((model.menuBarHelperPresent && model.canManageMenuBarService)
                || filter.controller.isSupported)
#else
        return model.canManageDaemonService
            && !model.serviceNeedsApproval
            && !model.serviceActionInFlight
            && !model.isConnectingToDaemon
            && model.daemonHelperPresent
            && model.daemonPlistPresent
#endif
    }

    // MARK: - Small building blocks

    private func statusRow(_ level: StatusLevel,
                           title: String,
                           value: String,
                           detail: String,
                           actionTitle: String? = nil,
                           actionDisabled: Bool = false,
                           action: (() -> Void)? = nil) -> some View {
        StatusRow(level: level, title: title, value: value, detail: detail,
                  actionTitle: actionTitle, actionDisabled: actionDisabled,
                  action: action)
    }

    /// Two equal-width columns inside a card.
    private func columns<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 14) {
            content()
        }
    }

    /// One vertical column of rows inside a card. Both columns share the card
    /// width equally, so the rows stay compact without overflowing it.
    private func cardColumn<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            content()
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
    }

    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .textCase(.uppercase)
            .font(.system(size: 9.5, weight: .bold))
            .tracking(0.7)
            .foregroundStyle(.secondary)
            .padding(.top, 2)
    }

    private func errorText(_ error: String) -> some View {
        Text(error)
            .font(.system(size: 10))
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}

private struct OverallState {
    let level: StatusLevel
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
}

private enum StatusLevel {
    case ok
    case info
    case warning
    case error

    var color: Color {
        switch self {
        case .ok: return .green
        case .info: return .blue
        case .warning: return .orange
        case .error: return .red
        }
    }

    var icon: String {
        switch self {
        case .ok: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }
}

private extension StatusLevel {
    init(_ severity: FilterHealth.Severity) {
        switch severity {
        case .ok: self = .ok
        case .info: self = .info
        case .warning: self = .warning
        case .error: self = .error
        }
    }
}

private struct StatusRow: View {
    let level: StatusLevel
    let title: String
    let value: String
    let detail: String
    var actionTitle: String?
    var actionDisabled: Bool
    var action: (() -> Void)?

    init(level: StatusLevel, title: String, value: String, detail: String,
         actionTitle: String? = nil, actionDisabled: Bool = false,
         action: (() -> Void)? = nil) {
        self.level = level
        self.title = title
        self.value = value
        self.detail = detail
        self.actionTitle = actionTitle
        self.actionDisabled = actionDisabled
        self.action = action
    }

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: level.icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(level.color)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 1.5) {
                // A single wrapping paragraph so a long title or value wraps
                // instead of being truncated in a narrow column.
                (Text(title).font(.system(size: 11, weight: .semibold))
                    + Text("   ")
                    + Text(value)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(level.color))
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Take the width the row has, minus the icon and the action, so
            // the row never negotiates a flexible spacer with a fixed button.
            .frame(maxWidth: .infinity, alignment: .leading)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.link)
                    .font(.system(size: 10))
                    .lineLimit(1)
                    .disabled(actionDisabled)
            }
        }
        .padding(.vertical, 1.5)
    }
}
