import Foundation
import Observation
import KancerberoCore

/// Snapshot of the system routing table shown by the Networking → Routes tab.
@MainActor
@Observable
final class RouteTableModel {
    var routes: [KBRouteEntry] = []
    var errorMessage: String?
    var lastUpdated: Date?
    var isLoading = false

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        let result = await Task.detached(priority: .utility) {
            Result { try RouteTableCollector.snapshot() }
        }.value

        switch result {
        case .success(let entries):
            routes = entries
            errorMessage = nil
            lastUpdated = Date()
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }

    func filteredRoutes(search: String) -> [KBRouteEntry] {
        let needle = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return routes }
        return routes.filter { entry in
            entry.destination.localizedCaseInsensitiveContains(needle)
                || entry.gateway.localizedCaseInsensitiveContains(needle)
                || entry.flags.localizedCaseInsensitiveContains(needle)
                || entry.flagDescription.localizedCaseInsensitiveContains(needle)
                || entry.interfaceName.localizedCaseInsensitiveContains(needle)
                || entry.familyLabel.localizedCaseInsensitiveContains(needle)
                || (entry.mtu > 0 && String(entry.mtu).contains(needle))
                || (entry.use > 0 && String(entry.use).contains(needle))
                || (entry.refs > 0 && String(entry.refs).contains(needle))
                || (entry.expire != 0 && String(entry.expire).contains(needle))
        }
    }
}
