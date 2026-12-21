import AppKit
import SwiftUI
import UniformTypeIdentifiers
import KancerberoCore
import KancerberoFilterContract

enum ConnectionHistoryWindow {
    static let id = "connection-history"
}

struct ConnectionHistoryView: View {
    @Environment(AppModel.self) private var model
    @Environment(FilterModel.self) private var filter
    @Environment(\.dismissWindow) private var dismissWindow
    @AppStorage(KBPreferences.diskUnitSystemKey)
    private var storedUnitSystem = KBPreferences.diskUnitSystemDefault

    @State private var search = ""
    @State private var selectedGroupID: String?
    @State private var exportError: String?

    private struct ProcessGroupRow: Identifiable {
        let group: ProcessConnectionHistoryGroup
        let isRunning: Bool
        let exitDate: Date?

        var id: String { group.id }
    }

    private var unitSystem: KBByteUnitSystem {
        KBByteUnitSystem(rawValue: storedUnitSystem) ?? .decimal
    }

    private func allEntries(pathsByPID: [Int32: String]) -> [ProcessConnectionHistoryEntry] {
        ProcessConnectionHistory.entries(
            filterHistory: filter.history,
            filterFlows: filter.flows,
            networkSources: model.sources,
            networkHistory: model.connectionHistory,
            pid: nil,
            processPath: "",
            networkStartDate: { model.connectionStartDate(for: $0) },
            networkPath: { source in
                pathsByPID[source.pid] ?? ""
            })
    }

    private func makeRows(from entries: [ProcessConnectionHistoryEntry]) -> [ProcessGroupRow] {
        var runningPathsByPID: [Int32: Set<String>] = [:]
        for process in model.processes {
            runningPathsByPID[process.pid, default: []].insert(process.path)
        }
        return ProcessConnectionHistory.groups(from: entries).map { group in
            let running: Bool
            if let paths = runningPathsByPID[group.pid] {
                running = group.path.isEmpty || paths.contains(group.path)
            } else {
                running = false
            }
            let exitDate = running
                ? nil
                : model.processExitDate(pid: group.pid, path: group.path)
            return ProcessGroupRow(group: group, isRunning: running, exitDate: exitDate)
        }
    }

    private func filterRows(_ rows: [ProcessGroupRow], query rawQuery: String) -> [ProcessGroupRow] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return rows }
        return rows.filter { row in
            row.group.name.lowercased().contains(query)
                || row.group.path.lowercased().contains(query)
                || String(row.group.pid).contains(query)
        }
    }

    private func selectRow(in rows: [ProcessGroupRow]) -> ProcessGroupRow? {
        if let selectedGroupID,
           let selected = rows.first(where: { $0.id == selectedGroupID }) {
            return selected
        }
        return rows.first
    }

    var body: some View {
        let pathsByPID = Dictionary(model.processes.map { ($0.pid, $0.path) },
                                    uniquingKeysWith: { _, latest in latest })
        let rows = makeRows(from: allEntries(pathsByPID: pathsByPID))
        let visibleRows = filterRows(rows, query: search)
        let selected = selectRow(in: visibleRows)
        let rowIDs = rows.map(\.id)

        return VStack(alignment: .leading, spacing: 12) {
            header(processCount: rows.count)
            Divider().opacity(0.4)
            if rows.isEmpty {
                ContentUnavailableView(
                    "No Connection History",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Connections made by processes in this session will appear here."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    processList(rows: visibleRows, selectedID: selected?.id)
                        .frame(minWidth: 260, idealWidth: 300, maxWidth: 340)
                    processDetail(row: selected)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(14)
        .frame(minWidth: 1_280, minHeight: 600)
        .background { KBTheme.background }
        .onChange(of: rowIDs, initial: true) { _, ids in
            if let selectedGroupID, ids.contains(selectedGroupID) { return }
            selectedGroupID = ids.first
        }
        .alert("Export failed",
               isPresented: Binding(
                   get: { exportError != nil },
                   set: { if !$0 { exportError = nil } }
               )) {
            Button("OK", role: .cancel) { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
    }

    // MARK: - Header

    private func header(processCount: Int) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(AppSection.networking.tint)

            VStack(alignment: .leading, spacing: 1) {
                Text("Connection history")
                    .font(.system(size: 15, weight: .semibold))
                Text("Processes with network activity in this session")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Text("\(processCount) processes")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)

            Button("Close") { dismissWindow(id: ConnectionHistoryWindow.id) }
                .buttonStyle(.borderless)
        }
    }

    // MARK: - Process list

    private func processList(rows visibleRows: [ProcessGroupRow],
                             selectedID: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Filter processes", text: $search)
                .textFieldStyle(.roundedBorder)
                .help("Filter by process name, path or PID")

            if visibleRows.isEmpty {
                Text("No matching processes")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(visibleRows) { row in
                            processRow(row, selected: row.id == selectedID)
                        }
                    }
                    .padding(2)
                }
            }
        }
        .padding(10)
        .frame(maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: KBTheme.cardRadius, style: .continuous)
                .fill(.regularMaterial)
        }
        .overlay {
            RoundedRectangle(cornerRadius: KBTheme.cardRadius, style: .continuous)
                .strokeBorder(.quaternary.opacity(0.5), lineWidth: 1)
        }
    }

    private func processRow(_ row: ProcessGroupRow, selected: Bool) -> some View {
        Button {
            selectedGroupID = row.id
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(displayName(row.group))
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .help(displayName(row.group))
                    Spacer(minLength: 4)
                    statusBadge(row)
                }

                HStack(spacing: 8) {
                    Text("PID \(row.group.pid)")
                        .font(.system(size: 9.5, design: .monospaced))
                    Text("\(row.group.connectionCount) connections")
                        .font(.system(size: 9.5))
                }
                .foregroundStyle(.secondary)

                if !row.group.path.isEmpty {
                    Text(row.group.path)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(row.group.path)
                }

                Text(activityText(row))
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(activityText(row))
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? AppSection.networking.tint.opacity(0.12) : Color.clear)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? AppSection.networking.tint.opacity(0.4) : Color.clear,
                                  lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func activityText(_ row: ProcessGroupRow) -> String {
        let activity = formatDate(row.group.lastActivityAt)
        if row.isRunning {
            return String(localized: "Last activity \(activity)", comment: "Connection history process activity")
        }
        if let exitDate = row.exitDate {
            return String(localized: "Exited \(formatDate(exitDate)) · last activity \(activity)", comment: "Connection history process activity")
        }
        return String(localized: "Exited · last activity \(activity)", comment: "Connection history process activity")
    }

    private func statusBadge(_ row: ProcessGroupRow) -> some View {
        let tint: Color = row.isRunning ? .green : .orange
        return Text(row.isRunning
                    ? String(localized: "Running", comment: "Connection history process state")
                    : String(localized: "Exited", comment: "Connection history process state"))
            .font(.system(size: 9, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background { Capsule().fill(tint.opacity(0.14)) }
            .foregroundStyle(tint)
    }

    // MARK: - Process detail

    @ViewBuilder
    private func processDetail(row: ProcessGroupRow?) -> some View {
        if let row {
            VStack(alignment: .leading, spacing: 10) {
                processDetailHeader(row)
                Divider().opacity(0.4)
                ConnectionHistoryTable(entries: row.group.entries,
                                       units: unitSystem,
                                       fullDate: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                RoundedRectangle(cornerRadius: KBTheme.cardRadius, style: .continuous)
                    .fill(.regularMaterial)
            }
            .overlay {
                RoundedRectangle(cornerRadius: KBTheme.cardRadius, style: .continuous)
                    .strokeBorder(.quaternary.opacity(0.5), lineWidth: 1)
            }
        } else {
            Text("Select a process to see its connections")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func processDetailHeader(_ row: ProcessGroupRow) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Text(displayName(row.group))
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .textSelection(.enabled)
                Text("PID \(row.group.pid)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                statusBadge(row)
                Spacer(minLength: 8)
                Button {
                    exportCSV(for: row)
                } label: {
                    Label("Export CSV", systemImage: "square.and.arrow.up")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Export the displayed connections to a CSV file")
            }

            if !row.group.path.isEmpty {
                Text(row.group.path)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(row.group.path)
            }

            HStack(spacing: 18) {
                stat("Connections", "\(row.group.connectionCount)")
                stat("Received", KBFormat.bytes(row.group.totalBytesReceived, units: unitSystem))
                stat("Sent", KBFormat.bytes(row.group.totalBytesSent, units: unitSystem))
                if let exitDate = row.exitDate {
                    stat("Exited", formatDate(exitDate))
                }
                stat("Last activity", formatDate(row.group.lastActivityAt))
                Spacer(minLength: 0)
            }
        }
    }

    private func stat(_ title: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
        }
    }

    private func displayName(_ group: ProcessConnectionHistoryGroup) -> String {
        group.name.isEmpty
            ? String(localized: "Process \(group.pid)", comment: "Fallback process name")
            : group.name
    }

    private func formatDate(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    // MARK: - Export

    private func exportCSV(for row: ProcessGroupRow) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        panel.title = String(localized: "Export connection history", comment: "Save panel title")
        panel.nameFieldStringValue = exportFileName(for: row)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let csv = ConnectionHistoryCSV.string(for: row.group.entries)
        do {
            try Data(csv.utf8).write(to: url, options: .atomic)
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func exportFileName(for row: ProcessGroupRow) -> String {
        let rawName = displayName(row.group)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_. "))
        let sanitized = rawName.unicodeScalars.map { scalar in
            allowed.contains(scalar) ? String(scalar) : "-"
        }.joined()
        let trimmed = sanitized.trimmingCharacters(in: CharacterSet(charactersIn: "- "))
        let base = trimmed.isEmpty ? "process-\(row.group.pid)" : trimmed

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "\(base)-connections-\(formatter.string(from: Date())).csv"
    }
}
