import SwiftUI
import KancerberoCore
import KancerberoFilterContract

struct NetworkingView: View {
    @Binding var tab: NetworkingTab
    @Environment(AppModel.self) private var model
    @Environment(RouteTableModel.self) private var routeTable
    @Environment(UIState.self) private var ui
    @Environment(FilterModel.self) private var filterModel
    @Environment(\.openWindow) private var openWindow
    @AppStorage(KBPreferences.tabAnimationsKey)
    private var tabAnimations = KBPreferences.tabAnimationsDefault
    @AppStorage(KBPreferences.activeWindowKey)
    private var activeWindowSeconds = KBPreferences.activeWindowDefault
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var pillAnimation: Animation? {
        KBPreferences.tabAnimation(stored: tabAnimations,
                                   reduceMotion: reduceMotion,
                                   duration: 0.28)
    }

    private var tabTransition: AnyTransition {
        KBPreferences.enabled(stored: tabAnimations, reduceMotion: reduceMotion)
            ? .opacity
            : .identity
    }

    private var trafficGraphMode: Binding<TrafficGraphMode> {
        Binding(get: { ui.networking.trafficGraphMode },
                set: { ui.networking.trafficGraphMode = $0 })
    }

    var body: some View {
        let rates = model.systemRates
        let protocolFilter = ui.networking.protocolFilter
        let connectionStates = tab == .connections ? ui.networking.connectionStates
                                                   : NetworkingConnectionState.all
        let connectionSearch = tab == .connections ? ui.networking.connectionSearch : ""
        let interfaceSearch = tab == .interfaces ? ui.networking.interfaceSearch : ""
        let processSearch = tab == .processes ? ui.networking.processSearch : ""
        let processDomains = tab == .processes ? ui.networking.processDomains
                                               : ProcessDomain.all
        let processProtocols = tab == .processes ? ui.networking.processProtocols
                                                 : ProcessProtocolCategory.all
        let processSockets = tab == .processes ? ui.networking.processSocketTypes
                                               : ProcessSocketType.all
        let protocolCounts = protocolCounts(focus: ui.networking.focus,
                                            ipVersions: ui.networking.ipVersions)

        let matchingInterfaces = model.filteredInterfaces(ui.networking.focus,
                                                          search: interfaceSearch)
        let matchingSources = model.filteredSources(ui.networking.focus,
                                                    matching: protocolFilter,
                                                    states: connectionStates,
                                                    search: connectionSearch)
        let matchingProcesses = model.filteredProcessRows(ui.networking.focus,
                                                          domains: processDomains,
                                                          protocols: processProtocols,
                                                          socketTypes: processSockets,
                                                          search: processSearch)

        let activityColumn = VStack(spacing: KBTheme.summaryGridSpacing) {
            ActivityCard(
                processesCount: model.processInventory.count,
                connectionsCount: model.sources.count,
                activeCount: model.activeSourceIDs.count,
                activeWindowSeconds: KBPreferences.activeWindow(stored: activeWindowSeconds),
                focus: ui.networking.focus,
                onToggle: toggleFocus
            )
            ProtocolCard(
                counts: protocolCounts,
                ipVersions: ui.networking.ipVersions
            )
        }
        .frame(minWidth: 224, idealWidth: 248, maxWidth: 256)

        let traffic = TrafficCard(
            rates: rates,
            downloadHistory: model.rxHistory,
            uploadHistory: model.txHistory,
            downloadPacketHistory: model.rxPacketHistory,
            uploadPacketHistory: model.txPacketHistory,
            focus: ui.networking.focus,
            sampleInterval: model.interval,
            graphMode: trafficGraphMode,
            onToggle: toggleFocus
        )

        let statistics = NetworkStatisticsCard(rates: rates,
                                               counters: model.systemCounters,
                                               status: model.liveStatus)

        VStack(spacing: 14) {
            HStack(spacing: 10) {
                CollapsibleSectionHeader(
                    section: .networking,
                    title: "Networking",
                    subtitle: "Live traffic, sockets and process inventory"
                )
                Button {
                    openWindow(id: ConnectionHistoryWindow.id)
                } label: {
                    Label("Connection history", systemImage: "clock.arrow.circlepath")
                        .font(.system(size: 10, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .help("Open the session's historical connections by process")
            }

            if !ui.cardsCollapsed(for: .networking) {
                HStack(alignment: .top, spacing: KBTheme.summaryGridSpacing) {
                    statistics
                        .frame(width: 220)
                    activityColumn
                    traffic
                        .frame(minWidth: 260, maxWidth: .infinity)
                }
                .frame(height: KBTheme.cardStripHeight)
                .transition(.opacity)
            }

            HStack(spacing: 12) {
                PillTabBar(selection: $tab, selectionAnimation: pillAnimation)
                Spacer(minLength: 8)
            }

            if tab == .connections || tab == .processes {
                NetworkingFilterBar(tab: tab)
            }

            tableCard(interfaces: matchingInterfaces,
                      sources: matchingSources,
                      processes: matchingProcesses)
        }
        .padding(.horizontal, KBTheme.contentPadding)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// TCP/UDP come from NStat and UNIX from the libproc socket inventory.
    /// Connections and Active scope UNIX to the same processes as the table.
    private func protocolCounts(focus: NetworkingFocus?,
                                ipVersions: Set<NetworkingIPVersion>) -> [KBConnectionProtocol: Int] {
        let filtered = model.filteredSources(
            focus,
            matching: NetworkingProtocolFilter(ipVersions: ipVersions))
        var counts = Dictionary(grouping: filtered, by: \.protocolBucket).mapValues(\.count)
        counts[.unix] = model.unixSocketCount(for: focus)
        return counts
    }

    private func contextLabel(interfaces: [KBInterfaceInfo],
                              sources: [KBNStatSource],
                              processes: [ProcessInventoryRow]) -> String {
        switch tab {
        case .interfaces:
            let total = model.interfaces.count
            let active = ui.networking.focus != nil
                || !ui.networking.interfaceSearch
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return active
                ? String(localized: "\(interfaces.count) of \(total) interfaces", comment: "Networking context label")
                : String(localized: "\(total) interfaces", comment: "Networking context label")
        case .routes:
            let total = routeTable.routes.count
            let shown = routeTable.filteredRoutes(search: ui.routes.search).count
            return shown != total
                ? String(localized: "\(shown) of \(total) routes", comment: "Networking context label")
                : String(localized: "\(total) routes", comment: "Networking context label")
        case .connections:
            let total = model.sources.count
            let active = ui.networking.focus != nil
                || ui.networking.protocolFilter.isActive
                || ui.networking.connectionStates != NetworkingConnectionState.all
                || !ui.networking.connectionSearch
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return active
                ? String(localized: "\(sources.count) of \(total) connections", comment: "Networking context label")
                : String(localized: "\(total) connections", comment: "Networking context label")
        case .processes:
            let total = model.processInventory.count
            let active = ui.networking.focus != nil
                || ui.networking.processFacetsFiltered
                || !ui.networking.processSearch
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return active
                ? String(localized: "\(processes.count) of \(total) networked processes", comment: "Networking context label")
                : String(localized: "\(total) networked processes", comment: "Networking context label")
        case .dns:
            let total = filterModel.dnsQueries.count
            let shown = filterModel.filteredDNSQueries(search: ui.dns.search).count
            return shown != total
                ? String(localized: "\(shown) of \(total) queries", comment: "Networking context label")
                : String(localized: "\(total) queries · \(filterModel.dnsUniqueDomains) domains", comment: "Networking context label")
        case .filter:
            return String(
                localized: "\(filterModel.flows.count) observed flows · \(filterModel.watchedCount) watched",
                comment: "Networking context label")
        }
    }

    private func toggleFocus(_ newFocus: NetworkingFocus) {
        withAnimation(.snappy(duration: 0.2)) {
            ui.networking.focus = ui.networking.focus == newFocus ? nil : newFocus
        }
    }

    private func tableCard(interfaces: [KBInterfaceInfo],
                           sources: [KBNStatSource],
                           processes: [ProcessInventoryRow]) -> some View {
        let context = contextLabel(interfaces: interfaces,
                                   sources: sources,
                                   processes: processes)
        return VStack(spacing: 0) {
            Group {
                switch tab {
                case .interfaces:
                    InterfacesView(items: interfaces, context: context)
                case .routes:
                    RoutesView(context: context)
                case .connections:
                    ConnectionsView(rows: sources, context: context)
                case .processes:
                    ProcessesView(rows: processes, context: context)
                case .dns:
                    DNSView()
                case .filter:
                    FilterView()
                }
            }
            .id(tab)
            .transition(tabTransition)
            .padding(8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: KBTheme.cardRadius, style: .continuous)
                .fill(.regularMaterial)
        }
        .overlay {
            RoundedRectangle(cornerRadius: KBTheme.cardRadius, style: .continuous)
                .strokeBorder(.quaternary.opacity(0.5), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.06), radius: 10, y: 4)
    }
}
