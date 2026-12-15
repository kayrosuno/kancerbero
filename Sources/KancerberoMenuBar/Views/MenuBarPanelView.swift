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
        VStack(alignment: .leading, spacing: 1) {
            header
            statusDetails

            if !model.pending.isEmpty {
                sectionHeader("Waiting for approval")
                pendingSection
            }

            sectionHeader("Rules")
            rulesSection

            sectionHeader("Protection")
            blockAllSection

            Spacer(minLength: 6)

            MenuRow("Open Kancerbero") {
                model.openRoute(.main)
                closePanel()
            }

            MenuRow("Settings…") {
                model.openRoute(.settings)
                closePanel()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(width: 290)
        .background {
            MenuBarHostWindowReader(box: host)
        }
        .task {
            model.refreshNow()
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Kancerbero")
                .font(.system(size: 15, weight: .semibold))

            Spacer(minLength: 6)

            MenuBarFilterPowerButton()
        }
        .padding(.horizontal, 7)
        .padding(.bottom, 4)
    }

    private var statusDetails: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(status.indicator.tint.opacity(0.18))
                        .frame(width: 28, height: 28)
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(status.indicator.tint)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("Network filter")
                        .font(.system(size: 14))
                    Text(status.health.systemValue)
                        .font(.system(size: 11))
                        .foregroundStyle(status.health.tint)
                }

                Spacer(minLength: 6)
            }
            .help(Text(status.health.help))

            VStack(alignment: .leading, spacing: 3) {
                DetailRow("Processed", value: "\(status.processedFlows)")
                DetailRow("Allowed", value: "\(status.allowedFlows)")
                DetailRow("Denied", value: "\(status.deniedFlows)")
            }
            .padding(.leading, 37)
        }
    }

    private var rulesSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            MenuRow("Filter Rules…", value: "\(status.ruleCount)") {
                openWindow(id: MenuBarRulesWindow.id)
                NSApp.activate(ignoringOtherApps: true)
                closePanel()
            }

            if status.ruleCount == 0 {
                Text("No rules yet. Watch a process from Processes (shield button or context menu).")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 7)
                    .padding(.top, 1)
            } else {
                HStack(spacing: 12) {
                    policyCount(.allow, status.allowCount)
                    policyCount(.deny, status.denyCount)
                    policyCount(.ask, status.askCount)
                }
                .padding(.leading, 37)
                .padding(.top, 1)
            }
        }
    }

    private func policyCount(_ policy: FilterPolicy, _ count: Int) -> some View {
        HStack(spacing: 4) {
            PolicyBadge(policy: policy)
            Text(verbatim: "\(count)")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(policy.title): \(count)"))
    }

    private var pendingSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.orange)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 1) {
                    Text("\(model.pending.count) waiting for approval")
                        .font(.system(size: 12, weight: .semibold))
                    if let request = model.pending.first {
                        Text(pendingDetail(request))
                            .font(.system(size: 11))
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
                .padding(.leading, 26)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
    }

    private func pendingDetail(_ request: FilterRequest) -> String {
        if let destination = request.remote?.display {
            return "\(request.processName) → \(destination)"
        }
        return request.processName
    }

    private var blockAllSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text("Block all new connections")
                    .font(.system(size: 13))

                Spacer(minLength: 6)

                Toggle("", isOn: Binding(
                    get: { model.blockAllNewConnections },
                    set: { model.setBlockAllNewConnections($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)

            if model.blockAllNewConnections {
                Text(status.blockAllEnforced
                     ? "All new connections are being denied."
                     : "Armed. It applies when the filter is running.")
                    .font(.system(size: 11))
                    .foregroundStyle(status.blockAllEnforced ? KBTheme.approvalDenyTint : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 7)
            }
        }
    }

    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.top, 10)
            .padding(.bottom, 3)
    }

    private func closePanel() {
        host.window?.orderOut(nil)
    }
}

// MARK: - Rows

private struct DetailRow: View {
    let label: LocalizedStringKey
    let value: String

    init(_ label: LocalizedStringKey, value: String) {
        self.label = label
        self.value = value
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
            Spacer(minLength: 6)
            Text(value)
                .monospacedDigit()
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}

private struct MenuRow: View {
    let title: LocalizedStringKey
    let value: String?
    let action: () -> Void
    @State private var hovering = false

    init(_ title: LocalizedStringKey, value: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.value = value
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 13))
                Spacer(minLength: 6)
                if let value {
                    Text(value)
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(hovering ? Color.white.opacity(0.85) : Color.secondary)
                }
            }
            .foregroundStyle(hovering ? Color.white : Color.primary)
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(hovering ? Color.accentColor : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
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
