import SwiftUI

/// Compact DNS summary at the end of the Networking strip: capture state and
/// the four counters. Recent queries and the full table live in the DNS tab.
struct DNSProxyCard: View {
    let onOpenDNS: () -> Void

    @Environment(FilterModel.self) private var filter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var tint: Color { KBTheme.dnsTint }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            TimelineView(.periodic(from: .now, by: 5)) { context in
                metrics(now: context.date)
            }
            Spacer(minLength: 4)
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

            Text("DNS")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 2)

            LiveDot(isLive: filter.dns.isCapturing && filter.isConnected)
                .accessibilityHidden(true)

            Text(shortStateLabel)
                .font(.system(size: 8, weight: .medium))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .help(note)
        }
        .frame(height: 18)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("DNS queries")
        .accessibilityValue(note)
    }

    // MARK: - Metrics

    private func metrics(now: Date) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                metric("Queries", value: KBFormat.compactCount(filter.dnsQueries.count))
                metric("Per min", value: "\(filter.dnsQueriesLastMinute(at: now))")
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
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 6) {
            if let title = actionTitle {
                Button(title, action: performAction)
                    .buttonStyle(.borderless)
                    .controlSize(.mini)
                    .font(.system(size: 9, weight: .medium))
                    .tint(tint)
            }

            Spacer(minLength: 0)

            Button("Details", action: onOpenDNS)
                .buttonStyle(.borderless)
                .controlSize(.mini)
                .font(.system(size: 9, weight: .medium))
                .tint(tint)
        }
    }

    // MARK: - State

    private var shortStateLabel: String {
        switch filter.dns.state {
        case .unsupported: return "Unavailable"
        case .notInstalled: return "Waiting"
        case .requiresApproval: return "Approve"
        case .activating: return "Activating"
        case .disabled: return "Off"
        case .enabled: return "Capturing"
        case .failed: return "Error"
        }
    }

    private var note: String {
        switch filter.dns.state {
        case .unsupported:
            return "DNS capture needs the network extension entitlement."
        case .disabled:
            return "DNS capture is off. Queries are kept in memory only; DNS over HTTPS is not visible."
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
            return "Capturing DNS queries. Session only; DNS over HTTPS is not visible."
        }
    }

    private var actionTitle: String? {
        switch filter.dns.state {
        case .unsupported, .activating:
            return nil
        case .disabled, .notInstalled:
            return "Enable"
        case .requiresApproval:
            return "Approve"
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
}
