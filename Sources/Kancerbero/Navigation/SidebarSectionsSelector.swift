import SwiftUI

/// Section switcher shown in the title bar while the sidebar is collapsed.
/// On macOS 26+ each section is an individual glass button matching the
/// appearance toolbar button; older systems keep the native segmented Picker.
struct SidebarSectionsSelector: View {
    let currentSection: AppSection
    let onSelect: (AppSection) -> Void

    var body: some View {
        if #available(macOS 26.0, *) {
            HStack(spacing: 4) {
                ForEach(AppSection.allCases) { section in
                    glassButton(section)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Section")
            .help("Switch section")
        } else {
            legacyPicker
        }
    }

    @available(macOS 26.0, *)
    @ViewBuilder
    private func glassButton(_ section: AppSection) -> some View {
        let selected = section == currentSection
        if selected {
            iconButton(section, selected: true)
                .buttonStyle(.glassProminent)
                .tint(section.tint)
        } else {
            iconButton(section, selected: false)
                .buttonStyle(.glass)
        }
    }

    private func iconButton(_ section: AppSection, selected: Bool) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) {
                onSelect(section)
            }
        } label: {
            Image(systemName: section.systemImage)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(section.title)
        .accessibilityValue(selected ? "Selected" : "Not selected")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(section.title)
    }

    private var legacyPicker: some View {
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
