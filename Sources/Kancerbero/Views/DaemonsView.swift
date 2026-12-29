import AppKit
import SwiftUI
import KancerberoCore

struct DaemonsView: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    @Environment(\.openWindow) private var openWindow

    @State private var pendingAction: KBDaemonAction?
    @State private var pendingService: KBDaemonService?
    @State private var showConfirmation = false

    private var splitContent: some View {
        GeometryReader { proxy in
            let entry = selectedEntry
            let divider = entry != nil ? DaemonsSplit.dividerWidth : 0
            let available = max(0, proxy.size.width - divider)
            let fraction = DaemonsSplit.clampedFraction(
                ui.daemons.tableFraction, availableWidth: available)
            let tableWidth = entry != nil
                ? (available * fraction).rounded(.toNearestOrAwayFromZero)
                : available
            let detailWidth = max(0, available - tableWidth)

            HStack(spacing: 0) {
                tableCard
                    .frame(width: tableWidth)

                if let entry {
                    PanelResizeDivider(
                        height: proxy.size.height,
                        width: DaemonsSplit.dividerWidth,
                        fraction: fraction,
                        availableWidth: available,
                        accessibilityLabel: "Resize daemons panels",
                        help: "Drag to resize the service table and detail panel",
                        clamp: {
                            DaemonsSplit.clampedFraction($0, availableWidth: available)
                        },
                        onResize: { ui.daemons.tableFraction = $0 }
                    )

                    DaemonDetailView(
                        service: entry.service,
                        domains: entry.domains,
                        inFlight: model.daemonActionInFlight,
                        canControlSystem: model.canControlSystem,
                        statusMessage: model.daemonActionMessage,
                        onAction: { requestAction($0, for: entry.service) },
                        onReveal: { reveal(entry.service) },
                        onClose: { ui.daemons.selection = nil }
                    )
                    .frame(width: detailWidth)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
            .animation(.snappy(duration: 0.28), value: ui.daemons.selection)
        }
    }

    private static let agentTint = Color(red: 0.24, green: 0.62, blue: 0.72)
    private static let daemonTint = Color(red: 0.36, green: 0.50, blue: 0.90)

    private func bind<Value>(
        _ keyPath: WritableKeyPath<DaemonsUIState, Value>
    ) -> Binding<Value> {
        Binding(
            get: { ui.daemons[keyPath: keyPath] },
            set: { ui.daemons[keyPath: keyPath] = $0 }
        )
    }

    private var filter: DaemonFilter {
        DaemonFilter(
            search: ui.daemons.search,
            types: ui.daemons.types,
            scopes: ui.daemons.scopes,
            origins: ui.daemons.origins,
            states: ui.daemons.states
        )
    }

    /// Counts on the cards ignore the state facet so each number matches the
    /// rows shown after tapping it, even with other facets active.
    private var baseFilter: DaemonFilter { filter.clearingState() }

    private var entries: [DaemonListEntry] { model.daemonEntries }

    private var baseEntries: [DaemonListEntry] {
        entries.filter { baseFilter.matches($0.service) }
    }

    private var filteredEntries: [DaemonListEntry] {
        entries.filter { filter.matches($0.service) }
    }

    private var displayedEntries: [DaemonListEntry] {
        ui.daemons.sortOrder.isEmpty
            ? filteredEntries
            : filteredEntries.sorted(using: ui.daemons.sortOrder)
    }

    private var selectedEntry: DaemonListEntry? {
        guard let selection = ui.daemons.selection else { return nil }
        guard let entry = entries.first(where: { $0.id == selection }) else { return nil }
        return filter.matches(entry.service) ? entry : nil
    }

    var body: some View {
        VStack(spacing: 14) {
            CollapsibleSectionHeader(
                section: .daemons,
                title: "Daemons",
                subtitle: "launchd services, agents and daemons"
            )

#if APP_STORE
            AppStoreLimitationNotice(text: AppStoreLimitations.daemonUnavailable)
#endif

            if !ui.cardsCollapsed(for: .daemons) {
                cards
                    .transition(.opacity)
            }

            controls
            splitContent
        }
        .padding(.horizontal, KBTheme.contentPadding)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task { await refreshLoop() }
        .onChange(of: filter) { _, _ in
            reconcileSelection()
        }
        .alert(actionTitle, isPresented: $showConfirmation, presenting: pendingService) { service in
            Button("Cancel", role: .cancel) { clearPending() }
            Button(actionTitle,
                   role: pendingAction == .stop || pendingAction == .disable ? .destructive : nil) {
                performPendingAction(service)
            }
        } message: { service in
            Text("\(actionTitle) \(service.label) in the \(service.domain.displayName) domain?")
        }
    }

    private var daemonModePill: some View {
        let tint: Color = model.usingDaemon
            ? (model.daemonIsRoot ? .green : .orange)
            : .gray
        let label = model.usingDaemon
            ? (model.daemonIsRoot
                ? String(localized: "Daemon · root", comment: "Daemon mode")
                : String(localized: "Daemon · user", comment: "Daemon mode"))
            : String(localized: "Local mode", comment: "Daemon mode")
        return Text(label)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(0.14)))
            .foregroundStyle(tint)
            .help(daemonModeHelp)
            .accessibilityLabel(daemonModeHelp)
    }

    private var daemonModeHelp: String {
        guard model.usingDaemon else {
            return String(localized: "Local mode: no background daemon; system services cannot be controlled.", comment: "Daemon mode help")
        }
        return model.daemonIsRoot
            ? String(localized: "The background daemon runs as root; system services can be controlled.", comment: "Daemon mode help")
            : String(localized: "The daemon is connected without root; system services cannot be controlled.", comment: "Daemon mode help")
    }

    private var cards: some View {
        let base = baseEntries
        // Type cards count with the type facet cleared so each number matches
        // the rows shown after pressing it, with the other facets intact.
        var typeBaseFilter = filter
        typeBaseFilter.types = DaemonFilter.allTypes
        let typeBaseEntries = entries.filter { typeBaseFilter.matches($0.service) }

        let agents = typeBaseEntries.filter { $0.service.serviceType == .agent }.count
        let daemons = typeBaseEntries.filter { $0.service.serviceType == .daemon }.count
        let running = base.filter { $0.service.state == .running }.count
        let stopped = base.filter { $0.service.state == .stopped }.count
        let disabled = base.filter { $0.service.state == .disabled }.count
        let unloaded = base.filter { $0.service.state == .unloaded }.count

        return LazyVGrid(columns: cardColumns, alignment: .leading, spacing: 8) {
            SummaryCard(
                title: "Agents",
                value: KBFormat.compactCount(agents),
                caption: "",
                systemImage: DaemonServiceType.agent.systemImage,
                tint: Self.agentTint,
                action: { toggleType(.agent) },
                isSelected: ui.daemons.types.contains(.agent),
                filterHint: "Toggle launch agents",
                helpText: "Launch agents: per-user GUI/user launchd jobs. Click to include or exclude them from the table.",
                singleLine: true
            )
            SummaryCard(
                title: "Daemons",
                value: KBFormat.compactCount(daemons),
                caption: "",
                systemImage: DaemonServiceType.daemon.systemImage,
                tint: Self.daemonTint,
                action: { toggleType(.daemon) },
                isSelected: ui.daemons.types.contains(.daemon),
                filterHint: "Toggle launch daemons",
                helpText: "Launch daemons: system launchd jobs. Click to include or exclude them from the table.",
                singleLine: true
            )
            SummaryCard(
                title: "Running",
                value: KBFormat.compactCount(running),
                caption: "",
                systemImage: "bolt.fill",
                tint: Color(red: 0.20, green: 0.70, blue: 0.42),
                action: { toggleState(.running) },
                isSelected: ui.daemons.states.contains(.running),
                filterHint: "Toggle running services",
                helpText: "Services with a live process (PID). Click to toggle this state.",
                singleLine: true
            )
            SummaryCard(
                title: "Stopped",
                value: KBFormat.compactCount(stopped),
                caption: "",
                systemImage: "pause.circle.fill",
                tint: Color(red: 0.94, green: 0.56, blue: 0.18),
                action: { toggleState(.stopped) },
                isSelected: ui.daemons.states.contains(.stopped),
                filterHint: "Toggle stopped services",
                helpText: "Services loaded by launchd but not running. Click to toggle this state.",
                singleLine: true
            )
            SummaryCard(
                title: "Disabled",
                value: KBFormat.compactCount(disabled),
                caption: "",
                systemImage: "slash.circle.fill",
                tint: .gray,
                action: { toggleState(.disabled) },
                isSelected: ui.daemons.states.contains(.disabled),
                filterHint: "Toggle disabled services",
                helpText: "Services disabled with launchd overrides (launchctl disable). Click to toggle this state.",
                singleLine: true
            )
            SummaryCard(
                title: "Not loaded",
                value: KBFormat.compactCount(unloaded),
                caption: "",
                systemImage: "circle.dashed",
                tint: Color(red: 0.33, green: 0.57, blue: 0.94),
                action: { toggleState(.unloaded) },
                isSelected: ui.daemons.states.contains(.unloaded),
                filterHint: "Toggle services not loaded by launchd",
                helpText: "Services whose plist exists but launchd has not loaded. Click to toggle this state.",
                singleLine: true
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Six cards in a single row, capped at 140 pt each so widening the window
    /// leaves free space on the right instead of stretching the cards.
    private var cardColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 120,
                                            maximum: Self.cardMaxWidth),
                                  spacing: 8), count: 6)
    }

    private static let cardMaxWidth: CGFloat = 150

    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                scopeGroup
                originGroup
            }
            VStack(alignment: .leading, spacing: 6) {
                scopeGroup
                originGroup
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var scopeGroup: some View {
        CheckboxFilterGroup("Scope",
                            selection: bind(\.scopes),
                            optionTitle: { $0.title },
                            optionHelp: { scopeHelp($0) })
            .help("Scope: where the service's plist is installed.")
    }

    private var originGroup: some View {
        CheckboxFilterGroup("Origin",
                            selection: bind(\.origins),
                            optionTitle: { $0.title },
                            optionHelp: { originHelp($0) })
            .help("Origin: how the plist was shipped.")
    }

    private func scopeHelp(_ scope: DaemonScope) -> String {
        switch scope {
        case .system:
            return String(localized: "System: plist under /System/Library/LaunchDaemons or /System/Library/LaunchAgents (Apple).", comment: "Service scope help")
        case .global:
            return String(localized: "Global: plist under /Library/LaunchDaemons or /Library/LaunchAgents, installed for all users.", comment: "Service scope help")
        case .user:
            return String(localized: "User: plist under ~/Library/LaunchAgents for the current user.", comment: "Service scope help")
        case .runtime:
            return String(localized: "Runtime: job registered by launchd at runtime; it has no plist file.", comment: "Service scope help")
        }
    }

    private func originHelp(_ origin: DaemonOrigin) -> String {
        switch origin {
        case .apple:
            return String(localized: "Apple: plist under /System/Library or a com.apple.* label.", comment: "Service origin help")
        case .custom:
            return String(localized: "Custom: plist installed by a third party or the user.", comment: "Service origin help")
        case .unknown:
            return String(localized: "Unknown: no plist (runtime job), so the origin cannot be determined.", comment: "Service origin help")
        }
    }

    private var tableCard: some View {
        VStack(spacing: 8) {
            tableFilterHeader

            Table(displayedEntries,
                  selection: bind(\.selection),
                  sortOrder: bind(\.sortOrder)) {
                TableColumn("Label", value: \.labelSortValue) { entry in
                    Text(entry.service.label)
                        .lineLimit(1)
                        .help(entry.service.label)
                }
                .width(min: 180, ideal: 280)

                TableColumn("PID", value: \.pidSortValue) { entry in
                    Text(entry.service.pid.map { String($0) } ?? "—").monospacedDigit()
                }
                .width(min: 45, ideal: 60)

                TableColumn("Type", value: \.typeSortRank) { entry in
                    Text(entry.service.serviceType.singularTitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(entry.service.serviceType == .agent
                            ? Self.agentTint : Self.daemonTint)
                }
                .width(min: 60, ideal: 70)

                TableColumn("Origin", value: \.originSortRank) { entry in
                    Text(entry.service.origin.title)
                        .foregroundStyle(.secondary)
                }
                .width(min: 55, ideal: 70)

                TableColumn("Scope", value: \.scopeSortRank) { entry in
                    Text(entry.service.scope.title)
                }
                .width(min: 55, ideal: 70)

                TableColumn("State", value: \.stateSortRank) { entry in
                    DaemonStateBadge(state: entry.service.state)
                }
                .width(min: 75, ideal: 95)

                TableColumn("Program", value: \.programSortValue) { entry in
                    Text(entry.service.program.isEmpty ? "—" : entry.service.program)
                        .lineLimit(1)
                        .help(entry.service.program)
                }
                .width(min: 140, ideal: 220)

                TableColumn("Plist", value: \.plistSortValue) { entry in
                    Text(entry.service.plistPath.isEmpty
                         ? "—"
                         : (entry.service.plistPath as NSString).lastPathComponent)
                        .lineLimit(1)
                        .help(entry.service.plistPath)
                }
                .width(min: 120, ideal: 180)
            }
            .contextMenu(forSelectionType: String.self) { keys in
                if let id = keys.first,
                   let entry = entries.first(where: { $0.id == id }) {
                    Button("Start") { requestAction(.start, for: entry.service) }
                    Button("Restart") { requestAction(.restart, for: entry.service) }
                    Button("Stop") { requestAction(.stop, for: entry.service) }
                    Divider()
                    Button(entry.service.isDisabled ? "Enable" : "Disable") {
                        requestAction(entry.service.isDisabled ? .enable : .disable,
                                      for: entry.service)
                    }
                    Button("Inspect process") {
                        inspectProcess(entry.service)
                    }
                    .disabled(entry.service.state != .running
                              || entry.service.pid == nil)
                    Button("Reveal plist") { reveal(entry.service) }
                }
            } primaryAction: { keys in
                if let id = keys.first {
                    ui.daemons.selection = id
                    if let entry = entries.first(where: { $0.id == id }) {
                        inspectProcess(entry.service)
                    }
                }
            }
            .overlay {
                if filteredEntries.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "gearshape.2")
                            .font(.system(size: 26, weight: .light))
                            .foregroundStyle(.secondary)
                        Text("No services match the current filters")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .allowsHitTesting(false)
                }
            }
        }
        .padding(8)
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

    private var tableFilterHeader: some View {
        HStack(spacing: 10) {
            TextField("Filter label, program or plist", text: bind(\.search))
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)
                .help("Search label, program, arguments or plist")

            Text("\(filteredEntries.count) of \(entries.count) services")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .contentTransition(.numericText())
                .fixedSize()

            Spacer(minLength: 8)

            daemonModePill

            if model.daemonActionInFlight {
                ProgressView().controlSize(.small)
            }
            if let error = model.daemonServicesError {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                    .help(error)
            }
        }
    }

    private var actionTitle: String {
        pendingAction?.rawValue.capitalized ?? "Action"
    }

    private func toggleType(_ type: DaemonServiceType) {
        withAnimation(.snappy(duration: 0.2)) {
            var types = ui.daemons.types
            if types.contains(type) {
                types.remove(type)
            } else {
                types.insert(type)
            }
            ui.daemons.types = types
        }
    }

    private func toggleState(_ state: KBDaemonState) {
        withAnimation(.snappy(duration: 0.2)) {
            var states = ui.daemons.states
            if states.contains(state) {
                states.remove(state)
            } else {
                states.insert(state)
            }
            ui.daemons.states = states
        }
    }

    private func refreshLoop() async {
        await model.refreshDaemons()
        applyPreselection()
        reconcileSelection()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(5))
            if Task.isCancelled { return }
            await model.refreshDaemons()
            applyPreselection()
            reconcileSelection()
        }
    }

    private func applyPreselection() {
        guard ui.daemons.selection == nil,
              let label = ui.daemons.pendingSelectionLabel else { return }
        if let match = entries.first(where: { $0.service.label == label }) {
            ui.daemons.selection = match.id
        }
        if !entries.isEmpty {
            ui.daemons.pendingSelectionLabel = nil
        }
    }

    private func reconcileSelection() {
        guard let selection = ui.daemons.selection else { return }
        let stillVisible = entries.contains {
            $0.id == selection && filter.matches($0.service)
        }
        if !stillVisible {
            ui.daemons.selection = nil
        }
    }

    private func requestAction(_ action: KBDaemonAction, for service: KBDaemonService) {
        if service.domain == .system || action == .stop || action == .disable {
            pendingAction = action
            pendingService = service
            showConfirmation = true
        } else {
            perform(action, on: service)
        }
    }

    private func performPendingAction(_ service: KBDaemonService) {
        guard let action = pendingAction else { return }
        perform(action, on: service)
        clearPending()
    }

    private func clearPending() {
        pendingAction = nil
        pendingService = nil
    }

    private func perform(_ action: KBDaemonAction, on service: KBDaemonService) {
        Task {
            _ = await model.performDaemonAction(KBDaemonActionRequest(
                label: service.label,
                domain: service.domain,
                action: action,
                plistPath: service.plistPath.isEmpty ? nil : service.plistPath
            ))
        }
    }

    private func inspectProcess(_ service: KBDaemonService) {
        guard service.state == .running, let pid = service.pid else {
            SystemSoundPlayer.playPop()
            return
        }
        let process = model.processes.first { $0.pid == pid }
            ?? KBProcessInfo(pid: pid, name: service.label)
        openWindow(id: ProcessInspectorWindow.id, value: process.id)
    }

    private func reveal(_ service: KBDaemonService) {
        guard !service.plistPath.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: service.plistPath)])
    }
}


enum DaemonsSplit {
    static let dividerWidth: CGFloat = 10
    static let detailMinimumWidth: CGFloat = 280
    static let tableMinimumWidth: CGFloat = 420
    static let defaultTableFraction: CGFloat = 0.70

    /// Fraction of the split area given to the table panel.
    static func clampedFraction(_ fraction: CGFloat,
                                availableWidth: CGFloat) -> CGFloat {
        guard availableWidth > 0, fraction.isFinite else {
            return defaultTableFraction
        }
        let lower = tableMinimumWidth / availableWidth
        let upper = 1 - detailMinimumWidth / availableWidth
        guard lower < upper else { return defaultTableFraction }
        return min(max(fraction, lower), upper)
    }
}
