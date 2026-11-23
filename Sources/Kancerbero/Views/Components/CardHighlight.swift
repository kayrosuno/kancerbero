import SwiftUI

/// Tinted dashboard card surface matching `NetworkStatisticsCard`: material
/// base, tinted gradient wash, gradient border and a stronger border and
/// shadow while the pointer is over the card.
struct CardHighlight: ViewModifier {
    let primary: Color
    let secondary: Color
    var showsBorder = true
    var cornerRadius: CGFloat = KBTheme.smallRadius

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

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
            }
            .overlay {
                if showsBorder {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [primary.opacity(hovering ? 0.55 : 0.30),
                                         secondary.opacity(hovering ? 0.55 : 0.30)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing),
                            lineWidth: hovering ? 1.5 : 1)
                }
            }
            .shadow(color: .black.opacity(hovering ? 0.16 : 0.06),
                    radius: hovering ? 12 : 10,
                    y: hovering ? 5 : 4)
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .onHover { value in
                guard !reduceMotion else { return }
                withAnimation(.snappy(duration: 0.2)) { hovering = value }
            }
    }
}

extension View {
    /// Highlighted card surface with a tinted wash, gradient border and a
    /// stronger border/shadow on hover.
    func cardHighlight(_ tint: Color,
                       secondary: Color? = nil,
                       cornerRadius: CGFloat = KBTheme.smallRadius) -> some View {
        modifier(CardHighlight(primary: tint,
                               secondary: secondary ?? tint,
                               showsBorder: true,
                               cornerRadius: cornerRadius))
    }

    /// Tinted wash and hover shadow without a border, for cards that keep their
    /// own focus-dependent border.
    func cardHighlightWash(_ tint: Color,
                           secondary: Color? = nil,
                           cornerRadius: CGFloat = KBTheme.smallRadius) -> some View {
        modifier(CardHighlight(primary: tint,
                               secondary: secondary ?? tint,
                               showsBorder: false,
                               cornerRadius: cornerRadius))
    }
}
