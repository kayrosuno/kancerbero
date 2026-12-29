import SwiftUI

struct SectionStat: Identifiable {
    let id: String
    let value: Int
    let title: LocalizedStringKey
    let systemImage: String
    let tint: Color
}

/// Large at-a-glance counters shown beside the tab pills. Each number keeps
/// its own tint while the container picks up the selected tab's accent.
/// Same height as `PillTabBar` so both align in the header row.
struct SectionStatsStrip: View {
    let accent: Color
    let stats: [SectionStat]

    static let height: CGFloat = 37

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(stats.enumerated()), id: \.element.id) { index, stat in
                if index > 0 {
                    Rectangle()
                        .fill(.quaternary.opacity(0.7))
                        .frame(width: 1, height: 18)
                }

                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: stat.systemImage)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(stat.tint)
                    Text(stat.value.formatted())
                        .font(.system(size: 16, weight: .semibold,
                                      design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                    Text(stat.title)
                        .font(.system(size: 10, weight: .semibold))
                        .textCase(.uppercase)
                        .tracking(0.5)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 6)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(stat.value) \(stat.title)")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: Self.height)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.regularMaterial)
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: [accent.opacity(0.12), .clear],
                                     startPoint: .topLeading,
                                     endPoint: .bottomTrailing))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [accent.opacity(0.35),
                                 Color.primary.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
        .shadow(color: .black.opacity(0.06), radius: 10, y: 4)
        .accessibilityElement(children: .contain)
    }
}
