import AppKit
import SwiftUI

enum MainWindow {
    static let id = "main"
}

/// Tracks the NSWindow that hosts the main dashboard so the menu bar panel can
/// bring it back without creating a second one.
@MainActor
final class MainWindowRegistry {
    static let shared = MainWindowRegistry()
    weak var window: NSWindow?

    private init() {}
}

@MainActor
enum MainWindowPresenter {
    static func open(using openWindow: OpenWindowAction) {
        NSApp.activate(ignoringOtherApps: true)
        if let window = MainWindowRegistry.shared.window {
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: MainWindow.id)
        }
    }
}

/// Zero-sized background view that reports the hosting window to the registry.
struct MainWindowReader: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowTrackingView {
        WindowTrackingView()
    }

    func updateNSView(_ nsView: WindowTrackingView, context: Context) {}
}

final class WindowTrackingView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        MainWindowRegistry.shared.window = self.window
    }
}
