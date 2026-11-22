import AppKit
import SwiftUI

/// Large report sheet shown when a removal finishes with failed items. It
/// lists every failed path, lets the user select the text and copy the whole
/// report to the clipboard for review in another app.
struct TrashFailureSheet: View {
    let report: TrashFailureReport
    var onOpenFullDiskAccess: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if let guidance = report.fullDiskAccessGuidance {
                Label(guidance, systemImage: "lock.shield")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            reportBox
            footer
        }
        .padding(24)
        .frame(width: 760, height: 580)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 28))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text(report.title)
                    .font(.system(size: 20, weight: .semibold))
                Text(report.summary)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Text("The paths below are still on disk. Select any part of the "
                     + "report or copy it to share the details.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var reportBox: some View {
        ScrollView {
            Text(report.text)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .fill(.quaternary.opacity(0.25))
        }
        .overlay {
            RoundedRectangle(cornerRadius: KBTheme.smallRadius, style: .continuous)
                .strokeBorder(.quaternary.opacity(0.5), lineWidth: 1)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if report.fullDiskAccessGuidance != nil,
               let onOpenFullDiskAccess {
                Button("Open Full Disk Access") {
                    dismiss()
                    onOpenFullDiskAccess()
                }
            }
            Spacer()
            Button {
                copyReport()
            } label: {
                Label(copied ? "Copied" : "Copy Report",
                      systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .accessibilityLabel("Copy removal report to the clipboard")
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
    }

    private func copyReport() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(report.text, forType: .string)
        withAnimation(.snappy(duration: 0.15)) { copied = true }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation(.snappy(duration: 0.15)) { copied = false }
        }
    }
}
