import Foundation

public enum KBAppKind: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case application
    case widget
    case plugin

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .application: return String(localized: "Application", comment: "App kind")
        case .widget: return String(localized: "Widget", comment: "App kind")
        case .plugin: return String(localized: "Plugin", comment: "App kind")
        }
    }

    public var pluralTitle: String {
        switch self {
        case .application: return String(localized: "Applications", comment: "App kind, plural")
        case .widget: return String(localized: "Widgets", comment: "App kind, plural")
        case .plugin: return String(localized: "Plugins", comment: "App kind, plural")
        }
    }
}

/// Where the bundle is installed, following AppCleaner's BundlePaths.plist:
/// `/Applications` and `/Library` entries are system-wide, the `~/Applications`
/// and `~/Library` counterparts belong to the current user.
public enum KBAppScope: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case user
    case system

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .user: return String(localized: "User", comment: "App install scope")
        case .system: return String(localized: "System", comment: "App install scope")
        }
    }
}

/// Categories of files left behind by an installed bundle, mirroring the
/// groups Activity Monitor-style uninstallers use.
public enum KBLeftoverKind: String, Codable, Sendable, CaseIterable, Hashable {
    case preferences
    case byHost
    case syncedPreferences
    case appSupport
    case cache
    case cookie
    case httpStorage
    case webKit
    case container
    case groupContainer
    case appScripts
    case savedState
    case launchAgent
    case launchDaemon
    case log
    case safariExtension
    case service
    case shared
    case other

    public var title: String {
        switch self {
        case .preferences: return String(localized: "Preferences", comment: "Leftover file category")
        case .byHost: return String(localized: "Preferences (ByHost)", comment: "Leftover file category")
        case .syncedPreferences: return String(localized: "Synced Preferences", comment: "Leftover file category")
        case .appSupport: return String(localized: "Application Support", comment: "Leftover file category")
        case .cache: return String(localized: "Caches", comment: "Leftover file category")
        case .cookie: return String(localized: "Cookies", comment: "Leftover file category")
        case .httpStorage: return String(localized: "HTTP Storage", comment: "Leftover file category")
        case .webKit: return String(localized: "WebKit", comment: "Leftover file category")
        case .container: return String(localized: "Containers", comment: "Leftover file category")
        case .groupContainer: return String(localized: "Group Containers", comment: "Leftover file category")
        case .appScripts: return String(localized: "Application Scripts", comment: "Leftover file category")
        case .savedState: return String(localized: "Saved Application State", comment: "Leftover file category")
        case .launchAgent: return String(localized: "Launch Agents", comment: "Leftover file category")
        case .launchDaemon: return String(localized: "Launch Daemons", comment: "Leftover file category")
        case .log: return String(localized: "Logs", comment: "Leftover file category")
        case .safariExtension: return String(localized: "Safari Extensions", comment: "Leftover file category")
        case .service: return String(localized: "Services", comment: "Leftover file category")
        case .shared: return String(localized: "Shared", comment: "Leftover file category")
        case .other: return String(localized: "Other", comment: "Leftover file category")
        }
    }

    /// Order used by the leftovers panel.
    public var sortOrder: Int {
        switch self {
        case .preferences, .byHost, .syncedPreferences: return 0
        case .appSupport: return 1
        case .cache: return 2
        case .container, .groupContainer, .appScripts: return 3
        case .savedState: return 4
        case .launchAgent, .launchDaemon: return 5
        case .log: return 6
        case .cookie, .httpStorage, .webKit: return 7
        case .safariExtension, .service: return 8
        case .shared: return 9
        case .other: return 10
        }
    }
}

public struct KBAppBundle: Identifiable, Codable, Sendable, Hashable {
    public var id: String { path }
    public var path: String
    public var name: String
    public var displayName: String?
    public var bundleIdentifier: String?
    public var version: String?
    public var executable: String?
    public var kind: KBAppKind
    public var scope: KBAppScope
    public var isApple: Bool
    public var isProtected: Bool
    public var sizeBytes: Int64?

    public init(path: String, name: String, displayName: String? = nil,
                bundleIdentifier: String? = nil, version: String? = nil,
                executable: String? = nil, kind: KBAppKind = .application,
                scope: KBAppScope = .system,
                isApple: Bool = false, isProtected: Bool = false,
                sizeBytes: Int64? = nil) {
        self.path = path
        self.name = name
        self.displayName = displayName
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.executable = executable
        self.kind = kind
        self.scope = scope
        self.isApple = isApple
        self.isProtected = isProtected
        self.sizeBytes = sizeBytes
    }
}

public struct KBLeftover: Identifiable, Codable, Sendable, Hashable {
    public var id: String { path }
    public var path: String
    public var kind: KBLeftoverKind
    public var sizeBytes: Int64?
    /// Checked when the bundle is selected for removal.
    public var selectedByDefault: Bool
    /// Outside the user's writable area; removing it needs the root daemon.
    public var requiresPrivilege: Bool
    public var matchReason: String

    public init(path: String, kind: KBLeftoverKind, sizeBytes: Int64? = nil,
                selectedByDefault: Bool = true, requiresPrivilege: Bool = false,
                matchReason: String = "") {
        self.path = path
        self.kind = kind
        self.sizeBytes = sizeBytes
        self.selectedByDefault = selectedByDefault
        self.requiresPrivilege = requiresPrivilege
        self.matchReason = matchReason
    }
}

public struct KBAppCandidate: Identifiable, Codable, Sendable, Hashable {
    public var id: String { bundle.id }
    public var bundle: KBAppBundle
    public var leftovers: [KBLeftover]

    public init(bundle: KBAppBundle, leftovers: [KBLeftover]) {
        self.bundle = bundle
        self.leftovers = leftovers
    }

    public var totalBytes: Int64 {
        (bundle.sizeBytes ?? 0) + leftovers.reduce(0) { $0 + ($1.sizeBytes ?? 0) }
    }
}
