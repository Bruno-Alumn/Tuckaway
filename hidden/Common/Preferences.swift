//
//  Preferences.swift
//  Hidden Bar
//
//  Created by phucld on 12/18/19.
//  Copyright © 2019 Dwarves Foundation. All rights reserved.
//

import Foundation

enum Preferences {
    // The app's own settings. Tests run inside the app, whose settings are also
    // those of the installed copy, so there it's a store nobody else uses, and a
    // test that forgets to bring its own can't change anything real.
    static let ownStore = AppDelegate.isHostingTests
        ? UserDefaults(suiteName: "TuckawayUnitTests.Host.\(ProcessInfo.processInfo.processIdentifier)")!
        : UserDefaults.standard
    // Replaced by tests.
    static var store = ownStore

    static var globalKey: GlobalKeybindPreferences? {
        get { shortcut(forKey: UserDefaults.Key.globalKey) }
        set { setShortcut(newValue, forKey: UserDefaults.Key.globalKey) }
    }

    // Turns presentation mode on and off (macOS 27).
    static var presentationModeKey: GlobalKeybindPreferences? {
        get { shortcut(forKey: UserDefaults.Key.presentationModeKey) }
        set { setShortcut(newValue, forKey: UserDefaults.Key.presentationModeKey) }
    }

    // Opens the search for a hidden icon (macOS 27).
    static var findHiddenIconKey: GlobalKeybindPreferences? {
        get { shortcut(forKey: UserDefaults.Key.findHiddenIconKey) }
        set { setShortcut(newValue, forKey: UserDefaults.Key.findHiddenIconKey) }
    }

    // A shortcut per profile name (macOS 27): switches to that profile, or back
    // to the arrow when it's already active.
    static var profileShortcuts: [String: GlobalKeybindPreferences] {
        get {
            guard let data = store.data(forKey: UserDefaults.Key.profileShortcuts),
                  let shortcuts = try? JSONDecoder().decode([String: GlobalKeybindPreferences].self, from: data)
            else { return [:] }
            return shortcuts.filter { $0.value.isValidGlobalShortcut }
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            store.set(data, forKey: UserDefaults.Key.profileShortcuts)
            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    private static func shortcut(forKey key: String) -> GlobalKeybindPreferences? {
        guard let data = store.value(forKey: key) as? Data,
              let shortcut = try? JSONDecoder().decode(GlobalKeybindPreferences.self, from: data),
              shortcut.isValidGlobalShortcut
        else { return nil }
        return shortcut
    }

    private static func setShortcut(_ shortcut: GlobalKeybindPreferences?, forKey key: String) {
        guard let data = try? JSONEncoder().encode(shortcut) else { return }
        store.set(data, forKey: key)

        NotificationCenter.default.post(Notification(name: .prefsChanged))
    }

    static var isAutoStart: Bool {
        get {
            return store.bool(forKey: UserDefaults.Key.isAutoStart)
        }

        set {
            // Apply first, then persist the outcome: on failure the stored value
            // stays at the previous state so the prefs checkbox shows reality
            // instead of the intent.
            let applied = Util.setUpAutoStart(isAutoStart: newValue)
            store.set(applied ? newValue : isAutoStart, forKey: UserDefaults.Key.isAutoStart)

            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    static var numberOfSecondForAutoHide: Double {
        get {
            // An imported file can hold anything; near zero the bar would close
            // at once, over and over.
            let seconds = store.double(forKey: UserDefaults.Key.numberOfSecondForAutoHide)
            return seconds >= 1 ? min(seconds, 3600) : 10
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.numberOfSecondForAutoHide)

            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    static var isAutoHide: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.isAutoHide)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.isAutoHide)

            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    static var collapseOnWindowClick: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.collapseOnWindowClick)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.collapseOnWindowClick)
            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    static var autoCollapseOnFocusChange: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.autoCollapseOnFocusChange)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.autoCollapseOnFocusChange)
            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    static var isShowPreference: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.isShowPreference)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.isShowPreference)

            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    static var areSeparatorsHidden: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.areSeparatorsHidden)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.areSeparatorsHidden)
        }
    }

    static var alwaysHiddenSectionEnabled: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.alwaysHiddenSectionEnabled)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.alwaysHiddenSectionEnabled)
            NotificationCenter.default.post(Notification(name: .alwayHideToggle))
        }
    }
    static var hoverToExpand: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.hoverToExpand)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.hoverToExpand)
            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    // macOS 27: a hidden app's icon shows while that app is frontmost.
    static var showActiveAppIcon: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.showActiveAppIcon)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.showActiveAppIcon)
            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    // macOS 27: a hidden icon that changes (#229) shows for a few seconds.
    static var revealIconsOnActivity: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.revealIconsOnActivity)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.revealIconsOnActivity)
            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    // macOS 27: a hidden app's icon shows for a while after the app updates (#28).
    static var revealUpdatedApps: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.revealUpdatedApps)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.revealUpdatedApps)
            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    static var showHiddenIconCount: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.showHiddenIconCount)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.showHiddenIconCount)
            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    static var collapseWhenLocked: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.collapseWhenLocked)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.collapseWhenLocked)
            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    static var spacerCount: Int {
        get {
            min(max(store.integer(forKey: UserDefaults.Key.spacerCount), 0), MenuBarSpacers.maxCount)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.spacerCount)
            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    static var spacerWidth: MenuBarSpacers.Width {
        get {
            MenuBarSpacers.Width(rawValue: store.integer(forKey: UserDefaults.Key.spacerWidth)) ?? .medium
        }

        set {
            store.set(newValue.rawValue, forKey: UserDefaults.Key.spacerWidth)
            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    static var scrollMenuBarToToggle: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.scrollMenuBarToToggle)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.scrollMenuBarToToggle)
            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    static var clickEmptyMenuBarToToggle: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.clickEmptyMenuBarToToggle)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.clickEmptyMenuBarToToggle)
            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    static var expandWhenExternalDisplayConnected: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.expandWhenExternalDisplayConnected)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.expandWhenExternalDisplayConnected)
            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    static var useFullStatusBarOnExpandEnabled: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.useFullStatusBarOnExpandEnabled)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.useFullStatusBarOnExpandEnabled)
            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    static var showHiddenItemsInSeparateBar: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.showHiddenItemsInSeparateBar)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.showHiddenItemsInSeparateBar)
            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    static var notchOverflowEnabled: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.notchOverflowEnabled)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.notchOverflowEnabled)
        }
    }

    static var expandIconStyle: ExpandIconStyle {
        get {
            guard let rawValue = store.string(forKey: UserDefaults.Key.expandIconStyle),
                  let style = ExpandIconStyle(rawValue: rawValue) else {
                return useTransparentExpandIconEnabled ? .transparent : .standard
            }
            return style
        }

        set {
            store.set(newValue.rawValue, forKey: UserDefaults.Key.expandIconStyle)
            NotificationCenter.default.post(Notification(name: .transparentExpandIconToggle))
        }
    }

    static var useTransparentExpandIconEnabled: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.useTransparentExpandIconEnabled)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.useTransparentExpandIconEnabled)
            NotificationCenter.default.post(Notification(name: .transparentExpandIconToggle))
        }
    }

    static func migrateFromHiddenBar(defaults: UserDefaults = .standard,
                                     legacyDomain: String = "com.dwarvesv.minimalbar",
                                     currentDomain: String = Bundle.main.bundleIdentifier ?? "") {
        let marker = "didMigrateFromHiddenBar"
        guard !defaults.bool(forKey: marker) else { return }
        let currentValues = defaults.persistentDomain(forName: currentDomain) ?? [:]
        if let legacyValues = defaults.persistentDomain(forName: legacyDomain) {
            for (key, value) in legacyValues where currentValues[key] == nil {
                defaults.set(value, forKey: key)
            }
        }
        defaults.set(true, forKey: marker)
    }

    // Latches the one-time "hiding is unavailable on macOS 27" notice (#360) so it
    // is shown at most once per user. No notification post: nothing observes it.
    static var didShowMacOS27HideUnavailableNotice: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.didShowMacOS27HideUnavailableNotice)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.didShowMacOS27HideUnavailableNotice)
        }
    }

    static var automaticallyChecksForUpdates: Bool {
        get {
            store.bool(forKey: UserDefaults.Key.automaticallyChecksForUpdates)
        }

        set {
            store.set(newValue, forKey: UserDefaults.Key.automaticallyChecksForUpdates)
            NotificationCenter.default.post(Notification(name: .prefsChanged))
        }
    }

    // Bookkeeping for the updater; nothing observes these.
    static var lastUpdateCheck: Date? {
        get { store.object(forKey: UserDefaults.Key.lastUpdateCheck) as? Date }
        set { store.set(newValue, forKey: UserDefaults.Key.lastUpdateCheck) }
    }

    static var skippedUpdateVersion: String? {
        get { store.string(forKey: UserDefaults.Key.skippedUpdateVersion) }
        set { store.set(newValue, forKey: UserDefaults.Key.skippedUpdateVersion) }
    }

}
