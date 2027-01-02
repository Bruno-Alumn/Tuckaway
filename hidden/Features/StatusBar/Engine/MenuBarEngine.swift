//
//  MenuBarEngine.swift
//  Hidden Bar
//
//  Copyright © 2026 Dwarves Foundation. All rights reserved.
//

import AppKit

enum ExpandIconStyle: String, CaseIterable {
    case standard
    case transparent
    case ellipsis

    // `expands` is for the arrow of a collapsed bar. Right to left the two arrows
    // trade places, but the see-through one stays the collapsed bar's.
    func imageName(expands: Bool, isLTR: Bool) -> String? {
        switch self {
        case .transparent where expands: return "ic_expand_hidden"
        case .standard, .transparent: return expands == isLTR ? "ic_expand" : "ic_collapse"
        case .ellipsis: return nil
        }
    }
}

// StatusBarController decides WHAT the user wants (collapsed or expanded, which
// sections exist); an engine decides HOW the menu bar is made to do it. Keeping
// the mechanics here lets an OS release that changes menu-bar layout (#360) get
// its own engine without version checks spreading through the controller.
protocol MenuBarEngine: AnyObject {
    var state: MenuBarEngineState { get }

    func collapse(completion: @escaping (CollapseResult) -> Void)
    func expand()

    func updateAlwaysHiddenSection(enabled: Bool, separatorHidden: Bool)

    // Whether the user's ⌘-drag arrangement lets the engine hide anything: its
    // hiding boundary must sit on the hidden side of the arrow. The controller
    // does not collapse otherwise.
    var isArrangementValid: Bool { get }

    // Whether the always-hidden separator sits beyond the regular hidden section.
    var isAlwaysHiddenSeparatorPlaced: Bool { get }

    // Display geometry changed. Refreshes every hidden section independently,
    // preserving each section's presentation when displays are reconfigured.
    func invalidateLayout()
}

// macOS 27's separate hidden-items bar: macOS draws status items into the menu
// bar itself, so the bar shows the hidden section for a moment to capture it,
// and again to click one of its icons, without leaving the collapsed state.
protocol HiddenSectionPeeking: AnyObject {
    // Accessibility frames (top-left origin) of the hidden section's icons.
    var hiddenItems: [MenuBarInventoryItem] { get }
    var isPeeking: Bool { get }
    func peekHiddenSection(completion: @escaping (Bool) -> Void)
    func endPeek()
    // While they show (peeking or expanded), re-reads where the hidden icons are now: the bar is anchored
    // on the arrow's side, so a visible icon that changed width since the last
    // full read shifts them. Updates hiddenItems; completes on the main queue.
    // Also with the icons in `listed`, a list made before: one of its apps may
    // show for now, and isn't in hiddenItems then.
    func refreshHiddenItemFrames(listed: [MenuBarInventoryItem], completion: @escaping ([MenuBarInventoryItem]) -> Void)
    // An app that quit has no icon to count or pick until it's back. `isRunning` is
    // kept for the next read.
    func leaveOutQuitApps(isRunning: @escaping (String) -> Bool)
}

// macOS 27: which apps' icons are out of the bar right now. Accessibility goes
// on listing them, where they were.
protocol HiddenAppReporting: AnyObject {
    func isHiding(_ bundle: String) -> Bool
    // Whether the current layout already knows which section `bundle` belongs to.
    func hasCachedSection(for bundle: String) -> Bool
}

extension HiddenAppReporting {
    func hasCachedSection(for bundle: String) -> Bool { false }
}

// New apps whose icons macOS 27 put on the hidden side are kept visible until
// the user decides (see NewMenuBarAppTracker). onNewApps gets every undecided
// app in the bar after each fresh read, so it repeats until they're resolved.
protocol NewMenuBarAppReporting: AnyObject {
    var onNewApps: (([String]) -> Void)? { get set }
    // Apps shown whatever their icon's place: kept, or new and undecided.
    var keptVisibleApps: Set<String> { get }
    func resolveNewApp(_ bundle: String, keepVisible: Bool)
    // Those of `bundles` the last read found and the user hasn't decided on.
    func reportUndecidedApps(among bundles: Set<String>)
}

// Presentation mode (macOS 27): hide every app's icon but Tuckaway's own;
// macOS's own items, such as the clock, stay.
protocol PresentationModeProviding: AnyObject {
    var isPresenting: Bool { get }
    func setPresenting(_ presenting: Bool)
}

// Profiles (macOS 27): the apps that show while collapsed, or nil for the
// arrow's layout.
protocol ProfileApplying: AnyObject {
    func setProfile(_ apps: Set<String>?)
    // What the collapsed bar would show now, to save as a profile.
    func readVisibleApps(completion: @escaping ([String]?) -> Void)
}

// "Show the icon of the app you're using" (macOS 27).
protocol ActiveAppShowing: AnyObject {
    // The frontmost app, shown even if it's hidden (nil to show none).
    func setActiveApp(_ bundle: String?)
}

// "Show hidden icons briefly when they change" (macOS 27).
protocol ActivityRevealing: AnyObject {
    // The hidden apps to watch: not Always Hidden, and not already revealed.
    var appsWatchedForActivity: Set<String> { get }
    // Apps whose icons changed, shown for a moment even though they're hidden.
    func setRevealedApps(_ bundles: Set<String>)
}

// macOS 27: a held visibility restriction freezes menu-bar icon order and blocks
// ⌘-dragging, including while expanded when Always Hidden + "Hide separators" is on.
protocol CommandDragSuspending: AnyObject {
    var isHoldingRestriction: Bool { get }
    var isCommandDragSuspended: Bool { get }
    func suspendRestrictionForCommandDrag()
    func resumeRestrictionAfterCommandDrag()
}

// Posted by engines whose changes the controller doesn't make itself (macOS 27).
extension Notification.Name {
    // The bar collapsed or expanded.
    static let menuBarEngineStateDidChange = Notification.Name("NativeVisibilityEngineStateDidChange")
    // Presentation mode started or ended, which can be later than asked, or because
    // macOS refused it, with the bar's state as it was.
    static let menuBarEnginePresentingDidChange = Notification.Name("NativeVisibilityEnginePresentingDidChange")
    // The number of hidden icons changed.
    static let menuBarEngineHiddenItemsDidChange = Notification.Name("NativeVisibilityEngineHiddenItemsDidChange")
}

enum MenuBarEngineState {
    case expanded
    case calibrating
    case collapsed
    case unavailable

    var isCollapsedOrCollapsing: Bool {
        return self == .collapsed || self == .calibrating
    }
}

enum CollapseResult {
    case collapsed
    case unavailable
}

enum MenuBarOrder {
    // Distance from the screen edge where the arrow sits: larger values sit
    // further onto the hidden side in both LTR and RTL.
    static func distanceFromArrowEdge(of frame: CGRect, on screenFrame: CGRect?, isLTR: Bool) -> CGFloat {
        guard let screenFrame, screenFrame.width > 0 else {
            return isLTR ? -frame.midX : frame.midX
        }
        return isLTR ? screenFrame.maxX - frame.midX : frame.midX - screenFrame.minX
    }

    static func isItem(_ frame: CGRect, on screenFrame: CGRect?,
                       onHiddenSideOf arrowFrame: CGRect, on arrowScreenFrame: CGRect?,
                       isLTR: Bool = Constant.isUsingLTRLanguage) -> Bool {
        isPlaced(frame, on: screenFrame, onHiddenSideOf: arrowFrame, on: arrowScreenFrame, isLTR: isLTR) == true
    }

    static func isMisplaced(_ frame: CGRect?, on screenFrame: CGRect?,
                            onHiddenSideOf arrowFrame: CGRect?, on arrowScreenFrame: CGRect?,
                            isLTR: Bool = Constant.isUsingLTRLanguage) -> Bool {
        isPlaced(frame, on: screenFrame, onHiddenSideOf: arrowFrame, on: arrowScreenFrame, isLTR: isLTR) == false
    }

    // True when `item` sits on the hidden side of `boundary`: to its left in a
    // left-to-right layout, to its right otherwise. False when either is not on
    // screen, since nothing can be judged then.
    static func isItem(_ item: NSStatusItem?, onHiddenSideOf boundary: NSStatusItem?) -> Bool {
        guard let itemFrame = item?.button?.window?.frame,
              let boundaryFrame = boundary?.button?.window?.frame else { return false }
        return isItem(itemFrame, on: screenFrame(for: item, frame: itemFrame),
                      onHiddenSideOf: boundaryFrame, on: screenFrame(for: boundary, frame: boundaryFrame))
    }

    // Seen on the wrong side, as opposed to not on screen.
    static func isItemMisplaced(_ item: NSStatusItem?, onHiddenSideOf boundary: NSStatusItem?) -> Bool {
        guard let itemFrame = item?.button?.window?.frame,
              let boundaryFrame = boundary?.button?.window?.frame else { return false }
        return isMisplaced(itemFrame, on: screenFrame(for: item, frame: itemFrame),
                           onHiddenSideOf: boundaryFrame, on: screenFrame(for: boundary, frame: boundaryFrame))
    }

    // Seen on the wrong side, as opposed to not on screen.
    static func isMisplaced(_ item: CGPoint?, onHiddenSideOf boundary: CGPoint?,
                            isLTR: Bool = Constant.isUsingLTRLanguage) -> Bool {
        isPlaced(item, onHiddenSideOf: boundary, isLTR: isLTR) == false
    }

    static func screenFrame(for item: NSStatusItem?, frame: CGRect?) -> CGRect? {
        if let screen = item?.button?.window?.screen {
            return screen.frame
        }
        guard let frame, frame.origin != .zero else { return nil }
        let midX = frame.midX
        if let matching = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: midX, y: frame.midY)) }) {
            return matching.frame
        }
        return NSScreen.screens.first(where: { $0.frame.minX <= midX && midX <= $0.frame.maxX })?.frame
    }

    private static func isPlaced(_ frame: CGRect?, on screenFrame: CGRect?,
                                 onHiddenSideOf arrowFrame: CGRect?, on arrowScreenFrame: CGRect?,
                                 isLTR: Bool = Constant.isUsingLTRLanguage) -> Bool? {
        guard let frame, let arrowFrame, frame.origin != .zero, arrowFrame.origin != .zero else { return nil }
        // On one display, or for a separator widened past the edge of its own (which
        // reaches over the display next to it), the places compare as they are.
        if let screenFrame, let arrowScreenFrame, screenFrame != arrowScreenFrame,
           fits(frame, in: screenFrame), fits(arrowFrame, in: arrowScreenFrame) {
            let itemDistance = distanceFromArrowEdge(of: frame, on: screenFrame, isLTR: isLTR)
            let arrowDistance = distanceFromArrowEdge(of: arrowFrame, on: arrowScreenFrame, isLTR: isLTR)
            return itemDistance >= arrowDistance
        }
        return isLTR ? arrowFrame.origin.x >= frame.origin.x : frame.origin.x >= arrowFrame.origin.x
    }

    private static func fits(_ frame: CGRect, in screenFrame: CGRect) -> Bool {
        frame.minX >= screenFrame.minX - 1 && frame.maxX <= screenFrame.maxX + 1
    }

    private static func isPlaced(_ item: CGPoint?, onHiddenSideOf boundary: CGPoint?,
                                 isLTR: Bool = Constant.isUsingLTRLanguage) -> Bool? {
        guard let item, let boundary, item != .zero, boundary != .zero else { return nil }
        return isLTR ? boundary.x >= item.x : boundary.x <= item.x
    }
}

// The controller owns and recreates the status items; engines only borrow them.
protocol MenuBarItemProvider: AnyObject {
    var toggleItem: NSStatusItem { get }
    var separatorItem: NSStatusItem { get }
    var alwaysHiddenItem: NSStatusItem? { get }
}
