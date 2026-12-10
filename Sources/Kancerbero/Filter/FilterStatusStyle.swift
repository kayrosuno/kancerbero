import SwiftUI
import KancerberoFilterContract

extension FilterModel {
    /// Resolves the controller state plus XPC reachability exactly once; every
    /// presentation surface in the app reads this.
    var filterHealth: FilterHealth {
        FilterHealth.resolve(state: controller.state, connected: isConnected)
    }

    var filterStatusLabel: String { filterHealth.shortLabel }
    var filterSidebarLabel: String { filterHealth.sidebarLabel }
    var filterStatusTint: Color { filterHealth.tint }
    var filterStatusHelp: String { filterHealth.help }
}
