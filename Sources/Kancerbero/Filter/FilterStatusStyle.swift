import SwiftUI
import KancerberoFilterContract

/// Single source of truth for how the network filter is presented in the
/// status bar, the sidebar footer and System status.
///
/// `FilterController.State.enabled` only proves that macOS has a saved filter
/// configuration (`NEFilterManager.isEnabled`). It does not prove that the
/// system extension was approved and is running, so `.enabled` is split using
/// XPC reachability.
enum FilterHealth: Equatable {
    case running
    case configuredNotRunning
    case disabled
    case notInstalled
    case requiresApproval
    case activating
    case unsupported
    case failed(String)

    /// Compact status-bar wording.
    var shortLabel: String {
        switch self {
        case .running: return String(localized: "Filter", comment: "Network filter status")
        case .configuredNotRunning: return String(localized: "Filter idle", comment: "Network filter status")
        case .disabled: return String(localized: "Filter off", comment: "Network filter status")
        case .requiresApproval: return String(localized: "Approval", comment: "Network filter status")
        case .activating: return String(localized: "Filter…", comment: "Network filter status")
        case .notInstalled, .unsupported:
            return String(localized: "No filter", comment: "Network filter status")
        case .failed: return String(localized: "Error", comment: "Network filter status")
        }
    }

    /// Sidebar wording: spell out that this is the Network Extension.
    var sidebarLabel: String {
        switch self {
        case .running:
            return String(localized: "Network extension filter: on", comment: "Network filter sidebar status")
        case .configuredNotRunning:
            return String(localized: "Network extension filter: not running", comment: "Network filter sidebar status")
        case .disabled:
            return String(localized: "Network extension filter: off", comment: "Network filter sidebar status")
        case .requiresApproval:
            return String(localized: "Network extension filter: approval", comment: "Network filter sidebar status")
        case .activating:
            return String(localized: "Network extension filter: starting", comment: "Network filter sidebar status")
        case .notInstalled, .unsupported:
            return String(localized: "Network extension filter: unavailable", comment: "Network filter sidebar status")
        case .failed:
            return String(localized: "Network extension filter: error", comment: "Network filter sidebar status")
        }
    }

    /// Status-bar and sidebar tint.
    var tint: Color {
        switch self {
        case .running: return .green
        case .configuredNotRunning, .disabled, .notInstalled,
             .requiresApproval, .activating: return .orange
        case .failed: return .red
        case .unsupported: return .gray
        }
    }

    var help: String {
        switch self {
        case .running:
            return String(localized: "Network filter: running and connected", comment: "Network filter help")
        case .configuredNotRunning:
            return String(
                localized: "Network filter: enabled in macOS, but the network extension is not answering. Turn on Kancerbero Filter in System Settings → General → Login Items & Extensions → Network Extensions.",
                comment: "Network filter help")
        case .disabled:
            return String(localized: "Network filter: disabled", comment: "Network filter help")
        case .requiresApproval:
            return String(
                localized: "Network filter: approval required — open System Settings → General → Login Items & Extensions → Network Extensions.",
                comment: "Network filter help")
        case .activating:
            return String(localized: "Network filter: activating…", comment: "Network filter help")
        case .notInstalled:
            return String(localized: "Network filter: not installed", comment: "Network filter help")
        case .unsupported:
            return String(localized: "Network filter: unsupported build", comment: "Network filter help")
        case .failed(let message):
            return String(localized: "Network filter: failed — \(message)", comment: "Network filter help")
        }
    }

    /// Severity used by System status. Kept separate from `tint` because
    /// `disabled` is orange in the status bar but informational in System
    /// status, and `unsupported` is gray in the bar but an error there.
    enum Severity {
        case ok
        case info
        case warning
        case error

        var color: Color {
            switch self {
            case .ok: return .green
            case .info: return .blue
            case .warning: return .orange
            case .error: return .red
            }
        }

        var icon: String {
            switch self {
            case .ok: return "checkmark.circle.fill"
            case .info: return "info.circle.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .error: return "xmark.octagon.fill"
            }
        }
    }

    var severity: Severity {
        switch self {
        case .running: return .ok
        case .disabled: return .info
        case .notInstalled, .requiresApproval, .activating,
             .configuredNotRunning: return .warning
        case .unsupported, .failed: return .error
        }
    }

    /// Value shown next to the row title in System status and in
    /// accessibility labels.
    var systemValue: String {
        switch self {
        case .running: return String(localized: "Running", comment: "Network filter status value")
        case .configuredNotRunning: return String(localized: "Not running", comment: "Network filter status value")
        case .disabled: return String(localized: "Disabled", comment: "Network filter status value")
        case .notInstalled: return String(localized: "Not installed", comment: "Network filter status value")
        case .requiresApproval: return String(localized: "Approval required", comment: "Network filter status value")
        case .activating: return String(localized: "Activating…", comment: "Network filter status value")
        case .unsupported: return String(localized: "Unsupported build", comment: "Network filter status value")
        case .failed: return String(localized: "Failed", comment: "Network filter status value")
        }
    }

    /// Detail shown under the "Filter extension" row in System status.
    func systemDetail(failureGuidance: String?) -> String {
        switch self {
        case .running:
            return String(localized: "The filter extension is running and reporting flows.",
                          comment: "Network filter system detail")
        case .configuredNotRunning:
            return String(
                localized: "The filter is configured in macOS, but the network extension is not answering. Turn on Kancerbero Filter in System Settings → General → Login Items & Extensions → Network Extensions.",
                comment: "Network filter system detail")
        case .disabled:
            return String(
                localized: "Not enabled. Enabling installs the system extension and asks for approval in Settings if macOS has not approved it yet.",
                comment: "Network filter system detail")
        case .notInstalled:
            return String(
                localized: "Install the filter system extension, then turn it on in System Settings → General → Login Items & Extensions → Network Extensions.",
                comment: "Network filter system detail")
        case .requiresApproval:
            return String(
                localized: "Open System Settings → General → Login Items & Extensions → Network Extensions and turn on Kancerbero Filter.",
                comment: "Network filter system detail")
        case .activating:
            return String(localized: "Waiting for macOS to activate the system extension.",
                          comment: "Network filter system detail")
        case .unsupported:
            return String(
                localized: "This build does not carry the filter system-extension entitlements. Sign with Developer ID and provisioning profiles via Config/Signing.local.xcconfig.",
                comment: "Network filter system detail")
        case .failed(let message):
            return [message, failureGuidance].compactMap { $0 }.joined(separator: " ")
        }
    }
}

extension FilterModel {
    /// Resolves the controller state plus XPC reachability exactly once; every
    /// presentation surface reads this.
    var filterHealth: FilterHealth {
        switch controller.state {
        case .unsupported: return .unsupported
        case .notInstalled: return .notInstalled
        case .requiresApproval: return .requiresApproval
        case .activating: return .activating
        case .disabled: return .disabled
        case .failed(let message): return .failed(message)
        case .enabled: return isConnected ? .running : .configuredNotRunning
        }
    }

    var filterStatusLabel: String { filterHealth.shortLabel }
    var filterSidebarLabel: String { filterHealth.sidebarLabel }
    var filterStatusTint: Color { filterHealth.tint }
    var filterStatusHelp: String { filterHealth.help }
}

/// Compact, colored policy pill shared by the Filter rules window and the
/// Processes Guard column. The owning surface decides whether it is wrapped
/// in a Menu (editable) or shown read-only.
struct PolicyBadge: View {
    let policy: FilterPolicy

    var body: some View {
        Text(policy.title)
            .font(.system(size: 9, weight: .semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background {
                Capsule().fill(color.opacity(0.16))
            }
            .foregroundStyle(color)
            .fixedSize()
    }

    private var color: Color {
        switch policy {
        case .ask: return .orange
        case .allow: return .green
        case .deny: return .red
        }
    }
}
