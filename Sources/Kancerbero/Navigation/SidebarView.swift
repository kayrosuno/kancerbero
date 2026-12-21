import Foundation
import SwiftUI
import KancerberoCore

struct SidebarView: View {
    @Binding var selection: AppSection?
    @Environment(AppModel.self) private var model
    @Environment(FilterModel.self) private var filter
    @Environment(\.openWindow) private var openWindow
    @Namespace private var namespace

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.4)
            navigation
            Spacer(minLength: 0)
            SidebarSettingsButton()
            Divider().opacity(0.4)
            footer
        }
        .background(.ultraThinMaterial)
    }

    private var navigation: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Monitor")
                    .font(.system(size: 10, weight: .semibold))
                    .textCase(.uppercase)
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.top, 6)

                ForEach(AppSection.allCases) { section in
                    Button {
                        // RootView's binding setter owns the section transaction,
                        // so the highlight and the detail transition stay in sync.
                        selection = section
                    } label: {
                        ZStack(alignment: .leading) {
                            if selection == section {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(section.tint.opacity(0.16))
                                    .matchedGeometryEffect(id: "sidebarSelection", in: namespace)
                            }
                            SidebarRow(section: section, isSelected: selection == section)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == section ? .isSelected : [])
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                openWindow(id: SystemStatusWindow.id)
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(KBTheme.brandGradient)
                            .frame(width: 34, height: 34)
                            .shadow(color: Color.blue.opacity(0.3), radius: 5, y: 2)
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: "kancerbero")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                        Text("System Monitor")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("System status and background service setup")
            .accessibilityLabel("Kancerbero, open System status")

            Spacer()
            LiveStatusView(status: model.liveStatus)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button {
                openWindow(id: SystemStatusWindow.id)
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(filter.filterStatusTint)
                        .frame(width: 6, height: 6)
                    Text(filter.filterSidebarLabel)
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(width: 190, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(filter.filterStatusHelp)
            .accessibilityLabel("Network filter: \(filter.filterHealth.systemValue)")
            .accessibilityHint("Opens the System status window")

            Button {
                openWindow(id: SystemStatusWindow.id)
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusTint)
                        .frame(width: 6, height: 6)
                    Text(daemonStatusText)
                        .font(.system(size: 10, weight: .medium))
                    Image(systemName: "info.circle")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("System status and background service setup")
            .accessibilityLabel(daemonAccessibilityLabel)
            .accessibilityHint("Opens the System status window with the background service and permission checklist")

            if model.privcheck >= 0 {
                HStack(spacing: 6) {
                    Circle()
                        .fill(model.trafficAccessTint)
                        .frame(width: 6, height: 6)
                    Text(model.trafficAccessLabel)
                        .font(.system(size: 10, weight: .medium))
                        .frame(width: 130, alignment: .leading)
                }
                .help(model.trafficAccessHelp)
                .accessibilityLabel(model.trafficAccessHelp)
            }
            if let error = model.lastError {
                Text(error)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }
            if let error = model.serviceError {
                Text(error)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }
            Text("Updated \(KBFormat.time(model.lastUpdate))")
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var daemonStatusText: String {
        guard model.usingDaemon else {
            return String(localized: "Local mode", comment: "Sidebar footer")
        }
        return model.daemonIsRoot
            ? String(localized: "Daemon connected (root)", comment: "Sidebar footer")
            : String(localized: "Daemon connected (user)", comment: "Sidebar footer")
    }

    private var daemonAccessibilityLabel: String {
        guard model.usingDaemon else {
            return String(localized: "System status: local mode", comment: "Sidebar accessibility label")
        }
        return model.daemonIsRoot
            ? String(localized: "System status: daemon connected as root", comment: "Sidebar accessibility label")
            : String(localized: "System status: daemon connected without root", comment: "Sidebar accessibility label")
    }

    private var statusTint: Color {
        if model.usingDaemon {
            return model.daemonIsRoot ? .green : .orange
        }
        return .orange
    }
}

private struct SidebarSettingsButton: View {
    @Environment(\.openWindow) private var openWindow
    @State private var hovering = false

    var body: some View {
        Button {
            openWindow(id: SettingsWindow.id)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "gearshape")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 22, height: 22)
                Text(verbatim: "Settings")
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(hovering ? Color.primary : Color.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.08 : 0))
            }
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { value in
            withAnimation(.easeOut(duration: 0.12)) { hovering = value }
        }
        .help(Text(verbatim: "Open Settings"))
        .accessibilityLabel(Text(verbatim: "Settings"))
        .accessibilityHint("Opens the Kancerbero settings window")
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }
}

private struct SidebarRow: View {
    let section: AppSection
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: section.systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(KBTheme.gradient(section.tint))
                        .shadow(color: section.tint.opacity(0.25), radius: 3, y: 1)
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(section.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                Text(section.subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
        }
    }
}
