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
                .fontWeight(selected ? .semibold : .regular)
                .foregroundStyle(selected ? section.tint : Color.primary)
                .frame(width: 26, height: 24)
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
