//
//  SettingsBackup.swift
//  Tuckaway
//

import Foundation

// Export Settings / Import Settings: Tuckaway's own preferences as a property
// list, for a new Mac or a clean install. Only the keys listed here travel:
// icon positions belong to macOS, and launch state, update bookkeeping and the
// list of apps already seen describe this Mac rather than the user's choices.
enum SettingsBackup {
    static let format = 1
    static let formatKey = "TuckawaySettingsFormat"

    static let keys = [
        "globalKey", "presentationModeKey", "findHiddenIconKey",
        "numberOfSecondForAutoHide", "isAutoHide", "autoCollapseOnFocusChange", "collapseOnWindowClick",
        "isShowPreferences", "areSeparatorsHidden", "alwaysHiddenSectionEnabled",
        "useFullStatusBarOnExpandEnabled", "showHiddenItemsInSeparateBar",
        "hoverToExpand", "clickEmptyMenuBarToToggle", "scrollMenuBarToToggle", "expandWhenExternalDisplayConnected",
        "notchOverflowEnabled", "useTransparentExpandIconEnabled", "expandIconStyle",
        "automaticallyChecksForUpdates", "isAutoStart", "keptVisibleMenuBarApps",
        "showActiveAppIcon", "revealIconsOnActivity", "revealUpdatedApps", "collapseWhenLocked", "showHiddenIconCount", "menuBarSpacerCount", "menuBarSpacerWidth", "menuBarProfiles", "activeMenuBarProfile",
        "displayMenuBarProfile", "profileShortcuts", "menuBarProfileSchedules", "menuBarProfileApps", "menuBarProfilePlaces", "menuBarProfilePlaceLabels",
    ]

    enum ImportError: Error, Equatable {
        case notTuckawaySettings
        case newerFormat
    }

    static func export(from defaults: UserDefaults) -> [String: Any] {
        var values: [String: Any] = [formatKey: format]
        for key in keys {
            if let value = defaults.object(forKey: key) {
                values[key] = value
            }
        }
        // While a trigger's profile is active, the user's own choice is the one
        // to carry over.
        values["activeMenuBarProfile"] = UserDefaultsMenuBarProfilesStore(defaults: defaults).profiles.chosen
        return values
    }

    // Everything but the login item, which only Preferences can change.
    static func apply(_ values: [String: Any], to defaults: UserDefaults) {
        for key in keys where key != "isAutoStart" {
            defaults.set(values[key], forKey: key)
        }
        // Profile switches in progress belong to the settings being replaced.
        UserDefaultsMenuBarProfilesStore.switchKeys.forEach(defaults.removeObject)
    }

    // The values to apply from an exported file; anything unknown is dropped,
    // so a file can't set keys Tuckaway doesn't export.
    static func importable(_ plist: [String: Any]) throws -> [String: Any] {
        guard let fileFormat = plist[formatKey] as? Int else { throw ImportError.notTuckawaySettings }
        guard fileFormat <= format else { throw ImportError.newerFormat }
        return cleaned(plist.filter { keys.contains($0.key) })
    }

    // The file may have been edited by hand. One wrong entry made a whole list
    // read as empty, which the next change then saved, and a schedule, place or
    // shortcut without its profile kept working with no way to remove it.
    private static func cleaned(_ plist: [String: Any]) -> [String: Any] {
        var values = plist.filter { $0.value is NSNumber || $0.value is String || $0.value is Data }
        values["keptVisibleMenuBarApps"] = (plist["keptVisibleMenuBarApps"] as? [Any])?.compactMap { $0 as? String }
        let saved = plist["menuBarProfiles"] as? [String: Any]
        let profiles = (saved ?? [:]).compactMapValues { $0 as? [String] }.filter { !$0.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        values["menuBarProfiles"] = saved.map { _ in profiles }
        func entries<T>(_ key: String, _ value: (Any) -> T?) {
            guard let entries = plist[key] as? [String: Any] else { return }
            values[key] = entries.filter { profiles[$0.key] != nil }.compactMapValues(value)
        }
        entries("menuBarProfileSchedules") { ($0 as? [Int]).flatMap { $0.count == 2 && $0[0] != $0[1] && $0.allSatisfy((0...1440).contains) ? $0 : nil } }
        entries("menuBarProfileApps") { $0 as? String }
        entries("menuBarProfilePlaces") { value -> [Double]? in
            guard let place = value as? [Double], place.count == 3, (-90...90).contains(place[0]),
                  (-180...180).contains(place[1]), place[2] > 0, place[2].isFinite else { return nil }
            return place
        }
        entries("menuBarProfilePlaceLabels") { $0 as? String }
        for key in ["activeMenuBarProfile", "displayMenuBarProfile"] {
            if let name = values[key] as? String, profiles[name] == nil { values[key] = nil }
        }
        if let data = values["profileShortcuts"] as? Data {
            let shortcuts = (try? JSONDecoder().decode([String: Shortcut].self, from: data)) ?? [:]
            values["profileShortcuts"] = try? JSONEncoder().encode(shortcuts.filter { profiles[$0.key] != nil }.compactMapValues(\.keys))
        }
        return values
    }

    // Nil when it can't be read, so the others still can.
    private struct Shortcut: Decodable {
        let keys: GlobalKeybindPreferences?

        init(from decoder: Decoder) {
            keys = try? GlobalKeybindPreferences(from: decoder)
        }
    }

    static func data(from values: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
    }

    static func values(from data: Data) throws -> [String: Any] {
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw ImportError.notTuckawaySettings
        }
        return plist
    }
}
