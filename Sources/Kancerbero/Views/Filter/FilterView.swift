import SwiftUI
import KancerberoCore
import KancerberoFilterContract

struct FilterView: View {
    @Environment(FilterModel.self) private var filter
    @Environment(UIState.self) private var ui
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    private var search: Binding<String> {
        Binding(
            get: { ui.filter.search },
            set: { ui.filter.search = $0 }
        )
    }

    private var resolveNames: Binding<Bool> {
        Binding(
            get: { ui.networking.resolveNames },
            set: { ui.networking.resolveNames = $0 }
        )
    }

    private var sortOrder: Binding<[KeyPathComparator<FlowRecord>]> {
        Binding(
            get: { ui.filter.sortOrder },
            set: { ui.filter.sortOrder = $0 }
        )
    }

    private var selection: Binding<UUID?> {
        Binding(
            get: { ui.filter.selectedFlow },
            set: { ui.filter.selectedFlow = $0 }
        )
    }

    private var displayRows: [FlowRecord] {
        let query = ui.filter.search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matched = query.isEmpty
            ? filter.flows
            : filter.flows.filter { row in
                row.processName.lowercased().contains(query)
                    || row.executablePath.lowercased().contains(query)
                    || endpointMatches(row.remote, query: query)
                    || endpointMatches(row.local, query: query)
            }
        return ui.filter.sortOrder.isEmpty ? matched : matched.sorted(using: ui.filter.sortOrder)
    }

    private func endpointMatches(_ endpoint: FilterEndpoint?, query: String) -> Bool {
        guard let endpoint else { return false }
        if endpoint.rawDisplay.lowercased().contains(query) { return true }
        if let hostname = endpoint.hostname?.lowercased(), hostname.contains(query) {
            return true
        }
        guard ui.networking.resolveNames else { return false }
        return model.hostName(for: endpoint.address)?.lowercased().contains(query) ?? false
    }

    private func endpointLabel(_ endpoint: FilterEndpoint?) -> EndpointLabel {
        guard let endpoint else { return EndpointLabel(text: "—", help: "") }
        guard ui.networking.resolveNames else {
            return EndpointLabel(text: endpoint.rawDisplay, help: endpoint.rawDisplay)
        }
        let name = endpoint.hostname.flatMap { $0.isEmpty ? nil : $0 }
            ?? model.hostName(for: endpoint.address)
        return endpoint.label(hostName: name)
    }

    /// Changes only when the toggle changes or the set of displayed numeric
    /// addresses changes; byte counters do not affect it.
    private struct FlowHostNameRequestKey: Hashable {
        var enabled = false
        var addresses: Set<String> = []
    }

    private var hostNameRequestKey: FlowHostNameRequestKey {
        guard ui.networking.resolveNames else { return FlowHostNameRequestKey() }
        let addresses = Set(displayRows.flatMap { row in
            [row.local?.address, row.remote?.address].compactMap { $0 }
        }.filter { HostNameResolver.isResolvableAddress($0) })
        return FlowHostNameRequestKey(enabled: true, addresses: addresses)
    }

    var body: some View {
        VStack(spacing: 8) {
            toolbar
            blockAllBanner
            if !filter.controller.isSupported {
                unsupportedState
            } else if !filter.isFilterOn {
                disabledState
            } else {
                flowsContent
            }
        }
        .animation(.snappy(duration: 0.2), value: filter.blockAllNewConnections)
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            TextField("Filter flows", text: search)
                .textFieldStyle(.roundedBorder)
                .frame(width: 200)
                .help("Filter by process, path or endpoint")

            Text("\(displayRows.count) flows · \(filter.watchedCount) watched")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 160, alignment: .leading)
                .opacity(filter.isFilterOn ? 1 : 0)
            Spacer().frame(width: 4)

            rulesSummary

            Spacer()

            if filter.isBusy || filter.controller.isActivating {
                ProgressView().controlSize(.mini)
            }

            Toggle("Resolve names", isOn: resolveNames)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .help("Show hostnames for the visible flows' addresses")

            Button("Filter Rules…") {
                openWindow(id: FilterRulesWindow.id)
            }
            .help("Show configured filters, rules and remembered decisions")

            FilterPowerButton()
        }
    }

    /// Compact per-process rule summary shown next to the flows filter. The
    /// counts come from the configured rules regardless of the filter state.
    private var rulesSummary: some View {
        let counts = Dictionary(grouping: filter.rules, by: \.policy)
            .mapValues(\.count)
        let total = filter.rules.count
        return HStack(spacing: 8) {
            if total == 0 {
                Text("No rules")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.tertiary)
            } else {
                Text("\(total) rules")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                policyMetric(.allow, count: counts[.allow] ?? 0)
                policyMetric(.deny, count: counts[.deny] ?? 0)
                policyMetric(.ask, count: counts[.ask] ?? 0)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(rulesSummaryLabel(total: total, counts: counts))
        .help("Per-process filter rules. Use Filter Rules… to edit them.")
    }

    private func policyMetric(_ policy: FilterPolicy, count: Int) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(policyTint(policy))
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text("\(policy.title) \(count)")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private func policyTint(_ policy: FilterPolicy) -> Color {
        switch policy {
        case .ask: return .orange
        case .allow: return .green
        case .deny: return .red
        }
    }

    private func rulesSummaryLabel(total: Int, counts: [FilterPolicy: Int]) -> String {
        guard total > 0 else {
            return String(localized: "No filter rules", comment: "Filter rules summary")
        }
        return String(
            localized: "Filter rules: \(total), \(counts[.allow] ?? 0) allow, \(counts[.deny] ?? 0) deny, \(counts[.ask] ?? 0) ask",
            comment: "Filter rules summary")
    }

    /// Always visible: it also renders in the unsupported/disabled states so
    /// the armed flag survives (and is explained) while the filter is off.
    private var blockAllBanner: some View {
        let active = filter.blockAllNewConnections
        let tint = active ? KBTheme.approvalDenyTint : Color.secondary
        let binding = Binding(
            get: { filter.blockAllNewConnections },
            set: { filter.setBlockAllNewConnections($0) }
        )

        return HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(tint.opacity(active ? 0.20 : 0.10))
                    .frame(width: 30, height: 30)
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(active ? "Blocking new connections"
                                : "Block all new connections")
                        .font(.system(size: 12, weight: .semibold))
                    if active {
                        BlockingPulse()
                    }
                }
                Text(active
                     ? "Every new connection is denied, including processes with Allow rules or remembered decisions. Existing connections stay open."
                     : "Deny every new connection from every process. Applies only while the filter extension is running.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if active && !filter.isFilterOn {
                    Text("The filter is off — blocking starts when you enable it.")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.orange)
                }
                if filter.blockAllNeedsExtensionUpdate {
                    Text("The running filter extension is an older build and is not enforcing this block. Reinstall or reactivate it.")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)

            Spacer(minLength: 8)

            Toggle("Block all new connections", isOn: binding)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(KBTheme.approvalDenyTint)
                .controlSize(.small)
                .accessibilityLabel("Block all new connections")
                .help(active
                      ? "Stop blocking new connections"
                      : "Deny every new network connection")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .fill(active
                      ? AnyShapeStyle(LinearGradient(
                            colors: [KBTheme.approvalDenyTint.opacity(0.20),
                                     KBTheme.approvalDenyTint.opacity(0.07)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing))
                      : AnyShapeStyle(Color.gray.opacity(0.08)))
        }
        .overlay {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .strokeBorder(active
                              ? KBTheme.approvalDenyTint.opacity(0.45)
                              : Color.gray.opacity(0.15),
                              lineWidth: 1)
        }
    }

    private var unsupportedState: some View {
        placeholder(
            icon: "shield.slash",
            title: "Network filter unavailable",
            message: "This build does not carry the filter system-extension entitlements. Sign with Config/Signing.local.xcconfig (Developer ID + provisioning profiles); see docs/verification.md."
        )
    }

    private var disabledState: some View {
        placeholder(
            icon: "shield.lefthalf.filled",
            title: "Filter is off",
            message: "Enable the filter to observe every flow and require approval for the processes you watch in the Processes tab."
        )
    }

    private var flowsContent: some View {
        VStack(spacing: 8) {
            if let status = filter.status {
                HStack(spacing: 14) {
                    Label("\(status.clientCount) app client", systemImage: "link")
                    Label("\(status.pausedFlows) waiting", systemImage: "pause.circle")
                    Label("\(status.observedFlows) observed", systemImage: "eye")
                    if let error = status.lastError {
                        Text(error)
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            }

            Table(displayRows, selection: selection, sortOrder: sortOrder) {
                TableColumn("Process", value: \.processName) { row in
                    Text(row.processName)
                        .lineLimit(1)
                        .help(row.executablePath)
                }
                .width(min: 110, ideal: 150)
                TableColumn("PID", value: \.pid) { row in
                    Text("\(row.pid)").monospacedDigit()
                }
                .width(min: 45, ideal: 55)
                TableColumn("Local", value: \.localSortValue) { row in
                    let label = endpointLabel(row.local)
                    Text(label.text)
                        .font(.system(size: 10, design: .monospaced))
                        .lineLimit(1)
                        .help(label.help)
                }
                .width(min: 120, ideal: 160)
                TableColumn("Remote", value: \.remoteSortValue) { row in
                    let label = endpointLabel(row.remote)
                    Text(label.text)
                        .font(.system(size: 10, design: .monospaced))
                        .lineLimit(1)
                        .help(label.help)
                }
                .width(min: 130, ideal: 180)
                TableColumn("Proto", value: \.transport) { row in
                    Text(row.transport.uppercased())
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .width(min: 45, ideal: 55)
                TableColumn("RX", value: \.bytesIn) { row in
                    Text(KBFormat.bytes(row.bytesIn)).monospacedDigit()
                }
                .width(min: 70, ideal: 85)
                TableColumn("TX", value: \.bytesOut) { row in
                    Text(KBFormat.bytes(row.bytesOut)).monospacedDigit()
                }
                .width(min: 70, ideal: 85)
                TableColumn("State", value: \.stateSortValue) { row in
                    FlowStateBadge(state: row.state, reason: row.deniedReason)
                }
                .width(min: 90, ideal: 110)
                TableColumn("Started", value: \.startedAt) { row in
                    Text(KBFormat.time(row.startedAt))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .width(min: 65, ideal: 75)
            }
            .contextMenu(forSelectionType: UUID.self) { ids in
                if let id = ids.first,
                   let row = displayRows.first(where: { $0.id == id }) {
                    Button("Copy") { copy(row) }
                }
            }

            if !filter.recentBlocks.isEmpty {
                recentBlocks
            }
        }
        .task(id: hostNameRequestKey) {
            guard hostNameRequestKey.enabled else { return }
            model.requestHostNames(Array(hostNameRequestKey.addresses))
        }
        .onChange(of: displayRows.map(\.id), initial: true) { _, ids in
            guard let selected = ui.filter.selectedFlow,
                  !ids.contains(selected) else { return }
            ui.filter.selectedFlow = nil
        }
    }

    private func copy(_ row: FlowRecord) {
        TableClipboard.copy(
            headers: ["Process", "PID", "Local", "Remote", "Proto", "RX", "TX",
                      "State", "Started"],
            rows: [[
                row.processName,
                "\(row.pid)",
                endpointLabel(row.local).text,
                endpointLabel(row.remote).text,
                row.transport.uppercased(),
                KBFormat.bytes(row.bytesIn),
                KBFormat.bytes(row.bytesOut),
                row.stateBadgeText,
                KBFormat.time(row.startedAt)
            ]])
    }

    private var recentBlocks: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Recent blocks")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            ForEach(filter.recentBlocks) { block in
                HStack(spacing: 8) {
                    Image(systemName: "xmark.octagon.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.red)
                    Text(block.processName)
                        .font(.system(size: 10, weight: .medium))
                    let label = endpointLabel(block.remote)
                    Text(label.text)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .help(label.help)
                    Text(block.deniedReason ?? "denied")
                        .font(.system(size: 9))
                        .foregroundStyle(.orange)
                    Spacer()
                    Text(KBFormat.time(block.endedAt ?? block.startedAt))
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 4)
    }

    private func placeholder(icon: String, title: LocalizedStringKey, message: LocalizedStringKey) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
            if let error = filter.controller.lastError ?? filter.lastError {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }
            if let guidance = filter.controller.failureGuidance {
                Text(guidance)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            } else if filter.controller.isDevelopmentSigned, filter.controller.state != .enabled {
                Text("Development-signed build: with SIP enabled macOS will reject the system extension. Use a Developer ID + notarized build (scripts/build-release.sh, scripts/notarize.sh, scripts/install-app.sh).")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }
            if let detail = filter.controller.lastErrorDetail {
                DisclosureGroup("Technical details") {
                    Text(detail)
                        .font(.system(size: 9, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 10))
                .frame(maxWidth: 440)
                Button("Copy diagnostics") { filter.controller.copyDiagnostics() }
                    .buttonStyle(.link)
                    .font(.system(size: 10))
            }
            if filter.controller.state == .requiresApproval {
                Text("Open System Settings → General → Login Items & Extensions → Network Extensions and turn on Kancerbero Filter, then try again.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}

/// Small red pulse matching `LiveDot` (a repeating `symbolEffect` broke
/// offscreen window captures).
private struct BlockingPulse: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if !reduceMotion {
                PulseRing(color: KBTheme.approvalDenyTint.opacity(0.5),
                          diameter: 8)
            }
            Circle()
                .fill(KBTheme.approvalDenyTint)
                .frame(width: 7, height: 7)
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}

private struct FlowStateBadge: View {
    let state: FilterFlowState
    let reason: String?

    var body: some View {
        Text(label)
            .font(.system(size: 9, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
            .foregroundStyle(color)
            .help(reason ?? label)
    }

    private var label: String {
        FlowRecord.stateBadgeText(for: state, reason: reason)
    }

    private var color: Color {
        switch state {
        case .observing: return .secondary
        case .allowed: return .green
        case .denied: return .red
        case .pending: return .orange
        }
    }
}

private extension FlowRecord {
    var localSortValue: String { local?.display ?? "" }
    var remoteSortValue: String { remote?.display ?? "" }
    var stateSortValue: String { state.rawValue }
    var stateBadgeText: String {
        Self.stateBadgeText(for: state, reason: deniedReason)
    }
    static func stateBadgeText(for state: FilterFlowState, reason: String?) -> String {
        switch state {
        case .observing: return "OBSERVING"
        case .allowed: return "ALLOWED"
        case .denied: return reason.map { "DENIED (\($0))" } ?? "DENIED"
        case .pending: return "WAITING"
        }
    }
}
