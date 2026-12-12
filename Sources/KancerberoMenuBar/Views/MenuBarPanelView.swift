import AppKit
import SwiftUI
import KancerberoFilterContract

/// Panel shown when the login-item menu bar item is clicked.
struct MenuBarPanelView: View {
    @Environment(MenuBarAgentModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var host = MenuBarPanelWindowBox()

    private var status: MenuBarStatus { model.menuBarStatus }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            header
            filterCard
            flowsCard
            rulesCard
            if !model.pending.isEmpty {
                pendingCard
            }
            Divider()
            blockAllCard
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 330)
        .background {
            MenuBarHostWindowReader(box: host)
        }
        .task {
            model.refreshNow()
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            AppLogoView(size: 26)

            VStack(alignment: .leading, spacing: 1) {
                Text("Kancerbero")
                    .font(.system(size: 13, weight: .semibold))
                Text("Network filter")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 6)

            Text(status.health.shortLabel)
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(status.indicator.tint.opacity(0.16)))
                .foregroundStyle(status.indicator.tint)
                .help(Text(status.health.help))
        }
    }

    private var filterCard: some View {
        card {
            HStack(spacing: 9) {
                Circle()
                    .fill(status.indicator.tint)
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Network filter")
                        .font(.system(size: 12, weight: .semibold))
                    HStack(spacing: 4) {
                        Text(status.health.systemValue)
                            .font(.system(size: 10))
                            .foregroundStyle(status.health.tint)
                        if status.isAnalyzingFlows {
                            Text(verbatim: "·")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                            ProgressView()
                                .controlSize(.mini)
                            Text("Analyzing flows…")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Spacer(minLength: 6)

                MenuBarFilterPowerButton()
                    .controlSize(.small)
            }
        }
        .help(Text(status.health.help))
    }

    private var flowsCard: some View {
        card {
            HStack(alignment: .top, spacing: 10) {
                flowMetric("Processed", status.processedFlows, tint: .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                flowMetric("Allowed", status.allowedFlows, tint: KBTheme.approvalAllowTint)
                    .frame(maxWidth: .infinity, alignment: .leading)
                flowMetric("Denied", status.deniedFlows, tint: KBTheme.approvalDenyTint)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func flowMetric(_ title: LocalizedStringKey,
                            _ value: Int,
                            tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            Text(verbatim: "\(value)")
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(tint)
        }
        .accessibilityElement(children: .combine)
    }

    private var rulesCard: some View {
        card {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    Text("Rules")
                        .font(.system(size: 12, weight: .semibold))
                    Text(verbatim: "\(status.ruleCount)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 6)

                    Button("Filter Rules…") {
                        openWindow(id: MenuBarRulesWindow.id)
                        NSApp.activate(ignoringOtherApps: true)
                        closePanel()
                    }
                    .controlSize(.small)
                }

                if status.ruleCount == 0 {
                    Text("No rules yet. Watch a process from Processes (shield button or context menu).")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 10) {
                        policyCount(.allow, status.allowCount)
                        policyCount(.deny, status.denyCount)
                        policyCount(.ask, status.askCount)
                    }
                }
            }
        }
    }

    private func policyCount(_ policy: FilterPolicy, _ count: Int) -> some View {
        HStack(spacing: 4) {
            PolicyBadge(policy: policy)
            Text(verbatim: "\(count)")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(policy.title): \(count)"))
    }

    private var pendingCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 9) {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.orange)

                VStack(alignment: .leading, spacing: 1) {
                    Text("\(model.pending.count) waiting for approval")
                        .font(.system(size: 11, weight: .semibold))
                    if let request = model.pending.first {
                        Text(pendingDetail(request))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)
            }

            if let request = model.pending.first {
                HStack(spacing: 6) {
                    Button("Deny") {
                        Task { await model.decide(request, allow: false) }
                    }
                    .controlSize(.small)

                    Button("Allow") {
                        Task { await model.decide(request, allow: true) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Spacer(minLength: 4)

                    Button("Review in Kancerbero") {
                        model.openRoute(.filter)
                        closePanel()
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderless)
                }
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func pendingDetail(_ request: FilterRequest) -> String {
        if let destination = request.remote?.display {
            return "\(request.processName) → \(destination)"
        }
        return request.processName
    }

    private var blockAllCard: some View {
        card {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Block all new connections", isOn: Binding(
                    get: { model.blockAllNewConnections },
                    set: { model.setBlockAllNewConnections($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)

                if model.blockAllNewConnections {
                    Text(status.blockAllEnforced
                         ? "All new connections are being denied."
                         : "Armed. It applies when the filter is running.")
                        .font(.system(size: 10))
                        .foregroundStyle(status.blockAllEnforced ? KBTheme.approvalDenyTint : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button("Open Kancerbero") {
                model.openRoute(.main)
                closePanel()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Spacer(minLength: 4)

            Button("Settings…") {
                model.openRoute(.settings)
                closePanel()
            }
            .controlSize(.small)
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.gray.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func closePanel() {
        host.window?.orderOut(nil)
    }
}

// MARK: - Host window

@MainActor
final class MenuBarPanelWindowBox {
    weak var window: NSWindow?
}

struct MenuBarHostWindowReader: NSViewRepresentable {
    let box: MenuBarPanelWindowBox

    func makeNSView(context: Context) -> MenuBarHostView {
        let view = MenuBarHostView()
        view.box = box
        return view
    }

    func updateNSView(_ nsView: MenuBarHostView, context: Context) {
        nsView.box = box
    }
}

final class MenuBarHostView: NSView {
    var box: MenuBarPanelWindowBox?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        box?.window = window
    }
}
