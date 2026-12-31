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

    // What each plain setting holds; any other is on or off. A value that can't be
    // read as that turns the setting off, not to its default, so it's dropped.
    private static let shortcutKeys = ["globalKey", "presentationModeKey", "findHiddenIconKey"]
    private static let numberKeys: Set = ["numberOfSecondForAutoHide", "menuBarSpacerCount"]
    private static let stringKeys: Set = ["activeMenuBarProfile", "displayMenuBarProfile"]
    private static let collectionKeys: Set = [
        "keptVisibleMenuBarApps", "menuBarProfiles", "profileShortcuts", "menuBarProfileSchedules",
        "menuBarProfileApps", "menuBarProfilePlaces", "menuBarProfilePlaceLabels",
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
        // An app the file keeps visible has been decided on.
        let newApps = UserDefaultsNewMenuBarAppStore(defaults: defaults)
        if !newApps.tracker.pending.isDisjoint(with: newApps.tracker.kept) {
            newApps.tracker.pending.subtract(newApps.tracker.kept)
        }
    }

    // The values to apply from an exported file; anything unknown is dropped,
    // so a file can't set keys Tuckaway doesn't export.
    static func importable(_ plist: [String: Any]) throws -> [String: Any] {
        guard let fileFormat = plist[formatKey] as? Int else { throw ImportError.notTuckawaySettings }
        guard fileFormat <= format else { throw ImportError.newerFormat }
        let values = cleaned(plist.filter { keys.contains($0.key) })
        // Importing nothing would put every setting back to its default.
        guard values.values.contains(where: { !isEmptyList($0) }) else { throw ImportError.notTuckawaySettings }
        return values
    }

    private static func isEmptyList(_ value: Any) -> Bool {
        (value as? [Any])?.isEmpty ?? (value as? [String: Any])?.isEmpty ?? false
    }

    // The file may have been edited by hand. One wrong entry made a whole list
    // read as empty, which the next change then saved, and a schedule, place or
    // shortcut without its profile kept working with no way to remove it.
    private static func cleaned(_ plist: [String: Any]) -> [String: Any] {
        var values = plist.filter { !collectionKeys.contains($0.key) }.compactMapValues { $0 }
        for (key, value) in values {
            values[key] = plain(value, for: key)
        }
        values["keptVisibleMenuBarApps"] = (plist["keptVisibleMenuBarApps"] as? [Any])?.compactMap { $0 as? String }
        let saved = plist["menuBarProfiles"] as? [String: Any]
        let profiles = (saved ?? [:]).compactMapValues { $0 as? [String] }.filter { !$0.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        values["menuBarProfiles"] = saved.map { _ in profiles }
        func entries<T>(_ key: String, _ value: (Any) -> T?) {
            guard let entries = plist[key] as? [String: Any] else { return }
            values[key] = entries.filter { profiles[$0.key] != nil }.compactMapValues(value)
        }
        entries("menuBarProfileSchedules") { ($0 as? [Int]).flatMap(schedule) }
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
        // The same keys twice: only one would fire, so the first in Settings has them.
        var used: [GlobalKeybindPreferences] = []
        func isFree(_ keys: GlobalKeybindPreferences) -> Bool {
            guard keys.isValidGlobalShortcut, !used.contains(where: keys.isSameCombo) else { return false }
            used.append(keys)
            return true
        }
        for key in shortcutKeys {
            guard let data = values[key] as? Data, let keys = try? JSONDecoder().decode(Shortcut.self, from: data).keys,
                  isFree(keys) else { values[key] = nil; continue }
        }
        if let data = plist["profileShortcuts"] as? Data {
            let shortcuts = ((try? JSONDecoder().decode([String: Shortcut].self, from: data)) ?? [:]).compactMapValues(\.keys)
            let kept = MenuBarProfiles(profiles: profiles).names.filter { shortcuts[$0].map(isFree) ?? false }
            values["profileShortcuts"] = kept.isEmpty ? nil : try? JSONEncoder().encode(shortcuts.filter { kept.contains($0.key) })
        }
        return values
    }

    private static func plain(_ value: Any, for key: String) -> Any? {
        if shortcutKeys.contains(key) { return value as? Data }
        // An arrow Tuckaway doesn't have, perhaps from a later version, would only
        // fall back to the default one.
        if key == "expandIconStyle" { return (value as? String).flatMap(ExpandIconStyle.init)?.rawValue }
        if stringKeys.contains(key) { return value as? String }
        if key == "menuBarSpacerWidth" {
            let points = (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init)
            return points.flatMap(Int.init(exactly:)).flatMap(MenuBarSpacers.Width.init)?.rawValue
        }
        // `defaults write` without a type stores text, which UserDefaults converts.
        if let text = value as? String {
            if numberKeys.contains(key) { return Double(text).flatMap { $0.isFinite ? $0 : nil } }
            switch text.lowercased() {
            case "yes", "true", "1": return true
            case "no", "false", "0": return false
            default: return nil
            }
        }
        guard let number = value as? NSNumber, number.doubleValue.isFinite else { return nil }
        guard numberKeys.contains(key) else { return number.boolValue }
        return CFGetTypeID(number) == CFBooleanGetTypeID() ? nil : number
    }

    // Midnight as 1440 is in neither the editor nor the clock: a window starting
    // then never ran. All day has no other way to end, so that one stays.
    private static func schedule(_ minutes: [Int]) -> [Int]? {
        guard minutes.count == 2, minutes[0] != minutes[1], minutes.allSatisfy((0...1440).contains) else { return nil }
        let start = minutes[0] == 1440 ? 0 : minutes[0]
        let end = minutes[1] == 1440 && start != 0 ? 0 : minutes[1]
        return start == end ? nil : [start, end]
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

    // All or nothing: a full disk must not leave half a file over a good one.
    static func write(_ values: [String: Any], to url: URL) throws {
        try data(from: values).write(to: url, options: .atomic)
    }

    // What importing the file at `url` would apply. Throws the system's error when
    // it can't be read at all, or an ImportError.
    static func values(at url: URL) throws -> [String: Any] {
        try importable(values(from: Data(contentsOf: url)))
    }

    static func values(from data: Data) throws -> [String: Any] {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw ImportError.notTuckawaySettings
        }
        return plist
    }
}
