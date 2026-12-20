import SwiftUI
import KancerberoFilterContract

extension FilterModel {
    /// Resolves the controller state plus XPC reachability exactly once; every
    /// presentation surface in the app reads this.
    var filterHealth: FilterHealth {
        FilterHealth.resolve(state: controller.state,
                             connected: isConnected,
                             active: filterActive)
    }

    /// True when the user-facing filter switch is on and the app-owned
    /// configuration is enabled. Used by controls that only care about on/off.
    var isFilterOn: Bool { controller.state.isEnabled && filterActive }

    var filterStatusLabel: String { filterHealth.shortLabel }
    var filterSidebarLabel: String { filterHealth.sidebarLabel }
    var filterStatusTint: Color { filterHealth.tint }
    var filterStatusHelp: String { filterHealth.help }
}
