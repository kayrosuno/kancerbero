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
            filterHeader
            sectionDivider
            filterStatusSection

            if !model.pending.isEmpty {
                sectionDivider
                pendingSection
            }

            sectionDivider
            rulesSection

            sectionDivider
            blockAllSection

            sectionDivider
            footerActions
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .frame(width: 300)
        .background {
            MenuBarHostWindowReader(box: host)
        }
        .task {
            model.refreshNow()
        }
    }

    private var filterHeader: some View {
        HStack(spacing: 10) {
            Text("Kancerbero network filter")
                .font(.system(size: 13, weight: .semibold))

            Spacer(minLength: 6)

            MenuBarFilterPowerButton()
        }
        .padding(.horizontal, 8)
    }

    private var filterStatusSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Status: \(status.health.systemValue)")
                    .font(.system(size: 12, weight: .medium))
                Text(filterStatusDescription)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .help(Text(status.health.help))

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 2) {
                GridRow {
                    Text("Processed")
                    Text("Allowed")
                    Text("Denied")
                }
                .foregroundStyle(.secondary)
                GridRow {
                    Text(verbatim: "\(status.processedFlows)")
                    Text(verbatim: "\(status.allowedFlows)")
                    Text(verbatim: "\(status.deniedFlows)")
                }
                .font(.system(size: 11).monospacedDigit())
            }
            .font(.system(size: 11))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
    }

    private var filterStatusDescription: LocalizedStringKey {
        switch status.health {
        case .running:
            return "Active and filtering new connections."
        case .configuredNotRunning:
            return "Enabled, but the network extension is not running."
        case .disabled:
            return "Off. New connections are not being filtered."
        case .notInstalled:
            return "The filter extension is not installed."
        case .requiresApproval:
            return "Waiting for approval in System Settings."
        case .activating:
            return "Starting the network extension…"
        case .unsupported:
            return "This build does not support the filter."
        case .failed:
            return "The filter stopped with an error."
        }
    }

    private var rulesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Filter Rules")
                    .font(.system(size: 13, weight: .semibold))

                Spacer(minLength: 6)

                Button("Open…") {
                    openWindow(id: MenuBarRulesWindow.id)
                    NSApp.activate(ignoringOtherApps: true)
                    closePanel()
                }
                .controlSize(.small)
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 8)

            if status.ruleCount == 0 {
                Text("No rules yet. Watch a process from Processes (shield button or context menu).")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Active rules: \(status.ruleCount)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 16) {
                        policyCount(.allow, status.allowCount)
                        policyCount(.deny, status.denyCount)
                        policyCount(.ask, status.askCount)
                    }
                }
                .padding(.horizontal, 8)
            }
        }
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
            }
        }
        .padding(.horizontal, 8)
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
    }

    private var footerActions: some View {
        VStack(alignment: .leading, spacing: 2) {
            MenuRow("Open Kancerbero") {
                model.openRoute(.main)
                closePanel()
            }

            MenuRow("System Status…") {
                AppLauncher.openSystemStatus()
                closePanel()
            }

            MenuRow("Settings…") {
                AppLauncher.openSettings()
                closePanel()
            }
        }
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
