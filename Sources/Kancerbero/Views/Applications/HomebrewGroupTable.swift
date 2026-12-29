import AppKit
import SwiftUI
import KancerberoCore

struct HomebrewGroupTable: View {
    let title: String
    let systemImage: String
    let tint: Color
    let packages: [KBHomebrewPackage]
    let totalCount: Int
    let outdatedCount: Int
    let isFiltering: Bool
    @Binding var selection: String?

    var body: some View {
        VStack(spacing: 0) {
            header

            Divider().opacity(0.4)

            if packages.isEmpty {
                Text(emptyMessage)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(Array(packages.enumerated()), id: \.element.id) { index, package in
                            row(package, shaded: index.isMultiple(of: 2))
                        }
                    }
                    .padding(8)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 6)
                if isFiltering {
                    Text("\(packages.count) of \(totalCount)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            HStack(spacing: 4) {
                Text("\(totalCount.formatted()) installed")
                Text("·")
                Text("\(outdatedCount.formatted()) outdated")
                    .foregroundStyle(outdatedCount > 0 ? Color.orange : Color.secondary)
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                String(localized: "\(title): \(totalCount) installed, \(outdatedCount) outdated", comment: "Homebrew group summary")
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var emptyMessage: String {
        if isFiltering, totalCount > 0 {
            return "No matches."
        }
        return String(localized: "No Homebrew \(title.lowercased()) installed.", comment: "Homebrew empty state")
    }

    private func row(_ package: KBHomebrewPackage, shaded: Bool) -> some View {
        let isSelected = selection == package.id
        return Button {
            selection = package.id
        } label: {
            HStack(spacing: 9) {
                icon(for: package)
                    .frame(width: iconSize(for: package), height: iconSize(for: package))

                VStack(alignment: .leading, spacing: 2) {
                    Text(package.displayName)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(package.name)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 6)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(package.installedVersionLabel ?? "—")
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let size = package.sizeBytes {
                        Text(KBFormat.bytes(size))
                            .font(.system(size: 9))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    badges(for: package)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                    .fill(isSelected ? tint.opacity(0.16)
                          : (shaded ? Color.primary.opacity(0.035) : Color.clear))
            }
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                        .strokeBorder(tint.opacity(0.55), lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tooltip(for: package))
        .accessibilityLabel(package.displayName)
        .accessibilityValue(accessibilityValue(for: package))
    }

    @ViewBuilder
    private func icon(for package: KBHomebrewPackage) -> some View {
        if let path = package.appTargets
            .compactMap(\.targetPath)
            .first(where: { FileManager.default.fileExists(atPath: $0) }) {
            Image(nsImage: ApplicationsTable.icon(for: path))
                .resizable()
                .aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: fallbackSymbol(for: package))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: iconSize(for: package), height: iconSize(for: package))
                .background {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(tint.opacity(0.12))
                }
        }
    }

    private func iconSize(for package: KBHomebrewPackage) -> CGFloat {
        package.kind == .cask ? 32 : 26
    }

    private func fallbackSymbol(for package: KBHomebrewPackage) -> String {
        switch package.kind {
        case .formula: return "terminal.fill"
        case .cask: return package.isApplication ? "app.fill" : "shippingbox.fill"
        }
    }

    @ViewBuilder
    private func badges(for package: KBHomebrewPackage) -> some View {
        HStack(spacing: 4) {
            if package.kind == .cask {
                badge(package.isApplication
                      ? String(localized: "Application", comment: "Homebrew package kind")
                      : String(localized: "CLI", comment: "Homebrew package kind"),
                      color: package.isApplication ? tint : .secondary)
            }
            if package.isPinned {
                badge("Pinned", color: .blue)
            }
            if package.isOutdated {
                badge("Outdated", color: .orange)
            }
            if package.isDeprecated {
                badge("Deprecated", color: .red)
            }
            if package.isDisabled {
                badge("Disabled", color: .secondary)
            }
        }
        .font(.system(size: 9, weight: .medium))
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .foregroundStyle(color)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background {
                Capsule().fill(color.opacity(0.12))
            }
    }

    private func tooltip(for package: KBHomebrewPackage) -> String {
        var lines = ["\(package.displayName) — \(package.kindTitle)"]
        lines.append(package.name)
        if let summary = package.summary, !summary.isEmpty {
            lines.append(summary)
        }
        if let tap = package.tap {
            lines.append("Tap: \(tap)")
        }
        if let installed = package.installedVersionLabel {
            lines.append("Installed: \(installed)")
        }
        return lines.joined(separator: "\n")
    }

    private func accessibilityValue(for package: KBHomebrewPackage) -> String {
        var parts = [package.kindTitle]
        if let version = package.installedVersionLabel {
            parts.append("version \(version)")
        }
        if package.isOutdated { parts.append("outdated") }
        if package.isDeprecated { parts.append("deprecated") }
        if package.isDisabled { parts.append("disabled") }
        return parts.joined(separator: ", ")
    }
}
