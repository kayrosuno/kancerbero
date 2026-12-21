import Foundation
import SwiftUI
import KancerberoCore

struct StatusBar: View {
    let section: AppSection
    @Environment(AppModel.self) private var model
    @Environment(DiskModel.self) private var disk
    @Environment(ApplicationsModel.self) private var applications
    @Environment(HomebrewModel.self) private var homebrew
    @Environment(FilterModel.self) private var filter
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(KBPreferences.statusBarTextAnimationsKey)
    private var statusBarTextAnimations = KBPreferences.statusBarTextAnimationsDefault
    @AppStorage(KBPreferences.diskUnitSystemKey)
    private var storedDiskUnits = KBPreferences.diskUnitSystemDefault
    @AppStorage("applicationsTab")
    private var applicationsTabRaw = ApplicationsTab.inventory.rawValue

    private var applicationsTab: ApplicationsTab {
        ApplicationsTab.fromCommandLine()
            ?? ApplicationsTab(rawValue: applicationsTabRaw)
            ?? .inventory
    }

    private var diskUnits: KBByteUnitSystem {
        KBByteUnitSystem.fromCommandLine()
            ?? KBByteUnitSystem(rawValue: storedDiskUnits)
            ?? .decimal
    }

    var body: some View {
        HStack(spacing: 14) {
            metrics
            Spacer()
            globalStatus
        }
        .font(.system(size: 11))
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(.regularMaterial)
        .animation(barAnimation, value: model.systemRates.rxBytesPerSecond)
    }

    private var barAnimation: Animation? {
        KBPreferences.enabled(stored: statusBarTextAnimations, reduceMotion: reduceMotion)
            ? .snappy(duration: 0.25)
            : nil
    }

    /// Fixed-width slot so a changing value never shifts the neighbouring
    /// components. Digits are monospaced so the value itself does not jitter.
    private func slot(_ text: LocalizedStringKey, width: CGFloat) -> some View {
        slot(Text(text), width: width)
    }

    private func slot(verbatim text: String, width: CGFloat) -> some View {
        slot(Text(verbatim: text), width: width)
    }

    private func slot(_ text: Text, width: CGFloat) -> some View {
        text
            .monospacedDigit()
            .lineLimit(1)
            .frame(width: width, alignment: .leading)
            .contentTransition(textTransition)
    }

    private var textTransition: ContentTransition {
        KBPreferences.enabled(stored: statusBarTextAnimations, reduceMotion: reduceMotion)
            ? .numericText()
            : .identity
    }

    @ViewBuilder
    private var metrics: some View {
        switch section {
        case .networking:
            LiveStatusView(status: model.liveStatus)
            slot("\(model.processInventory.count) networked processes", width: 165)
            slot("\(model.sources.count) connections", width: 120)
            slot("RX \(KBFormat.bitRate(model.systemRates.rxBytesPerSecond))", width: 100)
            slot("TX \(KBFormat.bitRate(model.systemRates.txBytesPerSecond))", width: 100)

        case .disk:
            LiveStatusView(status: diskLiveStatus)
            slot("\(DiskMetrics.physicalDiskCount(disk.inventory)) disks", width: 80)
            slot("\(DiskMetrics.mountedVolumeCount(disk.inventory)) volumes", width: 90)
            slot("\(KBFormat.bytes(DiskMetrics.capacityBytes(disk.inventory), units: diskUnits)) total", width: 100)
            slot("\(KBFormat.bytes(DiskMetrics.freeBytes(disk.inventory), units: diskUnits)) free", width: 95)
            if disk.isScanning {
                ProgressView().controlSize(.mini)
                slot("Scanning \(KBFormat.compactCount(disk.scanProgress?.files ?? 0)) files",
                     width: 150)
            } else if let snapshot = disk.scanSnapshot {
                slot("Scanned \(KBFormat.bytes(snapshot.root.allocatedBytes, units: diskUnits))", width: 115)
            }

        case .daemons:
            let entries = model.daemonEntries
            LiveStatusView(status: daemonsLiveStatus)
            slot("\(entries.count) services", width: 90)
            slot("\(entries.filter { $0.service.state == .running }.count) running", width: 90)
            slot("\(entries.filter { $0.service.state == .stopped }.count) stopped", width: 90)
            slot("\(entries.filter { $0.service.state == .disabled }.count) disabled", width: 95)
            if model.daemonActionInFlight {
                ProgressView().controlSize(.mini)
            }
            if let error = model.daemonServicesError {
                Text(error)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                    .help(error)
            }

        case .cpu:
            LiveStatusView(status: cpuLiveStatus)
            if let cpu = model.hostMetrics?.cpu {
                slot("\(cpu.coreCount) cores", width: 70)
                slot("CPU \(KBFormat.usagePercent(cpu.totalUsagePercent))", width: 90)
                slot("Load \(KBFormat.load(cpu.load1))", width: 85)
                if cpu.threadsRestricted > 0 {
                    Text("partial")
                        .foregroundStyle(.orange)
                        .help("\(cpu.threadsRestricted) processes belong to another user; install the root daemon for their CPU and memory counters.")
                }
            } else {
                Text("Waiting for CPU metrics…")
                    .foregroundStyle(.secondary)
            }
            if let memory = model.hostMetrics?.memory {
                slot("\(KBFormat.bytes(memory.usedBytes)) / \(KBFormat.bytes(memory.totalBytes))",
                     width: 135)
            }

        case .memory:
            LiveStatusView(status: memoryLiveStatus)
            if let memory = model.hostMetrics?.memory {
                slot("\(KBFormat.bytes(memory.activityMonitorUsedBytes)) / \(KBFormat.bytes(memory.totalBytes))",
                     width: 150)
                slot("Pressure \(memory.pressureLabel)", width: 95)
                slot("Cached \(KBFormat.bytes(memory.cachedFileBytes))", width: 120)
                slot("Swap \(KBFormat.bytes(memory.swapUsedBytes))", width: 110)
            } else {
                Text("Waiting for memory metrics…")
                    .foregroundStyle(.secondary)
            }

        case .energy:
            LiveStatusView(status: energyLiveStatus)
            if let power = model.hostMetrics?.power {
                let charge = power.chargePercent.map { "\($0)%" } ?? "—"
                slot(verbatim: power.hasBattery
                     ? String(localized: "Battery \(charge)", comment: "Status bar")
                     : String(localized: "No battery", comment: "Status bar"),
                     width: 100)
                slot(verbatim: power.isCharging
                     ? String(localized: "Charging", comment: "Status bar")
                     : power.isPluggedIn
                         ? String(localized: "AC power", comment: "Status bar")
                         : String(localized: "On battery", comment: "Status bar"),
                     width: 80)
                if let minutes = power.timeRemainingMinutes {
                    let clock = "\(minutes / 60):\(String(format: "%02d", minutes % 60))"
                    slot(verbatim: String(localized: "\(clock) left", comment: "Status bar"),
                         width: 90)
                }
            } else {
                slot("Power —", width: 100)
            }
            slot(verbatim: String(localized: "Energy \(String(format: "%.1f", energyWatts)) W",
                                  comment: "Status bar"), width: 100)
            slot(verbatim: String(localized: "Wakeups \(String(format: "%.0f", wakeupsPerSecond))/s",
                                  comment: "Status bar"), width: 105)

        case .applications:
            if applicationsTab == .homebrew {
                slot("\(homebrew.formulaCount) formulae", width: 110)
                slot("\(homebrew.caskCount) casks", width: 80)
                if let selected = homebrew.selectedPackage {
                    slot(verbatim: selected.displayName, width: 160)
                }
                if homebrew.isRefreshing || homebrew.isEstimatingSizes {
                    ProgressView().controlSize(.mini)
                }
            } else {
                slot("\(applications.applicationCount) apps", width: 80)
                slot("\(applications.extensionCount) widgets/plugins", width: 145)
                if applications.selectedBundle != nil {
                    slot("Selected \(KBFormat.bytes(applications.selectedBytes))", width: 130)
                }
                if applications.isScanning || applications.isTrashing ||
                    applications.isScanningLeftovers {
                    ProgressView().controlSize(.mini)
                }
            }
        }
    }

    private var energyWatts: Double {
        model.processes.reduce(0) { $0 + ($1.usage?.energyWatts ?? 0) }
    }

    private var wakeupsPerSecond: Double {
        model.processes.reduce(0) { $0 + ($1.usage?.wakeupsPerSecond ?? 0) }
    }

    private var globalStatus: some View {
        HStack(spacing: 14) {
            if filter.blockAllNewConnections {
                if filter.blockAllNeedsExtensionUpdate {
                    chip(label: Text("Block outdated"),
                         textWidth: 82,
                         icon: "exclamationmark.triangle.fill",
                         tint: .orange,
                         help: Text("The running filter extension is an older build and is not enforcing the block. Reinstall or reactivate it."),
                         accessibilityLabel: Text("Block all new connections requested, filter extension out of date"))
                } else {
                    let active = filter.filterHealth == .running
                    chip(label: Text(active
                                     ? LocalizedStringKey("Blocking")
                                     : LocalizedStringKey("Block armed")),
                         textWidth: 82,
                         icon: "hand.raised.fill",
                         tint: active ? KBTheme.approvalDenyTint : Color.orange,
                         help: Text(active
                                    ? LocalizedStringKey("All new network connections are being denied.")
                                    : LocalizedStringKey("Block-all is armed, but the filter extension is not running. It applies when the filter starts.")),
                         accessibilityLabel: Text(active
                                                  ? LocalizedStringKey("Blocking all new network connections")
                                                  : LocalizedStringKey("Block all new connections armed")))
                }
            }

            chip(label: Text(verbatim: filter.filterStatusLabel),
                 textWidth: 64,
                 icon: "shield.lefthalf.filled",
                 tint: filter.filterStatusTint,
                 help: Text(verbatim: filter.filterStatusHelp),
                 accessibilityLabel: Text(verbatim: String(localized: "Network filter: \(filter.filterHealth.systemValue)", comment: "Status bar accessibility label")))

            chip(label: Text(verbatim: daemonLabel),
                 textWidth: 74,
                 icon: "info.circle",
                 tint: statusTint,
                 help: Text(verbatim: daemonHelp),
                 accessibilityLabel: Text(verbatim: daemonHelp))

            if model.privcheck >= 0 {
                chip(label: Text(verbatim: model.trafficAccessShortLabel),
                     textWidth: nil,
                     icon: "network",
                     tint: model.trafficAccessTint,
                     help: Text(verbatim: model.trafficAccessHelp),
                     accessibilityLabel: Text(verbatim: model.trafficAccessLabel))
            }
            if let error = model.lastError {
                Text(error)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }
            slot(verbatim: updatedLabel, width: 130)
                .foregroundStyle(.secondary)
        }
    }

    /// Capsule chip with a fixed text width so state changes do not shift the
    /// rest of the bar. Opens the System status window.
    private func chip(label: Text,
                      textWidth: CGFloat?,
                      icon: String,
                      tint: Color,
                      help: Text,
                      accessibilityLabel: Text) -> some View {
        Button {
            openWindow(id: SystemStatusWindow.id)
        } label: {
            HStack(spacing: 4) {
                label
                    .lineLimit(1)
                    .fixedSize(horizontal: textWidth == nil, vertical: false)
                    .frame(width: textWidth, alignment: .leading)
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .semibold))
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background {
                Capsule().fill(tint.opacity(0.14))
            }
            .foregroundStyle(tint)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("Opens the System status window")
    }

    private var daemonLabel: String {
        guard model.usingDaemon else {
            return String(localized: "Local", comment: "Status bar daemon mode")
        }
        return model.daemonIsRoot
            ? String(localized: "Daemon root", comment: "Status bar daemon mode")
            : String(localized: "Daemon user", comment: "Status bar daemon mode")
    }

    private var daemonHelp: String {
        guard model.usingDaemon else {
            return String(localized: "System status: local mode", comment: "Status bar help")
        }
        return model.daemonIsRoot
            ? String(localized: "System status: daemon connected as root", comment: "Status bar help")
            : String(localized: "System status: daemon connected without root", comment: "Status bar help")
    }

    private var statusTint: Color {
        if model.usingDaemon {
            return model.daemonIsRoot ? .green : .orange
        }
        return .orange
    }

    private var updatedLabel: String {
        let waiting = String(localized: "Waiting…", comment: "Status bar")
        switch section {
        case .networking:
            return model.lastUpdate.map { String(localized: "Updated \(KBFormat.time($0))", comment: "Status bar") } ?? waiting
        case .disk:
            let date = [disk.inventory?.generatedAt, disk.scanSnapshot?.generatedAt]
                .compactMap { $0 }
                .max()
            return date.map { String(localized: "Updated \(KBFormat.time($0))", comment: "Status bar") } ?? waiting
        case .daemons:
            return model.daemonLastUpdate.map { String(localized: "Updated \(KBFormat.time($0))", comment: "Status bar") } ?? waiting
        case .cpu:
            return model.lastUpdate.map { String(localized: "Updated \(KBFormat.time($0))", comment: "Status bar") } ?? waiting
        case .memory:
            return model.lastUpdate.map { String(localized: "Updated \(KBFormat.time($0))", comment: "Status bar") } ?? waiting
        case .energy:
            return model.lastUpdate.map { String(localized: "Updated \(KBFormat.time($0))", comment: "Status bar") } ?? waiting
        case .applications:
            if applicationsTab == .homebrew {
                if let lastRefresh = homebrew.lastRefresh {
                    return String(localized: "Updated \(KBFormat.time(lastRefresh))", comment: "Status bar")
                }
                return homebrew.isRefreshing
                    ? String(localized: "Reading Homebrew…", comment: "Status bar")
                    : waiting
            }
            return applications.generatedAt.map { String(localized: "Updated \(KBFormat.time($0))", comment: "Status bar") } ?? waiting
        }
    }

    private var isDaemonsLive: Bool {
        guard let date = model.daemonLastUpdate else { return false }
        return Date().timeIntervalSince(date) < 15 && model.daemonServicesError == nil
    }

    private var diskLiveStatus: LiveStatus {
        if disk.inventoryError != nil { return .unavailable }
        if disk.inventory == nil && disk.isLoadingInventory { return .loading }
        if model.isPaused { return .paused }
        if disk.inventory == nil { return .unavailable }
        return model.isLive ? .live : .paused
    }

    private var daemonsLiveStatus: LiveStatus {
        if model.daemonServicesError != nil { return .unavailable }
        if model.isPaused { return .paused }
        return isDaemonsLive ? .live : .paused
    }

    private var cpuLiveStatus: LiveStatus {
        if model.isPaused { return .paused }
        guard model.hostMetrics?.cpu != nil else { return .unavailable }
        return model.isLive ? .live : .paused
    }

    private var memoryLiveStatus: LiveStatus {
        if model.isPaused { return .paused }
        guard model.hostMetrics?.memory != nil else { return .unavailable }
        return model.isLive ? .live : .paused
    }

    private var energyLiveStatus: LiveStatus {
        if model.isPaused { return .paused }
        guard model.hostMetrics?.power != nil else { return .unavailable }
        return model.isLive ? .live : .paused
    }
}
