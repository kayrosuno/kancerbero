import AppKit
import SwiftUI
import KancerberoCore

/// First-run assistant. It attempts the two system registrations when the
/// window is auto-presented, explains the macOS approvals and shows live
/// status while the user is in System Settings.
struct SetupView: View {
    @Environment(AppModel.self) private var model
    @Environment(FilterModel.self) private var filter
    @Environment(\.dismissWindow) private var dismissWindow

    @State private var setup = SetupModel()
    @State private var guide: ActivationGuide?

    var body: some View {
        HStack(spacing: 0) {
            rail
            Divider()
            detail
        }
        .frame(minWidth: 820, minHeight: 560)
        .background(Color(nsColor: .windowBackgroundColor))
        .task {
            setup.windowDidAppear(model: model, filter: filter)
            while !Task.isCancelled {
                await setup.refreshNow(model: model, filter: filter)
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                await setup.refreshNow(model: model, filter: filter, recheckPending: true)
            }
        }
        .sheet(item: $guide) { guide in
            ActivationGuideView(guide: guide)
                .environment(model)
                .environment(filter)
        }
        .onDisappear {
            setup.windowDidDisappear()
        }
    }

    // MARK: - Rail

    private var rail: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                AppLogoView(size: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Set up Kancerbero")
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                    Text("System access")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.bottom, 6)

            ForEach(SetupModel.Step.activeSteps) { step in
                stepRow(step)
            }

            Spacer(minLength: 0)

            Button {
                KBLog.revealInFinder()
            } label: {
                Label("Reveal logs in Finder", systemImage: "doc.text.magnifyingglass")
                    .font(.system(size: 10))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)

            Text(KBLog.directory.path)
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.tertiary)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
        .padding(18)
        .frame(width: 236)
        .background(.regularMaterial)
    }

    private func stepRow(_ step: SetupModel.Step) -> some View {
        let current = setup.step == step
        let done = isStepDone(step)
        return Button {
            setup.select(step)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: done ? "checkmark.circle.fill" : step.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(done ? Color.green
                                          : (current ? Color.accentColor : Color.secondary))
                    .frame(width: 16)
                Text(step.title)
                    .font(.system(size: 11, weight: current ? .semibold : .regular))
                    .foregroundStyle(current ? Color.primary : Color.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(current ? Color.accentColor.opacity(0.12) : Color.clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(step.title)
        .accessibilityValue(done ? "Completed" : (current ? "Current step" : ""))
    }

    // MARK: - Detail

    private var detail: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(setup.step.title)
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                Text("Step \(stepNumber) of \(SetupModel.Step.activeSteps.count)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ScrollView {
                stepContent
                    .padding(.bottom, 6)
            }

            Divider()
            footer
        }
        .padding(20)
    }

    @ViewBuilder
    private var stepContent: some View {
        switch setup.step {
        case .welcome: welcomeStep
        case .daemon: daemonStep
        case .menuBar: menuBarStep
        case .networkExtension: networkExtensionStep
        case .optional: optionalStep
        case .finish: finishStep
        }
    }

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: 12) {
#if APP_STORE
            Text("Kancerbero uses macOS background components to filter network connections. macOS asks you to approve each one; Kancerbero cannot approve them for you.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            stepBullet(String(localized: "Menu bar icon", comment: "Setup"), symbol: "menubar.rectangle",
                       detail: String(localized: "A login item that shows filter status in the menu bar and keeps running when the Kancerbero window is closed.", comment: "Setup"))
            stepBullet(String(localized: "Network extension", comment: "Setup"), symbol: "network.badge.shield.half.filled",
                       detail: String(localized: "A system extension that observes connections and asks before watched processes connect out.", comment: "Setup"))
            stepBullet(String(localized: "Optional access", comment: "Setup"), symbol: "lock.shield",
                       detail: String(localized: "DNS capture can be enabled now or later.", comment: "Setup"))

            if setup.isWorking {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Requesting access from macOS…")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            Text("Kancerbero attempts to register the menu bar login item and activate the network extension during setup. macOS will guide you to System Settings.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.07),
                            in: RoundedRectangle(cornerRadius: KBTheme.smallRadius,
                                                 style: .continuous))
#else
            Text("Kancerbero uses two macOS components to read system data and filter network connections. macOS asks you to approve each one; Kancerbero cannot approve them for you.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            stepBullet(String(localized: "Background service", comment: "Setup"), symbol: "gearshape.2",
                       detail: String(localized: "A privileged helper that reads system data and moves protected files to the Trash.", comment: "Setup"))
            stepBullet(String(localized: "Network extension", comment: "Setup"), symbol: "network.badge.shield.half.filled",
                       detail: String(localized: "A system extension that observes connections and asks before watched processes connect out.", comment: "Setup"))
            stepBullet(String(localized: "Optional access", comment: "Setup"), symbol: "lock.shield",
                       detail: String(localized: "Full Disk Access and DNS capture can be enabled now or later.", comment: "Setup"))

            if setup.isWorking {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Requesting access from macOS…")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            Text("Kancerbero attempts both registrations during setup. macOS will guide you to System Settings.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.07),
                            in: RoundedRectangle(cornerRadius: KBTheme.smallRadius,
                                                 style: .continuous))
#endif

            if !model.appIsInApplications {
                statusPanel(
                    String(localized: "Kancerbero is not in /Applications", comment: "Setup"),
                    detail: String(localized: "Background items and system extensions are only approved from the installed app. Move Kancerbero to /Applications and reopen it.", comment: "Setup"),
                    tint: .orange,
                    symbol: "exclamationmark.triangle.fill"
                )
                HStack(spacing: 8) {
                    Button("Reveal in Finder") { model.revealAppInFinder() }
                    Button("Open Applications folder") { model.openApplicationsFolder() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private var daemonStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            statusPanel(daemonState.title, detail: daemonState.detail,
                        tint: daemonState.tint, symbol: daemonState.symbol)

            Text("Approving the item in Login Items & Extensions lets the helper start at login and answer Kancerbero over XPC. Kancerbero works in local mode without it, with fewer capabilities.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                if model.serviceStatus == .notRegistered,
                   model.canManageDaemonService,
                   model.daemonHelperPresent,
                   model.daemonPlistPresent {
                    Button("Enable background service") {
                        setup.registerDaemon(model: model)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.serviceActionInFlight)
                }

                if model.serviceStatus == .requiresApproval || model.serviceNeedsApproval {
                    Button("Open Login Items") {
                        model.openLoginItemsSettings()
                    }
                    .buttonStyle(.borderedProminent)
                }

                if model.serviceStatus == .enabled && !model.usingDaemon {
                    Button("Retry connection") {
                        setup.retryDaemon(model: model)
                    }
                    .buttonStyle(.bordered)
                }

                Button("How to approve…") {
                    guide = .backgroundService
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.regular)

            if let error = model.serviceError {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

#if DEBUG
            Text("Debug builds cannot register the background service. Use a signed, notarized build installed in /Applications.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
#endif
        }
    }

    private var menuBarStep: some View {
#if APP_STORE
        VStack(alignment: .leading, spacing: 12) {
            statusPanel(menuBarState.title, detail: menuBarState.detail,
                        tint: menuBarState.tint, symbol: menuBarState.symbol)

            Text("The menu bar icon runs as a macOS login item, independent of the app window, and shows filter status and pending approvals. You can also turn it on or off in Settings → Interface → Menu bar.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                if model.menuBarServiceStatus == .notRegistered,
                   model.canManageMenuBarService,
                   model.menuBarHelperPresent {
                    Button("Enable menu bar icon") {
                        setup.registerMenuBar(model: model)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.menuBarServiceActionInFlight)
                }

                if model.menuBarServiceStatus == .requiresApproval || model.menuBarServiceNeedsApproval {
                    Button("Open Login Items") {
                        model.openLoginItemsSettings()
                    }
                    .buttonStyle(.borderedProminent)
                }

                Button("Check again") {
                    setup.checkAgain(model: model, filter: filter)
                }
                .buttonStyle(.bordered)

                Button("How to approve…") {
                    guide = .menuBarItem
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.regular)

            if let error = model.menuBarServiceError {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

#if DEBUG
            Text("Debug builds cannot register the menu bar login item. Use a signed build installed in /Applications.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
#endif
        }
#else
        EmptyView()
#endif
    }

    private var networkExtensionStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            statusPanel(filterState.title, detail: filterState.detail,
                        tint: filterState.tint, symbol: filterState.symbol)

            Text("macOS activates the system extension from Login Items & Extensions and then asks for permission to filter network content. Kancerbero reconnects automatically when both approvals are done.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                if filter.controller.isSupported,
                   !filter.controller.state.isEnabled,
                   !filter.controller.requiresReboot {
                    Button("Enable network extension") {
                        setup.enableFilter(filter: filter)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(filter.isBusy || filter.controller.isActivating)
                }

                if filter.filterHealth == .requiresApproval {
                    Button("Open Login Items") {
                        model.openLoginItemsSettings()
                    }
                    .buttonStyle(.borderedProminent)
                }

                Button("Check again") {
                    setup.checkAgain(model: model, filter: filter)
                }
                .buttonStyle(.bordered)

                Button("Copy diagnostics") {
                    filter.controller.copyDiagnostics()
                }
                .buttonStyle(.bordered)

                Button("How to approve…") {
                    guide = .networkExtension
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.regular)

            if let error = filter.controller.lastError {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if case .failed = filter.filterHealth,
               let guidance = filter.controller.activationGuidance {
                Text(guidance)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var optionalStep: some View {
        VStack(alignment: .leading, spacing: 12) {
#if APP_STORE
            Text("DNS capture is optional. You can enable it now or skip it and come back from System status at any time.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
#else
            Text("These steps are optional. You can enable them now or skip them and come back from System status at any time.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            statusPanel(model.fullDiskAccessValue,
                        detail: model.fullDiskAccessDetail,
                        tint: model.fullDiskAccessTint,
                        symbol: model.fullDiskAccess == .granted
                            ? "checkmark.seal.fill" : "lock.shield.fill")
            HStack(spacing: 8) {
                Button("Open Full Disk Access") {
                    model.openFullDiskAccessSettings()
                }
                .buttonStyle(.bordered)
                Button("Check again") {
                    model.refreshFullDiskAccess(force: true)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.regular)
#endif

            statusPanel(dnsState.title, detail: dnsState.detail,
                        tint: dnsState.tint, symbol: "globe")
            HStack(spacing: 8) {
                if filter.dns.isSupported, !filter.dns.isManagerEnabled {
                    Button("Enable DNS capture") {
                        setup.enableDNS(filter: filter)
                    }
                    .buttonStyle(.bordered)
                    .disabled(filter.isDNSBusy)
                }
            }
            .controlSize(.regular)
        }
    }

    private var finishStep: some View {
        let warnings = SetupModel.warnings(model: model, filter: filter)
        return VStack(alignment: .leading, spacing: 12) {
            if warnings.isEmpty {
#if APP_STORE
                statusPanel(String(localized: "Everything is ready", comment: "Setup finish"),
                            detail: String(localized: "The menu bar icon and the network extension are ready. Kancerbero will keep their status in System status.", comment: "Setup finish"),
                            tint: .green,
                            symbol: "checkmark.seal.fill")
#else
                statusPanel(String(localized: "Everything is ready", comment: "Setup finish"),
                            detail: String(localized: "The background service and the network extension are connected. Kancerbero will keep their status in System status.", comment: "Setup finish"),
                            tint: .green,
                            symbol: "checkmark.seal.fill")
#endif
            } else {
                statusPanel(String(localized: "You can finish now", comment: "Setup finish"),
                            detail: String(localized: "Some components are still pending. Kancerbero works with reduced capabilities and you can retry from System status.", comment: "Setup finish"),
                            tint: .orange,
                            symbol: "exclamationmark.triangle.fill")
                ForEach(warnings, id: \.self) { warning in
                    Label(warning, systemImage: "circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Logs")
                    .font(.system(size: 11, weight: .semibold))
                Text(KBLog.directory.path)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Text("Installation record")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.top, 4)
                Text(InstallStateStore.shared.stateFileURL.path)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Button("Reveal logs in Finder") {
                    KBLog.revealInFinder()
                }
                .buttonStyle(.borderless)
                .font(.system(size: 10))
                .padding(.top, 2)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: KBTheme.smallRadius,
                                             style: .continuous))
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 8) {
            if !setup.isFirstStep {
                Button("Back") {
                    setup.goBack()
                }
                .buttonStyle(.bordered)
            }

            Spacer(minLength: 8)

            if setup.isFirstStep {
                Button("Set up later") {
                    dismissWindow(id: SetupWindow.id)
                }
                .buttonStyle(.borderless)
                Button("Start") {
                    setup.goNext()
                }
                .buttonStyle(.borderedProminent)
            } else if setup.isLastStep {
                Button("Finish") {
                    _ = setup.finish(model: model, filter: filter)
                    dismissWindow(id: SetupWindow.id)
                }
                .buttonStyle(.borderedProminent)
            } else {
                if setup.step == .optional {
                    Button("Skip for now") {
                        setup.goNext()
                    }
                    .buttonStyle(.borderless)
                }
                Button("Continue") {
                    setup.goNext()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    // MARK: - Status

    private var stepNumber: Int {
        (SetupModel.Step.activeSteps.firstIndex(of: setup.step) ?? 0) + 1
    }

    private func isStepDone(_ step: SetupModel.Step) -> Bool {
        switch step {
        case .welcome: return false
        case .daemon: return model.usingDaemon
        case .menuBar: return model.menuBarServiceStatus == .enabled
        case .networkExtension: return filter.filterHealth == .running
        case .optional:
#if APP_STORE
            return filter.dns.isManagerEnabled
#else
            return model.hasFullDataAccess || filter.dns.isManagerEnabled
#endif
        case .finish: return setup.didComplete
        }
    }

#if APP_STORE
    private var menuBarState: (title: String, detail: String, tint: Color, symbol: String) {
        guard model.menuBarHelperPresent else {
            return (String(localized: "Incomplete app", comment: "Setup"),
                    String(localized: "This bundle is missing its menu bar helper. Reinstall Kancerbero.", comment: "Setup"),
                    .red, "exclamationmark.triangle.fill")
        }
        if !model.canManageMenuBarService, model.menuBarServiceStatus == .notRegistered {
            return (String(localized: "Cannot register here", comment: "Setup"),
                    model.appIsInApplications
                        ? String(localized: "Development builds cannot register the menu bar login item. Use a signed build.", comment: "Setup")
                        : String(localized: "Move Kancerbero to /Applications before enabling the menu bar icon.", comment: "Setup"),
                    .orange, "exclamationmark.triangle.fill")
        }
        switch model.menuBarServiceStatus {
        case .enabled:
            return (String(localized: "Connected", comment: "Setup"),
                    String(localized: "The menu bar login item is registered and approved.", comment: "Setup"),
                    .green, "checkmark.seal.fill")
        case .requiresApproval:
            return (String(localized: "Approval required", comment: "Setup"),
                    String(localized: "Allow Kancerbero Menu Bar in System Settings → General → Login Items & Extensions → Allow in the Background.", comment: "Setup"),
                    .orange, "exclamationmark.shield.fill")
        case .notRegistered:
            return (String(localized: "Not registered", comment: "Setup"),
                    String(localized: "Enable the menu bar icon so Kancerbero can show filter status while its window is closed.", comment: "Setup"),
                    .secondary, "menubar.rectangle")
        case .notFound:
            return (String(localized: "Not found", comment: "Setup"),
                    String(localized: "Reinstall Kancerbero from a complete, signed build.", comment: "Setup"),
                    .red, "xmark.octagon.fill")
        @unknown default:
            return (String(localized: "Unknown", comment: "Setup"),
                    String(localized: "Refresh the status.", comment: "Setup"),
                    .secondary, "questionmark.circle")
        }
    }
#endif

    private var daemonState: (title: String, detail: String, tint: Color, symbol: String) {
        guard model.daemonHelperPresent, model.daemonPlistPresent else {
            return (String(localized: "Incomplete app", comment: "Setup"),
                    String(localized: "This bundle is missing its background helper. Reinstall Kancerbero.", comment: "Setup"),
                    .red, "exclamationmark.triangle.fill")
        }
        if !model.canManageDaemonService, model.serviceStatus == .notRegistered {
            return (String(localized: "Cannot register here", comment: "Setup"),
                    model.appIsInApplications
                        ? String(localized: "Debug builds cannot register the background service. Use a signed build.", comment: "Setup")
                        : String(localized: "Move Kancerbero to /Applications before enabling the background service.", comment: "Setup"),
                    .orange, "exclamationmark.triangle.fill")
        }
        switch model.serviceStatus {
        case .notRegistered:
            return (String(localized: "Not registered", comment: "Setup"),
                    String(localized: "Enable the background service so Kancerbero can read system data and remove protected leftovers.", comment: "Setup"),
                    .secondary, "gearshape.2")
        case .requiresApproval:
            return (String(localized: "Approval required", comment: "Setup"),
                    String(localized: "Allow Kancerbero in System Settings → General → Login Items & Extensions → Allow in the Background.", comment: "Setup"),
                    .orange, "exclamationmark.shield.fill")
        case .enabled:
            if model.usingDaemon {
                return (String(localized: "Connected", comment: "Setup"),
                        String(localized: "The privileged helper is running and answering over XPC.", comment: "Setup"),
                        .green, "checkmark.seal.fill")
            }
            if model.daemonProcessRunning {
                return (String(localized: "Starting", comment: "Setup"),
                        String(localized: "The service is registered and its process is running; waiting for the XPC handshake.", comment: "Setup"),
                        .orange, "clock.fill")
            }
            return (String(localized: "Registered, not running", comment: "Setup"),
                    String(localized: "Approve the item in Login Items & Extensions, then retry the connection.", comment: "Setup"),
                    .orange, "exclamationmark.shield.fill")
        case .notFound:
            return (String(localized: "Not found", comment: "Setup"),
                    String(localized: "Reinstall Kancerbero from a complete, signed build.", comment: "Setup"),
                    .red, "xmark.octagon.fill")
        @unknown default:
            return (String(localized: "Unknown", comment: "Setup"), String(localized: "Refresh the status.", comment: "Setup"), .secondary, "questionmark.circle")
        }
    }

    private var filterState: (title: String, detail: String, tint: Color, symbol: String) {
        if !filter.controller.isSupported {
            return (String(localized: "Unsupported build", comment: "Setup"),
                    String(localized: "This build does not embed the filter system extension. Use a signed Developer ID build installed in /Applications.", comment: "Setup"),
                    .secondary, "network.slash")
        }
        switch filter.filterHealth {
        case .running:
            return (String(localized: "Running", comment: "Setup"), String(localized: "The extension is approved and answering over XPC.", comment: "Setup"),
                    .green, "checkmark.seal.fill")
        case .configuredNotRunning:
            return (String(localized: "Enabled, not answering", comment: "Setup"),
                    String(localized: "The filter is configured but the extension is not connected yet. Retry the connection from System status.", comment: "Setup"),
                    .orange, "exclamationmark.shield.fill")
        case .disabled:
            return (String(localized: "Not enabled", comment: "Setup"),
                    String(localized: "Enable the network extension to observe connections and ask before watched processes connect out.", comment: "Setup"),
                    .secondary, "network")
        case .requiresApproval:
            if filter.controller.requiresReboot {
                return (String(localized: "Restart required", comment: "Setup"),
                        filter.controller.activationGuidance
                            ?? String(localized: "Restart the Mac to finish activating the extension.", comment: "Setup"),
                        .orange, "arrow.clockwise.circle.fill")
            }
            return (String(localized: "Approval required", comment: "Setup"),
                    String(localized: "Approve Kancerbero Filter in System Settings → General → Login Items & Extensions → Network Extensions.", comment: "Setup"),
                    .orange, "exclamationmark.shield.fill")
        case .activating:
            return (String(localized: "Activating…", comment: "Setup"), String(localized: "macOS is installing the system extension.", comment: "Setup"),
                    .orange, "clock.fill")
        case .notInstalled:
            return (String(localized: "Not installed", comment: "Setup"), String(localized: "Install the filter extension to continue.", comment: "Setup"),
                    .secondary, "network")
        case .unsupported:
            return (String(localized: "Unsupported build", comment: "Setup"),
                    String(localized: "This build cannot host the network extension.", comment: "Setup"),
                    .secondary, "network.slash")
        case .failed(let message):
            return (String(localized: "Activation failed", comment: "Setup"), message, .red, "xmark.octagon.fill")
        }
    }

    private var dnsState: (title: String, detail: String, tint: Color, symbol: String) {
        if !filter.dns.isSupported {
            return (String(localized: "DNS capture unavailable", comment: "Setup"),
                    String(localized: "This build does not carry the DNS proxy entitlement.", comment: "Setup"),
                    .secondary, "globe")
        }
        if filter.dns.isManagerEnabled {
            return (String(localized: "Capturing DNS", comment: "Setup"),
                    String(localized: "The DNS proxy is enabled and relaying queries to your configured resolver.", comment: "Setup"),
                    .green, "checkmark.seal.fill")
        }
        return (String(localized: "DNS capture off", comment: "Setup"),
                String(localized: "Optionally enable the DNS proxy to observe queries. It uses the same system extension as the content filter.", comment: "Setup"),
                .secondary, "globe")
    }

    // MARK: - Components

    private func statusPanel(_ title: String,
                            detail: String,
                            tint: Color,
                            symbol: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: KBTheme.smallRadius,
                                         style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .strokeBorder(tint.opacity(0.25), lineWidth: 1)
        }
    }

    private func stepBullet(_ title: String, symbol: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
