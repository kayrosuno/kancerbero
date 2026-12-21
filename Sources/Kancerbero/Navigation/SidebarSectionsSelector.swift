import SwiftUI

/// Individual section button matching the appearance toolbar button: icon
/// only, no background box, and the standard toolbar height.
struct SidebarSectionButton: View {
    let section: AppSection
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: section.systemImage)
                // Match the symbol size macOS gives standard toolbar buttons
                // (17-18 pt); the plain button style would otherwise inherit
                // the 13 pt body font and look smaller than its neighbours.
                .font(.system(size: 18, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? section.tint : Color.primary)
                .frame(width: 32, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(section.title)
        .accessibilityValue(selected ? "Selected" : "Not selected")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(section.title)
    }
}

/// Legacy segmented section switcher for macOS versions before Liquid Glass.
struct SidebarSectionsSelector: View {
    let currentSection: AppSection
    let onSelect: (AppSection) -> Void

    var body: some View {
        picker
            .padding(2)
            .background(.ultraThinMaterial,
                        in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08),
                                  lineWidth: 0.5)
            }
    }

    private var picker: some View {
        Picker("Section", selection: Binding(
            get: { currentSection },
            set: { onSelect($0) }
        )) {
            ForEach(AppSection.allCases) { section in
                Label(section.title, systemImage: section.systemImage)
                    .labelStyle(.iconOnly)
                    .accessibilityLabel(section.title)
                    .tag(section)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 294)
        .accessibilityLabel("Section")
        .help("Switch section")
    }
}
