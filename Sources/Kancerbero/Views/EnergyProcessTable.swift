import SwiftUI
import KancerberoCore

/// Process list for the Energy tab: per-process energy rate, its share of the
/// busiest process, idle wake-ups and sleep assertions.
struct EnergyProcessTable: View {
    let rows: [CPUProcessRow]

    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    @Environment(\.openWindow) private var openWindow
    @State private var killConfirmation: ProcessKillConfirmation?

    private var selection: Binding<KBProcessKey?> {
        Binding(
            get: { ui.energy.selectedProcess },
            set: { ui.energy.selectedProcess = $0 }
        )
    }

    private var sortOrder: Binding<[KeyPathComparator<CPUProcessRow>]> {
        Binding(
            get: { ui.energy.processSortOrder },
            set: { ui.energy.processSortOrder = $0 }
        )
    }

    private var search: Binding<String> {
        Binding(
            get: { ui.energy.search },
            set: { ui.energy.search = $0 }
        )
    }

    private var displayRows: [CPUProcessRow] {
        let filtered = rows.filter { $0.matches(ui.energy.search, userNames: model.userNames) }
        if ui.energy.processSortOrder.isEmpty {
            return filtered.sorted { $0.energySortValue > $1.energySortValue }
        }
        return filtered.sorted(using: ui.energy.processSortOrder)
    }

    var body: some View {
        let visibleRows = displayRows
        let maxEnergy = max(visibleRows.map { $0.energyWatts ?? 0 }.max() ?? 0, 0.000_001)
        return VStack(spacing: 8) {
            HStack(spacing: 10) {
                TextField("Filter processes", text: search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                Text("\(visibleRows.count) of \(rows.count)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .frame(width: 80, alignment: .leading)
                Spacer().frame(width: 4)

                Button("Inspect Selected") {
                    inspect(selectedRow?.process)
                }
                .disabled(selectedRow == nil)

                Spacer()

                if !model.usingDaemon && !model.isRoot {
                    Text("your processes only")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                        .help("macOS exposes other users' processes only through the root daemon.")
                }


                ColumnGuideButton(entries: energyColumnGuide)
            }

            Table(visibleRows, selection: selection, sortOrder: sortOrder) {
                commandColumn
                pidColumn
                userColumn
                energyColumn
                impactColumn(maxEnergy: maxEnergy)
                wakeupsColumn
                cpuColumn
                gpuColumn
                memoryColumn
                sleepColumn
            }
            .background(FixedProcessRowHeight())
            .contextMenu(forSelectionType: KBProcessKey.self) { keys in
                if let key = keys.first, let row = rows.first(where: { $0.id == key }) {
                    Button("Inspect \(row.commandText)") {
                        inspect(row.process)
                    }
                    Divider()
                    processKillMenuButton(process: row.process, model: model,
                                          confirmation: $killConfirmation)
                }
            } primaryAction: { keys in
                if let key = keys.first, let row = rows.first(where: { $0.id == key }) {
                    inspect(row.process)
                }
            }
        }
        .processKillConfirmation($killConfirmation)
        .onChange(of: rows.map(\.id), initial: true) { _, ids in
            if let pid = ui.energy.pendingSelectionPID {
                if let row = rows.first(where: { $0.process.pid == pid }) {
                    ui.energy.selectedProcess = row.id
                }
                ui.energy.pendingSelectionPID = nil
            }
            guard let selected = ui.energy.selectedProcess,
                  !ids.contains(selected) else { return }
            ui.energy.selectedProcess = nil
        }
    }

    private var energyColumnGuide: [ColumnGuideEntry] {
        [
            ColumnGuideEntry(name: "PID", detail: "Process identifier."),
            ColumnGuideEntry(name: "USER", detail: "User that owns the process."),
            ColumnGuideEntry(name: "Energy", detail: "Energy rate attributed to the process over the sample interval."),
            ColumnGuideEntry(name: "Impact", detail: "Energy relative to the busiest process in this list."),
            ColumnGuideEntry(name: "Wake-ups", detail: "Interrupt and package idle wake-ups per second."),
            ColumnGuideEntry(name: "CPU%", detail: "CPU usage over the sample interval; 100% is one core."),
            ColumnGuideEntry(name: "%GPU", detail: "GPU busy time over the sample interval (IOAccelerator AppUsage)."),
            ColumnGuideEntry(name: "Mem %", detail: "Resident memory as a percentage of physical RAM."),
            ColumnGuideEntry(name: "Preventing Sleep", detail: "The process holds a sleep-prevention assertion."),
        ]
    }

    // MARK: - Columns

    private var commandColumn: some TableColumnContent<CPUProcessRow,
                                                      KeyPathComparator<CPUProcessRow>> {
        TableColumn("Command", value: \.commandSortValue) { row in
            Text(row.commandText)
                .lineLimit(1)
                .help(row.process.path.isEmpty ? row.commandText : row.process.path)
        }
        .width(min: 130, ideal: 210)
    }

    private var energyColumn: some TableColumnContent<CPUProcessRow,
                                                      KeyPathComparator<CPUProcessRow>> {
        TableColumn("Energy", value: \.energySortValue) { row in
            Text(row.energyText)
                .monospacedDigit()
                .foregroundStyle(row.energyWatts != nil ? .primary : .secondary)
        }
        .width(min: 62, ideal: 74)
    }

    private func impactColumn(maxEnergy: Double) -> some TableColumnContent<CPUProcessRow,
                                                                             KeyPathComparator<CPUProcessRow>> {
        TableColumn("Impact", value: \.energySortValue) { row in
            Text(impactText(row, maxEnergy: maxEnergy))
                .monospacedDigit()
                .foregroundStyle(impactColor(row, maxEnergy: maxEnergy))
                .help("Energy relative to the busiest process in this list")
        }
        .width(min: 54, ideal: 64)
    }

    private var wakeupsColumn: some TableColumnContent<CPUProcessRow,
                                                       KeyPathComparator<CPUProcessRow>> {
        TableColumn("Wake-ups", value: \.wakeupSortValue) { row in
            Text(row.wakeupsText)
                .monospacedDigit()
        }
        .width(min: 62, ideal: 74)
    }

    private var cpuColumn: some TableColumnContent<CPUProcessRow,
                                                   KeyPathComparator<CPUProcessRow>> {
        TableColumn("CPU%", value: \.cpuSortValue) { row in
            Text(row.cpuText)
                .monospacedDigit()
        }
        .width(min: 44, ideal: 50)
    }

    private var gpuColumn: some TableColumnContent<CPUProcessRow,
                                                   KeyPathComparator<CPUProcessRow>> {
        TableColumn("%GPU", value: \.gpuSortValue) { row in
            Text(row.gpuText)
                .monospacedDigit()
                .help("GPU time over the sample interval (IOAccelerator AppUsage).")
        }
        .width(min: 42, ideal: 48)
    }

    private var pidColumn: some TableColumnContent<CPUProcessRow,
                                                   KeyPathComparator<CPUProcessRow>> {
        TableColumn("PID", value: \.process.pid) { row in
            Text(String(row.process.pid))
                .monospacedDigit()
        }
        .width(min: 42, ideal: 48)
    }

    private var userColumn: some TableColumnContent<CPUProcessRow,
                                                    KeyPathComparator<CPUProcessRow>> {
        TableColumn("USER", value: \.userSortValue) { row in
            Text(model.userName(for: row.process.uid))
                .lineLimit(1)
        }
        .width(min: 58, ideal: 76)
    }

    private var sleepColumn: some TableColumnContent<CPUProcessRow,
                                                     KeyPathComparator<CPUProcessRow>> {
        TableColumn("Preventing Sleep", value: \.sleepSortValue) { row in
            if row.preventingSleep {
                Label("Yes", systemImage: "moon.fill")
                    .foregroundStyle(.orange)
            } else {
                Text("—")
                    .foregroundStyle(.secondary)
            }
        }
        .width(min: 88, ideal: 108)
    }

    private var memoryColumn: some TableColumnContent<CPUProcessRow,
                                                      KeyPathComparator<CPUProcessRow>> {
        TableColumn("Mem %", value: \.memorySortValue) { row in
            Text(row.memoryText)
                .monospacedDigit()
                .help("Memory: resident memory as a percentage of physical RAM.")
        }
        .width(min: 46, ideal: 52)
    }

    private var selectedRow: CPUProcessRow? {
        guard let selection = ui.energy.selectedProcess else { return nil }
        return rows.first { $0.id == selection }
    }

    private func inspect(_ process: KBProcessInfo?) {
        guard let process else { return }
        openWindow(id: ProcessInspectorWindow.id, value: process.id)
    }

    private func impactText(_ row: CPUProcessRow, maxEnergy: Double) -> String {
        guard let energy = row.energyWatts, energy > 0 else { return "—" }
        let percentage = min(100, energy / maxEnergy * 100)
        return String(format: "%.0f%%", percentage)
    }

    private func impactColor(_ row: CPUProcessRow, maxEnergy: Double) -> Color {
        guard let energy = row.energyWatts, energy > 0 else { return .secondary }
        let ratio = energy / maxEnergy
        if ratio >= 0.66 { return .orange }
        if ratio >= 0.33 { return .primary }
        return .secondary
    }
}
