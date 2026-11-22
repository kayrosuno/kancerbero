import SwiftUI

struct SummaryCard: View {
    let title: String
    let value: String
    let caption: String
    let systemImage: String
    let tint: Color
    var sparkline: [Double]? = nil
    var action: (() -> Void)? = nil
    var isSelected = false
    var filterHint: String? = nil
    var fillsHeight = false
    /// Horizontal, shorter layout used by the Disk → Volumes cards.
    var compact = false

    @State private var hovering = false

    private let sparklineHeight: CGFloat = 20

    private var isInteractive: Bool { action != nil }

    var body: some View {
        Group {
            if let action {
                Button(action: action) { card }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(title): \(value), \(caption)")
                    .accessibilityHint(filterHint ?? "Toggle filter")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
            } else {
                card
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(title): \(value), \(caption)")
            }
        }
    }

    private var card: some View {
        Group {
            if compact {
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
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.regularMaterial)
        }
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(tint.opacity(0.10))
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isSelected
                        ? AnyShapeStyle(tint.opacity(0.9))
                        : AnyShapeStyle(LinearGradient(
                            colors: [tint.opacity(0.28), Color.white.opacity(0.04)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing)),
                    lineWidth: isSelected ? 1.5 : 1
                )
        }
        .shadow(color: .black.opacity(hovering ? 0.16 : 0.05),
                radius: hovering ? 12 : 6,
                y: hovering ? 5 : 2)
        .scaleEffect(hovering ? 1.012 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                           corner: CGFloat = 6) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: glyph, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(KBTheme.gradient(tint))
            )
    }

    private var checkmark: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(tint)
    }
}
