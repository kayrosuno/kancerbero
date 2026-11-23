import SwiftUI

/// Custom help popover for compact labels and cards. It replaces `.help(...)`
/// so only one window is shown: it appears after 400 ms of hover and stays
/// visible while the pointer remains over the content.
struct HoverHelpPopover: ViewModifier {
    let text: String
    var maxWidth: CGFloat = 260

    @State private var isPresented = false
    @State private var showTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                showTask?.cancel()
                if hovering {
                    showTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(KBPreferences.helpDelayMilliseconds))
                        guard !Task.isCancelled else { return }
                        isPresented = true
                    }
                } else {
                    isPresented = false
                }
            }
            .onDisappear {
                showTask?.cancel()
            }
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                Text(text)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: maxWidth, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
            }
            .accessibilityHint(text)
    }
}

extension View {
    /// Shows a popover explanation after 400 ms of hover. The popover stays
    /// while the pointer is over the view and is dismissed when it leaves.
    func hoverHelpPopover(_ text: String, maxWidth: CGFloat = 260) -> some View {
        modifier(HoverHelpPopover(text: text, maxWidth: maxWidth))
    }
}
