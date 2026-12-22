import AppKit
import Foundation

/// Copies table rows to the general pasteboard as tab-separated text with a
/// header row, ready to paste into a text editor or spreadsheet.
enum TableClipboard {
    static func tsv(headers: [String], rows: [[String]]) -> String {
        ([headers] + rows)
            .map { row in row.map(sanitize).joined(separator: "\t") }
            .joined(separator: "\n")
    }

    static func copy(headers: [String], rows: [[String]]) {
        let text = tsv(headers: headers, rows: rows)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private static func sanitize(_ field: String) -> String {
        field
            .replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }
}
