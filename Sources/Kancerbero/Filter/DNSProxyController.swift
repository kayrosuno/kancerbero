import Foundation
import NetworkExtension
import Observation
import os
import KancerberoFilterContract

/// Owns the `NEDNSProxyManager` configuration. DNS capture is independent of
/// the content filter: the same system extension hosts both providers, but
/// this manager can be enabled while `NEFilterManager` is off (and vice versa).
@MainActor
@Observable
final class DNSProxyController {
    enum DNSProxyState: Equatable {
        case unsupported
        case notInstalled
        case requiresApproval
        case activating
        case disabled
        case enabled
        case failed(String)

        var title: String {
            switch self {
            case .unsupported: return "Unsupported"
            case .notInstalled: return "Not running"
            case .requiresApproval: return "Approval required"
            case .activating: return "Activating…"
            case .disabled: return "Off"
            case .enabled: return "Capturing"
            case .failed: return "Failed"
            }
        }

        var isCapturing: Bool { self == .enabled }
    }

    private struct ExtensionContext: Equatable {
        var supported = true
        var requiresApproval = false
        var activating = false
        var connected = false
        var providerRunning: Bool?
    }

    private(set) var state: DNSProxyState = .unsupported
    private(set) var lastError: String?
    private(set) var isBusy = false
    /// The NEDNSProxyManager configuration itself is enabled. The provider may
    /// still be starting; `state` distinguishes both cases.
    private(set) var isManagerEnabled = false

    private var context = ExtensionContext()
    private var managerError: String?
    private var observer: NSObjectProtocol?
    private let log = Logger(subsystem: "uno.kayros.kancerbero.filter", category: "dns-controller")

    init() {
        context.supported = isSupported
        state = context.supported ? .disabled : .unsupported
    }

    /// True when this build embeds the extension and carries the DNS proxy
    /// entitlement (bare or Developer ID variant).
    var isSupported: Bool {
        ExtensionEntitlements.supportsSystemExtension(
            bundleIdentifier: FilterXPCNames.extensionBundleIdentifier,
            entitlementValues: ["dns-proxy", "dns-proxy-systemextension"])
            && ExtensionEntitlements.hasSystemExtensionInstall
    }

    var isCapturing: Bool { state == .enabled }

    // MARK: - Lifecycle

    func start() {
        context.supported = isSupported
        applyState()
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: .NEDNSProxyConfigurationDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                await self?.refresh()
            }
        }
    }

    func stop() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        observer = nil
    }

    // MARK: - Manager

    func refresh() async {
        guard isSupported else {
            context.supported = false
            applyState()
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            let manager = NEDNSProxyManager.shared()
            try await withNetworkExtensionTimeout { completion in
                manager.loadFromPreferences(completionHandler: completion)
            }
            isManagerEnabled = manager.isEnabled
            managerError = nil
            lastError = nil
            applyState()
        } catch {
            fail(error, context: "Could not read DNS capture settings")
        }
    }

    @discardableResult
    func enable() async -> Bool {
        guard isSupported else {
            context.supported = false
            applyState()
            return false
        }
        isBusy = true
        defer { isBusy = false }
        do {
            let manager = NEDNSProxyManager.shared()
            try await withNetworkExtensionTimeout { completion in
                manager.loadFromPreferences(completionHandler: completion)
            }

            let providerProtocol = manager.providerProtocol ?? NEDNSProxyProviderProtocol()
            providerProtocol.providerBundleIdentifier = FilterXPCNames.extensionBundleIdentifier
            if providerProtocol.providerConfiguration == nil {
                providerProtocol.providerConfiguration = ["version": 1]
            }
            manager.providerProtocol = providerProtocol
            manager.localizedDescription = "Kancerbero DNS Capture"
            manager.isEnabled = true
            try await withNetworkExtensionTimeout { completion in
                manager.saveToPreferences(completionHandler: completion)
            }

            isManagerEnabled = true
            managerError = nil
            lastError = nil
            applyState()
            return true
        } catch {
            fail(error, context: "Could not enable DNS capture")
            return false
        }
    }

    @discardableResult
    func disable() async -> Bool {
        isBusy = true
        defer { isBusy = false }
        do {
            let manager = NEDNSProxyManager.shared()
            try await withNetworkExtensionTimeout { completion in
                manager.loadFromPreferences(completionHandler: completion)
            }
            manager.isEnabled = false
            try await withNetworkExtensionTimeout { completion in
                manager.saveToPreferences(completionHandler: completion)
            }
            isManagerEnabled = false
            managerError = nil
            lastError = nil
            applyState()
            return true
        } catch {
            fail(error, context: "Could not disable DNS capture")
            return false
        }
    }

    /// Removes the configuration entirely. Used before uninstalling the
    /// system extension so no DNS proxy is left pointing at a missing bundle.
    func removeConfiguration() async {
        isBusy = true
        defer { isBusy = false }
        do {
            let manager = NEDNSProxyManager.shared()
            try await withNetworkExtensionTimeout { completion in
                manager.loadFromPreferences(completionHandler: completion)
            }
            manager.isEnabled = false
            try? await withNetworkExtensionTimeout { completion in
                manager.saveToPreferences(completionHandler: completion)
            }
            try await withNetworkExtensionTimeout { completion in
                manager.removeFromPreferences(completionHandler: completion)
            }
            isManagerEnabled = false
            managerError = nil
            applyState()
        } catch {
            fail(error, context: "Could not remove DNS capture settings")
        }
    }

    // MARK: - Extension state from FilterModel

    func updateExtensionContext(supported: Bool,
                                requiresApproval: Bool,
                                activating: Bool,
                                connected: Bool,
                                providerRunning: Bool?) {
        let next = ExtensionContext(supported: supported,
                                    requiresApproval: requiresApproval,
                                    activating: activating,
                                    connected: connected,
                                    providerRunning: providerRunning)
        guard next != context else { return }
        context = next
        applyState()
    }

    // MARK: - State

    private func applyState() {
        if !context.supported || !isSupported {
            state = .unsupported
            return
        }
        if let managerError {
            state = .failed(managerError)
            return
        }
        if context.activating {
            state = .activating
            return
        }
        if context.requiresApproval {
            state = .requiresApproval
            return
        }
        guard isManagerEnabled else {
            state = .disabled
            return
        }
        guard context.connected else {
            state = .notInstalled
            return
        }
        if context.providerRunning == true {
            state = .enabled
        } else {
            state = .notInstalled
        }
    }

    private func fail(_ error: Error, context message: String) {
        let nsError = error as NSError
        let detail: String
        if nsError.domain.contains("DNSProxy") {
            switch nsError.code {
            case 1: detail = "The DNS proxy configuration is invalid."
            case 2: detail = "The DNS proxy configuration is disabled."
            case 3: detail = "The DNS proxy configuration is stale; try again."
            case 4: detail = "The DNS proxy configuration cannot be removed."
            default: detail = nsError.localizedDescription
            }
        } else {
            detail = nsError.localizedDescription
        }
        let text = "\(message): \(detail)"
        lastError = text
        managerError = text
        state = .failed(text)
        log.error("DNS proxy \(message, privacy: .public): \(detail, privacy: .public)")
        KBLog.error("DNS proxy \(message): \(detail)", category: .filter)
    }
}
