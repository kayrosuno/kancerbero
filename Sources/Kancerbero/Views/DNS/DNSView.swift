import AppKit
import SwiftUI
import KancerberoFilterContract

/// Full DNS capture tab: every query and response observed by the DNS proxy,
/// with search, selection and per-column sorting. The toolbar shows the
/// capture state and counters next to the filter.
struct DNSView: View {
    @Environment(FilterModel.self) private var filter
    @Environment(UIState.self) private var ui
    @State private var showGuide = false

    private var search: Binding<String> {
        Binding(get: { ui.dns.search }, set: { ui.dns.search = $0 })
    }

    private var selection: Binding<UUID?> {
        Binding(get: { ui.dns.selectedQuery },
                set: { ui.dns.selectedQuery = $0 })
    }

    private var sortOrder: Binding<[KeyPathComparator<DNSQueryRecord>]> {
        Binding(get: { ui.dns.sortOrder },
                set: { ui.dns.sortOrder = $0 })
    }

    private var rows: [DNSQueryRecord] {
        let matched = filter.filteredDNSQueries(search: ui.dns.search)
        return ui.dns.sortOrder.isEmpty ? matched : matched.sorted(using: ui.dns.sortOrder)
    }

    var body: some View {
        VStack(spacing: 8) {
            toolbar
            if !filter.dns.state.isCapturing && !rows.isEmpty {
                lastCaptureBanner
            }
            if rows.isEmpty {
                placeholder
            } else {
                table
            }
        }
        .sheet(isPresented: $showGuide) {
            ActivationGuideView(guide: .networkExtension)
        }
        .onChange(of: rows.map(\.id)) { _, ids in
            applyPendingSelection(ids: ids)
        }
        .onAppear {
            applyPendingSelection(ids: rows.map(\.id))
        }
    }

    private func applyPendingSelection(ids: [UUID]) {
        if let selected = ui.dns.selectedQuery, !ids.contains(selected) {
            ui.dns.selectedQuery = nil
        }
        if let pending = ui.dns.pendingSelectionID, ids.contains(pending) {
            ui.dns.selectedQuery = pending
            ui.dns.pendingSelectionID = nil
        }
    }

    // MARK: - Toolbar

    private var toolbar: some View {
        HStack(spacing: 10) {
            TextField("Filter domains, processes or answers", text: search)
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)
                .help("Filter by domain, process, path, type, answer, rcode or resolver")

            Text("\(rows.count) of \(filter.dnsQueries.count) queries")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 130, alignment: .leading)
                .opacity(rows.count != filter.dnsQueries.count ? 1 : 0)
            Spacer().frame(width: 4)

            summary

            Spacer()

            if filter.isDNSBusy || filter.dns.isBusy {
                ProgressView().controlSize(.mini)
            }

            if filter.dns.state == .requiresApproval {
                Button("How to approve") { showGuide = true }
                    .controlSize(.small)
            }

            doHNotice

            if let title = actionTitle {
                Button(title, action: performAction)
                    .controlSize(.small)
                    .help(actionHelp)
            }

            Button("Clear") {
                filter.clearDNSQueries()
            }
            .controlSize(.small)
            .disabled(filter.dnsQueries.isEmpty)
            .help("Clear the in-memory DNS history")
        }
    }

    private var doHNotice: some View {
        HStack(spacing: 4) {
            Image(systemName: "info.circle")
                .font(.system(size: 9))
            Text("DoH/DoT not captured")
                .font(.system(size: 9.5))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(.tertiary)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("DoH and DoT traffic is not captured")
        .hoverHelpPopover(verbatim: doHExplanation)
    }

    private var doHExplanation: String {
        String(localized: "DoH and DoT wrap DNS queries in encrypted HTTPS/TLS connections (ports 443 and 853), so they never pass through the system DNS proxy and cannot be observed.", comment: "DNS DoH explanation")
    }

    // MARK: - Summary

    private var summary: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    LiveDot(isLive: filter.dns.isCapturing && filter.isConnected)
                        .accessibilityHidden(true)
                    Text(shortStateLabel)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(note)
                }

                summaryMetric("Queries",
                              KBFormat.compactCount(filter.dnsQueries.count))
                summaryMetric("Per min",
                              "\(filter.dnsQueriesLastMinute(at: context.date))")
                summaryMetric("Domains",
                              KBFormat.compactCount(filter.dnsUniqueDomains))
                summaryMetric("Failures",
                              "\(filter.dnsFailures)",
                              tint: filter.dnsFailures > 0 ? .orange : nil)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func summaryMetric(_ label: LocalizedStringKey, _ value: String,
                               tint: Color? = nil) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint ?? .primary)
        }
        .lineLimit(1)
    }

    // MARK: - Table

    private var table: some View {
        Table(rows, selection: selection, sortOrder: sortOrder) {
            TableColumn("Time", value: \.startedAt) { record in
                Text(KBFormat.time(record.startedAt))
                    .font(.system(size: 10, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .help(record.startedAt.formatted(date: .abbreviated,
                                                     time: .standard))
            }

            TableColumn("Process", value: \.processName) { record in
                Text(record.processName)
                    .lineLimit(1)
                    .help(processHelp(record))
            }
            .width(min: 90, ideal: 130, max: 220)

            TableColumn("Domain", value: \.normalizedName) { record in
                Text(record.normalizedName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help("\(record.normalizedName) · \(record.transportLabel)")
            }
            .width(min: 140, ideal: 260, max: .infinity)

            TableColumn("Type", value: \.type) { record in
                Text(record.type)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(KBTheme.dnsTint)
                    .help("Record type \(record.type) (\(record.typeCode))")
            }
            .width(min: 45, ideal: 62, max: 90)

            TableColumn("Answer", value: \.answerSortValue) { record in
                Text(record.answerSummary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(record.answers.isEmpty ? .tertiary : .primary)
                    .help(record.answerHelp)
            }
            .width(min: 100, ideal: 200, max: .infinity)

            TableColumn("Latency", value: \.latencySortValue) { record in
                Text(record.latencyText)
                    .font(.system(size: 10, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(record.isFailure ? .orange : .secondary)
            }
            .width(min: 55, ideal: 65, max: 90)

            TableColumn("RCode", value: \.rcodeSortValue) { record in
                rcodeBadge(record)
            }
            .width(min: 68, ideal: 84, max: 110)

            TableColumn("Resolver", value: \.resolverSortValue) { record in
                Text(record.resolver?.display ?? "—")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(record.resolver?.display
                          ?? String(localized: "No resolver recorded", comment: "DNS resolver"))
            }
            .width(min: 90, ideal: 130, max: 180)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let record = selectedRecord(ids) {
                Button("Copy") { copy(record) }
                Divider()
                Button("Copy Domain") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(record.normalizedName, forType: .string)
                }
                if !record.executablePath.isEmpty {
                    Button("Copy Process Path") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(record.executablePath, forType: .string)
                    }
                }
            }
        } primaryAction: { _ in }
    }

    private func selectedRecord(_ ids: Set<UUID>) -> DNSQueryRecord? {
        guard let id = ids.first else { return nil }
        return rows.first { $0.id == id }
    }

    private func copy(_ record: DNSQueryRecord) {
        TableClipboard.copy(
            headers: ["Time", "Process", "Domain", "Type", "Answer", "Latency",
                      "RCode", "Resolver"],
            rows: [[
                KBFormat.time(record.startedAt),
                record.processName,
                record.normalizedName,
                record.type,
                record.answerSummary,
                record.latencyText,
                record.rcodeText,
                record.resolver?.display ?? "—"
            ]])
    }

    private func rcodeBadge(_ record: DNSQueryRecord) -> some View {
        let ok = (record.rcode ?? 0) == 0
            && record.status != .failed
            && record.status != .unanswered
        let color = ok ? Color.green : Color.orange
        return Text(record.rcodeText)
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(color.opacity(0.12)))
            .help(record.rcodeText)
    }

    private func processHelp(_ record: DNSQueryRecord) -> String {
        var lines = ["PID \(record.pid)"]
        if !record.executablePath.isEmpty { lines.append(record.executablePath) }
        return lines.joined(separator: "\n")
    }

    // MARK: - State labels

    private var shortStateLabel: String {
        switch filter.dns.state {
        case .unsupported: return String(localized: "Unavailable", comment: "DNS state")
        case .notInstalled: return String(localized: "Waiting", comment: "DNS state")
        case .requiresApproval: return String(localized: "Approve", comment: "DNS state")
        case .activating: return String(localized: "Activating", comment: "DNS state")
        case .disabled: return String(localized: "Off", comment: "DNS state")
        case .enabled: return String(localized: "Capturing", comment: "DNS state")
        case .failed: return String(localized: "Error", comment: "DNS state")
        }
    }

    private var note: String {
        switch filter.dns.state {
        case .unsupported:
            return String(localized: "DNS capture needs the network extension entitlement.", comment: "DNS note")
        case .disabled:
            return String(localized: "DNS capture is off. Queries are kept in memory only; DNS over HTTPS is not visible.", comment: "DNS note")
        case .requiresApproval:
            return String(localized: "Approve the extension in Login Items & Extensions.", comment: "DNS note")
        case .activating:
            return String(localized: "Activating the network extension…", comment: "DNS note")
        case .notInstalled:
            return filter.extensionNeedsUpdate
                ? String(localized: "The running extension is an older build.", comment: "DNS note")
                : String(localized: "Waiting for the extension.", comment: "DNS note")
        case .failed(let message):
            return message
        case .enabled:
            return String(localized: "Capturing DNS queries. Session only; DNS over HTTPS is not visible.", comment: "DNS note")
        }
    }

    // MARK: - States

    private var lastCaptureBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "pause.circle")
                .foregroundStyle(.orange)
            Text("DNS capture is off — showing the last session's queries.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Spacer()
            if let title = actionTitle {
                Button(title, action: performAction)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.orange.opacity(0.08))
        }
    }

    @ViewBuilder
    private var placeholder: some View {
        switch filter.dns.state {
        case .unsupported:
            placeholderContent(
                icon: "network.slash",
                title: String(localized: "DNS capture unavailable", comment: "DNS placeholder"),
                message: String(localized: "This build does not carry the DNS proxy entitlement for the system extension. Sign with Config/Signing.local.xcconfig (Developer ID + provisioning profiles); see docs/verification.md.", comment: "DNS placeholder")
            )
        case .disabled:
            placeholderContent(
                icon: "globe",
                title: String(localized: "DNS capture is off", comment: "DNS placeholder"),
                message: String(localized: "Enable DNS capture to observe the queries and responses the system extension relays. It runs independently of the content filter.", comment: "DNS placeholder"),
                actionTitle: String(localized: "Enable DNS Capture", comment: "DNS action"),
                action: { Task { await filter.enableDNSCapture() } }
            )
        case .requiresApproval:
            placeholderContent(
                icon: "hand.raised",
                title: String(localized: "Approval required", comment: "DNS placeholder"),
                message: String(localized: "Approve the Kancerbero network extension in System Settings → General → Login Items & Extensions, then try again.", comment: "DNS placeholder"),
                actionTitle: String(localized: "How to approve", comment: "DNS action"),
                action: { showGuide = true }
            )
        case .activating:
            VStack(spacing: 10) {
                ProgressView()
                Text("Activating the network extension…")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .notInstalled:
            placeholderContent(
                icon: filter.extensionNeedsUpdate ? "exclamationmark.triangle" : "globe",
                title: filter.extensionNeedsUpdate
                    ? String(localized: "The running extension is an older build", comment: "DNS placeholder")
                    : String(localized: "Waiting for the extension", comment: "DNS placeholder"),
                message: filter.extensionNeedsUpdate
                    ? String(localized: "The DNS provider is missing from the running system extension. Update or reactivate it.", comment: "DNS placeholder")
                    : String(localized: "The DNS proxy is enabled but the extension has not started yet.", comment: "DNS placeholder"),
                actionTitle: filter.extensionNeedsUpdate
                    ? String(localized: "Update Extension", comment: "DNS action")
                    : String(localized: "Enable DNS Capture", comment: "DNS action"),
                action: {
                    if filter.extensionNeedsUpdate {
                        filter.updateExtension()
                    } else {
                        Task { await filter.enableDNSCapture() }
                    }
                }
            )
        case .failed(let message):
            placeholderContent(
                icon: "exclamationmark.triangle",
                title: String(localized: "DNS capture failed", comment: "DNS placeholder"),
                message: message,
                actionTitle: String(localized: "Retry", comment: "DNS action"),
                action: { Task { await filter.retryDNSConnection() } }
            )
        case .enabled:
            placeholderContent(
                icon: "globe",
                title: String(localized: "Waiting for DNS traffic", comment: "DNS placeholder"),
                message: String(localized: "Capture is on. Run a lookup or open a website and queries will appear here. DNS over HTTPS and DNS over TLS are not visible.", comment: "DNS placeholder")
            )
        }
    }

    private func placeholderContent(icon: String,
                                    title: String,
                                    message: String,
                                    actionTitle: String? = nil,
                                    action: (() -> Void)? = nil) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(20)
    }

    // MARK: - Actions

    private var actionTitle: String? {
        switch filter.dns.state {
        case .unsupported, .activating, .requiresApproval:
            return nil
        case .disabled, .notInstalled:
            return String(localized: "Enable", comment: "DNS action")
        case .enabled:
            return String(localized: "Turn Off", comment: "DNS action")
        case .failed:
            return String(localized: "Retry", comment: "DNS action")
        }
    }

    private var actionHelp: String {
        switch filter.dns.state {
        case .enabled:
            return String(localized: "Stop capturing DNS queries", comment: "DNS action help")
        case .failed:
            return String(localized: "Retry the DNS proxy connection", comment: "DNS action help")
        default:
            return String(localized: "Enable DNS capture", comment: "DNS action help")
        }
    }

    private func performAction() {
        switch filter.dns.state {
        case .disabled, .requiresApproval, .notInstalled:
            Task { await filter.enableDNSCapture() }
        case .enabled:
            Task { await filter.disableDNSCapture() }
        case .failed:
            Task { await filter.retryDNSConnection() }
        case .unsupported, .activating:
            break
        }
    }
}

private extension DNSQueryRecord {
    var answerSortValue: String { answers.joined(separator: ", ") }
    var latencySortValue: Int { latencyMilliseconds ?? Int.max }
    var rcodeSortValue: Int { rcode ?? Int.max }
    var resolverSortValue: String { resolver?.display ?? "" }
}
