import SwiftUI

/// Presentation state for the menu bar agent, derived from
/// `MenuBarAgentModel`.
@MainActor
struct MenuBarStatus {
    enum Indicator: Equatable {
        case running
        case attention
        case disabled
        case failed

        var tint: Color {
            switch self {
            case .running: return .green
            case .attention: return .orange
            case .disabled: return .gray
            case .failed: return .red
            }
        }
    }

    let health: FilterHealth
    let ruleCount: Int
    let allowCount: Int
    let denyCount: Int
    let askCount: Int
    let processedFlows: Int
    let allowedFlows: Int
    let deniedFlows: Int
    let pendingCount: Int
    let blockAllArmed: Bool
    let blockAllEnforced: Bool
    let dnsCapturing: Bool

    init(model: MenuBarAgentModel) {
        var allow = 0
        var deny = 0
        var ask = 0
        for rule in model.rules {
            switch rule.policy {
            case .allow: allow += 1
            case .deny: deny += 1
            case .ask: ask += 1
            }
        }
        health = model.filterHealth
        ruleCount = model.rules.count
        allowCount = allow
        denyCount = deny
        askCount = ask
        processedFlows = model.status?.processedFlows ?? 0
        allowedFlows = model.status?.allowedFlows ?? 0
        deniedFlows = model.status?.deniedFlows ?? 0
        pendingCount = model.pending.count
        blockAllArmed = model.blockAllNewConnections
        blockAllEnforced = model.blockAllNewConnections && model.filterHealth == .running
        dnsCapturing = model.dnsCapturing
    }

    var indicator: Indicator {
        if case .failed = health { return .failed }
        if health == .running {
            return pendingCount > 0 ? .attention : .running
        }
        switch health {
        case .requiresApproval, .activating, .configuredNotRunning:
            return .attention
        case .disabled, .notInstalled, .unsupported:
            return pendingCount > 0 ? .attention : .disabled
        case .running, .failed:
            return .disabled
        }
    }

    var iconOpacity: Double {
        switch health {
        case .disabled, .notInstalled, .unsupported:
            return 0.55
        case .running, .configuredNotRunning, .requiresApproval,
             .activating, .failed:
            return 1
        }
    }

    var blockAllTint: Color {
        blockAllEnforced ? KBTheme.approvalDenyTint : .orange
    }

    var accessibilityLabel: String {
        var parts = [String(localized: "Network filter", comment: "Menu bar accessibility label")
                     + ": " + health.systemValue]
        parts.append(String(localized: "\(ruleCount) rules", comment: "Menu bar accessibility label"))
        if pendingCount > 0 {
            parts.append(String(localized: "\(pendingCount) waiting", comment: "Menu bar accessibility label"))
        }
        if blockAllArmed {
            parts.append(blockAllEnforced
                ? String(localized: "Blocking all new network connections", comment: "Menu bar accessibility label")
                : String(localized: "Block all new connections armed", comment: "Menu bar accessibility label"))
        }
        if dnsCapturing {
            parts.append(String(localized: "DNS capture on", comment: "Menu bar accessibility label"))
        }
        return parts.joined(separator: " · ")
    }

    var helpText: String {
        var lines = [health.help]
        if pendingCount > 0 {
            lines.append(String(localized: "\(pendingCount) waiting", comment: "Menu bar help"))
        }
        if blockAllArmed {
            lines.append(blockAllEnforced
                ? String(localized: "Blocking all new network connections", comment: "Menu bar help")
                : String(localized: "Block all new connections armed", comment: "Menu bar help"))
        }
        if dnsCapturing {
            lines.append(String(localized: "DNS capture on", comment: "Menu bar help"))
        }
        return lines.joined(separator: "\n")
    }
}

/// The subset of `MenuBarStatus` the menu bar label draws. Kept small and
/// equatable so flow counters (processed/allowed/denied) changing in the
/// status do not invalidate the label and redraw the `NSStatusItem`.
@MainActor
struct MenuBarBadge: Equatable {
    var indicator: MenuBarStatus.Indicator = .disabled
    var iconOpacity: Double = 1
    var pendingCount: Int = 0
    var blockAllArmed: Bool = false
    var blockAllEnforced: Bool = false
    var dnsCapturing: Bool = false
    var accessibilityLabel: String = ""
    var helpText: String = ""

    init() {}

    init(status: MenuBarStatus) {
        indicator = status.indicator
        iconOpacity = status.iconOpacity
        pendingCount = status.pendingCount
        blockAllArmed = status.blockAllArmed
        blockAllEnforced = status.blockAllEnforced
        dnsCapturing = status.dnsCapturing
        accessibilityLabel = status.accessibilityLabel
        helpText = status.helpText
    }
}
