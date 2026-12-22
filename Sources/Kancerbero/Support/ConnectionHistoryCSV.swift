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

    /// Sanitized `<process>-connections-yyyyMMdd-HHmmss.csv` file name shared
    /// by the connection history window and the process inspector.
    static func fileName(processName: String, pid: Int32, date: Date = Date()) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_. "))
        let sanitized = processName.unicodeScalars.map { scalar in
            allowed.contains(scalar) ? String(scalar) : "-"
        }.joined()
        let trimmed = sanitized.trimmingCharacters(in: CharacterSet(charactersIn: "- "))
        let base = trimmed.isEmpty ? "process-\(pid)" : trimmed

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "\(base)-connections-\(formatter.string(from: date)).csv"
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
