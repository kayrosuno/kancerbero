import Foundation

/// Estimates installed sizes without scanning the whole disk: one `du -sk`
/// over the package paths only (Homebrew Cellar/Caskroom and cask app
/// bundles). Sizes are allocated bytes and may include files shared between
/// packages.
public enum HomebrewSizer {
    public static func estimate(packages: [KBHomebrewPackage],
                                timeout: TimeInterval = 30) -> [String: Int64] {
        var owners: [String: [String]] = [:]
        let fileManager = FileManager.default
        for package in packages {
            for path in package.sizePaths where !path.isEmpty {
                owners[path, default: []].append(package.id)
            }
        }

        let existing = owners.keys
            .filter { fileManager.fileExists(atPath: $0) }
            .sorted()
        guard !existing.isEmpty else { return [:] }

        let result = CommandRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/du"),
            arguments: ["-sk"] + existing,
            timeout: timeout
        )
        guard !result.timedOut, result.launchError == nil else { return [:] }

        var sizes: [String: Int64] = [:]
        for line in result.stdoutString.split(separator: "\n") {
            guard let tab = line.firstIndex(of: "\t"),
                  let kibibytes = Int64(line[..<tab]) else { continue }
            let path = String(line[line.index(after: tab)...])
            for id in owners[path] ?? [] {
                sizes[id, default: 0] += kibibytes * 1024
            }
        }
        return sizes
    }
}
