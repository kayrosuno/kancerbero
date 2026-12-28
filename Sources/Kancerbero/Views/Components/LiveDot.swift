import SwiftUI

/// Shared state for the live/paused indicators shown on cards, the sidebar
/// header and the status bar.
enum LiveStatus: Equatable {
    case live
    case paused
    case loading
    case unavailable

    var isLive: Bool { self == .live }

    var label: LocalizedStringKey {
        switch self {
        case .live: return "live"
        case .paused: return "paused"
        case .loading: return "loading"
        case .unavailable: return "unavailable"
        }
    }

    var accessibilityLabel: LocalizedStringKey {
        switch self {
        case .live: return "Live data"
        case .paused: return "No recent data"
        case .loading: return "Loading data"
        case .unavailable: return "Data unavailable"
        }
    }
}

/// Expanding ring driven by wall-clock time rather than a repeating SwiftUI
/// animation. Each window derives the same phase independently, so opening
/// another window cannot reset or shift the pulse.
///
/// Drawn in a Canvas around the explicit center of a fixed-size frame so it
/// stays exactly concentric with the filled dot it surrounds.
///
/// The timeline ticks at 2 Hz instead of `.animation`: the ring's fade runs
/// over 2.2 s, so a display-rate redraw (up to 120 Hz on ProMotion) only burns
/// energy without changing what is visible.
struct PulseRing: View {
    var color: Color
    var diameter: CGFloat = 8
    var maximumScale: CGFloat = 1.9
    var duration: TimeInterval = 2.2
    var lineWidth: CGFloat = 0.75
    var maximumOpacity: Double = 0.6

    var body: some View {
        let side = diameter * maximumScale
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let raw = context.date.timeIntervalSinceReferenceDate
                .truncatingRemainder(dividingBy: duration) / duration
            let phase = raw < 0 ? raw + 1 : raw
            // Gentle ease-out; the ring fades while it expands.
            let eased = 1 - pow(1 - phase, 2)
            let radius = diameter * (1 + (maximumScale - 1) * eased) / 2
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let rect = CGRect(x: center.x - radius, y: center.y - radius,
                                  width: radius * 2, height: radius * 2)
                context.opacity = maximumOpacity * (1 - phase)
                context.stroke(Path(ellipseIn: rect),
                               with: .color(color),
                               lineWidth: lineWidth)
            }
            .frame(width: side, height: side)
        }
        .frame(width: side, height: side)
        .allowsHitTesting(false)
    }
}

struct LiveDot: View {
    var isLive: Bool
    var size: CGFloat = 20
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
        .frame(width: size, height: size)
        .accessibilityLabel(isLive ? "Live data" : "No recent data")
    }
}

/// Text-only status used in the Network statistics and Disk statistics card
/// headers (no dot there).
struct LiveStatusText: View {
    let status: LiveStatus
    var size: CGFloat = 8

    var body: some View {
        Text(status.label)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(.tertiary)
            .lineLimit(1)
    }
}

/// Dot plus text used in the sidebar header and the bottom status bar.
struct LiveStatusView: View {
    let status: LiveStatus
    var fontSize: CGFloat = 9

    var body: some View {
        HStack(spacing: 2) {
            LiveDot(isLive: status.isLive, size: 14)
                .accessibilityHidden(true)
            LiveStatusText(status: status, size: fontSize)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.accessibilityLabel)
        .help(Text(status.accessibilityLabel))
    }
}
