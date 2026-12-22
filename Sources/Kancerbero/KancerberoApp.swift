import SwiftUI
import KancerberoCore

@main
struct KancerberoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @State private var disk = DiskModel()
    @State private var routeTable = RouteTableModel()
    @State private var applications = ApplicationsModel()
    @State private var ui = UIState()
    @State private var filter = FilterModel()
    @State private var dockIcon = DockIconController()
    @State private var homebrew = HomebrewModel()
    @State private var updater = UpdaterModel()
    @AppStorage(KBPreferences.dockIconStyleKey)
    private var dockIconStyle = KBPreferences.dockIconStyleDefault
    @AppStorage("applicationsTab")
    private var applicationsTabRaw = ApplicationsTab.inventory.rawValue

    private var currentApplicationsTab: ApplicationsTab {
        ApplicationsTab.fromCommandLine()
            ?? ApplicationsTab(rawValue: applicationsTabRaw)
            ?? .inventory
    }

    init() {
        UserDefaults.standard.set(KBPreferences.helpDelayMilliseconds,
                                  forKey: KBPreferences.initialToolTipDelayKey)
        KBAppearance.applyStored()
        FilterLog.sink = { level, message in
            switch level {
            case .debug: KBLog.debug(message, category: .filter)
            case .info: KBLog.info(message, category: .filter)
            case .notice: KBLog.notice(message, category: .filter)
            case .warning: KBLog.warning(message, category: .filter)
            case .error: KBLog.error(message, category: .filter)
            }
        }
        _ = InstallStateStore.shared
        AppServices.shared.configure(model: model, disk: disk,
                                     filter: filter, dockIcon: dockIcon)
    }

    private var settingsOnlyLaunch: Bool {
        CommandLine.arguments.contains("--settings-only")
    }

    private var systemStatusOnlyLaunch: Bool {
        CommandLine.arguments.contains("--system-status-only")
    }

    private var filterOnlyLaunch: Bool {
        CommandLine.arguments.contains("--filter-on")
            || CommandLine.arguments.contains("--filter-off")
    }

    var body: some Scene {
        WindowGroup(id: MainWindow.id) {
            RootView()
                .environment(model)
                .environment(disk)
                .environment(routeTable)
                .environment(applications)
                .environment(ui)
                .environment(filter)
                .environment(homebrew)
                .environment(updater)
                .registerAppWindowBridge()
                .task {
                    await AppStartup.run(model: model, disk: disk,
                                         filter: filter, dockIcon: dockIcon)
                }
        }
        .defaultLaunchBehavior(settingsOnlyLaunch || systemStatusOnlyLaunch
                               || filterOnlyLaunch ? .suppressed : .presented)
        .restorationBehavior(.disabled)
        .defaultSize(width: 1440, height: 860)
        .windowStyle(.titleBar)
        .windowResizability(.contentMinSize)
        .commands {
            SidebarCommands()

#if !APP_STORE
            SetupCommands()
#endif

            SettingsCommands()

            CommandGroup(replacing: .appInfo) {
                Button("About Kancerbero") {
                    AboutPanel.present()
                }
            }

#if !APP_STORE
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    updater.checkForUpdates()
                }
                .disabled(!updater.isEnabled || !updater.canCheckForUpdates)
            }
#endif

            CommandMenu("Sections") {
                ForEach(AppSection.allCases) { section in
                    Button(section.title) {
                        NotificationCenter.default.post(name: .kbSelectSection,
                                                        object: section.rawValue)
                    }
                    .keyboardShortcut(section.shortcut, modifiers: .command)
                }
            }

#if !APP_STORE
            CommandMenu("Daemon") {
                Button("Enable Background Daemon") {
                    Task { await model.registerDaemonService() }
                }
                .disabled(!model.canManageDaemonService
                          || model.serviceStatus == .enabled
                          || model.serviceActionInFlight)

                Button("Disable Background Daemon") {
                    Task { await model.unregisterDaemonService() }
                }
                .disabled(!model.canManageDaemonService
                          || model.serviceStatus == .notRegistered
                          || model.serviceActionInFlight)

                Divider()

                Button("Open Login Items Settings…") {
                    model.openLoginItemsSettings()
                }
            }
#endif

            CommandMenu("Dock Icon") {
                Picker("Dock icon", selection: $dockIconStyle) {
                    ForEach(DockIconStyle.allCases) { style in
                        Text(style.title).tag(style.rawValue)
                    }
                }
                .pickerStyle(.inline)

                Divider()

                Button("Clear History") {
                    model.clearHistories()
                }
            }

            CommandGroup(after: .sidebar) {
                Button("Toggle Dashboard Cards") {
                    NotificationCenter.default.post(name: .kbToggleAllCards, object: nil)
                }
                .keyboardShortcut("h", modifiers: [.command, .shift])
            }

            CommandGroup(after: .newItem) {
                Button("Refresh Now") {
                    model.refreshNow()
                    Task { await disk.refreshInventory(force: true) }
                    Task { await routeTable.refresh() }
                    Task {
                        if currentApplicationsTab == .homebrew {
                            await homebrew.refresh(force: true)
                        } else {
                            await applications.refresh(force: true)
                        }
                    }
                }
                .keyboardShortcut("r")
                Button(model.isPaused
                       ? LocalizedStringKey("Resume")
                       : LocalizedStringKey("Pause")) {
                    model.isPaused.toggle()
                }
                .keyboardShortcut(.space, modifiers: [])
            }
        }

        WindowGroup("System status", id: SystemStatusWindow.id) {
            SystemStatusView()
                .environment(model)
                .environment(filter)
                .registerAppWindowBridge()
                .task {
                    await AppStartup.run(model: model, disk: disk,
                                         filter: filter, dockIcon: dockIcon)
                }
        }
        .defaultLaunchBehavior(systemStatusOnlyLaunch ? .presented : .suppressed)
        .defaultSize(width: 1180, height: 760)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)

#if !APP_STORE
        Window("Set up Kancerbero", id: SetupWindow.id) {
            SetupView()
                .environment(model)
                .environment(filter)
        }
        .defaultSize(width: 900, height: 660)
        .windowResizability(.contentMinSize)
#endif

        Window("Filter rules", id: FilterRulesWindow.id) {
            FilterRulesView()
                .environment(filter)
        }
        .defaultSize(width: 820, height: 580)
        .windowResizability(.contentMinSize)

        WindowGroup("Disk Info", id: DiskItemInfoWindow.id,
                    for: String.self) { $itemID in
            DiskItemInfoWindowView(itemID: itemID)
                .environment(disk)
        }
        .defaultSize(width: 560, height: 680)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)

        WindowGroup("Process Inspector", id: ProcessInspectorWindow.id,
                    for: KBProcessKey.self) { $key in
            ProcessInspectorWindowView(key: key)
                .environment(model)
                .environment(filter)
                .environment(ui)
        }
        .defaultSize(width: 1040, height: 660)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)

        Window("Connection history", id: ConnectionHistoryWindow.id) {
            ConnectionHistoryView()
                .environment(model)
                .environment(filter)
        }
        .defaultSize(width: 1_460, height: 740)
        .windowResizability(.contentMinSize)

#if APP_STORE
        Window("App Store version", id: AppStoreLimitationsWindow.id) {
            AppStoreLimitationsView()
        }
        .defaultSize(width: 620, height: 520)
        .windowResizability(.contentMinSize)
#endif

        WindowGroup("Settings", id: SettingsWindow.id) {
            SettingsView()
                .environment(model)
                .environment(filter)
                .environment(updater)
                .registerAppWindowBridge()
                .task {
                    await AppStartup.run(model: model, disk: disk,
                                         filter: filter, dockIcon: dockIcon)
                }
        }
        .defaultLaunchBehavior(settingsOnlyLaunch ? .presented : .suppressed)
        .defaultSize(width: 940, height: 680)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)
    }
}
