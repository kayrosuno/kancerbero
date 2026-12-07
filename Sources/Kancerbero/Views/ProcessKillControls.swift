import KancerberoCore
import SwiftUI

struct ProcessKillConfirmation: Equatable {
    let process: KBProcessInfo
    let requiresAdministrator: Bool
}

/// One alert per triggering view. The tables and the Process Inspector each own
/// their confirmation state, so a kill started in one window never presents a
/// second alert in another.
private struct ProcessKillConfirmationModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var confirmation: ProcessKillConfirmation?
    @State private var errorMessage: String?

    func body(content: Content) -> some View {
        content
            .alert(confirmation.map { "Kill \(displayName($0.process))?" } ?? "",
                   isPresented: Binding(
                       get: { confirmation != nil },
                       set: { if !$0 { confirmation = nil } }
                   ),
                   presenting: confirmation) { item in
                Button("Cancel", role: .cancel) {
                    confirmation = nil
                }
                Button("Terminate") {
                    perform(item, signal: .terminate)
                }
                Button("Force Kill", role: .destructive) {
                    perform(item, signal: .forceKill)
                }
            } message: { item in
                Text(message(for: item))
            }
            .background {
                Color.clear.alert(
                    "Kill failed",
                    isPresented: Binding(
                        get: { errorMessage != nil },
                        set: { if !$0 { errorMessage = nil } }
                    )) {
                    Button("OK", role: .cancel) { errorMessage = nil }
                } message: {
                    Text(errorMessage ?? "")
                }
            }
    }

    private func perform(_ item: ProcessKillConfirmation,
                         signal: KBProcessSignal) {
        confirmation = nil
        Task { @MainActor in
            let result = await model.signalProcess(item.process, signal: signal)
            if !result.ok && result.code != KBProcessSignalCode.canceled {
                errorMessage = result.message
                    ?? String(localized: "The process could not be signaled.", comment: "Process kill error")
            }
        }
    }

    private func message(for item: ProcessKillConfirmation) -> String {
        let process = item.process
        var text = String(
            localized: "PID \(process.pid) · \(model.userName(for: process.uid))\n\nTerminate sends SIGTERM and lets the process quit. Force Kill sends SIGKILL immediately and may lose unsaved work.",
            comment: "Process kill confirmation")
        if item.requiresAdministrator {
            text += "\n\n" + String(
                localized: "Killing another user's or a root process requires administrator authorization; macOS will ask for a password.",
                comment: "Process kill confirmation")
        }
        if process.state == .stopped {
            text += "\n\n" + String(
                localized: "The process is stopped; SIGTERM may remain pending until it resumes.",
                comment: "Process kill confirmation")
        }
        return text
    }

    private func displayName(_ process: KBProcessInfo) -> String {
        process.name.isEmpty
            ? String(localized: "Process \(process.pid)", comment: "Fallback process name")
            : process.name
    }
}

extension View {
    func processKillConfirmation(
        _ confirmation: Binding<ProcessKillConfirmation?>
    ) -> some View {
        modifier(ProcessKillConfirmationModifier(confirmation: confirmation))
    }
}

@MainActor @ViewBuilder
func processKillMenuButton(
    process: KBProcessInfo?,
    model: AppModel,
    confirmation: Binding<ProcessKillConfirmation?>
) -> some View {
    let availability = process.map { model.killAvailability(for: $0) }
        ?? ProcessKillAvailability(status: .disabled,
                                   reason: String(localized: "Process identity is unavailable.", comment: "Process kill availability"))
    Button("Kill Process…", role: .destructive) {
        guard let process else { return }
        confirmation.wrappedValue = ProcessKillConfirmation(
            process: process,
            requiresAdministrator: availability.status == .needsAdministrator)
    }
    .disabled(!availability.isEnabled)
    .help(availability.reason
          ?? String(localized: "Terminate or force kill this process", comment: "Process kill help"))
}
