import AppKit
import Foundation
import SwiftUI

/// Interface language chosen in Settings → General. `system` delegates to
/// macOS; the explicit choices override the app's AppleLanguages at launch.
enum KBAppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case english = "en"
    case spanish = "es"

    var id: String { rawValue }

    /// nil means "follow macOS".
    var appleLanguages: [String]? {
        switch self {
        case .system: return nil
        case .english: return ["en"]
        case .spanish: return ["es"]
        }
    }

    /// Only "System" is translated; the autonyms stay in their own language.
    var title: LocalizedStringKey {
        switch self {
        case .system: return "System"
        case .english: return "English"
        case .spanish: return "Español"
        }
    }
}

enum KBAppLanguageStore {
    /// Persists the choice and prepares AppleLanguages for the next launch.
    /// The interface language cannot change in-process; the Settings card
    /// offers a relaunch button.
    static func apply(_ language: KBAppLanguage, defaults: UserDefaults = .standard) {
        defaults.set(language.rawValue, forKey: KBPreferences.appLanguageKey)
        if let languages = language.appleLanguages {
            defaults.set(languages, forKey: "AppleLanguages")
        } else {
            defaults.removeObject(forKey: "AppleLanguages")
        }
    }
}

@MainActor
enum AppRelauncher {
    static func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL,
                                           configuration: configuration) { _, _ in
            Task { @MainActor in
                NSApplication.shared.terminate(nil)
            }
        }
    }
}
