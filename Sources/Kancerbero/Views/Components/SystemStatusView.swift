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
            Task {
                await filter.refreshActivationState(recheckPending: true)
            }
        }
        .sheet(item: $guide) { guide in
            ActivationGuideView(guide: guide)
                .environment(model)
                .environment(filter)
        }
        .confirmationDialog("Repair background service?",
                            isPresented: $showRepairConfirmation,
                            titleVisibility: .visible) {
            Button("Unregister and re-register") {
                Task { await model.repairDaemonService() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes and re-adds the background helper. macOS may ask you to approve Kancerbero again in Login Items. Privileged data will pause until it is approved.")
        }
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
                    text: "This is the sandboxed Mac App Store build: no background service, privileged actions or unrestricted disk scanning.")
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

                if model.serviceStatus != .requiresApproval {
                    railAction("Open Login Items") {
                        model.openLoginItemsSettings()
                    }
                    .disabled(model.serviceActionInFlight)
                }

                if showsExplicitRepair {
                    railAction("Repair…") {
                        showRepairConfirmation = true
                    }
                    .help("Remove and re-add the background helper; macOS may ask for approval again.")
                }

                railAction("Retry connection") {
                    model.retryDaemonConnection()
                }
                .disabled(!canRetryConnection)

                railAction("Refresh status") {
                    model.refreshServiceStatus()
#if !APP_STORE
                    model.refreshFullDiskAccess(force: true)
#endif
                    Task {
                        await filter.refreshActivationState(recheckPending: true)
                    }
                }

#if !APP_STORE
                railAction("Setup guide…") {
                    SetupLaunch.pendingOrigin = .manual
                    openWindow(id: SetupWindow.id)
                }

                railAction("Open logs folder") {
                    KBLog.revealInFinder()
                }
#endif

                railAction("Reveal app in Finder") {
                    model.revealAppInFinder()
                }

                if !model.appIsInApplications {
                    railAction("Open Applications folder") {
                        model.openApplicationsFolder()
                    }
                }

                if model.serviceActionInFlight {
                    ProgressView().controlSize(.small)
                }
            }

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
        }
    }

    /// Full-width rail button: compact enough for the 190 pt panel and easy to
    /// scan as a vertical action list.
    @ViewBuilder
    private func railAction(_ title: String,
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

    private func railActionLabel(_ title: String) -> some View {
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
            railVersionRow(icon: "gearshape.2.fill",
                           label: "Daemon",
                           value: model.bundledDaemonVersion)
            railVersionRow(icon: "shield.lefthalf.filled",
                           label: "Filter",
                           value: model.embeddedFilterVersion)
        }
    }

    private func railVersionRow(icon: String, label: String, value: String) -> some View {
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
        guard model.usingDaemon else { return "Local mode" }
        return model.daemonIsRoot ? "Daemon root" : "Daemon user"
    }

    private var railDaemonTint: Color {
        if model.usingDaemon {
            return model.daemonIsRoot ? .green : .orange
        }
        return .orange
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
            if model.serviceActionInFlight || model.isConnectingToDaemon {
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
        if !model.daemonHelperPresent || !model.daemonPlistPresent {
            return OverallState(
                level: .error,
                title: "Background helper missing",
                message: "This app bundle is incomplete. Replace it with a complete signed build in /Applications.")
        }
        if model.serviceStatus == .notFound {
            return OverallState(
                level: .error,
                title: "Background service unavailable",
                message: "macOS cannot find the service registration. Repair it or reinstall a signed, notarized build.")
        }
        if model.serviceStatus == .requiresApproval {
            return OverallState(
                level: .warning,
                title: "Approval required",
                message: "Allow Kancerbero in System Settings → General → Login Items & Extensions → Allow in the Background.")
        }
        if model.serviceNeedsApproval {
            return OverallState(
                level: .error,
                title: "Background item disabled",
                message: model.serviceError
                    ?? "macOS has disabled the background item. Enable Kancerbero in Login Items and try again.",
                actionTitle: "Open Login Items",
                action: { model.openLoginItemsSettings() })
        }
        if model.serviceStatus == .enabled && model.isConnectingToDaemon {
            return OverallState(
                level: .info,
                title: "Connecting to background service",
                message: "The service is registered. Waiting for the daemon to answer.")
        }
        if model.serviceStatus == .enabled && !model.usingDaemon {
            if model.daemonProcessRunning {
                return OverallState(
                    level: .warning,
                    title: "Daemon not answering",
                    message: "The background helper process is running but the XPC handshake failed. \(model.daemonConnectionError ?? "Try Retry connection.")")
            }
            return OverallState(
                level: .error,
                title: "Service registered, daemon not running",
                message: "macOS has the service registered but is not launching the daemon. This usually means its code signature was rejected (AMFI launch constraint). Install the signed, notarized build and use Repair.")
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
                title: "Full access",
                message: "The background daemon is connected. Other users' processes, sockets and system services are available.")
        }
        if model.isRoot {
            return OverallState(
                level: .ok,
                title: "Full access (root)",
                message: "Kancerbero is running as root; all users' data is available without the background daemon.")
        }
        if model.usingDaemon {
            return OverallState(
                level: .warning,
                title: "Limited daemon access",
                message: "The daemon is connected but is not running as root. Some protected data stays restricted.")
        }
        return OverallState(
            level: .warning,
            title: "Running in local mode",
            message: "Kancerbero can only see your user's processes and sockets. Enable and approve the background service for full access.")
    }

    /// Overall state contributed by the network filter. Returns `nil` when the
    /// filter is running or was deliberately disabled, so the daemon's access
    /// state stays visible.
    private var filterComponentState: OverallState? {
        switch filter.filterHealth {
        case .configuredNotRunning:
            return OverallState(
                level: .warning,
                title: "Network extension not active",
                message: "The filter is configured in macOS, but the network extension is not running. Turn on Kancerbero Filter in System Settings → General → Login Items & Extensions → Network Extensions.",
                actionTitle: "How to activate…",
                action: { guide = .networkExtension })
        case .requiresApproval, .notInstalled:
            return OverallState(
                level: .warning,
                title: "Network extension not active",
                message: "Install and approve the network extension in System Settings → General → Login Items & Extensions → Network Extensions.",
                actionTitle: "How to activate…",
                action: { guide = .networkExtension })
        case .failed(let message):
            return OverallState(
                level: .warning,
                title: "Network extension unavailable",
                message: [message, filter.controller.failureGuidance]
                    .compactMap { $0 }
                    .joined(separator: " "),
                actionTitle: "How to activate…",
                action: { guide = .networkExtension })
        case .unsupported:
            return OverallState(
                level: .warning,
                title: "Network extension unavailable",
                message: "This build cannot host the filter system extension. Use a signed, notarized build installed in /Applications.",
                actionTitle: "How to activate…",
                action: { guide = .networkExtension })
        case .activating:
            return OverallState(
                level: .info,
                title: "Activating network extension",
                message: "Waiting for macOS to activate the system extension.")
        case .running, .disabled:
            return nil
        }
    }

    // MARK: - Checklist

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 10) {
            card("Application",
                 version: model.appVersion,
                 versionLevel: model.appIsInApplications ? .ok : .info) {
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
                 versionLevel: backgroundVersionLevel) {
                columns {
                    cardColumn {
                        serviceRow
                        connectionRow
                    }
                    cardColumn {
                        approvalRow
                        daemonProcessRow
                        if model.daemonProcessesIncomplete {
                            processDataRow
                        }
                    }
                }
            }

            card("Network Filter",
                 version: filterRunningVersion,
                 versionLevel: filterVersionLevel) {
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

    private func card<Content: View>(_ title: String,
                                     version: String? = nil,
                                     versionLevel: StatusLevel = .info,
                                     @ViewBuilder content: () -> Content) -> some View {
        // Cards without a running version (Data Access) get the accent tint.
        let tint = version == nil ? Color.accentColor : versionLevel.color
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                sectionHeader(title)
                Spacer(minLength: 8)
                if let version {
                    versionBadge(version, level: versionLevel)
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
    private func versionBadge(_ text: String, level: StatusLevel) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(level.color)
                .frame(width: 5, height: 5)
            Text(text)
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
        .accessibilityLabel("Version \(text)")
    }

    private var applicationRow: some View {
        let inApplications = model.appIsInApplications
        let location = Bundle.main.bundleURL.deletingLastPathComponent().lastPathComponent
        return statusRow(
            inApplications ? .ok : .info,
            title: "Application",
            value: inApplications ? "Running" : "Development build",
            detail: inApplications
                ? "Installed in /Applications."
                : "Development build in \(location).\nInstall in /Applications for production use.",
            actionTitle: inApplications ? nil : "Reveal",
            action: { model.revealAppInFinder() }
        )
        .help(model.appBundlePath)
    }

    /// Version reported by the daemon process through the XPC handshake.
    private var backgroundVersion: String {
        model.usingDaemon ? (model.daemonVersion ?? "unknown") : "Not running"
    }

    private var backgroundVersionLevel: StatusLevel {
        guard model.usingDaemon else { return .warning }
        return model.daemonIsRoot ? .ok : .warning
    }

    /// Version reported by the running system extension.
    private var filterRunningVersion: String {
        filter.isConnected ? (filter.status?.version ?? "unknown") : "Not running"
    }

    private var filterVersionLevel: StatusLevel {
        if filter.isConnected { return .ok }
        if case .failed = filter.filterHealth { return .error }
        return .warning
    }

    /// Versions shipped inside the app bundle live in the side rail; they are
    /// independent of what may still be running from an older installation.
    /// The build is the last version component, so it is not repeated.

    private var helperRow: some View {
        let present = model.daemonHelperPresent && model.daemonPlistPresent
        let value: String
        if present {
            value = "Present"
        } else if model.daemonHelperPresent || model.daemonPlistPresent {
            value = "Incomplete"
        } else {
            value = "Missing"
        }
        return statusRow(
            present ? .ok : .error,
            title: "Bundle helper",
            value: value,
            detail: present
                ? "Daemon executable and launchd plist are present."
                : "The app bundle is missing the daemon executable or plist. Kancerbero cannot reinstall itself; replace the app in /Applications with a complete signed build.",
            actionTitle: "Reveal",
            action: { model.revealAppInFinder() }
        )
    }

    private var dataCollectionRow: some View {
        let level: StatusLevel
        var detail: String
        if model.isRoot && !model.usingDaemon {
            level = .ok
            detail = "The app is running as root; all users' data is visible."
        } else if model.usingDaemon && model.daemonIsRoot {
            level = .ok
            detail = "The root daemon is collecting all users' processes, sockets and CPU/memory."
        } else if model.usingDaemon {
            level = .warning
            detail = "The daemon is connected without root; only your user's data is visible."
        } else if model.mode == .localFullNStat {
            level = model.lastError == nil ? .ok : .warning
            detail = "Local NetworkStatistics. Only your user's processes and sockets are visible."
        } else if model.mode == .localDegraded {
            level = .warning
            detail = "NetworkStatistics is unavailable. Some connection data may be missing."
        } else {
            level = .info
            detail = "Waiting for the first collection sample."
        }
        if let error = model.lastError {
            detail += "\n\(error)"
        }
        return statusRow(level, title: "Data collection",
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
                         title: "Per-process traffic",
                         value: model.trafficAccessValue,
                         detail: model.trafficAccessDetail)
    }

    private var privilegedRow: some View {
        let full = model.hasFullDataAccess
        let detail: String
        if model.isRoot && !model.usingDaemon {
            detail = "The app is running as root; protected data from other users is visible."
        } else if full {
            detail = "Processes, CPU/memory counters and protected data owned by other users are visible."
        } else {
            detail = "Data owned by other users is hidden. Enable and approve the background service to unlock it."
        }
        return statusRow(full ? .ok : .warning,
                         title: "Privileged data",
                         value: full ? "Full access" : "Your user only",
                         detail: detail)
    }

    private var fullDiskAccessRow: some View {
        let level: StatusLevel
        let actionTitle: String
        let action: () -> Void

        switch model.fullDiskAccess {
        case .granted:
            level = .ok
            actionTitle = "Open Settings"
            action = { model.openFullDiskAccessSettings() }
        case .denied:
            level = .warning
            actionTitle = "How to activate…"
            action = { guide = .fullDiskAccess }
        case .unknown:
            level = .info
            actionTitle = "Open Settings"
            action = { model.openFullDiskAccessSettings() }
        }

        return statusRow(level,
                         title: "Full Disk Access",
                         value: model.fullDiskAccessValue,
                         detail: model.fullDiskAccessDetail,
                         actionTitle: actionTitle,
                         action: action)
    }

    private var serviceRow: some View {
        let level: StatusLevel
        let value: String
        let detail: String
        var actionTitle: String?
        var action: (() -> Void)?
        var actionDisabled = model.serviceActionInFlight
        switch model.serviceStatus {
        case .enabled:
            level = model.daemonProcessRunning ? .ok : .warning
            value = "Registered"
            detail = model.daemonProcessRunning
                ? "macOS has the background helper registered and its process is running."
                : "macOS has the background helper registered, but no daemon process is running."
            actionTitle = "Open Login Items"
            action = { model.openLoginItemsSettings() }
        case .requiresApproval:
            level = .warning
            value = "Needs approval"
            detail = "Approve Kancerbero in Login Items → Allow in the Background."
            actionTitle = "How to activate…"
            action = { guide = .backgroundService }
            actionDisabled = model.serviceActionInFlight
        case .notRegistered:
            if model.serviceNeedsApproval {
                level = .error
                value = "Disabled"
                detail = "macOS has disabled the background item. Enable Kancerbero in Login Items and try again."
                actionTitle = "Open Login Items"
                action = { model.openLoginItemsSettings() }
            } else {
                level = .warning
                value = "Not registered"
                detail = "Enable it to collect other users and control system services."
                actionTitle = "How to activate…"
                action = { guide = .backgroundService }
            }
            actionDisabled = model.serviceActionInFlight
        case .notFound:
            level = .error
            value = "Unavailable"
            detail = "The helper or plist is missing, or the app cannot register the service."
            if model.daemonHelperPresent && model.daemonPlistPresent {
                actionTitle = "Repair…"
                action = { showRepairConfirmation = true }
                actionDisabled = actionDisabled
                    || model.isConnectingToDaemon
            } else {
                actionTitle = "Reveal"
                action = { model.revealAppInFinder() }
                actionDisabled = false
            }
        @unknown default:
            level = .info
            value = "Unknown"
            detail = "macOS reported an unfamiliar service state."
        }

        return statusRow(level, title: "Background service",
                         value: value, detail: detail,
                         actionTitle: actionTitle,
                         actionDisabled: actionDisabled,
                         action: action)
    }

    private var approvalRow: some View {
        let level: StatusLevel
        let value: String
        let detail: String
        switch model.serviceStatus {
        case .enabled:
            level = .ok
            value = "Approved"
            detail = "Kancerbero is allowed to run in the background."
        case .requiresApproval:
            level = .warning
            value = "Pending"
            detail = "Turn on Kancerbero under Allow in the Background in Login Items."
        case .notRegistered:
            level = .info
            value = "Not requested"
            detail = "Register the background service first; macOS will ask for approval afterwards."
        case .notFound:
            level = .error
            value = "Unavailable"
            detail = "The service cannot be registered, so there is nothing to approve yet."
        @unknown default:
            level = .info
            value = "Unknown"
            detail = "macOS reported an unfamiliar approval state."
        }
        return statusRow(level, title: "Login Items approval",
                         value: value, detail: detail,
                         actionTitle: "Open Login Items",
                         actionDisabled: model.serviceActionInFlight,
                         action: { model.openLoginItemsSettings() })
    }

    private var connectionRow: some View {
        let connected = model.usingDaemon
        let connecting = model.isConnectingToDaemon
        let level: StatusLevel
        let value: String
        let detail: String
        if connected {
            level = model.daemonIsRoot ? .ok : .warning
            value = "Connected"
            detail = "Daemon \(model.daemonVersion ?? "unknown") · \(model.daemonIsRoot ? "root" : "non-root")."
        } else if connecting {
            level = .info
            value = "Connecting…"
            detail = "Waiting for the background service to answer."
        } else if model.serviceStatus == .enabled {
            level = .warning
            value = "Not connected"
            if model.daemonProcessRunning {
                detail = model.daemonConnectionError
                    ?? "The daemon process is running but the app is not receiving data. Try Retry connection."
            } else {
                detail = "The service is registered but no daemon process is running. Repair the registration after installing a signed build."
            }
        } else {
            level = .info
            value = "Not connected"
            detail = "The app is collecting data locally."
        }
        let canRetry = !connected && !connecting && !model.serviceActionInFlight
            && model.serviceStatus == .enabled
        return statusRow(level, title: "Daemon connection",
                         value: value, detail: detail,
                         actionTitle: "Retry",
                         actionDisabled: !canRetry,
                         action: { model.retryDaemonConnection() })
    }

    private var daemonProcessRow: some View {
        let enabled = model.serviceStatus == .enabled
        let running = model.daemonProcessRunning
        let level: StatusLevel = running ? .ok : (enabled ? .error : .info)
        let value: String
        let detail: String
        if running {
            value = model.daemonProcessPID.map { "Running (pid \($0))" } ?? "Running"
            detail = "The background helper process is visible in the process table."
        } else if enabled {
            value = "Not running"
            detail = "Registered but no KancerberoDaemon process was found. launchd or AMFI may have rejected the executable; reinstall the signed, notarized build and repair the registration."
        } else {
            value = "Unknown"
            detail = "Register the background service first."
        }
        let actionTitle = enabled && !running ? "Repair…" : nil
        return statusRow(level, title: "Daemon process",
                         value: value, detail: detail,
                         actionTitle: actionTitle,
                         actionDisabled: model.serviceActionInFlight,
                         action: enabled && !running ? { showRepairConfirmation = true } : nil)
    }

    private var processDataRow: some View {
        statusRow(.warning,
                  title: "Process data",
                  value: "Incomplete",
                  detail: "The background daemon reports \(model.daemonReportedProcessCount) of \(model.daemonLocalProcessCount) processes. Install the current Kancerbero build and repair the background service to update it; CPU, memory and thread values for the remaining processes stay unavailable until then.",
                  actionTitle: "Repair…",
                  actionDisabled: !canRepair,
                  action: { showRepairConfirmation = true })
    }

    private var filterExtensionRow: some View {
        let health = filter.filterHealth
        let detail: String
        if filter.controller.isActivating,
           health == .running || health == .configuredNotRunning {
            detail = "Repairing the system extension. macOS may ask you to approve it again."
        } else {
            detail = health.systemDetail(failureGuidance: filter.controller.failureGuidance)
        }

        let actionTitle: String?
        let action: (() -> Void)?
        switch health {
        case .notInstalled, .requiresApproval, .configuredNotRunning:
            actionTitle = "How to activate…"
            action = { guide = .networkExtension }
        case .disabled:
            actionTitle = "Enable"
            action = { Task { await filter.enableFilter() } }
        case .failed:
            actionTitle = "Retry"
            action = { Task { await filter.enableFilter() } }
        case .running, .activating, .unsupported:
            actionTitle = nil
            action = nil
        }

        return statusRow(StatusLevel(health.severity),
                         title: "Filter extension",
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
        let enabled = filter.controller.isEnabled
        let level: StatusLevel
        let value: String
        let detail: String
        switch health {
        case .running:
            level = .ok
            value = "Enabled"
            detail = "Watched processes ask for approval before each new connection. Other traffic is observed only."
        case .configuredNotRunning:
            // Do not paint the saved configuration green while the extension
            // it belongs to is dead.
            level = .info
            value = "Enabled (saved)"
            detail = "The filter configuration is saved in macOS. This does not prove the extension was approved; see Filter extension above."
        case .disabled:
            level = .info
            value = "Disabled"
            detail = "The filter is disabled; Kancerbero keeps monitoring with NetworkStatistics."
        default:
            level = .info
            value = enabled ? "Enabled" : "Disabled"
            detail = enabled
                ? "Watched processes ask for approval before each new connection. Other traffic is observed only."
                : "The filter is disabled; Kancerbero keeps monitoring with NetworkStatistics."
        }

        return statusRow(level,
                         title: "Filter configuration",
                         value: value,
                         detail: detail,
                         actionTitle: enabled ? "Disable" : "Enable",
                         actionDisabled: filter.isBusy || !filter.controller.isSupported,
                         action: {
                             Task {
                                 if enabled {
                                     await filter.disableFilter()
                                 } else {
                                     await filter.enableFilter()
                                 }
                             }
                         })
    }

    // MARK: - Setup guidance

    private var showsSetupSteps: Bool {
        !model.hasFullDataAccess
            || !model.daemonHelperPresent
            || !model.daemonPlistPresent
    }

    private var setupSteps: some View {
        VStack(alignment: .leading, spacing: 7) {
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

    private func stepRow(_ number: Int, _ text: String, done: Bool) -> some View {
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

    @ViewBuilder
    private var primaryActionButton: some View {
        if !model.daemonHelperPresent || !model.daemonPlistPresent {
            // "Reveal app in Finder" is already in the rail action list.
            EmptyView()
        } else {
            switch model.serviceStatus {
            case .notRegistered:
                if model.serviceNeedsApproval {
                    railAction("Open Login Items", prominent: true) {
                        model.openLoginItemsSettings()
                    }
                    .disabled(model.serviceActionInFlight)
                } else {
                    railAction("Enable background service", prominent: true) {
                        Task { await model.registerDaemonService() }
                    }
                    .disabled(model.serviceActionInFlight || !model.canManageDaemonService)
                    .help(model.canManageDaemonService
                          ? "Register the background helper with macOS."
                          : "The background daemon can only be registered from the installed app in /Applications.")
                }
            case .requiresApproval:
                railAction("Open Login Items", prominent: true) {
                    model.openLoginItemsSettings()
                }
                .disabled(model.serviceActionInFlight)
            case .enabled:
                if model.usingDaemon || model.daemonProcessRunning {
                    // Retry connection and Repair… are in the rail.
                    EmptyView()
                } else {
                    railAction("Repair / re-register…", prominent: true) {
                        showRepairConfirmation = true
                    }
                    .disabled(!canRepair)
                }
            case .notFound:
                railAction("Repair / re-register…", prominent: true) {
                    showRepairConfirmation = true
                }
                .disabled(!canRepair)
            @unknown default:
                EmptyView()
            }
        }
    }

    /// The prominent button already offers a repair in these states, so the
    /// secondary "Repair…" would be a duplicate.
    private var showsExplicitRepair: Bool {
        guard canRepair, model.serviceStatus != .notFound else { return false }
        guard model.daemonHelperPresent, model.daemonPlistPresent else { return false }
        if model.serviceStatus == .enabled,
           !model.usingDaemon,
           !model.daemonProcessRunning {
            return false
        }
        return true
    }

    private var canRetryConnection: Bool {
        !model.usingDaemon
            && !model.isConnectingToDaemon
            && !model.serviceActionInFlight
            && model.serviceStatus == .enabled
    }

    private var canRepair: Bool {
        model.canManageDaemonService
            && !model.serviceNeedsApproval
            && !model.serviceActionInFlight
            && !model.isConnectingToDaemon
            && model.daemonHelperPresent
            && model.daemonPlistPresent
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

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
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
