import Foundation
import SwiftUI

enum KBPreferences {
    /// Delay before help tooltips and hover/click popovers appear.
    static let helpDelayMilliseconds = 400
    /// AppKit user-default key (milliseconds) for native `.help` tooltips.
    static let initialToolTipDelayKey = "NSInitialToolTipDelay"

    static let tabAnimationsKey = "tabAnimationsEnabled"
    static let tabAnimationsDefault = true

    static let statusBarTextAnimationsKey = "statusBarTextAnimationsEnabled"
    static let statusBarTextAnimationsDefault = false

    static let startupIntervalKey = "startupSamplingInterval"
    /// The Mac App Store edition has no root daemon to delegate collection to,
    /// so the app itself does all the per-process work. It starts at a calmer
    /// cadence and the toolbar selector can still change it per session.
    static var startupIntervalDefault: TimeInterval {
#if APP_STORE
        return 5.0
#else
        return 2.0
#endif
    }

    /// Cadence used while the dashboard is hidden or has no visible window and
    /// no live Dock icon is configured. Keeps the app from sampling at full
    /// rate forever in the background.
    static let backgroundInterval: TimeInterval = 10.0

    /// Shared with `RootView` (`@AppStorage("selectedSection")`). The model
    /// reads it to collect only what the visible section displays.
    static let selectedSectionKey = "selectedSection"

    static let dockIconStyleKey = "dockIconStyle"
    static let dockIconStyleDefault = DockIconStyle.applicationIcon.rawValue

    static let menuBarIconKey = "showMenuBarIcon"
    static let menuBarIconDefault = true

    static let diskUnitSystemKey = "diskByteUnitSystem"
    static let diskUnitSystemDefault = KBByteUnitSystem.decimal.rawValue

    static let appearanceModeKey = "appearanceMode"
    static let appearanceModeDefault = KBAppearanceMode.system.rawValue

    static let appLanguageKey = "appLanguage"
    static let appLanguageDefault = KBAppLanguage.system.rawValue

    /// Whether the main dashboard sidebar was collapsed when the window was
    /// last shown. Restored when the main window is reopened.
    static let mainSidebarCollapsedKey = "mainSidebarCollapsed"

    /// Window (seconds) in which a connection that moved data still counts as
    /// active. The list is the set of supported values; the default is 10 and
    /// the effective minimum is 5.
    static let activeWindowKey = "activeConnectionWindowSeconds"
    static let activeWindowDefault = 10
    static let activeWindowOptions = [5, 10, 20, 30, 60, 120]

    /// Falls back to the default when the stored value is absent or not one of
    /// the supported windows.
    static func activeWindow(stored: Int) -> Int {
        activeWindowOptions.contains(stored) ? stored : activeWindowDefault
    }

    /// Window currently stored in UserDefaults; `integer(forKey:)` returns 0
    /// when the key is absent, which also maps to the default.
    static var activeWindowSeconds: Int {
        activeWindow(stored: UserDefaults.standard.integer(forKey: activeWindowKey))
    }

    /// Cadence the app starts with. The toolbar selector adjusts the current
    /// session only; this preference decides the next launch.
    static var startupInterval: TimeInterval {
        guard let stored = UserDefaults.standard.object(forKey: startupIntervalKey) as? Double,
              stored.isFinite, stored > 0 else {
            return startupIntervalDefault
        }
        return stored
    }

    /// The stored preference is subordinate to the system accessibility setting.
    static func enabled(stored: Bool, reduceMotion: Bool) -> Bool {
        stored && !reduceMotion
    }

    static func tabAnimation(stored: Bool, reduceMotion: Bool,
                             duration: Double) -> Animation? {
        enabled(stored: stored, reduceMotion: reduceMotion)
            ? .snappy(duration: duration)
            : nil
    }

    /// Shared duration for collapsing/expanding dashboard cards.
    static func collapseAnimation(stored: Bool, reduceMotion: Bool) -> Animation? {
        tabAnimation(stored: stored, reduceMotion: reduceMotion, duration: 0.25)
    }
}
