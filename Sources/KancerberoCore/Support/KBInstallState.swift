import Foundation

/// On-disk registration of the installation: when Kancerbero first ran, how
/// often it has launched, whether the first-run assistant was shown/finished
/// and the last known permission state. Written by the app only; the daemon
/// and the system extension keep their own unified logs.
public struct KBInstallState: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    /// "direct" (Developer ID), "appStore" or "debug".
    public var variant: String
    public var firstLaunchAt: Date
    public var lastLaunchAt: Date
    public var launchCount: Int
    public var lastLaunchPID: Int32
    public var appVersion: String
    public var appBuild: String
    public var macOSVersion: String
    public var bundlePath: String
    public var inApplications: Bool
    public var onboarding: KBOnboardingState
    public var permissions: KBPermissionSnapshot
    public var logDirectory: String

    public init(schemaVersion: Int = KBInstallState.currentSchemaVersion,
                variant: String,
                firstLaunchAt: Date,
                lastLaunchAt: Date,
                launchCount: Int,
                lastLaunchPID: Int32,
                appVersion: String,
                appBuild: String,
                macOSVersion: String,
                bundlePath: String,
                inApplications: Bool,
                onboarding: KBOnboardingState = .empty,
                permissions: KBPermissionSnapshot = .unknown,
                logDirectory: String) {
        self.schemaVersion = schemaVersion
        self.variant = variant
        self.firstLaunchAt = firstLaunchAt
        self.lastLaunchAt = lastLaunchAt
        self.launchCount = launchCount
        self.lastLaunchPID = lastLaunchPID
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.macOSVersion = macOSVersion
        self.bundlePath = bundlePath
        self.inApplications = inApplications
        self.onboarding = onboarding
        self.permissions = permissions
        self.logDirectory = logDirectory
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, variant, firstLaunchAt, lastLaunchAt, launchCount
        case lastLaunchPID, appVersion, appBuild, macOSVersion, bundlePath
        case inApplications, onboarding, permissions, logDirectory
    }

    /// The synthesized decoder ignores property defaults when a key is
    /// missing. Older or partially written files must keep working, so every
    /// field falls back explicitly.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion)
            ?? Self.currentSchemaVersion
        variant = try container.decodeIfPresent(String.self, forKey: .variant) ?? "direct"
        let now = Date()
        firstLaunchAt = try container.decodeIfPresent(Date.self, forKey: .firstLaunchAt) ?? now
        lastLaunchAt = try container.decodeIfPresent(Date.self, forKey: .lastLaunchAt) ?? now
        launchCount = try container.decodeIfPresent(Int.self, forKey: .launchCount) ?? 1
        lastLaunchPID = try container.decodeIfPresent(Int32.self, forKey: .lastLaunchPID) ?? 0
        appVersion = try container.decodeIfPresent(String.self, forKey: .appVersion) ?? "—"
        appBuild = try container.decodeIfPresent(String.self, forKey: .appBuild) ?? "—"
        macOSVersion = try container.decodeIfPresent(String.self, forKey: .macOSVersion) ?? "—"
        bundlePath = try container.decodeIfPresent(String.self, forKey: .bundlePath) ?? "—"
        inApplications = try container.decodeIfPresent(Bool.self, forKey: .inApplications) ?? false
        onboarding = try container.decodeIfPresent(KBOnboardingState.self, forKey: .onboarding)
            ?? .empty
        permissions = try container.decodeIfPresent(KBPermissionSnapshot.self, forKey: .permissions)
            ?? .unknown
        logDirectory = try container.decodeIfPresent(String.self, forKey: .logDirectory) ?? ""
    }
}

public struct KBOnboardingState: Codable, Equatable, Sendable {
    /// Set when the assistant is auto-presented for the first time. A manual
    /// reopen does not change it, so the first-run flow only happens once.
    public var shownAt: Date?
    public var completedAt: Date?
    public var skippedAt: Date?
    public var lastStep: String?
    public var finishedWithWarnings: Bool
    /// True when the state was created for a pre-existing installation, which
    /// must not see the first-run assistant after an update.
    public var migratedExistingUser: Bool

    public init(shownAt: Date? = nil,
                completedAt: Date? = nil,
                skippedAt: Date? = nil,
                lastStep: String? = nil,
                finishedWithWarnings: Bool = false,
                migratedExistingUser: Bool = false) {
        self.shownAt = shownAt
        self.completedAt = completedAt
        self.skippedAt = skippedAt
        self.lastStep = lastStep
        self.finishedWithWarnings = finishedWithWarnings
        self.migratedExistingUser = migratedExistingUser
    }

    public static let empty = KBOnboardingState()

    public var hasBeenPresented: Bool { shownAt != nil || completedAt != nil }

    private enum CodingKeys: String, CodingKey {
        case shownAt, completedAt, skippedAt, lastStep, finishedWithWarnings
        case migratedExistingUser
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        shownAt = try container.decodeIfPresent(Date.self, forKey: .shownAt)
        completedAt = try container.decodeIfPresent(Date.self, forKey: .completedAt)
        skippedAt = try container.decodeIfPresent(Date.self, forKey: .skippedAt)
        lastStep = try container.decodeIfPresent(String.self, forKey: .lastStep)
        finishedWithWarnings = try container.decodeIfPresent(Bool.self,
                                                             forKey: .finishedWithWarnings) ?? false
        migratedExistingUser = try container.decodeIfPresent(Bool.self,
                                                             forKey: .migratedExistingUser) ?? false
    }
}

public struct KBPermissionSnapshot: Codable, Equatable, Sendable {
    public var daemonService: String
    public var daemonProcessRunning: Bool
    public var daemonConnected: Bool
    public var daemonIsRoot: Bool
    public var filterState: String
    public var filterConnected: Bool
    public var filterRequiresReboot: Bool
    public var dnsState: String
    public var fda: String

    public init(daemonService: String,
                daemonProcessRunning: Bool,
                daemonConnected: Bool,
                daemonIsRoot: Bool,
                filterState: String,
                filterConnected: Bool,
                filterRequiresReboot: Bool,
                dnsState: String,
                fda: String) {
        self.daemonService = daemonService
        self.daemonProcessRunning = daemonProcessRunning
        self.daemonConnected = daemonConnected
        self.daemonIsRoot = daemonIsRoot
        self.filterState = filterState
        self.filterConnected = filterConnected
        self.filterRequiresReboot = filterRequiresReboot
        self.dnsState = dnsState
        self.fda = fda
    }

    public static let unknown = KBPermissionSnapshot(
        daemonService: "unknown",
        daemonProcessRunning: false,
        daemonConnected: false,
        daemonIsRoot: false,
        filterState: "unknown",
        filterConnected: false,
        filterRequiresReboot: false,
        dnsState: "unknown",
        fda: "unknown"
    )

    private enum CodingKeys: String, CodingKey {
        case daemonService, daemonProcessRunning, daemonConnected, daemonIsRoot
        case filterState, filterConnected, filterRequiresReboot, dnsState, fda
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        daemonService = try container.decodeIfPresent(String.self, forKey: .daemonService)
            ?? "unknown"
        daemonProcessRunning = try container.decodeIfPresent(Bool.self,
                                                             forKey: .daemonProcessRunning) ?? false
        daemonConnected = try container.decodeIfPresent(Bool.self,
                                                        forKey: .daemonConnected) ?? false
        daemonIsRoot = try container.decodeIfPresent(Bool.self, forKey: .daemonIsRoot) ?? false
        filterState = try container.decodeIfPresent(String.self, forKey: .filterState) ?? "unknown"
        filterConnected = try container.decodeIfPresent(Bool.self,
                                                        forKey: .filterConnected) ?? false
        filterRequiresReboot = try container.decodeIfPresent(Bool.self,
                                                             forKey: .filterRequiresReboot) ?? false
        dnsState = try container.decodeIfPresent(String.self, forKey: .dnsState) ?? "unknown"
        fda = try container.decodeIfPresent(String.self, forKey: .fda) ?? "unknown"
    }
}
