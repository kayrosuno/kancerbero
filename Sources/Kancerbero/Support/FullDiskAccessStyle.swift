import SwiftUI
import KancerberoCore

/// Shared copy and color for the Full Disk Access row, banner, alert and guide,
/// so the same permission is described consistently everywhere.
extension AppModel {
    var fullDiskAccessValue: String {
        switch fullDiskAccess {
        case .granted: return String(localized: "Granted", comment: "Full Disk Access state")
        case .denied: return String(localized: "Not granted", comment: "Full Disk Access state")
        case .unknown: return String(localized: "Unknown", comment: "Full Disk Access state")
        }
    }

    var fullDiskAccessTint: Color {
        switch fullDiskAccess {
        case .granted: return .green
        case .denied: return .orange
        case .unknown: return .gray
        }
    }

    var fullDiskAccessDetail: String {
        switch fullDiskAccess {
        case .granted:
            return String(
                localized: "Kancerbero can read data protected by macOS, including other apps' containers and group containers. The grant also covers the background helper.",
                comment: "Full Disk Access explanation")
        case .denied:
            if usingDaemon && daemonIsRoot {
                return String(
                    localized: "macOS protects other apps' data. The root helper does not bypass TCC; allow Kancerbero in Privacy & Security → Full Disk Access to remove their containers and protected leftovers.",
                    comment: "Full Disk Access explanation")
            }
            return String(
                localized: "macOS protects other apps' data. Allow Kancerbero in Privacy & Security → Full Disk Access to remove their containers and protected leftovers.",
                comment: "Full Disk Access explanation")
        case .unknown:
            return String(
                localized: "No protected test path was available, so Kancerbero cannot confirm the permission. Open System Settings → Privacy & Security → Full Disk Access to check.",
                comment: "Full Disk Access explanation")
        }
    }

    var fullDiskAccessBannerDetail: String {
        String(
            localized: "macOS protects other apps' data. Their containers, group containers and Application Scripts cannot be removed until Kancerbero is allowed. After granting access, restart Kancerbero if this message remains.",
            comment: "Full Disk Access banner")
    }

    var fullDiskAccessAlertGuidance: String {
        String(
            localized: "macOS protects other apps' data. Allow Kancerbero in System Settings → Privacy & Security → Full Disk Access and try again.",
            comment: "Full Disk Access alert")
    }
}
