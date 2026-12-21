import Foundation

enum ConnectionHistoryCSV {
    private static let header = [
        "Started",
        "Ended",
        "Local Address",
        "Local Port",
        "Remote Address",
        "Remote Port",
        "Proto",
        "Received Bytes",
        "Sent Bytes",
        "State"
    ]

    static func string(for entries: [ProcessConnectionHistoryEntry]) -> String {
        var lines = [header.map(escape).joined(separator: ",")]
        lines.reserveCapacity(entries.count + 1)

        for entry in entries {
            let fields = [
                entry.startedAt.formatted(.iso8601),
                entry.endedAt?.formatted(.iso8601) ?? "",
                entry.local?.address ?? "",
                entry.local.map { String($0.port) } ?? "",
                entry.remote?.address ?? "",
                entry.remote.map { String($0.port) } ?? "",
                entry.transport,
                String(entry.bytesReceived),
                String(entry.bytesSent),
                entry.stateLabel
            ]
            lines.append(fields.map(escape).joined(separator: ","))
        }

        return lines.joined(separator: "\r\n") + "\r\n"
    }

    static func escape(_ field: String) -> String {
        guard field.contains(",")
            || field.contains("\"")
            || field.contains("\n")
            || field.contains("\r")
        else { return field }
        return "\"\(field.replacingOccurrences(of: "\"", with: "\"\""))\""
    }
}
