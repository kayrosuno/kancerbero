import SwiftUI

struct MeterSegment: Identifiable {
    let id: String
    let value: Double
    let color: Color

    init(id: String, value: Double, color: Color) {
        self.id = id
        self.value = max(0, value)
        self.color = color
    }
}

/// Proportional segmented bar used by the per-core CPU meters and the memory
/// breakdown. Values are normalised by their sum; a zero total leaves the
/// background visible. The bar is rectangular with a 1 pt corner so it reads
/// as a hard-edged meter next to the per-core bar history.
struct SegmentedMeter: View {
    let segments: [MeterSegment]
    var height: CGFloat = 8
    var accessibilityLabel: LocalizedStringKey = "Usage"

    private var total: Double {
        segments.reduce(0) { $0 + $1.value }
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(.quaternary.opacity(0.3))
                if total > 0 {
                    HStack(spacing: 0) {
                        ForEach(segments) { segment in
                            Rectangle()
                                .fill(segment.color)
                                .frame(width: proxy.size.width * segment.value / total)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 1, style: .continuous))
                }
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue)
    }

    private var accessibilityValue: String {
        segments
            .map { "\($0.id) \(Int(($0.value / max(total, 1)) * 100))%" }
            .joined(separator: ", ")
    }
}

struct MeterLegendItem {
    let label: LocalizedStringKey
    let value: String
    let color: Color

    init(_ label: LocalizedStringKey, value: String, color: Color) {
        self.label = label
        self.value = value
        self.color = color
    }
}

struct MeterLegend: View {
    let items: [MeterLegendItem]
    var minItemWidth: CGFloat = 96
    /// Keeps each value right after its label instead of pushing it to the
    /// far edge of the grid column.
    var inlineValues = false

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: minItemWidth), spacing: 10)]
    }

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 5) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(item.color)
                        .frame(width: 7, height: 7)
                    Text(item.label)
                        .foregroundStyle(.secondary)
                    if !inlineValues {
                        Spacer(minLength: 2)
                    }
                    Text(item.value)
                        .monospacedDigit()
                        .foregroundStyle(.primary.opacity(0.8))
                }
                .font(.system(size: 10))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
        }
    }
}
