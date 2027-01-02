//
//  NativeVisibilityEngine.swift
//  Hidden Bar
//
//  Copyright © 2026 Dwarves Foundation. All rights reserved.
//

#if HIDDENBAR_NATIVE_VISIBILITY
import AppKit

// macOS 27 hiding for the direct (non-App Store) build. Instead of inflating the
// separator, which macOS 27 ejects from the layout once it is too wide (#360),
// this reads which apps the user placed in each section and asks macOS to show
// only the allowed ones through the menu-bar visibility restriction behind
// assessment mode. macOS then hides the rest and reflows the bar itself, so the
// result does not depend on display width, the notch or the frontmost app's menus.
//
// The arrow is the boundary: apps left of it (LTR) are hidden, apps right of it
// stay visible. The regular separator is not needed and is taken out of the
// bar; even at zero width macOS keeps a gap for it. The always-hidden
// separator, when enabled, marks the third section; it shows while that section
// is shown so it can be ⌘-dragged, and is taken out of the bar while the section
// is hidden (collapsed, or expanded with "hide separators" on), where macOS has
// already removed everything it would separate. macOS puts it back where the
// user left it, which is what defines that section.
//
// Limits, all from what macOS 27 exposes:
// - Hiding is per app: an app with several icons hides or shows them together
//   (the most visible section wins).
// - The restriction is assessment (exam) mode's, and macOS applies the rest of
//   that mode while it is held (#437): Now Playing, Live Activities and the
//   capsule naming the app that uses the microphone or camera are hidden
//   whatever the allow-list says (the dot in the screen corner stays), and
//   clicking the clock does not open Notification Center (the trackpad swipe
//   still does). MenuBarAgent accepts two other origins for the same request,
//   and neither helps: userSessionTransition ignores the allow-list and hides
//   nothing, and campoDrag is rejected (measured on 27.0, 26A428). To keep that
//   capsule visible, no restriction is held while a microphone or camera is in
//   use; the bar is whole until capture stops, then hiding resumes.
// - macOS's own items that the allow-list can name (see systemItemsToKeep) are
//   always kept visible: Accessibility cannot tell them apart, so they cannot be
//   mapped to sections. SystemUIServer's legacy Menu Extras (Time Machine...)
//   are the exception: none was observed with a system item identifier, so they
//   are sectioned per bundle instead.
// - Hidden items report stale positions, so only shown ones are read. A collapse
//   from an unrestricted bar reads everything; with "hide separators" a
//   restriction is always held, so a collapse re-reads just the apps it shows
//   and keeps the always-hidden ones' cached section. An app launched while
//   something is hidden stays hidden until an unrestricted read, the same as a
//   new icon landing in the hidden section under the old mechanism.
// - The restriction is assessment mode, which makes macOS ignore the clock, so
//   Notification Center cannot open from it (#410). A click on the clock lifts
//   the restriction for a moment and presses it (MenuBarClock); hidden icons
//   can flash while it is lifted.
final class NativeVisibilityEngine: MenuBarEngine, HiddenSectionPeeking, NewMenuBarAppReporting, PresentationModeProviding, ActiveAppShowing, ProfileApplying, ActivityRevealing, HiddenAppReporting, CommandDragSuspending {
    // System item identifiers to keep visible. Unknown identifiers are ignored,
    // so the range covers items a given Mac does not have. On 27.0, 0-63 resolves
    // to battery, bluetooth, clock, displays, keyboard, volume, wifi,
    // screenMirroring and primaryBentoBox (Control Center).
    static let systemItemsToKeep = Array(0..<64)

    private weak var items: MenuBarItemProvider?
    private let inventory: MenuBarInventoryProviding
    private let visibility: NativeVisibilityProviding
    private let captureActivity: CaptureActivityMonitoring
    private let clock: MenuBarClockProviding
    private let newApps: NewMenuBarAppStore
    var onNewApps: (([String]) -> Void)?
    private let ownBundleIdentifier: String?
    private let itemFrame: (NSStatusItem) -> CGRect?
    private let displays: () -> [MenuBarDisplay]
    private let isLTR: () -> Bool

    private let expandedLength: CGFloat = 20

    // .calibrating stands for "an activation is in flight".
    private(set) var state: MenuBarEngineState = .expanded {
        didSet {
            if state != oldValue { NotificationCenter.default.post(name: .menuBarEngineStateDidChange, object: self) }
        }
    }
    private(set) var layout: MenuBarLayout?
    // Unlike no layout, which is normal once an app has opened: the last try
    // found no place for the arrow or an icon, so nothing hides.
    private(set) var didLastReadFail = false
    // Presentation mode hides icons without a reading, and hands over to an
    // earlier one when it ends, which may go on hiding the always-hidden ones.
    var isStuckOpen: Bool { didLastReadFail && !isPresenting && state != .collapsed && assertion == nil }
    // The hidden section's icons from the last unrestricted read. While peeking
    // they show at the same frames: the bar is anchored on the arrow's side, and
    // only the always-hidden icons, further out, stay hidden.
    private(set) var hiddenItems: [MenuBarInventoryItem] = [] {
        didSet {
            if hiddenItems.count != oldValue.count { NotificationCenter.default.post(name: .menuBarEngineHiddenItemsDidChange, object: self) }
        }
    }
    // With those of apps that quit: a gap beside a busy app's icon tells that it moved.
    private var hiddenIcons: [MenuBarInventoryItem] = []
    // Every item from that read, so hiddenItems can follow a decision about a
    // new or kept app without reading the bar again.
    private var inventoryItems: [MenuBarInventoryItem] = []
    // Of those, the apps that quit since. Kept, for when they're back.
    private var quitApps: Set<String> = []
    // As last given: an app can also quit while the bar is being read.
    private var runningApps: (() -> Set<String>)?
    private(set) var isPeeking = false
    // Presentation mode: no app's icon shows but Tuckaway's own, whatever the
    // sections say. Collapsing and expanding meanwhile only update `state`,
    // which is applied when presentation mode ends.
    private(set) var isPresenting = false {
        didSet {
            if isPresenting != oldValue { NotificationCenter.default.post(name: .menuBarEnginePresentingDidChange, object: self) }
        }
    }
    // Asked for while a collapse was being worked out; applied once it is.
    private var isPresentingPending = false

    private var assertion: NativeVisibilityAssertion?
    // What the held assertion allows besides Hidden Bar, and the generation it was
    // activated in, which stays current while nothing newer is in flight.
    private var assertionBundles: [String] = []
    private var assertionGeneration = 0
    // Bumped whenever a pending activation must no longer win (an expand, a newer
    // activation); a late success is then invalidated straight away.
    private var generation = 0
    // An activation that is never answered would leave the engine calibrating,
    // which ignores every collapse until relaunch; this runs the give-up check.
    private let afterActivationTimeout: (@escaping () -> Void) -> Void
    private var lastUnavailableReason: String?
    // The capture state last acted on, so only a change moves the restriction.
    private var isCaptureActive: Bool

    private var alwaysHiddenEnabled = false
    private var alwaysHiddenSeparatorHidden = false
    private(set) var isCommandDragSuspended = false

    var isHoldingRestriction: Bool {
        assertion != nil || (!isCommandDragSuspended && (activationsInFlight > 0 || isPressingClock || (hidesAlwaysHiddenSection && readsInFlight > 0)))
    }

    init(items: MenuBarItemProvider,
         inventory: MenuBarInventoryProviding = AccessibilityMenuBarInventory(),
         visibility: NativeVisibilityProviding = NativeVisibilityBridge(),
         captureActivity: CaptureActivityMonitoring = CaptureActivityMonitor(),
         clock: MenuBarClockProviding = SystemMenuBarClock(),
         newApps: NewMenuBarAppStore = InMemoryNewMenuBarAppStore(),
         ownBundleIdentifier: String? = Bundle.main.bundleIdentifier,
         itemFrame: @escaping (NSStatusItem) -> CGRect? = {
             guard $0.isVisible, let frame = $0.button?.window?.frame,
                   frame.width > 0, frame.origin != .zero else { return nil }
             return frame
         },
         displays: @escaping () -> [MenuBarDisplay] = MenuBarDisplayInventory.current,
         isLTR: @escaping () -> Bool = { Constant.isUsingLTRLanguage },
         afterActivationTimeout: @escaping (@escaping () -> Void) -> Void = {
             DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: $0)
         }) {
        self.items = items
        self.afterActivationTimeout = afterActivationTimeout
        self.inventory = inventory
        self.visibility = visibility
        self.captureActivity = captureActivity
        self.clock = clock
        self.newApps = newApps
        self.ownBundleIdentifier = ownBundleIdentifier
        self.itemFrame = itemFrame
        self.displays = displays
        self.isLTR = isLTR
        isCaptureActive = captureActivity.isActive
        items.separatorItem.isVisible = false
        captureActivity.onChange = { [weak self] in
            self?.captureActivityDidChange()
        }
    }

    func collapse(completion: @escaping (CollapseResult) -> Void) {
        let wasSuspended = isCommandDragSuspended
        isCommandDragSuspended = false
        if isPresenting {
            state = .collapsed
            return completion(.collapsed)
        }
        switch state {
        case .collapsed where !wasSuspended:
            endPeek()
            return completion(.collapsed)
        case .calibrating:
            // The activation in flight answers the request that started it.
            return
        case .collapsed, .expanded, .unavailable:
            break
        }
        if !hidesAlwaysHiddenSection {
            setSeparatorsVisible(true)
        }

        guard visibility.isAvailable else {
            logUnavailableOnce("the native menu-bar visibility API is not available in this build or on this macOS")
            state = .unavailable
            return completion(.unavailable)
        }
        guard inventory.isAuthorized else {
            // Without Accessibility the sections cannot be read, and guessing would
            // hide icons the user kept visible. Not latched: it works as soon as
            // the permission is granted.
            inventory.requestAuthorization()
            logUnavailableOnce("Accessibility permission is needed to read the menu-bar sections")
            return completion(.unavailable)
        }
        state = .calibrating
        visibleAppsChangedDuringCollapse = false
        withLayout(refreshingShownApps: true) { [weak self] layout in
            guard let self = self else { return }
            guard let layout = layout else {
                self.logUnavailableOnce("the arrow's position cannot be read yet")
                self.visibleAppsChangedDuringCollapse = false
                self.state = .expanded
                completion(.unavailable)
                return self.applyPendingPresentation()
            }
            self.activate(allowing: layout.bundles(in: [.visible])) { [weak self] succeeded in
                guard let self = self else { return }
                self.state = succeeded ? .collapsed : .expanded
                if succeeded, self.assertion != nil || self.hidesAlwaysHiddenSection {
                    self.setSeparatorsVisible(false)
                }
                completion(succeeded ? .collapsed : .unavailable)
                self.applyPendingPresentation()
                if self.visibleAppsChangedDuringCollapse {
                    self.visibleAppsChangedDuringCollapse = false
                    // The completion may have expanded the bar (an external display).
                    if self.state == .collapsed, !self.isPresenting, let layout = self.effectiveLayout {
                        self.activate(allowing: layout.bundles(in: [.visible])) { _ in }
                    }
                }
            }
        }
    }

    func expand() {
        state = .expanded
        isPeeking = false
        visibleAppsChangedDuringCollapse = false
        // Presentation mode asked for during a collapse this expand cancels.
        applyPendingPresentation()
        if isPresenting { return }
        applyExpandedPresentation()
    }

    // Shows the hidden section while staying collapsed, for the separate bar to
    // capture it or to click one of its icons. The cached layout still holds:
    // sections only change by ⌘-dragging, which needs an expanded bar.
    func peekHiddenSection(completion: @escaping (Bool) -> Void) {
        guard state == .collapsed, !isPresenting, !isCommandDragSuspended, let layout = effectiveLayout else { return completion(false) }
        isPeeking = true
        activate(allowing: layout.bundles(in: [.visible, .hidden]), completion: completion)
    }

    func endPeek() {
        guard isPeeking else { return }
        isPeeking = false
        guard state == .collapsed, !isPresenting, !isCommandDragSuspended, let layout = effectiveLayout else { return }
        activate(allowing: layout.bundles(in: [.visible])) { _ in }
    }

    func suspendRestrictionForCommandDrag() {
        guard !isPresenting else { return }
        isCommandDragSuspended = true
        isPeeking = false
        if state == .calibrating { state = .expanded }
        revealAll()
    }

    func resumeRestrictionAfterCommandDrag() {
        guard isCommandDragSuspended else { return }
        isCommandDragSuspended = false
        restorePresentation()
    }

    private var isHiddenSectionShowing: Bool {
        isPeeking || (state == .expanded && !isPresenting)
    }

    func refreshHiddenItemFrames(listed: [MenuBarInventoryItem] = [], completion: @escaping ([MenuBarInventoryItem]) -> Void) {
        let current = Set(hiddenIcons.compactMap(\.bundleIdentifier))
        // Also the hidden apps that had no icon the last time.
        let hidden = current.union(effectiveLayout?.bundles(in: [.hidden]) ?? [])
        // Always Hidden doesn't show with the hidden section.
        let shownSince = Set(listed.compactMap(\.bundleIdentifier)).subtracting(hidden)
            .subtracting(effectiveLayout?.bundles(in: [.alwaysHidden]) ?? [])
        func isShownSince(_ item: MenuBarInventoryItem) -> Bool { item.bundleIdentifier.map(shownSince.contains) ?? false }
        let bundles = hidden.union(shownSince)
        // The list may change while the apps are asked, which can take a second.
        let before = hiddenIcons
        guard isHiddenSectionShowing, !bundles.isEmpty else { return completion(hiddenItems) }
        inventory.snapshot(of: bundles) { [weak self] items in
            guard let self else { return }
            let answered = items.filter(\.hasIcon)
            let unreadable = Self.unreadable(items)
            guard self.isHiddenSectionShowing, !answered.isEmpty || !unreadable.isEmpty else {
                // Without any icon the menu bar isn't showing, or their apps quit. The
                // list stays, but there is nothing to click.
                return completion(self.isHiddenSectionShowing ? [] : self.hiddenItems + listed.filter(isShownSince))
            }
            // Each beside the icons of the same list: the other one is older or newer.
            // An icon both have in the same place must hold in both, or none of its
            // app's does: one of two can't be told from the other.
            let listedPlaces = self.places(of: unreadable, in: listed, asked: bundles, besides: answered)
            let doubtful = Set(before.filter { listed.contains($0) && !listedPlaces.contains($0) }.compactMap(\.bundleIdentifier))
            let places = self.places(of: unreadable, in: before, asked: bundles, besides: answered)
                .filter { item in !(item.bundleIdentifier.map(doubtful.contains) ?? false) } + listedPlaces.filter(isShownSince)
            guard !answered.isEmpty else { return completion(places) }
            let fresh = (places
                         + answered.filter { item in !(item.bundleIdentifier.map(unreadable.contains) ?? false) })
                .sorted { $0.frame.minX < $1.frame.minX }
            // A list made meanwhile (another profile, an app shown for now) stays, but a
            // click asked for these icons and needs where they are.
            if Set(self.hiddenIcons.compactMap(\.bundleIdentifier)) == current {
                let shown = Set(self.effectiveLayout?.bundles(in: [.visible]) ?? [])
                self.hiddenIcons = fresh.filter { item in
                    !isShownSince(item) && !(item.bundleIdentifier.map(shown.contains) ?? false)
                }
            }
            // One can quit right after it answered.
            self.quitApps = self.findQuitApps()
            self.listRunningApps()
            completion(fresh.filter { item in !(item.bundleIdentifier.map(self.quitApps.contains) ?? false) })
        }
    }

    // Presentation mode is meant for screen sharing, so unlike the other states it
    // holds its restriction while a camera or microphone is in use (the dot in
    // the screen corner still shows).
    func setPresenting(_ presenting: Bool) {
        // Starting it now would supersede the collapse in flight, whose answer
        // would then never arrive and leave the engine calibrating.
        if state == .calibrating && presenting && !isPresenting {
            isPresentingPending = true
            return
        }
        isPresentingPending = false
        guard presenting != isPresenting else { return }
        isPresenting = presenting
        isPeeking = false
        if presenting {
            isCommandDragSuspended = false
            guard visibility.isAvailable else { return }
            setSeparatorsVisible(false)
            activate(allowing: []) { _ in }
        } else {
            switch state {
            case .collapsed:
                guard let layout = effectiveLayout else {
                    state = .expanded
                    return revealAll()
                }
                activate(allowing: layout.bundles(in: [.visible])) { _ in }
            case .expanded:
                // If the bar changed meanwhile there is no layout to go by, and
                // this shows everything; the controller hides the always-hidden
                // section again once things settle.
                applyExpandedPresentation()
            case .calibrating, .unavailable:
                revealAll()
            }
        }
    }

    private func applyPendingPresentation() {
        guard isPresentingPending else { return }
        isPresentingPending = false
        setPresenting(true)
    }

    // Kept apps, and new ones not decided on yet: both show whatever their icon's place.
    var keptVisibleApps: Set<String> {
        newApps.tracker.kept.union(newApps.tracker.pending)
    }

    // Always Hidden included, and not only those hidden just now: the icon of the
    // app in use may show for as long as it is.
    var hidableIconCount: Int {
        guard let effective = effectiveLayout(includingShownForNow: false) else { return 0 }
        return inventoryItems.filter { item in
            item.hasIcon && item.bundleIdentifier.map { [.hidden, .alwaysHidden].contains(effective.sections[$0]) } ?? false
        }.count
    }

    private func refreshHiddenItems() {
        guard let effective = effectiveLayout else { return }
        hiddenIcons = inventoryItems.filter { item in
            item.hasIcon && item.bundleIdentifier.map { effective.sections[$0] == .hidden } ?? false
        }
        listRunningApps()
    }

    private func listRunningApps() {
        hiddenItems = hiddenIcons.filter { item in !(item.bundleIdentifier.map(quitApps.contains) ?? false) }
    }

    private func findQuitApps() -> Set<String> {
        let known = Set((inventoryItems + hiddenIcons).compactMap(\.bundleIdentifier))
        guard !known.isEmpty, let running = runningApps?() else { return [] }
        return known.subtracting(running)
    }

    func leaveOutQuitApps(running: @escaping () -> Set<String>) {
        runningApps = running
        let quit = findQuitApps()
        guard quit != quitApps else { return }
        // One whose icon was asked for while it was gone waits for the next time: the
        // icons beside it have moved into its old place, where a pick would find them.
        quitApps = quit
        listRunningApps()
    }

    // The user chose for a new app, or moved a kept one in Menu Bar Items.
    // While collapsed the restriction is redone right away.
    func resolveNewApp(_ bundle: String, keepVisible: Bool) {
        changeVisibleApps {
            newApps.tracker.resolve(bundle, keepVisible: keepVisible)
            unreadNewApps.remove(bundle)
        }
    }

    // The sections as arranged, with kept apps and new ones the user hasn't
    // decided on yet visible.
    private var effectiveLayout: MenuBarLayout? {
        effectiveLayout(includingShownForNow: true)
    }

    private func effectiveLayout(includingShownForNow: Bool) -> MenuBarLayout? {
        layout.map { layout in
            var effective: MenuBarLayout
            if let profileApps {
                // New apps nobody has decided on yet still show, as without a profile.
                // So do its kept ones, wherever their icons are.
                let alsoVisible = newApps.tracker.pending.union(unreadNewApps).union(newApps.tracker.kept.intersection(profileApps))
                effective = MenuBarProfiles.applied(profileApps, alsoVisible: alsoVisible, to: layout)
            } else {
                effective = newApps.tracker.applied(to: layout)
            }
            // An app the user put in Always Hidden stays there.
            if includingShownForNow {
                for bundle in revealedApps.union(activeApp.map { [$0] } ?? []) where effective.sections[bundle] == .hidden {
                    effective.sections[bundle] = .visible
                }
            }
            return effective
        }
    }

    private var activeApp: String?
    // The last layout read from a bar that was showing; `layout` is dropped
    // whenever the bar may have changed.
    private var lastShownLayout: MenuBarLayout?
    private var revealedApps: Set<String> = []
    // New ones that didn't answer the last read: shown until they can be asked about.
    private var unreadNewApps: Set<String> = []
    // Hidden when last read, but not answering since, so they show; with the
    // section they were in.
    private var hangingHiddenApps: [String: MenuBarSection] = [:]
    private var visibleAppsChangedDuringCollapse = false
    private var activationsInFlight = 0
    private var isPressingClock = false
    private var readsInFlight = 0
    // The `generation` of the last read, and of the last one that found where the
    // icons are.
    private var readGeneration = 0
    private var landedGeneration = 0
    // Called once none is in flight, with whether the last one did.
    private var afterReads: [(Bool) -> Void] = []
    // The active profile's apps; nil when the arrow's layout decides.
    private var profileApps: Set<String>?

    // Also an app that opened since: whatever isn't allowed is out of the bar.
    func isHiding(_ bundle: String) -> Bool {
        assertion != nil && bundle != ownBundleIdentifier && !assertionBundles.contains(bundle)
            && !MenuBarLayoutResolver.systemItemOwners.contains(bundle)
    }

    func hasCachedSection(for bundle: String) -> Bool {
        layout?.sections[bundle] != nil
    }

    var appsWatchedForActivity: Set<String> {
        // Also those without an icon to list: one may show up or widen.
        Set(hiddenItems.compactMap(\.bundleIdentifier)).union(effectiveLayout?.bundles(in: [.hidden]) ?? [])
    }

    func setRevealedApps(_ bundles: Set<String>) {
        guard bundles != revealedApps else { return }
        changeVisibleApps { revealedApps = bundles }
    }

    func setActiveApp(_ bundle: String?) {
        guard bundle != activeApp else { return }
        changeVisibleApps { activeApp = bundle }
    }

    // What a profile saved now would keep: read fresh while the bar is shown
    // (icons may have moved since the last read), without the app that's only
    // shown for being in front. Nil while a collapse is being applied, when
    // something else needed the bar during the read, or when nothing could be read.
    func readVisibleApps(completion: @escaping ([String]?) -> Void) {
        let waitForReads: () -> Void = { [weak self] in
            self?.afterReads.append { [weak self] landed in
                completion(landed ? self?.visibleAppsToSave : nil)
            }
        }
        // One already going, if nothing has superseded it, is as fresh, and what
        // it's for would be lost.
        if readsInFlight > 0 && generation == readGeneration { return waitForReads() }
        guard state != .calibrating else { return completion(nil) }
        // A fresh read would supersede an activation or clock press in flight, and
        // a hidden bar can't be read.
        guard assertion == nil || state == .expanded, activationsInFlight == 0, !isPressingClock else {
            return completion(visibleAppsToSave)
        }
        // If another read superseded this one, its answer is as good.
        withLayout(refreshingShownApps: true, superseded: waitForReads) { [weak self] layout in
            completion(layout == nil ? nil : self?.visibleAppsToSave)
        }
    }

    // Without new apps that didn't answer, which may have no icon at all, and
    // hidden ones that only show because they didn't, unless the user already
    // chose to show them.
    private var visibleAppsToSave: [String]? {
        let unknown = unreadNewApps.union(hangingHiddenApps.keys).subtracting(profileApps ?? newApps.tracker.kept)
        let apps = effectiveLayout(includingShownForNow: false)?.bundles(in: [.visible]).filter { !unknown.contains($0) }
        return apps?.isEmpty == false ? apps : nil
    }

    func setProfile(_ apps: Set<String>?) {
        guard apps != profileApps else { return }
        changeVisibleApps { profileApps = apps }
    }

    // While collapsed the restriction is redone, but only when the effect
    // changes: an app that's visible anyway, or not in the bar, needs nothing.
    private func changeVisibleApps(_ change: () -> Void) {
        let before = effectiveLayout?.bundles(in: [.visible])
        change()
        refreshHiddenItems()
        // A collapse in flight already chose its list; redo it once it lands.
        if state == .calibrating {
            visibleAppsChangedDuringCollapse = true
            return
        }
        guard state == .collapsed, !isPeeking, !isPresenting, !isCommandDragSuspended, !isPressingClock,
              let layout = effectiveLayout,
              layout.bundles(in: [.visible]) != before else { return }
        activate(allowing: layout.bundles(in: [.visible])) { _ in }
    }

    func updateAlwaysHiddenSection(enabled: Bool, separatorHidden: Bool) {
        if alwaysHiddenEnabled && !enabled {
            // Without its separator the section is part of the hidden one. The
            // cached layout has to say so too: it stands in until the next full
            // read, and would keep these icons out of every way to show them.
            layout?.mergeAlwaysHiddenIntoHidden()
            lastShownLayout?.mergeAlwaysHiddenIntoHidden()
            refreshHiddenItems()
        }
        alwaysHiddenEnabled = enabled
        alwaysHiddenSeparatorHidden = separatorHidden
        if isPresenting { return setSeparatorsVisible(false) }
        switch state {
        case .collapsed:
            // A separator created while collapsed arrives visible.
            setSeparatorsVisible(false)
        case .expanded:
            applyExpandedPresentation()
        case .calibrating, .unavailable:
            setSeparatorsVisible(true)
        }
    }

    private var hidesAlwaysHiddenSection: Bool {
        return alwaysHiddenEnabled && alwaysHiddenSeparatorHidden
    }

    // A native visibility assertion is global, while AppKit may hand us the arrow
    // frame from any connected screen. On a display or workspace change there is
    // no safe cached answer: release the restriction and wait for the next fresh
    // expanded snapshot instead of hiding an icon from the wrong side.
    func invalidateLayout() {
        layout = nil
        visibleAppsChangedDuringCollapse = false
        // Presentation mode's allow-list doesn't depend on the layout, so it
        // keeps hiding; the state is re-read when it ends.
        if isPresenting {
            return
        }
        if assertion != nil {
            releaseAssertion()
            state = .expanded
            setSeparatorsVisible(true)
            NSLog("NativeVisibility: released restriction while menu-bar layout is changing")
        } else {
            // Nothing held, but a read, an activation or a clock press may be in
            // flight with the old layout; drop it. Collapsed with nothing held
            // (a clock press) or mid-collapse, the bar is effectively expanded.
            generation += 1
            isPressingClock = false
            if state == .calibrating || (state == .collapsed && !captureActivity.isActive) {
                state = .expanded
                setSeparatorsVisible(true)
            }
        }
        applyPendingPresentation()
    }

    // Expanded shows the hidden section; the always-hidden section stays hidden
    // while "hide separators" is on, otherwise everything is revealed by dropping
    // the restriction altogether. Its separator goes and comes back with it, only
    // once the icons are hidden, so it never disappears on its own.
    private func applyExpandedPresentation() {
        guard !isCommandDragSuspended, hidesAlwaysHiddenSection, visibility.isAvailable, inventory.isAuthorized else {
            return revealAll()
        }
        withLayout { [weak self] layout in
            guard let self = self else { return }
            guard let layout = layout else {
                return self.revealAll()
            }
            self.activate(allowing: layout.bundles(in: [.visible, .hidden])) { [weak self] succeeded in
                self?.setSeparatorsVisible(!succeeded)
            }
        }
    }

    private func revealAll() {
        releaseAssertion()
        setSeparatorsVisible(true)
    }

    // The sections as the user arranged them. Read fresh only from an
    // unrestricted bar; while a restriction is active the cached ones stand in.
    // Superseded by any later expand or activation, like an activation is.
    private func withLayout(refreshingShownApps: Bool = false, superseded: @escaping () -> Void = {}, _ body: @escaping (MenuBarLayout?) -> Void) {
        if assertion != nil {
            // Nothing but a read since: that one gives way to this.
            guard refreshingShownApps, layout != nil, generation == assertionGeneration || generation == readGeneration else {
                return body(effectiveLayout)
            }
            return refreshShownApps(superseded: superseded, body)
        }
        guard let arrow = items?.toggleItem,
              let boundary = itemFrame(arrow) else {
            didLastReadFail = true
            return body(nil)
        }
        let alwaysHiddenFrame = alwaysHiddenEnabled
            ? items?.alwaysHiddenItem.flatMap { $0.isVisible ? itemFrame($0) : nil }
            : nil
        let isLTR = self.isLTR()
        read(with: inventory.snapshot, superseded: superseded) { [weak self] inventory in
            guard let self = self else { return false }
            self.didLastReadFail = true
            // Read while the bar wasn't showing, every app looks iconless and
            // would be hidden. The last real read is the better guess; a new
            // app is found on the next one.
            if self.inventory.lastSnapshotMissedMenuBar {
                NSLog("NativeVisibility: the menu bar isn't showing; keeping the last layout")
                guard let last = self.lastShownLayout else {
                    body(nil)
                    return false
                }
                self.layout = last
                self.didLastReadFail = false
                // A profile may have changed while there was no layout.
                self.refreshHiddenItems()
                body(self.effectiveLayout ?? last)
                return true
            }
            let displaySnapshot = self.displays()
            let layout = MenuBarLayoutResolver.resolve(inventory: inventory,
                                                       separatorFrame: boundary,
                                                       alwaysHiddenSeparatorFrame: alwaysHiddenFrame,
                                                       displays: displaySnapshot,
                                                       isLTR: isLTR,
                                                       excludingBundle: self.ownBundleIdentifier)
            guard let layout = layout else {
                NSLog("NativeVisibility: layout is incomplete for the connected displays; leaving the bar expanded")
                body(nil)
                return false
            }
            let resolved: MenuBarLayout
            if self.alwaysHiddenEnabled, alwaysHiddenFrame == nil, let previous = self.lastShownLayout {
                // When the always-hidden separator is out of the bar (e.g. "hide
                // separators" is on while recovering from capture), keep known
                // always-hidden apps in their section instead of demoting them.
                var sections = layout.sections
                for (bundle, section) in sections
                where section == .hidden && (self.hangingHiddenApps[bundle] ?? previous.sections[bundle]) == .alwaysHidden {
                    sections[bundle] = .alwaysHidden
                }
                resolved = MenuBarLayout(sections: sections)
            } else {
                resolved = layout
            }
            NSLog("NativeVisibility: arrow at x=\(boundary.midX); visible \(resolved.bundles(in: [.visible])), hidden \(resolved.bundles(in: [.hidden])), always hidden \(resolved.bundles(in: [.alwaysHidden]))")
            let unreadable = Self.unreadable(inventory)
            var hanging = (self.lastShownLayout?.sections ?? [:]).filter { $0.value != .visible }
            hanging.merge(self.hangingHiddenApps) { $1 }
            self.hangingHiddenApps = hanging.filter { unreadable.contains($0.key) }
            self.layout = resolved
            self.didLastReadFail = false
            self.lastShownLayout = resolved
            let found = self.newApps.tracker.observe(resolved, unreadable: unreadable)
            self.unreadNewApps = unreadable.subtracting(self.newApps.tracker.known ?? [])
            // The same layout every other path uses: kept and new apps, the
            // active profile and the frontmost app.
            let effective = self.effectiveLayout ?? resolved
            self.inventoryItems = inventory
            self.quitApps = self.findQuitApps()
            self.refreshHiddenItems()
            if !found.isEmpty {
                NSLog("NativeVisibility: keeping new menu-bar apps visible: \(found)")
            }
            self.reportUndecidedApps(in: resolved)
            body(effective)
            return true
        }
    }

    // Every undecided app that is in the bar, so one found before a relaunch is
    // still asked about.
    private func reportUndecidedApps(in layout: MenuBarLayout) {
        let undecided = newApps.tracker.pending.filter { layout.sections[$0] != nil }.sorted()
        if !undecided.isEmpty {
            onNewApps?(undecided)
        }
    }

    func reportUndecidedApps(among bundles: Set<String>) {
        guard var layout else { return }
        layout.sections = layout.sections.filter { bundles.contains($0.key) }
        reportUndecidedApps(in: layout)
    }

    private static func unreadable(_ inventory: [MenuBarInventoryItem]) -> Set<String> {
        Set(inventory.filter(\.isUnreadable).compactMap(\.bundleIdentifier))
    }

    // A busy app's icons are where they were, unless another icon is there now or
    // the bar shifted: a click would go to something else. Only the apps that were
    // asked can tell: any other would look gone.
    private func places(of busy: Set<String>, in old: [MenuBarInventoryItem], asked: Set<String>,
                        besides answered: [MenuBarInventoryItem]) -> [MenuBarInventoryItem] {
        guard !busy.isEmpty else { return [] }
        func isBusy(_ item: MenuBarInventoryItem) -> Bool { item.bundleIdentifier.map(busy.contains) ?? false }
        let icons = old.filter { item in item.hasIcon && item.bundleIdentifier.map(asked.contains) ?? false }
        let others = icons.filter { !isBusy($0) }
        let isLTR = self.isLTR()
        let displays = self.displays()
        func display(_ item: MenuBarInventoryItem) -> String? {
            displays.first { $0.accessibilityFrame.contains(CGPoint(x: item.frame.midX, y: item.frame.midY)) }?.identifier
        }
        let moved = Set(icons.filter { item in
            isBusy(item) && (answered.contains { $0.hasIcon && ($0.covers(item) || item.covers($0)) }
                || Self.hasShifted(item, besides: others.filter { display($0) == display(item) },
                                   now: answered, before: others, isLTR: isLTR))
        }.map(\.bundleIdentifier))
        return icons.filter { isBusy($0) && !moved.contains($0.bundleIdentifier) }
    }

    // The bar is anchored on the arrow's side, so the next icon that way tells: if
    // the edge facing `item` moved, or that icon is gone, so did `item`. Without one
    // there, the next icon on the other side, unless it's gone.
    private static func hasShifted(_ item: MenuBarInventoryItem, besides others: [MenuBarInventoryItem],
                                   now: [MenuBarInventoryItem], before: [MenuBarInventoryItem], isLTR: Bool) -> Bool {
        let right = others.filter { $0.frame.midX > item.frame.midX }.min { $0.frame.minX < $1.frame.minX }
        let left = others.filter { $0.frame.midX <= item.frame.midX }.max { $0.frame.maxX < $1.frame.maxX }
        guard let neighbour = (isLTR ? right : left) ?? right ?? left else { return false }
        guard let current = MenuBarStripGeometry.counterpart(of: neighbour, among: now, in: before) else {
            return neighbour == (isLTR ? right : left)
        }
        let shift = neighbour == right ? current.frame.minX - neighbour.frame.minX : current.frame.maxX - neighbour.frame.maxX
        return abs(shift) > 1
    }

    // Reads the bar. Anything that changes it meanwhile supersedes the read, and
    // so does another one. `landed` returns whether it found where the icons are.
    private func read(with snapshot: (@escaping ([MenuBarInventoryItem]) -> Void) -> Void,
                      superseded: @escaping () -> Void, landed: @escaping ([MenuBarInventoryItem]) -> Bool) {
        generation += 1
        let generation = self.generation
        readGeneration = generation
        readsInFlight += 1
        snapshot { [weak self] items in
            guard let self else { return }
            self.readsInFlight -= 1
            if generation == self.generation {
                if landed(items) { self.landedGeneration = generation }
            } else {
                superseded()
            }
            guard self.readsInFlight == 0 else { return }
            let waiting = self.afterReads
            let hasLanded = self.landedGeneration == self.readGeneration
            self.afterReads = []
            waiting.forEach { $0(hasLanded) }
        }
    }

    // With "hide separators" on a restriction is held even while expanded, so
    // the bar was never read again and icons ⌘-dragged since kept their old
    // section. The apps the held restriction shows report live frames, so
    // those are re-read and re-sectioned; the hidden ones (always hidden) keep
    // their cached section, and so does one too busy to answer. Apps launched
    // meanwhile are hidden by that restriction and still wait for an
    // unrestricted read, but one that didn't answer that is shown, and is found
    // here once it does. If the read can't be resolved, the cached layout
    // stands, as before.
    private func refreshShownApps(superseded: @escaping () -> Void, _ body: @escaping (MenuBarLayout?) -> Void) {
        guard let arrow = items?.toggleItem, let boundary = itemFrame(arrow) else { return body(effectiveLayout) }
        let shown = Set(assertionBundles)
        let isLTR = self.isLTR()
        read(with: { self.inventory.snapshot(of: shown, completion: $0) }, superseded: superseded) { [weak self] items in
            guard let self = self else { return false }
            // Reading changed nothing: the held restriction is still the latest.
            self.assertionGeneration = self.generation
            let live = items.filter { item in item.bundleIdentifier.map(shown.contains) ?? false }
            // In a full-screen Space no app has an icon, which says nothing about
            // where they are.
            // The always-hidden separator is out of the bar with its section, so the
            // place of its window says nothing.
            if live.contains(where: \.hasIcon),
               let fresh = MenuBarLayoutResolver.resolve(inventory: live,
                                                         separatorFrame: boundary,
                                                         alwaysHiddenSeparatorFrame: nil,
                                                         displays: self.displays(),
                                                         isLTR: isLTR,
                                                         excludingBundle: self.ownBundleIdentifier),
               var layout = self.layout {
                let unreadable = Self.unreadable(live)
                for (bundle, section) in fresh.sections where !unreadable.contains(bundle) || layout.sections[bundle] == nil {
                    // One that shows out of it (a kept app, or one that hung) is still in it.
                    let before = self.hangingHiddenApps[bundle] ?? layout.sections[bundle]
                    layout.sections[bundle] = section == .hidden && before == .alwaysHidden ? .alwaysHidden : section
                }
                self.layout = layout
                self.didLastReadFail = false
                self.lastShownLayout = layout
                let answered = live.filter { item in !(item.bundleIdentifier.map(unreadable.contains) ?? false) }
                self.inventoryItems = self.inventoryItems.filter { item in
                    !(item.bundleIdentifier.map(shown.contains) ?? false)
                } + self.places(of: unreadable, in: self.inventoryItems, asked: shown, besides: answered) + answered
                let found = self.newApps.tracker.observe(fresh, unreadable: unreadable)
                self.unreadNewApps.subtract(self.newApps.tracker.known ?? [])
                answered.compactMap(\.bundleIdentifier).forEach { self.hangingHiddenApps[$0] = nil }
                self.quitApps = self.findQuitApps()
                self.refreshHiddenItems()
                if !found.isEmpty { self.reportUndecidedApps(in: layout) }
            }
            body(self.effectiveLayout)
            return true
        }
    }

    // Activates the new restriction before dropping the old one, so switching
    // between collapsed and expanded never flashes the whole bar visible.
    // While a microphone or camera is in use nothing is activated, but the
    // request still succeeds: the bar keeps the state the user asked for and the
    // restriction follows once capture stops.
    private func activate(allowing bundles: [String], completion: @escaping (Bool) -> Void) {
        generation += 1
        let generation = self.generation
        guard !captureActivity.isActive || isPresenting else {
            dropAssertionForCapture()
            return completion(true)
        }
        let allowed = (ownBundleIdentifier.map { [$0] } ?? []) + bundles
        var answered = false
        activationsInFlight += 1
        afterActivationTimeout { [weak self] in
            guard let self = self, !answered else { return }
            answered = true
            self.activationsInFlight -= 1
            guard generation == self.generation else { return }
            NSLog("NativeVisibility: activation timed out")
            // A late answer is now stale (failing bumps the generation) and is
            // invalidated when it arrives.
            self.didFailToActivate()
            completion(false)
        }
        visibility.activate(allowedSystemItems: Self.systemItemsToKeep,
                            allowedBundleIdentifiers: allowed) { [weak self] result in
            let timedOut = answered
            answered = true
            if !timedOut { self?.activationsInFlight -= 1 }
            guard let self = self, !timedOut, generation == self.generation else {
                if case .success(let stale) = result { stale.invalidate() }
                return
            }
            switch result {
            case .success(let newAssertion) where self.captureActivity.isActive && !self.isPresenting:
                // Capture started while this was in flight.
                newAssertion.invalidate()
                self.dropAssertionForCapture()
                completion(true)
            case .success(let newAssertion):
                let old = self.assertion
                self.assertion = newAssertion
                self.assertionBundles = bundles
                self.assertionGeneration = generation
                old?.invalidate()
                self.watchClock()
                completion(true)
            case .failure(let error):
                NSLog("NativeVisibility: activation failed: \(error.localizedDescription)")
                self.didFailToActivate()
                completion(false)
            }
        }
    }

    // Fail open: never leave icons hidden after an error or a timeout, and never
    // keep an older restriction that no longer matches what was asked. A
    // collapse's own completion sets its state; other callers (peeks, profile
    // and app changes, the clock) leave the bar collapsed in name only, so it
    // reads as expanded and the next collapse hides again.
    private func didFailToActivate() {
        releaseAssertion()
        isPresenting = false
        isPeeking = false
        if state == .collapsed {
            state = .expanded
            setSeparatorsVisible(true)
        }
    }

    // The always-hidden separator is taken out of the bar while its section is
    // hidden; a zero-width item would still be there and clickable.
    private func setSeparatorsVisible(_ visible: Bool) {
        items?.separatorItem.isVisible = false
        let shown = visible && alwaysHiddenEnabled
        items?.alwaysHiddenItem?.length = shown ? expandedLength : 0
        items?.alwaysHiddenItem?.isVisible = shown
    }

    // Any arrangement works: whatever sits left of the arrow is the hidden section.
    var isArrangementValid: Bool {
        return true
    }

    var isAlwaysHiddenSeparatorPlaced: Bool {
        return MenuBarOrder.isItem(items?.alwaysHiddenItem, onHiddenSideOf: items?.toggleItem)
    }

    private func releaseAssertion() {
        generation += 1
        assertion?.invalidate()
        assertion = nil
        watchClock()
    }

    // Any held restriction, collapsed or expanded with the always-hidden section
    // hidden, stops the clock from opening Notification Center.
    private func watchClock() {
        clock.onClick = assertion == nil ? nil : { [weak self] location in
            self?.openNotificationCenter(from: location)
        }
    }

    // macOS ignores the clock while a restriction is held, so lift it just long
    // enough for a press to land, then put the same one back. The panel stays
    // open under the restriction; hidden icons can show for a moment.
    private func openNotificationCenter(from location: CGPoint) {
        // Not while an activation or a section read is in flight: lifting now
        // would cancel it, and a cancelled collapse never reports back.
        guard assertion != nil, generation == assertionGeneration else { return }
        NSLog("NativeVisibility: lifting the restriction for a click on the clock")
        let bundles = assertionBundles
        releaseAssertion()
        let generation = self.generation
        isPressingClock = true
        clock.press(at: location) { [weak self] in
            self?.isPressingClock = false
            // An expand or collapse meanwhile already applied what the user wants.
            guard let self = self, generation == self.generation else { return }
            let allowed: [String]
            if self.isPresenting {
                allowed = []
            } else if self.state == .collapsed, self.isPeeking {
                allowed = self.effectiveLayout?.bundles(in: [.visible, .hidden]) ?? bundles
            } else if self.state == .collapsed {
                allowed = self.effectiveLayout?.bundles(in: [.visible]) ?? bundles
            } else if self.state == .expanded, self.hidesAlwaysHiddenSection {
                allowed = self.effectiveLayout?.bundles(in: [.visible, .hidden]) ?? bundles
            } else {
                allowed = bundles
            }
            self.activate(allowing: allowed) { _ in }
        }
    }

    // Unlike releaseAssertion, an activation in flight is not superseded: it
    // still answers the collapse that started it, and drops its own result
    // because capture is active.
    private func dropAssertionForCapture() {
        assertion?.invalidate()
        assertion = nil
        watchClock()
        if !hidesAlwaysHiddenSection {
            setSeparatorsVisible(true)
        }
        // The notice of a short recording can come after it ended, and then
        // looks like no change; its end has to put the restriction back.
        isCaptureActive = true
    }

    private func captureActivityDidChange() {
        let isActive = captureActivity.isActive
        guard isActive != isCaptureActive else { return }
        isCaptureActive = isActive
        if isActive {
            if isPresenting { return }
            NSLog("NativeVisibility: a microphone or camera is in use; showing the whole menu bar until it stops")
            dropAssertionForCapture()
        } else {
            NSLog("NativeVisibility: capture stopped; hiding again")
            restorePresentation()
        }
    }

    // Re-applies the current state from a fresh read of the bar, which nothing
    // restricts at this point. A failure leaves the bar whole (fail open).
    private func restorePresentation() {
        if isPresenting {
            return activate(allowing: []) { _ in }
        }
        guard !isCommandDragSuspended else { return }
        switch state {
        case .collapsed:
            withLayout { [weak self] layout in
                guard let self = self else { return }
                guard let layout = layout else {
                    self.isPeeking = false
                    self.state = .expanded
                    return self.setSeparatorsVisible(true)
                }
                self.activate(allowing: layout.bundles(in: self.isPeeking ? [.visible, .hidden] : [.visible])) { [weak self] succeeded in
                    guard let self else { return }
                    if succeeded {
                        if self.assertion != nil || self.hidesAlwaysHiddenSection {
                            self.setSeparatorsVisible(false)
                        }
                    } else {
                        self.isPeeking = false
                        self.state = .expanded
                        self.setSeparatorsVisible(true)
                    }
                }
            }
        case .expanded:
            applyExpandedPresentation()
        case .calibrating, .unavailable:
            // An activation in flight checks capture itself; unavailable holds nothing.
            break
        }
    }

    // Logged when the reason changes, so a retried collapse does not spam.
    private func logUnavailableOnce(_ reason: String) {
        guard reason != lastUnavailableReason else { return }
        lastUnavailableReason = reason
        NSLog("NativeVisibility: hiding unavailable: \(reason)")
    }
}
#endif
