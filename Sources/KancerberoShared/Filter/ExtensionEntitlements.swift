import Foundation
import Security

/// Reads the app's own entitlements and locates the embedded system
/// extension. Shared by the filter and DNS proxy controllers so both check the
/// same build the same way.
enum ExtensionEntitlements {
    static let networkExtensionKey = "com.apple.developer.networking.networkextension"

    static func value(_ name: String) -> Any? {
        guard let task = SecTaskCreateFromSelf(nil) else { return nil }
        return SecTaskCopyValueForEntitlement(task, name as CFString, nil)
    }

    static var isDevelopmentSigned: Bool {
        (value("com.apple.security.get-task-allow") as? Bool) == true
    }

    static var hasSystemExtensionInstall: Bool {
        (value("com.apple.developer.system-extension.install") as? Bool) == true
    }

    static var networkExtensionValues: [String] {
        value(networkExtensionKey) as? [String] ?? []
    }

    static func hasNetworkExtensionValue(_ candidate: String) -> Bool {
        networkExtensionValues.contains(candidate)
    }

    static func extensionURL(bundleIdentifier: String,
                             in bundleURL: URL = Bundle.main.bundleURL) -> URL {
        bundleURL
            .appendingPathComponent("Contents/Library/SystemExtensions", isDirectory: true)
            .appendingPathComponent("\(bundleIdentifier).systemextension", isDirectory: true)
    }

    /// True when this build embeds the extension and its Network Extension
    /// entitlement grants one of the given values.
    static func supportsSystemExtension(bundleIdentifier: String,
                                        entitlementValues: [String]) -> Bool {
        guard FileManager.default.fileExists(atPath: extensionURL(bundleIdentifier: bundleIdentifier).path)
        else { return false }
        return entitlementValues.contains(where: hasNetworkExtensionValue)
    }
}
