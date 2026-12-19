import SwiftUI

/// Expanding ring driven by wall-clock time rather than a repeating SwiftUI
/// animation. Each window derives the same phase independently, so opening
/// another window cannot reset or shift the pulse.
struct PulseRing: View {
    var color: Color
    var diameter: CGFloat = 9
    var maximumScale: CGFloat = 2.4
    var duration: TimeInterval = 1.5

    var body: some View {
        TimelineView(.animation) { context in
            let raw = context.date.timeIntervalSinceReferenceDate
                .truncatingRemainder(dividingBy: duration) / duration
            let phase = raw < 0 ? raw + 1 : raw
            // Ease-out curve matching the previous `easeOut` animation.
            let eased = 1 - pow(1 - phase, 3)
            Circle()
                .stroke(color, lineWidth: 1)
                .frame(width: diameter, height: diameter)
                .scaleEffect(1 + (maximumScale - 1) * eased)
                .opacity(0.9 * (1 - phase))
        }
    }
}

struct LiveDot: View {
    var isLive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if isLive && !reduceMotion {
                PulseRing(color: Color.green.opacity(0.45))
            }
            Circle()
                .fill(isLive ? Color.green : Color.secondary)
                .frame(width: 8, height: 8)
        }
        .frame(width: 20, height: 20)
        .accessibilityLabel(isLive ? "Live data" : "No recent data")
    }
}
