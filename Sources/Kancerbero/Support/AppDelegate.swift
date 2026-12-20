import AppKit

/// Supplies the Dock icon's right-click menu. The style is written to the same
/// `dockIconStyle` preference as the Dock Icon menu and Settings; the dock tile
/// itself is rendered by `DockIconController`, which polls that key.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var filterRequestObserver: DarwinNotificationObserver?
    private var windowRequestObserver: DarwinNotificationObserver?
    /// True while System Status is being presented so activation does not
    /// reopen the main dashboard window.
    private var systemStatusOpening = false
    /// Same suppression while the Settings window is being presented.
    private var settingsOpening = false

    private var settingsOnlyLaunch: Bool {
        CommandLine.arguments.contains("--settings-only")
    }

    private var systemStatusOnlyLaunch: Bool {
        CommandLine.arguments.contains("--system-status-only")
    }

    private var filterLaunch: Bool? {
        if CommandLine.arguments.contains("--filter-on") { return true }
        if CommandLine.arguments.contains("--filter-off") { return false }
        return nil
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        if filterLaunch != nil {
            NSApp.setActivationPolicy(.accessory)
        }
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String ?? "—"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion")
            as? String ?? "—"
        KBLog.notice(
            "applicationWillFinishLaunching app=\(version) build=\(build) "
                + "macOS=\(ProcessInfo.processInfo.operatingSystemVersionString) "
                + "path=\(bundle.bundlePath)",
            category: .lifecycle
        )
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        filterRequestObserver = DarwinNotificationObserver(
            name: FilterPowerRequest.requestNotification
        ) { [weak self] in
            self?.handleFilterRequest()
        }
        windowRequestObserver = DarwinNotificationObserver(
            name: AppWindowRequest.requestNotification
        ) { [weak self] in
            self?.handleWindowRequest()
        }

        if settingsOnlyLaunch || systemStatusOnlyLaunch {
            NSApp.setActivationPolicy(.accessory)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                NSApp.activate(ignoringOtherApps: true)
            }
        } else if let enabled = filterLaunch {
            Task { @MainActor in
                let power = HeadlessFilterPower()
                await power.setEnabled(enabled)
                NSApp.terminate(nil)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Background-only launches exist to show their single independent
        // window; closing it should end the process so the next request is a
        // clean cold launch with the same launch arguments.
        settingsOnlyLaunch || systemStatusOnlyLaunch
    }

    func applicationWillTerminate(_ notification: Notification) {
        ApplicationLog.shared.terminate()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        var activate = true
        for url in urls {
            guard let route = AppRoute.from(url) else { continue }
            switch route {
            case .settings:
                activate = false
                settingsOpening = true
                Task { @MainActor in
                    self.openSettingsWindow()
                }
            case .systemStatus:
                activate = false
                systemStatusOpening = true
                Task { @MainActor in
                    self.openSystemStatusWindow()
                }
            case .filterOn, .filterOff:
                activate = false
                let enabled = route == .filterOn
                Task { @MainActor in
                    await AppServices.shared.setFilterEnabled(enabled)
                }
            default:
                ensureMainWindow()
                AppRouter.shared.handle(url)
            }
        }
        if activate {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication,
                                       hasVisibleWindows flag: Bool) -> Bool {
        if systemStatusOpening || systemStatusOnlyLaunch
            || settingsOpening || settingsOnlyLaunch {
            return false
        }
        if NSApp.activationPolicy() == .accessory {
            ensureMainWindow()
        }
        return true
    }

    /// Shows System Status as its own window without presenting the main
    /// dashboard. Keeps reopening suppressed through the activation turn.
    @MainActor
    private func openSystemStatusWindow() {
        systemStatusOpening = true
        AppWindowBridge.shared.open(SystemStatusWindow.id) { [weak self] in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                self?.systemStatusOpening = false
            }
        }
    }

    /// Shows Settings as an independent WindowGroup without the dashboard.
    @MainActor
    private func openSettingsWindow() {
        settingsOpening = true
        AppWindowBridge.shared.open(SettingsWindow.id) { [weak self] in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                self?.settingsOpening = false
            }
        }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let raw = UserDefaults.standard.string(forKey: KBPreferences.dockIconStyleKey)
            ?? KBPreferences.dockIconStyleDefault
        let current = DockIconStyle(rawValue: raw) ?? .applicationIcon

        let root = NSMenu()
        let submenuItem = NSMenuItem(title: String(localized: "Dock Icon", comment: "Dock menu"),
                                     action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: String(localized: "Dock Icon", comment: "Dock menu"))
        for style in DockIconStyle.allCases {
            let item = NSMenuItem(title: style.title,
                                  action: #selector(selectDockIconStyle(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = style.rawValue
            item.state = style == current ? .on : .off
            submenu.addItem(item)
        }
        submenuItem.submenu = submenu
        root.addItem(submenuItem)
        return root
    }

    @objc private func selectDockIconStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              DockIconStyle(rawValue: raw) != nil else { return }
        UserDefaults.standard.set(raw, forKey: KBPreferences.dockIconStyleKey)
    }

    private func handleFilterRequest() {
        guard let enabled = FilterPowerRequest.consume() else { return }
        Task { @MainActor in
            await AppServices.shared.setFilterEnabled(enabled)
        }
    }

    @MainActor
    private func handleWindowRequest() {
        guard let route = AppWindowRequest.consume() else { return }
        switch route {
        case .systemStatus:
            openSystemStatusWindow()
        case .settings:
            openSettingsWindow()
        default:
            break
        }
    }

    /// Brings the main window back when a non-settings route arrives in a
    /// settings-only process (or after the dashboard was closed).
    private func ensureMainWindow() {
        if NSApp.activationPolicy() == .accessory {
            NSApp.setActivationPolicy(.regular)
        }
        Task { @MainActor in
            AppWindowBridge.shared.openMainWindow()
        }
    }
}
