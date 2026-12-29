import AppKit
import SwiftUI
import KancerberoCore

struct ApplicationsTable: View {
    @Environment(ApplicationsModel.self) private var model
    @Environment(AppModel.self) private var appModel
    @Binding var selection: String?

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            Divider().opacity(0.4)

            if model.isScanning, model.bundles.isEmpty {
                ProgressView("Scanning applications…")
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.visibleBundles.isEmpty {
                Text("No applications match the filter.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { proxy in
                    let layout = columnLayout()
                    let contentWidth = max(layout.tableWidth, proxy.size.width)
                    ScrollView(.vertical) {
                        ScrollView(.horizontal) {
                            VStack(spacing: 0) {
                                columnHeader(layout: layout)
                                Divider().opacity(0.4)
                                LazyVStack(spacing: 4) {
                                    ForEach(Array(model.visibleBundles.enumerated()),
                                            id: \.element.id) { index, bundle in
                                        row(bundle, shaded: index.isMultiple(of: 2),
                                            layout: layout)
                                    }
                                }
                                .padding(.horizontal, Column.listPadding)
                                .padding(.vertical, 4)
                            }
                            .frame(width: contentWidth, alignment: .topLeading)
                        }
                        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    }
                }
            }
        }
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

    private var searchBar: some View {
        @Bindable var model = model
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                searchField(model)
                countLabel(model)
                scopeGroup
                kindGroup(model)
                fullDiskAccessNoticeIfNeeded
                Spacer(minLength: 6)
                statusGroup(model)
            }

            // Narrow layouts (leftovers panel open) keep the filters
            // visible instead of clipping the right-hand controls.
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    searchField(model)
                    countLabel(model)
                    scopeGroup
                    fullDiskAccessNoticeIfNeeded
                    Spacer(minLength: 6)
                    statusGroup(model)
                }
                HStack(spacing: 8) {
                    kindGroup(model)
                    Spacer(minLength: 6)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func searchField(_ model: ApplicationsModel) -> some View {
        @Bindable var model = model
        return TextField("Filter applications", text: $model.searchText)
            .textFieldStyle(.roundedBorder)
            .frame(minWidth: 140, idealWidth: 190, maxWidth: 190)
            .help("Filter by name, bundle identifier or path")
    }

    private var scopeGroup: some View {
        CheckboxFilterGroup(
            "Scope",
            selection: scopeSelection,
            options: [.system, .user],
            optionTitle: { $0.title }
        )
    }

    private func kindGroup(_ model: ApplicationsModel) -> some View {
        @Bindable var model = model
        return CheckboxFilterGroup(
            "Kind",
            selection: $model.kindFilter,
            options: KBAppKind.allCases,
            optionTitle: { $0 == .application ? "Apps" : $0.pluralTitle },
            optionHelp: { kindHelp($0) }
        )
    }

    @ViewBuilder
    private var fullDiskAccessNoticeIfNeeded: some View {
#if !APP_STORE
        if appModel.fullDiskAccess == .denied {
            fullDiskAccessNotice
        }
#endif
    }

    private func countLabel(_ model: ApplicationsModel) -> some View {
        HStack(spacing: 0) {
            Text("\(model.visibleBundles.count) of \(model.bundles.count)")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: 84, alignment: .leading)
            Spacer().frame(width: 4)
        }
    }

    private func statusGroup(_ model: ApplicationsModel) -> some View {
        HStack(spacing: 8) {
            if model.isScanning || model.isTrashing {
                ProgressView().controlSize(.mini)
            }

            Button {
                Task { await model.refresh(force: true) }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .disabled(model.isScanning || model.isTrashing)
            .help("Rescan applications")
            .accessibilityLabel("Rescan applications")
        }
    }

    private func kindHelp(_ kind: KBAppKind) -> String {
        switch kind {
        case .application:
            return String(localized: "Applications: app bundles in /Applications and ~/Applications", comment: "App kind help")
        case .widget:
            return String(localized: "Widgets: widget extensions installed by applications", comment: "App kind help")
        case .plugin:
            return String(localized: "Plugins: plug-ins and extension panels installed by applications", comment: "App kind help")
        }
    }

    private var scopeSelection: Binding<Set<KBAppScope>> {
        Binding(
            get: { model.scopeFilter },
            set: { next in
                guard !next.isEmpty else { return }
                model.scopeFilter = next
            }
        )
    }

#if !APP_STORE
    private var fullDiskAccessNotice: some View {
        Button {
            appModel.openFullDiskAccessSettings()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 10, weight: .semibold))
                Text("FDA off")
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.orange)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background {
                Capsule().fill(Color.orange.opacity(0.10))
            }
            .overlay {
                Capsule().strokeBorder(Color.orange.opacity(0.30), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(appModel.fullDiskAccessBannerDetail)
        .accessibilityLabel("Full Disk Access is off")
        .accessibilityHint("Opens Full Disk Access settings")
    }
#endif

    private enum Column {
        static let spacing: CGFloat = 10
        static let iconSize: CGFloat = 32
        static let horizontalPadding: CGFloat = 18
        static let listPadding: CGFloat = 8
        static let rowPadding: CGFloat = 10
        static let handleWidth: CGFloat = 9
    }

    private struct ColumnLayout {
        let name: CGFloat
        let identifier: CGFloat
        let kind: CGFloat
        let source: CGFloat
        let size: CGFloat

        var tableWidth: CGFloat {
            name + identifier + kind + source + size
                + Column.spacing * 4 + Column.horizontalPadding * 2
        }
    }

    private func columnLayout() -> ColumnLayout {
        let stored = model.columnWidths
        return ColumnLayout(
            name: ApplicationsColumnWidths.clamp(
                stored.name, to: ApplicationsColumnWidths.nameRange),
            identifier: ApplicationsColumnWidths.clamp(
                stored.identifier, to: ApplicationsColumnWidths.identifierRange),
            kind: ApplicationsColumnWidths.clamp(
                stored.kind, to: ApplicationsColumnWidths.kindRange),
            source: ApplicationsColumnWidths.clamp(
                stored.source, to: ApplicationsColumnWidths.sourceRange),
            size: ApplicationsColumnWidths.clamp(
                stored.size, to: ApplicationsColumnWidths.sizeRange)
        )
    }

    private func columnHeader(layout: ColumnLayout) -> some View {
        HStack(spacing: Column.spacing) {
            sortButton(.name, "Name")
                .padding(.leading, Column.iconSize + Column.spacing)
                .frame(width: layout.name, alignment: .leading)
                .overlay(alignment: .trailing) {
                    columnResizeHandle(
                        "Name", width: layout.name,
                        range: ApplicationsColumnWidths.nameRange
                    ) { model.columnWidths.name = $0 }
                }
            sortButton(.identifier, "Identifier")
                .frame(width: layout.identifier, alignment: .leading)
                .overlay(alignment: .trailing) {
                    columnResizeHandle(
                        "Identifier", width: layout.identifier,
                        range: ApplicationsColumnWidths.identifierRange
                    ) { model.columnWidths.identifier = $0 }
                }
            sortButton(.kind, "Kind")
                .frame(width: layout.kind, alignment: .leading)
                .overlay(alignment: .trailing) {
                    columnResizeHandle(
                        "Kind", width: layout.kind,
                        range: ApplicationsColumnWidths.kindRange
                    ) { model.columnWidths.kind = $0 }
                }
            sortButton(.scope, "Source")
                .frame(width: layout.source, alignment: .leading)
                .overlay(alignment: .trailing) {
                    columnResizeHandle(
                        "Source", width: layout.source,
                        range: ApplicationsColumnWidths.sourceRange
                    ) { model.columnWidths.source = $0 }
                }
            sortButton(.size, "Size", alignment: .trailing)
                .frame(width: layout.size, alignment: .trailing)
                .overlay(alignment: .trailing) {
                    columnResizeHandle(
                        "Size", width: layout.size,
                        range: ApplicationsColumnWidths.sizeRange
                    ) { model.columnWidths.size = $0 }
                }
            Spacer(minLength: 0)
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, Column.horizontalPadding)
        .padding(.vertical, 4)
    }

    private func columnResizeHandle(_ title: LocalizedStringKey,
                                    width: CGFloat,
                                    range: ClosedRange<CGFloat>,
                                    onResize: @escaping (CGFloat) -> Void) -> some View {
        ApplicationsColumnResizeHandle(title: title, width: width,
                                       range: range, onResize: onResize)
    }

    private func sortButton(_ column: ApplicationsSortColumn,
                            _ title: LocalizedStringKey,
                            alignment: Alignment = .leading) -> some View {
        let active = model.sortColumn == column
        return Button {
            model.sort(by: column)
        } label: {
            HStack(spacing: 4) {
                Text(title)
                if active {
                    Image(systemName: model.sortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                }
            }
            .foregroundStyle(active ? Color.primary : Color.secondary)
            .frame(maxWidth: .infinity, alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Text("Sort by \(title)"))
        .accessibilityLabel(Text("Sort by \(title)"))
        .accessibilityValue(active
            ? Text(model.sortAscending ? "Ascending" : "Descending")
            : Text(""))
    }

    private func row(_ bundle: KBAppBundle, shaded: Bool,
                     layout: ColumnLayout) -> some View {
        Button {
            Task { await model.select(bundle.path) }
        } label: {
            HStack(spacing: Column.spacing) {
                HStack(spacing: Column.spacing) {
                    Image(nsImage: Self.icon(for: bundle.path))
                        .resizable()
                        .frame(width: Column.iconSize, height: Column.iconSize)

                    HStack(spacing: 6) {
                        Text(bundle.name)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                        if bundle.isProtected {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .help("Protected by macOS")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(width: layout.name, alignment: .leading)

                Text(bundle.bundleIdentifier ?? bundle.path)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(width: layout.identifier, alignment: .leading)

                Text(bundle.kind.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: layout.kind, alignment: .leading)

                Text(bundle.scope.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(bundle.scope == .system
                        ? Color.secondary
                        : Color.accentColor)
                    .frame(width: layout.source, alignment: .leading)

                Text(bundle.sizeBytes.map { KBFormat.bytes($0) } ?? "—")
                    .font(.system(size: 13, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: layout.size, alignment: .trailing)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 3)
            .padding(.horizontal, Column.rowPadding)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selection == bundle.path
                        ? Color.accentColor.opacity(0.16)
                        : shaded ? Color.primary.opacity(0.04) : Color.clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private static let icons = NSCache<NSString, NSImage>()

    static func icon(for path: String) -> NSImage {
        let key = path as NSString
        if let cached = icons.object(forKey: key) {
            return cached
        }
        let image = NSWorkspace.shared.icon(forFile: path)
        image.size = NSSize(width: Column.iconSize, height: Column.iconSize)
        icons.setObject(image, forKey: key)
        return image
    }
}

private struct ApplicationsColumnResizeHandle: View {
    let title: LocalizedStringKey
    let width: CGFloat
    let range: ClosedRange<CGFloat>
    let onResize: (CGFloat) -> Void

    @State private var startWidth: CGFloat?
    @State private var hovering = false

    var body: some View {
        Rectangle()
            .fill(hovering
                  ? Color.accentColor.opacity(0.8)
                  : Color.primary.opacity(0.18))
            .frame(width: 0.75)
            .frame(width: 9, alignment: .trailing)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let base = startWidth ?? width
                        if startWidth == nil {
                            startWidth = width
                        }
                        let next = ApplicationsColumnWidths.clamp(
                            base + value.translation.width, to: range)
                        if next != width {
                            onResize(next)
                        }
                    }
                    .onEnded { _ in
                        startWidth = nil
                    }
            )
            .onHover { inside in
                hovering = inside
                if inside {
                    NSCursor.resizeLeftRight.set()
                } else {
                    NSCursor.arrow.set()
                }
            }
            .onDisappear {
                NSCursor.arrow.set()
            }
            .help(Text("Drag to resize the \(Text(title)) column"))
            .accessibilityLabel(Text("Resize \(Text(title)) column"))
            .accessibilityHint("Drag left or right")
    }
}
