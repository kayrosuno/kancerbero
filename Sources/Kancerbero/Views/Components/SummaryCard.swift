import SwiftUI

struct SummaryCard: View {
    let title: LocalizedStringKey
    let value: String
    let caption: LocalizedStringKey
    let systemImage: String
    let tint: Color
    var sparkline: [Double]? = nil
    var action: (() -> Void)? = nil
    var isSelected = false
    var filterHint: LocalizedStringKey? = nil
    var fillsHeight = false
    /// Horizontal, shorter layout used by the Disk → Volumes cards.
    var compact = false
    /// Help shown after hovering the card. A click while it is visible runs
    /// the card's `action` too.
    var helpText: LocalizedStringKey? = nil
    /// Single-line strip: icon, title, value and caption share one row.
    var singleLine = false

    @State private var hovering = false

    private let sparklineHeight: CGFloat = 20

    private var isInteractive: Bool { action != nil }
    /// Selectable cards that are not active are shown entirely in gray.
    private var isInactive: Bool { isInteractive && !isSelected }

    var body: some View {
        if let helpText {
            cardBody.hoverHelpPopover(helpText, onActivate: action)
        } else {
            cardBody
        }
    }

    @ViewBuilder
    private var cardBody: some View {
        Group {
            if let action {
                Button(action: action) { card }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("\(Text(title)): \(value), \(Text(caption))"))
                    .accessibilityHint(filterHint ?? "Toggle filter")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
            } else {
                card
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text("\(Text(title)): \(value), \(Text(caption))"))
            }
        }
    }

    private var card: some View {
        Group {
            if singleLine {
                singleLineContent
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
            } else if compact {
                compactContent
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
            } else {
                regularContent
                    .padding(10)
            }
        }
        .frame(maxWidth: .infinity,
               maxHeight: fillsHeight ? .infinity : nil,
               alignment: fillsHeight ? .topLeading : .leading)
        .cardHighlight(tint,
                       cornerRadius: 12,
                       isEmphasized: isSelected,
                       animatesHover: isInteractive)
        .scaleEffect(hovering ? 1.012 : 1)
        .onHover { value in
            guard isInteractive else { return }
            withAnimation(.snappy(duration: 0.2)) { hovering = value }
        }
    }

    // MARK: - Layouts

    private var regularContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                iconBadge()
                Spacer(minLength: 2)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if isSelected { checkmark }
            }

            Text(value)
                .font(.system(size: 19, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.65)

            Text(caption)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            if let sparkline {
                if sparkline.isEmpty {
                    // Reserve the chart's height before the first sample arrives
                    // so the grid row (and everything below it) does not jump.
                    Color.clear
                        .frame(height: sparklineHeight)
                } else {
                    Sparkline(values: sparkline, tint: tint)
                        .frame(height: sparklineHeight)
                }
            }
        }
    }

    private var singleLineContent: some View {
        HStack(spacing: 6) {
            iconBadge(size: 20, glyph: 10, corner: 5, inactive: isInactive)

            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isInactive ? Color.gray : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Text(value)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isInactive ? Color.gray : Color.primary)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Text(caption)
                .font(.system(size: 9))
                .foregroundStyle(isInactive ? Color.gray : Color.secondary.opacity(0.7))
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            // Always reserve the checkmark's width so selecting or
            // deselecting never changes how the text scales.
            checkmark
                .opacity(isSelected ? 1 : 0)
                .accessibilityHidden(!isSelected)
        }
    }

    private var compactContent: some View {
        HStack(alignment: .center, spacing: 7) {
            iconBadge(size: 20, glyph: 10, corner: 5)

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value)
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)

                    Text(title)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Spacer(minLength: 2)

                    if isSelected { checkmark }
                }

                Text(caption)
                    .font(.system(size: 7.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private func iconBadge(size: CGFloat = 22,
                           glyph: CGFloat = 11,
                           corner: CGFloat = 6,
                           inactive: Bool = false) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: glyph, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(inactive
                          ? AnyShapeStyle(Color.gray)
                          : AnyShapeStyle(KBTheme.gradient(tint)))
            )
    }

    private var checkmark: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(tint)
    }
}
