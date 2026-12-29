import AppKit
import SwiftUI

/// Draggable vertical handle between two horizontal panels. Callers own the
/// fraction and the clamping rules.
struct PanelResizeDivider: View {
    let height: CGFloat
    let width: CGFloat
    let fraction: CGFloat
    let availableWidth: CGFloat
    let accessibilityLabel: LocalizedStringKey
    let help: LocalizedStringKey
    let clamp: (CGFloat) -> CGFloat
    let onResize: (CGFloat) -> Void

    @State private var startFraction: CGFloat?
    @State private var hovering = false

    var body: some View {
        ZStack {
            Color.clear
            Rectangle()
                .fill(hovering
                      ? Color.accentColor.opacity(0.8)
                      : Color.primary.opacity(0.18))
                .frame(width: 1)
            Capsule()
                .fill(hovering
                      ? Color.accentColor.opacity(0.9)
                      : Color.primary.opacity(0.22))
                .frame(width: 3, height: 36)
        }
        .frame(width: width, height: height)
        .contentShape(Rectangle())
        .highPriorityGesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let base = startFraction ?? fraction
                    if startFraction == nil {
                        startFraction = fraction
                    }
                    guard availableWidth > 0 else { return }
                    let candidate = base + value.translation.width / availableWidth
                    let next = clamp(candidate)
                    if next != fraction {
                        onResize(next)
                    }
                }
                .onEnded { _ in
                    startFraction = nil
                }
        )
        .onHover { inside in
            hovering = inside
            (inside ? NSCursor.resizeLeftRight : NSCursor.arrow).set()
        }
        .onDisappear {
            NSCursor.arrow.set()
        }
        .help(help)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("Drag left or right")
        .accessibilityValue("\(Int((fraction * 100).rounded())) percent")
    }
}

/// Draggable horizontal handle between two stacked panels. Callers own the
/// tracked height and the clamping rules; `dragDirection` is +1 when dragging
/// down grows the tracked panel (panel above the divider) and -1 when it
/// shrinks it (panel below).
struct HorizontalPanelResizeDivider: View {
    let availableHeight: CGFloat
    let currentHeight: CGFloat
    let dragDirection: CGFloat
    let accessibilityLabel: LocalizedStringKey
    let help: LocalizedStringKey
    let clamp: (CGFloat) -> CGFloat
    let onResize: (CGFloat) -> Void

    @State private var startHeight: CGFloat?
    @State private var hovering = false

    var body: some View {
        ZStack {
            Color.clear
            Rectangle()
                .fill(hovering
                      ? Color.accentColor.opacity(0.8)
                      : Color.primary.opacity(0.18))
                .frame(height: 1)
            Capsule()
                .fill(hovering
                      ? Color.accentColor.opacity(0.9)
                      : Color.primary.opacity(0.22))
                .frame(width: 36, height: 3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .highPriorityGesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let base = startHeight ?? currentHeight
                    if startHeight == nil {
                        startHeight = currentHeight
                    }
                    let candidate = base + dragDirection * value.translation.height
                    let next = clamp(candidate)
                    if next != currentHeight {
                        onResize(next)
                    }
                }
                .onEnded { _ in
                    startHeight = nil
                }
        )
        .onHover { inside in
            hovering = inside
            (inside ? NSCursor.resizeUpDown : NSCursor.arrow).set()
        }
        .onDisappear {
            NSCursor.arrow.set()
        }
        .help(help)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("Drag up or down")
        .accessibilityValue(
            "\(Int((currentHeight / max(availableHeight, 1) * 100).rounded())) percent")
    }
}
