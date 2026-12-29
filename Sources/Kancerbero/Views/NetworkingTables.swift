import Darwin
import SwiftUI
import KancerberoCore
import KancerberoFilterContract

/// Interfaces table row: counters live on KBInterfaceInfo but the rates live
/// in AppModel, so sorting by RX/TX bit/s needs a wrapper row.
struct InterfaceRow: Identifiable {
    let item: KBInterfaceInfo
    let rxRate: Double
    let txRate: Double

    var id: UInt32 { item.id }
    var kindText: String { item.kind.displayName }
    var stateText: String { item.stateDescription }
    var macText: String { Self.addressText(item.macAddress) }
    var ipv4Text: String { Self.addressText(item.ipv4Addresses) }
    var ipv6Text: String { Self.addressText(item.ipv6Addresses) }
    var macSort: String { item.macAddress ?? "" }
    var ipv4Sort: String { item.ipv4Addresses?.joined(separator: ", ") ?? "" }
    var ipv6Sort: String { item.ipv6Addresses?.joined(separator: ", ") ?? "" }
    var macHelp: String { item.macAddress ?? "—" }
    var ipv4Help: String { Self.addressHelp(item.ipv4Addresses) }
    var ipv6Help: String { Self.addressHelp(item.ipv6Addresses) }
    /// Up first, then Dormant, then Down.
    var stateRank: Int {
        if !item.isUp { return 2 }
        return item.isRunning ? 0 : 1
    }

    private static func addressText(_ addresses: [String]?) -> String {
        guard let addresses, !addresses.isEmpty else { return "—" }
        return addresses.joined(separator: ", ")
    }

    private static func addressText(_ address: String?) -> String {
        guard let address, !address.isEmpty else { return "—" }
        return address
    }

    private static func addressHelp(_ addresses: [String]?) -> String {
        guard let addresses, !addresses.isEmpty else { return "—" }
        return addresses.joined(separator: "\n")
    }
}

struct InterfacesView: View {
    let items: [KBInterfaceInfo]
    let context: String
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui

    private var search: Binding<String> {
        Binding(
            get: { ui.networking.interfaceSearch },
            set: { ui.networking.interfaceSearch = $0 }
        )
    }

    private var selection: Binding<UInt32?> {
        Binding(
            get: { ui.networking.selectedInterface },
            set: { ui.networking.selectedInterface = $0 }
        )
    }

    private var sortOrder: Binding<[KeyPathComparator<InterfaceRow>]> {
        Binding(
            get: { ui.networking.interfaceSortOrder },
            set: { ui.networking.interfaceSortOrder = $0 }
        )
    }

    private var rows: [InterfaceRow] {
        items.map { item in
            let rates = model.interfaceRates[item.id]
            return InterfaceRow(item: item,
                                rxRate: rates?.rxBytesPerSecond ?? 0,
                                txRate: rates?.txBytesPerSecond ?? 0)
        }
    }

    private var displayRows: [InterfaceRow] {
        ui.networking.interfaceSortOrder.isEmpty
            ? rows
            : rows.sorted(using: ui.networking.interfaceSortOrder)
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                TextField("Filter interfaces", text: search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                    .help("Filter by name, type, state, MAC or IP")

                Text(context)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                    .frame(width: 160, alignment: .leading)
                Spacer().frame(width: 4)

                Spacer(minLength: 8)
            }

            Table(displayRows, selection: selection, sortOrder: sortOrder) {
                interfaceColumns
            }
            .contextMenu(forSelectionType: UInt32.self) { ids in
                if let id = ids.first,
                   let row = displayRows.first(where: { $0.id == id }) {
                    Button("Copy") { copy(row) }
                }
            }
        }
        .onChange(of: displayRows.map(\.id), initial: true) { _, ids in
            guard let selected = ui.networking.selectedInterface,
                  !ids.contains(selected) else { return }
            ui.networking.selectedInterface = nil
        }
    }

    private func copy(_ row: InterfaceRow) {
        TableClipboard.copy(
            headers: ["Interface", "Type", "State", "MAC", "IPv4", "IPv6",
                      "Received", "Sent", "RX bit/s", "TX bit/s", "MTU"],
            rows: [[
                row.item.name,
                row.kindText,
                row.stateText,
                row.macText,
                row.ipv4Text,
                row.ipv6Text,
                KBFormat.bytes(row.item.counters.rxBytes),
                KBFormat.bytes(row.item.counters.txBytes),
                KBFormat.bitRate(row.rxRate),
                KBFormat.bitRate(row.txRate),
                "\(row.item.mtu)"
            ]])
    }

    @TableColumnBuilder<InterfaceRow, KeyPathComparator<InterfaceRow>>
    private var interfaceColumns: some TableColumnContent<InterfaceRow,
                                                          KeyPathComparator<InterfaceRow>> {
        Group {
            TableColumn("Interface", value: \InterfaceRow.item.name) { row in
                Text(row.item.name).monospaced()
            }
            .width(min: 68, ideal: 86, max: 110)
            TableColumn("Type", value: \InterfaceRow.kindText) { row in
                Text(row.kindText)
            }
            .width(min: 58, ideal: 70, max: 90)
            TableColumn("State", value: \InterfaceRow.stateRank) { row in
                Text(row.stateText)
            }
            .width(min: 54, ideal: 64, max: 78)
            TableColumn("MAC", value: \InterfaceRow.macSort) { row in
                interfaceAddressCell(row.macText, help: row.macHelp,
                                     missing: row.item.macAddress == nil)
            }
            .width(min: 120, ideal: 132, max: 140)
            TableColumn("IPv4", value: \InterfaceRow.ipv4Sort) { row in
                interfaceAddressCell(row.ipv4Text, help: row.ipv4Help,
                                     missing: row.item.ipv4Addresses?.isEmpty ?? true)
            }
            .width(min: 95, ideal: 110, max: 150)
            TableColumn("IPv6", value: \InterfaceRow.ipv6Sort) { row in
                interfaceAddressCell(row.ipv6Text, help: row.ipv6Help,
                                     missing: row.item.ipv6Addresses?.isEmpty ?? true)
            }
            .width(min: 130, ideal: 188, max: 280)
        }
        Group {
            TableColumn("Received", value: \InterfaceRow.item.counters.rxBytes) { row in
                Text(KBFormat.bytes(row.item.counters.rxBytes)).monospacedDigit()
            }
            .width(min: 78, ideal: 90, max: 105)
            TableColumn("Sent", value: \InterfaceRow.item.counters.txBytes) { row in
                Text(KBFormat.bytes(row.item.counters.txBytes)).monospacedDigit()
            }
            .width(min: 78, ideal: 90, max: 105)
            TableColumn("RX bit/s", value: \InterfaceRow.rxRate) { row in
                Text(KBFormat.bitRate(row.rxRate)).monospacedDigit()
            }
            .width(min: 74, ideal: 86, max: 100)
            TableColumn("TX bit/s", value: \InterfaceRow.txRate) { row in
                Text(KBFormat.bitRate(row.txRate)).monospacedDigit()
            }
            .width(min: 74, ideal: 86, max: 100)
            TableColumn("MTU", value: \InterfaceRow.item.mtu) { row in
                Text("\(row.item.mtu)").monospacedDigit()
            }
            .width(min: 42, ideal: 50, max: 58)
        }
    }

    private func interfaceAddressCell(_ text: String, help: String,
                                      missing: Bool) -> some View {
        Text(text)
            .monospaced()
            .lineLimit(1)
            .truncationMode(.middle)
            .foregroundStyle(missing ? Color.secondary : Color.primary)
            .help(Text(verbatim: help))
    }
}

struct ConnectionsView: View {
    let rows: [KBNStatSource]
    let context: String
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    @Environment(FilterModel.self) private var filterModel
    @Environment(\.openWindow) private var openWindow
    @State private var killConfirmation: ProcessKillConfirmation?

    private var selection: Binding<String?> {
        Binding(
            get: { ui.networking.selectedConnection },
            set: { ui.networking.selectedConnection = $0 }
        )
    }

    private var sortOrder: Binding<[KeyPathComparator<KBNStatSource>]> {
        Binding(
            get: { ui.networking.connectionSortOrder },
            set: { ui.networking.connectionSortOrder = $0 }
        )
    }

    private var connectionSearch: Binding<String> {
        Binding(
            get: { ui.networking.connectionSearch },
            set: { ui.networking.connectionSearch = $0 }
        )
    }

    private var resolveNames: Binding<Bool> {
        Binding(
            get: { ui.networking.resolveNames },
            set: { ui.networking.resolveNames = $0 }
        )
    }

    private var displayRows: [KBNStatSource] {
        ui.networking.connectionSortOrder.isEmpty
            ? rows
            : rows.sorted(using: ui.networking.connectionSortOrder)
    }

    private var selectedSource: KBNStatSource? {
        guard let id = ui.networking.selectedConnection else { return nil }
        return rows.first { $0.id == id }
    }

    @TableColumnBuilder<KBNStatSource, KeyPathComparator<KBNStatSource>>
    private var connectionColumns: some TableColumnContent<KBNStatSource,
                                                           KeyPathComparator<KBNStatSource>> {
        Group {
            TableColumn("Process", value: \KBNStatSource.processName) { source in
                Text(source.processName.isEmpty ? "Unknown" : source.processName)
                .lineLimit(1)
                .help(source.processName)
            }
            .width(min: 110, ideal: 140)
            TableColumn("PID", value: \KBNStatSource.pid) { source in
                Text("\(source.pid)").monospacedDigit()
            }
            .width(min: 45, ideal: 55)
            TableColumn("Guard") { source in
                guardCell(for: process(for: source))
            }
            .width(min: 48, ideal: 56)
        }
        Group {
            TableColumn("Local", value: \KBNStatSource.local, comparator: EndpointComparator()) { source in
                EndpointCell(endpoint: source.local,
                             hostName: resolvedHostName(for: source.local))
            }
            .width(min: 120, ideal: 170)
            TableColumn("Remote", value: \KBNStatSource.remote, comparator: EndpointComparator()) { source in
                EndpointCell(endpoint: source.remote,
                             hostName: resolvedHostName(for: source.remote))
            }
            .width(min: 120, ideal: 170)
            TableColumn("Proto", value: \KBNStatSource.protocolSortRank) { source in
                Text(source.connectionProtocol.displayName).monospaced()
            }
            .width(min: 45, ideal: 50)
            TableColumn("State", value: \KBNStatSource.stateDisplay) { source in
                Text(source.stateDisplay)
            }
            .width(min: 75, ideal: 80)
            TableColumn("RX", value: \KBNStatSource.counters.rxBytes) { source in
                Text(KBFormat.bytes(source.counters.rxBytes)).monospacedDigit()
            }
            .width(min: 75, ideal: 80)
        }
        Group {
            TableColumn("TX", value: \KBNStatSource.counters.txBytes) { source in
                Text(KBFormat.bytes(source.counters.txBytes)).monospacedDigit()
            }
            .width(min: 75, ideal: 80)
            TableColumn("RX bit/s", value: \KBNStatSource.rates.rxBytesPerSecond) { source in
                Text(KBFormat.bitRate(source.rates.rxBytesPerSecond))
                    .monospacedDigit()
            }
            .width(min: 70, ideal: 84)
            TableColumn("TX bit/s", value: \KBNStatSource.rates.txBytesPerSecond) { source in
                Text(KBFormat.bitRate(source.rates.txBytesPerSecond))
                    .monospacedDigit()
            }
            .width(min: 70, ideal: 84)
            TableColumn("Iface", value: \KBNStatSource.interfaceName) { source in
                Text(source.interfaceName.isEmpty ? "—" : source.interfaceName).monospaced()
            }
            .width(min: 45, ideal: 55)
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                TextField("Filter process", text: connectionSearch)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                    .help("Filter by process name or PID")

                Text(context)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                    .frame(width: 190, alignment: .leading)
                Spacer().frame(width: 4)

                Toggle("Resolve names", isOn: resolveNames)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .help("Reverse-resolve the IP addresses of visible connections")

                Button("Inspect Process") {
                    if let source = selectedSource {
                        inspect(process(for: source))
                    }
                }
                .disabled(selectedSource == nil)

                Spacer(minLength: 0)
            }

            Table(displayRows, selection: selection, sortOrder: sortOrder) {
                connectionColumns
            }
            .contextMenu(forSelectionType: String.self) { keys in
                if let id = keys.first, let source = rows.first(where: { $0.id == id }) {
                    let process = process(for: source)
                    Button("Copy") { copy(source) }
                    Divider()
                    Button("Inspect \(source.processName)") {
                        inspect(process)
                    }
                    Divider()
                    if filterModel.isWatched(process) {
                        Button("Stop watching network access") {
                            filterModel.unwatch(process)
                        }
                        Menu("Policy") {
                            ForEach(FilterPolicy.allCases) { policy in
                                Button(policy.title) {
                                    filterModel.setPolicy(policy, for: process)
                                }
                                .disabled(filterModel.policy(for: process) == policy)
                            }
                        }
                    } else {
                        Button("Watch network access") {
                            filterModel.watch(process)
                        }
                    }
                    Divider()
                    processKillMenuButton(process: process,
                                          model: model,
                                          confirmation: $killConfirmation)
                }
            } primaryAction: { keys in
                if let id = keys.first, let source = rows.first(where: { $0.id == id }) {
                    inspect(process(for: source))
                }
            }
        }
        .processKillConfirmation($killConfirmation)
        .onChange(of: rows.map(\.id), initial: true) { _, ids in
            guard let selected = ui.networking.selectedConnection,
                  !ids.contains(selected) else { return }
            ui.networking.selectedConnection = nil
        }
        .task(id: hostNameRequestKey) {
            guard hostNameRequestKey.enabled else { return }
            model.requestHostNames(Array(hostNameRequestKey.addresses))
        }
    }

    private func resolvedHostName(for endpoint: KBEndpoint) -> String? {
        ui.networking.resolveNames ? model.hostName(for: endpoint) : nil
    }

    private func copy(_ source: KBNStatSource) {
        let process = process(for: source)
        let guardText = filterModel.isWatched(process)
            ? (filterModel.policy(for: process) ?? .ask).title
            : "—"
        TableClipboard.copy(
            headers: ["Process", "PID", "Guard", "Local", "Remote", "Proto",
                      "State", "RX", "TX", "RX bit/s", "TX bit/s", "Iface"],
            rows: [[
                source.processName.isEmpty ? "Unknown" : source.processName,
                "\(source.pid)",
                guardText,
                source.local.label(hostName: resolvedHostName(for: source.local)).text,
                source.remote.label(hostName: resolvedHostName(for: source.remote)).text,
                source.connectionProtocol.displayName,
                source.stateDisplay,
                KBFormat.bytes(source.counters.rxBytes),
                KBFormat.bytes(source.counters.txBytes),
                KBFormat.bitRate(source.rates.rxBytesPerSecond),
                KBFormat.bitRate(source.rates.txBytesPerSecond),
                source.interfaceName.isEmpty ? "—" : source.interfaceName
            ]])
    }

    /// Changes only when the toggle changes or the set of displayed numeric
    /// addresses changes; row counters and rates do not affect it.
    private struct ConnectionHostNameRequestKey: Hashable {
        var enabled = false
        var addresses: Set<String> = []
    }

    private var hostNameRequestKey: ConnectionHostNameRequestKey {
        guard ui.networking.resolveNames else { return ConnectionHostNameRequestKey() }
        let addresses = Set(rows.flatMap { [$0.local.address, $0.remote.address] }
            .filter { HostNameResolver.isResolvableAddress($0) })
        return ConnectionHostNameRequestKey(enabled: true, addresses: addresses)
    }

    private func process(for source: KBNStatSource) -> KBProcessInfo {
        model.processes.first { $0.pid == source.pid }
            ?? KBProcessInfo(pid: source.pid, name: source.processName)
    }

    private func inspect(_ process: KBProcessInfo) {
        openWindow(id: ProcessInspectorWindow.id, value: process.id)
    }

    @ViewBuilder
    private func guardCell(for process: KBProcessInfo) -> some View {
        let watched = filterModel.isWatched(process)
        let policy = filterModel.policy(for: process)
        GuardCell(process: process, watched: watched, policy: policy) {
            if watched {
                filterModel.unwatch(process)
            } else {
                filterModel.watch(process)
            }
        }
    }
}

private extension KBNStatSource {
    var protocolSortRank: Int {
        switch connectionProtocol {
        case .tcp4: return 0
        case .tcp6: return 1
        case .udp4: return 2
        case .udp6: return 3
        case .unix: return 4
        case .other: return 5
        }
    }

    /// TCP flows show their state; UDP has no TCP state, so show the transport.
    var stateDisplay: String {
        if !tcpState.isEmpty { return tcpState }
        switch connectionProtocol {
        case .udp4, .udp6: return String(localized: "Datagram", comment: "UDP connection state")
        default: return "—"
        }
    }
}

/// Numeric endpoint ordering (family, address, port) instead of comparing the
/// rendered "address:port" text, which would sort 10.x before 2.x.
private struct EndpointComparator: SortComparator {
    var order: SortOrder = .forward

    func compare(_ lhs: KBEndpoint, _ rhs: KBEndpoint) -> ComparisonResult {
        oriented(Self.compare(lhs, rhs))
    }

    private func oriented(_ result: ComparisonResult) -> ComparisonResult {
        guard order == .reverse else { return result }
        switch result {
        case .orderedAscending: return .orderedDescending
        case .orderedDescending: return .orderedAscending
        case .orderedSame: return .orderedSame
        }
    }

    private static func compare(_ lhs: KBEndpoint, _ rhs: KBEndpoint) -> ComparisonResult {
        let lhsRank = familyRank(lhs.family)
        let rhsRank = familyRank(rhs.family)
        if lhsRank != rhsRank {
            return lhsRank < rhsRank ? .orderedAscending : .orderedDescending
        }

        if lhs.family == 4,
           let left = ipv4Value(lhs.address),
           let right = ipv4Value(rhs.address),
           left != right {
            return left < right ? .orderedAscending : .orderedDescending
        }

        if lhs.family == 6,
           let left = ipv6Bytes(lhs.address),
           let right = ipv6Bytes(rhs.address) {
            for (a, b) in zip(left, right) where a != b {
                return a < b ? .orderedAscending : .orderedDescending
            }
        }

        let text = lhs.address.localizedStandardCompare(rhs.address)
        if text != .orderedSame { return text }
        if lhs.port != rhs.port {
            return lhs.port < rhs.port ? .orderedAscending : .orderedDescending
        }
        if lhs.scopeID != rhs.scopeID {
            return lhs.scopeID < rhs.scopeID ? .orderedAscending : .orderedDescending
        }
        return .orderedSame
    }

    private static func familyRank(_ family: UInt8) -> Int {
        switch family {
        case 4: return 0
        case 6: return 1
        default: return 2
        }
    }

    private static func ipv4Value(_ address: String) -> UInt32? {
        var addr = in_addr()
        guard inet_pton(AF_INET, address, &addr) == 1 else { return nil }
        return UInt32(bigEndian: addr.s_addr)
    }

    private static func ipv6Bytes(_ address: String) -> [UInt8]? {
        let host = address.split(separator: "%", maxSplits: 1).first.map(String.init)
            ?? address
        var addr = in6_addr()
        guard inet_pton(AF_INET6, host, &addr) == 1 else { return nil }
        return withUnsafeBytes(of: &addr) { Array($0) }
    }
}

struct ProcessesView: View {
    let rows: [ProcessInventoryRow]
    let context: String
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    @Environment(FilterModel.self) private var filterModel
    @Environment(\.openWindow) private var openWindow
    @State private var killConfirmation: ProcessKillConfirmation?

    private var selection: Binding<KBProcessKey?> {
        Binding(
            get: { ui.networking.selectedProcess },
            set: { ui.networking.selectedProcess = $0 }
        )
    }

    private var sortOrder: Binding<[KeyPathComparator<ProcessInventoryRow>]> {
        Binding(
            get: { ui.networking.processSortOrder },
            set: { ui.networking.processSortOrder = $0 }
        )
    }

    private var search: Binding<String> {
        Binding(
            get: { ui.networking.processSearch },
            set: { ui.networking.processSearch = $0 }
        )
    }

    private var displayRows: [ProcessInventoryRow] {
        ui.networking.processSortOrder.isEmpty
            ? rows
            : rows.sorted(using: ui.networking.processSortOrder)
    }

    @TableColumnBuilder<ProcessInventoryRow, KeyPathComparator<ProcessInventoryRow>>
    private var processColumns: some TableColumnContent<ProcessInventoryRow,
                                                        KeyPathComparator<ProcessInventoryRow>> {
        Group {
            TableColumn("Process", value: \ProcessInventoryRow.process.name) { row in
                ProcessNameCell(name: displayName(row))
            }
            .width(min: 110, ideal: 150)
            TableColumn("PID", value: \ProcessInventoryRow.process.pid) { row in
                Text("\(row.process.pid)").monospacedDigit()
            }
            .width(min: 50, ideal: 60)
            TableColumn("Guard") { row in
                guardCell(for: row.process)
            }
            .width(min: 48, ideal: 56)
        }
        Group {
            TableColumn("Domain", value: \ProcessInventoryRow.domainSortRank) { row in
                SocketBadges(labels: row.domainBadgeLabels,
                             details: row.signatureDetails.isEmpty
                                ? row.domainLabels : row.signatureDetails,
                             kind: .domain)
            }
            .width(min: 100, ideal: 140)
            TableColumn("Protocols", value: \ProcessInventoryRow.protocolSortRank) { row in
                SocketBadges(labels: row.protocolLabels,
                             details: row.signatureDetails,
                             kind: .protocolKind)
            }
            .width(min: 48, ideal: 68)
            TableColumn("Type", value: \ProcessInventoryRow.socketCount) { row in
                SocketTypeCell(row: row)
            }
            .width(min: 85, ideal: 105)
            TableColumn("Flows", value: \ProcessInventoryRow.connectionCount) { row in
                FlowsCell(row: row)
            }
            .width(min: 30, ideal: 36)
        }
        Group {
            TableColumn("RX", value: \ProcessInventoryRow.counters.rxBytes) { row in
                ByteCounterCell(text: row.connectionCount > 0
                                ? KBFormat.bytes(row.counters.rxBytes) : "—")
            }
            .width(min: 75, ideal: 90)
            TableColumn("TX", value: \ProcessInventoryRow.counters.txBytes) { row in
                ByteCounterCell(text: row.connectionCount > 0
                                ? KBFormat.bytes(row.counters.txBytes) : "—")
            }
            .width(min: 75, ideal: 90)
            TableColumn("RX bit/s", value: \ProcessInventoryRow.rates.rxBytesPerSecond) { row in
                ByteCounterCell(text: row.connectionCount > 0
                                ? KBFormat.bitRate(row.rates.rxBytesPerSecond) : "—")
            }
            .width(min: 70, ideal: 84)
            TableColumn("TX bit/s", value: \ProcessInventoryRow.rates.txBytesPerSecond) { row in
                ByteCounterCell(text: row.connectionCount > 0
                                ? KBFormat.bitRate(row.rates.txBytesPerSecond) : "—")
            }
            .width(min: 70, ideal: 84)
            TableColumn("Path", value: \ProcessInventoryRow.process.path) { row in
                ProcessPathCell(path: row.process.path)
            }
            .width(min: 120, ideal: 130)
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                TextField("Filter processes", text: search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                    .help("Filter by name, path, PID or user")
                Text(context)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                    .frame(width: 210, alignment: .leading)
                Spacer().frame(width: 4)

                Button("Inspect Selected") {
                    inspect(selectedRow?.process)
                }
                .disabled(selectedRow == nil)

                Spacer()
            }

            Table(displayRows, selection: selection, sortOrder: sortOrder) {
                processColumns
            }
            .contextMenu(forSelectionType: KBProcessKey.self) { keys in
                if let key = keys.first,
                   let row = rows.first(where: { $0.id == key }) {
                    Button("Copy") { copy(row) }
                    Divider()
                    Button("Inspect \(displayName(row))") {
                        inspect(row.process)
                    }
                    Divider()
                    if filterModel.isWatched(row.process) {
                        Button("Stop watching network access") {
                            filterModel.unwatch(row.process)
                        }
                        Menu("Policy") {
                            ForEach(FilterPolicy.allCases) { policy in
                                Button(policy.title) {
                                    filterModel.setPolicy(policy, for: row.process)
                                }
                                .disabled(filterModel.policy(for: row.process) == policy)
                            }
                        }
                    } else {
                        Button("Watch network access") {
                            filterModel.watch(row.process)
                        }
                    }
                    Divider()
                    processKillMenuButton(process: row.process, model: model,
                                          confirmation: $killConfirmation)
                }
            } primaryAction: { keys in
                if let key = keys.first,
                   let row = rows.first(where: { $0.id == key }) {
                    inspect(row.process)
                }
            }
        }
        .processKillConfirmation($killConfirmation)
        .onChange(of: rows.map(\.id), initial: true) { _, ids in
            guard let selected = ui.networking.selectedProcess,
                  !ids.contains(selected) else { return }
            ui.networking.selectedProcess = nil
        }
    }

    private var selectedRow: ProcessInventoryRow? {
        guard let selection = ui.networking.selectedProcess else { return nil }
        return rows.first { $0.id == selection }
    }

    private func inspect(_ process: KBProcessInfo?) {
        guard let process else { return }
        openWindow(id: ProcessInspectorWindow.id, value: process.id)
    }

    private func displayName(_ row: ProcessInventoryRow) -> String {
        row.process.name.isEmpty
            ? String(localized: "Process \(row.process.pid)", comment: "Fallback process name")
            : row.process.name
    }

    private func copy(_ row: ProcessInventoryRow) {
        let hasFlows = row.connectionCount > 0
        let guardText = filterModel.isWatched(row.process)
            ? (filterModel.policy(for: row.process) ?? .ask).title
            : "—"
        TableClipboard.copy(
            headers: ["Process", "PID", "Guard", "Domain", "Protocols", "Type",
                      "Flows", "RX", "TX", "RX bit/s", "TX bit/s", "Path"],
            rows: [[
                displayName(row),
                "\(row.process.pid)",
                guardText,
                row.domainBadgeLabels.joined(separator: ", "),
                row.protocolLabels.joined(separator: ", "),
                row.socketTypeText,
                hasFlows ? "\(row.connectionCount)" : "—",
                hasFlows ? KBFormat.bytes(row.counters.rxBytes) : "—",
                hasFlows ? KBFormat.bytes(row.counters.txBytes) : "—",
                hasFlows ? KBFormat.bitRate(row.rates.rxBytesPerSecond) : "—",
                hasFlows ? KBFormat.bitRate(row.rates.txBytesPerSecond) : "—",
                row.process.path.isEmpty ? "—" : row.process.path
            ]])
    }

    @ViewBuilder
    private func guardCell(for process: KBProcessInfo) -> some View {
        let watched = filterModel.isWatched(process)
        let policy = filterModel.policy(for: process)
        GuardCell(process: process, watched: watched, policy: policy) {
            if watched {
                filterModel.unwatch(process)
            } else {
                filterModel.watch(process)
            }
        }
    }
}

private struct EndpointCell: View {
    let endpoint: KBEndpoint
    let hostName: String?

    var body: some View {
        let label = endpoint.label(hostName: hostName)
        Text(label.text).monospaced().help(label.help)
    }
}

private struct GuardCell: View {
    let process: KBProcessInfo
    let watched: Bool
    let policy: FilterPolicy?
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: toggle) {
                Image(systemName: watched ? "shield.lefthalf.filled" : "shield")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(watched ? Color.orange : Color.secondary)
            }
            .buttonStyle(.plain)
            .disabled(process.path.isEmpty)
            .help(watched
                  ? "Watching network access (\(policy?.title ?? "Ask"))"
                  : "Watch network access and ask before each connection")
            .accessibilityLabel(watched ? "Stop watching network access"
                                        : "Watch network access")
            .accessibilityValue(policy?.title ?? "Ask")

            if watched {
                PolicyBadge(policy: policy ?? .ask)
                    .help(policy?.detail ?? FilterPolicy.ask.detail)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension ProcessInventoryRow {
    var socketTypeText: String {
        guard let types = socketTypes else { return "—" }
        var parts: [String] = []
        if types.stream > 0 { parts.append("\(types.stream) stream") }
        if types.dgram > 0 { parts.append("\(types.dgram) dgram") }
        if types.raw > 0 { parts.append("\(types.raw) raw") }
        if types.seqpacket > 0 { parts.append("\(types.seqpacket) seqpacket") }
        if types.otherType > 0 { parts.append("\(types.otherType) other") }
        return parts.isEmpty ? "0" : parts.joined(separator: " · ")
    }

    var socketTypeHelp: String {
        guard hasSocketData else {
            return restricted
                ? String(localized: "Socket details unavailable (permissions)", comment: "Socket details help")
                : String(localized: "Socket scan not available yet", comment: "Socket details help")
        }
        if restricted {
            return String(localized: "Partial: some sockets were not readable", comment: "Socket details help")
        }
        if truncated {
            return String(localized: "Truncated at the per-process socket cap", comment: "Socket details help")
        }
        if socketSignaturesTruncated {
            return String(
                localized: "\(socketCount) unique sockets; some distinct socket signatures were not recorded",
                comment: "Socket details help")
        }
        if socketSignatures == nil {
            return String(
                localized: "\(socketCount) unique sockets (signature detail unavailable; filters use aggregate counts)",
                comment: "Socket details help")
        }
        return String(localized: "\(socketCount) unique sockets", comment: "Socket details help")
    }
}

private struct ProcessNameCell: View {
    let name: String

    var body: some View {
        Text(name)
            .lineLimit(1)
            .help(name)
    }
}

private struct SocketTypeCell: View {
    let row: ProcessInventoryRow

    var body: some View {
        Text(row.socketTypeText)
            .font(.system(size: 10))
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(row.hasSocketData ? .primary : .secondary)
            .help(row.socketTypeHelp)
    }
}

private struct FlowsCell: View {
    let row: ProcessInventoryRow

    var body: some View {
        Text(row.connectionCount > 0 ? "\(row.connectionCount)" : "—")
            .monospacedDigit()
            .help(row.listeningCount > 0 ? "\(row.listeningCount) listening" : "")
    }
}

private struct ByteCounterCell: View {
    let text: String

    var body: some View {
        Text(text).monospacedDigit()
    }
}

private struct ProcessPathCell: View {
    let path: String

    var body: some View {
        Text(path.isEmpty ? "—" : path)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .help(path)
    }
}

private enum SocketBadgeKind {
    case domain
    case protocolKind
}

private struct SocketBadges: View {
    let labels: [String]
    var details: [String] = []
    let kind: SocketBadgeKind

    var body: some View {
        content
            .help(details.isEmpty
                  ? labels.joined(separator: ", ")
                  : details.joined(separator: "\n"))
    }

    @ViewBuilder
    private var content: some View {
        if labels.isEmpty {
            Text("—").foregroundStyle(.secondary)
        } else {
            HStack(spacing: 3) {
                ForEach(labels, id: \.self) { label in
                    badge(label, color: color(for: label))
                }
            }
        }
    }

    private func color(for label: String) -> Color {
        switch kind {
        case .domain:
            switch label {
            case "INET", "AF_INET": return KBTheme.downloadTint
            case "INET6", "AF_INET6": return KBTheme.uploadTint
            case "UNIX", "AF_UNIX": return KBTheme.processesTint
            default: return Color(red: 0.62, green: 0.64, blue: 0.70)
            }
        case .protocolKind:
            switch label {
            case "TCP": return KBTheme.downloadTint
            case "UDP": return KBTheme.connectionsTint
            default: return KBTheme.processesTint
            }
        }
    }

    private func badge(_ title: String, color: Color) -> some View {
        Text(title)
            .font(.system(size: 7.5, weight: .semibold))
            .padding(.horizontal, 3)
            .padding(.vertical, 1)
            .lineLimit(1)
            .background {
                Capsule().fill(color.opacity(0.15))
            }
            .foregroundStyle(color)
    }
}


