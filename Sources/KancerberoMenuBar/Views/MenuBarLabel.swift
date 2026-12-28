import AppKit
import SwiftUI

/// Menu bar item for the login-item agent.
struct MenuBarLabel: View {
    @Environment(MenuBarAgentModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let badge = model.badge

        HStack(spacing: 3) {
            ZStack(alignment: .topTrailing) {
                logo
                    .opacity(badge.iconOpacity)

                Circle()
                    .fill(badge.indicator.tint)
                    .frame(width: 5.5, height: 5.5)
                    .overlay {
                        Circle().strokeBorder(ringColor, lineWidth: 0.5)
                    }
                    .offset(x: 2, y: -1)
                    .accessibilityHidden(true)
            }

            if badge.pendingCount > 0 {
                Text(verbatim: badge.pendingCount > 9 ? "9+" : "\(badge.pendingCount)")
                    .font(.system(size: 9, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(.orange))
            }

            if badge.blockAllArmed {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(badge.blockAllEnforced
                        ? KBTheme.approvalDenyTint : .orange)
                    .help(Text("Block all new connections armed"))
            }

            if badge.dnsCapturing {
                Image(systemName: "globe")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(KBTheme.dnsTint)
                    .help(Text("DNS capture on"))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(badge.accessibilityLabel))
        .help(badge.helpText)
    }

    @ViewBuilder
    private var logo: some View {
        if NSImage(named: "MenuBarIcon") != nil {
            Image("MenuBarIcon")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 18, height: 18)
        } else {
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 18, height: 18)
        }
    }

    private var ringColor: Color {
        colorScheme == .dark ? .black.opacity(0.55) : .white.opacity(0.9)
    }
}
