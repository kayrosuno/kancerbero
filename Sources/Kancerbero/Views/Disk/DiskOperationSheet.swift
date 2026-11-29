import SwiftUI
import KancerberoCore

/// Modal dialog shared by every disk operation (Mount, Unmount, Eject). It
/// shows the running step and turns into the outcome in place, so a quick
/// operation does not flash one sheet and then a separate alert.
///
/// The dialog does not keep the item passed to `.sheet(item:)`: it reads the
/// live `DiskModel.operationDialog`, so phase changes repaint the sheet.
struct DiskOperationSheet: View {
    @Environment(DiskModel.self) private var disk

    private var isRunning: Bool {
        guard let dialog = disk.operationDialog else { return false }
        if case .running = dialog.phase { return true }
        return false
    }

    var body: some View {
        Group {
            if let dialog = disk.operationDialog {
                content(dialog)
            }
            // The model clears the dialog to close it; the sheet may evaluate
            // once more while it tears down.
        }
        .padding(20)
        .frame(width: 440)
        .interactiveDismissDisabled(isRunning)
    }

    @ViewBuilder
    private func content(_ dialog: DiskOperationDialog) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            switch dialog.phase {
            case .running(let progress):
                runningHeader(dialog, progress: progress)
            case .succeeded:
                finishedHeader(
                    title: "\(dialog.action.pastTense) \(subject(dialog))",
                    symbol: "checkmark.circle.fill",
                    tint: .green,
                    message: nil)
            case .failed(let message):
                finishedHeader(
                    title: "Couldn't \(dialog.action.verb) \(subject(dialog))",
                    symbol: "exclamationmark.triangle.fill",
                    tint: .orange,
                    message: message)
            }

            if !isRunning {
                HStack {
                    Spacer()
                    Button("Close") {
                        disk.closeOperationDialog()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private func runningHeader(_ dialog: DiskOperationDialog,
                                progress: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ProgressView()
                .controlSize(.small)
                .frame(width: 26, height: 26)
                .accessibilityLabel("Operation in progress")
            VStack(alignment: .leading, spacing: 3) {
                Text("\(dialog.action.gerund) \(subject(dialog))…")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(progress)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func finishedHeader(title: String, symbol: String, tint: Color,
                                message: String?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 26))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                if let message {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Quote the volume name; fall back to a neutral subject when a caller
    /// passed an unnamed item.
    private func subject(_ dialog: DiskOperationDialog) -> String {
        dialog.name.isEmpty ? "the disk" : "“\(dialog.name)”"
    }
}

private extension KBDiskAction {
    var gerund: String {
        switch self {
        case .mount: return "Mounting"
        case .unmount: return "Unmounting"
        case .eject: return "Ejecting"
        }
    }

    var pastTense: String {
        switch self {
        case .mount: return "Mounted"
        case .unmount: return "Unmounted"
        case .eject: return "Ejected"
        }
    }

    /// Imperative form used after "Couldn't", matching the menu label.
    var verb: String { rawValue.lowercased() }
}
