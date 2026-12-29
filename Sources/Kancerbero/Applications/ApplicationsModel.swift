import Foundation
import Observation
import KancerberoCore

/// Session-only column widths for the Applications inventory table.
struct ApplicationsColumnWidths: Equatable {
    var name: CGFloat = 200
    var identifier: CGFloat = 200
    var kind: CGFloat = 90
    var source: CGFloat = 70
    var size: CGFloat = 70

    static let nameRange: ClosedRange<CGFloat> = 120...420
    static let identifierRange: ClosedRange<CGFloat> = 100...420
    static let kindRange: ClosedRange<CGFloat> = 60...180
    static let sourceRange: ClosedRange<CGFloat> = 55...160
    static let sizeRange: ClosedRange<CGFloat> = 55...140

    static func clamp(_ value: CGFloat,
                      to range: ClosedRange<CGFloat>) -> CGFloat {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

enum ApplicationsSortColumn: String, Sendable {
    case name
    case identifier
    case kind
    case scope
    case size
}

@MainActor
@Observable
final class ApplicationsModel {
    var bundles: [KBAppBundle] = []
    var isScanning = false
    var scanError: String?
    var generatedAt: Date?
    var searchText = ""
    var kindFilter = Set(KBAppKind.allCases)
    var scopeFilter = Set(KBAppScope.allCases)
    var selectedPath: String?
    var sortColumn: ApplicationsSortColumn = .name
    var sortAscending = true
    var columnWidths = ApplicationsColumnWidths()

    var leftovers: [KBLeftover] = []
    var isScanningLeftovers = false
    var checkedLeftovers: Set<String> = []

    var isTrashing = false
    var lastTrashResults: [KBTrashResult] = []

    private var scanGeneration = 0
    private var leftoversCache: [String: [KBLeftover]] = [:]
    private var pendingSelection: String?

    init(arguments: [String] = CommandLine.arguments) {
        if let index = arguments.firstIndex(of: "--applications-search"),
           index + 1 < arguments.count {
            searchText = arguments[index + 1]
        }
        if let index = arguments.firstIndex(of: "--applications-selected"),
           index + 1 < arguments.count {
            pendingSelection = arguments[index + 1]
        }
        if let index = arguments.firstIndex(of: "--applications-kind"),
           index + 1 < arguments.count {
            let value = arguments[index + 1]
            if value.lowercased() == "none" {
                kindFilter = []
            } else {
                let kinds = value
                    .split(separator: ",")
                    .compactMap { KBAppKind(rawValue: $0.lowercased()) }
                if !kinds.isEmpty {
                    kindFilter = Set(kinds)
                }
            }
        }
        if let index = arguments.firstIndex(of: "--applications-scope"),
           index + 1 < arguments.count {
            let scopes = arguments[index + 1]
                .split(separator: ",")
                .compactMap { KBAppScope(rawValue: $0.lowercased()) }
            if !scopes.isEmpty {
                scopeFilter = Set(scopes)
            }
        }
    }

    private var normalizedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func matchesSearch(_ bundle: KBAppBundle, query: String) -> Bool {
        guard !query.isEmpty else { return true }
        return bundle.name.lowercased().contains(query)
            || (bundle.displayName?.lowercased().contains(query) ?? false)
            || (bundle.bundleIdentifier?.lowercased().contains(query) ?? false)
    }

    var visibleBundles: [KBAppBundle] {
        let query = normalizedQuery
        let filtered = bundles.filter { bundle in
            kindFilter.contains(bundle.kind)
                && matchesBaseFacets(bundle, query: query)
        }
        return filtered.sorted(by: precedes)
    }

    func sort(by column: ApplicationsSortColumn) {
        if sortColumn == column {
            sortAscending.toggle()
        } else {
            sortColumn = column
            sortAscending = true
        }
    }

    private func precedes(_ lhs: KBAppBundle, _ rhs: KBAppBundle) -> Bool {
        if sortColumn == .size {
            switch (lhs.sizeBytes, rhs.sizeBytes) {
            case let (left?, right?) where left != right:
                return sortAscending ? left < right : left > right
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            default:
                break
            }
        } else {
            let order: ComparisonResult
            switch sortColumn {
            case .name:
                order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            case .identifier:
                order = (lhs.bundleIdentifier ?? lhs.path)
                    .localizedCaseInsensitiveCompare(rhs.bundleIdentifier ?? rhs.path)
            case .kind:
                order = lhs.kind.title.localizedCaseInsensitiveCompare(rhs.kind.title)
            case .scope:
                order = lhs.scope.title.localizedCaseInsensitiveCompare(rhs.scope.title)
            case .size:
                order = .orderedSame
            }
            if order != .orderedSame {
                return sortAscending ? order == .orderedAscending : order == .orderedDescending
            }
        }

        let byName = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
        if byName != .orderedSame {
            return byName == .orderedAscending
        }
        return lhs.path < rhs.path
    }

    private func matchesBaseFacets(_ bundle: KBAppBundle, query: String) -> Bool {
        scopeFilter.contains(bundle.scope)
            && matchesSearch(bundle, query: query)
    }

    var selectedBundle: KBAppBundle? {
        bundles.first { $0.path == selectedPath }
    }

    var selectedLeftovers: [KBLeftover] {
        leftovers.filter { checkedLeftovers.contains($0.path) }
    }

    var selectedBytes: Int64 {
        let appSize = selectedBundle?.isProtected == false
            ? (selectedBundle?.sizeBytes ?? 0) : 0
        return appSize + selectedLeftovers.reduce(0) { $0 + ($1.sizeBytes ?? 0) }
    }

    var applicationCount: Int {
        bundles.lazy.filter { $0.kind == .application }.count
    }

    var widgetCount: Int {
        bundles.lazy.filter { $0.kind == .widget }.count
    }

    var pluginCount: Int {
        bundles.lazy.filter { $0.kind == .plugin }.count
    }

    var extensionCount: Int {
        widgetCount + pluginCount
    }

    func refresh(force: Bool = false) async {
        guard !isScanning else { return }
        isScanning = true
        scanError = nil
        scanGeneration += 1
        let generation = scanGeneration

        let snapshot = await Task.detached(priority: .utility) {
            AppInventoryCollector.snapshot()
        }.value

        guard generation == scanGeneration else { return }
        bundles = snapshot.bundles
        generatedAt = snapshot.generatedAt
        isScanning = false

        if let selectedPath, !bundles.contains(where: { $0.path == selectedPath }) {
            self.selectedPath = nil
            leftovers = []
            checkedLeftovers = []
        }
        if let pendingSelection,
           let match = bundles.first(where: {
               $0.path == pendingSelection
                   || $0.bundleIdentifier == pendingSelection
                   || $0.name.caseInsensitiveCompare(pendingSelection) == .orderedSame
           }) {
            self.pendingSelection = nil
            await select(match.path)
        } else if selectedPath != nil {
            await loadLeftovers()
        }
    }

    func select(_ path: String?) async {
        selectedPath = path
        leftovers = []
        checkedLeftovers = []
        isScanningLeftovers = false
        await loadLeftovers()
    }

    /// Closes the leftovers panel without touching any file.
    func clearSelection() {
        selectedPath = nil
        leftovers = []
        checkedLeftovers = []
        isScanningLeftovers = false
    }

    func loadLeftovers() async {
        guard let bundle = selectedBundle else { return }
        if let cached = leftoversCache[bundle.path] {
            leftovers = cached
            checkedLeftovers = Set(cached.filter(\.selectedByDefault).map(\.path))
            return
        }

        isScanningLeftovers = true
        let home = NSHomeDirectory()
        async let foundTask = Task.detached(priority: .utility) {
            AppLeftoversCollector.leftovers(for: bundle, home: home)
        }.value
        async let sizeTask = Task.detached(priority: .utility) {
            KBAllocatedSize.allocatedSize(of: URL(fileURLWithPath: bundle.path))
        }.value

        let found = await foundTask
        let size = await sizeTask
        guard selectedPath == bundle.path else {
            isScanningLeftovers = false
            return
        }

        if let index = bundles.firstIndex(where: { $0.path == bundle.path }) {
            bundles[index].sizeBytes = size
        }
        leftoversCache[bundle.path] = found
        leftovers = found
        checkedLeftovers = Set(found.filter(\.selectedByDefault).map(\.path))
        isScanningLeftovers = false
    }

    func toggleLeftover(_ path: String) {
        if checkedLeftovers.contains(path) {
            checkedLeftovers.remove(path)
        } else {
            checkedLeftovers.insert(path)
        }
    }

    func trashSelected(daemon: (@Sendable ([KBTrashItem]) throws -> [KBTrashResult])?) async
        -> [KBTrashResult] {
        guard let bundle = selectedBundle, !isTrashing else { return [] }
        isTrashing = true
        let items = TrashCoordinator.items(bundle: bundle, leftovers: selectedLeftovers)
        let results = await TrashCoordinator.trash(items: items, daemon: daemon)
        lastTrashResults = results
        isTrashing = false

        let appRemoved = results.contains { $0.path == bundle.path && $0.ok }
        if appRemoved {
            leftoversCache.removeValue(forKey: bundle.path)
            selectedPath = nil
            leftovers = []
            checkedLeftovers = []
            await refresh(force: true)
        } else {
            let remaining = leftovers.filter { item in
                results.contains { $0.path == item.path && !$0.ok }
            }
            leftoversCache[bundle.path] = remaining
            await loadLeftovers()
        }
        return results
    }
}
