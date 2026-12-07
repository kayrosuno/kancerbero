import Foundation

public enum HomebrewError: Error, Sendable, Equatable {
    case notInstalled
    case timedOut(seconds: Int)
    case unsupportedJSON
    case commandFailed(status: Int32, stderr: String)
    case malformedJSON(String)
}

public struct HomebrewSnapshot: Sendable {
    public var packages: [KBHomebrewPackage]
    public var brewPath: String
    public var brewPrefix: String
    public var generatedAt: Date

    public init(packages: [KBHomebrewPackage],
                brewPath: String,
                brewPrefix: String,
                generatedAt: Date) {
        self.packages = packages
        self.brewPath = brewPath
        self.brewPrefix = brewPrefix
        self.generatedAt = generatedAt
    }
}

public enum HomebrewRunner {
    public static let candidatePaths = [
        "/opt/homebrew/bin/brew",
        "/usr/local/bin/brew"
    ]

    public static func detectBrew(candidatePaths: [String] = HomebrewRunner.candidatePaths,
                                  fileManager: FileManager = .default) -> URL? {
        for path in candidatePaths where fileManager.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    /// Runs the same query Homebrew.app uses: `brew info --installed --json=v2`.
    /// The CLI already reflects Caskroom state and carries artifacts, paths,
    /// dependencies and caveats, so no extra brew invocation is needed.
    public static func loadInstalled(timeout: TimeInterval = 30) throws -> HomebrewSnapshot {
        guard let brew = detectBrew() else {
            throw HomebrewError.notInstalled
        }

        let result = CommandRunner.run(
            executableURL: brew,
            arguments: ["info", "--installed", "--json=v2"],
            environment: makeEnvironment(),
            currentDirectoryURL: FileManager.default.homeDirectoryForCurrentUser,
            timeout: timeout
        )

        if let launchError = result.launchError {
            throw HomebrewError.commandFailed(status: result.status, stderr: launchError)
        }
        if result.timedOut {
            throw HomebrewError.timedOut(seconds: Int(timeout))
        }
        if result.status != 0 {
            let stderr = result.stderrString
            let lower = stderr.lowercased()
            if lower.contains("invalid option")
                || lower.contains("unknown option")
                || lower.contains("json") && lower.contains("unsupported") {
                throw HomebrewError.unsupportedJSON
            }
            throw HomebrewError.commandFailed(status: result.status, stderr: stderr)
        }

        let prefix = brew.deletingLastPathComponent().deletingLastPathComponent().path
        let packages = try HomebrewDecoder.decode(result.stdout, brewPrefix: prefix)
        return HomebrewSnapshot(packages: packages,
                                brewPath: brew.path,
                                brewPrefix: prefix,
                                generatedAt: Date())
    }

    public static func makeEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        environment["HOMEBREW_NO_ANALYTICS"] = "1"
        environment["HOMEBREW_NO_COLOR"] = "1"
        environment["HOMEBREW_NO_ENV_HINTS"] = "1"
        return environment
    }
}

public enum HomebrewDecoder {
    public static func decode(_ data: Data,
                              brewPrefix: String = "/opt/homebrew") throws -> [KBHomebrewPackage] {
        let payload: Payload
        do {
            payload = try JSONDecoder().decode(Payload.self, from: data)
        } catch {
            throw HomebrewError.malformedJSON(String(describing: error))
        }

        var packages: [KBHomebrewPackage] = []
        for formula in payload.formulae ?? [] {
            packages.append(formulaPackage(formula, prefix: brewPrefix))
        }
        for cask in payload.casks ?? [] {
            packages.append(caskPackage(cask, prefix: brewPrefix))
        }
        return packages
    }

    private static func formulaPackage(_ formula: Formula,
                                       prefix: String) -> KBHomebrewPackage {
        let installed = formula.installed ?? []
        let versions = installed.compactMap(\.version)
        let stable = formula.versions?.stable

        var kegs: [String] = []
        for entry in installed {
            if let sbom = entry.sbom, !sbom.isEmpty {
                kegs.append(URL(fileURLWithPath: sbom).deletingLastPathComponent().path)
            } else if let version = entry.version {
                kegs.append("\(prefix)/Cellar/\(formula.name)/\(version)")
            }
        }
        if kegs.isEmpty, let stable {
            kegs.append("\(prefix)/Cellar/\(formula.name)/\(stable)")
        }
        let optPath = "\(prefix)/opt/\(formula.name)"
        let runtime = Array(Set(installed.flatMap {
            $0.runtimeDependencies?.map(\.name) ?? []
        })).sorted()

        let installedTime = installed
            .compactMap(\.time)
            .max()
            .map { Date(timeIntervalSince1970: TimeInterval($0)) }

        return KBHomebrewPackage(
            id: "formula:\(formula.fullName)",
            name: formula.fullName,
            displayName: formula.name,
            summary: formula.desc,
            tap: formula.tap,
            kind: .formula,
            installedVersions: versions.isEmpty ? [stable].compactMap { $0 } : versions,
            latestVersion: stable,
            isOutdated: formula.outdated ?? false,
            isDeprecated: formula.deprecated ?? false,
            isDisabled: formula.disabled ?? false,
            isPinned: formula.pinned ?? false,
            installedOnRequest: formula.installed.map {
                $0.contains(where: { $0.installedOnRequest == true })
            },
            installedTime: installedTime,
            homepage: formula.homepage,
            license: formula.license,
            caveats: trimmed(formula.caveats),
            kegOnly: formula.kegOnly ?? false,
            pouredFromBottle: installed.last?.pouredFromBottle,
            dependencies: ordered(formula.dependencies),
            buildDependencies: ordered(formula.buildDependencies),
            optionalDependencies: ordered(formula.optionalDependencies),
            recommendedDependencies: ordered(formula.recommendedDependencies),
            runtimeDependencies: runtime,
            installPaths: deduped(kegs + [optPath]),
            sizePaths: deduped(kegs)
        )
    }

    private static func caskPackage(_ cask: Cask,
                                    prefix: String) -> KBHomebrewPackage {
        let artifacts = cask.artifacts ?? []
        var appTargets: [KBHomebrewAppTarget] = []
        var artifactModels: [KBHomebrewArtifact] = []
        var artifactPaths: [String] = []

        for artifact in artifacts {
            if let target = artifact.target {
                artifactPaths.append(target)
            }
            let appNames = artifact.kind == "app" ? artifact.names : []
            if artifact.kind == "app", !appNames.isEmpty {
                for name in appNames where !name.isEmpty {
                    appTargets.append(KBHomebrewAppTarget(
                        appName: name,
                        targetPath: appNames.count == 1 ? artifact.target : nil
                    ))
                }
            }
            if artifact.kind != "artifact" {
                artifactModels.append(KBHomebrewArtifact(
                    kind: artifact.kind,
                    names: artifact.names,
                    target: artifact.target
                ))
            }
        }

        let displayName = (cask.name ?? [])
            .first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
            ?? cask.token
        let installed = cask.installed.flatMap(shortVersion)
        let latest = cask.version.flatMap(shortVersion)
        let caskroom = "\(prefix)/Caskroom/\(cask.token)"

        var sizePaths = [caskroom]
        sizePaths.append(contentsOf: appTargets.compactMap(\.targetPath))

        return KBHomebrewPackage(
            id: "cask:\(cask.token)",
            name: cask.token,
            displayName: displayName,
            summary: cask.desc,
            tap: cask.tap,
            kind: .cask,
            installedVersions: installed.map { [$0] } ?? [],
            latestVersion: latest,
            isOutdated: cask.outdated ?? false,
            isDeprecated: cask.deprecated ?? false,
            isDisabled: cask.disabled ?? false,
            isPinned: cask.pinned ?? false,
            installedTime: cask.installedTime.map {
                Date(timeIntervalSince1970: TimeInterval($0))
            },
            homepage: cask.homepage,
            caveats: trimmed(cask.caveats),
            autoUpdates: cask.autoUpdates,
            dependsOnMacOS: macOSText(cask.dependsOn?.macos),
            appTargets: appTargets,
            artifacts: artifactModels,
            declaresZapPaths: artifacts.contains(where: \.declaresZap),
            installPaths: deduped([caskroom] + artifactPaths),
            sizePaths: deduped(sizePaths)
        )
    }

    private static func ordered(_ values: [String]?) -> [String] {
        Array(Set(values ?? [])).sorted()
    }

    private static func deduped(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for value in values where !value.isEmpty {
            if seen.insert(value).inserted {
                result.append(value)
            }
        }
        return result
    }

    private static func trimmed(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func macOSText(_ requirement: [String: [String]]?) -> String? {
        guard let requirement else { return nil }
        if requirement.isEmpty { return String(localized: "Any macOS", comment: "Homebrew requirement") }
        if let minimum = requirement[">="]?.first {
            return String(localized: "macOS ≥ \(minimum)", comment: "Homebrew requirement")
        }
        if let exact = requirement["=="]?.first {
            return String(localized: "macOS \(exact)", comment: "Homebrew requirement")
        }
        let parts = requirement.sorted { $0.key < $1.key }.flatMap { key, values in
            values.map { "\(key) \($0)" }
        }
        return parts.isEmpty
            ? String(localized: "Any macOS", comment: "Homebrew requirement")
            : String(localized: "macOS \(parts.joined(separator: ", "))", comment: "Homebrew requirement")
    }

    /// Cask versions look like "2.34.0,5887025308631040"; the suffix is an
    /// artifact hash, not a user-facing version.
    private static func shortVersion(_ value: String) -> String {
        value.split(separator: ",", maxSplits: 1).first.map(String.init) ?? value
    }
}

private struct Payload: Decodable {
    var formulae: [Formula]?
    var casks: [Cask]?
}

private struct Formula: Decodable {
    var name: String
    var fullName: String
    var desc: String?
    var tap: String?
    var outdated: Bool?
    var deprecated: Bool?
    var disabled: Bool?
    var pinned: Bool?
    var kegOnly: Bool?
    var homepage: String?
    var license: String?
    var caveats: String?
    var dependencies: [String]?
    var buildDependencies: [String]?
    var optionalDependencies: [String]?
    var recommendedDependencies: [String]?
    var versions: Versions?
    var installed: [Installed]?

    enum CodingKeys: String, CodingKey {
        case name
        case fullName = "full_name"
        case desc, tap, outdated, deprecated, disabled, pinned
        case kegOnly = "keg_only"
        case homepage, license, caveats
        case dependencies
        case buildDependencies = "build_dependencies"
        case optionalDependencies = "optional_dependencies"
        case recommendedDependencies = "recommended_dependencies"
        case versions, installed
    }

    struct Versions: Decodable {
        var stable: String?
    }

    struct Installed: Decodable {
        var version: String?
        var sbom: String?
        var time: Int64?
        var runtimeDependencies: [Dependency]?
        var installedOnRequest: Bool?
        var pouredFromBottle: Bool?

        enum CodingKeys: String, CodingKey {
            case version, sbom, time
            case runtimeDependencies = "runtime_dependencies"
            case installedOnRequest = "installed_on_request"
            case pouredFromBottle = "poured_from_bottle"
        }
    }

    /// Newer Homebrew reports runtime dependencies as objects; older versions
    /// used plain strings.
    struct Dependency: Decodable {
        var name: String

        enum CodingKeys: String, CodingKey {
            case name
            case fullName = "full_name"
        }

        init(from decoder: Decoder) throws {
            let single = try decoder.singleValueContainer()
            if let value = try? single.decode(String.self) {
                name = value
                return
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try container.decodeIfPresent(String.self, forKey: .fullName)
                ?? container.decodeIfPresent(String.self, forKey: .name)
                ?? "unknown"
        }
    }
}

private struct Cask: Decodable {
    var token: String
    var name: [String]?
    var desc: String?
    var tap: String?
    var installed: String?
    var version: String?
    var outdated: Bool?
    var deprecated: Bool?
    var disabled: Bool?
    var pinned: Bool?
    var homepage: String?
    var caveats: String?
    var autoUpdates: Bool?
    var installedTime: Int64?
    var dependsOn: DependsOn?
    var artifacts: [Artifact]?

    enum CodingKeys: String, CodingKey {
        case token, name, desc, tap, installed, version
        case outdated, deprecated, disabled, pinned, homepage, caveats
        case autoUpdates = "auto_updates"
        case installedTime = "installed_time"
        case dependsOn = "depends_on"
        case artifacts
    }

    struct DependsOn: Decodable {
        var macos: [String: [String]]?
    }
}

private struct Artifact: Decodable {
    var kind: String
    var names: [String]
    var target: String?
    var declaresZap: Bool

    private static let metaKeys: Set<String> = [
        "uninstall", "zap", "uninstall_preflight", "uninstall_postflight",
        "generate_completions_from_executable", "target"
    ]

    enum CodingKeys: String, CodingKey {
        case app, pkg, target, zap
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let dynamicKeys = try decoder.container(keyedBy: DynamicKey.self)
        let keys = dynamicKeys.allKeys
            .map(\.stringValue)
            .filter { !Self.metaKeys.contains($0) }
            .sorted()
        kind = keys.first ?? "artifact"
        let app = try container.decodeIfPresent([String].self, forKey: .app)
        let pkg = try container.decodeIfPresent([String].self, forKey: .pkg)
        names = app ?? pkg ?? []
        target = try container.decodeIfPresent(String.self, forKey: .target)
        declaresZap = container.contains(.zap)
    }

    private struct DynamicKey: CodingKey {
        var stringValue: String
        var intValue: Int?
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }
}
