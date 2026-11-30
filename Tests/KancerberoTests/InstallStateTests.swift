import Foundation

/// Standalone model regression tests; compile alongside KBInstallState.swift.
/// See docs/verification.md for the command (no test target is required).
@main
enum InstallStateTests {
    static func main() {
        func expect(_ condition: Bool, _ message: String) {
            precondition(condition, message)
        }

        let state = KBInstallState(
            variant: "direct",
            firstLaunchAt: Date(timeIntervalSince1970: 100),
            lastLaunchAt: Date(timeIntervalSince1970: 200),
            launchCount: 3,
            lastLaunchPID: 42,
            appVersion: "1.0",
            appBuild: "10",
            macOSVersion: "15.6",
            bundlePath: "/Applications/Kancerbero.app",
            inApplications: true,
            onboarding: KBOnboardingState(
                shownAt: Date(timeIntervalSince1970: 300),
                completedAt: Date(timeIntervalSince1970: 400),
                lastStep: "finish"
            ),
            permissions: KBPermissionSnapshot(
                daemonService: "enabled",
                daemonProcessRunning: true,
                daemonConnected: true,
                daemonIsRoot: true,
                filterState: "enabled",
                filterConnected: true,
                filterRequiresReboot: false,
                dnsState: "disabled",
                fda: "granted"
            ),
            logDirectory: "/tmp/logs"
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        do {
            let data = try encoder.encode(state)
            let decoded = try decoder.decode(KBInstallState.self, from: data)
            expect(decoded == state, "KBInstallState must survive a JSON round-trip")
        } catch {
            preconditionFailure("round-trip failed: \(error)")
        }

        let legacy = Data(#"{"variant":"debug"}"#.utf8)
        do {
            let migrated = try decoder.decode(KBInstallState.self, from: legacy)
            expect(migrated.schemaVersion == KBInstallState.currentSchemaVersion,
                   "missing schemaVersion must default to the current schema")
            expect(migrated.variant == "debug", "variant must be preserved")
            expect(migrated.onboarding == .empty,
                   "missing onboarding must default to not presented")
            expect(migrated.permissions == .unknown,
                   "missing permissions must default to unknown")
            expect(migrated.appVersion == "—", "missing version must use the placeholder")
        } catch {
            preconditionFailure("legacy decode failed: \(error)")
        }

        let partial = Data(#"""
            {"schemaVersion":1,"onboarding":{"completedAt":"2026-11-26T20:00:00Z"}}
            """#.utf8)
        do {
            let decoded = try decoder.decode(KBInstallState.self, from: partial)
            expect(decoded.onboarding.completedAt != nil,
                   "present onboarding fields must decode")
            expect(decoded.onboarding.hasBeenPresented,
                   "completed onboarding counts as presented")
        } catch {
            preconditionFailure("partial decode failed: \(error)")
        }

        print("install state tests passed")
    }
}
