//
//  MenuBarLayout.swift
//  Hidden Bar
//
//  Copyright © 2026 Dwarves Foundation. All rights reserved.
//

import AppKit

// Which of Hidden Bar's sections a menu-bar item belongs to, read from where the
// user ⌘-dragged it relative to the separators:
//
//     LTR:  [ always hidden ] | [ hidden ] | > [ visible ]
//                             ^            ^
//                  always-hidden separator  separator (beside the arrow)
enum MenuBarSection: Int, Comparable {
    case visible
    case hidden
    case alwaysHidden

    static func < (lhs: MenuBarSection, rhs: MenuBarSection) -> Bool {
        return lhs.rawValue < rhs.rawValue
    }
}

// One status item another app owns. On macOS 27 Accessibility exposes no title or
// identifier for these, so the owning bundle and the frame are all there is.
struct MenuBarInventoryItem: Equatable {
    let bundleIdentifier: String?
    let frame: CGRect
    var isUnreadable = false
    // Read only for SystemUIServer, whose icons are told apart by title.
    var title: String? = nil
}

// What to call a status item. macOS's own extras all belong to one process
// (SystemUIServer), so its name says nothing; their titles do ("Siri").
enum MenuBarItemNaming {
    static let systemExtraOwner = "com.apple.systemuiserver"

    // Nil for titles that carry no name: empty, "-", or a placeholder.
    static func cleanedTitle(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty, value != "-", !value.hasPrefix("Item-")
        else { return nil }
        return value
    }

    static func displayName(appName: String?, title: String?, isSystemExtra: Bool) -> String? {
        if isSystemExtra, let title = cleanedTitle(title) { return title }
        return appName
    }
}

// AppKit and Accessibility describe the same desktop with different vertical
// origins.  Keeping both rectangles here makes the conversion explicit and,
// more importantly, gives the resolver a stable display identity when two
// screens have different widths or are vertically offset.
struct MenuBarDisplay: Equatable {
    let identifier: String
    let appKitFrame: CGRect
    let accessibilityFrame: CGRect
}

protocol MenuBarInventoryProviding: AnyObject {
    var isAuthorized: Bool { get }
    func requestAuthorization()
    // Every other app's status items, delivered on the main queue. Only meaningful
    // while nothing is hidden: once a native visibility assertion is active,
    // hidden items report stale frames.
    func snapshot(completion: @escaping ([MenuBarInventoryItem]) -> Void)
    // The same, for the given apps only, which is much faster.
    func snapshot(of bundles: Set<String>, completion: @escaping ([MenuBarInventoryItem]) -> Void)
    // Whether the last full snapshot was taken while the menu bar wasn't
    // showing (a full-screen app in front), when apps report no status items.
    var lastSnapshotMissedMenuBar: Bool { get }
}

extension MenuBarInventoryProviding {
    var lastSnapshotMissedMenuBar: Bool { false }
}

struct MenuBarLayout: Equatable {
    // One section per owning bundle, because hiding is per bundle.
    var sections: [String: MenuBarSection]

    func bundles(in wanted: Set<MenuBarSection>) -> [String] {
        return sections.filter { wanted.contains($0.value) }.map(\.key).sorted()
    }

    mutating func mergeAlwaysHiddenIntoHidden() {
        sections = sections.mapValues { $0 == .alwaysHidden ? .hidden : $0 }
    }
}

enum MenuBarLayoutResolver {
    // Bundles whose items are macOS's own controls protected by system item
    // identifiers (clock, Wi-Fi, Control Center...). They cannot be hidden by
    // bundle, so they are left out of the layout and kept visible separately.
    // SystemUIServer is not one of them: its legacy Menu Extras (Time
    // Machine...) carry no system item identifier and can only stay visible
    // through the per-bundle allow list, so they are sectioned by position like
    // any other app.
    static let systemItemOwners: Set<String> = ["com.apple.MenuBarAgent", "com.apple.controlcenter"]

    static func resolve(inventory: [MenuBarInventoryItem],
                        separatorFrame: CGRect,
                        alwaysHiddenSeparatorFrame: CGRect?,
                        displays: [MenuBarDisplay],
                        isLTR: Bool,
                        excludingBundle ownBundle: String?) -> MenuBarLayout? {
        guard let boundaryDisplay = display(containingAppKitPoint: midpoint(of: separatorFrame), in: displays),
              alwaysHiddenSeparatorFrame.map({ display(containingAppKitPoint: midpoint(of: $0), in: displays) == boundaryDisplay }) ?? true else {
            return nil
        }

        var sections: [String: MenuBarSection] = [:]
        for item in inventory {
            guard let bundle = item.bundleIdentifier,
                  bundle != ownBundle,
                  !systemItemOwners.contains(bundle) else { continue }
            if item.isUnreadable {
                sections[bundle] = .visible
                continue
            }
            // An unassigned third-party item must never be guessed into the
            // hidden side: the native API would otherwise hide an icon the user
            // intentionally kept visible.  The caller fails open in this case.
            guard let itemDisplay = display(containingAccessibilityPoint: midpoint(of: item.frame), in: displays) else {
                return nil
            }
            let section = self.section(of: item.frame,
                                       separatorFrame: projected(separatorFrame, from: boundaryDisplay, to: itemDisplay, isLTR: isLTR),
                                       alwaysHiddenSeparatorFrame: alwaysHiddenSeparatorFrame.map {
                                           projected($0, from: boundaryDisplay, to: itemDisplay, isLTR: isLTR)
                                       },
                                       isLTR: isLTR)
            // One app can own several items, but hiding applies to the whole
            // bundle. The most visible item wins so an icon the user kept visible
            // is never hidden because a sibling sits in the hidden section.
            sections[bundle] = min(sections[bundle] ?? section, section)
        }
        return MenuBarLayout(sections: sections)
    }

    // Menu-bar extras are anchored to the arrow edge of each screen.  Translate
    // the arrow and always-hidden marker by their distance from that edge rather
    // than reusing an absolute x-coordinate from whichever display AppKit chose
    // for the status item window.
    private static func projected(_ frame: CGRect, from source: MenuBarDisplay, to target: MenuBarDisplay, isLTR: Bool) -> CGRect {
        let distanceFromArrowEdge = isLTR
            ? source.appKitFrame.maxX - frame.midX
            : frame.midX - source.appKitFrame.minX
        let projectedMidX = isLTR
            ? target.accessibilityFrame.maxX - distanceFromArrowEdge
            : target.accessibilityFrame.minX + distanceFromArrowEdge
        return CGRect(x: projectedMidX - frame.width / 2, y: 0, width: frame.width, height: frame.height)
    }

    // An item's centre as if it were on the boundary's display, for comparing
    // with the boundary directly. Every icon on a display to the right would
    // otherwise count as right of the arrow. Unchanged when either can't be
    // placed on a display.
    static func x(of item: CGRect, alignedWith boundary: CGRect, displays: [MenuBarDisplay], isLTR: Bool) -> CGFloat {
        guard let itemDisplay = display(containingAccessibilityPoint: midpoint(of: item), in: displays),
              let boundaryDisplay = display(containingAppKitPoint: midpoint(of: boundary), in: displays) else { return item.midX }
        return isLTR
            ? boundaryDisplay.appKitFrame.maxX - (itemDisplay.accessibilityFrame.maxX - item.midX)
            : boundaryDisplay.appKitFrame.minX + (item.midX - itemDisplay.accessibilityFrame.minX)
    }

    private static func display(containingAppKitPoint point: CGPoint, in displays: [MenuBarDisplay]) -> MenuBarDisplay? {
        return displays.first { $0.appKitFrame.insetBy(dx: -1, dy: -1).contains(point) }
    }

    private static func display(containingAccessibilityPoint point: CGPoint, in displays: [MenuBarDisplay]) -> MenuBarDisplay? {
        return displays.first { $0.accessibilityFrame.insetBy(dx: -1, dy: -1).contains(point) }
    }

    private static func midpoint(of frame: CGRect) -> CGPoint {
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    static func section(of frame: CGRect,
                        separatorFrame: CGRect,
                        alwaysHiddenSeparatorFrame: CGRect?,
                        isLTR: Bool) -> MenuBarSection {
        // Distance toward the arrow side: positive means on the visible side.
        func towardArrow(_ x: CGFloat, from boundary: CGRect) -> CGFloat {
            return isLTR ? x - boundary.midX : boundary.midX - x
        }
        if towardArrow(frame.midX, from: separatorFrame) > 0 {
            return .visible
        }
        if let alwaysHidden = alwaysHiddenSeparatorFrame,
           towardArrow(frame.midX, from: alwaysHidden) < 0 {
            return .alwaysHidden
        }
        return .hidden
    }
}

extension MenuBarDisplay {
    func appKitRect(fromAccessibility rect: CGRect) -> CGRect {
        return CGRect(x: rect.minX,
                      y: appKitFrame.maxY - (rect.minY - accessibilityFrame.minY) - rect.height,
                      width: rect.width,
                      height: rect.height)
    }

    func accessibilityRect(fromAppKit rect: CGRect) -> CGRect {
        return CGRect(x: rect.minX,
                      y: accessibilityFrame.minY + (appKitFrame.maxY - rect.maxY),
                      width: rect.width,
                      height: rect.height)
    }
}

// Filters hidden icons by name for Find Hidden Icon. Names that start with the
// query come first, then ones that contain it; case and accents don't matter.
// An empty query keeps every entry in its order.
enum HiddenIconSearch {
    static func matches<Entry>(_ entries: [Entry], query: String, name: (Entry) -> String) -> [Entry] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return entries }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var prefixed: [Entry] = []
        var containing: [Entry] = []
        for entry in entries {
            let entryName = name(entry)
            if entryName.range(of: query, options: options.union(.anchored)) != nil {
                prefixed.append(entry)
            } else if entryName.range(of: query, options: options) != nil {
                containing.append(entry)
            }
        }
        return prefixed + containing
    }
}

// Where the separate bar's pieces of the menu bar are, in Accessibility
// coordinates, kept free of capture so it can be unit tested.
enum MenuBarStripGeometry {
    // The full height of the menu bar, from the leftmost to the rightmost of
    // `frames`, so one capture holds every hidden icon.
    static func strip(covering frames: [CGRect], menuBarHeight: CGFloat, on display: MenuBarDisplay) -> CGRect? {
        guard let first = frames.first else { return nil }
        let span = frames.dropFirst().reduce(first) { $0.union($1) }
        let strip = CGRect(x: span.minX, y: display.accessibilityFrame.minY, width: span.width, height: menuBarHeight)
        let clipped = strip.intersection(display.accessibilityFrame)
        return clipped.isEmpty ? nil : clipped
    }

    // The same icon in a newer read: an app's icons keep their order, so the
    // n-th of its icons stays the n-th wherever the bar shifted it.
    static func counterpart(of item: MenuBarInventoryItem, among items: [MenuBarInventoryItem],
                            in previous: [MenuBarInventoryItem]) -> MenuBarInventoryItem? {
        func siblings(_ list: [MenuBarInventoryItem]) -> [MenuBarInventoryItem] {
            list.filter { $0.bundleIdentifier == item.bundleIdentifier }.sorted { $0.frame.minX < $1.frame.minX }
        }
        guard let rank = siblings(previous).firstIndex(of: item) else { return nil }
        let now = siblings(items)
        return now.indices.contains(rank) ? now[rank] : nil
    }

    // The pixels of `frame` in an image of `strip` taken at `scale` pixels per
    // point, rounded outward to whole pixels and kept inside the image.
    static func pixelRect(of frame: CGRect, in strip: CGRect, scale: CGFloat) -> CGRect? {
        let local = frame.intersection(strip).offsetBy(dx: -strip.minX, dy: -strip.minY)
        guard !local.isEmpty else { return nil }
        let pixels = CGRect(x: local.minX * scale, y: local.minY * scale,
                            width: local.width * scale, height: local.height * scale).integral
        let bounds = CGRect(x: 0, y: 0, width: (strip.width * scale).rounded(), height: (strip.height * scale).rounded())
        let clipped = pixels.intersection(bounds)
        return clipped.isEmpty ? nil : clipped
    }
}

// Which apps' menu-bar icons Tuckaway has seen. macOS 27 puts a new app's icon
// at the far left, on the hidden side of the arrow, so without this a freshly
// installed app's icon would be hidden before the user ever saw it. A new app
// found on the hidden side stays visible ("pending") until the user decides.
//
// Keeping one visible marks the app instead of ⌘-dragging its icon right of the
// arrow: synthesized drags don't pass Tuckaway's own arrow (measured on 27.2),
// and on macOS 27 hiding is per app anyway.
struct NewMenuBarAppTracker: Equatable {
    // Nil until the first read, which only records what is already there.
    var known: Set<String>?
    var pending: Set<String> = []
    // Shown wherever their icons are, until moved to a hidden list in Menu Bar Items.
    var kept: Set<String> = []

    // Records the apps in `layout`; returns the new ones it keeps visible.
    mutating func observe(_ layout: MenuBarLayout) -> [String] {
        let bundles = Set(layout.sections.keys)
        guard let known = known else {
            self.known = bundles
            return []
        }
        let found = bundles.subtracting(known)
        self.known = known.union(found)
        let hidden = found.filter { layout.sections[$0] != .visible }
        pending.formUnion(hidden)
        return hidden.sorted()
    }

    mutating func resolve(_ bundle: String, keepVisible: Bool) {
        pending.remove(bundle)
        if keepVisible {
            kept.insert(bundle)
        } else {
            kept.remove(bundle)
        }
    }

    func applied(to layout: MenuBarLayout) -> MenuBarLayout {
        var layout = layout
        for bundle in pending.union(kept) where layout.sections[bundle] != nil {
            layout.sections[bundle] = .visible
        }
        return layout
    }
}

protocol NewMenuBarAppStore: AnyObject {
    var tracker: NewMenuBarAppTracker { get set }
}

final class InMemoryNewMenuBarAppStore: NewMenuBarAppStore {
    var tracker = NewMenuBarAppTracker()
}

final class UserDefaultsNewMenuBarAppStore: NewMenuBarAppStore {
    private let defaults: UserDefaults
    private static let knownKey = "knownMenuBarApps"
    private static let pendingKey = "pendingMenuBarApps"
    private static let keptKey = "keptVisibleMenuBarApps"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var tracker: NewMenuBarAppTracker {
        get {
            NewMenuBarAppTracker(known: (defaults.array(forKey: Self.knownKey) as? [String]).map(Set.init),
                                 pending: Set(defaults.array(forKey: Self.pendingKey) as? [String] ?? []),
                                 kept: Set(defaults.array(forKey: Self.keptKey) as? [String] ?? []))
        }
        set {
            defaults.set(newValue.known.map { $0.sorted() }, forKey: Self.knownKey)
            defaults.set(newValue.pending.sorted(), forKey: Self.pendingKey)
            defaults.set(newValue.kept.sorted(), forKey: Self.keptKey)
        }
    }
}

// Profiles (macOS 27): named sets of apps that show while collapsed, replacing
// what the arrow's layout would show. See docs/PROFILES.md.
// The times of day a profile is used, in minutes since midnight. A window
// that ends before it starts runs past midnight.
struct ProfileSchedule: Equatable {
    var start: Int
    var end: Int

    func contains(_ minute: Int) -> Bool {
        if start == end { return false }
        return start < end ? (start..<end).contains(minute) : minute >= start || minute < end
    }
}

// A place a profile is used at: a point and how far from it still counts, in
// meters.
struct ProfilePlace: Equatable {
    var latitude: Double
    var longitude: Double
    var radius: Double
    // What the user calls it ("Home", "Work"); nil when not named.
    var label: String? = nil

    // Great-circle distance; plenty accurate at these scales. `margin` widens
    // the circle, so a fix that wobbles near the edge doesn't count as leaving.
    func contains(latitude: Double, longitude: Double, margin: Double = 0) -> Bool {
        let toRadians = Double.pi / 180
        let dLat = (latitude - self.latitude) * toRadians
        let dLon = (longitude - self.longitude) * toRadians
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(self.latitude * toRadians) * cos(latitude * toRadians) * sin(dLon / 2) * sin(dLon / 2)
        let distance = 2 * 6_371_000 * atan2(sqrt(a), sqrt(1 - a))
        return distance <= radius + margin
    }
}

struct MenuBarProfiles: Equatable {
    var profiles: [String: [String]] = [:]
    var active: String?
    // Switched to while a second display is connected.
    var displayProfile: String?
    // What was active before the display switch, restored when it's unplugged.
    // Nil when nothing was switched (a manual choice while docked sticks).
    var beforeDisplay: Switched?
    var schedules: [String: ProfileSchedule] = [:]
    // The profile whose window we're in, once the schedule has acted on it, and
    // what to go back to when the window ends.
    var scheduled: String?
    var beforeSchedule: Switched?
    // A profile used while an app is open: [profile: bundle ID].
    var appTriggers: [String: String] = [:]
    // The profile switched to for an open app, and what to go back to.
    var appSwitched: String?
    var beforeApp: Switched?
    // A profile used while the Mac is at a place.
    var places: [String: ProfilePlace] = [:]
    // The profile switched to for the current place, and what to go back to.
    var placeSwitched: String?
    var beforePlace: Switched?

    enum Switched: Equatable {
        case from(String?)
    }

    // Called on every display change with whether more than one is connected.
    mutating func displaysChanged(external: Bool) {
        if external {
            // Also when it's the active one already, or a later choice would be
            // taken for the state before docking and switched away.
            guard let displayProfile, profiles[displayProfile] != nil, beforeDisplay == nil else { return }
            beforeDisplay = .from(active)
            active = displayProfile
        } else {
            end(displayProfile, \.beforeDisplay)
        }
    }

    // The first profile, in menu order, whose window holds this minute.
    func scheduledProfile(at minute: Int) -> String? {
        names.first { schedules[$0]?.contains(minute) == true }
    }

    // Called every minute and on wake. Switches when a window starts and back
    // when it ends, unless the user picked another profile in between: that
    // choice stays, as it does while docked.
    mutating func timeChanged(minute: Int) {
        follow(scheduledProfile(at: minute), \.scheduled, \.beforeSchedule)
    }

    // The first profile, in menu order, whose app is open.
    func appTriggeredProfile(running: Set<String>) -> String? {
        names.first { appTriggers[$0].map(running.contains) ?? false }
    }

    // Called when apps open or quit, with the bundle IDs running now. Same
    // rules as the schedule.
    mutating func appsChanged(running: Set<String>) {
        follow(appTriggeredProfile(running: running), \.appSwitched, \.beforeApp)
    }

    // The profile for this location. The place already in use holds until the
    // Mac is clearly outside it (its radius plus the fix's uncertainty, at
    // least 50 m); otherwise the first profile, in menu order, whose place
    // holds the location.
    func placeProfile(latitude: Double, longitude: Double, accuracy: Double = 0) -> String? {
        if let placeSwitched, let place = places[placeSwitched],
           place.contains(latitude: latitude, longitude: longitude, margin: max(accuracy, 50)) {
            return placeSwitched
        }
        return names.first { places[$0]?.contains(latitude: latitude, longitude: longitude) == true }
    }

    // Called with each new location. Same rules as the schedule. An unknown
    // location (no permission, no fix) changes nothing, so the caller simply
    // doesn't call.
    mutating func locationChanged(latitude: Double, longitude: Double, accuracy: Double = 0) {
        follow(placeProfile(latitude: latitude, longitude: longitude, accuracy: accuracy), \.placeSwitched, \.beforePlace)
    }

    mutating func setPlace(_ place: ProfilePlace?, for name: String) {
        guard profiles[name] != nil else { return }
        places[name] = place
        if placeSwitched == name {
            placeSwitched = nil
            beforePlace = nil
        }
    }

    mutating func setAppTrigger(_ bundle: String?, for name: String) {
        guard profiles[name] != nil else { return }
        appTriggers[name] = bundle
        if appSwitched == name {
            appSwitched = nil
            beforeApp = nil
        }
    }

    // Switches when `wanted` changes: to it, remembering what was in use, and
    // back when it ends, unless the user picked another profile meanwhile.
    private mutating func follow(_ wanted: String?, _ current: WritableKeyPath<Self, String?>,
                                 _ before: WritableKeyPath<Self, Switched?>) {
        guard wanted != self[keyPath: current] else { return }
        let ended = self[keyPath: current]
        self[keyPath: current] = nil
        end(ended, before)
        self[keyPath: current] = wanted
        if let wanted, active != wanted {
            self[keyPath: before] = .from(active)
            active = wanted
        }
    }

    // Undoes one trigger's switch to `name`. Triggers overlap: whichever ends
    // later must not bring back a profile whose own trigger is over, so it takes
    // over what this one would have gone back to.
    private mutating func end(_ name: String?, _ before: WritableKeyPath<Self, Switched?>) {
        guard case .from(let previous)? = self[keyPath: before] else { return }
        self[keyPath: before] = nil
        guard let name else { return }
        for other in [\Self.beforeDisplay, \.beforeSchedule, \.beforeApp, \.beforePlace]
        where self[keyPath: other] == .from(name) {
            self[keyPath: other] = .from(previous)
        }
        guard active == name else { return }
        // Another trigger wants the same profile now.
        if scheduled == name {
            beforeSchedule = beforeSchedule ?? .from(previous)
        } else if appSwitched == name {
            beforeApp = beforeApp ?? .from(previous)
        } else if placeSwitched == name {
            beforePlace = beforePlace ?? .from(previous)
        } else if displayProfile != name || beforeDisplay == nil {
            active = existing(previous)
        }
    }

    private func existing(_ name: String?) -> String? {
        name.flatMap { profiles[$0] != nil ? $0 : nil }
    }

    // The active profile without the triggers: what the user picked last.
    var chosen: String? {
        var chosen = active
        // At most one step per trigger.
        for _ in 0..<4 {
            let switches = [(displayProfile, beforeDisplay), (scheduled, beforeSchedule),
                            (appSwitched, beforeApp), (placeSwitched, beforePlace)]
            guard let name = chosen,
                  let before = switches.first(where: { $0.0 == name && $0.1 != nil && $0.1 != .from(name) })?.1,
                  case .from(let previous) = before else { break }
            chosen = previous
        }
        return existing(chosen)
    }

    // Changing or removing a schedule doesn't switch anything by itself; the
    // next minute's check does, from a clean slate.
    mutating func setSchedule(_ schedule: ProfileSchedule?, for name: String) {
        guard profiles[name] != nil else { return }
        schedules[name] = schedule
        if scheduled == name {
            scheduled = nil
            beforeSchedule = nil
        }
    }

    enum SwitchReason: Equatable {
        case place(String?)
        case app(String)
        case schedule
        case display
    }

    // Why the active profile is in use, if Tuckaway switched to it rather than
    // the user picking it. Nil for any other profile.
    func switchReason(for name: String) -> SwitchReason? {
        guard active == name else { return nil }
        if placeSwitched == name, beforePlace != nil { return .place(places[name]?.label) }
        if appSwitched == name, beforeApp != nil, let bundle = appTriggers[name] { return .app(bundle) }
        if scheduled == name, beforeSchedule != nil { return .schedule }
        if displayProfile == name, let beforeDisplay, beforeDisplay != .from(name) { return .display }
        return nil
    }

    var activeApps: Set<String>? {
        active.flatMap { profiles[$0] }.map(Set.init)
    }

    var names: [String] {
        profiles.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    mutating func save(_ name: String, apps: [String]) {
        profiles[name] = apps.sorted()
    }

    // A profile's shortcut: switches to it, or back to the arrow if it's active.
    mutating func toggle(_ name: String) {
        guard profiles[name] != nil else { return }
        active = active == name ? nil : name
    }

    // Everything that refers to the profile by name follows it. Refused when
    // the new name is empty or another profile has it.
    mutating func rename(_ name: String, to newName: String) -> Bool {
        guard let apps = profiles[name], !newName.isEmpty, newName == name || profiles[newName] == nil else { return false }
        profiles[name] = nil
        profiles[newName] = apps
        if active == name { active = newName }
        if displayProfile == name { displayProfile = newName }
        if beforeDisplay == .from(name) { beforeDisplay = .from(newName) }
        schedules[newName] = schedules.removeValue(forKey: name)
        if scheduled == name { scheduled = newName }
        if beforeSchedule == .from(name) { beforeSchedule = .from(newName) }
        appTriggers[newName] = appTriggers.removeValue(forKey: name)
        if appSwitched == name { appSwitched = newName }
        if beforeApp == .from(name) { beforeApp = .from(newName) }
        places[newName] = places.removeValue(forKey: name)
        if placeSwitched == name { placeSwitched = newName }
        if beforePlace == .from(name) { beforePlace = .from(newName) }
        return true
    }

    mutating func setApps(_ apps: [String], for name: String) {
        guard profiles[name] != nil else { return }
        profiles[name] = apps.sorted()
    }

    mutating func delete(_ name: String) {
        if displayProfile == name { setDisplayProfile(nil) }
        setSchedule(nil, for: name)
        if beforeSchedule == .from(name) { beforeSchedule = .from(nil) }
        setAppTrigger(nil, for: name)
        if beforeApp == .from(name) { beforeApp = .from(nil) }
        setPlace(nil, for: name)
        if beforePlace == .from(name) { beforePlace = .from(nil) }
        profiles[name] = nil
        if active == name { active = nil }
    }

    // A switch already made for the old choice is undone first, so the new one
    // starts clean (and unplugging restores what the user had).
    mutating func setDisplayProfile(_ name: String?) {
        end(displayProfile, \.beforeDisplay)
        displayProfile = name
    }

    // Hiding or un-keeping an app takes it out of the active profile too.
    mutating func removeFromActive(_ bundle: String) {
        guard let active, let apps = profiles[active] else { return }
        profiles[active] = apps.filter { $0 != bundle }
    }

    // A kept app joins the active profile too, or keeping it would do nothing.
    mutating func addToActive(_ bundle: String) {
        guard let active, var apps = profiles[active], !apps.contains(bundle) else { return }
        apps.append(bundle)
        profiles[active] = apps.sorted()
    }

    // The layout as a profile shows it: its apps (and any `alsoVisible`) are
    // visible, every other app is hidden, and always-hidden apps stay so.
    static func applied(_ apps: Set<String>, alsoVisible: Set<String>, to layout: MenuBarLayout) -> MenuBarLayout {
        var layout = layout
        for (bundle, section) in layout.sections where section != .alwaysHidden {
            layout.sections[bundle] = apps.contains(bundle) || alsoVisible.contains(bundle) ? .visible : .hidden
        }
        return layout
    }
}

final class UserDefaultsMenuBarProfilesStore {
    private let defaults: UserDefaults
    private static let profilesKey = "menuBarProfiles"
    private static let activeKey = "activeMenuBarProfile"
    private static let displayKey = "displayMenuBarProfile"
    // "" stands for "no profile was active"; profile names are never empty.
    private static let beforeDisplayKey = "menuBarProfileBeforeDisplay"
    // [name: [start, end]], in minutes since midnight.
    private static let schedulesKey = "menuBarProfileSchedules"
    private static let scheduledKey = "scheduledMenuBarProfile"
    // "" stands for "no profile was active", as for the display switch.
    private static let beforeScheduleKey = "menuBarProfileBeforeSchedule"
    private static let appTriggersKey = "menuBarProfileApps"
    private static let appSwitchedKey = "appMenuBarProfile"
    private static let beforeAppKey = "menuBarProfileBeforeApp"
    // [name: [latitude, longitude, radius]].
    private static let placesKey = "menuBarProfilePlaces"
    // [name: place's label], for places that have one.
    private static let placeLabelsKey = "menuBarProfilePlaceLabels"
    private static let placeSwitchedKey = "placeMenuBarProfile"
    private static let beforePlaceKey = "menuBarProfileBeforePlace"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var profiles: MenuBarProfiles {
        get {
            let schedules = (defaults.dictionary(forKey: Self.schedulesKey) as? [String: [Int]] ?? [:])
                .compactMapValues { $0.count == 2 ? ProfileSchedule(start: $0[0], end: $0[1]) : nil }
            var places = (defaults.dictionary(forKey: Self.placesKey) as? [String: [Double]] ?? [:])
                .compactMapValues { $0.count == 3 ? ProfilePlace(latitude: $0[0], longitude: $0[1], radius: $0[2]) : nil }
            let labels = defaults.dictionary(forKey: Self.placeLabelsKey) as? [String: String] ?? [:]
            for (name, label) in labels where places[name] != nil {
                places[name]?.label = label
            }
            return MenuBarProfiles(profiles: defaults.dictionary(forKey: Self.profilesKey) as? [String: [String]] ?? [:],
                                   active: defaults.string(forKey: Self.activeKey),
                                   displayProfile: defaults.string(forKey: Self.displayKey),
                                   beforeDisplay: defaults.string(forKey: Self.beforeDisplayKey).map { .from($0.isEmpty ? nil : $0) },
                                   schedules: schedules,
                                   scheduled: defaults.string(forKey: Self.scheduledKey),
                                   beforeSchedule: defaults.string(forKey: Self.beforeScheduleKey).map { .from($0.isEmpty ? nil : $0) },
                                   appTriggers: defaults.dictionary(forKey: Self.appTriggersKey) as? [String: String] ?? [:],
                                   appSwitched: defaults.string(forKey: Self.appSwitchedKey),
                                   beforeApp: defaults.string(forKey: Self.beforeAppKey).map { .from($0.isEmpty ? nil : $0) },
                                   places: places,
                                   placeSwitched: defaults.string(forKey: Self.placeSwitchedKey),
                                   beforePlace: defaults.string(forKey: Self.beforePlaceKey).map { .from($0.isEmpty ? nil : $0) })
        }
        set {
            defaults.set(newValue.profiles, forKey: Self.profilesKey)
            defaults.set(newValue.active, forKey: Self.activeKey)
            defaults.set(newValue.displayProfile, forKey: Self.displayKey)
            if case .from(let previous)? = newValue.beforeDisplay {
                defaults.set(previous ?? "", forKey: Self.beforeDisplayKey)
            } else {
                defaults.removeObject(forKey: Self.beforeDisplayKey)
            }
            defaults.set(newValue.schedules.mapValues { [$0.start, $0.end] }, forKey: Self.schedulesKey)
            defaults.set(newValue.scheduled, forKey: Self.scheduledKey)
            if case .from(let previous)? = newValue.beforeSchedule {
                defaults.set(previous ?? "", forKey: Self.beforeScheduleKey)
            } else {
                defaults.removeObject(forKey: Self.beforeScheduleKey)
            }
            defaults.set(newValue.appTriggers, forKey: Self.appTriggersKey)
            defaults.set(newValue.appSwitched, forKey: Self.appSwitchedKey)
            if case .from(let previous)? = newValue.beforeApp {
                defaults.set(previous ?? "", forKey: Self.beforeAppKey)
            } else {
                defaults.removeObject(forKey: Self.beforeAppKey)
            }
            defaults.set(newValue.places.mapValues { [$0.latitude, $0.longitude, $0.radius] }, forKey: Self.placesKey)
            defaults.set(newValue.places.compactMapValues(\.label), forKey: Self.placeLabelsKey)
            defaults.set(newValue.placeSwitched, forKey: Self.placeSwitchedKey)
            if case .from(let previous)? = newValue.beforePlace {
                defaults.set(previous ?? "", forKey: Self.beforePlaceKey)
            } else {
                defaults.removeObject(forKey: Self.beforePlaceKey)
            }
        }
    }
}
