import SwiftUI

/// Capsule chip with an icon, an optional label and a value. Shared by the
/// Volume detail card header and the tree card header so both use the same
/// visual language.
struct DiskHeaderChip: View {
    let icon: String
    let label: String
    let value: String
    let tint: Color
    /// The detail card's capacity chip: larger type and a stronger tint.
    var emphasized = false
    /// Icon and value only, for narrow headers.
    var showsLabel = true
    var help: String? = nil

    static let capacityTint = Color(.sRGB, red: 0.161, green: 0.620,
                                    blue: 0.941, opacity: 1)

    /// Compact height for the header above the details table.
    static let height: CGFloat = 18

    var body: some View {
        HStack(spacing: 1.5) {
            Image(systemName: icon)
                .font(.system(size: emphasized ? 8.5 : 8, weight: .semibold))
                .foregroundStyle(tint)
            if showsLabel {
                Text(label)
                    .font(.system(size: emphasized ? 7.5 : 7, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(size: emphasized ? 9.5 : 9, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, emphasized ? 4 : 3)
        .frame(height: Self.height)
        .background {
            Capsule().fill(tint.opacity(emphasized ? 0.16 : 0.14))
        }
        .overlay {
            Capsule().strokeBorder(tint.opacity(emphasized ? 0.45 : 0.32),
                                   lineWidth: 0.75)
        }
        .fixedSize()
        .help(help ?? "\(label) \(value)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(value)")
    }
}
