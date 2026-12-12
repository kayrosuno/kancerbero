import Darwin
import Foundation
import KancerberoFilterContract

/// The same login-item bundle is launched by two independent domains:
/// launchd/SMAppService (`smd`) and LaunchServices/runningboardd
/// (`NSWorkspace.openApplication`). They do not share instance state, so an
/// advisory lock makes "one menu bar icon" race-free.
enum MenuBarSingleInstance {
    /// Kept open for the process lifetime; the kernel releases the lock on exit.
    /// -1 means no lock file could be opened (fail open); -2 means another
    /// process owns it.
    private static let descriptor: Int32 = acquireLock()

    static var isPrimary: Bool { descriptor != -2 }

    private static func acquireLock() -> Int32 {
        var directories: [URL] = []
        if let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: FilterXPCNames.appGroup) {
            directories.append(container)
        }
        // Debug builds sign the helper without the App Group entitlement, so
        // opening the group container fails with EPERM even though the URL is
        // returned. The per-user temporary directory is always writable and is
        // the same for launchd and LaunchServices.
        directories.append(URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true))

        for directory in directories {
            let path = directory
                .appendingPathComponent("KancerberoMenuBar.instance.lock").path
            let fd = open(path, O_CREAT | O_RDWR, 0o644)
            guard fd >= 0 else { continue }
            if flock(fd, LOCK_EX | LOCK_NB) == 0 { return fd }
            let held = errno == EWOULDBLOCK
            close(fd)
            if held { return -2 }
        }
        return -1
    }
}
