import Foundation
import Observation
import KancerberoCore

struct HomebrewFailure: Equatable {
    var title: String
    var message: String
    var detail: String?
    var isBrewMissing = false
}

@MainActor
@Observable
final class HomebrewModel {
    private(set) var formulae: [KBHomebrewPackage] = []
    private(set) var casks: [KBHomebrewPackage] = []
    private(set) var isRefreshing = false
    private(set) var isEstimatingSizes = false
    private(set) var lastRefresh: Date?
    private(set) var brewPath: String?
    var searchText = ""
    var onlyOutdated = false
    var selectedID: String?
    var failure: HomebrewFailure?

    @ObservationIgnored private var didAttemptLoad = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var pendingSelection: String?
    @ObservationIgnored private var didApplyPendingSelection = false
    @ObservationIgnored private let loader: @Sendable () throws -> HomebrewSnapshot

    init(arguments: [String] = CommandLine.arguments,
         loader: @escaping @Sendable () throws -> HomebrewSnapshot = {
             try HomebrewRunner.loadInstalled()
         }) {
        self.loader = loader
        if let index = arguments.firstIndex(of: "--applications-homebrew-search"),
           index + 1 < arguments.count {
            searchText = arguments[index + 1]
        }
        if let index = arguments.firstIndex(of: "--applications-homebrew-selected"),
           index + 1 < arguments.count {
            pendingSelection = arguments[index + 1]
        }
        if arguments.contains("--applications-homebrew-outdated") {
            onlyOutdated = true
        }
    }

    var formulaCount: Int { formulae.count }
    var caskCount: Int { casks.count }
    var packageCount: Int { formulae.count + casks.count }
    var applicationCount: Int { casks.lazy.filter(\.isApplication).count }
    var outdatedCount: Int {
        formulae.lazy.filter(\.isOutdated).count + casks.lazy.filter(\.isOutdated).count
    }
    var outdatedFormulaCount: Int {
        formulae.lazy.filter(\.isOutdated).count
    }
    var outdatedCaskCount: Int {
        casks.lazy.filter(\.isOutdated).count
    }
    var totalEstimatedSize: Int64 {
        (formulae + casks).compactMap(\.sizeBytes).reduce(0, +)
    }

    var selectedPackage: KBHomebrewPackage? {
        guard let selectedID else { return nil }
        return (formulae + casks).first { $0.id == selectedID }
    }

    private var normalizedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var isFiltering: Bool {
        !normalizedQuery.isEmpty || onlyOutdated
    }

    var visibleFormulae: [KBHomebrewPackage] {
        filtered(formulae)
    }

    var visibleCasks: [KBHomebrewPackage] {
        filtered(casks)
    }

    private func filtered(_ items: [KBHomebrewPackage]) -> [KBHomebrewPackage] {
        let query = normalizedQuery
        return items.filter { package in
            if onlyOutdated, !package.isOutdated { return false }
            guard !query.isEmpty else { return true }
            return package.displayName.lowercased().contains(query)
                || package.name.lowercased().contains(query)
                || (package.summary?.lowercased().contains(query) ?? false)
                || (package.tap?.lowercased().contains(query) ?? false)
                || (package.homepage?.lowercased().contains(query) ?? false)
                || (package.caveats?.lowercased().contains(query) ?? false)
                || package.dependencies.contains { $0.lowercased().contains(query) }
                || package.buildDependencies.contains { $0.lowercased().contains(query) }
                || package.runtimeDependencies.contains { $0.lowercased().contains(query) }
                || package.installPaths.contains { $0.lowercased().contains(query) }
                || package.appTargets.contains {
                    $0.appName.lowercased().contains(query)
                        || ($0.targetPath?.lowercased().contains(query) ?? false)
                }
        }
    }

    func select(_ package: KBHomebrewPackage?) {
        selectedID = package?.id
    }

    func dismissFailure() {
        failure = nil
    }

    func loadIfNeeded() async {
        guard !didAttemptLoad else { return }
        didAttemptLoad = true
        await refresh(force: true)
    }

    func refresh(force: Bool = false) async {
        guard !isRefreshing else { return }
        if !force, let lastRefresh,
           Date().timeIntervalSince(lastRefresh) < 60 {
            return
        }

        isRefreshing = true
        generation += 1
        let currentGeneration = generation
        let loader = self.loader
        defer {
            if currentGeneration == generation {
                isRefreshing = false
            }
        }

        do {
            let snapshot = try await Task.detached(priority: .utility) {
                try loader()
            }.value
            guard currentGeneration == generation else { return }
            apply(snapshot)
            Task { await estimateSizes(generation: currentGeneration) }
        } catch {
            guard currentGeneration == generation else { return }
            failure = Self.failure(for: error)
        }
    }

    private func apply(_ snapshot: HomebrewSnapshot) {
        let previous = Dictionary(
            (formulae + casks).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var packages = snapshot.packages.map { package -> KBHomebrewPackage in
            guard let old = previous[package.id],
                  old.installedVersions == package.installedVersions,
                  old.sizePaths == package.sizePaths else {
                return package
            }
            var copy = package
            copy.sizeBytes = old.sizeBytes
            return copy
        }
        packages.sort {
            $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }

        formulae = packages.filter { $0.kind == .formula }
        casks = packages.filter { $0.kind == .cask }
        brewPath = snapshot.brewPath
        lastRefresh = snapshot.generatedAt
        failure = nil

        if let selectedID,
           !(formulae + casks).contains(where: { $0.id == selectedID }) {
            self.selectedID = nil
        }
        applyPendingSelectionIfNeeded(in: packages)
    }

    private func estimateSizes(generation currentGeneration: Int) async {
        let snapshot = formulae + casks
        guard !snapshot.isEmpty else { return }
        isEstimatingSizes = true
        defer {
            if currentGeneration == generation {
                isEstimatingSizes = false
            }
        }

        let sizes = await Task.detached(priority: .utility) {
            HomebrewSizer.estimate(packages: snapshot)
        }.value
        guard currentGeneration == generation else { return }

        for index in formulae.indices {
            formulae[index].sizeBytes = sizes[formulae[index].id]
        }
        for index in casks.indices {
            casks[index].sizeBytes = sizes[casks[index].id]
        }
    }

    private func applyPendingSelectionIfNeeded(in packages: [KBHomebrewPackage]) {
        guard !didApplyPendingSelection, let pendingSelection else { return }
        didApplyPendingSelection = true
        let needle = pendingSelection.lowercased()
        let match = packages.first { package in
            package.id.lowercased() == needle
                || package.name.lowercased() == needle
                || package.displayName.lowercased() == needle
                || package.appTargets.contains {
                    $0.appName.lowercased() == needle
                        || ($0.targetPath?.lowercased() == needle)
                }
        }
        if let match {
            selectedID = match.id
        }
    }

    private static func failure(for error: Error) -> HomebrewFailure {
        switch error {
        case HomebrewError.notInstalled:
            return HomebrewFailure(
                title: String(localized: "Homebrew not found", comment: "Homebrew failure"),
                message: String(localized: "Install Homebrew or check that brew is available at /opt/homebrew/bin/brew or /usr/local/bin/brew.", comment: "Homebrew failure"),
                detail: nil,
                isBrewMissing: true
            )
        case let HomebrewError.timedOut(seconds):
            return HomebrewFailure(
                title: String(localized: "Homebrew timed out", comment: "Homebrew failure"),
                message: String(localized: "brew info did not finish within \(seconds) seconds.", comment: "Homebrew failure"),
                detail: nil
            )
        case HomebrewError.unsupportedJSON:
            return HomebrewFailure(
                title: String(localized: "Homebrew is too old", comment: "Homebrew failure"),
                message: String(localized: "This Homebrew version does not support JSON output. Run brew update in Terminal, then refresh.", comment: "Homebrew failure"),
                detail: nil
            )
        case let HomebrewError.commandFailed(status, stderr):
            return HomebrewFailure(
                title: String(localized: "Could not read Homebrew packages", comment: "Homebrew failure"),
                message: String(localized: "brew exited with status \(status).", comment: "Homebrew failure"),
                detail: Self.truncated(stderr)
            )
        case let HomebrewError.malformedJSON(message):
            return HomebrewFailure(
                title: String(localized: "Unreadable Homebrew data", comment: "Homebrew failure"),
                message: String(localized: "Homebrew returned data Kancerbero could not read. Update Homebrew and try again.", comment: "Homebrew failure"),
                detail: Self.truncated(message)
            )
        default:
            return HomebrewFailure(
                title: String(localized: "Could not read Homebrew packages", comment: "Homebrew failure"),
                message: error.localizedDescription,
                detail: nil
            )
        }
    }

    private static func truncated(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(1_500))
    }
}
