import Darwin
import SwiftUI

/// Login-item app: owns the menu bar icon and the permanent filter XPC
/// connection while Kancerbero.app may be closed.
@main
struct KancerberoMenuBarApp: App {
    @State private var model: MenuBarAgentModel

    init() {
        guard MenuBarSingleInstance.isPrimary else {
            // launchd and LaunchServices are independent launch domains; the
            // other one already owns the menu bar item.
            exit(EXIT_SUCCESS)
        }
        let model = MenuBarAgentModel()
        _model = State(initialValue: model)
        Task { @MainActor in
            model.start()
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarPanelView()
                .environment(model)
        } label: {
            MenuBarLabel()
                .environment(model)
        }
        .menuBarExtraStyle(.window)

        Window("Filter rules", id: MenuBarRulesWindow.id) {
            MenuBarRulesView()
                .environment(model)
        }
        .defaultSize(width: 780, height: 560)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
    }
}
