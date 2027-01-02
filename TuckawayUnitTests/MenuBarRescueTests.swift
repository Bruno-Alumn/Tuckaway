//
//  MenuBarRescueTests.swift
//  TuckawayUnitTests
//

import XCTest

// The arrow is Tuckaway's only UI, so a bar that puts it off screen makes the app
// unreachable. The decision is a pure mapping from the frames read to what to do,
// which is what makes it testable without a live menu bar.
final class MenuBarRescueTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1800, height: 1100)
    private let inBar = CGRect(x: 900, y: 1076, width: 24, height: 24)
    private let offScreen = CGRect(x: 4000, y: 1076, width: 24, height: 24)

    func testAReachableArrowNeedsNothing() {
        XCTAssertEqual(MenuBarRescue.action(arrowFrame: inBar, screenFrames: [screen], isCollapsed: true, repairsSoFar: 0), .none)
    }

    // A frame a few points over the edge is a bar mid-reflow, not a lost arrow.
    func testASlightlyOverhangingArrowIsLeftAlone() {
        let overhang = CGRect(x: 1805, y: 1076, width: 24, height: 24)
        XCTAssertEqual(MenuBarRescue.action(arrowFrame: overhang, screenFrames: [screen], isCollapsed: true, repairsSoFar: 0), .none)
    }

    // The separator's length doesn't move the arrow while the bar is expanded, so
    // an arrow off screen then means macOS put it there, not a collapse.
    func testAnArrowOffScreenWhileExpandedIsNotARescue() {
        XCTAssertEqual(MenuBarRescue.action(arrowFrame: offScreen, screenFrames: [screen], isCollapsed: false, repairsSoFar: 0), .none)
    }

    func testAnArrowOffScreenWhileCollapsedIsRepaired() {
        XCTAssertEqual(MenuBarRescue.action(arrowFrame: offScreen, screenFrames: [screen], isCollapsed: true, repairsSoFar: 0), .repair)
        XCTAssertEqual(MenuBarRescue.action(arrowFrame: offScreen, screenFrames: [screen], isCollapsed: true, repairsSoFar: 1), .repair)
    }

    // Two repairs in a row is enough: a bar that refuses them would otherwise be
    // rebuilt forever.
    func testRepairsStopAfterTheLimit() {
        XCTAssertEqual(MenuBarRescue.action(arrowFrame: offScreen, screenFrames: [screen], isCollapsed: true, repairsSoFar: 2), .giveUp)
    }

    // No measurement (no WindowServer answer yet) must not trigger anything.
    func testNothingToJudgeNeedsNothing() {
        XCTAssertEqual(MenuBarRescue.action(arrowFrame: nil, screenFrames: [screen], isCollapsed: true, repairsSoFar: 0), .none)
        XCTAssertEqual(MenuBarRescue.action(arrowFrame: .zero, screenFrames: [screen], isCollapsed: true, repairsSoFar: 0), .none)
        XCTAssertEqual(MenuBarRescue.action(arrowFrame: offScreen, screenFrames: [], isCollapsed: true, repairsSoFar: 0), .none)
    }

    // With two displays, an arrow on the second one is reachable.
    func testAnArrowOnASecondDisplayIsReachable() {
        let second = CGRect(x: 1800, y: 0, width: 1440, height: 900)
        let onSecond = CGRect(x: 2000, y: 876, width: 24, height: 24)
        XCTAssertEqual(MenuBarRescue.action(arrowFrame: onSecond, screenFrames: [screen, second], isCollapsed: true, repairsSoFar: 0), .none)
    }

    func testNotchedScreenLTRReachability() {
        let notched = MenuBarRescue.Screen(
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            menuBarHeight: 37,
            safeAreaInsetsTop: 37,
            auxiliaryTopRightAreaWidth: 656,
            auxiliaryTopLeftAreaWidth: 656
        )
        // Right of notch (notchRight = 856) is reachable.
        let rightOfNotch = CGRect(x: 900, y: 945, width: 24, height: 37)
        XCTAssertTrue(MenuBarRescue.isReachable(arrowFrame: rightOfNotch, screens: [notched], isLTR: true))
        XCTAssertEqual(MenuBarRescue.action(arrowFrame: rightOfNotch, screens: [notched], isLTR: true, isCollapsed: true, repairsSoFar: 0), .none)

        // Behind the notch or left of it is unreachable; tolerance does not widen past notchRight.
        let behindNotch = CGRect(x: 744, y: 945, width: 24, height: 37)
        let justInsideNotch = CGRect(x: 843, y: 945, width: 24, height: 37)
        let leftOfNotch = CGRect(x: 300, y: 945, width: 24, height: 37)
        for hidden in [behindNotch, justInsideNotch, leftOfNotch] {
            XCTAssertFalse(MenuBarRescue.isReachable(arrowFrame: hidden, screens: [notched], isLTR: true))
            XCTAssertEqual(MenuBarRescue.action(arrowFrame: hidden, screens: [notched], isLTR: true, isCollapsed: true, repairsSoFar: 0), .repair)
        }

        // Without auxiliary area width, falls back to the screen midpoint (756).
        let fallbackNotched = MenuBarRescue.Screen(frame: notched.frame, menuBarHeight: 37, safeAreaInsetsTop: 37)
        XCTAssertTrue(MenuBarRescue.isReachable(arrowFrame: CGRect(x: 748, y: 945, width: 24, height: 37), screens: [fallbackNotched], isLTR: true))
        XCTAssertFalse(MenuBarRescue.isReachable(arrowFrame: CGRect(x: 740, y: 945, width: 24, height: 37), screens: [fallbackNotched], isLTR: true))
    }

    func testNotchedScreenRTLReachability() {
        let notched = MenuBarRescue.Screen(
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            menuBarHeight: 37,
            safeAreaInsetsTop: 37,
            auxiliaryTopRightAreaWidth: 656,
            auxiliaryTopLeftAreaWidth: 656
        )
        // Left of notch (notchLeft = 656) is reachable in RTL.
        let leftOfNotch = CGRect(x: 500, y: 945, width: 24, height: 37)
        XCTAssertTrue(MenuBarRescue.isReachable(arrowFrame: leftOfNotch, screens: [notched], isLTR: false))
        XCTAssertEqual(MenuBarRescue.action(arrowFrame: leftOfNotch, screens: [notched], isLTR: false, isCollapsed: true, repairsSoFar: 0), .none)

        // Behind the notch or right of it is unreachable; tolerance does not widen past notchLeft.
        let behindNotch = CGRect(x: 744, y: 945, width: 24, height: 37)
        let justInsideNotch = CGRect(x: 645, y: 945, width: 24, height: 37)
        let rightOfNotch = CGRect(x: 900, y: 945, width: 24, height: 37)
        for hidden in [behindNotch, justInsideNotch, rightOfNotch] {
            XCTAssertFalse(MenuBarRescue.isReachable(arrowFrame: hidden, screens: [notched], isLTR: false))
            XCTAssertEqual(MenuBarRescue.action(arrowFrame: hidden, screens: [notched], isLTR: false, isCollapsed: true, repairsSoFar: 0), .repair)
        }

        // Without auxiliary area width, falls back to the screen midpoint (756).
        let fallbackNotched = MenuBarRescue.Screen(frame: notched.frame, menuBarHeight: 37, safeAreaInsetsTop: 37)
        XCTAssertTrue(MenuBarRescue.isReachable(arrowFrame: CGRect(x: 740, y: 945, width: 24, height: 37), screens: [fallbackNotched], isLTR: false))
        XCTAssertFalse(MenuBarRescue.isReachable(arrowFrame: CGRect(x: 748, y: 945, width: 24, height: 37), screens: [fallbackNotched], isLTR: false))
    }

    func testFrameOutsideMenuBarBandIsNotReachable() {
        let display = MenuBarRescue.Screen(frame: screen, menuBarHeight: 24)
        let midScreen = CGRect(x: 900, y: 500, width: 24, height: 24)
        let belowTolerance = CGRect(x: 900, y: 1040, width: 24, height: 24)
        let withinTolerance = CGRect(x: 900, y: 1050, width: 24, height: 24)

        XCTAssertFalse(MenuBarRescue.isReachable(arrowFrame: midScreen, screens: [display]))
        XCTAssertEqual(MenuBarRescue.action(arrowFrame: midScreen, screens: [display], isCollapsed: true, repairsSoFar: 0), .repair)
        XCTAssertFalse(MenuBarRescue.isReachable(arrowFrame: belowTolerance, screens: [display]))
        XCTAssertTrue(MenuBarRescue.isReachable(arrowFrame: withinTolerance, screens: [display]))
    }
}
