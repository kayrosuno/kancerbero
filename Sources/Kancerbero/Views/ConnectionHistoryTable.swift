import SwiftUI
import KancerberoFilterContract

struct ConnectionHistoryTable: View {
    let entries: [ProcessConnectionHistoryEntry]
    let units: KBByteUnitSystem
    var fullDate = false
    var selection: Binding<String?>? = nil
    var hostName: ((ProcessConnectionEndpoint) -> String?)? = nil

    var body: some View {
        if let selection {
            Table(entries, selection: selection) { columns }
        } else {
            Table(entries) { columns }
        }
    }

    @TableColumnBuilder<ProcessConnectionHistoryEntry, Never>
    private var columns: some TableColumnContent<ProcessConnectionHistoryEntry, Never> {
        TableColumn("Started") { entry in
            ConnectionHistoryDateCell(date: entry.startedAt, fullDate: fullDate)
        }
        .width(min: fullDate ? 130 : 68,
               ideal: fullDate ? 170 : 78,
               max: fullDate ? 200 : 96)

        TableColumn("Ended") { entry in
            ConnectionHistoryEndedCell(entry: entry, fullDate: fullDate)
        }
        .width(min: fullDate ? 130 : 68,
               ideal: fullDate ? 170 : 78,
               max: fullDate ? 200 : 96)

        TableColumn("Local") { entry in
            ConnectionHistoryEndpointCell(
                endpoint: entry.local,
                hostName: entry.local.flatMap { hostName?($0) })
        }
        .width(min: 120, ideal: 170, max: .infinity)

        TableColumn("Remote") { entry in
            ConnectionHistoryEndpointCell(
                endpoint: entry.remote,
                hostName: entry.remote.flatMap { hostName?($0) })
        }
        .width(min: 130, ideal: 190, max: .infinity)

        TableColumn("Proto") { entry in
            Text(entry.transport)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .width(min: 45, ideal: 55, max: 68)

        TableColumn("Received") { entry in
            Text(KBFormat.bytes(entry.bytesReceived, units: units))
                .monospacedDigit()
        }
        .width(min: 70, ideal: 85, max: 100)

        TableColumn("Sent") { entry in
            Text(KBFormat.bytes(entry.bytesSent, units: units))
                .monospacedDigit()
        }
        .width(min: 70, ideal: 85, max: 100)

        TableColumn("State") { entry in
            ConnectionHistoryStateBadge(entry: entry)
        }
        .width(min: 70, ideal: 85, max: 100)
    }
}

private struct ConnectionHistoryDateCell: View {
    let date: Date
    let fullDate: Bool

    var body: some View {
        if fullDate {
            Text(date.formatted(date: .abbreviated, time: .standard))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(date.formatted(date: .complete, time: .standard))
        } else {
            Text(KBFormat.time(date))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .help(date.formatted(date: .abbreviated, time: .standard))
        }
    }
}

private struct ConnectionHistoryEndedCell: View {
    let entry: ProcessConnectionHistoryEntry
    let fullDate: Bool

    var body: some View {
        if let endedAt = entry.endedAt {
            ConnectionHistoryDateCell(date: endedAt, fullDate: fullDate)
        } else {
            Text("Active")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.green)
                .help("Still open · started \(entry.startedAt.formatted(date: .abbreviated, time: .standard))")
        }
    }
}

private struct ConnectionHistoryEndpointCell: View {
    let endpoint: ProcessConnectionEndpoint?
    let hostName: String?

    var body: some View {
        let label = endpoint?.label(hostName: hostName)
        let text = label?.text ?? "—"
        Text(text)
            .font(.system(size: 10, design: .monospaced))
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
            .help(label?.help ?? "—")
    }
}

private struct ConnectionHistoryStateBadge: View {
    let entry: ProcessConnectionHistoryEntry

    var body: some View {
        let tint = tint
        Text(entry.stateLabel)
            .font(.system(size: 9.5, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background {
                Capsule().fill(tint.opacity(0.14))
            }
            .foregroundStyle(tint)
            .lineLimit(1)
    }

    private var tint: Color {
        switch entry.outcome {
        case .allowed: return .green
        case .denied: return .red
        case .pending: return .orange
        case .observing: return .secondary
        case nil: return entry.isOpen ? .green : .secondary
        }
    }
}
