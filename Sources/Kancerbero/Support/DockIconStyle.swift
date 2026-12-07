import Foundation

/// What the Dock icon shows.
/// The Dock Icon menu (and the Dock icon's right-click submenu) chooses it; the
/// rest expose Kancerbero's other live metrics.
enum DockIconStyle: String, CaseIterable, Identifiable, Equatable {
    case applicationIcon
    case cpuUsage
    case cpuHistory
    case networkUsage
    case diskActivity
    case memoryUsage
    case memoryPressure
    case gpuUsage
    case energyUsage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .applicationIcon: return String(localized: "Show Application Icon", comment: "Dock icon style")
        case .cpuUsage: return String(localized: "Show CPU Usage", comment: "Dock icon style")
        case .cpuHistory: return String(localized: "Show CPU History", comment: "Dock icon style")
        case .networkUsage: return String(localized: "Show Network Usage", comment: "Dock icon style")
        case .diskActivity: return String(localized: "Show Disk Activity", comment: "Dock icon style")
        case .memoryUsage: return String(localized: "Show Memory Usage", comment: "Dock icon style")
        case .memoryPressure: return String(localized: "Show Memory Pressure", comment: "Dock icon style")
        case .gpuUsage: return String(localized: "Show GPU Usage", comment: "Dock icon style")
        case .energyUsage: return String(localized: "Show Energy Usage", comment: "Dock icon style")
        }
    }

    var shortLabel: String {
        switch self {
        case .applicationIcon: return ""
        case .cpuUsage, .cpuHistory: return "CPU"
        case .networkUsage: return "NET"
        case .diskActivity: return "DISK"
        case .memoryUsage, .memoryPressure: return "MEM"
        case .gpuUsage: return "GPU"
        case .energyUsage: return "PWR"
        }
    }
}
