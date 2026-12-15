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
        VStack(alignment: .leading, spacing: 0) {
            header

            sectionDivider
            statusDetails

            if !model.pending.isEmpty {
                sectionDivider
                sectionHeader("Waiting for approval")
                pendingSection
            }

            sectionDivider
            sectionHeader("Rules")
            rulesSection

            sectionDivider
            sectionHeader("Protection")
            blockAllSection

            sectionDivider
            footerActions
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .frame(width: 310)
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
                .font(.system(size: 16, weight: .semibold))

            Spacer(minLength: 6)

            MenuBarFilterPowerButton()
        }
        .padding(.horizontal, 8)
    }

    private var statusDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: 32, height: 32)
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Network filter")
                        .font(.system(size: 14, weight: .medium))
                    Text(status.health.systemValue)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 6)
            }
            .help(Text(status.health.help))

            VStack(alignment: .leading, spacing: 5) {
                DetailRow("Processed", value: "\(status.processedFlows)")
                DetailRow("Allowed", value: "\(status.allowedFlows)")
                DetailRow("Denied", value: "\(status.deniedFlows)")
            }
            .padding(.leading, 42)
            .padding(.trailing, 8)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private var rulesSection: some View {
        VStack(alignment: .leading, spacing: 5) {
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
                    .padding(.horizontal, 8)
            } else {
                HStack(spacing: 16) {
                    policyCount(.allow, status.allowCount)
                    policyCount(.deny, status.denyCount)
                    policyCount(.ask, status.askCount)
                }
                .padding(.leading, 42)
                .padding(.trailing, 8)
            }
        }
        .padding(.bottom, 4)
    }

    private func policyCount(_ policy: FilterPolicy, _ count: Int) -> some View {
        HStack(spacing: 5) {
            Text(policy.title)
                .foregroundStyle(.secondary)
            Text(verbatim: "\(count)")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
        }
        .font(.system(size: 11))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(policy.title): \(count)"))
    }

    private var pendingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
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
                    .controlSize(.small)

                    Spacer(minLength: 4)

                    Button("Review in Kancerbero") {
                        model.openRoute(.filter)
                        closePanel()
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderless)
                }
                .padding(.leading, 25)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
    }

    private func pendingDetail(_ request: FilterRequest) -> String {
        if let destination = request.remote?.display {
            return "\(request.processName) → \(destination)"
        }
        return request.processName
    }

    private var blockAllSection: some View {
        VStack(alignment: .leading, spacing: 4) {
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
                .tint(.gray)
                .controlSize(.mini)
            }
            .padding(.horizontal, 8)

            if model.blockAllNewConnections {
                Text(status.blockAllEnforced
                     ? "All new connections are being denied."
                     : "Armed. It applies when the filter is running.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
            }
        }
        .padding(.bottom, 6)
    }

    private var footerActions: some View {
        VStack(alignment: .leading, spacing: 2) {
            MenuRow("Open Kancerbero") {
                model.openRoute(.main)
                closePanel()
            }

            MenuRow("Settings…") {
                model.openRoute(.settings)
                closePanel()
            }
        }
    }

    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.top, 4)
            .padding(.bottom, 5)
    }

    private var sectionDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.12))
            .frame(height: 1)
            .padding(.horizontal, 4)
            .padding(.vertical, 8)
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
                        .foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.08 : 0))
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
