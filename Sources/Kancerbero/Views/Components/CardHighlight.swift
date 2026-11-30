import SwiftUI

/// Tinted dashboard card surface matching `NetworkStatisticsCard`: material
/// base, tinted gradient wash, gradient border and a stronger border and
/// shadow while the pointer is over the card.
struct CardHighlight: ViewModifier {
    let primary: Color
    let secondary: Color
    var showsBorder = true
    var cornerRadius: CGFloat = KBTheme.smallRadius
    /// Selected/focused card: keeps the strong border and tinted fill even
    /// when the pointer is elsewhere.
    var isEmphasized = false
    /// Cards without an action keep a static surface (no hover animation).
    var animatesHover = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var borderStyle: AnyShapeStyle {
        if isEmphasized { return AnyShapeStyle(primary.opacity(0.9)) }
        let opacity = hovering ? 0.55 : 0.30
        return AnyShapeStyle(LinearGradient(
            colors: [primary.opacity(opacity), secondary.opacity(opacity)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing))
    }

    private var borderWidth: CGFloat {
        isEmphasized || hovering ? 1.5 : 1
    }

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(LinearGradient(
                        colors: [primary.opacity(0.09), secondary.opacity(0.05), .clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing))
                if isEmphasized {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(primary.opacity(0.10))
                }
            }
            .overlay {
                if showsBorder {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(borderStyle, lineWidth: borderWidth)
                }
            }
            .shadow(color: .black.opacity(hovering ? 0.16 : 0.06),
                    radius: hovering ? 12 : 10,
                    y: hovering ? 5 : 4)
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .onHover { value in
                guard animatesHover, !reduceMotion else { return }
                withAnimation(.snappy(duration: 0.2)) { hovering = value }
            }
    }
}

extension View {
    /// Highlighted card surface with a tinted wash, gradient border and a
    /// stronger border/shadow on hover.
    func cardHighlight(_ tint: Color,
                       secondary: Color? = nil,
                       cornerRadius: CGFloat = KBTheme.smallRadius,
                       isEmphasized: Bool = false,
                       animatesHover: Bool = true) -> some View {
        modifier(CardHighlight(primary: tint,
                               secondary: secondary ?? tint,
                               showsBorder: true,
                               cornerRadius: cornerRadius,
                               isEmphasized: isEmphasized,
                               animatesHover: animatesHover))
    }

    /// Tinted wash and hover shadow without a border, for cards that keep their
    /// own focus-dependent border.
    func cardHighlightWash(_ tint: Color,
                           secondary: Color? = nil,
                           cornerRadius: CGFloat = KBTheme.smallRadius,
                           isEmphasized: Bool = false,
                           animatesHover: Bool = true) -> some View {
        modifier(CardHighlight(primary: tint,
                               secondary: secondary ?? tint,
                               showsBorder: false,
                               cornerRadius: cornerRadius,
                               isEmphasized: isEmphasized,
                               animatesHover: animatesHover))
    }
}
