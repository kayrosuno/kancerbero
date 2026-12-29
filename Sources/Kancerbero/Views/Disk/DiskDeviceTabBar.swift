import SwiftUI
import KancerberoCore

/// One pill per physical disk. `PillTabBar` needs a static `CaseIterable`
/// item type, so the runtime list of disks gets its own compact bar with the
/// same capsule styling.
struct DiskDeviceTabBar: View {
    let disks: [KBDiskItem]
    @Binding var selection: String?
    var selectionAnimation: Animation? = .snappy(duration: 0.28)

    @Environment(\.byteUnitSystem) private var byteUnitSystem
    @Namespace private var namespace

    private var tint: Color { DiskPalette.tint(for: .physicalDisk) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                row
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: selection) { _, identifier in
                guard let identifier else { return }
                withAnimation(selectionAnimation) {
                    proxy.scrollTo(identifier, anchor: .center)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Physical disks")
    }

    private var row: some View {
        HStack(spacing: 4) {
            ForEach(Array(disks.enumerated()), id: \.element.id) { index, disk in
                tab(for: disk, number: index + 1)
                    .id(disk.deviceIdentifier)
            }
        }
        .padding(4)
        .background { Capsule().fill(.quaternary.opacity(0.4)) }
        .overlay { Capsule().strokeBorder(.quaternary.opacity(0.55), lineWidth: 1) }
        .animation(selectionAnimation, value: selection)
    }

    private func tab(for disk: KBDiskItem, number: Int) -> some View {
        let isSelected = selection == disk.deviceIdentifier
        let capacity = KBFormat.bytes(disk.sizeBytes, units: byteUnitSystem)
        let connection = disk.volumesConnectionLabel
        let summary = "\(disk.deviceIdentifier) · \(connection) · \(disk.volumesMediaLabel) · \(capacity)"
        // The tab truncates the media name; the hover popover shows it whole.
        let popover = "\(disk.name)\n\(summary)"

        return Button {
            selection = disk.deviceIdentifier
        } label: {
            HStack(spacing: 6) {
                Text("\(number)")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .frame(width: 17, height: 17)
                    .background {
                        Circle()
                            .fill(isSelected
                                  ? Color.white.opacity(0.22)
                                  : Color.primary.opacity(0.08))
                    }
                    .overlay {
                        Circle()
                            .strokeBorder(isSelected
                                          ? Color.white.opacity(0.45)
                                          : Color.primary.opacity(0.16),
                                          lineWidth: 0.75)
                    }
                Image(systemName: disk.isRemovable == true
                      ? "externaldrive" : "internaldrive")
                    .font(.system(size: 10, weight: .semibold))
                Text(disk.deviceIdentifier)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                if !disk.name.isEmpty, disk.name != disk.deviceIdentifier {
                    Text(disk.name)
                        .font(.system(size: 10.5, weight: .medium))
                        .fixedSize(horizontal: true, vertical: false)
                }
                Text(connection)
                    .font(.system(size: 9.5, weight: .medium))
                    .opacity(0.8)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .foregroundStyle(isSelected ? Color.white : Color.secondary)
            .background {
                if isSelected {
                    Capsule()
                        .fill(KBTheme.gradient(tint))
                        .matchedGeometryEffect(id: "diskTabPill", in: namespace)
                        .shadow(color: tint.opacity(0.35), radius: 4, y: 2)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .hoverHelpPopover(verbatim: popover, maxWidth: 320,
                          onActivate: { selection = disk.deviceIdentifier })
        .accessibilityLabel("Disk \(number), \(disk.name), \(summary)")
        .accessibilityHint("Shows this disk's volumes")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
