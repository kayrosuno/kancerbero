import SwiftUI
import KancerberoCore

struct HomebrewView: View {
    @Environment(HomebrewModel.self) private var model
    @Environment(UIState.self) private var ui

    private let formulaTint = Color(red: 0.94, green: 0.56, blue: 0.18)
    private let caskTint = Color(red: 0.60, green: 0.45, blue: 0.90)

    private var hasData: Bool {
        model.packageCount > 0
    }

    var body: some View {
        @Bindable var model = model
        return VStack(spacing: 10) {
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
                splitContent
            }
        }
        .task { await model.loadIfNeeded() }
    }

    private func filterBar(model: HomebrewModel) -> some View {
        @Bindable var model = model
        return HStack(spacing: 10) {
            TextField("Filter Homebrew formulae and casks",
                      text: $model.searchText)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 180, idealWidth: 280, maxWidth: 280)
                .help("Filter by name, token, description, tap, dependency or path")

            Toggle("Outdated", isOn: $model.onlyOutdated)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .font(.system(size: 11))
                .help("Show only outdated formulae and casks")

            Spacer(minLength: 8)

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
            return String(localized: "Refresh Homebrew packages with \(brewPath)", comment: "Homebrew refresh help")
        }
        return String(localized: "Refresh Homebrew packages", comment: "Homebrew refresh help")
    }

    private var splitContent: some View {
        GeometryReader { proxy in
            let hasDetail = model.selectedPackage != nil
            let detailWidth: CGFloat = hasDetail ? 380 : 0
            let detailGap: CGFloat = hasDetail ? 12 : 0
            let available = max(0, proxy.size.width - detailWidth - detailGap)
            let splitAvailable = max(0, available - HomebrewSplit.dividerWidth)
            let fraction = HomebrewSplit.clampedFraction(
                ui.homebrew.splitFraction, availableWidth: splitAvailable)
            let casksWidth = splitAvailable > 0
                ? (splitAvailable * fraction).rounded(.toNearestOrAwayFromZero)
                : 0
            let formulaeWidth = max(0, splitAvailable - casksWidth)

            HStack(spacing: 0) {
                HomebrewGroupTable(
                    title: String(localized: "Casks", comment: "Homebrew group"),
                    systemImage: "shippingbox.fill",
                    tint: caskTint,
                    packages: model.visibleCasks,
                    totalCount: model.caskCount,
                    outdatedCount: model.outdatedCaskCount,
                    isFiltering: model.isFiltering,
                    selection: Binding(
                        get: { model.selectedID },
                        set: { model.selectedID = $0 }
                    )
                )
                .frame(width: casksWidth)

                PanelResizeDivider(
                    height: proxy.size.height,
                    width: HomebrewSplit.dividerWidth,
                    fraction: fraction,
                    availableWidth: splitAvailable,
                    accessibilityLabel: "Resize Homebrew tables",
                    help: "Drag to resize the Casks and Formulae tables",
                    clamp: {
                        HomebrewSplit.clampedFraction($0, availableWidth: splitAvailable)
                    },
                    onResize: { ui.homebrew.splitFraction = $0 }
                )

                HomebrewGroupTable(
                    title: String(localized: "Formulae", comment: "Homebrew group"),
                    systemImage: "terminal.fill",
                    tint: formulaTint,
                    packages: model.visibleFormulae,
                    totalCount: model.formulaCount,
                    outdatedCount: model.outdatedFormulaCount,
                    isFiltering: model.isFiltering,
                    selection: Binding(
                        get: { model.selectedID },
                        set: { model.selectedID = $0 }
                    )
                )
                .frame(width: formulaeWidth)

                if let selected = model.selectedPackage {
                    HomebrewDetailPanel(package: selected) {
                        model.select(nil)
                    }
                    .frame(width: detailWidth)
                    .padding(.leading, detailGap)
                    .transition(.move(edge: .trailing))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
        }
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

enum HomebrewSplit {
    static let dividerWidth: CGFloat = 10
    static let casksMinimumWidth: CGFloat = 240
    static let formulaeMinimumWidth: CGFloat = 280
    static let defaultFraction: CGFloat = 0.5

    /// Fraction of the tables' area given to the left table (Casks).
    static func clampedFraction(_ fraction: CGFloat,
                                availableWidth: CGFloat) -> CGFloat {
        guard availableWidth > 0, fraction.isFinite else { return defaultFraction }
        let lower = casksMinimumWidth / availableWidth
        let upper = 1 - formulaeMinimumWidth / availableWidth
        guard lower < upper else { return defaultFraction }
        return min(max(fraction, lower), upper)
    }
}
