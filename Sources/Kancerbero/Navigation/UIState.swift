import Foundation
import Observation
import KancerberoCore
import KancerberoFilterContract

/// Session-only UI state shared by the section views. Views are destroyed when
/// the selected section or sub-tab changes, so anything that must look the same
/// when the user comes back lives here instead of in a local `@State`.
@MainActor
@Observable
final class UIState {
    var networking = NetworkingUIState()
    var daemons = DaemonsUIState()
    var disk = DiskUIState()
    var cpu = CPUUIState()
    var memory = MemoryUIState()
    var energy = EnergyUIState()
    var filter = FilterUIState()
    var dns = DNSUIState()
    var routes = RoutesUIState()
    var homebrew = HomebrewUIState()

    /// Dashboard sections whose top cards are hidden. Session-only: the
    /// collapsed state is intentionally not persisted across launches.
    private(set) var collapsedCardSections: Set<AppSection> = []

    var allCardsCollapsed: Bool {
        AppSection.allCases.allSatisfy { collapsedCardSections.contains($0) }
    }

    func cardsCollapsed(for section: AppSection) -> Bool {
        collapsedCardSections.contains(section)
    }

    func toggleCards(for section: AppSection) {
        if collapsedCardSections.contains(section) {
            collapsedCardSections.remove(section)
        } else {
            collapsedCardSections.insert(section)
            resetHiddenOnlyFilters(for: section)
        }
    }

    /// Global control: mixed or expanded → collapse everything; fully
    /// collapsed → expand everything.
    func setAllCardsCollapsed(_ collapsed: Bool) {
        guard collapsed else {
            collapsedCardSections.removeAll()
            return
        }
        collapsedCardSections = Set(AppSection.allCases)
        for section in AppSection.allCases {
            resetHiddenOnlyFilters(for: section)
        }
    }

    /// Clears controls that live only inside the hidden cards, so the table
    /// that remains is not filtered with no visible way to change it.
    private func resetHiddenOnlyFilters(for section: AppSection) {
        switch section {
        case .networking:
            networking.focus = nil
        case .disk:
            disk.volumesFocus = nil
            if disk.analyzerFocus != .scanned {
                disk.analyzerFocus = .scanned
            }
        default:
            break
        }
    }

    init(arguments: [String] = CommandLine.arguments) {
        if let focus = Self.value(for: "--networking-focus", in: arguments)
            .flatMap({ NetworkingFocus(rawValue: $0.lowercased()) }) {
            networking.focus = focus
        }
        if let transports = Self.filterSelection(
            for: "--networking-transport", in: arguments,
            parse: { NetworkingTransport(cliValue: $0) }) {
            networking.transports = transports
        }
        if let ipVersions = Self.filterSelection(
            for: "--networking-ip", in: arguments,
            parse: { NetworkingIPVersion(cliValue: $0) }) {
            networking.ipVersions = ipVersions
        }
        if let raw = Self.value(for: "--networking-state", in: arguments),
           raw.split(separator: ",").contains(where: {
               $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "all"
           }) {
            // "all" means no state filter, including Other.
            networking.connectionStates = NetworkingConnectionState.all
        } else if let states = Self.filterSelection(
            for: "--networking-state", in: arguments,
            parse: { NetworkingConnectionState(cliValue: $0) }) {
            networking.connectionStates = states
        }
        networking.connectionSearch = Self.value(for: "--networking-connection-search",
                                                 in: arguments) ?? ""
        if arguments.contains("--networking-resolve-names") {
            networking.resolveNames = true
        }
        networking.interfaceSearch = Self.value(for: "--networking-interface-search",
                                                in: arguments) ?? ""
        networking.processSearch = Self.value(for: "--networking-search", in: arguments) ?? ""
        dns.search = Self.value(for: "--networking-dns-search", in: arguments) ?? ""
        routes.search = Self.value(for: "--networking-routes-search", in: arguments) ?? ""
        if let raw = Self.value(for: "--networking-dns-selected", in: arguments) {
            dns.pendingSelectionID = UUID(uuidString: raw)
        }
        if let raw = Self.value(for: "--traffic-graph", in: arguments),
           let mode = TrafficGraphMode(rawValue: raw.lowercased()) {
            networking.trafficGraphMode = mode
        }
        // The explicit domain flag wins; the legacy --networking-process-ip
        // flag still maps ipv4/ipv6 to AF_INET/AF_INET6.
        if Self.value(for: "--networking-process-domain", in: arguments) == nil,
           let ips = Self.filterSelection(
               for: "--networking-process-ip", in: arguments,
               parse: { NetworkingIPVersion(cliValue: $0) }) {
            networking.processDomains = Set(ips.map {
                $0 == .ipv4 ? ProcessDomain.inet : ProcessDomain.inet6
            })
        }
        if let domains = Self.filterSelection(
            for: "--networking-process-domain", in: arguments,
            parse: { ProcessDomain(cliValue: $0) }) {
            networking.processDomains = domains
        }
        if let protocols = Self.filterSelection(
            for: "--networking-process-protocol", in: arguments,
            parse: { ProcessProtocolCategory(cliValue: $0) }) {
            networking.processProtocols = protocols
        }
        if let socketTypes = Self.filterSelection(
            for: "--networking-process-socket", in: arguments,
            parse: { ProcessSocketType(cliValue: $0) }) {
            networking.processSocketTypes = socketTypes
        }

        if let raw = Self.value(for: "--daemon-type", in: arguments) {
            var selected = Set<DaemonServiceType>()
            var includesAll = false
            for token in raw.lowercased().split(separator: ",") {
                switch String(token).trimmingCharacters(in: .whitespacesAndNewlines) {
                case "all": includesAll = true
                case "agent", "agents": selected.insert(.agent)
                case "daemon", "daemons": selected.insert(.daemon)
                default: break
                }
            }
            if includesAll {
                daemons.types = DaemonFilter.allTypes
            } else if !selected.isEmpty {
                daemons.types = selected
            }
        } else if let raw = Self.value(for: "--daemon-domain", in: arguments),
                  let domain = KBDaemonDomain(rawValue: raw.lowercased()) {
            daemons.types = domain == .system ? [.daemon] : [.agent]
        }

        if let scopes = Self.valueSet(for: "--daemon-scope", in: arguments,
                                      as: DaemonScope.self) {
            daemons.scopes = scopes
        }
        if let origins = Self.valueSet(for: "--daemon-origin", in: arguments,
                                       as: DaemonOrigin.self) {
            daemons.origins = origins
        }
        if let states = Self.valueSet(for: "--daemon-state", in: arguments,
                                      as: KBDaemonState.self) {
            daemons.states = states
        }
        daemons.pendingSelectionLabel = Self.value(for: "--daemon-selected",
                                                   in: arguments)

        disk.volumesFocus = Self.value(for: "--volumes-focus", in: arguments)
            .flatMap { DiskVolumesFocus(rawValue: $0.lowercased()) }
        if let raw = Self.value(for: "--volumes-maximized", in: arguments) {
            disk.maximizedVolumesPanel = DiskVolumesPanel(rawValue: raw.lowercased())
        }
        disk.pendingVolumesDiskID = Self.value(for: "--volumes-disk", in: arguments)
        disk.analyzerFocus = Self.value(for: "--analyzer-focus", in: arguments)
            .flatMap { DiskAnalyzerFocus(rawValue: $0.lowercased()) } ?? .scanned
        disk.ioSearch = Self.value(for: "--disk-io-search", in: arguments) ?? ""
        disk.ioPendingSelectionPID = Self.value(for: "--disk-io-selected", in: arguments)
            .flatMap(Int32.init)
        if let raw = Self.value(for: "--disk-io-graph", in: arguments),
           let mode = DiskIOGraphMode(rawValue: raw.lowercased()) {
            disk.ioGraphMode = mode
        }

        cpu.search = Self.value(for: "--cpu-search", in: arguments) ?? ""
        cpu.pendingSelectionPID = Self.value(for: "--cpu-selected", in: arguments)
            .flatMap(Int32.init)
        if arguments.contains("--cpu-tree") { cpu.treeMode = true }

        memory.search = Self.value(for: "--memory-search", in: arguments) ?? ""
        memory.pendingSelectionPID = Self.value(for: "--memory-selected", in: arguments)
            .flatMap(Int32.init)

        energy.search = Self.value(for: "--energy-search", in: arguments) ?? ""
        energy.pendingSelectionPID = Self.value(for: "--energy-selected", in: arguments)
            .flatMap(Int32.init)

        // Screenshot-only overrides, applied after the focus flags so a
        // collapsed capture also exercises the hidden-filter reset.
        if arguments.contains("--cards-expanded") {
            setAllCardsCollapsed(false)
        }
        if arguments.contains("--cards-collapsed") {
            setAllCardsCollapsed(true)
        }
        if let raw = Self.value(for: "--cards-collapsed-sections", in: arguments) {
            let sections = Set(raw.split(separator: ",").compactMap { token in
                AppSection(rawValue: token
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased())
            })
            if !sections.isEmpty {
                collapsedCardSections = sections
                for section in sections {
                    resetHiddenOnlyFilters(for: section)
                }
            }
        }
    }

    private static func value(for flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag),
              index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    /// Parses a comma-separated list through `parse`, which understands the
    /// per-flag aliases (e.g. `4` and `v4` for IPv4). "all" or an entirely
    /// unrecognized list means "no override", leaving the full set in place.
    private static func filterSelection<T: Hashable>(
        for flag: String, in arguments: [String], parse: (String) -> T?
    ) -> Set<T>? {
        guard let raw = value(for: flag, in: arguments) else { return nil }
        var result = Set<T>()
        var sawAll = false
        for token in raw.split(separator: ",") {
            let value = String(token).trimmingCharacters(in: .whitespacesAndNewlines)
            if value.lowercased() == "all" {
                sawAll = true
            } else if let parsed = parse(value) {
                result.insert(parsed)
            }
        }
        if sawAll { return nil }
        return result.isEmpty ? nil : result
    }

    /// Parses a comma-separated list of raw values (e.g. `system,user`).
    /// Unknown values are ignored; an entirely invalid list means "no override".
    private static func valueSet<T: RawRepresentable & Hashable>(
        for flag: String, in arguments: [String], as type: T.Type
    ) -> Set<T>? where T.RawValue == String {
        guard let raw = value(for: flag, in: arguments) else { return nil }
        let parsed = raw.split(separator: ",")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .compactMap { T(rawValue: $0) }
        return parsed.isEmpty ? nil : Set(parsed)
    }
}

struct NetworkingUIState: Equatable {
    var focus: NetworkingFocus?
    /// Units for the Traffic graph and its Bytes/Packets rate groups; Network
    /// always shows cumulative totals only.
    var trafficGraphMode: TrafficGraphMode = .bits
    /// Every case pressed means "no filter"; an empty group matches nothing.
    var transports: Set<NetworkingTransport> = Set(NetworkingTransport.allCases)
    var ipVersions: Set<NetworkingIPVersion> = Set(NetworkingIPVersion.allCases)
    /// All states, including Other (UDP flows and unclassified TCP states).
    var connectionStates: Set<NetworkingConnectionState> = NetworkingConnectionState.all
    var connectionSearch = ""
    /// Reverse-resolve the IPs of the visible connections and flows.
    /// Session-only and off by default; the CLI flag enables it for captures.
    var resolveNames = false
    var interfaceSearch = ""
    var processSearch = ""
    var processDomains: Set<ProcessDomain> = ProcessDomain.all
    var processProtocols: Set<ProcessProtocolCategory> = ProcessProtocolCategory.all
    var processSocketTypes: Set<ProcessSocketType> = ProcessSocketType.all
    var selectedConnection: String?
    var selectedInterface: UInt32?
    var selectedProcess: KBProcessKey?
    var connectionSortOrder: [KeyPathComparator<KBNStatSource>] = []
    var interfaceSortOrder: [KeyPathComparator<InterfaceRow>] = []
    var processSortOrder: [KeyPathComparator<ProcessInventoryRow>] = []

    var processDomainFiltered: Bool { processDomains != ProcessDomain.all }
    var processProtocolFiltered: Bool { processProtocols != ProcessProtocolCategory.all }
    var processSocketTypeFiltered: Bool { processSocketTypes != ProcessSocketType.all }
    var processFacetsFiltered: Bool {
        processDomainFiltered || processProtocolFiltered || processSocketTypeFiltered
    }
}

struct DaemonsUIState: Equatable {
    var search = ""
    /// Session-only share of the table/detail split given to the table panel.
    var tableFraction: CGFloat = DaemonsSplit.defaultTableFraction
    var types: Set<DaemonServiceType> = DaemonFilter.allTypes
    var scopes: Set<DaemonScope> = DaemonFilter.allScopes
    var origins: Set<DaemonOrigin> = DaemonFilter.allOrigins
    var states: Set<KBDaemonState> = DaemonFilter.allStates
    /// Empty keeps the deduplicator order; header clicks fill this in.
    var sortOrder: [KeyPathComparator<DaemonListEntry>] = []
    var selection: String?
    /// `--daemon-selected`, applied once on the first refresh with entries.
    var pendingSelectionLabel: String?
}

struct DiskUIState: Equatable {
    var volumesFocus: DiskVolumesFocus?
    var expanded: Set<String> = []
    var didExpandVolumesOnce = false
    /// Root of `inventory.items` shown by the Volumes disk tab bar.
    var volumesDiskID: String?
    /// `--volumes-disk`, applied once when the first inventory arrives.
    var pendingVolumesDiskID: String?
    /// Session-only column widths shared by every disk table.
    var volumeColumnWidths = DiskVolumeColumnWidths()
    /// Session-only share of the two-panel Volumes area given to the tree.
    /// 0.55 = a little more room for the indented disclosure tree. Ignored
    /// while no item is selected or a panel is maximized.
    var volumesSplitFraction: CGFloat = DiskVolumesSplit.defaultFraction
    /// Session-only height override for the Volumes physical-disks table.
    /// nil fits the table to its rows (capped at half the height); dragging
    /// the divider stores an explicit height. The panels below take the
    /// remainder, clamped by DiskVolumesSplit.
    var volumesDiskTableHeight: CGFloat?
    /// Session-only filter text for the Volumes physical-disks table.
    var volumesDiskSearch = ""
    /// Detail card maximized over the Volumes area.
    var maximizedVolumesPanel: DiskVolumesPanel?
    var analyzerFocus: DiskAnalyzerFocus = .scanned
    /// Session-only height of the Analyzer's Largest files card. Contents takes
    /// the remainder; both are clamped by DiskAnalyzerSplit.
    var analyzerLargestFilesHeight: CGFloat = DiskAnalyzerSplit.defaultLargestHeight
    /// User dismissed the analyzer's denied/cloud notices; reset on a new scan.
    var analyzerNoticesDismissed = false
    /// Session-only share of the Analyzer width given to the right panel.
    var analyzerRightFraction: CGFloat = DiskAnalyzerPanelSplit.defaultRightFraction
    /// nil means "use DiskModel.scanRootPath".
    var analyzerPathDraft: String?

    var ioSearch = ""
    var ioSelectedProcess: KBProcessKey?
    var ioSortOrder: [KeyPathComparator<CPUProcessRow>] = [
        KeyPathComparator(\CPUProcessRow.diskBytesWrittenSortValue, order: .reverse)
    ]
    var ioPendingSelectionPID: Int32?
    var ioGraphMode: DiskIOGraphMode = .data
}

struct CPUUIState: Equatable {
    var search = ""
    var selectedProcess: KBProcessKey?
    var processSortOrder: [KeyPathComparator<CPUProcessRow>] = [
        KeyPathComparator(\CPUProcessRow.cpuSortValue, order: .reverse)
    ]
    /// `--cpu-selected`, applied once when the row appears.
    var pendingSelectionPID: Int32?
    /// Session-only: show the process table as a tree grouped by parent PID.
    var treeMode = false
    /// Collapsed parents while `treeMode` is on. Empty means fully expanded,
    /// which is the state the user expects right after checking the box.
    /// Keyed by `KBProcessKey` (pid + start time), not pid, so a recycled pid
    /// does not inherit an old collapse.
    var collapsedProcesses: Set<KBProcessKey> = []

    mutating func toggleCollapsed(_ id: KBProcessKey) {
        if collapsedProcesses.contains(id) {
            collapsedProcesses.remove(id)
        } else {
            collapsedProcesses.insert(id)
        }
    }
}

struct MemoryUIState: Equatable {
    var search = ""
    var selectedProcess: KBProcessKey?
    var processSortOrder: [KeyPathComparator<CPUProcessRow>] = [
        KeyPathComparator(\CPUProcessRow.residentSortValue, order: .reverse)
    ]
    /// `--memory-selected`, applied once when the row appears.
    var pendingSelectionPID: Int32?
}

struct EnergyUIState: Equatable {
    var search = ""
    var selectedProcess: KBProcessKey?
    var processSortOrder: [KeyPathComparator<CPUProcessRow>] = [
        KeyPathComparator(\CPUProcessRow.energySortValue, order: .reverse)
    ]
    /// `--energy-selected`, applied once when the row appears.
    var pendingSelectionPID: Int32?
}

struct FilterUIState {
    var search = ""
    var selectedFlow: UUID?
    var sortOrder: [KeyPathComparator<FlowRecord>] = [
        KeyPathComparator(\.startedAt, order: .reverse)
    ]
}

struct DNSUIState {
    var search = ""
    var selectedQuery: UUID?
    var sortOrder: [KeyPathComparator<DNSQueryRecord>] = [
        KeyPathComparator(\.startedAt, order: .reverse)
    ]
    /// `--networking-dns-selected`, applied once when the row appears.
    var pendingSelectionID: UUID?
}

struct RoutesUIState: Equatable {
    var search = ""
    var selectedRoute: String?
    var sortOrder: [KeyPathComparator<KBRouteEntry>] = []
}

struct HomebrewUIState {
    /// Session-only share of the tables' area given to the left table (Casks);
    /// 0.5 = equal widths. The detail panel takes its own space outside this
    /// split.
    var splitFraction: CGFloat = 0.5
}
