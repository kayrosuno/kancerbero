import AppKit
import SwiftUI

/// Custom help popover for compact labels and cards. It replaces `.help(...)`
/// so only one window is shown: it appears after 400 ms of hover and stays
/// visible while the pointer remains over the content.
///
/// A transient `NSPopover` dismisses on the mouse-down of a click outside it
/// and swallows that click, which used to force a second click to activate the
/// card underneath. While the pointer is over the content, a local monitor
/// intercepts clicks inside it, closes the help and runs `onActivate`, so one
/// click both dismisses the help and performs the card's action. (SwiftUI
/// dismisses the popover before the monitor runs, hence the click is detected
/// by its location rather than by the popover's presented state.)
struct HoverHelpPopover: ViewModifier {
    let text: Text
    var maxWidth: CGFloat = 260
    /// When false the popover stays closed; used so a card's click-detail
    /// popover and its hover help never present at the same time.
    var isEnabled = true
    /// Primary action of the card (toggle filter, open detail). Run when a
    /// click lands on the card while the pointer is over it.
    var onActivate: (() -> Void)? = nil

    @State private var isPresented = false
    @State private var showTask: Task<Void, Never>?
    @State private var anchor = AnchorRef()
    @State private var clickMonitor: Any?

    func body(content: Content) -> some View {
        content
            .background(AnchorProbe { anchor.view = $0 }.allowsHitTesting(false))
            .onHover { hovering in
                showTask?.cancel()
                guard isEnabled else {
                    isPresented = false
                    removeClickMonitor()
                    return
                }
                if hovering {
                    // Installed before the popover presents so it runs before
                    // the popover's own transient-dismissal handling.
                    installClickMonitor()
                    showTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(KBPreferences.helpDelayMilliseconds))
                        guard !Task.isCancelled else { return }
                        isPresented = true
                    }
                } else {
                    isPresented = false
                    removeClickMonitor()
                }
            }
            .onChange(of: isEnabled) { _, enabled in
                showTask?.cancel()
                if !enabled {
                    isPresented = false
                    removeClickMonitor()
                }
            }
            .onDisappear {
                showTask?.cancel()
                removeClickMonitor()
            }
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                text
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: maxWidth, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
            }
            .accessibilityHint(text)
    }

    @MainActor
    private func installClickMonitor() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            let consume = MainActor.assumeIsolated {
                handleClick(event)
            }
            return consume ? nil : event
        }
    }

    @MainActor
    private func removeClickMonitor() {
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
        }
        clickMonitor = nil
    }

    /// Returns true when the event must be consumed because the help was
    /// dismissed and the card action was run.
    @MainActor
    private func handleClick(_ event: NSEvent) -> Bool {
        guard let view = anchor.view,
              view.bounds.width > 0,
              let window = view.window,
              event.window === window
        else { return false }
        let point = view.convert(event.locationInWindow, from: nil)
        guard view.bounds.contains(point) else { return false }
        guard isEnabled else { return false }

        // SwiftUI dismisses the transient popover before this monitor runs, so
        // `isPresented` is already false here. The click is still the one that
        // dismissed the help: consume it and run the card's action so a single
        // click both closes the help and activates the card.
        showTask?.cancel()
        isPresented = false
        removeClickMonitor()
        onActivate?()
        return true
    }
}

extension View {
    /// Shows a popover explanation after 400 ms of hover. The popover stays
    /// while the pointer is over the view and is dismissed when it leaves.
    /// A click on the card closes the help and runs `onActivate` exactly once.
    func hoverHelpPopover(_ text: LocalizedStringKey,
                          maxWidth: CGFloat = 260,
                          isEnabled: Bool = true,
                          onActivate: (() -> Void)? = nil) -> some View {
        modifier(HoverHelpPopover(text: Text(text),
                                  maxWidth: maxWidth,
                                  isEnabled: isEnabled,
                                  onActivate: onActivate))
    }

    /// Verbatim variant for already-localized or system-provided text.
    func hoverHelpPopover(verbatim text: String,
                          maxWidth: CGFloat = 260,
                          isEnabled: Bool = true,
                          onActivate: (() -> Void)? = nil) -> some View {
        modifier(HoverHelpPopover(text: Text(verbatim: text),
                                  maxWidth: maxWidth,
                                  isEnabled: isEnabled,
                                  onActivate: onActivate))
    }
}

/// Holds the AppKit view of the modified content without updating SwiftUI
/// state, so resolving the anchor during layout is harmless.
private final class AnchorRef {
    weak var view: NSView?
}

/// Invisible view used only to learn the anchor's window and bounds.
private struct AnchorProbe: NSViewRepresentable {
    let onResolve: (NSView?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = ProbeView()
        view.onResolve = onResolve
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let view = nsView as? ProbeView else { return }
        view.onResolve = onResolve
        view.report()
    }

    final class ProbeView: NSView {
        var onResolve: ((NSView?) -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            report()
        }

        func report() {
            onResolve?(self)
        }
    }
}
