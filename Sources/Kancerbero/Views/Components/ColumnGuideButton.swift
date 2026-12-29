import SwiftUI

struct ColumnGuideEntry: Identifiable {
    let name: String
    let detail: String

    var id: String { name }
}

/// Small header button that opens a popover explaining each column and the
/// metric it measures.
struct ColumnGuideButton: View {
    let entries: [ColumnGuideEntry]
    @State private var showing = false

    var body: some View {
        Button {
            showing = true
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .help("Column guide")
        .accessibilityLabel("Column guide")
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(entries) { entry in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.name)
                                .font(.system(size: 11, weight: .semibold))
                            Text(entry.detail)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: 360)
            .frame(maxHeight: 420)
        }
    }
}
