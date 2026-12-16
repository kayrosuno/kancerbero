import SwiftUI

/// The agent does not own the NE configuration (it is per signing app), so it
/// asks the main app to complete power changes in the background. The label
/// reflects the published state.
struct MenuBarFilterPowerButton: View {
    @Environment(MenuBarAgentModel.self) private var model

    var body: some View {
        Button {
            model.setFilterEnabled(!model.filterConfigEnabled)
        } label: {
            ZStack(alignment: model.filterConfigEnabled ? .trailing : .leading) {
                Capsule()
                    .fill(model.filterConfigEnabled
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
        .accessibilityLabel(model.filterConfigEnabled ? "Disable filter" : "Enable filter")
    }
}
