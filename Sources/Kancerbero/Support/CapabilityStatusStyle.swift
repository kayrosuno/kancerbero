import SwiftUI

/// Didactic presentation of `net.statistics_privcheck`, shared by the status
/// bar, the sidebar and System status.
extension AppModel {
    var trafficAccessLabel: String {
        switch privcheck {
        case 0: return String(localized: "Traffic data: full", comment: "Traffic access status")
        case 1...: return String(localized: "Traffic data: limited", comment: "Traffic access status")
        default: return String(localized: "Traffic data: n/a", comment: "Traffic access status")
        }
    }

    var trafficAccessShortLabel: String {
        switch privcheck {
        case 0: return String(localized: "Traffic full", comment: "Traffic access status, compact")
        case 1...: return String(localized: "Traffic limited", comment: "Traffic access status, compact")
        default: return String(localized: "Traffic n/a", comment: "Traffic access status, compact")
        }
    }

    var trafficAccessValue: String {
        switch privcheck {
        case 0: return String(localized: "Full", comment: "Traffic access value")
        case 1...: return String(localized: "Limited", comment: "Traffic access value")
        default: return String(localized: "Unavailable", comment: "Traffic access value")
        }
    }

    var trafficAccessDetail: String {
        switch privcheck {
        case 0:
            return String(
                localized: "NetworkStatistics reports per-process traffic (net.statistics_privcheck = 0).",
                comment: "Traffic access explanation")
        case 1...:
            return String(
                localized: "Per-process traffic is degraded: this process lacks Apple's private NetworkStatistics entitlement (net.statistics_privcheck = \(privcheck)). Interface totals are still accurate.",
                comment: "Traffic access explanation")
        default:
            return String(
                localized: "net.statistics_privcheck could not be read; per-process traffic may be incomplete.",
                comment: "Traffic access explanation")
        }
    }

    var trafficAccessTint: Color {
        switch privcheck {
        case 0: return .green
        case 1...: return .orange
        default: return .gray
        }
    }

    var trafficAccessHelp: String {
        switch privcheck {
        case 0:
            return String(
                localized: "Traffic data: full. net.statistics_privcheck = 0, so NetworkStatistics reports per-process traffic.",
                comment: "Traffic access help")
        case 1...:
            return String(
                localized: "Traffic data: limited. net.statistics_privcheck = \(privcheck): this process lacks Apple's private NetworkStatistics entitlement, so per-process traffic falls back to degraded mode.",
                comment: "Traffic access help")
        default:
            return String(
                localized: "Traffic data: n/a. net.statistics_privcheck could not be read.",
                comment: "Traffic access help")
        }
    }
}
