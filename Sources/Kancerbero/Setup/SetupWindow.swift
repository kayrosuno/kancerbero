import SwiftUI

enum SetupWindow {
    static let id = "setup"
}

enum SetupOrigin {
    case auto
    case manual
    case diagnostic
}

#if !APP_STORE
/// The origin travels through this session value because a plain `Window`
/// scene cannot receive parameters through `openWindow`.
@MainActor
enum SetupLaunch {
    static var pendingOrigin: SetupOrigin = .manual
}

struct SetupCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandMenu("Setup") {
            Button("Set Up Kancerbero…") {
                SetupLaunch.pendingOrigin = .manual
                openWindow(id: SetupWindow.id)
            }
            Button("Reveal Logs in Finder") {
                KBLog.revealInFinder()
            }
        }
    }
}
#endif
