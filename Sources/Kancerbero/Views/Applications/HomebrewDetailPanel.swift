import AppKit
import SwiftUI
import KancerberoCore

struct HomebrewDetailPanel: View {
    let package: KBHomebrewPackage
    let onClose: () -> Void

    @State private var copied: CopyTarget?

    private enum CopyTarget: String {
        case uninstall
        case zap
    }

    private let formulaTint = Color(red: 0.94, green: 0.56, blue: 0.18)
    private let caskTint = Color(red: 0.60, green: 0.45, blue: 0.90)

    private var tint: Color {
        package.kind == .formula ? formulaTint : caskTint
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.4)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    warning
                    commands
                    metadata
                    dependencies
                    artifacts
                    paths
                    size
                    caveats
                    if let summary = package.summary, !summary.isEmpty {
                        Divider().opacity(0.4)
                        Text(summary)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(14)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: iconName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(tint.opacity(0.12))
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(package.displayName)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(2)
                Text(package.name)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            Spacer(minLength: 6)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close details")
        }
        .padding(12)
    }

    private var iconName: String {
        switch package.kind {
        case .formula: return "terminal.fill"
        case .cask: return package.isApplication ? "app.fill" : "shippingbox.fill"
        }
    }

    private var warning: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
            Text("Kancerbero does not uninstall Homebrew packages. "
                 + "Copy a command and run it in Terminal.")
                .font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .fill(Color.orange.opacity(0.10))
        }
        .overlay {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
        }
    }

    private var commands: some View {
        VStack(alignment: .leading, spacing: 10) {
            commandRow(title: "Uninstall",
                       command: package.uninstallCommand,
                       target: .uninstall)

            if let zap = package.zapUninstallCommand {
                commandRow(title: "Uninstall and remove data (--zap)",
                           command: zap,
                           target: .zap)

                Text("--zap also removes the cask's preferences, caches, logs and data. "
                     + "It may delete files shared with other apps.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !package.declaresZapPaths {
                    Text("This cask does not declare zap paths; --zap may not remove extra data.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("--zap only applies to casks; formulae have no zap step.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func commandRow(title: String,
                            command: String,
                            target: CopyTarget) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                Button {
                    copy(command, target: target)
                } label: {
                    Label(copied == target ? "Copied" : "Copy",
                          systemImage: copied == target ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Copy \(title.lowercased()) command")
            }

            Text(command)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(7)
                .background {
                    RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                        .fill(.quaternary.opacity(0.35))
                }
        }
    }

    private func copy(_ text: String, target: CopyTarget) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        withAnimation(.snappy(duration: 0.15)) { copied = target }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation(.snappy(duration: 0.15)) {
                if copied == target { copied = nil }
            }
        }
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 6) {
            detailRow("Type", package.kindTitle)
            if package.kind == .cask {
                detailRow("Kind", package.isApplication ? "Application" : "CLI")
            }
            if let installed = package.installedVersionLabel {
                detailRow("Installed", installedValue(installed))
            }
            if let latest = package.latestVersion {
                detailRow("Latest", latest)
            }
            if let tap = package.tap {
                detailRow("Tap", tap)
            }
            if let license = package.license {
                detailRow("License", license)
            }
            if let homepage = package.homepage, let url = URL(string: homepage) {
                HStack(alignment: .top, spacing: 6) {
                    Text("Homepage")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .frame(width: 78, alignment: .leading)
                    Link(homepage, destination: url)
                        .font(.system(size: 11))
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                }
            }
            if package.kind == .formula, let requested = package.installedOnRequest {
                detailRow("Installed as", requested ? "On request" : "Dependency")
            }
            if package.isPinned {
                detailRow("Pinned", "Yes")
            }
            if package.kind == .cask, let autoUpdates = package.autoUpdates {
                detailRow("Auto-updates", autoUpdates ? "Yes" : "No")
            }
            if let requirement = package.dependsOnMacOS {
                detailRow("Requires", requirement)
            }
            if package.kind == .formula, package.kegOnly {
                detailRow("Keg only", "Yes")
            }
            if package.kind == .formula, let poured = package.pouredFromBottle {
                detailRow("Built from", poured ? "Bottle" : "Source")
            }

            HStack(alignment: .top, spacing: 6) {
                Text("Status")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .frame(width: 78, alignment: .leading)
                Text(statusLabels.joined(separator: " · "))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var dependencies: some View {
        let sections: [(String, [String])] = package.kind == .formula
            ? [
                ("Required", package.dependencies),
                ("Build", package.buildDependencies),
                ("Optional", package.optionalDependencies),
                ("Recommended", package.recommendedDependencies),
                ("Runtime", package.runtimeDependencies)
            ]
            : []
        let nonEmpty = sections.filter { !$0.1.isEmpty }

        if package.kind == .formula {
            Divider().opacity(0.4)
            sectionTitle("Dependencies")
            if nonEmpty.isEmpty {
                Text("No dependencies.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(nonEmpty.enumerated()), id: \.offset) { _, section in
                    listRow(section.0, values: section.1)
                }
            }
        }
    }

    @ViewBuilder
    private var artifacts: some View {
        if package.kind == .cask, !package.artifacts.isEmpty {
            Divider().opacity(0.4)
            sectionTitle("Artifacts")
            ForEach(Array(package.artifacts.enumerated()), id: \.offset) { _, artifact in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .top, spacing: 6) {
                        Text(artifact.kind.capitalized)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .frame(width: 78, alignment: .leading)
                        VStack(alignment: .leading, spacing: 1) {
                            if !artifact.names.isEmpty {
                                Text(artifact.names.joined(separator: ", "))
                                    .font(.system(size: 11))
                                    .textSelection(.enabled)
                            }
                            if let target = artifact.target {
                                Text(target)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .lineLimit(2)
                                    .truncationMode(.middle)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var paths: some View {
        if !package.installPaths.isEmpty {
            Divider().opacity(0.4)
            sectionTitle("Installed paths")
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(package.installPaths.enumerated()), id: \.offset) { _, path in
                    Text(path)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder
    private var size: some View {
        if let sizeBytes = package.sizeBytes {
            VStack(alignment: .leading, spacing: 2) {
                detailRow("Estimated size", KBFormat.bytes(sizeBytes))
                Text("Allocated size of the package directories and cask app bundles; "
                     + "it may include files shared with other packages.")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var caveats: some View {
        if let caveats = package.caveats, !caveats.isEmpty {
            Divider().opacity(0.4)
            sectionTitle("Caveats")
            Text(caveats)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                        .fill(.quaternary.opacity(0.30))
                }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
    }

    private func listRow(_ label: String, values: [String]) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(width: 78, alignment: .leading)
            Text(values.joined(separator: ", "))
                .font(.system(size: 11))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func installedValue(_ installed: String) -> String {
        guard let date = package.installedTime else { return installed }
        return installed + " · " + date.formatted(date: .abbreviated, time: .shortened)
    }

    private var statusLabels: [String] {
        var labels: [String] = []
        if package.isOutdated { labels.append("Outdated") }
        if package.isDeprecated { labels.append("Deprecated") }
        if package.isDisabled { labels.append("Disabled") }
        if labels.isEmpty { labels.append("Up to date") }
        return labels
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(width: 78, alignment: .leading)
            Text(value)
                .font(.system(size: 11))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}
