//
//  CoordinateSpaceTests.swift
//  TuckawayUnitTests
//

import XCTest

// The menu bar is described in two coordinate spaces that differ only in which
// edge of the primary screen y counts from. Pinning the conversion keeps capture
// rectangles, click points and icon frames agreeing with each other.
final class CoordinateSpaceTests: XCTestCase {
    // A 1800x1100 screen, level with the desk.
    private let space = MenuBarCoordinateSpace.Conversion(primaryScreenMaxY: 1100, fallbackMaxY: 0)

    // The menu bar strip at the very top of the screen: Quartz says y 0..24,
    // AppKit says y 1076..1100.
    func testTheTopStripMapsToTheTopStrip() {
        XCTAssertEqual(MenuBarCoordinateSpace.appKitRect(fromQuartz: CGRect(x: 100, y: 0, width: 30, height: 24), in: space),
                       CGRect(x: 100, y: 1076, width: 30, height: 24))
        XCTAssertEqual(MenuBarCoordinateSpace.quartzRect(fromAppKit: CGRect(x: 100, y: 1076, width: 30, height: 24), in: space),
                       CGRect(x: 100, y: 0, width: 30, height: 24),
                       "the conversion has to survive being used both ways")
    }

    func testXIsUntouched() {
        let converted = MenuBarCoordinateSpace.quartzPoint(fromAppKit: CGPoint(x: 1234, y: 1088), in: space)
        XCTAssertEqual(converted.x, 1234)
        XCTAssertEqual(converted.y, 12)
    }

    // With no screen reporting yet, the caller's value is used, so a click stays
    // where the user pointed instead of being mirrored off the bottom.
    func testWithoutAScreenTheFallbackIsUsed() {
        let fallback = MenuBarCoordinateSpace.Conversion(primaryScreenMaxY: nil, fallbackMaxY: 900)
        XCTAssertEqual(fallback.referenceMaxY, 900)
        XCTAssertEqual(MenuBarCoordinateSpace.quartzPoint(fromAppKit: CGPoint(x: 10, y: 890), in: fallback),
                       CGPoint(x: 10, y: 10))
    }

    // Round-tripping any rectangle returns it unchanged, which is the property the
    // capture code relies on when it converts frames back and forth.
    func testRoundTripsExactly() {
        let rect = CGRect(x: 512, y: 1032, width: 44, height: 24)
        let there = MenuBarCoordinateSpace.quartzRect(fromAppKit: rect, in: space)
        XCTAssertEqual(MenuBarCoordinateSpace.appKitRect(fromQuartz: there, in: space), rect)
    }

    func testHiddenSectionIsTheFarSideOfTheSeparator() {
        // Left-to-right: the arrow is right of the separator, hidden items left of it.
        let separator = CGRect(x: 500, y: 0, width: 20, height: 24)
        let arrow = CGRect(x: 530, y: 0, width: 20, height: 24)
        XCTAssertTrue(MenuBarCoordinateSpace.isInHiddenSection(CGRect(x: 470, y: 0, width: 31, height: 24),
                                                               separator: separator, expandCollapse: arrow))
        XCTAssertFalse(MenuBarCoordinateSpace.isInHiddenSection(CGRect(x: 470, y: 0, width: 32, height: 24),
                                                                separator: separator, expandCollapse: arrow))
        // Right-to-left: mirrored.
        let rtlArrow = CGRect(x: 470, y: 0, width: 20, height: 24)
        XCTAssertTrue(MenuBarCoordinateSpace.isInHiddenSection(CGRect(x: 519, y: 0, width: 20, height: 24),
                                                               separator: separator, expandCollapse: rtlArrow))
        XCTAssertFalse(MenuBarCoordinateSpace.isInHiddenSection(CGRect(x: 518, y: 0, width: 20, height: 24),
                                                                separator: separator, expandCollapse: rtlArrow))
    }

    private func menuBarHeight(maxY: CGFloat = 1169, visibleMaxY: CGFloat, notch: CGFloat = 0) -> CGFloat {
        MenuBarCoordinateSpace.menuBarHeight(screenMaxY: maxY, visibleMaxY: visibleMaxY, notchHeight: notch,
                                             standardHeight: 22)
    }

    // A notched MacBook at 1800x1169: a 39 pt strip above a 38 pt notch inset.
    func testMenuBarHeightIsTheStripAboveTheVisibleFrame() {
        XCTAssertEqual(menuBarHeight(visibleMaxY: 1130, notch: 38), 39)
        XCTAssertEqual(menuBarHeight(maxY: 1440, visibleMaxY: 1416), 24)
    }

    // The strip is gone with an auto-hidden menu bar, though the bar still
    // covers the notch while it shows; 22 would cut its icons in half.
    func testAnAutoHiddenMenuBarIsAsTallAsTheNotch() {
        XCTAssertEqual(menuBarHeight(visibleMaxY: 1169, notch: 38), 38)
        XCTAssertEqual(menuBarHeight(maxY: 1440, visibleMaxY: 1440), 22)
    }

    // Heights are differences, so where the screen sits doesn't matter.
    func testMenuBarHeightOnAScreenBelowThePrimaryOne() {
        XCTAssertEqual(menuBarHeight(maxY: 0, visibleMaxY: -25), 25)
        XCTAssertEqual(menuBarHeight(maxY: -300, visibleMaxY: -300), 22)
    }

    func testMenuBarHeightHandlesSubPointStandardClampAndNegativeStrip() {
        // Sub-point strip falls back to notch height (or standard when unnotched).
        XCTAssertEqual(menuBarHeight(maxY: 1169, visibleMaxY: 1168.5, notch: 38), 38)
        XCTAssertEqual(menuBarHeight(maxY: 1169, visibleMaxY: 1168.5, notch: 0), 22)
        // Strip >= 1 ignores the notch and clamps up to the standard height.
        XCTAssertEqual(menuBarHeight(maxY: 1169, visibleMaxY: 1159, notch: 38), 22)
        XCTAssertEqual(menuBarHeight(maxY: 1169, visibleMaxY: 1168, notch: 38), 22)
        // Negative strip falls back to the notch height.
        XCTAssertEqual(menuBarHeight(maxY: 1169, visibleMaxY: 1175, notch: 38), 38)
    }

    func testMultiDisplayVerticalRoundTripsAboveAndBelowPrimary() {
        let aboveAppKit = CGRect(x: 100, y: 1500, width: 30, height: 24)
        let aboveQuartz = MenuBarCoordinateSpace.quartzRect(fromAppKit: aboveAppKit, in: space)
        XCTAssertEqual(aboveQuartz, CGRect(x: 100, y: -424, width: 30, height: 24))
        XCTAssertEqual(MenuBarCoordinateSpace.appKitRect(fromQuartz: aboveQuartz, in: space), aboveAppKit)

        let belowAppKit = CGRect(x: 100, y: -400, width: 30, height: 24)
        let belowQuartz = MenuBarCoordinateSpace.quartzRect(fromAppKit: belowAppKit, in: space)
        XCTAssertEqual(belowQuartz, CGRect(x: 100, y: 1476, width: 30, height: 24))
        XCTAssertEqual(MenuBarCoordinateSpace.appKitRect(fromQuartz: belowQuartz, in: space), belowAppKit)
    }

    func testHiddenSectionExactSeparatorTieTakesLTRBranch() {
        let separator = CGRect(x: 500, y: 0, width: 20, height: 24)
        let tiedArrow = CGRect(x: 500, y: 0, width: 20, height: 24)
        XCTAssertTrue(MenuBarCoordinateSpace.isInHiddenSection(CGRect(x: 470, y: 0, width: 31, height: 24),
                                                               separator: separator, expandCollapse: tiedArrow))
        XCTAssertFalse(MenuBarCoordinateSpace.isInHiddenSection(CGRect(x: 520, y: 0, width: 20, height: 24),
                                                                separator: separator, expandCollapse: tiedArrow))
    }
}

final class MenuBarPanelPlacementTests: XCTestCase {
    func testAPanelHangsUnderTheArrowAndStaysOnItsScreen() {
        let screen = CGRect(x: -1920, y: 100, width: 1920, height: 1080)
        func frame(arrowX: CGFloat) -> CGRect {
            MenuBarCoordinateSpace.panelFrame(size: CGSize(width: 300, height: 100), below: CGRect(x: arrowX, y: 1156, width: 20, height: 24),
                                              screen: screen, menuBarBottom: 1156)
        }
        XCTAssertEqual(frame(arrowX: -1000), CGRect(x: -1140, y: 1050, width: 300, height: 100))
        XCTAssertEqual(frame(arrowX: -10).maxX, -8)
        XCTAssertEqual(frame(arrowX: 1400).maxX, -8, "an arrow still on the display that went away")
        XCTAssertEqual(frame(arrowX: -5000).minX, -1912)
    }

    func testOnlyTheFirstScreenHasAMenuBarWithoutSeparateSpaces() {
        XCTAssertEqual(MenuBarCoordinateSpace.screensWithMenuBar(["main", "side"], haveSeparateSpaces: true), ["main", "side"])
        XCTAssertEqual(MenuBarCoordinateSpace.screensWithMenuBar(["main", "side"], haveSeparateSpaces: false), ["main"])
        XCTAssertEqual(MenuBarCoordinateSpace.screensWithMenuBar([String](), haveSeparateSpaces: false), [])
    }
}

final class MenuBarIconWindowTests: XCTestCase {
    private let icon = CGRect(x: 1000, y: 0, width: 30, height: 24)

    func testMenusAndPanelsAboveOrdinaryWindowsAreTheIcons() {
        for layer in [3, 25, 101] {
            XCTAssertTrue(MenuBarIconWindow.isOpened(from: icon, layer: layer, frame: CGRect(x: 200, y: 400, width: 900, height: 600)))
        }
    }

    func testAnOrdinaryWindowIsOnlyTheIconsWhenItHangsFromIt() {
        func isOpened(_ frame: CGRect) -> Bool { MenuBarIconWindow.isOpened(from: icon, layer: 0, frame: frame) }
        XCTAssertTrue(isOpened(CGRect(x: 880, y: 30, width: 300, height: 400)))
        XCTAssertTrue(isOpened(CGRect(x: 1000, y: 24, width: 300, height: 400)), "aligned with the icon's edge")
        XCTAssertFalse(isOpened(CGRect(x: 880, y: 200, width: 300, height: 400)), "further down")
        XCTAssertFalse(isOpened(CGRect(x: 200, y: 30, width: 300, height: 400)), "under other icons")
        XCTAssertFalse(isOpened(CGRect(x: 0, y: 25, width: 1512, height: 900)), "zoomed")
        XCTAssertFalse(isOpened(CGRect(x: 880, y: -900, width: 300, height: 400)), "on the display above")
    }

    // A menu cut short is worse than icons shown too long.
    func testAWindowMacOSDoesntDescribeIsTheIcons() {
        XCTAssertTrue(MenuBarIconWindow.isOpened(from: icon, layer: nil, frame: CGRect(x: 0, y: 500, width: 10, height: 10)))
        XCTAssertTrue(MenuBarIconWindow.isOpened(from: icon, layer: 0, frame: nil))
    }

    func testOrdinaryWindowExactBoundariesAndNegativeLayer() {
        func isOpened(_ frame: CGRect, layer: Int = 0) -> Bool {
            MenuBarIconWindow.isOpened(from: icon, layer: layer, frame: frame)
        }
        // Vertical gap: icon.maxY (24) + maximumGap (40) == 64; top at icon.minY (0).
        XCTAssertTrue(isOpened(CGRect(x: 900, y: 64, width: 300, height: 200)))
        XCTAssertFalse(isOpened(CGRect(x: 900, y: 65, width: 300, height: 200)))
        XCTAssertTrue(isOpened(CGRect(x: 900, y: 0, width: 300, height: 200)))
        XCTAssertFalse(isOpened(CGRect(x: 900, y: -1, width: 300, height: 200)))

        // Horizontal overlap: minX <= icon.maxX (1030) and maxX >= icon.minX (1000).
        XCTAssertTrue(isOpened(CGRect(x: 1030, y: 24, width: 300, height: 200)))
        XCTAssertFalse(isOpened(CGRect(x: 1031, y: 24, width: 300, height: 200)))
        XCTAssertTrue(isOpened(CGRect(x: 700, y: 24, width: 300, height: 200)))
        XCTAssertFalse(isOpened(CGRect(x: 699, y: 24, width: 300, height: 200)))

        // Width cap: strictly less than maximumWidth (800).
        XCTAssertTrue(isOpened(CGRect(x: 600, y: 24, width: 799, height: 200)))
        XCTAssertFalse(isOpened(CGRect(x: 600, y: 24, width: 800, height: 200)))

        // Any non-zero layer (including negative) counts as opened from the icon.
        XCTAssertTrue(isOpened(CGRect(x: 0, y: 500, width: 900, height: 600), layer: -1))
    }
}
