import SwiftUI
import KancerberoFilterContract

/// Fourth card of the Networking strip: DNS capture state, a small summary and
/// the most recent queries. The full table lives in the DNS tab.
struct DNSProxyCard: View {
    let onOpenDNS: () -> Void

    @Environment(FilterModel.self) private var filter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var tint: Color { KBTheme.dnsTint }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            header
            TimelineView(.periodic(from: .now, by: 5)) { context in
                metrics(now: context.date)
            }
            Rectangle()
                .fill(.quaternary.opacity(0.5))
                .frame(height: 1)
            recentQueries
            Spacer(minLength: 2)
            footer
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .fill(.regularMaterial)
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .fill(LinearGradient(colors: [tint.opacity(0.09), .clear],
                                     startPoint: .topLeading,
                                     endPoint: .bottomTrailing))
        }
        .overlay {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: [tint.opacity(hovering ? 0.55 : 0.30),
                                            KBTheme.processesTint.opacity(hovering ? 0.40 : 0.20)],
                                   startPoint: .topLeading,
                                   endPoint: .bottomTrailing),
                    lineWidth: hovering ? 1.5 : 1)
        }
        .shadow(color: .black.opacity(hovering ? 0.16 : 0.06),
                radius: hovering ? 12 : 10,
                y: hovering ? 5 : 4)
        .contentShape(RoundedRectangle(cornerRadius: KBTheme.smallRadius,
                                       style: .continuous))
        .onHover { value in
            guard !reduceMotion else {
                hovering = value
                return
            }
            withAnimation(.snappy(duration: 0.2)) { hovering = value }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "globe")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(KBTheme.gradient(tint))
                }
                .accessibilityHidden(true)

            Text("DNS queries")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 2)

            LiveDot(isLive: filter.dns.isCapturing && filter.isConnected)
                .accessibilityHidden(true)
            Text(stateLabel)
                .font(.system(size: 8, weight: .medium))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(height: 18)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("DNS queries")
        .accessibilityValue(stateLabel)
    }

    // MARK: - Metrics

    private func metrics(now: Date) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                metric("Queries", value: KBFormat.compactCount(filter.dnsQueries.count))
                metric("Per minute", value: "\(filter.dnsQueriesLastMinute(at: now))")
            }
            HStack(spacing: 8) {
                metric("Domains", value: KBFormat.compactCount(filter.dnsUniqueDomains))
                metric("Failures", value: "\(filter.dnsFailures)",
                       tint: filter.dnsFailures > 0 ? .orange : nil)
            }
        }
    }

    private func metric(_ title: String, value: String, tint: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint ?? .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.system(size: 8.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    // MARK: - Recent queries

    private var recentQueries: some View {
        let rows = filter.recentDNSQueries(limit: 3)
        return VStack(alignment: .leading, spacing: 2) {
            if rows.isEmpty {
                Text(emptyMessage)
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
            } else {
                ForEach(rows) { record in
                    row(record)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ record: DNSQueryRecord) -> some View {
        HStack(spacing: 4) {
            Text(record.processName)
                .font(.system(size: 8))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .frame(width: 58, alignment: .leading)
            Text(record.normalizedName)
                .font(.system(size: 9))
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            Spacer(minLength: 2)
            Text(record.type)
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(tint)
            Text(record.latencyText)
                .font(.system(size: 8, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(record.isFailure ? .orange : .secondary)
                .frame(width: 34, alignment: .trailing)
        }
        .help(help(record))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(record.normalizedName), \(record.type), \(record.processName)")
        .accessibilityValue("\(record.status.rawValue), \(record.latencyText)")
    }

    private func help(_ record: DNSQueryRecord) -> String {
        var lines = ["\(record.normalizedName) \(record.type) · \(record.transportLabel)"]
        lines.append("Process: \(record.processName) (PID \(record.pid))")
        if !record.executablePath.isEmpty {
            lines.append(record.executablePath)
        }
        if let resolver = record.resolver {
            lines.append("Resolver: \(resolver.display)")
        }
        lines.append("Answer: \(record.answerHelp)")
        lines.append("RCode: \(record.rcodeText)")
        return lines.joined(separator: "\n")
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 6) {
            Text(note)
                .font(.system(size: 7.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(0)
                .help(note)

            Spacer(minLength: 2)

            if let title = actionTitle {
                Button(title, action: performAction)
                    .buttonStyle(.borderless)
                    .controlSize(.mini)
                    .font(.system(size: 9, weight: .medium))
                    .tint(tint)
            }

            Button("Details", action: onOpenDNS)
                .buttonStyle(.borderless)
                .controlSize(.mini)
                .font(.system(size: 9, weight: .medium))
                .tint(tint)
        }
    }

    private var note: String {
        switch filter.dns.state {
        case .unsupported:
            return "DNS capture needs the network extension entitlement."
        case .disabled:
            return "Session only · DNS over HTTPS is not visible."
        case .requiresApproval:
            return "Approve the extension in Login Items & Extensions."
        case .activating:
            return "Activating the network extension…"
        case .notInstalled:
            return filter.extensionNeedsUpdate
                ? "The running extension is an older build."
                : "Waiting for the extension."
        case .failed(let message):
            return message
        case .enabled:
            return "Session only · DNS over HTTPS is not visible."
        }
    }

    private var stateLabel: String {
        filter.dns.state.title
    }

    private var actionTitle: String? {
        switch filter.dns.state {
        case .unsupported, .activating:
            return nil
        case .disabled, .notInstalled:
            return "Enable"
        case .requiresApproval:
            return "How to approve"
        case .enabled:
            return "Turn Off"
        case .failed:
            return "Retry"
        }
    }

    private func performAction() {
        switch filter.dns.state {
        case .disabled, .notInstalled:
            Task { await filter.enableDNSCapture() }
        case .requiresApproval:
            onOpenDNS()
        case .enabled:
            Task { await filter.disableDNSCapture() }
        case .failed:
            Task { await filter.retryDNSConnection() }
        case .unsupported, .activating:
            break
        }
    }

    private var emptyMessage: String {
        switch filter.dns.state {
        case .disabled:
            return "Enable DNS capture to see queries."
        case .unsupported:
            return "This build cannot capture DNS."
        case .requiresApproval, .activating:
            return "Waiting for approval."
        case .notInstalled:
            return "Waiting for the extension."
        case .failed:
            return "DNS capture is not running."
        case .enabled:
            return "Waiting for DNS traffic."
        }
    }
}
