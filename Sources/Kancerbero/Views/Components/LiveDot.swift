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

/// Soft ring around the live dot. Kept static on purpose: a repeating
/// timeline redraw kept a SwiftUI transaction and the hosting view's layout
/// busy several times per second even when no sample changed. The dot still
/// changes colour/state with the live status.
struct PulseRing: View {
    var color: Color
    var diameter: CGFloat = 8
    var maximumScale: CGFloat = 1.9
    var lineWidth: CGFloat = 0.75
    var maximumOpacity: Double = 0.6

    var body: some View {
        let side = diameter * maximumScale
        let radius = diameter * 1.35 / 2
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let rect = CGRect(x: center.x - radius, y: center.y - radius,
                              width: radius * 2, height: radius * 2)
            context.opacity = maximumOpacity * 0.55
            context.stroke(Path(ellipseIn: rect),
                           with: .color(color),
                           lineWidth: lineWidth)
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
