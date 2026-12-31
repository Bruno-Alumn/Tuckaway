//
//  ExpandCollapseActionTests.swift
//  HiddenBarTests
//
//  Copyright © 2026 Dwarves Foundation. All rights reserved.
//

import AppKit
import XCTest

final class ExpandCollapseActionTests: XCTestCase {

    // With Caps Lock on, holding ⌘ over the bar no longer opened it for a drag.
    func testCapsLockDoesntCountAsAHeldModifier() {
        XCTAssertTrue(ExpandCollapseActionResolver.isOnlyCommand(.command))
        XCTAssertTrue(ExpandCollapseActionResolver.isOnlyCommand([.command, .capsLock]))
        XCTAssertFalse(ExpandCollapseActionResolver.isOnlyCommand(.capsLock))
        XCTAssertFalse(ExpandCollapseActionResolver.isOnlyCommand([.command, .shift]))
        XCTAssertFalse(ExpandCollapseActionResolver.isOnlyCommand([.command, .option, .capsLock]))
    }

    // Assistive synthesis (VoiceOver AXPress) produces no NSEvent; a nil event
    // must still toggle the bar, matching a plain left click.
    func testNilEventToggles() {
        XCTAssertEqual(ExpandCollapseActionResolver.action(eventType: nil, optionPressed: false), .toggle)
    }

    func testLeftClickToggles() {
        XCTAssertEqual(ExpandCollapseActionResolver.action(eventType: .leftMouseUp, optionPressed: false), .toggle)
    }

    func testRightClickToggles() {
        XCTAssertEqual(ExpandCollapseActionResolver.action(eventType: .rightMouseUp, optionPressed: false), .toggle)
    }

    func testControlRightClickShowsContextMenu() {
        XCTAssertEqual(ExpandCollapseActionResolver.action(eventType: .rightMouseUp, optionPressed: false, controlPressed: true), .contextMenu)
    }

    func testOptionLeftTogglesSeparators() {
        XCTAssertEqual(ExpandCollapseActionResolver.action(eventType: .leftMouseUp, optionPressed: true), .toggleSeparators)
    }

    func testOptionRightTogglesSeparators() {
        XCTAssertEqual(ExpandCollapseActionResolver.action(eventType: .rightMouseUp, optionPressed: true), .toggleSeparators)
    }

    // #434: on macOS 27 the button's mouse-up event arrives with no modifier
    // flags while Option is physically held; the live flags must still count.
    func testOptionDetectedFromLiveFlagsWhenEventFlagsAreEmpty() {
        XCTAssertTrue(ExpandCollapseActionResolver.isOptionPressed(eventFlags: [], liveFlags: .option))
    }

    func testOptionDetectedFromEventFlags() {
        XCTAssertTrue(ExpandCollapseActionResolver.isOptionPressed(eventFlags: .option, liveFlags: []))
    }

    func testNoOptionWhenNeitherSourceHasIt() {
        XCTAssertFalse(ExpandCollapseActionResolver.isOptionPressed(eventFlags: [], liveFlags: []))
        XCTAssertFalse(ExpandCollapseActionResolver.isOptionPressed(eventFlags: nil, liveFlags: .shift))
    }

    func testOnlyARecentNewMouseUpIsAClick() {
        func isClick(_ type: NSEvent.EventType = .leftMouseUp, at timestamp: TimeInterval = 100, lastPress: TimeInterval? = nil) -> Bool {
            ExpandCollapseActionResolver.isClick(type, at: timestamp, lastPress: lastPress, now: 100.1)
        }
        XCTAssertTrue(isClick())
        XCTAssertTrue(isClick(.rightMouseUp, lastPress: 99.9))
        XCTAssertTrue(isClick(at: 99), "a busy Mac is late")
        XCTAssertTrue(isClick(at: 0, lastPress: 0), "without a time there is nothing to go by")
        XCTAssertFalse(isClick(at: 90))
        XCTAssertFalse(isClick(lastPress: 100), "VoiceOver, after a click on the arrow")
        XCTAssertFalse(ExpandCollapseActionResolver.isClick(.leftMouseUp, inTitledWindow: true, at: 100, lastPress: nil, now: 100.1),
                       "VoiceOver, after a click in Settings")
        XCTAssertFalse(isClick(.keyUp))
        XCTAssertFalse(isClick(.systemDefined))
    }

    func testOtherMouseEventTogglesSeparators() {
        // Preserves the old else-branch: any non-left/right click lands on the
        // separators toggle.
        XCTAssertEqual(ExpandCollapseActionResolver.action(eventType: .otherMouseUp, optionPressed: false), .toggleSeparators)
    }

    func testOnlyTheMenuBarItselfCountsAsEmptySpace() {
        XCTAssertTrue(ExpandCollapseActionResolver.isEmptyMenuBar(role: "AXMenuBar"))
        XCTAssertFalse(ExpandCollapseActionResolver.isEmptyMenuBar(role: "AXMenuBarItem"))
        XCTAssertFalse(ExpandCollapseActionResolver.isEmptyMenuBar(role: "AXGroup"))
        XCTAssertFalse(ExpandCollapseActionResolver.isEmptyMenuBar(role: nil))
    }

    func testMenuBarClickCoordinatesUseThePrimaryScreenTop() {
        let point = ExpandCollapseActionResolver.accessibilityPoint(
            forAppKitPoint: CGPoint(x: 500, y: 900), primaryScreenTop: 1200)
        XCTAssertEqual(point, CGPoint(x: 500, y: 300))
    }

    func testVisiblePreferencesDoesNotDeferNormalAutoCollapse() {
        XCTAssertFalse(ExpandCollapseActionResolver.shouldDeferAutoCollapse(
            isMouseInMenuBar: false, isMouseButtonDown: false, isPreferencesVisible: true, usesFullMenuBar: false))
    }

    func testVisiblePreferencesDefersFullMenuBarAutoCollapse() {
        XCTAssertTrue(ExpandCollapseActionResolver.shouldDeferAutoCollapse(
            isMouseInMenuBar: false, isMouseButtonDown: false, isPreferencesVisible: true, usesFullMenuBar: true))
    }

    func testMenuBarPointerAlwaysDefersAutoCollapse() {
        XCTAssertTrue(ExpandCollapseActionResolver.shouldDeferAutoCollapse(
            isMouseInMenuBar: true, isMouseButtonDown: false, isPreferencesVisible: false, usesFullMenuBar: false))
    }

    // ⌘-dragging icons keeps going after the pointer drifts below the bar; the
    // held button alone must keep the bar from collapsing under the drag.
    func testHeldMouseButtonDefersAutoCollapseOutsideTheMenuBar() {
        XCTAssertTrue(ExpandCollapseActionResolver.shouldDeferAutoCollapse(
            isMouseInMenuBar: false, isMouseButtonDown: true, isPreferencesVisible: false, usesFullMenuBar: false))
    }

    func testNothingHeldAndPointerAwayCollapses() {
        XCTAssertFalse(ExpandCollapseActionResolver.shouldDeferAutoCollapse(
            isMouseInMenuBar: false, isMouseButtonDown: false, isPreferencesVisible: false, usesFullMenuBar: false))
    }
}

final class MenuBarScrollGestureTests: XCTestCase {
    func testScrollingUpPastTheThresholdShows() {
        var gesture = MenuBarScrollGesture()
        XCTAssertNil(gesture.handle(deltaY: 5, began: true, at: 0))
        XCTAssertNil(gesture.handle(deltaY: 5, at: 0.01))
        XCTAssertEqual(gesture.handle(deltaY: 5, at: 0.02), .show)
    }

    func testScrollingDownPastTheThresholdHides() {
        var gesture = MenuBarScrollGesture()
        XCTAssertEqual(gesture.handle(deltaY: -20, at: 0), .hide)
    }

    func testOneSwipeActsOnceEvenWithMomentum() {
        var gesture = MenuBarScrollGesture()
        XCTAssertEqual(gesture.handle(deltaY: 20, began: true, at: 0), .show)
        XCTAssertNil(gesture.handle(deltaY: 20, at: 0.05))
        XCTAssertNil(gesture.handle(deltaY: -40, at: 0.1), "reversing within the same swipe does nothing")
    }

    func testANewSwipeActsAgain() {
        var gesture = MenuBarScrollGesture()
        XCTAssertEqual(gesture.handle(deltaY: 20, began: true, at: 0), .show)
        XCTAssertEqual(gesture.handle(deltaY: -20, began: true, at: 0.1), .hide)
    }

    func testAPauseEndsAWheelSwipe() {
        var gesture = MenuBarScrollGesture()
        XCTAssertEqual(gesture.handle(deltaY: -20, at: 0), .hide)
        XCTAssertNil(gesture.handle(deltaY: 20, at: 0.2))
        XCTAssertEqual(gesture.handle(deltaY: 20, at: 1), .show)
    }

    func testSidewaysSwipesAreIgnored() {
        var gesture = MenuBarScrollGesture()
        XCTAssertNil(gesture.handle(deltaY: 15, deltaX: 40, at: 0))
    }

    func testSmallJitterDoesNothing() {
        var gesture = MenuBarScrollGesture()
        XCTAssertNil(gesture.handle(deltaY: 4, at: 0))
        XCTAssertNil(gesture.handle(deltaY: -3, at: 0.01))
        XCTAssertNil(gesture.handle(deltaY: 5, at: 0.02))
    }
}

final class WindowClickCollapseTests: XCTestCase {
    private func decide(clicked: pid_t? = 10, frontmost: pid_t? = 10,
                        regular: Bool = true, own: pid_t = 99) -> Bool {
        ExpandCollapseActionResolver.shouldCollapseAfterWindowClick(
            clickedApp: clicked, frontmostApp: frontmost,
            frontmostIsRegular: regular, ownPid: own)
    }

    func testClickingIntoTheAppInFrontCollapses() {
        XCTAssertTrue(decide())
    }

    func testClickingInsideAMenuBarAppsPopoverDoesNot() {
        XCTAssertFalse(decide(clicked: 20, frontmost: 10), "the popover's app isn't the one in front")
        XCTAssertFalse(decide(clicked: 20, frontmost: 20, regular: false), "or it came forward as an accessory app")
    }

    // When the pre-check fails, no clicked app can make the answer yes, so the
    // hit test can be skipped.
    func testPreCheckFailingMeansNoClickCollapses() {
        let cases: [(frontmost: pid_t?, regular: Bool)] = [(nil, true), (10, false), (99, true)]
        for (frontmost, regular) in cases {
            XCTAssertFalse(ExpandCollapseActionResolver.mayCollapseAfterWindowClick(
                frontmostApp: frontmost, frontmostIsRegular: regular, ownPid: 99))
            for clicked: pid_t? in [nil, 10, 20, 99] {
                XCTAssertFalse(decide(clicked: clicked, frontmost: frontmost, regular: regular))
            }
        }
        XCTAssertTrue(ExpandCollapseActionResolver.mayCollapseAfterWindowClick(
            frontmostApp: 10, frontmostIsRegular: true, ownPid: 99))
    }

    func testTuckawaysOwnWindowsDoNot() {
        XCTAssertFalse(decide(clicked: 99, frontmost: 99, own: 99))
    }

    func testNothingUnderThePointerDoesNot() {
        XCTAssertFalse(decide(clicked: nil))
    }

}

// "Collapse when locked": nothing hidden may stay on a locked screen.
final class CollapseOnLockTests: XCTestCase {
    private func collapses(isCollapsed: Bool, bar: Bool = false, peeking: Bool = false, managing: Bool = false) -> Bool {
        ExpandCollapseActionResolver.shouldCollapseOnLock(isCollapsed: isCollapsed, isSeparateBarVisible: bar,
                                                          isPeeking: peeking, isManagingItems: managing)
    }

    func testAnOpenMenuBarCloses() {
        XCTAssertTrue(collapses(isCollapsed: false))
    }

    // The menu bar itself stays collapsed while these show the hidden icons.
    func testTheSeparateBarAndAPeekClose() {
        XCTAssertTrue(collapses(isCollapsed: true, bar: true))
        XCTAssertTrue(collapses(isCollapsed: true, peeking: true))
    }

    func testNothingShownNeedsNothing() {
        XCTAssertFalse(collapses(isCollapsed: true))
    }

    func testArrangingIconsIsNotInterrupted() {
        XCTAssertFalse(collapses(isCollapsed: false, managing: true))
        XCTAssertFalse(collapses(isCollapsed: true, bar: true, peeking: true, managing: true))
    }
}

final class HoverRowWatchTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    private func step(_ watch: inout HoverRowWatch, at time: TimeInterval, visible: Bool = true, opening: Bool = false,
                      inside: Bool = false) -> HoverRowWatch.Action {
        watch.step(at: start.addingTimeInterval(time), isRowVisible: visible, isOpening: opening, isInside: inside)
    }

    // It gave up before the row was up, which then never closed.
    func testWaitsForTheRowToOpenThenClosesIt() {
        var watch = HoverRowWatch(start: start)
        XCTAssertEqual(step(&watch, at: 0.25, visible: false), .keepWatching)
        XCTAssertEqual(step(&watch, at: 0.5, inside: true), .keepWatching)
        XCTAssertEqual(step(&watch, at: 0.75), .keepWatching)
        XCTAssertEqual(step(&watch, at: 1), .keepWatching)
        XCTAssertEqual(step(&watch, at: 1.5), .close)
    }

    func testComingBackStartsTheWaitOver() {
        var watch = HoverRowWatch(start: start)
        XCTAssertEqual(step(&watch, at: 1), .keepWatching)
        XCTAssertEqual(step(&watch, at: 1.5, inside: true), .keepWatching)
        XCTAssertEqual(step(&watch, at: 1.75), .keepWatching)
        XCTAssertEqual(step(&watch, at: 2), .keepWatching)
    }

    func testStopsWhenTheRowIsGoneOrNeverCame() {
        var closed = HoverRowWatch(start: start)
        XCTAssertEqual(step(&closed, at: 0.5), .keepWatching)
        XCTAssertEqual(step(&closed, at: 0.75, visible: false), .stop)
        var never = HoverRowWatch(start: start)
        XCTAssertEqual(step(&never, at: 5, visible: false, opening: true), .keepWatching)
        XCTAssertEqual(step(&never, at: 5.25, visible: false), .stop)
    }
}
