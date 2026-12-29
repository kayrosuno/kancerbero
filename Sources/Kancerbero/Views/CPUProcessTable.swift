import SwiftUI
import KancerberoCore

struct CPUProcessTable: View {
    let rows: [CPUProcessRow]

    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    @Environment(\.openWindow) private var openWindow
    @State private var killConfirmation: ProcessKillConfirmation?

    private var selection: Binding<KBProcessKey?> {
        Binding(
            get: { ui.cpu.selectedProcess },
            set: { ui.cpu.selectedProcess = $0 }
        )
    }

    private var sortOrder: Binding<[KeyPathComparator<CPUProcessRow>]> {
        Binding(
            get: { ui.cpu.processSortOrder },
            set: { ui.cpu.processSortOrder = $0 }
        )
    }

    private var search: Binding<String> {
        Binding(
            get: { ui.cpu.search },
            set: { ui.cpu.search = $0 }
        )
    }

    private var matchedRows: [CPUProcessRow] {
        rows.filter { $0.matches(ui.cpu.search, userNames: model.userNames) }
    }

    /// Computed once per body evaluation; never call it from a cell.
    private var processLayout: CPUProcessTreeLayout {
        let matched = matchedRows
        guard ui.cpu.treeMode else {
            return CPUProcessTreeLayout(
                rows: CPUProcessTreeBuilder.sorted(matched, using: ui.cpu.processSortOrder),
                depthByID: [:],
                hasChildren: [],
                isFiltering: false
            )
        }
        return CPUProcessTreeBuilder.build(
            rows: rows,
            matchedIDs: Set(matched.map(\.id)),
            isFiltering: !ui.cpu.search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            sortOrder: ui.cpu.processSortOrder,
            collapsed: ui.cpu.collapsedProcesses
        )
    }

    private var treeMode: Binding<Bool> {
        Binding(
            get: { ui.cpu.treeMode },
            set: { ui.cpu.treeMode = $0 }
        )
    }

    var body: some View {
        let layout = processLayout
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                TextField("Filter processes", text: search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                Text("\(layout.rows.count) of \(rows.count)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .frame(width: 80, alignment: .leading)
                Spacer().frame(width: 4)

                Toggle("Tree", isOn: treeMode)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .help("Show processes grouped under their parent PID. Use + and − to expand or collapse.")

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


                ColumnGuideButton(entries: cpuColumnGuide)
            }

            table(layout)
        }
        .processKillConfirmation($killConfirmation)
        .onChange(of: rows.map(\.id), initial: true) { _, ids in
            let live = Set(ids)
            if ui.cpu.collapsedProcesses != ui.cpu.collapsedProcesses.intersection(live) {
                ui.cpu.collapsedProcesses.formIntersection(live)
            }

            if let pid = ui.cpu.pendingSelectionPID {
                if let row = rows.first(where: { $0.process.pid == pid }) {
                    ui.cpu.selectedProcess = row.id
                    revealAncestors(of: row)
                }
                ui.cpu.pendingSelectionPID = nil
            }
            guard let selected = ui.cpu.selectedProcess,
                  !ids.contains(selected) else { return }
            ui.cpu.selectedProcess = nil
        }
        .onChange(of: ui.cpu.treeMode) { _, isOn in
            if isOn, let selected = selectedRow {
                revealAncestors(of: selected)
            }
        }
    }

    /// Expands the ancestors of `row` so it is visible in tree mode. Uses the
    /// same parent rule as `CPUProcessTreeBuilder` so a recycled pid is not
    /// mistaken for the parent.
    private func revealAncestors(of row: CPUProcessRow) {
        var byPID: [Int32: CPUProcessRow] = [:]
        byPID.reserveCapacity(rows.count)
        for candidate in rows where byPID[candidate.process.pid] == nil {
            byPID[candidate.process.pid] = candidate
        }

        var current = row
        var visited: Set<KBProcessKey> = []
        while visited.insert(current.id).inserted {
            let ppid = current.process.ppid
            guard ppid >= 0,
                  ppid != current.process.pid,
                  let parent = byPID[ppid],
                  parent.process.pid == 0
                    || parent.process.startTimeUS <= current.process.startTimeUS else {
                break
            }
            ui.cpu.collapsedProcesses.remove(parent.id)
            current = parent
        }
    }

    private var selectedRow: CPUProcessRow? {
        guard let selection = ui.cpu.selectedProcess else { return nil }
        return rows.first { $0.id == selection }
    }

    private func inspect(_ process: KBProcessInfo?) {
        guard let process else { return }
        openWindow(id: ProcessInspectorWindow.id, value: process.id)
    }

    private var cpuColumnGuide: [ColumnGuideEntry] {
        [
            ColumnGuideEntry(name: "PID", detail: "Process identifier."),
            ColumnGuideEntry(name: "USER", detail: "User that owns the process."),
            ColumnGuideEntry(name: "PRI/NI", detail: "Kernel scheduling priority and nice value."),
            ColumnGuideEntry(name: "M. Virtual", detail: "Virtual memory reserved in the process address space; not necessarily backed by RAM."),
            ColumnGuideEntry(name: "M. Assigned", detail: "Physical memory footprint assigned to the process (Activity Monitor memory)."),
            ColumnGuideEntry(name: "M. Resident", detail: "Resident memory currently held in physical RAM."),
            ColumnGuideEntry(name: "TH", detail: "Number of threads in the process."),
            ColumnGuideEntry(name: "S", detail: "Process state: R running, S sleeping, I idle, T stopped, Z zombie."),
            ColumnGuideEntry(name: "CPU%", detail: "CPU usage over the sample interval; 100% is one core."),
            ColumnGuideEntry(name: "Mem %", detail: "Resident memory as a percentage of physical RAM."),
            ColumnGuideEntry(name: "TIME+", detail: "Cumulative CPU time consumed by the process."),
            ColumnGuideEntry(name: "%GPU", detail: "GPU busy time over the sample interval (IOAccelerator AppUsage)."),
            ColumnGuideEntry(name: "GPU Time", detail: "Cumulative GPU time."),
        ]
    }

    /// The Command column needs the layout for indentation and disclosure, so
    /// the table is built here where `layout` can be captured.
    private func table(_ layout: CPUProcessTreeLayout) -> some View {
        Table(layout.rows, selection: selection, sortOrder: sortOrder) {
            TableColumn("Command", value: \.commandSortValue) { row in
                commandCell(row, layout: layout)
            }
            .width(min: 110, ideal: 140)
            Group {
                pidColumn
                userColumn
                priorityColumn
            }
            Group {
                stateColumn
                threadsColumn
                cpuColumnView
                timeColumn
                memoryColumn
            }
            Group {
                virtualColumn
                footprintColumn
                residentColumn
            }
            Group {
                gpuColumn
                gpuTimeColumn
            }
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

    private var pidColumn: some TableColumnContent<CPUProcessRow,
                                                   KeyPathComparator<CPUProcessRow>> {
        TableColumn("PID", value: \.process.pid) { row in
            pidCell(row)
        }
        .width(min: 36, ideal: 40)
    }

    private var userColumn: some TableColumnContent<CPUProcessRow,
                                                    KeyPathComparator<CPUProcessRow>> {
        TableColumn("USER", value: \.userSortValue) { row in
            userCell(row)
        }
        .width(min: 48, ideal: 56)
    }

    private var priorityColumn: some TableColumnContent<CPUProcessRow,
                                                        KeyPathComparator<CPUProcessRow>> {
        TableColumn("PRI/NI", value: \.prioritySortValue) { row in
            priorityCell(row)
        }
        .width(min: 38, ideal: 42)
    }

    private var virtualColumn: some TableColumnContent<CPUProcessRow,
                                                       KeyPathComparator<CPUProcessRow>> {
        TableColumn("M. Virtual", value: \.virtualSortValue) { row in
            numericText(row.virtualText)
                .help("Memory: virtual memory reserved in the process address space; not necessarily backed by RAM.")
        }
        .width(min: 54, ideal: 62)
    }

    private var residentColumn: some TableColumnContent<CPUProcessRow,
                                                        KeyPathComparator<CPUProcessRow>> {
        TableColumn("M. Resident", value: \.residentSortValue) { row in
            numericText(row.residentText)
                .help("Memory: resident memory currently held in physical RAM.")
        }
        .width(min: 54, ideal: 62)
    }

    private var threadsColumn: some TableColumnContent<CPUProcessRow,
                                                       KeyPathComparator<CPUProcessRow>> {
        TableColumn("TH", value: \.threadsSortValue) { row in
            numericText(row.threadsText)
                .help("Number of threads in the process.")
        }
        .width(min: 22, ideal: 26)
    }

    private var footprintColumn: some TableColumnContent<CPUProcessRow,
                                                         KeyPathComparator<CPUProcessRow>> {
        TableColumn("M. Assigned", value: \.footprintSortValue) { row in
            numericText(row.footprintText)
                .help("Memory: physical footprint assigned to the process (Activity Monitor memory).")
        }
        .width(min: 54, ideal: 62)
    }

    private var stateColumn: some TableColumnContent<CPUProcessRow,
                                                     KeyPathComparator<CPUProcessRow>> {
        TableColumn("S", value: \.stateSortValue) { row in
            stateCell(row)
        }
        .width(min: 16, ideal: 20)
    }

    private var cpuColumnView: some TableColumnContent<CPUProcessRow,
                                                       KeyPathComparator<CPUProcessRow>> {
        TableColumn("CPU%", value: \.cpuSortValue) { row in
            cpuCell(row)
        }
        .width(min: 42, ideal: 48)
    }

    private var memoryColumn: some TableColumnContent<CPUProcessRow,
                                                      KeyPathComparator<CPUProcessRow>> {
        TableColumn("Mem %", value: \.memorySortValue) { row in
            numericText(row.memoryText)
                .help("Memory: resident memory as a percentage of physical RAM.")
        }
        .width(min: 46, ideal: 52)
    }

    private var timeColumn: some TableColumnContent<CPUProcessRow,
                                                    KeyPathComparator<CPUProcessRow>> {
        TableColumn("TIME+", value: \.timeSortValue) { row in
            numericText(row.timeText)
                .help("Cumulative CPU time consumed by the process.")
        }
        .width(min: 62, ideal: 70)
    }

    private var gpuColumn: some TableColumnContent<CPUProcessRow,
                                                   KeyPathComparator<CPUProcessRow>> {
        TableColumn("%GPU", value: \.gpuSortValue) { row in
            gpuCell(row)
        }
        .width(min: 40, ideal: 44)
    }

    private var gpuTimeColumn: some TableColumnContent<CPUProcessRow,
                                                      KeyPathComparator<CPUProcessRow>> {
        TableColumn("GPU Time", value: \.gpuTimeSortValue) { row in
            gpuTimeCell(row)
        }
        .width(min: 54, ideal: 60)
    }

    private func pidCell(_ row: CPUProcessRow) -> some View {
        Text(String(row.process.pid))
            .monospacedDigit()
            .help("Process identifier (PID).")
    }

    private func userCell(_ row: CPUProcessRow) -> some View {
        Text(model.userName(for: row.process.uid))
            .lineLimit(1)
            .help("User that owns the process.")
    }

    private func priorityCell(_ row: CPUProcessRow) -> some View {
        Text(row.priorityNiceText)
            .monospacedDigit()
            .help("Priority / nice (Mach task priority)")
    }

    private func stateCell(_ row: CPUProcessRow) -> some View {
        Text(row.stateText)
            .monospaced()
            .help("Process state: \(row.stateHelp).")
    }

    private func cpuCell(_ row: CPUProcessRow) -> some View {
        Text(row.cpuText)
            .monospacedDigit()
            .foregroundStyle(cpuColor(row.cpuPercent))
            .help("CPU usage over the sample interval; 100% is one core.")
    }

    private func gpuCell(_ row: CPUProcessRow) -> some View {
        Text(row.gpuText)
            .monospacedDigit()
            .foregroundStyle(cpuColor(row.gpuPercent))
            .help("GPU time over the sample interval (IOAccelerator AppUsage).")
    }

    private func gpuTimeCell(_ row: CPUProcessRow) -> some View {
        Text(row.gpuTimeText)
            .monospacedDigit()
            .help("Cumulative GPU time.")
    }

    private func commandCell(_ row: CPUProcessRow,
                             layout: CPUProcessTreeLayout) -> some View {
        let depth = min(layout.depthByID[row.id] ?? 0, CPUProcessTreeMetrics.maxIndentDepth)
        let inTree = layout.depthByID[row.id] != nil
        let expanded = !ui.cpu.collapsedProcesses.contains(row.id)
        let showGlyph = inTree && !layout.isFiltering && layout.hasChildren.contains(row.id)
        let indent = CGFloat(depth) * CPUProcessTreeMetrics.indentWidth

        return HStack(spacing: 4) {
            if inTree {
                // Same slot for leaves and parents so text stays aligned.
                Color.clear
                    .frame(width: indent + CPUProcessTreeMetrics.disclosureSize,
                           height: CPUProcessTreeMetrics.disclosureSize)
            }
            Text(row.commandText)
                .lineLimit(1)
                .help(row.process.path.isEmpty ? row.commandText : row.process.path)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .leading) {
            if showGlyph {
                Button {
                    ui.cpu.toggleCollapsed(row.id)
                } label: {
                    Text(expanded ? "−" : "+")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .frame(width: CPUProcessTreeMetrics.disclosureSize,
                               height: CPUProcessTreeMetrics.disclosureSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .padding(.leading, indent)
                .help(expanded
                      ? "Collapse \(row.commandText)"
                      : "Expand \(row.commandText)")
                .accessibilityLabel(expanded
                                    ? "Collapse \(row.commandText)"
                                    : "Expand \(row.commandText)")
                .accessibilityHint("Shows or hides child processes")
            }
        }
    }

    private func numericText(_ text: String) -> some View {
        Text(text)
            .monospacedDigit()
    }

    private func cpuColor(_ value: Double?) -> Color {
        guard let value else { return .secondary }
        if value >= 50 { return .orange }
        if value >= 10 { return .primary }
        return .secondary
    }
}

/// Layout constants for the CPU process tree.
private enum CPUProcessTreeMetrics {
    /// Horizontal step per hierarchy level.
    static let indentWidth: CGFloat = 10
    /// Width reserved for the + / − control.
    static let disclosureSize: CGFloat = 14
    /// Deeper rows reuse the last indent so the Command column stays usable.
    static let maxIndentDepth = 8
}
