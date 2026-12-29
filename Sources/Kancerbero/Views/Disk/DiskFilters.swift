import Foundation
import SwiftUI
import KancerberoCore

enum DiskVolumesFocus: String, CaseIterable, Identifiable, Sendable {
    case disks
    case containers
    case volumes
    case capacity
    case free

    var id: String { rawValue }

    var title: String {
        switch self {
        case .disks: return "Disks"
        case .containers: return "Containers"
        case .volumes: return "Volumes"
        case .capacity: return "Capacity"
        case .free: return "Free"
        }
    }
}

/// Session-only widths for the Disk → Volumes tables. Stored in `DiskUIState`
/// so every disk table shares the same columns while the section is visible.
struct DiskVolumeColumnWidths: Equatable {
    /// Wide enough to keep nested (indented) names readable.
    var name: CGFloat = 183
    /// Device identifiers only (`disk3s1s1`), so it can stay narrow.
    var disk: CGFloat = 62
    /// Fits "Container APFS", "Partition APFS" and "Partition MS-DOS".
    var type: CGFloat = 90
    var size: CGFloat = 46
    var used: CGFloat = 46
    var free: CGFloat = 46
    var mounted: CGFloat = 50
    /// The Mount column absorbs any width left over by the other columns.
    /// Wide enough for the header even when the table has to scroll.
    var mountMinimum: CGFloat = 46

    static let nameRange: ClosedRange<CGFloat> = 110...400
    static let diskRange: ClosedRange<CGFloat> = 62...150
    static let typeRange: ClosedRange<CGFloat> = 58...180
    static let sizeRange: ClosedRange<CGFloat> = 44...100
    static let usedRange: ClosedRange<CGFloat> = 44...110
    static let freeRange: ClosedRange<CGFloat> = 44...110
    static let mountedRange: ClosedRange<CGFloat> = 50...90
    static let mountMinimumRange: ClosedRange<CGFloat> = 46...400

    static func clamp(_ value: CGFloat,
                      to range: ClosedRange<CGFloat>) -> CGFloat {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

/// Layout constants and clamping for the two-panel Volumes layout.
enum DiskVolumesSplit {
    static let dividerWidth: CGFloat = 10
    static let treeMinimumWidth: CGFloat = 300
    static let detailsMinimumWidth: CGFloat = 360
    static let defaultFraction: CGFloat = 0.55
    /// Height of the horizontal divider row between the disk table and the
    /// Volumes panels; the 1 pt line is centered in it.
    static let dividerHeight: CGFloat = 12
    static let diskTableMinimumHeight: CGFloat = 80
    static let panelsMinimumHeight: CGFloat = 220
    static let defaultDiskTableHeight: CGFloat = 140
    /// Approximate SwiftUI inset-table metrics used to size the disk table
    /// to its rows before scrolling is needed.
    static let diskTableHeaderHeight: CGFloat = 28
    static let diskTableRowHeight: CGFloat = 24
    /// Filter row, spacing and card padding above and around the disk table.
    static let diskTableChromeHeight: CGFloat = 42
    /// With many disks the table never takes more than half the available
    /// height, leaving the rest for the panels below.
    static let diskTableMaxFraction: CGFloat = 0.5

    static func clampedFraction(_ fraction: CGFloat,
                                availableWidth: CGFloat) -> CGFloat {
        guard availableWidth > 0, fraction.isFinite else {
            return defaultFraction
        }
        let lower = treeMinimumWidth / availableWidth
        let upper = 1 - detailsMinimumWidth / availableWidth
        guard lower < upper else { return defaultFraction }
        return min(max(fraction, lower), upper)
    }

    static func clampedDiskTableHeight(_ height: CGFloat,
                                       availableHeight: CGFloat) -> CGFloat {
        guard availableHeight > 0 else { return 0 }
        let requested = height.isFinite ? height : defaultDiskTableHeight
        let floor = min(diskTableMinimumHeight, availableHeight * 0.5)
        let ceiling = max(floor, availableHeight - panelsMinimumHeight)
        return min(max(requested, floor), ceiling)
    }

    /// Height that shows every disk row, capped at half the available height.
    static func fittedDiskTableHeight(diskCount: Int,
                                      availableHeight: CGFloat) -> CGFloat {
        guard availableHeight > 0 else { return 0 }
        let rows = diskTableChromeHeight + diskTableHeaderHeight
            + CGFloat(max(diskCount, 1)) * diskTableRowHeight
        let cap = max(diskTableMinimumHeight,
                      availableHeight * diskTableMaxFraction)
        return clampedDiskTableHeight(min(rows, cap),
                                      availableHeight: availableHeight)
    }
}

/// Layout constants for the Volumes disclosure tree.
enum DiskVolumeTreeMetrics {
    /// Horizontal step per hierarchy level.
    static let indentWidth: CGFloat = 14
    /// Width reserved for the + / − control.
    static let disclosureSize: CGFloat = 14
    /// Deeper rows reuse the last step so the Name column stays usable.
    static let maxDepth = 5
}

extension KBDiskItem {
    /// Connection classification shared by the Volumes disk chips and their
    /// header. USB requires an explicit USB protocol/bus; disk images are
    /// recognized before removable media so mounted images are not called USB.
    var volumesConnectionLabel: String {
        if isInternal == true {
            return String(localized: "Internal", comment: "Disk connection")
        }
        let model = deviceModel?.lowercased() ?? ""
        let loweredName = name.lowercased()
        let protocolName = deviceProtocol?.lowercased() ?? ""
        if model.contains("disk image")
            || loweredName.contains("disk image")
            || protocolName.contains("virtual interface") {
            return String(localized: "Disk Image", comment: "Disk connection")
        }
        let bus = busName?.lowercased() ?? ""
        if protocolName.contains("usb") || bus.contains("usb") {
            return String(localized: "USB", comment: "Disk connection")
        }
        return String(localized: "External", comment: "Disk connection")
    }

    /// Short media description shared by the Volumes disk tabs and the card
    /// header.
    var volumesMediaLabel: String {
        if isInternal == true { return String(localized: "Internal", comment: "Disk media label") }

        let model = deviceModel?.lowercased() ?? ""
        let loweredName = name.lowercased()
        let protocolName = deviceProtocol?.lowercased() ?? ""
        if model.contains("disk image")
            || loweredName.contains("disk image")
            || protocolName.contains("virtual interface") {
            return String(localized: "Disk Image", comment: "Disk media label")
        }

        let bus = busName?.lowercased() ?? ""
        if protocolName.contains("usb") || bus.contains("usb") {
            return String(localized: "USB", comment: "Disk media label")
        }
        if isRemovable == true { return String(localized: "Removable", comment: "Disk media label") }
        if let deviceProtocol, !deviceProtocol.isEmpty {
            return deviceProtocol
        }
        return isInternal == false
            ? String(localized: "External", comment: "Disk media label")
            : String(localized: "Disk", comment: "Disk media label")
    }
}

/// Fraction of the Analyzer's horizontal split given to the right panel
/// (chips + Contents / Largest files).
enum DiskAnalyzerPanelSplit {
    static let dividerWidth: CGFloat = 10
    static let leftMinimumWidth: CGFloat = 280
    static let rightMinimumWidth: CGFloat = 360
    static let defaultRightFraction: CGFloat = 0.44

    static func clampedFraction(_ fraction: CGFloat,
                                availableWidth: CGFloat) -> CGFloat {
        guard availableWidth > 0, fraction.isFinite else {
            return defaultRightFraction
        }
        let lower = rightMinimumWidth / availableWidth
        let upper = 1 - leftMinimumWidth / availableWidth
        guard lower < upper else { return defaultRightFraction }
        return min(max(fraction, lower), upper)
    }
}

/// Layout constants and clamping for the Analyzer's two right-hand tables.
enum DiskAnalyzerSplit {
    /// Height of the horizontal divider row; the 1 pt line is centered in it
    /// and it replaces the previous 12 pt spacing between the two cards.
    static let dividerHeight: CGFloat = 12
    static let childrenMinimumHeight: CGFloat = 160
    static let largestMinimumHeight: CGFloat = 110
    static let defaultLargestHeight: CGFloat = 190
    static let collapsedLargestHeight: CGFloat = 80

    static func clampedLargestHeight(_ height: CGFloat,
                                     availableHeight: CGFloat) -> CGFloat {
        guard availableHeight > 0 else { return 0 }
        let requested = height.isFinite ? height : defaultLargestHeight
        let maximum = availableHeight - childrenMinimumHeight

        // Too short for both minimums: keep a usable Largest files card (80 pt
        // floor or half the space) and give the rest to Contents.
        if maximum < largestMinimumHeight {
            let floor = min(collapsedLargestHeight, availableHeight * 0.5)
            return min(max(requested, floor), max(floor, maximum))
        }
        return min(max(requested, largestMinimumHeight), maximum)
    }
}

/// Detail card that can be maximized in Disk → Volumes.
enum DiskVolumesPanel: String, CaseIterable, Identifiable, Sendable {
    case tree
    case details

    var id: String { rawValue }
}

enum DiskAnalyzerFocus: String, CaseIterable, Identifiable, Hashable, Sendable, PillTabItem {
    case scanned
    case files
    case folders
    case denied

    var id: String { rawValue }

    var title: String {
        switch self {
        case .scanned: return "Scanned"
        case .files: return "Files"
        case .folders: return "Folders"
        case .denied: return "Denied"
        }
    }

    var systemImage: String {
        switch self {
        case .scanned: return "chart.pie.fill"
        case .files: return "doc.on.doc"
        case .folders: return "folder.fill"
        case .denied: return "lock.fill"
        }
    }

    var tint: Color {
        switch self {
        case .scanned: return Color(red: 0.94, green: 0.56, blue: 0.18)
        case .files: return Color(red: 0.16, green: 0.62, blue: 0.94)
        case .folders: return Color(red: 0.20, green: 0.70, blue: 0.62)
        case .denied: return Color(red: 0.62, green: 0.42, blue: 0.95)
        }
    }
}
