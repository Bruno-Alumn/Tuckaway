//
//  SetupCheckTests.swift
//  TuckawayUnitTests
//

import XCTest

// "Check Your Setup": which of the known reasons Tuckaway can't hide anything are
// present, from values the caller measured. Every reason is a value here so the
// wording and ordering are covered by tests rather than by looking at the window.
final class SetupCheckTests: XCTestCase {
    private func inputs(hidingUnavailable: Bool = false,
                        runsNativeHiding: Bool = true,
                        accessibility: Bool = true,
                        separateBar: Bool = false,
                        screenRecording: Bool = true,
                        hiddenIcons: Int = 2,
                        layoutReadable: Bool? = true,
                        arrowOnScreen: Bool = true) -> SetupCheck.Inputs {
        SetupCheck.Inputs(hidingUnavailable: hidingUnavailable, runsNativeHiding: runsNativeHiding,
                          isAccessibilityGranted: accessibility,
                          usesSeparateBar: separateBar, isScreenRecordingGranted: screenRecording,
                          hiddenIconCount: hiddenIcons, layoutIsReadable: layoutReadable,
                          isArrowOnScreen: arrowOnScreen)
    }

    func testAPlaceWithoutLocationAccessIsReported() {
        var withPlaces = inputs()
        withPlaces.placesNeedLocation = true
        XCTAssertEqual(SetupCheck.issues(withPlaces), [.missingLocation])
        withPlaces.isLocationUnasked = true
        XCTAssertEqual(SetupCheck.issues(withPlaces), [.locationNotAsked], "a profile from another Mac")
        withPlaces.placesNeedLocation = false
        XCTAssertEqual(SetupCheck.issues(withPlaces), [])
        // Without Accessibility nothing hides at all; that comes first, alone.
        var noAccess = inputs(accessibility: false)
        noAccess.placesNeedLocation = true
        XCTAssertEqual(SetupCheck.issues(noAccess), [.missingAccessibility])
    }

    // Hiding works regardless, so it comes last and on every system.
    func testALoginItemMacOSTurnedOffIsReported() {
        for native in [true, false] {
            var off = inputs(runsNativeHiding: native)
            off.isLoginItemOff = true
            XCTAssertEqual(SetupCheck.issues(off), [.loginItemOff])
        }
    }

    // The sandboxed build shows Export and Import; without this both panels fail.
    func testTheSandboxedBuildMayReadAndWriteTheFilesTheUserPicks() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("hidden/Hidden.entitlements")
        let entitlements = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any]
        XCTAssertEqual(entitlements?["com.apple.security.app-sandbox"] as? Bool, true)
        XCTAssertEqual(entitlements?["com.apple.security.files.user-selected.read-write"] as? Bool, true)
    }

    // On macOS 27 nothing hides without it, which is its own issue.
    func testClicksOnTheMenuBarNeedAccessibilityBeforeMacOS27() {
        for native in [true, false] {
            for granted in [true, false] {
                var clicks = inputs(runsNativeHiding: native, accessibility: granted)
                clicks.usesMenuBarClicks = true
                let expected: [SetupCheck.Issue] = granted ? [] : native ? [.missingAccessibility] : [.menuBarClicksNeedAccess]
                XCTAssertEqual(SetupCheck.issues(clicks), expected)
            }
        }
        XCTAssertEqual(SetupCheck.issues(inputs(runsNativeHiding: false, accessibility: false)), [])
    }

    func testAWorkingSetupReportsNothing() {
        XCTAssertEqual(SetupCheck.issues(inputs()), [])
        XCTAssertEqual(SetupCheck.issues(inputs(runsNativeHiding: false)), [])
    }

    // Hiding needs no permission there, but the separate bar does.
    func testTheSeparateBarsPermissionsAreCheckedBeforeMacOS27() {
        XCTAssertEqual(SetupCheck.issues(inputs(runsNativeHiding: false, accessibility: false, screenRecording: false)), [])
        XCTAssertEqual(SetupCheck.issues(inputs(runsNativeHiding: false, accessibility: false, separateBar: true, screenRecording: false)),
                       [.missingScreenRecording, .separateBarCannotClick])
    }

    // The App Store build on macOS 27 can't hide anything, so "everything looks
    // right" would be false whatever else is true.
    func testABuildThatCantHideSaysSoAndNothingElse() {
        XCTAssertEqual(SetupCheck.issues(inputs(hidingUnavailable: true, runsNativeHiding: false)),
                       [.hidingUnavailable])
        XCTAssertEqual(SetupCheck.issues(inputs(hidingUnavailable: true, runsNativeHiding: false,
                                               arrowOnScreen: false)),
                       [.hidingUnavailable])
    }

    // Without Accessibility nothing about the sections can be judged, so the
    // other hiding problems would only be noise.
    func testMissingAccessibilityStandsAlone() {
        XCTAssertEqual(SetupCheck.issues(inputs(accessibility: false, separateBar: true, screenRecording: false,
                                               hiddenIcons: 0)),
                       [.missingAccessibility])
    }

    func testTheSeparateBarNeedsScreenRecording() {
        XCTAssertEqual(SetupCheck.issues(inputs(separateBar: true, screenRecording: false)), [.missingScreenRecording])
        XCTAssertEqual(SetupCheck.issues(inputs(separateBar: false, screenRecording: false)), [],
                       "the bar is off, so the permission doesn't matter")
    }

    func testNoHiddenIconsIsReportedOnlyOnceTheLayoutCanBeRead() {
        XCTAssertEqual(SetupCheck.issues(inputs(hiddenIcons: 0)), [.nothingToHide])
        XCTAssertEqual(SetupCheck.issues(inputs(hiddenIcons: 0, layoutReadable: nil)), [],
                       "the sections aren't read there")
    }

    // It said everything looked right.
    func testIconsThatHaventBeenReadAreNotCalledRight() {
        XCTAssertEqual(SetupCheck.issues(inputs(hiddenIcons: 0, layoutReadable: false)), [.layoutUnread])
        XCTAssertEqual(SetupCheck.issues(inputs(accessibility: false, layoutReadable: false)), [.missingAccessibility])
        // Trying in vain is a fault, whatever an earlier reading found.
        var failed = inputs(hiddenIcons: 0, layoutReadable: false)
        failed.didLayoutReadFail = true
        XCTAssertEqual(SetupCheck.issues(failed), [.layoutReadFailed])
        for hiddenIcons in [0, 2] {
            failed = inputs(hiddenIcons: hiddenIcons)
            failed.didLayoutReadFail = true
            XCTAssertEqual(SetupCheck.issues(failed), [.layoutReadFailed])
        }
        XCTAssertEqual(SetupCheck.issues(inputs(runsNativeHiding: false, layoutReadable: false)), [])
    }

    func testBothSectionProblemsAreReportedTogether() {
        XCTAssertEqual(SetupCheck.issues(inputs(separateBar: true, screenRecording: false, hiddenIcons: 0)),
                       [.missingScreenRecording, .nothingToHide])
    }

    // On 13–26 hiding needs no permission and the sections aren't read; the
    // arrow is the one thing that can be lost.
    func testOlderSystemsOnlyCheckTheArrow() {
        XCTAssertEqual(SetupCheck.issues(inputs(runsNativeHiding: false, accessibility: false,
                                               screenRecording: false, hiddenIcons: 0)),
                       [])
        XCTAssertEqual(SetupCheck.issues(inputs(runsNativeHiding: false, arrowOnScreen: false)), [.arrowOffScreen])
    }

    func testASeparatorPastTheArrowIsReported() {
        var misplaced = inputs(runsNativeHiding: false)
        misplaced.isSeparatorMisplaced = true
        XCTAssertEqual(SetupCheck.issues(misplaced), [.separatorMisplaced])
        misplaced = inputs(runsNativeHiding: false, arrowOnScreen: false)
        misplaced.isSeparatorMisplaced = true
        XCTAssertEqual(SetupCheck.issues(misplaced), [.arrowOffScreen], "one repair fixes both")
        misplaced = inputs()
        misplaced.isSeparatorMisplaced = true
        XCTAssertEqual(SetupCheck.issues(misplaced), [], "macOS 27 hides without it")
    }

    func testOnlyASeparatorSeenPastTheArrowIsMisplaced() {
        let left = CGPoint(x: 100, y: 10), right = CGPoint(x: 200, y: 10)
        XCTAssertFalse(MenuBarOrder.isMisplaced(left, onHiddenSideOf: right, isLTR: true))
        XCTAssertTrue(MenuBarOrder.isMisplaced(right, onHiddenSideOf: left, isLTR: true))
        XCTAssertTrue(MenuBarOrder.isMisplaced(left, onHiddenSideOf: right, isLTR: false))
        XCTAssertFalse(MenuBarOrder.isMisplaced(right, onHiddenSideOf: left, isLTR: false))
        for (item, boundary) in [(nil, left), (right, nil), (right, .zero), (.zero, left)] as [(CGPoint?, CGPoint?)] {
            XCTAssertFalse(MenuBarOrder.isMisplaced(item, onHiddenSideOf: boundary, isLTR: true), "not on screen")
        }
    }

    func testMenuBarOrderProjectsItemsAcrossDisplaysInLTRAndRTL() {
        let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let external = CGRect(x: 1512, y: 0, width: 2560, height: 1440)
        // Arrow on laptop: 412pt from right edge (midX = 1100).
        let arrow = CGRect(x: 1090, y: 958, width: 20, height: 24)
        // Separator on external: 672pt from right edge (midX = 3400) -> hidden side in LTR despite larger global X.
        let hiddenExternal = CGRect(x: 3390, y: 1416, width: 20, height: 24)
        // Separator on external: 172pt from right edge (midX = 3900) -> visible side (misplaced) in LTR.
        let visibleExternal = CGRect(x: 3890, y: 1416, width: 20, height: 24)

        XCTAssertTrue(MenuBarOrder.isItem(hiddenExternal, on: external, onHiddenSideOf: arrow, on: laptop, isLTR: true))
        XCTAssertFalse(MenuBarOrder.isMisplaced(hiddenExternal, on: external, onHiddenSideOf: arrow, on: laptop, isLTR: true))
        XCTAssertFalse(MenuBarOrder.isItem(visibleExternal, on: external, onHiddenSideOf: arrow, on: laptop, isLTR: true))
        XCTAssertTrue(MenuBarOrder.isMisplaced(visibleExternal, on: external, onHiddenSideOf: arrow, on: laptop, isLTR: true))

        // RTL: arrow 300pt from laptop left edge; hiddenExternal 500pt from external left edge (hidden side).
        let rtlArrow = CGRect(x: 290, y: 958, width: 20, height: 24)
        let rtlHidden = CGRect(x: 2002, y: 1416, width: 20, height: 24)
        let rtlVisible = CGRect(x: 1612, y: 1416, width: 20, height: 24)
        XCTAssertTrue(MenuBarOrder.isItem(rtlHidden, on: external, onHiddenSideOf: rtlArrow, on: laptop, isLTR: false))
        XCTAssertTrue(MenuBarOrder.isMisplaced(rtlVisible, on: external, onHiddenSideOf: rtlArrow, on: laptop, isLTR: false))

        // Unplaced .zero frames are neither placed nor misplaced.
        XCTAssertFalse(MenuBarOrder.isItem(.zero, on: laptop, onHiddenSideOf: arrow, on: laptop, isLTR: true))
        XCTAssertFalse(MenuBarOrder.isMisplaced(.zero, on: laptop, onHiddenSideOf: arrow, on: laptop, isLTR: true))
    }

    // Hiding widens the separator to twice the widest display, so its window reaches
    // over the displays beside its own, and macOS says it's on one of those.
    func testAWidenedSeparatorIsJudgedByItsOwnDisplay() {
        let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let portrait = CGRect(x: -1080, y: 0, width: 1080, height: 1920)
        let wide = CGRect(x: -3640, y: 0, width: 2560, height: 1440)
        let arrow = CGRect(x: 1190, y: 958, width: 20, height: 24)
        let widened = CGRect(x: 1190 - 5120, y: 958, width: 5120, height: 24)
        for screen in [laptop, portrait, wide] {
            XCTAssertTrue(MenuBarOrder.isItem(widened, on: screen, onHiddenSideOf: arrow, on: laptop, isLTR: true), "\(screen)")
        }
        // The always-hidden separator, pushed off its display by the other one.
        let pushed = CGRect(x: widened.minX - 20, y: 958, width: 20, height: 24)
        let farLeft = CGRect(x: -5560, y: 0, width: 1920, height: 1080)
        XCTAssertTrue(MenuBarOrder.isItem(pushed, on: farLeft, onHiddenSideOf: widened, on: wide, isLTR: true))

        let rtlLaptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let rtlPortrait = CGRect(x: 1512, y: 0, width: 1080, height: 1920)
        let rtlWide = CGRect(x: 2592, y: 0, width: 2560, height: 1440)
        let rtlArrow = CGRect(x: 302, y: 958, width: 20, height: 24)
        let rtlWidened = CGRect(x: 322, y: 958, width: 5120, height: 24)
        for screen in [rtlLaptop, rtlPortrait, rtlWide] {
            XCTAssertTrue(MenuBarOrder.isItem(rtlWidened, on: screen, onHiddenSideOf: rtlArrow, on: rtlLaptop, isLTR: false), "\(screen)")
        }
    }

    // On 27 Tuckaway's own items always show, so a stale frame there isn't
    // reported as a lost arrow.
    func testMacOS27DoesntReportTheArrow() {
        XCTAssertEqual(SetupCheck.issues(inputs(arrowOnScreen: false)), [])
    }

    func testTheArrowCountsAsReachableUntilItsBeenMeasured() {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        XCTAssertTrue(MenuBarRescue.isReachable(arrowFrame: nil, screenFrames: [screen]))
        XCTAssertTrue(MenuBarRescue.isReachable(arrowFrame: CGRect(x: 0, y: 0, width: 30, height: 24),
                                                screenFrames: [screen]))
        XCTAssertTrue(MenuBarRescue.isReachable(arrowFrame: CGRect(x: 1804, y: 1145, width: 30, height: 24),
                                                screenFrames: [screen]), "a few points over the edge")
        XCTAssertFalse(MenuBarRescue.isReachable(arrowFrame: CGRect(x: -400, y: 1145, width: 30, height: 24),
                                                 screenFrames: [screen]))
    }

    func testLoginItemOffAppendsAfterEarlyBlockersAndAlwaysLast() {
        var unavailable = inputs(hidingUnavailable: true, runsNativeHiding: false)
        unavailable.isLoginItemOff = true
        XCTAssertEqual(SetupCheck.issues(unavailable), [.hidingUnavailable, .loginItemOff])

        var noAccess = inputs(runsNativeHiding: true, accessibility: false, separateBar: true, screenRecording: false, hiddenIcons: 0)
        noAccess.isLoginItemOff = true
        XCTAssertEqual(SetupCheck.issues(noAccess), [.missingAccessibility, .loginItemOff])

        var allNative = inputs(runsNativeHiding: true, separateBar: true, screenRecording: false, hiddenIcons: 0)
        allNative.placesNeedLocation = true
        allNative.isLoginItemOff = true
        XCTAssertEqual(SetupCheck.issues(allNative),
                       [.missingScreenRecording, .nothingToHide, .missingLocation, .loginItemOff])
    }

    func testLegacyIssuesIgnoreNativeFlagsAndFollowPriorityOrder() {
        var nativeOnly = inputs(runsNativeHiding: false, hiddenIcons: 0, layoutReadable: false)
        nativeOnly.didLayoutReadFail = true
        nativeOnly.placesNeedLocation = true
        nativeOnly.isLocationUnasked = true
        XCTAssertEqual(SetupCheck.issues(nativeOnly), [])

        var allLegacyOffScreen = inputs(runsNativeHiding: false, accessibility: false,
                                        separateBar: true, screenRecording: false, arrowOnScreen: false)
        allLegacyOffScreen.isSeparatorMisplaced = true
        allLegacyOffScreen.usesMenuBarClicks = true
        allLegacyOffScreen.isLoginItemOff = true
        XCTAssertEqual(SetupCheck.issues(allLegacyOffScreen),
                       [.arrowOffScreen, .missingScreenRecording, .separateBarCannotClick, .menuBarClicksNeedAccess, .loginItemOff])

        var allLegacyMisplaced = inputs(runsNativeHiding: false, accessibility: false,
                                        separateBar: true, screenRecording: false, arrowOnScreen: true)
        allLegacyMisplaced.isSeparatorMisplaced = true
        allLegacyMisplaced.usesMenuBarClicks = true
        allLegacyMisplaced.isLoginItemOff = true
        XCTAssertEqual(SetupCheck.issues(allLegacyMisplaced),
                       [.separatorMisplaced, .missingScreenRecording, .separateBarCannotClick, .menuBarClicksNeedAccess, .loginItemOff])

        XCTAssertEqual(SetupCheck.issues(inputs(runsNativeHiding: false, accessibility: false,
                                                separateBar: true, screenRecording: true)),
                       [.separateBarCannotClick])
    }

    func testNativeLayoutAndLocationEdgeCases() {
        var failedWithNilLayout = inputs(runsNativeHiding: true, layoutReadable: nil)
        failedWithNilLayout.didLayoutReadFail = true
        XCTAssertEqual(SetupCheck.issues(failedWithNilLayout), [.layoutReadFailed])

        XCTAssertEqual(SetupCheck.issues(inputs(runsNativeHiding: true, hiddenIcons: 5, layoutReadable: false)),
                       [.layoutUnread])

        var unaskedWithoutPlaces = inputs(runsNativeHiding: true)
        unaskedWithoutPlaces.placesNeedLocation = false
        unaskedWithoutPlaces.isLocationUnasked = true
        XCTAssertEqual(SetupCheck.issues(unaskedWithoutPlaces), [])
    }
}
