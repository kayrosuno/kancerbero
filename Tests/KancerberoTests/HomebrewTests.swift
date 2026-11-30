import Foundation

/// Standalone Homebrew decoding and command regression tests; compile alongside
/// KBHomebrewModels.swift, CommandRunner.swift and HomebrewRunner.swift.
/// See docs/verification.md for the command (no test target is required).
@main
enum HomebrewTests {
    static func main() {
        func expect(_ condition: Bool, _ message: String) {
            if !condition {
                print("FAIL: \(message)")
                exit(1)
            }
        }

        let fixture = """
        {
          "formulae": [
            {
              "name": "abseil",
              "full_name": "abseil",
              "desc": "C++ Common Libraries",
              "tap": "homebrew/core",
              "homepage": "https://abseil.io",
              "license": "Apache-2.0",
              "outdated": true,
              "deprecated": false,
              "disabled": false,
              "pinned": true,
              "keg_only": false,
              "caveats": "Build with care.",
              "dependencies": ["absl"],
              "build_dependencies": ["cmake"],
              "runtime_dependencies": ["absl"],
              "versions": { "stable": "20260817.0" },
              "installed": [
                {
                  "version": "20260817.0",
                  "sbom": "/opt/homebrew/Cellar/abseil/20260817.0/sbom.spdx.json",
                  "time": 1700000000,
                  "runtime_dependencies": ["absl"],
                  "installed_on_request": false,
                  "poured_from_bottle": true
                }
              ]
            }
          ],
          "casks": [
            {
              "token": "claude",
              "name": ["Claude"],
              "desc": "Anthropic's official Claude AI desktop app",
              "tap": "homebrew/cask",
              "homepage": "https://claude.com/download",
              "caveats": "Requires macOS 13.",
              "auto_updates": true,
              "installed": "6.28899.6,2f5fc",
              "version": "6.28899.6,2f5fc",
              "installed_time": 1700000100,
              "outdated": false,
              "deprecated": false,
              "disabled": false,
              "depends_on": { "macos": { ">=": ["13"] } },
              "artifacts": [
                { "app": ["Claude.app"], "target": "/Applications/Claude.app" },
                { "binary": ["claude"], "target": "/opt/homebrew/bin/claude" },
                { "zap": [{ "trash": ["~/Library/Caches/com.anthropic.claudefordesktop"] }] }
              ]
            },
            {
              "token": "codex",
              "name": ["Codex"],
              "desc": "Codex CLI",
              "tap": "homebrew/cask",
              "installed": "0.171.0",
              "version": "0.171.0",
              "artifacts": [
                { "binary": ["bin/codex"], "target": "/opt/homebrew/bin/codex" },
                { "zap": [{ "trash": ["~/.codex"] }] }
              ]
            }
          ]
        }
        """

        do {
            let packages = try HomebrewDecoder.decode(Data(fixture.utf8),
                                                      brewPrefix: "/opt/homebrew")
            expect(packages.count == 3, "three packages decoded")
            expect(packages.filter { $0.isApplication }.count == 1, "one application")
            expect(packages.filter { $0.kind == .formula }.count == 1, "one formula")
            expect(packages.filter { $0.kind == .cask }.count == 2, "two casks")

            guard let formula = packages.first(where: { $0.id == "formula:abseil" }) else {
                print("FAIL: formula missing")
                exit(1)
            }
            expect(formula.kind == .formula, "formula kind")
            expect(formula.installedVersions == ["20260817.0"], "formula version")
            expect(formula.installedOnRequest == false, "installed as dependency")
            expect(formula.isPinned, "formula pinned")
            expect(formula.dependencies == ["absl"], "formula dependencies")
            expect(formula.buildDependencies == ["cmake"], "formula build dependencies")
            expect(formula.runtimeDependencies == ["absl"], "formula runtime dependencies")
            expect(formula.homepage == "https://abseil.io", "formula homepage")
            expect(formula.license == "Apache-2.0", "formula license")
            expect(formula.caveats == "Build with care.", "formula caveats")
            expect(formula.pouredFromBottle == true, "formula bottle")
            expect(formula.installPaths.contains("/opt/homebrew/Cellar/abseil/20260817.0"),
                   "keg path")
            expect(formula.installPaths.contains("/opt/homebrew/opt/abseil"), "opt path")
            expect(formula.sizePaths == ["/opt/homebrew/Cellar/abseil/20260817.0"],
                   "size paths exclude the opt symlink")
            expect(formula.uninstallCommand == "brew uninstall --formula abseil",
                   "formula command")
            expect(formula.zapUninstallCommand == nil, "no zap for formulae")

            guard let claude = packages.first(where: { $0.id == "cask:claude" }) else {
                print("FAIL: claude missing")
                exit(1)
            }
            expect(claude.isApplication, "cask with app artifact is an application")
            expect(claude.displayName == "Claude", "cask display name")
            expect(claude.installedVersions == ["6.28899.6"], "cask version hash stripped")
            expect(claude.latestVersion == "6.28899.6", "cask latest version hash stripped")
            expect(claude.autoUpdates == true, "cask auto-updates")
            expect(claude.dependsOnMacOS == "macOS ≥ 13", "cask macOS requirement")
            expect(claude.homepage == "https://claude.com/download", "cask homepage")
            expect(claude.caveats == "Requires macOS 13.", "cask caveats")
            expect(claude.appTargets.count == 1, "one app target")
            expect(claude.appTargets.first?.appName == "Claude.app", "app name")
            expect(claude.appTargets.first?.targetPath == "/Applications/Claude.app",
                   "app target path")
            expect(claude.artifacts.contains { $0.kind == "binary" }, "binary artifact")
            expect(claude.installPaths.contains("/opt/homebrew/Caskroom/claude"),
                   "caskroom path")
            expect(claude.installPaths.contains("/Applications/Claude.app"), "app path")
            expect(claude.installPaths.contains("/opt/homebrew/bin/claude"), "binary path")
            expect(claude.sizePaths.contains("/opt/homebrew/Caskroom/claude"), "size caskroom")
            expect(claude.sizePaths.contains("/Applications/Claude.app"), "size app")
            expect(!claude.sizePaths.contains("/opt/homebrew/bin/claude"),
                   "binary symlink excluded from size")
            expect(claude.declaresZapPaths, "zap paths detected")
            expect(claude.uninstallCommand == "brew uninstall --cask claude", "cask command")
            expect(claude.zapUninstallCommand
                    == "brew uninstall --cask claude --zap", "cask zap command")

            guard let codex = packages.first(where: { $0.id == "cask:codex" }) else {
                print("FAIL: codex missing")
                exit(1)
            }
            expect(!codex.isApplication, "CLI cask is not an application")
            expect(codex.appTargets.isEmpty, "CLI cask has no app target")
            expect(codex.installPaths.contains("/opt/homebrew/bin/codex"), "CLI path")
            expect(codex.declaresZapPaths, "CLI cask zap paths detected")
            expect(codex.zapUninstallCommand
                    == "brew uninstall --cask codex --zap", "CLI cask zap command")

            let empty = try HomebrewDecoder.decode(Data(#"{"formulae":[],"casks":[]}"#.utf8))
            expect(empty.isEmpty, "empty payload decodes to no packages")
        } catch {
            print("FAIL: fixture decode threw \(error)")
            exit(1)
        }

        do {
            _ = try HomebrewDecoder.decode(Data("not json".utf8))
            print("FAIL: malformed JSON did not throw")
            exit(1)
        } catch let error as HomebrewError {
            guard case .malformedJSON = error else {
                print("FAIL: unexpected error \(error)")
                exit(1)
            }
        } catch {
            print("FAIL: unexpected non-Homebrew error \(error)")
            exit(1)
        }

        expect(HomebrewRunner.detectBrew(candidatePaths: ["/nonexistent/brew"]) == nil,
               "missing brew is not detected")
        expect(HomebrewRunner.candidatePaths.contains("/opt/homebrew/bin/brew"),
               "Apple silicon path is probed")

        let result = CommandRunner.run(executableURL: URL(fileURLWithPath: "/bin/sleep"),
                                       arguments: ["5"],
                                       timeout: 0.1)
        expect(result.timedOut, "command timeout is reported")

        print("homebrew tests: OK")
    }
}
