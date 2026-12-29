import SwiftUI
import KancerberoCore

/// Process list for the Memory tab: resident memory first, then its share of
/// physical memory. Selection, search and inspection mirror the CPU table.
struct MemoryProcessTable: View {
    let rows: [CPUProcessRow]

    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    @Environment(\.openWindow) private var openWindow
    @State private var killConfirmation: ProcessKillConfirmation?

    private var selection: Binding<KBProcessKey?> {
        Binding(
            get: { ui.memory.selectedProcess },
            set: { ui.memory.selectedProcess = $0 }
        )
    }

    private var sortOrder: Binding<[KeyPathComparator<CPUProcessRow>]> {
        Binding(
            get: { ui.memory.processSortOrder },
            set: { ui.memory.processSortOrder = $0 }
        )
    }

    private var search: Binding<String> {
        Binding(
            get: { ui.memory.search },
            set: { ui.memory.search = $0 }
        )
    }

    private var displayRows: [CPUProcessRow] {
        let filtered = rows.filter { $0.matches(ui.memory.search, userNames: model.userNames) }
        if ui.memory.processSortOrder.isEmpty {
            return filtered.sorted { $0.residentSortValue > $1.residentSortValue }
        }
        return filtered.sorted(using: ui.memory.processSortOrder)
    }

    var body: some View {
        let visibleRows = displayRows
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

                if let cpu = model.hostMetrics?.cpu, cpu.threadsRestricted > 0 {
                    Label("\(cpu.threadsRestricted) restricted", systemImage: "lock.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                        .help("CPU, memory and thread counts for other users require the root daemon; reinstall the current build if the daemon reports fewer processes than macOS.")
                }


                ColumnGuideButton(entries: memoryColumnGuide)
            }

            Table(visibleRows, selection: selection, sortOrder: sortOrder) {
                commandColumn
                pidColumn
                userColumn
                virtualColumn
                assignedColumn
                residentColumn
                threadsColumn
                memoryColumn
                cpuColumn
                gpuColumn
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
            if let pid = ui.memory.pendingSelectionPID {
                if let row = rows.first(where: { $0.process.pid == pid }) {
                    ui.memory.selectedProcess = row.id
                }
                ui.memory.pendingSelectionPID = nil
            }
            guard let selected = ui.memory.selectedProcess,
                  !ids.contains(selected) else { return }
            ui.memory.selectedProcess = nil
        }
    }

    private var memoryColumnGuide: [ColumnGuideEntry] {
        [
            ColumnGuideEntry(name: "PID", detail: "Process identifier."),
            ColumnGuideEntry(name: "USER", detail: "User that owns the process."),
            ColumnGuideEntry(name: "M. Virtual", detail: "Virtual memory reserved in the process address space; not necessarily backed by RAM."),
            ColumnGuideEntry(name: "M. Assigned", detail: "Physical memory footprint assigned to the process (Activity Monitor memory)."),
            ColumnGuideEntry(name: "M. Resident", detail: "Resident memory currently held in physical RAM."),
            ColumnGuideEntry(name: "TH", detail: "Number of threads in the process."),
            ColumnGuideEntry(name: "Mem %", detail: "Resident memory as a percentage of physical RAM."),
            ColumnGuideEntry(name: "CPU%", detail: "CPU usage over the sample interval; 100% is one core."),
            ColumnGuideEntry(name: "%GPU", detail: "GPU busy time over the sample interval (IOAccelerator AppUsage)."),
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
        .width(min: 140, ideal: 260)
    }

    private var residentColumn: some TableColumnContent<CPUProcessRow,
                                                        KeyPathComparator<CPUProcessRow>> {
        TableColumn("M. Resident", value: \.residentSortValue) { row in
            Text(row.residentText)
                .monospacedDigit()
                .help("Memory: resident memory currently held in physical RAM.")
        }
        .width(min: 72, ideal: 84)
    }

    private var virtualColumn: some TableColumnContent<CPUProcessRow,
                                                       KeyPathComparator<CPUProcessRow>> {
        TableColumn("M. Virtual", value: \.virtualSortValue) { row in
            Text(row.virtualText)
                .monospacedDigit()
                .help("Memory: virtual memory reserved in the process address space; not necessarily backed by RAM.")
        }
        .width(min: 72, ideal: 84)
    }

    private var assignedColumn: some TableColumnContent<CPUProcessRow,
                                                        KeyPathComparator<CPUProcessRow>> {
        TableColumn("M. Assigned", value: \.footprintSortValue) { row in
            Text(row.footprintText)
                .monospacedDigit()
                .help("Memory: physical footprint assigned to the process (Activity Monitor memory).")
        }
        .width(min: 72, ideal: 84)
    }

    private var memoryColumn: some TableColumnContent<CPUProcessRow,
                                                      KeyPathComparator<CPUProcessRow>> {
        TableColumn("Mem %", value: \.memorySortValue) { row in
            Text(row.memoryText)
                .monospacedDigit()
                .foregroundStyle(memoryColor(row.memoryPercent))
                .help("Memory: resident memory as a percentage of physical RAM.")
        }
        .width(min: 46, ideal: 52)
    }

    private var threadsColumn: some TableColumnContent<CPUProcessRow,
                                                       KeyPathComparator<CPUProcessRow>> {
        TableColumn("TH", value: \.threadsSortValue) { row in
            Text(row.threadsText)
                .monospacedDigit()
                .help("Number of threads in the process.")
        }
        .width(min: 32, ideal: 38)
    }

    private var pidColumn: some TableColumnContent<CPUProcessRow,
                                                   KeyPathComparator<CPUProcessRow>> {
        TableColumn("PID", value: \.process.pid) { row in
            Text(String(row.process.pid))
                .monospacedDigit()
                .help("Process identifier (PID).")
        }
        .width(min: 44, ideal: 52)
    }

    private var userColumn: some TableColumnContent<CPUProcessRow,
                                                    KeyPathComparator<CPUProcessRow>> {
        TableColumn("USER", value: \.userSortValue) { row in
            Text(model.userName(for: row.process.uid))
                .lineLimit(1)
                .help("User that owns the process.")
        }
        .width(min: 60, ideal: 80)
    }

    private var cpuColumn: some TableColumnContent<CPUProcessRow,
                                                   KeyPathComparator<CPUProcessRow>> {
        TableColumn("CPU%", value: \.cpuSortValue) { row in
            Text(row.cpuText)
                .monospacedDigit()
                .help("CPU usage over the sample interval; 100% is one core.")
        }
        .width(min: 42, ideal: 48)
    }

    private var gpuColumn: some TableColumnContent<CPUProcessRow,
                                                   KeyPathComparator<CPUProcessRow>> {
        TableColumn("%GPU", value: \.gpuSortValue) { row in
            Text(row.gpuText)
                .monospacedDigit()
                .help("GPU busy time over the sample interval (IOAccelerator AppUsage).")
        }
        .width(min: 42, ideal: 48)
    }

    private var selectedRow: CPUProcessRow? {
        guard let selection = ui.memory.selectedProcess else { return nil }
        return rows.first { $0.id == selection }
    }

    private func inspect(_ process: KBProcessInfo?) {
        guard let process else { return }
        openWindow(id: ProcessInspectorWindow.id, value: process.id)
    }

    private func memoryColor(_ value: Double?) -> Color {
        guard let value else { return .secondary }
        if value >= 10 { return .orange }
        if value >= 2 { return .primary }
        return .secondary
    }
}
