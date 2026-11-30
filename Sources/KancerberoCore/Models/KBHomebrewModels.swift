import Foundation

public enum KBHomebrewPackageKind: String, Sendable, Hashable {
    case formula
    case cask
}

public struct KBHomebrewAppTarget: Sendable, Hashable {
    public var appName: String
    public var targetPath: String?

    public init(appName: String, targetPath: String?) {
        self.appName = appName
        self.targetPath = targetPath
    }
}

public struct KBHomebrewArtifact: Sendable, Hashable {
    /// `app`, `binary`, `pkg`, `font`, `manpage`, `service`…
    public var kind: String
    public var names: [String]
    public var target: String?

    public init(kind: String, names: [String] = [], target: String? = nil) {
        self.kind = kind
        self.names = names
        self.target = target
    }
}

public struct KBHomebrewPackage: Identifiable, Sendable, Hashable {
    public var id: String
    /// `full_name` for formulae and `token` for casks.
    public var name: String
    public var displayName: String
    public var summary: String?
    public var tap: String?
    public var kind: KBHomebrewPackageKind
    public var installedVersions: [String]
    public var latestVersion: String?
    public var isOutdated: Bool
    public var isDeprecated: Bool
    public var isDisabled: Bool
    public var isPinned: Bool
    public var installedOnRequest: Bool?
    public var installedTime: Date?
    public var homepage: String?
    public var license: String?
    public var caveats: String?
    public var autoUpdates: Bool?
    public var kegOnly: Bool
    public var pouredFromBottle: Bool?
    public var dependsOnMacOS: String?
    public var dependencies: [String]
    public var buildDependencies: [String]
    public var optionalDependencies: [String]
    public var recommendedDependencies: [String]
    public var runtimeDependencies: [String]
    public var appTargets: [KBHomebrewAppTarget]
    public var artifacts: [KBHomebrewArtifact]
    public var declaresZapPaths: Bool
    public var installPaths: [String]
    public var sizePaths: [String]
    /// Estimated allocated size of the package paths; see HomebrewSizer.
    public var sizeBytes: Int64?

    public init(id: String,
                name: String,
                displayName: String,
                summary: String? = nil,
                tap: String? = nil,
                kind: KBHomebrewPackageKind,
                installedVersions: [String] = [],
                latestVersion: String? = nil,
                isOutdated: Bool = false,
                isDeprecated: Bool = false,
                isDisabled: Bool = false,
                isPinned: Bool = false,
                installedOnRequest: Bool? = nil,
                installedTime: Date? = nil,
                homepage: String? = nil,
                license: String? = nil,
                caveats: String? = nil,
                autoUpdates: Bool? = nil,
                kegOnly: Bool = false,
                pouredFromBottle: Bool? = nil,
                dependsOnMacOS: String? = nil,
                dependencies: [String] = [],
                buildDependencies: [String] = [],
                optionalDependencies: [String] = [],
                recommendedDependencies: [String] = [],
                runtimeDependencies: [String] = [],
                appTargets: [KBHomebrewAppTarget] = [],
                artifacts: [KBHomebrewArtifact] = [],
                declaresZapPaths: Bool = false,
                installPaths: [String] = [],
                sizePaths: [String] = [],
                sizeBytes: Int64? = nil) {
        self.id = id
        self.name = name
        self.displayName = displayName
        self.summary = summary
        self.tap = tap
        self.kind = kind
        self.installedVersions = installedVersions
        self.latestVersion = latestVersion
        self.isOutdated = isOutdated
        self.isDeprecated = isDeprecated
        self.isDisabled = isDisabled
        self.isPinned = isPinned
        self.installedOnRequest = installedOnRequest
        self.installedTime = installedTime
        self.homepage = homepage
        self.license = license
        self.caveats = caveats
        self.autoUpdates = autoUpdates
        self.kegOnly = kegOnly
        self.pouredFromBottle = pouredFromBottle
        self.dependsOnMacOS = dependsOnMacOS
        self.dependencies = dependencies
        self.buildDependencies = buildDependencies
        self.optionalDependencies = optionalDependencies
        self.recommendedDependencies = recommendedDependencies
        self.runtimeDependencies = runtimeDependencies
        self.appTargets = appTargets
        self.artifacts = artifacts
        self.declaresZapPaths = declaresZapPaths
        self.installPaths = installPaths
        self.sizePaths = sizePaths
        self.sizeBytes = sizeBytes
    }

    public var kindTitle: String {
        kind == .formula ? "Formula" : "Cask"
    }

    /// A cask that installs an `.app` bundle.
    public var isApplication: Bool {
        kind == .cask && !appTargets.isEmpty
    }

    public var installedVersionLabel: String? {
        guard !installedVersions.isEmpty else { return latestVersion }
        return installedVersions.joined(separator: ", ")
    }

    /// Commands are only displayed and copied: Kancerbero never runs them.
    public var uninstallCommand: String {
        switch kind {
        case .formula:
            return "brew uninstall --formula \(Self.shellQuoted(name))"
        case .cask:
            return "brew uninstall --cask \(Self.shellQuoted(name))"
        }
    }

    /// `--zap` is cask-only.
    public var zapUninstallCommand: String? {
        guard kind == .cask else { return nil }
        return "brew uninstall --cask \(Self.shellQuoted(name)) --zap"
    }

    static func shellQuoted(_ value: String) -> String {
        let safe = #"^[A-Za-z0-9@._+/-]+$"#
        if value.range(of: safe, options: .regularExpression) != nil {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
