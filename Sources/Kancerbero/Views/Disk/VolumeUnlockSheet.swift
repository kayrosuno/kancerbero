import SwiftUI
import KancerberoCore

/// Password prompt for an encrypted, locked APFS volume. Mirrors Disk
/// Utility: one secure field, an opt-in "remember in keychain" checkbox and
/// inline errors, so a wrong password does not dismiss the sheet.
struct VolumeUnlockSheet: View {
    @Environment(DiskModel.self) private var disk
    let request: VolumeUnlockRequest

    @State private var passphrase = ""
    @State private var remember: Bool
    @FocusState private var passwordFocused: Bool

    private var hadStoredPassphrase: Bool {
        disk.unlockRequest?.hadStoredPassphrase ?? false
    }

    private var isUnlocking: Bool { disk.isUnlocking }

    init(request: VolumeUnlockRequest) {
        self.request = request
        _remember = State(initialValue: request.hadStoredPassphrase)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 26))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Unlock “\(request.name)”")
                        .font(.headline)
                    Text("\(request.deviceIdentifier) · Encrypted APFS volume")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SecureField("Password", text: $passphrase)
                    .textFieldStyle(.roundedBorder)
                    .focused($passwordFocused)
                    .onSubmit(submit)
                    .disabled(isUnlocking)
                Text("Enter the password to unlock and mount this volume.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Toggle("Remember this password in my keychain", isOn: $remember)
                .disabled(isUnlocking || request.account == nil)

            if let error = disk.unlockError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            HStack(spacing: 12) {
                if hadStoredPassphrase {
                    Button("Forget saved password") {
                        disk.forgetSavedPassphrase()
                    }
                    .buttonStyle(.link)
                    .disabled(isUnlocking)
                }
                if isUnlocking {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                Button("Cancel") {
                    disk.cancelUnlock()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isUnlocking)
                Button("Unlock", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(passphrase.isEmpty || isUnlocking)
            }
        }
        .padding(20)
        .frame(width: 440)
        .interactiveDismissDisabled(isUnlocking)
        .onAppear { passwordFocused = true }
    }

    private func submit() {
        guard !passphrase.isEmpty, !isUnlocking else { return }
        let value = passphrase
        Task { await disk.submitUnlock(value, remember: remember) }
    }
}
