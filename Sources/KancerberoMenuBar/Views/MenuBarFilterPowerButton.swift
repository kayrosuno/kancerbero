import SwiftUI

/// The agent does not own the NE configuration (it is per signing app), so
/// power changes are completed in the main app. The label still reflects the
/// app's published state.
struct MenuBarFilterPowerButton: View {
    @Environment(MenuBarAgentModel.self) private var model

    var body: some View {
        Button(model.filterConfigEnabled ? "Disable filter" : "Enable filter") {
            model.openRoute(model.isConnected ? .filter : .setup)
        }
        .buttonStyle(.bordered)
    }
}
