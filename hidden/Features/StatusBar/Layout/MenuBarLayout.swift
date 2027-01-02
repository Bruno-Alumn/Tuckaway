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

    // There's something to show and click: an app that didn't answer has no
    // frame, and some keep an item without any width.
    var hasIcon: Bool { !isUnreadable && frame.width > 0 }

    // A click on the other icon would land on this one.
    func covers(_ other: MenuBarInventoryItem) -> Bool {
        frame.contains(CGPoint(x: other.frame.midX, y: other.frame.midY))
    }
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
        guard let boundaryDisplay = display(containingAppKitPoint: midpoint(of: separatorFrame), in: displays) else {
            return nil
        }
        let alwaysHiddenDisplay: MenuBarDisplay?
        if let alwaysHiddenSeparatorFrame {
            guard let found = display(containingAppKitPoint: midpoint(of: alwaysHiddenSeparatorFrame), in: displays) else {
                return nil
            }
            alwaysHiddenDisplay = found
        } else {
            alwaysHiddenDisplay = nil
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
                                       alwaysHiddenSeparatorFrame: alwaysHiddenSeparatorFrame.flatMap { frame in
                                           alwaysHiddenDisplay.map { projected(frame, from: $0, to: itemDisplay, isLTR: isLTR) }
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

    // Whether Tuckaway's own item reported at `item` is the one whose window is at
    // `window`. Centres are compared: the always-hidden separator's window is
    // wider than its Accessibility frame, so their left edges differ by several
    // points. Accessibility may report another display than the window's.
    static func isOwnItem(at item: CGRect, window: CGRect, displays: [MenuBarDisplay], isLTR: Bool) -> Bool {
        abs(x(of: item, alignedWith: window, displays: displays, isLTR: isLTR) - window.midX) < 3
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
// query come first, then ones that contain it; case, accents and full-width
// letters don't matter.
// An empty query keeps every entry in its order.
enum HiddenIconSearch {
    static func matches<Entry>(_ entries: [Entry], query: String, name: (Entry) -> String) -> [Entry] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return entries }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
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
            // Nobody sees or clicks an item without a width, and re-reads leave it out.
            list.filter { $0.bundleIdentifier == item.bundleIdentifier && $0.frame.width > 0 }.sorted { $0.frame.minX < $1.frame.minX }
        }
        let before = siblings(previous), now = siblings(items)
        // With one icon more or fewer, any of them could be the one.
        guard before.count == now.count, let rank = before.firstIndex(of: item) else { return nil }
        return now[rank]
    }

    // Where the icon that was at `frame` is now: nil if it's gone, `frame` if it
    // wasn't known.
    static func currentFrame(ofItemAt frame: CGRect, in previous: [MenuBarInventoryItem],
                             among items: [MenuBarInventoryItem]) -> CGRect? {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        guard let item = previous.first(where: { $0.frame.contains(center) }) else { return frame }
        return counterpart(of: item, among: items, in: previous)?.frame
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

    // Records the apps in `layout`; returns the new ones it keeps visible. One
    // that didn't answer counts as visible there whatever its place, so a new one
    // waits for a read that finds it.
    mutating func observe(_ layout: MenuBarLayout, unreadable: Set<String> = []) -> [String] {
        let bundles = Set(layout.sections.keys)
        guard let known = known else {
            self.known = bundles
            return []
        }
        let found = bundles.subtracting(known).subtracting(unreadable)
        self.known = known.union(found)
        // One kept visible in imported settings, or before this list was lost, has
        // been decided on.
        let hidden = found.filter { layout.sections[$0] != .visible && !kept.contains($0) }
        pending.formUnion(hidden)
        return hidden.sorted()
    }

    mutating func resolve(_ bundle: String, keepVisible: Bool) {
        // Decided on, even if no read has found it.
        known?.insert(bundle)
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

    init(defaults: UserDefaults) {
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

    var isEmpty: Bool { start == end }

    // From the editor, whose times end at 23:59: midnight to midnight is the
    // whole day. Nil for any other two equal times, which would never start.
    static func edited(start: Int, end: Int) -> ProfileSchedule? {
        if start == 0 && end == 0 { return ProfileSchedule(start: 0, end: 24 * 60) }
        return start == end ? nil : ProfileSchedule(start: start, end: end)
    }

    func contains(_ minute: Int) -> Bool {
        if isEmpty { return false }
        return start < end ? (start..<end).contains(minute) : minute >= start || minute < end
    }

    // The day the window holding this minute began: the day before, in the part
    // of a night window after midnight.
    func startDay(at minute: Int, on day: Int) -> Int {
        start > end && minute < end ? day - 1 : day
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
    // What can switch profiles by itself.
    enum Trigger: String, CaseIterable {
        case display, schedule, app, place
    }

    struct Switch: Equatable {
        let trigger: Trigger
        var profile: String
    }

    // What the triggers go by right now. Nil is not known.
    struct Conditions {
        var running: Set<String> = []
        var minute: Int?
        var day: Int?
        var location: Location?
    }

    struct Location {
        let latitude: Double
        let longitude: Double
        var accuracy: Double = 0
    }

    var profiles: [String: [String]] = [:]
    // The user's own choice; nil is the arrow's layout.
    fileprivate(set) var chosen: String?
    // Switches in effect over that choice, in the order they began. The newest
    // decides, and each ends on its own, so overlapping triggers can end in any
    // order.
    fileprivate(set) var switches: [Switch] = []
    // The profile each trigger last switched to, also after the user picked
    // another one: it's not switched to again until the trigger starts anew.
    fileprivate(set) var switched: [Trigger: String] = [:]
    // The day the schedule's current window began. A Mac asleep between two
    // windows only sees the same profile wanted before and after.
    fileprivate(set) var scheduleStartDay: Int?

    // Used while a second display is connected.
    private(set) var displayProfile: String?
    private(set) var schedules: [String: ProfileSchedule] = [:]
    // A profile used while an app is open: [profile: bundle ID].
    private(set) var appTriggers: [String: String] = [:]
    // A profile used while the Mac is at a place.
    private(set) var places: [String: ProfilePlace] = [:]

    init(profiles: [String: [String]] = [:], active: String? = nil, displayProfile: String? = nil,
         schedules: [String: ProfileSchedule] = [:], appTriggers: [String: String] = [:],
         places: [String: ProfilePlace] = [:]) {
        self.profiles = profiles
        chosen = active
        self.displayProfile = displayProfile
        self.schedules = schedules
        self.appTriggers = appTriggers
        self.places = places
    }

    // Setting it is the user choosing, which overrides every switch in effect.
    var active: String? {
        get { switches.last?.profile ?? chosen }
        set {
            chosen = newValue
            switches = []
        }
    }

    // Called on every display change with whether one besides the built-in one
    // is connected.
    mutating func displaysChanged(external: Bool) {
        follow(external ? displayProfile.flatMap { profiles[$0] != nil ? $0 : nil } : nil, .display)
    }

    // The first profile, in menu order, whose window holds this minute.
    func scheduledProfile(at minute: Int) -> String? {
        names.first { schedules[$0]?.contains(minute) == true }
    }

    // Called every minute and on wake. Switches when a window starts and back
    // when it ends, unless the user picked another profile in between: that
    // choice stays, as it does while docked. `day` counts calendar days; nil
    // leaves two windows of the same profile indistinguishable.
    mutating func timeChanged(minute: Int, day: Int?) {
        let start = scheduleStart(at: minute, on: day)
        // A choice made over the last window doesn't stand against a new one.
        // The first start seen (after an update, say) is only recorded.
        if let start, let last = scheduleStartDay, start > last, !switches.contains(where: { $0.trigger == .schedule }) {
            switched[.schedule] = nil
        }
        follow(scheduledProfile(at: minute), .schedule)
        scheduleStartDay = start
    }

    private func scheduleStart(at minute: Int, on day: Int?) -> Int? {
        guard let day, let schedule = scheduledProfile(at: minute).flatMap({ schedules[$0] }) else { return nil }
        return schedule.startDay(at: minute, on: day)
    }

    // The first profile, in menu order, whose app is open.
    func appTriggeredProfile(running: Set<String>) -> String? {
        names.first { appTriggers[$0].map(running.contains) ?? false }
    }

    // Called when apps open or quit, with the bundle IDs running now. Same
    // rules as the schedule.
    mutating func appsChanged(running: Set<String>) {
        follow(appTriggeredProfile(running: running), .app)
    }

    // The profile for this location. The place already in use holds until the
    // Mac is clearly outside it (its radius plus the fix's uncertainty, at
    // least 50 m); otherwise the first profile, in menu order, whose place
    // holds the location.
    func placeProfile(latitude: Double, longitude: Double, accuracy: Double = 0) -> String? {
        if let current = switched[.place], let place = places[current],
           place.contains(latitude: latitude, longitude: longitude, margin: max(accuracy, 50)) {
            return current
        }
        return names.first { places[$0]?.contains(latitude: latitude, longitude: longitude) == true }
    }

    // Called with each new location. Same rules as the schedule. An unknown
    // location (no permission, no fix) changes nothing, so the caller simply
    // doesn't call.
    mutating func locationChanged(latitude: Double, longitude: Double, accuracy: Double = 0) {
        follow(placeProfile(latitude: latitude, longitude: longitude, accuracy: accuracy), .place)
    }

    // A new or moved place takes effect at the next check. Removing the one that
    // is switched to its profile hands the switch to the next profile a place
    // wants, or ends it.
    mutating func setPlace(_ place: ProfilePlace?, for name: String, now: Conditions) {
        guard profiles[name] != nil else { return }
        places[name] = place
        // A changed place is where the Mac is now, which `now` may not know yet.
        if place == nil, switched[.place] == name { settle(.place, now: now) }
    }

    mutating func setAppTrigger(_ bundle: String?, for name: String, now: Conditions) {
        guard profiles[name] != nil else { return }
        appTriggers[name] = bundle
        if switched[.app] == name { settle(.app, now: now) }
    }

    mutating func setSchedule(_ schedule: ProfileSchedule?, for name: String, now: Conditions) {
        guard profiles[name] != nil else { return }
        schedules[name] = schedule
        guard switched[.schedule] == name else { return }
        // Another start time doesn't make it a new window.
        scheduleStartDay = nil
        settle(.schedule, now: now)
    }

    // Switches when what a trigger wants changes, and ends its switch when it
    // wants nothing any more.
    private mutating func follow(_ wanted: String?, _ trigger: Trigger) {
        guard wanted != switched[trigger] else { return }
        switches.removeAll { $0.trigger == trigger }
        switched[trigger] = wanted
        if let wanted { switches.append(Switch(trigger: trigger, profile: wanted)) }
    }

    // The triggers with a record of a switch but none in effect: the user picked
    // another profile over it.
    private var overriddenTriggers: Set<Trigger> {
        Set(switched.keys).subtracting(switches.map(\.trigger))
    }

    // Brings a trigger's record and switch in line with what it wants now, after
    // an edit to the profiles rather than a new start. So a switch in effect keeps
    // its place among the others, below any newer one, and where the user picked
    // another profile over it, that choice stands against the new one too.
    private mutating func settle(_ trigger: Trigger, now: Conditions) {
        guard let current = switched[trigger] else { return }
        let wanted: String?
        switch trigger {
        case .app:
            wanted = appTriggeredProfile(running: now.running)
        case .schedule:
            if let minute = now.minute {
                wanted = scheduledProfile(at: minute)
                scheduleStartDay = scheduleStart(at: minute, on: now.day)
            } else {
                wanted = schedules[current] == nil ? nil : current
            }
        case .place:
            if let place = now.location {
                wanted = placeProfile(latitude: place.latitude, longitude: place.longitude, accuracy: place.accuracy)
            } else {
                wanted = places[current] == nil ? nil : current
            }
        case .display:
            wanted = displayProfile
        }
        switched[trigger] = wanted
        guard let index = switches.firstIndex(where: { $0.trigger == trigger }) else { return }
        if let wanted {
            switches[index] = Switch(trigger: trigger, profile: wanted)
        } else {
            switches.remove(at: index)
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
        guard let current = switches.last, current.profile == name, chosen != name else { return nil }
        switch current.trigger {
        case .place: return .place(places[name]?.label)
        case .app: return appTriggers[name].map(SwitchReason.app)
        case .schedule: return .schedule
        case .display: return .display
        }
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
    // The first name wins where triggers overlap, so a new name can change what a
    // trigger wants, which isn't a new start either (see settle).
    mutating func rename(_ name: String, to newName: String, now: Conditions) -> Bool {
        guard let apps = profiles[name], !newName.isEmpty, newName == name || profiles[newName] == nil else { return false }
        profiles[name] = nil
        profiles[newName] = apps
        if chosen == name { chosen = newName }
        if displayProfile == name { displayProfile = newName }
        schedules[newName] = schedules.removeValue(forKey: name)
        appTriggers[newName] = appTriggers.removeValue(forKey: name)
        places[newName] = places.removeValue(forKey: name)
        switched = switched.mapValues { $0 == name ? newName : $0 }
        switches = switches.map { Switch(trigger: $0.trigger, profile: $0.profile == name ? newName : $0.profile) }
        Trigger.allCases.forEach { settle($0, now: now) }
        return true
    }

    mutating func setApps(_ apps: [String], for name: String) {
        guard profiles[name] != nil else { return }
        profiles[name] = apps.sorted()
    }

    // Where the user picked another profile over the deleted one's switch, that
    // choice stays. One who had picked the deleted profile has no choice left, so
    // the triggers it stood against are in effect again, below any newer one (in
    // which order they began isn't known).
    mutating func delete(_ name: String, now: Conditions) {
        if chosen == name {
            let again = overriddenTriggers
            switches.insert(contentsOf: Trigger.allCases.filter(again.contains).compactMap { trigger in
                switched[trigger].map { Switch(trigger: trigger, profile: $0) }
            }, at: 0)
            chosen = nil
        }
        if displayProfile == name { displayProfile = nil }
        schedules[name] = nil
        appTriggers[name] = nil
        places[name] = nil
        profiles[name] = nil
        Trigger.allCases.filter { switched[$0] == name }.forEach { settle($0, now: now) }
    }

    // A switch already made for the old choice is undone first, so the new one
    // starts clean (and unplugging restores what the user had).
    mutating func setDisplayProfile(_ name: String?) {
        follow(nil, .display)
        displayProfile = name
    }

    // Hiding or un-keeping an app takes it out of the active profile too.
    mutating func remove(_ bundle: String, from name: String) {
        guard let apps = profiles[name] else { return }
        profiles[name] = apps.filter { $0 != bundle }
    }

    // A kept app joins the active profile too, or keeping it would do nothing there.
    mutating func add(_ bundle: String, to name: String) {
        guard var apps = profiles[name], !apps.contains(bundle) else { return }
        apps.append(bundle)
        profiles[name] = apps.sorted()
    }

    // The layout as a profile shows it: its apps are visible, every other app is
    // hidden, and always-hidden apps stay so. `alsoVisible` shows wherever it is.
    static func applied(_ apps: Set<String>, alsoVisible: Set<String>, to layout: MenuBarLayout) -> MenuBarLayout {
        var layout = layout
        for (bundle, section) in layout.sections {
            if alsoVisible.contains(bundle) {
                layout.sections[bundle] = .visible
            } else if section != .alwaysHidden {
                layout.sections[bundle] = apps.contains(bundle) ? .visible : .hidden
            }
        }
        return layout
    }
}

final class UserDefaultsMenuBarProfilesStore {
    private let defaults: UserDefaults
    private static let profilesKey = "menuBarProfiles"
    // What `active` was when saved. Settings files and versions up to 2.0.2 know
    // no other.
    private static let activeKey = "activeMenuBarProfile"
    private static let displayKey = "displayMenuBarProfile"
    // [name: [start, end]], in minutes since midnight.
    private static let schedulesKey = "menuBarProfileSchedules"
    private static let appTriggersKey = "menuBarProfileApps"
    // [name: [latitude, longitude, radius]].
    private static let placesKey = "menuBarProfilePlaces"
    // [name: place's label], for places that have one.
    private static let placeLabelsKey = "menuBarProfilePlaceLabels"
    private static let chosenKey = "chosenMenuBarProfile"
    // [[trigger, profile]], oldest first.
    private static let switchesKey = "menuBarProfileSwitches"
    private static let switchedKeys: [MenuBarProfiles.Trigger: String] = [
        .display: "displaySwitchedMenuBarProfile", .schedule: "scheduledMenuBarProfile",
        .app: "appMenuBarProfile", .place: "placeMenuBarProfile",
    ]
    private static let scheduleStartKey = "scheduledMenuBarProfileStartDay"
    // Up to 2.0.2: what to go back to after each trigger, "" for no profile.
    private static let beforeKeys: [MenuBarProfiles.Trigger: String] = [
        .display: "menuBarProfileBeforeDisplay", .schedule: "menuBarProfileBeforeSchedule",
        .app: "menuBarProfileBeforeApp", .place: "menuBarProfileBeforePlace",
    ]
    // Everything that describes a switch in progress rather than a choice.
    static let switchKeys = [chosenKey, switchesKey, scheduleStartKey] + switchedKeys.values + beforeKeys.values

    init(defaults: UserDefaults) {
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
            var profiles = MenuBarProfiles(profiles: defaults.dictionary(forKey: Self.profilesKey) as? [String: [String]] ?? [:],
                                           active: defaults.string(forKey: Self.activeKey),
                                           displayProfile: defaults.string(forKey: Self.displayKey),
                                           schedules: schedules,
                                           appTriggers: defaults.dictionary(forKey: Self.appTriggersKey) as? [String: String] ?? [:],
                                           places: places)
            profiles.switched = Self.switchedKeys.compactMapValues(defaults.string(forKey:))
            profiles.scheduleStartDay = defaults.object(forKey: Self.scheduleStartKey) as? Int
            let chosen = defaults.string(forKey: Self.chosenKey)
            var switches = (defaults.array(forKey: Self.switchesKey) as? [[String]])?.compactMap { entry -> MenuBarProfiles.Switch? in
                guard entry.count == 2, let trigger = MenuBarProfiles.Trigger(rawValue: entry[0]) else { return nil }
                return MenuBarProfiles.Switch(trigger: trigger, profile: entry[1])
            }
            let saved = switches.map { $0.last?.profile ?? chosen }
            // It also renames profiles, and moves a trigger to the profile already
            // in use without a link.
            for (index, item) in (switches ?? []).enumerated() where defaults.object(forKey: Self.beforeKeys[item.trigger]!) == nil {
                let isGone = profiles.profiles[item.profile] == nil
                let isDisplay = item.trigger == .display
                let now = isDisplay ? profiles.displayProfile : profiles.switched[item.trigger]
                // Another display profile that isn't in use was picked, not renamed.
                guard let now, now != item.profile, isGone ? !isDisplay || now == profiles.active : !isDisplay && now == saved
                else { continue }
                switches?[index].profile = now
                profiles.switched[item.trigger] = now
            }
            let hasLinks = Self.beforeKeys.values.contains { defaults.object(forKey: $0) != nil }
            let top = switches.map { $0.last?.profile ?? chosen }
            // An older copy that ran since doesn't know these two keys, but it
            // ends switches in the others, and those have really ended.
            let current = (switches ?? []).filter { profiles.switched[$0.trigger] == $0.profile }
            if let top, top == profiles.active, !hasLinks {
                profiles.chosen = chosen
                profiles.switches = current
            } else {
                readSwitchesFromUpTo202(into: &profiles)
                // What the older copy switched from is what this one had saved.
                if let top, !profiles.switches.isEmpty, profiles.chosen == top {
                    let known = Set(profiles.switches.map(\.trigger))
                    profiles.switches = current.filter { !known.contains($0.trigger) } + profiles.switches
                    profiles.chosen = chosen
                }
            }
            // Deleted or renamed by an older copy, or missing from an imported file.
            profiles.switches.removeAll { profiles.profiles[$0.profile] == nil }
            if let chosen = profiles.chosen, profiles.profiles[chosen] == nil { profiles.chosen = nil }
            return profiles
        }
        set {
            defaults.set(newValue.profiles, forKey: Self.profilesKey)
            defaults.set(newValue.active, forKey: Self.activeKey)
            defaults.set(newValue.displayProfile, forKey: Self.displayKey)
            defaults.set(newValue.schedules.mapValues { [$0.start, $0.end] }, forKey: Self.schedulesKey)
            defaults.set(newValue.appTriggers, forKey: Self.appTriggersKey)
            defaults.set(newValue.places.mapValues { [$0.latitude, $0.longitude, $0.radius] }, forKey: Self.placesKey)
            defaults.set(newValue.places.compactMapValues(\.label), forKey: Self.placeLabelsKey)
            defaults.set(newValue.chosen, forKey: Self.chosenKey)
            defaults.set(newValue.switches.map { [$0.trigger.rawValue, $0.profile] }, forKey: Self.switchesKey)
            defaults.set(newValue.scheduleStartDay, forKey: Self.scheduleStartKey)
            for (trigger, key) in Self.switchedKeys {
                defaults.set(newValue.switched[trigger], forKey: key)
            }
            Self.beforeKeys.values.forEach(defaults.removeObject)
        }
    }

    // Follows the "before" links down from the active profile, along the path that
    // uses the most of them. A pick made during a switch left that switch's link
    // behind. If another trigger then wanted the same profile, the links are the
    // same whichever pick came last, so nothing can tell them apart.
    private func readSwitchesFromUpTo202(into profiles: inout MenuBarProfiles) {
        let before = Self.beforeKeys.compactMapValues(defaults.string(forKey:))
        if before[.display] != nil { profiles.switched[.display] = profiles.displayProfile }
        let switched = profiles.switched
        func path(from name: String?, without used: [MenuBarProfiles.Trigger]) -> [MenuBarProfiles.Trigger] {
            guard let name else { return [] }
            var longest: [MenuBarProfiles.Trigger] = []
            for trigger in MenuBarProfiles.Trigger.allCases where !used.contains(trigger) && switched[trigger] == name {
                guard let previous = before[trigger] else { continue }
                let candidate = [trigger] + path(from: previous, without: used + [trigger])
                if candidate.count > longest.count { longest = candidate }
            }
            return longest
        }
        for trigger in path(from: profiles.chosen, without: []) {
            guard let name = switched[trigger] else { break }
            profiles.switches.insert(MenuBarProfiles.Switch(trigger: trigger, profile: name), at: 0)
            profiles.chosen = before[trigger].flatMap { $0.isEmpty ? nil : $0 }
        }
        // A trigger whose profile was already in use saved no link, but still
        // holds it after the one that did ends.
        for trigger in MenuBarProfiles.Trigger.allCases where !profiles.switches.contains(where: { $0.trigger == trigger }) {
            guard let index = profiles.switches.lastIndex(where: { $0.profile == switched[trigger] }) else { continue }
            profiles.switches.insert(MenuBarProfiles.Switch(trigger: trigger, profile: profiles.switches[index].profile), at: index + 1)
        }
    }
}
