import SwiftUI

/// Toggles the logical filter switch stored in the shared rule store. The
/// extension enforces it over XPC, so the login item does not need to launch
/// the main app or touch the app-owned NE configuration.
struct MenuBarFilterPowerButton: View {
    @Environment(MenuBarAgentModel.self) private var model

    var body: some View {
        Button {
            model.setFilterEnabled(!model.filterActive)
        } label: {
            ZStack(alignment: model.filterActive ? .trailing : .leading) {
                Capsule()
                    .fill(model.filterActive
                          ? Color.accentColor
                          : Color.gray.opacity(0.3))
                    .frame(width: 38, height: 22)
                Circle()
                    .fill(Color.white)
                    .shadow(color: Color.black.opacity(0.18), radius: 1, y: 0.5)
                    .frame(width: 18, height: 18)
                    .padding(2)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.filterActive ? "Disable filter" : "Enable filter")
    }
}
