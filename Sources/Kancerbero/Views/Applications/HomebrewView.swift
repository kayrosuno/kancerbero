import SwiftUI
import KancerberoCore

struct HomebrewView: View {
    @Environment(HomebrewModel.self) private var model
    @Environment(UIState.self) private var ui

    private let totalTint = AppSection.applications.tint
    private let formulaTint = Color(red: 0.94, green: 0.56, blue: 0.18)
    private let caskTint = Color(red: 0.60, green: 0.45, blue: 0.90)

    private var hasData: Bool {
        model.packageCount > 0
    }

    var body: some View {
        @Bindable var model = model
        return VStack(spacing: 10) {
            if !ui.cardsCollapsed(for: .applications) {
                summary
                    .transition(.opacity)
            }

            filterBar(model: model)

            if let failure = model.failure, hasData {
                failureBanner(failure)
            }

            if model.isRefreshing, !hasData {
                ProgressView("Reading Homebrew packages…")
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let failure = model.failure, !hasData {
                unavailable(failure)
            } else {
                packagesContent
            }
        }
        .task { await model.loadIfNeeded() }
    }

    private var summary: some View {
        HStack(spacing: 8) {
            SummaryCard(
                title: "Total",
                value: KBFormat.compactCount(model.packageCount),
                caption: "packages",
                systemImage: "square.stack.3d.up.fill",
                tint: totalTint,
                action: { model.toggleKindFilter(nil) },
                isSelected: model.kindFilter == nil,
                filterHint: "Show all packages",
                helpText: "Total: all installed Homebrew formulae and casks. "
                    + "Click to clear the type filter.",
                singleLine: true
            )
            .frame(width: KBTheme.compactSummaryCardWidth)

            SummaryCard(
                title: "Formulae",
                value: KBFormat.compactCount(model.formulaCount),
                caption: "installed",
                systemImage: "terminal.fill",
                tint: formulaTint,
                action: { model.toggleKindFilter(.formula) },
                isSelected: model.kindFilter == .formula,
                filterHint: "Show only formulae",
                helpText: "Formulae: command-line packages installed by Homebrew. "
                    + "Click to filter the table; click again to show all.",
                singleLine: true
            )
            .frame(width: KBTheme.compactSummaryCardWidth)

            SummaryCard(
                title: "Casks",
                value: KBFormat.compactCount(model.caskCount),
                caption: "installed",
                systemImage: "shippingbox.fill",
                tint: caskTint,
                action: { model.toggleKindFilter(.cask) },
                isSelected: model.kindFilter == .cask,
                filterHint: "Show only casks",
                helpText: "Casks: macOS apps and binaries installed by Homebrew. "
                    + "Click to filter the table; click again to show all.",
                singleLine: true
            )
            .frame(width: KBTheme.compactSummaryCardWidth)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func filterBar(model: HomebrewModel) -> some View {
        @Bindable var model = model
        return HStack(spacing: 10) {
            TextField("Filter Homebrew formulae and casks",
                      text: $model.searchText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 280)
                .help("Filter by name, token, description, tap, dependency or path")

            Spacer(minLength: 8)

            if model.outdatedCount > 0 {
                Text("\(model.outdatedCount) outdated")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .monospacedDigit()
            }

            if model.isEstimatingSizes {
                ProgressView()
                    .controlSize(.mini)
                    .help("Estimating sizes from Homebrew package directories")
            } else if model.totalEstimatedSize > 0 {
                Text("\(KBFormat.bytes(model.totalEstimatedSize)) est.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .help("Estimated allocated size of Homebrew package directories and cask app bundles")
            }

            if model.isRefreshing {
                ProgressView().controlSize(.small)
            }

            Button {
                Task { await model.refresh(force: true) }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(model.isRefreshing)
            .help(refreshHelp)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background {
            RoundedRectangle(cornerRadius: KBTheme.cardRadius, style: .continuous)
                .fill(.regularMaterial)
        }
        .overlay {
            RoundedRectangle(cornerRadius: KBTheme.cardRadius, style: .continuous)
                .strokeBorder(.quaternary.opacity(0.5), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.06), radius: 10, y: 4)
    }

    private var refreshHelp: String {
        if let brewPath = model.brewPath {
            return "Refresh Homebrew packages with \(brewPath)"
        }
        return "Refresh Homebrew packages"
    }

    private var packagesContent: some View {
        HStack(spacing: 12) {
            HomebrewGroupTable(
                title: "Packages",
                systemImage: "shippingbox.fill",
                tint: totalTint,
                packages: model.visiblePackages,
                totalCount: model.packageCount,
                isFiltering: model.isFiltering,
                selection: Binding(
                    get: { model.selectedID },
                    set: { model.selectedID = $0 }
                )
            )

            if let selected = model.selectedPackage {
                HomebrewDetailPanel(package: selected) {
                    model.select(nil)
                }
                .frame(width: 380)
                .transition(.move(edge: .trailing))
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func failureBanner(_ failure: HomebrewFailure) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)

            Text(failure.message)
                .font(.system(size: 11))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 6)

            Button("Retry") {
                Task { await model.refresh(force: true) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button("Dismiss") {
                model.dismissFailure()
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .fill(Color.orange.opacity(0.08))
        }
        .overlay {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
        }
    }

    private func unavailable(_ failure: HomebrewFailure) -> some View {
        ContentUnavailableView {
            Label(failure.title,
                  systemImage: failure.isBrewMissing ? "shippingbox" : "exclamationmark.triangle")
        } description: {
            VStack(spacing: 8) {
                Text(failure.message)
                if let detail = failure.detail {
                    Text(detail)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: 520, alignment: .leading)
                }
            }
        } actions: {
            Button("Retry") {
                Task { await model.refresh(force: true) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
