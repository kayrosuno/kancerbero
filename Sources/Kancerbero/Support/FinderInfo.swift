import AppKit
import Foundation

/// Opens Finder's Get Info window for a file or folder via AppleScript.
/// In the sandboxed App Store build Apple Events to Finder are unavailable,
/// so it falls back to revealing the item in Finder.
enum FinderInfo {
    static func show(atPath path: String) {
        guard FileManager.default.fileExists(atPath: path) else { return }
        let url = URL(fileURLWithPath: path)

#if APP_STORE
        NSWorkspace.shared.activateFileViewerSelecting([url])
#else
        Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script, path]
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            do {
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else {
                    await reveal(url)
                    return
                }
            } catch {
                await reveal(url)
            }
        }
#endif
    }

#if !APP_STORE
    private static let script = """
    on run argv
        set targetPath to item 1 of argv
        tell application "Finder"
            activate
            open information window of (POSIX file targetPath as alias)
        end tell
    end run
    """

    @MainActor
    private static func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
#endif
}
