import Foundation
import KancerberoFilterContract

/// UserDefaults backed by the App Group shared by the app, the login item and
/// (for the Mach service name) the system extension.
///
/// Debug/ad-hoc builds may not carry a usable app-group entitlement, so the
/// accessor falls back to the standard domain to keep local testing working.
enum AppGroupDefaults {
    static var shared: UserDefaults {
        UserDefaults(suiteName: FilterXPCNames.appGroup) ?? .standard
    }

    static var isUsingSharedSuite: Bool {
        UserDefaults(suiteName: FilterXPCNames.appGroup) != nil
    }
}
