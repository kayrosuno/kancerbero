import SwiftUI

/// Section switcher shown in the title bar while the sidebar is collapsed.
/// Mirrors the pill chips of `PillTabBar`: the active section shows its icon
/// and title on the section tint gradient, the rest are icon-only pills inside
/// the same quaternary capsule.
struct SidebarSectionsChipBar: View {
    let currentSection: AppSection
    let onSelect: (AppSection) -> Void
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 4) {
            ForEach(AppSection.allCases) { section in
                SidebarSectionButton(section: section,
                                     selected: currentSection == section,
                                     namespace: namespace) {
                    onSelect(section)
                }
            }
        }
        .padding(4)
        .background { Capsule().fill(.quaternary.opacity(0.4)) }
        .overlay { Capsule().strokeBorder(.quaternary.opacity(0.55), lineWidth: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Section")
    }
}

/// Individual section chip styled like the `PillTabBar` pills.
struct SidebarSectionButton: View {
    let section: AppSection
    let selected: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: section.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                if selected {
                    Text(section.title)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, selected ? 13 : 9)
            .padding(.vertical, 6)
            .foregroundStyle(selected ? Color.white : Color.secondary)
            .background {
                if selected {
                    Capsule()
                        .fill(KBTheme.gradient(section.tint))
                        .matchedGeometryEffect(id: "sectionPill", in: namespace)
                        .shadow(color: section.tint.opacity(0.35), radius: 4, y: 2)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .hoverHelpPopover(verbatim: "\(section.title)\n\(section.subtitle)",
                          maxWidth: 320,
                          onActivate: action)
        .accessibilityLabel(section.title)
        .accessibilityValue(selected ? "Selected" : "Not selected")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
