import AppKit
import Foundation
import NetworkExtension
import Observation
import Security
import SystemExtensions
import os
import KancerberoFilterContract

private let filterLog = Logger(subsystem: "uno.kayros.kancerbero.filter", category: "extension")

/// Owns the system-extension lifecycle and the `NEFilterManager` configuration.
/// The extension itself runs as root; the container app only installs,
/// approves, enables and disables it.
@MainActor
@Observable
final class FilterController: NSObject {
    /// The login item owns its own NE configuration, but it does not embed the
    /// extension and never installs or activates it.
    enum Host: Equatable {
        case app
        case loginItem
    }

    let host: Host

    enum State: Equatable {
        case unsupported
        case notInstalled
        case requiresApproval
        case activating
        case disabled
        case enabled
        case failed(String)

        var title: String {
            switch self {
            case .unsupported: return String(localized: "Unsupported build", comment: "Filter extension state")
            case .notInstalled: return String(localized: "Not installed", comment: "Filter extension state")
            case .requiresApproval: return String(localized: "Approval required", comment: "Filter extension state")
            case .activating: return String(localized: "Activating…", comment: "Filter extension state")
            case .disabled: return String(localized: "Disabled", comment: "Filter extension state")
            case .enabled: return String(localized: "Enabled", comment: "Filter extension state")
            case .failed: return String(localized: "Failed", comment: "Filter extension state")
            }
        }

        var isEnabled: Bool { self == .enabled }
    }

    private(set) var state: State = .unsupported
    private(set) var lastError: String?
    /// Raw `OSSystemExtensionError` details for the last failure, shown as
    /// technical details and included in the copied diagnostics.
    private(set) var lastErrorDetail: String?
    /// True while an activation request is in flight, including background repair.
    private(set) var isActivating = false

    var isEnabled: Bool { state.isEnabled }

    /// Mirrors the filter state published by the login item once it owns the
    /// NE configuration. The app no longer reads its own NEFilterManager.
    func applyExternal(enabled: Bool) {
        guard host == .app else { return }
        let newState: State = enabled ? .enabled : .disabled
        guard state != newState else { return }
        state = newState
        if enabled {
            lastError = nil
            lastErrorDetail = nil
        }
    }
    private let delegate = FilterExtensionDelegate()
    private var requests: [OSSystemExtensionRequest] = []
    private var activationPending = false
    private var enableAfterActivation = false
    /// Resumed when a caller awaits `ensureExtensionInstalled()`.
    private var installContinuation: CheckedContinuation<Bool, Never>?

    init(host: Host = .app) {
        self.host = host
        super.init()
        delegate.controller = self
    }

    private var extensionURL: URL {
        ExtensionEntitlements.extensionURL(bundleIdentifier: FilterXPCNames.extensionBundleIdentifier)
    }

    /// True when this process can configure the installed filter. The app must
    /// embed the extension and carry the install entitlement; the login item
    /// only needs the Network Extension entitlement because the app owns
    /// installation.
    var isSupported: Bool {
        switch host {
        case .app:
            return ExtensionEntitlements.hasSystemExtensionInstall
                && ExtensionEntitlements.supportsSystemExtension(
                    bundleIdentifier: FilterXPCNames.extensionBundleIdentifier,
                    entitlementValues: ["content-filter-provider",
                                        "content-filter-provider-systemextension"])
        case .loginItem:
            return ["content-filter-provider", "content-filter-provider-systemextension"]
                .contains(where: ExtensionEntitlements.hasNetworkExtensionValue)
        }
    }

    /// Only the app can submit system-extension activation/deactivation
    /// requests and it must embed the extension bundle.
    var canInstallExtension: Bool {
        host == .app
            && ExtensionEntitlements.hasSystemExtensionInstall
            && FileManager.default.fileExists(atPath: extensionURL.path)
    }

    /// True for Apple Development/ad-hoc builds. macOS refuses to activate a
    /// system extension from those unless developer mode is on, and on current
    /// macOS `systemextensionsctl developer on` requires SIP to be disabled.
    var isDevelopmentSigned: Bool {
        ExtensionEntitlements.isDevelopmentSigned
    }

    /// Extra explanation rendered next to a failed activation.
    var failureGuidance: String? {
        guard case .failed = state, isDevelopmentSigned else { return nil }
        return Self.developmentBuildGuidance
    }

    /// Guidance for the setup assistant: covers a pending reboot, a
    /// development-signed build and a build without the extension bundled.
    var activationGuidance: String? {
        if requiresReboot {
            return String(
                localized: "macOS staged the filter extension but it will only run after a reboot. Restart the Mac to finish activation; Kancerbero reconnects automatically.",
                comment: "Filter activation guidance")
        }
        if !isSupported {
            return String(
                localized: "This build does not embed the filter system extension. Use a signed Developer ID build installed in /Applications.",
                comment: "Filter activation guidance")
        }
        if isDevelopmentSigned {
            return Self.developmentBuildGuidance
        }
        return nil
    }

    private static let developmentBuildGuidance = String(
        localized: "This is a development-signed build (get-task-allow). With SIP enabled macOS only activates network system extensions from a Developer ID-signed, notarized app in /Applications. Build with scripts/build-release.sh, notarize with scripts/notarize.sh and install with scripts/install-app.sh. `systemextensionsctl developer on` requires SIP to be disabled.",
        comment: "Filter activation guidance for development builds")

    var diagnostics: String {
        [
            "app: \(Bundle.main.bundleURL.path)",
            "extension: \(extensionURL.path) (exists: \(FileManager.default.fileExists(atPath: extensionURL.path)))",
            "identifier: \(FilterXPCNames.extensionBundleIdentifier)",
            "state: \(state.title)",
            "supported: \(isSupported)",
            "developmentSigned: \(isDevelopmentSigned)",
            "systemExtensionEntitlement: \(ExtensionEntitlements.hasSystemExtensionInstall)",
            "lastError: \(lastError ?? "—")",
            "lastErrorDetail: \(lastErrorDetail ?? "—")",
            #"hint: log show --last 5m --predicate 'process == "sysextd"' --info --debug"#
        ].joined(separator: "\n")
    }

    func copyDiagnostics() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(diagnostics, forType: .string)
    }

    private var refreshInFlight = false

    /// Reads the manager state. With `preservingPendingApproval`, a state that
    /// is waiting for the user in System Settings (or is mid-activation) is
    /// kept instead of being degraded to `.disabled`; otherwise polling every
    /// few seconds would hide the actionable approval state.
    func refresh(preservingPendingApproval: Bool = false) async {
        guard isSupported else {
            state = .unsupported
            return
        }
        guard !refreshInFlight else { return }
        refreshInFlight = true
        defer { refreshInFlight = false }

        let previous = state
        do {
            let manager = NEFilterManager.shared()
            try await load(manager)

            if preservingPendingApproval {
                switch state {
                case .activating:
                    return
                case .requiresApproval:
                    if manager.isEnabled {
                        state = .enabled
                        lastError = nil
                        lastErrorDetail = nil
                        FilterLog.info("extension \(previous.title) -> \(state.title)")
                    }
                    return
                default:
                    break
                }
            }

            state = manager.isEnabled ? .enabled : .disabled
            lastError = nil
            lastErrorDetail = nil
        } catch {
            lastError = error.localizedDescription
            state = .failed(error.localizedDescription)
        }
        if previous != state {
            FilterLog.info("extension \(previous.title) -> \(state.title)")
        }
    }

    /// Submits the activation request. macOS may ask the user for approval in
    /// System Settings; `enable()` runs automatically once it completes.
    func installAndEnable() {
        submitActivation(enableWhenDone: true)
    }

    /// Re-submits activation without enabling the filter. Used at launch when
    /// `NEFilterManager.isEnabled` is true but the extension was never installed
    /// (orphan configuration) or was disabled in Settings.
    func ensureInstalled() {
        submitActivation(enableWhenDone: false)
    }

    /// Awaits installation/activation of the shared system extension without
    /// touching the filter configuration. Used before enabling the DNS proxy,
    /// which is independent of the content filter.
    func ensureExtensionInstalled() async -> Bool {
        guard canInstallExtension else {
            if !isSupported { state = .unsupported }
            return isSupported && state.isEnabled
        }
        // A running filter configuration proves the bundle is already active.
        if state.isEnabled { return true }
        guard installContinuation == nil else { return false }

        return await withCheckedContinuation { continuation in
            installContinuation = continuation
            submitActivation(enableWhenDone: false)
        }
    }

    private func finishInstall(_ installed: Bool) {
        let continuation = installContinuation
        installContinuation = nil
        continuation?.resume(returning: installed)
    }

    private func submitActivation(enableWhenDone: Bool) {
        guard canInstallExtension else {
            if !isSupported { state = .unsupported }
            return
        }
        // A request may already be awaiting approval. Keep it and upgrade its
        // intent instead of dropping the user's Enable action.
        if activationPending {
            enableAfterActivation = enableAfterActivation || enableWhenDone
            return
        }
        enableAfterActivation = enableWhenDone
        activationPending = true
        isActivating = true
        // Repairing an already-enabled configuration must keep `.enabled` so
        // FilterModel's reconnect loop keeps running.
        if !state.isEnabled {
            state = .activating
        }
        let request = OSSystemExtensionRequest.activationRequest(
            forExtensionWithIdentifier: FilterXPCNames.extensionBundleIdentifier,
            queue: .main
        )
        request.delegate = delegate
        requests.append(request)
        OSSystemExtensionManager.shared.submitRequest(request)
        filterLog.notice("submitted activation request, enableWhenDone=\(enableWhenDone, privacy: .public)")
        FilterLog.notice("extension activation requested enableWhenDone=\(enableWhenDone)")
    }

    func enable() async {
        guard isSupported else {
            state = .unsupported
            return
        }
        do {
            let manager = NEFilterManager.shared()
            try await load(manager)
            if manager.providerConfiguration == nil {
                let configuration = NEFilterProviderConfiguration()
                configuration.filterSockets = true
                if host == .loginItem {
                    // The agent does not embed the extension; point the
                    // configuration at the installed system extension.
                    configuration.filterDataProviderBundleIdentifier =
                        FilterXPCNames.extensionBundleIdentifier
                }
                manager.providerConfiguration = configuration
            } else if host == .loginItem,
                      manager.providerConfiguration?.filterDataProviderBundleIdentifier == nil {
                manager.providerConfiguration?.filterDataProviderBundleIdentifier =
                    FilterXPCNames.extensionBundleIdentifier
            }
            manager.localizedDescription = String(localized: "Kancerbero Network Filter", comment: "Network filter description")
            manager.grade = .firewall
            manager.isEnabled = true
            try await save(manager)
            state = .enabled
            lastError = nil
            lastErrorDetail = nil
            FilterLog.notice("filter configuration enabled")
        } catch {
            lastError = error.localizedDescription
            state = .failed(error.localizedDescription)
            FilterLog.error("filter configuration enable failed", error: error)
        }
    }

    func disable() async {
        enableAfterActivation = false
        do {
            let manager = NEFilterManager.shared()
            try await load(manager)
            manager.isEnabled = false
            try await save(manager)
            try? await remove(manager)
            state = .disabled
            lastError = nil
            lastErrorDetail = nil
            FilterLog.notice("filter configuration disabled")
        } catch {
            lastError = error.localizedDescription
            state = .failed(error.localizedDescription)
            FilterLog.error("filter configuration disable failed", error: error)
        }
    }

    /// Removes both the filter configuration and the system extension.
    func uninstall() async {
        await disable()
        guard canInstallExtension else { return }
        FilterLog.notice("extension deactivation requested")
        let request = OSSystemExtensionRequest.deactivationRequest(
            forExtensionWithIdentifier: FilterXPCNames.extensionBundleIdentifier,
            queue: .main
        )
        request.delegate = delegate
        requests.append(request)
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    // MARK: - Delegate callbacks

    fileprivate func handleNeedsApproval() {
        isActivating = false
        state = .requiresApproval
        finishInstall(false)
        filterLog.notice("system extension requires user approval")
        FilterLog.warning("extension requires user approval")
    }

    /// True when macOS staged a newer extension but will only run it after a
    /// reboot.
    private(set) var requiresReboot = false

    fileprivate func handleFinished(_ result: OSSystemExtensionRequest.Result) {
        requests.removeAll()
        activationPending = false
        isActivating = false
        switch result {
        case .completed:
            requiresReboot = false
            finishInstall(true)
            FilterLog.notice("extension activation completed")
            if enableAfterActivation {
                enableAfterActivation = false
                Task { await enable() }
            } else {
                Task { await refresh() }
            }
        case .willCompleteAfterReboot:
            enableAfterActivation = false
            requiresReboot = true
            state = .requiresApproval
            lastError = String(localized: "The filter extension will be active after the next reboot.", comment: "Filter activation message")
            FilterLog.warning("extension activation will complete after reboot")
            finishInstall(false)
        @unknown default:
            state = .failed(String(localized: "Unknown system extension result", comment: "Filter activation error"))
            finishInstall(false)
        }
    }

    fileprivate func handleFailure(_ failure: FilterFailure) {
        requests.removeAll()
        activationPending = false
        isActivating = false
        enableAfterActivation = false
        let message = failure.userMessage()
        lastError = message
        lastErrorDetail = failure.rawDescription
        state = .failed(message)
        finishInstall(false)
        filterLog.error("system extension request failed: \(failure.rawDescription, privacy: .public)")
        FilterLog.error("extension activation failed: \(failure.rawDescription)")
    }

    // MARK: - Async wrappers

    private func load(_ manager: NEFilterManager) async throws {
        try await withNetworkExtensionTimeout { completion in
            manager.loadFromPreferences(completionHandler: completion)
        }
    }

    private func save(_ manager: NEFilterManager) async throws {
        try await withNetworkExtensionTimeout { completion in
            manager.saveToPreferences(completionHandler: completion)
        }
    }

    private func remove(_ manager: NEFilterManager) async throws {
        try await withNetworkExtensionTimeout { completion in
            manager.removeFromPreferences(completionHandler: completion)
        }
    }
}

/// `OSSystemExtensionRequestDelegate` is a nonisolated Objective-C protocol;
/// keeping it in its own object avoids crossing the main actor boundary.
private final class FilterExtensionDelegate: NSObject,
                                           OSSystemExtensionRequestDelegate,
                                           @unchecked Sendable {
    weak var controller: FilterController?

    func request(_ request: OSSystemExtensionRequest,
                 actionForReplacingExtension existing: OSSystemExtensionProperties,
                 withExtension extensionProperties: OSSystemExtensionProperties)
        -> OSSystemExtensionRequest.ReplacementAction {
        .replace
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        Task { @MainActor in
            controller?.handleNeedsApproval()
        }
    }

    func request(_ request: OSSystemExtensionRequest,
                 didFinishWithResult result: OSSystemExtensionRequest.Result) {
        Task { @MainActor in
            controller?.handleFinished(result)
        }
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        let failure = FilterFailure(error)
        Task { @MainActor in
            controller?.handleFailure(failure)
        }
    }
}

/// Snapshot of an `OSSystemExtensionRequest` failure. `Error`/`NSError` are not
/// `Sendable`, so the delegate captures the fields it needs before hopping to
/// the main actor, and logs the raw values for `log show`.
private struct FilterFailure: Sendable {
    let domain: String
    let code: Int
    let systemExtensionCode: Int?
    let localizedDescription: String
    let failureReason: String?
    let underlyingDescription: String?

    init(_ error: Error) {
        let nsError = error as NSError
        domain = nsError.domain
        code = nsError.code
        systemExtensionCode = (error as? OSSystemExtensionError)?.code.rawValue
        localizedDescription = nsError.localizedDescription
        failureReason = nsError.userInfo[NSLocalizedFailureReasonErrorKey] as? String
        underlyingDescription = (nsError.userInfo[NSUnderlyingErrorKey] as? NSError)?
            .localizedDescription
    }

    var rawDescription: String {
        var parts = ["domain=\(domain)", "code=\(code)"]
        if let systemExtensionCode {
            parts.append("sysextCode=\(systemExtensionCode)")
        }
        parts.append("description=\(localizedDescription)")
        if let failureReason {
            parts.append("reason=\(failureReason)")
        }
        if let underlyingDescription {
            parts.append("underlying=\(underlyingDescription)")
        }
        return parts.joined(separator: " ")
    }

    /// Maps `OSSystemExtensionError.Code` to an actionable message. Runs
    /// nonisolated; only the resulting String crosses to the main actor.
    func userMessage() -> String {
        guard let systemExtensionCode,
              let code = OSSystemExtensionError.Code(rawValue: systemExtensionCode) else {
            return localizedDescription
        }

        let message: String
        switch code {
        case .missingEntitlement:
            message = "Kancerbero is missing the system-extension entitlement. Sign it with a Developer ID provisioning profile that grants com.apple.developer.system-extension.install."
        case .unsupportedParentBundleLocation:
            message = "macOS only activates system extensions from an application in /Applications. Move Kancerbero.app there and try again."
        case .extensionNotFound:
            message = "macOS could not realize the filter system extension. The bundle is embedded, so check that it is named <bundle identifier>.systemextension, signed with Developer ID and notarized; sysextd logs the precise reason (`log show --last 5m --predicate 'process == \"sysextd\"'`)."
        case .codeSignatureInvalid:
            message = String(localized: "The filter extension signature is invalid. Sign the app and the extension with the same Developer ID certificate and provisioning profiles.", comment: "Filter activation error")
        case .validationFailed:
            message = "macOS rejected the filter extension during validation. Check that the Developer ID profile grants content-filter-provider-systemextension, and that NEMachServiceName starts with an App Group listed in com.apple.security.application-groups."
        case .forbiddenBySystemPolicy:
            message = String(localized: "A system policy is blocking the filter extension. Developer ID builds must also be notarized.", comment: "Filter activation error")
        case .authorizationRequired:
            message = "Open System Settings → General → Login Items & Extensions → Network Extensions and turn on Kancerbero Filter, then try again."
        case .requestCanceled:
            message = String(localized: "The system-extension request was canceled. Try again.", comment: "Filter activation error")
        case .requestSuperseded:
            message = String(localized: "Another system-extension request replaced this one. Try again.", comment: "Filter activation error")
        case .extensionMissingIdentifier, .duplicateExtensionIdentifer, .unknownExtensionCategory:
            message = "The embedded filter extension is invalid: \(localizedDescription)"
        case .unknown:
            message = localizedDescription
        @unknown default:
            message = localizedDescription
        }
        return message
    }
}
