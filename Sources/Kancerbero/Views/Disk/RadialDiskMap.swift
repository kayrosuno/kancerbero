import AppKit
import SwiftUI
import KancerberoCore

/// Sunburst map of the scanned tree. The current node is the center; each ring
/// represents one level of descendants, and each sector's angle is proportional
/// to its allocated size. A single click selects a sector (or clears the
/// selection on empty space, the center or a synthetic sector); double-clicking
/// a directory drills into it, and double-clicking the center drills up.
struct RadialDiskMap: View {
    let root: KBDiskNode
    let focus: KBDiskNode
    let volumeCapacity: UInt64?
    let showHidden: Bool
    let showPackageContents: Bool
    let selectedPath: String?
    /// A file selected in Contents or Largest files. Files are not tree nodes,
    /// so the map draws a synthetic wedge for it when its parent is the focus.
    let selectedFile: KBDiskFile?
    let onSelect: (KBDiskNode) -> Void
    let onPick: (KBDiskNode?) -> Void
    let onCenterTap: () -> Void
    /// Paths already moved to the Trash: removed from the map until a rescan.
    var excludedPaths: Set<String> = []

    @Environment(\.byteUnitSystem) private var byteUnitSystem

    @State private var hoveredID: String?
    @State private var tooltipID: String?
    @State private var tooltipTask: Task<Void, Never>?
    @State private var tooltipSize: CGSize = .zero
    @State private var hoverLocation: CGPoint = .zero

    private let maxDepth = 3
    private let minimumLabelAngle = 0.28

    var body: some View {
        GeometryReader { proxy in
            let layout = makeLayout(in: proxy.size)

            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    draw(layout: layout, context: &context)
                }

                centerLabel(centerRadius: layout.centerRadius)
                    .position(layout.center)
                    .allowsHitTesting(false)

                if let tooltipID,
                   let sector = layout.sectors.first(where: { $0.id == tooltipID }) {
                    tooltip(sector)
                        .onGeometryChange(for: CGSize.self) { geometry in
                            geometry.size
                        } action: { newSize in
                            tooltipSize = newSize
                        }
                        .opacity(tooltipSize == .zero ? 0 : 1)
                        .position(tooltipPosition(for: sector, in: layout,
                                                  tooltipSize: tooltipSize,
                                                  cursor: hoverLocation))
                        .allowsHitTesting(false)
                        .animation(.snappy(duration: 0.12), value: tooltipID)
                }
            }
            .contentShape(Rectangle())
            .contextMenu {
                if let node = contextNode(in: layout) {
                    Button("Show in Finder") {
                        showInFinder(node)
                    }
                    Button("Get Info") {
                        FinderInfo.show(atPath: node.path)
                    }
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    hoverLocation = location
                    hoveredID = sector(at: location, layout: layout)?.id
                case .ended:
                    hoveredID = nil
                }
            }
            .onChange(of: hoveredID) { _, newValue in
                tooltipTask?.cancel()
                guard let newValue else {
                    tooltipID = nil
                    return
                }
                // Once visible, follow the cursor without hiding; only the
                // first appearance waits for the shared delay.
                if tooltipID != nil {
                    tooltipID = newValue
                    return
                }
                tooltipTask = Task { @MainActor in
                    try? await Task.sleep(
                        for: .milliseconds(KBPreferences.helpDelayMilliseconds))
                    guard !Task.isCancelled else { return }
                    tooltipID = newValue
                }
            }
            // A single click selects (or clears); a double click navigates.
            // Both recognizers report `location` in this view's local coordinate
            // space, the same one used by `makeLayout`, hover and the hit-test
            // helpers below. They run simultaneously so the count-2 recognizer
            // is never blocked by the count-1 one.
            .gesture(
                SpatialTapGesture(count: 2).onEnded { value in
                    handleDoubleTap(at: value.location, layout: layout)
                }
            )
            .simultaneousGesture(
                SpatialTapGesture(count: 1).onEnded { value in
                    handleSingleTap(at: value.location, layout: layout)
                }
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(focus.name), \(KBFormat.bytes(focus.allocatedBytes, units: byteUnitSystem))")
        .accessibilityValue("\(focus.children.count) items")
        .accessibilityAction(named: "Go up one level") {
            onCenterTap()
        }
        .animation(.snappy(duration: 0.25), value: focus.id)
        .onDisappear {
            tooltipTask?.cancel()
        }
    }

    // MARK: - Layout

    private struct Sector: Identifiable {
        let id: String
        let node: KBDiskNode?
        let depth: Int
        let startAngle: Double
        let endAngle: Double
        let innerRadius: CGFloat
        let outerRadius: CGFloat
        let color: Color
        let label: String
        let size: UInt64
    }

    private struct Layout {
        let sectors: [Sector]
        let center: CGPoint
        let centerRadius: CGFloat
        let maxRadius: CGFloat
        let canvasRadius: CGFloat
        let canvasSize: CGSize
    }

    private func makeLayout(in size: CGSize) -> Layout {
        let side = min(size.width, size.height)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let canvasRadius = max(0, side / 2)
        let maxRadius = max(0, canvasRadius - 14)
        let centerRadius = max(40, min(78, side * 0.11))
        let ringWidth = max(0, (maxRadius - centerRadius) / CGFloat(maxDepth))

        var sectors: [Sector] = []
        let start = -Double.pi / 2
        let end = 3 * Double.pi / 2
        let isRootVolume = focus.id == root.id && (volumeCapacity ?? 0) > 0
        let excludedBytes = excludedDirectBytes(of: focus)
        let baseTotal = isRootVolume
            ? max(focus.allocatedBytes, volumeCapacity ?? 0)
            : max(focus.allocatedBytes, 1)
        let total = max(baseTotal > excludedBytes ? baseTotal - excludedBytes : 1, 1)

        let visible = focus.children
            .filter { (showHidden || !$0.isHidden) && !isExcluded($0.path) }
            .sorted { $0.allocatedBytes > $1.allocatedBytes }
        // Recalculate the color scale from what is visible right now: the
        // largest direct child of the focused folder bounds every displayed
        // ring, so tones adapt as the user drills in or up.
        let referenceSize = max(visible.first?.allocatedBytes
                                ?? focus.allocatedBytes, 1)

        var angle = start
        for (index, child) in visible.enumerated() {
            let span = (end - start) * Double(child.allocatedBytes) / Double(total)
            guard span > 0 else { continue }
            let sector = Sector(
                id: "\(child.path)|0",
                node: child,
                depth: 0,
                startAngle: angle,
                endAngle: angle + span,
                innerRadius: centerRadius,
                outerRadius: centerRadius + ringWidth,
                color: color(size: child.allocatedBytes,
                             referenceSize: referenceSize),
                label: child.name,
                size: child.allocatedBytes
            )
            sectors.append(sector)

            if shouldDescend(into: child), span >= 0.004 {
                appendChildren(
                    of: child,
                    depth: 1,
                    start: angle,
                    end: angle + span,
                    centerRadius: centerRadius,
                    ringWidth: ringWidth,
                    referenceSize: referenceSize,
                    sectors: &sectors
                )
            }
            angle += span
        }

        if !showHidden {
            let hidden = focus.children.filter { $0.isHidden && !isExcluded($0.path) }
            let hiddenSize = hidden.reduce(UInt64(0)) { $0 &+ $1.allocatedBytes }
            if hiddenSize > 0 {
                let span = (end - start) * Double(hiddenSize) / Double(total)
                sectors.append(Sector(
                    id: "\(focus.path)|hidden",
                    node: nil,
                    depth: 0,
                    startAngle: angle,
                    endAngle: angle + span,
                    innerRadius: centerRadius,
                    outerRadius: centerRadius + ringWidth,
                    color: .gray.opacity(0.35),
                    label: "Hidden",
                    size: hiddenSize
                ))
                angle += span
            }
        }

        let visibleSize = visible.reduce(UInt64(0)) { $0 &+ $1.allocatedBytes }
        let hiddenSize = showHidden ? 0 : focus.children
            .filter { $0.isHidden && !isExcluded($0.path) }
            .reduce(UInt64(0)) { $0 &+ $1.allocatedBytes }
        let accounted = visibleSize &+ hiddenSize
        let residual = total > accounted ? total - accounted : 0

        // A `largestFiles` row is not a tree node and its bytes live inside the
        // residual ("Other"/"Not scanned"). Draw it as its own wedge only when
        // its direct parent is the focus and carve that size out of the
        // residual, so the ring still spans exactly [-pi/2, 3pi/2).
        var injectedFileSize: UInt64 = 0
        if let selectedFile,
           !isExcluded(selectedFile.path),
           (selectedFile.path as NSString).deletingLastPathComponent == focus.path {
            let candidate = min(selectedFile.allocatedBytes, residual)
            let span = (end - start) * Double(candidate) / Double(total)
            if candidate > 0, span > 0 {
                sectors.append(Sector(
                    id: "\(selectedFile.path)|file",
                    node: KBDiskNode(displayFile: selectedFile),
                    depth: 0,
                    startAngle: angle,
                    endAngle: min(angle + span, end),
                    innerRadius: centerRadius,
                    outerRadius: centerRadius + ringWidth,
                    color: .accentColor,
                    label: selectedFile.name,
                    size: selectedFile.allocatedBytes
                ))
                angle = min(angle + span, end)
                injectedFileSize = candidate
            }
        }

        let residualSize = residual - injectedFileSize
        if residualSize > 0 && (focus.allocatedBytes > 0 || isRootVolume) {
            let span = (end - start) * Double(residualSize) / Double(total)
            sectors.append(Sector(
                id: "\(focus.path)|residual",
                node: nil,
                depth: 0,
                startAngle: angle,
                endAngle: min(angle + span, end),
                innerRadius: centerRadius,
                outerRadius: centerRadius + ringWidth,
                color: .gray.opacity(0.22),
                label: isRootVolume
                    ? String(localized: "Free / not attributed",
                             comment: "Disk analyzer map residual")
                    : (focus.truncated
                        ? String(localized: "Not expanded",
                                 comment: "Disk analyzer map residual")
                        : String(localized: "Other",
                                 comment: "Disk analyzer map residual")),
                size: residualSize
            ))
        }

        return Layout(sectors: sectors, center: center,
                      centerRadius: centerRadius, maxRadius: maxRadius,
                      canvasRadius: canvasRadius, canvasSize: size)
    }

    private func isExcluded(_ path: String) -> Bool {
        guard !excludedPaths.isEmpty else { return false }
        if excludedPaths.contains(path) { return true }
        return excludedPaths.contains { path.hasPrefix($0 + "/") }
    }

    private func excludedDirectBytes(of node: KBDiskNode) -> UInt64 {
        guard !excludedPaths.isEmpty else { return 0 }
        return node.children
            .filter { isExcluded($0.path) }
            .reduce(UInt64(0)) { $0 &+ $1.allocatedBytes }
    }

    private func appendChildren(of node: KBDiskNode,
                                depth: Int,
                                start: Double,
                                end: Double,
                                centerRadius: CGFloat,
                                ringWidth: CGFloat,
                                referenceSize: UInt64,
                                sectors: inout [Sector]) {
        guard depth < maxDepth else { return }
        let excludedBytes = excludedDirectBytes(of: node)
        let total = max(node.allocatedBytes > excludedBytes
                        ? node.allocatedBytes - excludedBytes : 1, 1)
        let visible = node.children
            .filter { (showHidden || !$0.isHidden) && !isExcluded($0.path) }
            .sorted { $0.allocatedBytes > $1.allocatedBytes }
        guard !visible.isEmpty else { return }

        let inner = centerRadius + CGFloat(depth) * ringWidth
        let outer = inner + ringWidth
        var angle = start

        for child in visible {
            let span = (end - start) * Double(child.allocatedBytes) / Double(total)
            guard span > 0 else { continue }
            sectors.append(Sector(
                id: "\(child.path)|\(depth)",
                node: child,
                depth: depth,
                startAngle: angle,
                endAngle: angle + span,
                innerRadius: inner,
                outerRadius: outer,
                color: color(size: child.allocatedBytes,
                             referenceSize: referenceSize),
                label: child.name,
                size: child.allocatedBytes
            ))
            if shouldDescend(into: child), depth + 1 < maxDepth, span >= 0.004 {
                appendChildren(
                    of: child,
                    depth: depth + 1,
                    start: angle,
                    end: angle + span,
                    centerRadius: centerRadius,
                    ringWidth: ringWidth,
                    referenceSize: referenceSize,
                    sectors: &sectors
                )
            }
            angle += span
        }

        if !showHidden {
            let hidden = node.children.filter { $0.isHidden && !isExcluded($0.path) }
            let hiddenSize = hidden.reduce(UInt64(0)) { $0 &+ $1.allocatedBytes }
            if hiddenSize > 0 {
                let span = (end - start) * Double(hiddenSize) / Double(total)
                sectors.append(Sector(
                    id: "\(node.path)|hidden|\(depth)",
                    node: nil,
                    depth: depth,
                    startAngle: angle,
                    endAngle: angle + span,
                    innerRadius: inner,
                    outerRadius: outer,
                    color: .gray.opacity(0.30),
                    label: "Hidden",
                    size: hiddenSize
                ))
                angle += span
            }
        }
    }

    private func shouldDescend(into node: KBDiskNode) -> Bool {
        node.isDirectory
            && !node.isAggregate
            && !node.isMountPoint
            && (showPackageContents || !node.isPackage)
    }

    /// Single blue-gray ash hue; at the same ring level the larger a sector
    /// is relative to its largest sibling, the more saturated it becomes.
    /// Blue-gray ash whose tone depends only on the sector's size relative
    /// to the whole scan: bigger folders are darker, whatever their ring.
    private func color(size: UInt64, referenceSize: UInt64) -> Color {
        let share = referenceSize > 0
            ? min(1, Double(size) / Double(referenceSize))
            : 0
        let weight = sqrt(share)
        let saturation = 0.10 + 0.35 * weight
        let brightness = 0.90 - 0.58 * weight
        return Color(hue: KBTheme.diskMapHue,
                     saturation: saturation,
                     brightness: brightness)
    }

    // MARK: - Drawing

    private func draw(layout: Layout, context: inout GraphicsContext) {
        let selected = selectedSector(in: layout)

        // Draw the selected sector last: its outward growth overlaps the child
        // rings, so it must sit on top of them (and of their labels).
        for sector in layout.sectors {
            if let selected, sector.id == selected.id { continue }
            drawSector(sector, layout: layout, context: &context,
                       highlighted: false, outerGrowth: 0)
        }
        if let selected {
            drawSector(selected, layout: layout, context: &context,
                       highlighted: true,
                       outerGrowth: growth(for: selected, layout: layout))
        }

        let centerRect = CGRect(
            x: layout.center.x - layout.centerRadius,
            y: layout.center.y - layout.centerRadius,
            width: layout.centerRadius * 2,
            height: layout.centerRadius * 2
        )
        let centerPath = Path(ellipseIn: centerRect)
        context.fill(centerPath, with: .color(Color(nsColor: .controlBackgroundColor)))
        context.stroke(centerPath, with: .color(Color.secondary.opacity(0.35)),
                       lineWidth: 1)
    }

    private func drawSector(_ sector: Sector, layout: Layout,
                            context: inout GraphicsContext,
                            highlighted: Bool, outerGrowth: CGFloat) {
        let outerRadius = sector.outerRadius + outerGrowth
        var path = Path()
        path.addArc(center: layout.center,
                    radius: outerRadius,
                    startAngle: .radians(sector.startAngle),
                    endAngle: .radians(sector.endAngle),
                    clockwise: false)
        path.addArc(center: layout.center,
                    radius: sector.innerRadius,
                    startAngle: .radians(sector.endAngle),
                    endAngle: .radians(sector.startAngle),
                    clockwise: true)
        path.closeSubpath()

        let hovered = hoveredID == sector.id
        context.fill(path,
                     with: .color(sector.color.opacity((hovered || highlighted) ? 1 : 0.92)))
        context.stroke(path, with: .color(.black.opacity(0.10)), lineWidth: 0.5)
        if highlighted {
            // Dark halo + bright inner ring, so the persistent selection reads
            // over every palette colour in light and dark appearance.
            context.stroke(path, with: .color(.black.opacity(0.55)), lineWidth: 4)
            context.stroke(path, with: .color(.white.opacity(0.95)), lineWidth: 2)
        } else if hovered {
            context.stroke(path, with: .color(.white.opacity(0.85)), lineWidth: 1.5)
        }

        let span = sector.endAngle - sector.startAngle
        if span >= minimumLabelAngle,
           outerRadius - sector.innerRadius >= 20 {
            let middle = (sector.startAngle + sector.endAngle) / 2
            let radius = (sector.innerRadius + outerRadius) / 2
            let point = CGPoint(
                x: layout.center.x + cos(middle) * radius,
                y: layout.center.y + sin(middle) * radius
            )
            let nameText = context.resolve(
                Text(sector.label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.white)
            )
            let sizeText = context.resolve(
                Text(KBFormat.bytes(sector.size, units: byteUnitSystem))
                    .font(.system(size: 9, weight: .regular))
                    .foregroundColor(.white.opacity(0.82))
            )
            context.draw(nameText,
                         at: CGPoint(x: point.x, y: point.y - 5.5),
                         anchor: .center)
            context.draw(sizeText,
                         at: CGPoint(x: point.x, y: point.y + 5.5),
                         anchor: .center)
        }
    }

    /// Outward growth of the selected sector: ~10 pt, never closer than 3 pt
    /// to the Canvas edge (the halo already adds 2 pt).
    private func growth(for sector: Sector, layout: Layout) -> CGFloat {
        min(10, max(0, layout.canvasRadius - sector.outerRadius - 3))
    }

    private func selectedSector(in layout: Layout) -> Sector? {
        guard let selectedPath else { return nil }
        return layout.sectors.first { $0.node?.path == selectedPath }
    }

    private func centerLabel(centerRadius: CGFloat) -> some View {
        VStack(spacing: 1) {
            Text(focus.name)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .multilineTextAlignment(.center)
            Text(KBFormat.bytes(focus.allocatedBytes, units: byteUnitSystem))
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.9)
                .monospacedDigit()
            if let capacity = volumeCapacity,
               capacity > 0,
               focus.id == root.id {
                Text(KBFormat.percent(Double(focus.allocatedBytes) / Double(capacity)))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
                    .monospacedDigit()
            }
        }
        .frame(width: centerRadius * 1.7, height: centerRadius * 1.7)
    }

    /// Places the floating tooltip next to the mouse pointer. It may sit over
    /// the hovered sector, but never over the sector's own label text.
    private func tooltipPosition(for sector: Sector,
                                 in layout: Layout,
                                 tooltipSize: CGSize,
                                 cursor: CGPoint) -> CGPoint {
        let center = layout.center
        let size = layout.canvasSize
        let margin: CGFloat = 4
        let halfW = tooltipSize.width / 2
        let halfH = tooltipSize.height / 2
        guard halfW > 0, halfH > 0 else { return center }

        func fits(_ point: CGPoint) -> Bool {
            point.x >= halfW + margin && point.x <= size.width - halfW - margin
                && point.y >= halfH + margin && point.y <= size.height - halfH - margin
        }
        func clamped(_ point: CGPoint) -> CGPoint {
            CGPoint(
                x: min(max(point.x, halfW + margin),
                       max(halfW + margin, size.width - halfW - margin)),
                y: min(max(point.y, halfH + margin),
                       max(halfH + margin, size.height - halfH - margin))
            )
        }
        func tooltipRect(_ point: CGPoint) -> CGRect {
            CGRect(x: point.x - halfW, y: point.y - halfH,
                   width: tooltipSize.width, height: tooltipSize.height)
        }

        let labelRect = sectorLabelRect(sector, in: layout)

        func overlapArea(_ point: CGPoint) -> CGFloat {
            guard let labelRect else { return 0 }
            let intersection = tooltipRect(point).intersection(labelRect)
            return intersection.isNull ? 0 : intersection.width * intersection.height
        }
        func rightCandidate(gap: CGFloat) -> CGPoint {
            CGPoint(x: cursor.x + gap + halfW, y: cursor.y)
        }
        func otherCandidates(gap: CGFloat) -> [CGPoint] {
            [
                CGPoint(x: cursor.x, y: cursor.y + gap + halfH),
                CGPoint(x: cursor.x - gap - halfW, y: cursor.y),
                CGPoint(x: cursor.x, y: cursor.y - gap - halfH),
                CGPoint(x: cursor.x + gap + halfW, y: cursor.y + gap + halfH),
                CGPoint(x: cursor.x - gap - halfW, y: cursor.y + gap + halfH),
                CGPoint(x: cursor.x + gap + halfW, y: cursor.y - gap - halfH),
                CGPoint(x: cursor.x - gap - halfW, y: cursor.y - gap - halfH),
            ]
        }
        let gaps: [CGFloat] = [12, 24, 40]
        // Prefer the right side of the pointer at any distance before trying
        // the other directions.
        let ordered = gaps.map(rightCandidate)
            + gaps.flatMap { otherCandidates(gap: $0) }

        for candidate in ordered where fits(candidate) && overlapArea(candidate) == 0 {
            return candidate
        }

        // Last resort: the closest fitting position with the least overlap.
        let fitting = ordered.filter(fits)
        if let best = fitting.min(by: { overlapArea($0) < overlapArea($1) }) {
            return best
        }
        return clamped(CGPoint(x: cursor.x + 12 + halfW, y: cursor.y))
    }

    /// Bounding box of the two-line label drawn inside a sector, or nil when
    /// the sector is too small to show one.
    private func sectorLabelRect(_ sector: Sector, in layout: Layout) -> CGRect? {
        let span = sector.endAngle - sector.startAngle
        guard span >= minimumLabelAngle,
              sector.outerRadius - sector.innerRadius >= 20 else { return nil }
        let middle = (sector.startAngle + sector.endAngle) / 2
        let radius = (sector.innerRadius + sector.outerRadius) / 2
        let point = CGPoint(
            x: layout.center.x + cos(middle) * radius,
            y: layout.center.y + sin(middle) * radius
        )
        let nameSize = (sector.label as NSString).size(
            withAttributes: [.font: NSFont.systemFont(ofSize: 10, weight: .medium)])
        let valueSize = (KBFormat.bytes(sector.size, units: byteUnitSystem) as NSString).size(
            withAttributes: [.font: NSFont.systemFont(ofSize: 9)])
        let width = max(nameSize.width, valueSize.width) + 6
        let height = nameSize.height + valueSize.height + 4
        return CGRect(x: point.x - width / 2, y: point.y - height / 2,
                      width: width, height: height)
    }

    private func tooltip(_ sector: Sector) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(sector.label)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
            Text(KBFormat.bytes(sector.size, units: byteUnitSystem))
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.regularMaterial)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(.quaternary.opacity(0.6), lineWidth: 1)
        }
        .frame(maxWidth: 200, alignment: .leading)
        .allowsHitTesting(false)
    }

    private func contextNode(in layout: Layout) -> KBDiskNode? {
        if isInsideCenter(hoverLocation, layout: layout) {
            return focus
        }
        if let hoveredID,
           let sector = layout.sectors.first(where: { $0.id == hoveredID }),
           let node = sector.node, !node.isAggregate {
            return node
        }
        if let selectedPath,
           let sector = layout.sectors.first(where: { $0.node?.path == selectedPath }),
           let node = sector.node, !node.isAggregate {
            return node
        }
        return nil
    }

    private func showInFinder(_ node: KBDiskNode) {
        let url = URL(fileURLWithPath: node.path)
        if node.isDirectory {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    // MARK: - Hit testing

    private func handleSingleTap(at location: CGPoint, layout: Layout) {
        // Center, empty space and synthetic sectors (Hidden/Other/Not scanned)
        // carry no node, so they clear the shared selection.
        guard !isInsideCenter(location, layout: layout),
              let sector = sector(at: location, layout: layout),
              let node = sector.node else {
            onPick(nil)
            return
        }
        onPick(node)
    }

    private func handleDoubleTap(at location: CGPoint, layout: Layout) {
        if isInsideCenter(location, layout: layout) {
            onCenterTap()
            return
        }
        guard let sector = sector(at: location, layout: layout),
              let node = sector.node,
              node.isDirectory,
              !node.isAggregate,
              !(node.isPackage && !showPackageContents) else { return }
        onSelect(node)
    }

    private func isInsideCenter(_ point: CGPoint, layout: Layout) -> Bool {
        let dx = point.x - layout.center.x
        let dy = point.y - layout.center.y
        return dx * dx + dy * dy < layout.centerRadius * layout.centerRadius
    }

    private func sector(at location: CGPoint, layout: Layout) -> Sector? {
        let dx = location.x - layout.center.x
        let dy = location.y - layout.center.y
        let distance = sqrt(dx * dx + dy * dy)
        guard distance >= layout.centerRadius else { return nil }

        var angle = atan2(dy, dx)
        if angle < -Double.pi / 2 {
            angle += 2 * Double.pi
        }

        // The selected sector grows outward; test it first with the expanded
        // radius so its grown band stays clickable and hoverable.
        if let selected = selectedSector(in: layout),
           distance >= selected.innerRadius,
           distance <= selected.outerRadius + growth(for: selected, layout: layout),
           angle >= selected.startAngle,
           angle < selected.endAngle {
            return selected
        }

        guard distance <= layout.maxRadius else { return nil }
        return layout.sectors.first { sector in
            distance >= sector.innerRadius
                && distance <= sector.outerRadius
                && angle >= sector.startAngle
                && angle < sector.endAngle
        }
    }
}
