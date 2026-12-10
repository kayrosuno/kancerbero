import SwiftUI

/// Login-item app: owns the menu bar icon and the permanent filter XPC
/// connection while Kancerbero.app may be closed.
@main
struct KancerberoMenuBarApp: App {
    @State private var model: MenuBarAgentModel

    init() {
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
    }
}
