import SwiftUI

enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case networking
    case disk
    case daemons
    case cpu
    case memory
    case energy
    case applications

    var id: String { rawValue }

    var title: String {
        switch self {
        case .networking: return String(localized: "Networking", comment: "Sidebar section")
        case .disk: return String(localized: "Disk", comment: "Sidebar section")
        case .daemons: return String(localized: "Daemons", comment: "Sidebar section")
        case .cpu: return String(localized: "CPU & GPU", comment: "Sidebar section")
        case .memory: return String(localized: "Memory", comment: "Sidebar section")
        case .energy: return String(localized: "Energy", comment: "Sidebar section")
        case .applications: return String(localized: "Applications", comment: "Sidebar section")
        }
    }

    var subtitle: String {
        switch self {
        case .networking: return String(localized: "Traffic & connections", comment: "Sidebar section subtitle")
        case .disk: return String(localized: "Storage & I/O", comment: "Sidebar section subtitle")
        case .daemons: return String(localized: "launchd services", comment: "Sidebar section subtitle")
        case .cpu: return String(localized: "Cores & processes", comment: "Sidebar section subtitle")
        case .memory: return String(localized: "Usage & pressure", comment: "Sidebar section subtitle")
        case .energy: return String(localized: "Battery & power", comment: "Sidebar section subtitle")
        case .applications: return String(localized: "Apps, widgets & plugins", comment: "Sidebar section subtitle")
        }
    }

    var systemImage: String {
        switch self {
        case .networking: return "network"
        case .disk: return "internaldrive"
        case .daemons: return "gearshape.2"
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .energy: return "bolt.fill"
        case .applications: return "square.grid.2x2"
        }
    }

    var tint: Color {
        switch self {
        case .networking: return Color(red: 0.16, green: 0.62, blue: 0.94)
        case .disk: return Color(red: 0.94, green: 0.56, blue: 0.18)
        case .daemons: return Color(red: 0.62, green: 0.42, blue: 0.95)
        case .cpu: return Color(red: 0.20, green: 0.72, blue: 0.52)
        case .memory: return Color(red: 0.20, green: 0.70, blue: 0.62)
        case .energy: return Color(red: 0.95, green: 0.72, blue: 0.20)
        case .applications: return Color(red: 0.20, green: 0.70, blue: 0.62)
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .networking: return "1"
        case .disk: return "2"
        case .daemons: return "3"
        case .cpu: return "4"
        case .memory: return "5"
        case .energy: return "6"
        case .applications: return "7"
        }
    }

    static func fromCommandLine() -> AppSection? {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--section"),
              flag + 1 < arguments.count else {
            return nil
        }
        let value = arguments[flag + 1].lowercased()
        if let section = AppSection(rawValue: value) { return section }
        switch value {
        case "0": return .networking
        case "1": return .disk
        case "2": return .daemons
        case "3": return .cpu
        case "4": return .memory
        case "5": return .energy
        case "6": return .applications
        default: return nil
        }
    }
}

protocol PillTabItem: CaseIterable, Identifiable, Hashable {
    var title: String { get }
    var systemImage: String { get }
    var tint: Color { get }
}

enum NetworkingTab: String, CaseIterable, Identifiable, Hashable, PillTabItem {
    case interfaces
    case routes
    case connections
    case processes
    case dns
    case filter

    var id: String { rawValue }

    var title: String {
        switch self {
        case .interfaces: return String(localized: "Interfaces", comment: "Networking tab")
        case .routes: return String(localized: "Routes", comment: "Networking tab")
        case .connections: return String(localized: "Connections", comment: "Networking tab")
        case .processes: return String(localized: "Processes", comment: "Networking tab")
        case .dns: return String(localized: "DNS", comment: "Networking tab")
        case .filter: return String(localized: "Filter", comment: "Networking tab")
        }
    }

    var systemImage: String {
        switch self {
        case .interfaces: return "network"
        case .routes: return "arrow.triangle.branch"
        case .connections: return "point.3.connected.trianglepath.dotted"
        case .processes: return "list.bullet"
        case .dns: return "globe"
        case .filter: return "shield.lefthalf.filled"
        }
    }

    var tint: Color {
        switch self {
        case .interfaces: return Color(red: 0.16, green: 0.62, blue: 0.94)
        case .routes: return Color(red: 0.35, green: 0.58, blue: 0.95)
        case .connections: return Color(red: 0.20, green: 0.70, blue: 0.62)
        case .processes: return Color(red: 0.55, green: 0.45, blue: 0.92)
        case .dns: return Color(red: 0.20, green: 0.62, blue: 0.72)
        case .filter: return Color(red: 0.86, green: 0.42, blue: 0.20)
        }
    }

    static func fromCommandLine() -> NetworkingTab? {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--tab"),
              flag + 1 < arguments.count else {
            return nil
        }
        let value = arguments[flag + 1].lowercased()
        if let tab = NetworkingTab(rawValue: value) { return tab }
        switch value {
        case "0": return .interfaces
        case "1": return .connections
        case "2": return .processes
        case "3": return .filter
        case "4": return .dns
        case "5": return .routes
        default: return nil
        }
    }
}

enum DiskTab: String, CaseIterable, Identifiable, Hashable, PillTabItem {
    case io
    case volumes
    case filesystems
    case analyzer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .volumes: return String(localized: "Volumes", comment: "Disk tab")
        case .filesystems: return String(localized: "Filesystems", comment: "Disk tab")
        case .analyzer: return String(localized: "Analyzer", comment: "Disk tab")
        case .io: return String(localized: "I/O", comment: "Disk tab")
        }
    }

    var systemImage: String {
        switch self {
        case .volumes: return "internaldrive"
        case .filesystems: return "hdd.rigid"
        case .analyzer: return "chart.pie"
        case .io: return "arrow.left.arrow.right"
        }
    }

    var tint: Color {
        switch self {
        case .volumes: return Color(red: 0.94, green: 0.56, blue: 0.18)
        case .filesystems: return Color(red: 0.25, green: 0.62, blue: 0.95)
        case .analyzer: return Color(red: 0.90, green: 0.42, blue: 0.25)
        case .io: return Color(red: 0.25, green: 0.62, blue: 0.95)
        }
    }

    static func fromCommandLine() -> DiskTab? {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--disk-tab"),
              flag + 1 < arguments.count else {
            return nil
        }
        let value = arguments[flag + 1].lowercased()
        if let tab = DiskTab(rawValue: value) { return tab }
        switch value {
        case "0": return .volumes
        case "1": return .filesystems
        case "2": return .analyzer
        case "3": return .io
        default: return nil
        }
    }
}

enum ApplicationsTab: String, CaseIterable, Identifiable, Hashable, PillTabItem {
    case inventory
    case homebrew

    var id: String { rawValue }

    var title: String {
        switch self {
        case .inventory: return String(localized: "Applications", comment: "Applications tab")
        case .homebrew: return String(localized: "Homebrew", comment: "Applications tab")
        }
    }

    var systemImage: String {
        switch self {
        case .inventory: return "square.grid.2x2"
        case .homebrew: return "shippingbox"
        }
    }

    var tint: Color {
        switch self {
        case .inventory: return Color(red: 0.20, green: 0.70, blue: 0.62)
        case .homebrew: return Color(red: 0.94, green: 0.56, blue: 0.18)
        }
    }

    static func fromCommandLine() -> ApplicationsTab? {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--applications-tab"),
              flag + 1 < arguments.count else {
            return nil
        }
        let value = arguments[flag + 1].lowercased()
        if let tab = ApplicationsTab(rawValue: value) { return tab }
        switch value {
        case "0": return .inventory
        case "1": return .homebrew
        default: return nil
        }
    }
}

extension Notification.Name {
    static let kbSelectSection = Notification.Name("kancerbero.selectSection")
    static let kbToggleAllCards = Notification.Name("kancerbero.toggleAllCards")
}
