import SwiftUI

/// The agent does not own the NE configuration (it is per signing app), so
/// power changes are completed in the main app. The label still reflects the
/// app's published state.
struct MenuBarFilterPowerButton: View {
    @Environment(MenuBarAgentModel.self) private var model

    var body: some View {
        Button {
            model.openRoute(model.isConnected ? .filter : .setup)
        } label: {
            ZStack(alignment: model.filterConfigEnabled ? .trailing : .leading) {
                Capsule()
                    .fill(model.filterConfigEnabled
                          ? Color.accentColor
                          : Color.secondary.opacity(0.35))
                    .frame(width: 38, height: 22)
                Circle()
                    .fill(Color.white)
                    .shadow(color: Color.black.opacity(0.18), radius: 1, y: 0.5)
                    .frame(width: 18, height: 18)
                    .padding(2)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.filterConfigEnabled ? "Disable filter" : "Enable filter")
    }
}
