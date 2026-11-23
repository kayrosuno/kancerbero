import SwiftUI

/// Presents a popover after the shared help delay instead of immediately when
/// `isPresented` becomes true. Outside clicks dismiss the popover and the
/// binding is synchronized back to `false`.
struct DelayedPopover<PopoverContent: View>: ViewModifier {
    @Binding var isPresented: Bool
    var arrowEdge: Edge = .bottom
    @ViewBuilder var popoverContent: () -> PopoverContent

    @State private var shown = false
    @State private var showTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .popover(isPresented: $shown, arrowEdge: arrowEdge) {
                popoverContent()
            }
            .onChange(of: isPresented) { _, newValue in
                showTask?.cancel()
                if newValue {
                    showTask = Task { @MainActor in
                        try? await Task.sleep(
                            for: .milliseconds(KBPreferences.helpDelayMilliseconds))
                        guard !Task.isCancelled else { return }
                        shown = true
                    }
                } else {
                    shown = false
                }
            }
            .onChange(of: shown) { _, newValue in
                if !newValue, isPresented {
                    isPresented = false
                }
            }
            .onAppear {
                if isPresented { shown = true }
            }
            .onDisappear {
                showTask?.cancel()
            }
    }
}

extension View {
    /// Popover that waits `KBPreferences.helpDelayMilliseconds` before
    /// appearing after `isPresented` becomes true.
    func delayedPopover<PopoverContent: View>(
        isPresented: Binding<Bool>,
        arrowEdge: Edge = .bottom,
        @ViewBuilder content: @escaping () -> PopoverContent
    ) -> some View {
        modifier(DelayedPopover(isPresented: isPresented,
                                arrowEdge: arrowEdge,
                                popoverContent: content))
    }
}
