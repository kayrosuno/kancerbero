import SwiftUI
import KancerberoCore

/// Energy dashboard: battery state,
/// per-process energy and idle wake-ups, sleep assertions, and the process
/// list ordered by energy.
struct EnergyView: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui

    private let energyTint = Color(red: 0.95, green: 0.72, blue: 0.20)
    private let wakeupTint = KBTheme.uploadTint
    private let batteryTint = Color(red: 0.20, green: 0.72, blue: 0.52)

    @State private var showBatteryDetails = false
    @State private var showEnergyDetails = false
    @State private var showWakeupsDetails = false

    var body: some View {
        let summary = EnergySummary(rows: model.cpuProcessRows)
        return VStack(spacing: 14) {
            CollapsibleSectionHeader(
                section: .energy,
                title: "Energy",
                subtitle: "Battery, energy and wake-ups"
            )

            VStack(spacing: 14) {
                if !ui.cardsCollapsed(for: .energy) {
                    topGroups(summary)
                        .frame(height: KBTheme.cardStripHeight)
                        .transition(.opacity)
                }
                processCard
                    .frame(maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, KBTheme.contentPadding)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Top strip

    private func topGroups(_ summary: EnergySummary) -> some View {
        HStack(alignment: .top, spacing: 14) {
            batteryCard
                .frame(maxWidth: .infinity)

            energyCard(summary)
                .frame(maxWidth: .infinity)

            wakeupsCard(summary)
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: Self.cardMaxWidth * 3 + 28, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Three equal cards, capped at the Battery card's natural width.
    private static let cardMaxWidth: CGFloat = 260

    private var batteryCard: some View {
        Button {
            openBatteryDetails()
        } label: {
            batteryCardContent
                .hoverHelpPopover("Battery charge and power source. Click to see more details.",
                                  isEnabled: !showBatteryDetails,
                                  onActivate: openBatteryDetails)
        }
        .buttonStyle(.plain)
        .delayedPopover(isPresented: $showBatteryDetails, arrowEdge: .bottom) {
            batteryDetails
                .padding(16)
                .frame(width: 460)
        }
    }

    private func openBatteryDetails() {
        showBatteryDetails = true
        model.refreshBatteryChargeGraph(force: true)
    }

    private var batteryCardContent: some View {
        let power = model.hostMetrics?.power
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("Battery")
                    .font(.system(size: 12, weight: .semibold))
                if power?.isPluggedIn == true {
                    Image(systemName: "powerplug.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let power {
                    Text(powerLabel(power))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(batteryTintFor(power))
                }
            }

            if let power, power.hasBattery {
                HStack(alignment: .center, spacing: 8) {
                    Text(power.chargePercent.map { "\($0)%" } ?? "—")
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)

                    timeOnPowerLine(power)
                    Spacer(minLength: 0)
                }

                if let graph = model.batteryChargeGraph,
                   !graph.chargeLevels.isEmpty {
                    ChartWithTimeAxis(span: 12 * 3600) {
                        BatteryChargeChart(graph: graph)
                    }
                    .frame(maxHeight: .infinity)
                    .layoutPriority(1)
                } else {
                    CapacityBar(fraction: power.chargeFraction,
                                tint: batteryTintFor(power),
                                height: 10)
                }

                HStack(alignment: .top, spacing: 12) {
                    metric("Power source", power.source ?? "—")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    metric("Time remaining", timeRemainingText(power))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text("No battery")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                Text("This Mac runs on AC power.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardHighlight(batteryTint)
    }

    private func energyCard(_ summary: EnergySummary) -> some View {
        Button {
            openEnergyDetails()
        } label: {
            energyCardContent(summary)
                .hoverHelpPopover("Energy history and top processes. Click to see more details.",
                                  isEnabled: !showEnergyDetails,
                                  onActivate: openEnergyDetails)
        }
        .buttonStyle(.plain)
        .delayedPopover(isPresented: $showEnergyDetails, arrowEdge: .bottom) {
            energyDetails(summary)
                .padding(16)
                .frame(width: 560)
        }
    }

    private func openEnergyDetails() {
        showEnergyDetails = true
    }

    private func energyCardContent(_ summary: EnergySummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Energy")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(String(format: "%.2f W", summary.totalEnergy))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Text(String(format: "%.2f W", summary.totalEnergy))
                .font(.system(size: 28, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)

            Text(summary.topEnergyProcess.map {
                "Top: \($0.commandText) · \($0.energyText)"
            } ?? "No process energy yet")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(summary.topEnergyProcess?.process.path
                      ?? String(localized: "Energy history", comment: "Energy help"))

            if model.energyUsageHistory.count > 1 {
                ChartWithTimeAxis(span: model.interval * 60) {
                    Sparkline(values: model.energyUsageHistory, tint: energyTint)
                }
                .frame(maxHeight: .infinity)
            } else {
                Color.clear.frame(maxHeight: .infinity)
            }

            Text("Session total of visible processes")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardHighlight(energyTint)
    }

    private func wakeupsCard(_ summary: EnergySummary) -> some View {
        Button {
            openWakeupsDetails()
        } label: {
            wakeupsCardContent(summary)
                .hoverHelpPopover("Idle wake-ups and top processes. Click to see more details.",
                                  isEnabled: !showWakeupsDetails,
                                  onActivate: openWakeupsDetails)
        }
        .buttonStyle(.plain)
        .delayedPopover(isPresented: $showWakeupsDetails, arrowEdge: .bottom) {
            wakeupsDetails(summary)
                .padding(16)
                .frame(width: 460)
        }
    }

    private func openWakeupsDetails() {
        showWakeupsDetails = true
    }

    private func wakeupsCardContent(_ summary: EnergySummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Idle wake-ups")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(String(format: "%.0f/s", summary.totalWakeups))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Text(String(format: "%.0f/s", summary.totalWakeups))
                .font(.system(size: 28, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)

            Text(summary.topWakeupProcess.map {
                "Top: \($0.commandText) · \($0.wakeupsText)"
            } ?? "No wake-up data yet")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(summary.topWakeupProcess?.process.path
                      ?? String(localized: "Idle wake-ups", comment: "Energy help"))

            if model.wakeupHistory.count > 1 {
                ChartWithTimeAxis(span: model.interval * 60) {
                    Sparkline(values: model.wakeupHistory, tint: wakeupTint)
                }
                .frame(maxHeight: .infinity)
            } else {
                Color.clear.frame(maxHeight: .infinity)
            }

            Text("Interrupt + package idle wake-ups")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardHighlight(wakeupTint)
    }

    private func metric(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    // MARK: - Derived values

    /// One filter/sort pass per render for the cards and detail popovers.
    private struct EnergySummary {
        let totalEnergy: Double
        let totalWakeups: Double
        let topEnergyProcesses: [CPUProcessRow]
        let topWakeupProcesses: [CPUProcessRow]

        var topEnergyProcess: CPUProcessRow? { topEnergyProcesses.first }
        var topWakeupProcess: CPUProcessRow? { topWakeupProcesses.first }

        init(rows: [CPUProcessRow]) {
            totalEnergy = rows.reduce(0) { $0 + ($1.energyWatts ?? 0) }
            totalWakeups = rows.reduce(0) { $0 + ($1.wakeupsPerSecond ?? 0) }
            topEnergyProcesses = Array(rows
                .filter { ($0.energyWatts ?? 0) > 0 }
                .sorted {
                    let lhs = $0.energyWatts ?? 0
                    let rhs = $1.energyWatts ?? 0
                    if lhs == rhs {
                        return $0.commandText.localizedStandardCompare($1.commandText) == .orderedAscending
                    }
                    return lhs > rhs
                }
                .prefix(5))
            topWakeupProcesses = Array(rows
                .filter { ($0.wakeupsPerSecond ?? 0) > 0 }
                .sorted {
                    let lhs = $0.wakeupsPerSecond ?? 0
                    let rhs = $1.wakeupsPerSecond ?? 0
                    if lhs == rhs {
                        return $0.commandText.localizedStandardCompare($1.commandText) == .orderedAscending
                    }
                    return lhs > rhs
                }
                .prefix(5))
        }
    }

    private func energyShareText(_ row: CPUProcessRow, totalEnergy: Double) -> String {
        guard totalEnergy > 0, let watts = row.energyWatts else { return "—" }
        return String(format: "%.0f%%", min(100, watts / totalEnergy * 100))
    }

    private func wakeupShareText(_ row: CPUProcessRow, totalWakeups: Double) -> String {
        guard totalWakeups > 0, let rate = row.wakeupsPerSecond else { return "—" }
        return String(format: "%.0f%%", min(100, rate / totalWakeups * 100))
    }

    private func processShareRow(_ row: CPUProcessRow,
                                 detail: String,
                                 share: String) -> some View {
        HStack(spacing: 8) {
            Text(row.commandText)
                .font(.system(size: 11))
                .lineLimit(1)
                .truncationMode(.middle)
                .help(row.process.path.isEmpty ? row.commandText : row.process.path)
            Spacer(minLength: 4)
            Text(detail)
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
            Text(share)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 42, alignment: .trailing)
        }
    }

    private func powerLabel(_ power: KBPowerStats) -> String {
        if power.isCharging { return String(localized: "Charging", comment: "Power state") }
        if power.isCharged { return String(localized: "Charged", comment: "Power state") }
        return power.isPluggedIn
            ? String(localized: "AC power", comment: "Power state")
            : String(localized: "On battery", comment: "Power state")
    }

    private func timeRemainingText(_ power: KBPowerStats) -> String {
        if power.isCharged { return String(localized: "Fully charged", comment: "Power estimate") }
        if power.isCharging {
            guard let minutes = power.timeRemainingMinutes else {
                return String(localized: "Calculating…", comment: "Power estimate")
            }
            return String(localized: "Full in \(minutes / 60)h \(minutes % 60)m", comment: "Power estimate")
        }
        guard let minutes = power.timeRemainingMinutes else { return "—" }
        return String(localized: "\(minutes / 60)h \(minutes % 60)m left", comment: "Power estimate")
    }

    /// How long the Mac has been on its current power source
    private var timeOnPower: (label: String, value: String)? {
        guard let graph = model.batteryChargeGraph,
              !graph.onAC.isEmpty,
              graph.onAC.count == graph.stateTimes.count else { return nil }
        let entries = zip(graph.stateTimes, graph.onAC).sorted { $0.0 > $1.0 }
        guard let current = entries.last else { return nil }
        var start = current.0
        for entry in entries.reversed() {
            guard entry.1 == current.1 else { break }
            start = entry.0
        }
        let total = Int(max(0, start))
        return (current.1
                    ? String(localized: "Time on AC", comment: "Power source duration")
                    : String(localized: "Time on Battery", comment: "Power source duration"),
                "\(total / 3600)h \((total % 3600) / 60)m")
    }

    private func timeOnPowerLine(_ power: KBPowerStats) -> some View {
        let info = timeOnPower
        let label = info?.label
            ?? (power.isPluggedIn
                ? String(localized: "Time on AC", comment: "Power source duration")
                : String(localized: "Time on Battery", comment: "Power source duration"))
        let value = info?.value ?? "—"
        return HStack(spacing: 4) {
            Text(label)
                .foregroundStyle(.secondary)
            Text(value)
                .fontWeight(.semibold)
                .monospacedDigit()
        }
        .font(.system(size: 9))
        .lineLimit(1)
    }

    private func batteryTintFor(_ power: KBPowerStats) -> Color {
        if power.isCharging || power.isCharged { return batteryTint }
        guard let charge = power.chargePercent else { return .secondary }
        if charge <= 10 { return .red }
        if charge <= 20 { return .yellow }
        return batteryTint
    }

    // MARK: - Popover details

    private var batteryDetails: some View {
        let power = model.hostMetrics?.power
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Battery")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                if let power {
                    Text(powerLabel(power))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(batteryTintFor(power))
                }
            }

            if let power, power.hasBattery {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(power.chargePercent.map { "\($0)%" } ?? "—")
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text(power.isPluggedIn
                         ? LocalizedStringKey("Plugged in")
                         : LocalizedStringKey("On battery"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                timeOnPowerLine(power)

                if let graph = model.batteryChargeGraph,
                   !graph.chargeLevels.isEmpty {
                    BatteryChargeChart(graph: graph)
                        .frame(height: 180)
                } else {
                    CapacityBar(fraction: power.chargeFraction,
                                tint: batteryTintFor(power),
                                height: 14)
                }

                HStack(alignment: .top, spacing: 28) {
                    metric("Power source", power.source ?? "—")
                    metric("Time remaining", timeRemainingText(power))
                    Spacer(minLength: 0)
                }

                Divider().opacity(0.4)

                Text("Charge and time estimates come from IOKit power sources. The estimate reads “Calculating…” until macOS has enough samples.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if power != nil {
                Text("No battery")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                Text("This Mac runs on AC power.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                Text("Waiting for power metrics…")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func energyDetails(_ summary: EnergySummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Energy")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Text("\(model.energyUsageHistory.count) samples")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Text(String(format: "%.2f W", summary.totalEnergy))
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .monospacedDigit()

            if model.energyUsageHistory.count > 1 {
                Sparkline(values: model.energyUsageHistory, tint: energyTint)
                    .frame(height: 200)
            } else {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.secondary.opacity(0.15))
                    .frame(height: 200)
                    .overlay {
                        Text("Collecting samples…")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
            }

            Divider().opacity(0.4)

            Text("Top processes by energy")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)

            let rows = summary.topEnergyProcesses
            if rows.isEmpty {
                Text("No per-process energy reported yet.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 5) {
                    ForEach(rows) { row in
                        processShareRow(row,
                                        detail: row.energyText,
                                        share: energyShareText(row,
                                                               totalEnergy: summary.totalEnergy))
                    }
                }
            }

            Text("Session total of visible processes.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    private func wakeupsDetails(_ summary: EnergySummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Idle wake-ups")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Text("\(model.wakeupHistory.count) samples")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Text(String(format: "%.0f/s", summary.totalWakeups))
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .monospacedDigit()

            if model.wakeupHistory.count > 1 {
                Sparkline(values: model.wakeupHistory, tint: wakeupTint)
                    .frame(height: 180)
            } else {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.secondary.opacity(0.15))
                    .frame(height: 180)
                    .overlay {
                        Text("Collecting samples…")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
            }

            Divider().opacity(0.4)

            Text("Top processes by wake-ups")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)

            let rows = summary.topWakeupProcesses
            if rows.isEmpty {
                Text("No per-process wake-up data yet.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 5) {
                    ForEach(rows) { row in
                        processShareRow(row,
                                        detail: row.wakeupsText,
                                        share: wakeupShareText(row,
                                                               totalWakeups: summary.totalWakeups))
                    }
                }
            }

            Text("Interrupt + package idle wake-ups.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Processes

    private var processCard: some View {
        EnergyProcessTable(rows: model.processTableRows)
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                RoundedRectangle(cornerRadius: KBTheme.cardRadius, style: .continuous)
                    .fill(.regularMaterial)
            }
            .overlay {
                RoundedRectangle(cornerRadius: KBTheme.cardRadius, style: .continuous)
                    .strokeBorder(.quaternary.opacity(0.5), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.06), radius: 10, y: 4)
    }
}
