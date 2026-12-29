import SwiftUI
import KancerberoCore

/// System routing table shown by the Networking → Routes tab.
struct RoutesView: View {
    let context: String
    @Environment(RouteTableModel.self) private var routeTable
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui

    private var search: Binding<String> {
        Binding(get: { ui.routes.search },
                set: { ui.routes.search = $0 })
    }

    private var resolveNames: Binding<Bool> {
        Binding(get: { ui.networking.resolveNames },
                set: { ui.networking.resolveNames = $0 })
    }

    private var selection: Binding<KBRouteEntry.ID?> {
        Binding(get: { ui.routes.selectedRoute },
                set: { ui.routes.selectedRoute = $0 })
    }

    private var sortOrder: Binding<[KeyPathComparator<KBRouteEntry>]> {
        Binding(get: { ui.routes.sortOrder },
                set: { ui.routes.sortOrder = $0 })
    }

    private var displayRows: [KBRouteEntry] {
        let matched = routeTable.filteredRoutes(search: ui.routes.search)
        return ui.routes.sortOrder.isEmpty
            ? matched
            : matched.sorted(using: ui.routes.sortOrder)
    }

    var body: some View {
        VStack(spacing: 8) {
            toolbar
            if let error = routeTable.errorMessage {
                errorBanner(error)
            }
            if displayRows.isEmpty {
                emptyState
            } else {
                table
            }
        }
        .task {
            await routeTable.refresh()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                await routeTable.refresh()
            }
        }
        .task(id: hostNameRequestKey) {
            guard hostNameRequestKey.enabled else { return }
            model.requestHostNames(Array(hostNameRequestKey.addresses))
        }
        .onChange(of: displayRows.map(\.id), initial: true) { _, ids in
            guard let selected = ui.routes.selectedRoute,
                  !ids.contains(selected) else { return }
            ui.routes.selectedRoute = nil
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            TextField("Filter routes", text: search)
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
                .help("Filter by destination, gateway, flags, interface or family")

            Text(context)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .contentTransition(.numericText())
                .frame(width: 130, alignment: .leading)
            Spacer().frame(width: 4)

            if routeTable.isLoading {
                ProgressView().controlSize(.mini)
            }
            if let updated = routeTable.lastUpdated {
                Text("Updated \(KBFormat.time(updated))")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Toggle("Resolve names", isOn: resolveNames)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .help("Reverse-resolve the IP addresses of visible routes")

            Button {
                Task { await routeTable.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.plain)
            .help("Refresh routes")
            .accessibilityLabel("Refresh routes")

            Spacer(minLength: 0)
        }
    }

    private var table: some View {
        Table(displayRows, selection: selection, sortOrder: sortOrder) {
            TableColumn("Destination", value: \.destination) { route in
                let label = resolvedLabel(for: route.destination)
                textCell(label.text, help: label.help, missing: false)
            }
            .width(min: 120, ideal: 170, max: .infinity)

            TableColumn("Gateway", value: \.gateway) { route in
                let label = resolvedLabel(for: route.gateway)
                textCell(label.text, help: label.help, missing: route.gateway.isEmpty)
            }
            .width(min: 130, ideal: 190, max: .infinity)

            TableColumn("Flags", value: \.flags) { route in
                let help = route.flagDescription.isEmpty
                    ? (route.flags.isEmpty ? "—" : route.flags)
                    : route.flagDescription
                return textCell(route.flags, help: help, missing: route.flags.isEmpty)
            }
            .width(min: 55, ideal: 70, max: 95)

            TableColumn("Interface", value: \.interfaceName) { route in
                textCell(route.interfaceName, help: route.interfaceName.isEmpty ? "—" : route.interfaceName,
                         missing: route.interfaceName.isEmpty)
            }
            .width(min: 55, ideal: 70, max: 95)

            TableColumn("Family", value: \.familyRank) { route in
                Text(route.familyLabel)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .width(min: 50, ideal: 60, max: 75)

            TableColumn("Use", value: \.use) { route in
                numberCell(route.use)
            }
            .width(min: 45, ideal: 55, max: 70)

            TableColumn("Refs", value: \.refs) { route in
                numberCell(route.refs)
            }
            .width(min: 45, ideal: 55, max: 70)

            TableColumn("MTU", value: \.mtu) { route in
                numberCell(route.mtu)
            }
            .width(min: 45, ideal: 55, max: 70)

            TableColumn("Expire", value: \.expire) { route in
                expireCell(route.expire)
            }
            .width(min: 55, ideal: 65, max: 85)
        }
        .contextMenu(forSelectionType: KBRouteEntry.ID.self) { ids in
            if let id = ids.first,
               let route = displayRows.first(where: { $0.id == id }) {
                Button("Copy") { copy(route) }
            }
        }
    }

    private func copy(_ route: KBRouteEntry) {
        TableClipboard.copy(
            headers: ["Destination", "Gateway", "Flags", "Interface", "Family",
                      "Use", "Refs", "MTU", "Expire"],
            rows: [[
                resolvedLabel(for: route.destination).text,
                route.gateway.isEmpty ? "—" : resolvedLabel(for: route.gateway).text,
                route.flags.isEmpty ? "—" : route.flags,
                route.interfaceName.isEmpty ? "—" : route.interfaceName,
                route.familyLabel,
                route.use == 0 ? "—" : "\(route.use)",
                route.refs == 0 ? "—" : "\(route.refs)",
                route.mtu == 0 ? "—" : "\(route.mtu)",
                expireText(route.expire)
            ]])
    }

    private func expireText(_ expire: Int) -> String {
        guard expire != 0 else { return "—" }
        let date = Date(timeIntervalSince1970: TimeInterval(expire))
        let remaining = date.timeIntervalSinceNow
        guard remaining > 0 else { return "!" }
        return "\(Int(remaining.rounded(.up)))s"
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.tertiary)
            Text("No routes")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorBanner(_ error: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10, weight: .semibold))
            Text(error)
                .font(.system(size: 10))
                .lineLimit(1)
                .help(error)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.orange)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.orange.opacity(0.12)))
    }

    private func textCell(_ text: String, help: String, missing: Bool) -> some View {
        Text(missing ? "—" : text)
            .monospaced()
            .lineLimit(1)
            .truncationMode(.middle)
            .foregroundStyle(missing ? Color.secondary : Color.primary)
            .help(Text(verbatim: help))
    }

    private func resolvedLabel(for text: String) -> EndpointLabel {
        guard !text.isEmpty else { return EndpointLabel(text: "—", help: "—") }
        guard ui.networking.resolveNames,
              let address = resolvableAddress(in: text),
              let name = model.hostName(for: address),
              !name.isEmpty, name != address else {
            return EndpointLabel(text: text, help: text)
        }
        let suffix: String
        if let slash = text.firstIndex(of: "/") {
            suffix = String(text[slash...])
        } else {
            suffix = ""
        }
        return EndpointLabel(text: "\(name)\(suffix)", help: "\(name) · \(text)")
    }

    private func resolvableAddress(in text: String) -> String? {
        guard !text.isEmpty, text != "default", !text.hasPrefix("link#") else { return nil }
        let host = text.split(separator: "/", maxSplits: 1,
                              omittingEmptySubsequences: false)
            .first.map(String.init) ?? text
        guard HostNameResolver.isResolvableAddress(host) else { return nil }
        return host.split(separator: "%", maxSplits: 1,
                          omittingEmptySubsequences: false)
            .first.map(String.init) ?? host
    }

    /// Changes only when the toggle changes or the set of displayed numeric
    /// addresses changes; periodic route refreshes with the same addresses do
    /// not restart the lookup task.
    private struct RouteHostNameRequestKey: Hashable {
        var enabled = false
        var addresses: Set<String> = []
    }

    private var hostNameRequestKey: RouteHostNameRequestKey {
        guard ui.networking.resolveNames else { return RouteHostNameRequestKey() }
        let addresses = Set(displayRows.flatMap { [$0.destination, $0.gateway] }
            .compactMap { resolvableAddress(in: $0) })
        return RouteHostNameRequestKey(enabled: true, addresses: addresses)
    }

    private func numberCell(_ value: Int) -> some View {
        Text(value == 0 ? "—" : "\(value)")
            .monospacedDigit()
            .foregroundStyle(value == 0 ? Color.secondary : Color.primary)
            .lineLimit(1)
    }

    @ViewBuilder
    private func expireCell(_ expire: Int) -> some View {
        if expire == 0 {
            Text("—")
                .foregroundStyle(Color.secondary)
        } else {
            let date = Date(timeIntervalSince1970: TimeInterval(expire))
            let remaining = date.timeIntervalSinceNow
            if remaining <= 0 {
                Text("!")
                    .foregroundStyle(Color.orange)
                    .help(Text(verbatim: "Expired \(date.formatted(date: .abbreviated, time: .standard))"))
            } else {
                Text("\(Int(remaining.rounded(.up)))s")
                    .monospacedDigit()
                    .help(Text(verbatim: date.formatted(date: .abbreviated, time: .standard)))
            }
        }
    }
}
