import AppKit
import SwiftUI
import KancerberoFilterContract

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(DiskModel.self) private var disk
    @Environment(ApplicationsModel.self) private var applications
    @Environment(HomebrewModel.self) private var homebrew
    @Environment(FilterModel.self) private var filter
    @Environment(UIState.self) private var ui
    @Environment(\.openWindow) private var openWindow
    @AppStorage("selectedSection") private var sectionRaw = AppSection.networking.rawValue
    @AppStorage("networkingTab") private var tabRaw = NetworkingTab.interfaces.rawValue
    @AppStorage("diskTab") private var diskTabRaw = DiskTab.volumes.rawValue
    @AppStorage("applicationsTab") private var applicationsTabRaw = ApplicationsTab.inventory.rawValue
    @AppStorage(KBPreferences.tabAnimationsKey)
    private var tabAnimations = KBPreferences.tabAnimationsDefault
    @AppStorage(KBPreferences.appearanceModeKey)
    private var appearanceRaw = KBPreferences.appearanceModeDefault
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var columnVisibility: NavigationSplitViewVisibility
    /// Request currently on screen. A real state binding (unlike a read-only
    /// Binding over `filter.pending`) so `dismiss()` always closes the sheet.
    @State private var approvalRequest: FilterRequest?

    /// Command-line and screenshot launches must not overwrite the sidebar
    /// visibility the user left the main window in.
    private static let sidebarPersistenceDisabled =
        CommandLine.arguments.contains("--sidebar-collapsed")
            || CommandLine.arguments.contains("--screenshot")
            || CommandLine.arguments.contains("--screenshot-dock")

    init() {
        let arguments = CommandLine.arguments
        let collapsed: Bool
        if arguments.contains("--sidebar-collapsed") {
            collapsed = true
        } else if arguments.contains("--screenshot")
                    || arguments.contains("--screenshot-dock") {
            collapsed = false
        } else {
            collapsed = UserDefaults.standard.bool(
                forKey: KBPreferences.mainSidebarCollapsedKey)
        }
        _columnVisibility = State(initialValue: collapsed ? .detailOnly : .all)
    }

    /// Command-line values are screenshot-only overrides; they win over the
    /// persisted selection without writing to UserDefaults.
    private var currentSection: AppSection {
        AppSection.fromCommandLine()
            ?? AppSection(rawValue: sectionRaw)
            ?? .networking
    }

    /// The section binding setter and the menu notification are the only
    /// transaction owners for section changes; the sidebar highlight and the
    /// detail transition animate from this same transaction.
    private var sectionAnimation: Animation? {
        KBPreferences.tabAnimation(stored: tabAnimations,
                                   reduceMotion: reduceMotion,
                                   duration: 0.3)
    }

    private var sectionTransition: AnyTransition {
        KBPreferences.enabled(stored: tabAnimations, reduceMotion: reduceMotion)
            ? .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                          removal: .opacity)
            : .identity
    }

    private var cardsAnimation: Animation? {
        KBPreferences.collapseAnimation(stored: tabAnimations,
                                        reduceMotion: reduceMotion)
    }

    private var selection: Binding<AppSection?> {
        Binding(
            get: { currentSection },
            set: { value in
                guard let value else { return }
                selectSection(value)
            }
        )
    }

    private func selectSection(_ section: AppSection) {
        withAnimation(sectionAnimation) {
            sectionRaw = section.rawValue
        }
    }

    private var networkingTab: Binding<NetworkingTab> {
        Binding(
            get: {
                NetworkingTab.fromCommandLine()
                    ?? NetworkingTab(rawValue: tabRaw)
                    ?? .interfaces
            },
            set: { tabRaw = $0.rawValue }
        )
    }

    private var diskTab: Binding<DiskTab> {
        Binding(
            get: {
                DiskTab.fromCommandLine()
                    ?? DiskTab(rawValue: diskTabRaw)
                    ?? .volumes
            },
            set: { diskTabRaw = $0.rawValue }
        )
    }

    private var applicationsTab: Binding<ApplicationsTab> {
        Binding(
            get: {
                ApplicationsTab.fromCommandLine()
                    ?? ApplicationsTab(rawValue: applicationsTabRaw)
                    ?? .inventory
            },
            set: { applicationsTabRaw = $0.rawValue }
        )
    }

    private static let contentMinWidth: CGFloat = 1088
    private static let windowMinWidth = KBTheme.sidebarWidth + contentMinWidth

    /// With the sidebar hidden the window can shrink by the freed space;
    /// showing it again restores the full minimum.
    private var minimumWidth: CGFloat {
        columnVisibility == .detailOnly ? Self.contentMinWidth : Self.windowMinWidth
    }

    private var appearanceMode: KBAppearanceMode {
        KBAppearanceMode(rawValue: appearanceRaw) ?? .system
    }

    private var appearanceIsDark: Bool {
        colorScheme == .dark
    }

    private var appearanceHelp: String {
        appearanceIsDark
            ? String(localized: "Switch to Light Appearance", comment: "Appearance help")
            : String(localized: "Switch to Dark Appearance", comment: "Appearance help")
    }

    var body: some View {
        @Bindable var model = model

        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(selection: selection)
                // Fixed column: resizing the window or dragging the divider
                // can never leave the sidebar partially visible. Hiding it
                // through the toggle/menu still collapses it entirely.
                .navigationSplitViewColumnWidth(min: KBTheme.sidebarWidth,
                                                ideal: KBTheme.sidebarWidth,
                                                max: KBTheme.sidebarWidth)
        } detail: {
            VStack(spacing: 0) {
                // Section tables report their whole content height as their
                // ideal size. Without a size proposal from here,
                // NavigationSplitView grows the detail to that ideal (the
                // Daemons and Applications tables have thousands of rows) and
                // centers it in the window, drawing the section header and
                // cards under the titlebar. Pinning each section to the
                // proposed size keeps tables scrollable inside the window.
                GeometryReader { proxy in
                    Group {
                        switch currentSection {
                        case .networking:
                            NetworkingView(tab: networkingTab)
                        case .disk:
                            DiskView(tab: diskTab)
                        case .daemons:
                            DaemonsView()
                        case .cpu:
                            CPUView()
                        case .memory:
                            MemoryView()
                        case .energy:
                            EnergyView()
                        case .applications:
                            ApplicationsView(tab: applicationsTab)
                        }
                    }
                    .id(currentSection)
                    .transition(sectionTransition)
                    .frame(width: proxy.size.width,
                           height: proxy.size.height,
                           alignment: .topLeading)
                }

                Divider().opacity(0.5)
                StatusBar(section: currentSection)
            }
            .background(KBTheme.background)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar {
            if #available(macOS 26.0, *) {
                ToolbarItemGroup(placement: .primaryAction) {
                    if columnVisibility == .detailOnly {
                        GlassEffectContainer(spacing: 0) {
                            HStack(spacing: 2) {
                                ForEach(AppSection.allCases) { section in
                                    SidebarSectionButton(section: section,
                                                         selected: currentSection == section) {
                                        selectSection(section)
                                    }
                                }
                            }
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .padding(.trailing, 6)
                    }
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItemGroup(placement: .primaryAction) {
                    if columnVisibility == .detailOnly {
                        SidebarSectionsSelector(currentSection: currentSection,
                                                onSelect: selectSection)
                    }
                }
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Button(action: toggleAppearance) {
                    Image(systemName: appearanceIsDark ? "sun.max" : "moon")
                }
                .help(appearanceHelp)
                .accessibilityLabel(appearanceHelp)
                .accessibilityIdentifier("toolbar.appearance")
                .contextMenu {
                    Button("Use System Appearance") {
                        useSystemAppearance()
                    }
                    .disabled(appearanceMode == .system)
                }

                Button(action: toggleAllCards) {
                    Image(systemName: ui.allCardsCollapsed
                          ? "rectangle.expand.vertical"
                          : "rectangle.compress.vertical")
                }
                .help(ui.allCardsCollapsed
                      ? "Show all dashboard cards"
                      : "Hide all dashboard cards")
                .accessibilityLabel(ui.allCardsCollapsed
                                    ? "Show all dashboard cards"
                                    : "Hide all dashboard cards")
                .accessibilityIdentifier("toolbar.cards")

                Picker("Interval", selection: $model.interval) {
                    Text("0.5 s").tag(0.5)
                    Text("1 s").tag(1.0)
                    Text("2 s").tag(2.0)
                    Text("5 s").tag(5.0)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 210)
                .accessibilityLabel("Interval")
                .help("Sampling interval")

                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        model.isPaused.toggle()
                    }
                } label: {
                    Image(systemName: model.isPaused ? "play.fill" : "pause.fill")
                }
                .help(model.isPaused ? "Resume" : "Pause")

                if currentSection == .disk && disk.isLoadingInventory {
                    ProgressView().controlSize(.small)
                }

                Button(action: refreshCurrentSection) {
                    Image(systemName: "arrow.clockwise")
                }
                .help(refreshHelp)
                .accessibilityIdentifier("toolbar.refresh")
            }
        }
        .task {
            syncApproval(filter.pending)
            await autoOpenWindowsIfRequested()
            consumeRoute()
        }
        .onOpenURL { url in
            AppRouter.shared.handle(url)
        }
        .onReceive(NotificationCenter.default.publisher(for: .kbOpenRoute)) { _ in
            consumeRoute()
        }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshServiceStatus()
            model.refreshMenuBarServiceStatus()
            Task {
                await filter.refreshActivationState(recheckPending: true)
            }
        }
        .sheet(item: $approvalRequest) { request in
            FilterApprovalSheet(request: request)
                .environment(filter)
        }
        .onChange(of: filter.pending) { _, pending in
            syncApproval(pending)
        }
        .onChange(of: appearanceRaw) { _, raw in
            KBAppearance.apply(
                KBAppearanceMode(rawValue: raw) ?? .system)
        }
        .onChange(of: columnVisibility) { _, visibility in
            guard !Self.sidebarPersistenceDisabled else { return }
            UserDefaults.standard.set(visibility == .detailOnly,
                                      forKey: KBPreferences.mainSidebarCollapsedKey)
        }
        .onReceive(NotificationCenter.default.publisher(for: .kbSelectSection)) { notification in
            guard let raw = notification.object as? String,
                  let section = AppSection(rawValue: raw) else { return }
            withAnimation(sectionAnimation) {
                sectionRaw = section.rawValue
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .kbToggleAllCards)) { _ in
            toggleAllCards()
        }
        .frame(minWidth: minimumWidth, minHeight: 640)
        .background(MainWindowReader().frame(width: 0, height: 0))
    }

    private func toggleAllCards() {
        withAnimation(cardsAnimation) {
            ui.setAllCardsCollapsed(!ui.allCardsCollapsed)
        }
    }

    private func toggleAppearance() {
        let next: KBAppearanceMode = appearanceIsDark ? .light : .dark
        appearanceRaw = next.rawValue
        KBAppearance.apply(next)
    }

    private func useSystemAppearance() {
        appearanceRaw = KBAppearanceMode.system.rawValue
        KBAppearance.apply(.system)
    }

    private func refreshCurrentSection() {
        switch currentSection {
        case .disk:
            Task { await disk.refreshInventory(force: true) }
        case .daemons:
            Task { await model.refreshDaemons() }
        case .networking, .cpu, .memory, .energy:
            model.refreshNow()
        case .applications:
            if applicationsTab.wrappedValue == .homebrew {
                Task { await homebrew.refresh(force: true) }
            } else {
                Task { await applications.refresh(force: true) }
            }
        }
    }

    private var refreshHelp: String {
        switch currentSection {
        case .disk: return String(localized: "Refresh volumes", comment: "Refresh help")
        case .daemons: return String(localized: "Refresh services", comment: "Refresh help")
        case .applications:
            return applicationsTab.wrappedValue == .homebrew
                ? String(localized: "Refresh Homebrew packages", comment: "Refresh help")
                : String(localized: "Rescan applications", comment: "Refresh help")
        default: return String(localized: "Refresh now", comment: "Refresh help")
        }
    }

    /// Keeps the presented request in step with the extension's pending list:
    /// close it as soon as it is resolved, and show the next one if any.
    private func syncApproval(_ pending: [FilterRequest]) {
        if let presented = approvalRequest,
           pending.contains(where: { $0.id == presented.id }) {
            return
        }
        // Nothing on screen, or the presented request was just resolved:
        // show the next one (or close the sheet when there is none).
        approvalRequest = pending.first
    }

    /// Handles a `kancerbero://` route sent by the menu bar login item.
    private func consumeRoute() {
        guard let route = AppRouter.shared.consume() else { return }
        switch route {
        case .main:
            MainWindowPresenter.open(using: openWindow)
        case .filter:
            sectionRaw = AppSection.networking.rawValue
            tabRaw = NetworkingTab.filter.rawValue
            MainWindowPresenter.open(using: openWindow)
        case .rules:
            openWindow(id: FilterRulesWindow.id)
        case .settings:
            openWindow(id: SettingsWindow.id)
        case .systemStatus:
            openWindow(id: SystemStatusWindow.id)
        case .filterOn:
            Task { await filter.enableFilter() }
        case .filterOff:
            Task { await filter.disableFilter() }
        case .setup:
            openWindow(id: SetupWindow.id)
        }
    }

    /// First-run assistant and the `--show-setup` / `--show-status` hooks.
    @MainActor
    private func autoOpenWindowsIfRequested() async {
        let arguments = CommandLine.arguments

#if !APP_STORE
        if arguments.contains("--show-setup") {
            try? await Task.sleep(for: .milliseconds(800))
            SetupLaunch.pendingOrigin = .diagnostic
            openWindow(id: SetupWindow.id)
            return
        }

        InstallStateStore.shared.adoptExistingInstallIfNeeded(model: model,
                                                              filter: filter)
        if InstallStateStore.shared.shouldAutoPresentOnboarding() {
            try? await Task.sleep(for: .milliseconds(800))
            SetupLaunch.pendingOrigin = .auto
            KBLog.notice("onboarding auto-presented", category: .onboarding)
            openWindow(id: SetupWindow.id)
        }
#endif

        guard arguments.contains("--show-status") else { return }
        try? await Task.sleep(for: .milliseconds(800))
        openWindow(id: SystemStatusWindow.id)
    }
}
