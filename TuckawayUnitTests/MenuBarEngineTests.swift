//
//  MenuBarEngineTests.swift
//  HiddenBarTests
//
//  Copyright © 2026 Dwarves Foundation. All rights reserved.
//

import AppKit
import CoreAudio
import CoreMediaIO
import XCTest

// The engine sources are compiled straight into this bundle (no host app), so
// the tests never put items in the real menu bar, never need Accessibility, and
// never touch the private visibility API.

// MARK: - Fakes

final class FakeItems: MenuBarItemProvider {
    private let bar: NSStatusBar
    let toggleItem: NSStatusItem
    let separatorItem: NSStatusItem
    var alwaysHiddenItem: NSStatusItem?

    init() {
        // This test bundle has no host app. Bootstrap AppKit before creating
        // status items so older macOS versions have a WindowServer connection.
        _ = NSApplication.shared
        bar = NSStatusBar()
        toggleItem = bar.statusItem(withLength: NSStatusItem.variableLength)
        separatorItem = bar.statusItem(withLength: 1)
        alwaysHiddenItem = bar.statusItem(withLength: 20)
        // AppKit reuses default autosave names ("Item-0"..."Item-2") across tests
        // in the same xctest process, so reset visibility to a fresh bar.
        toggleItem.isVisible = true
        alwaysHiddenItem?.isVisible = true
    }
}

private extension NativeVisibilityEngine {
    // These quit, the others run.
    func quit(_ bundles: String...) {
        let all: Set = ["com.always", "com.hidden", "com.visible", "com.other", "com.busy", "com.next", "com.quit"]
        leaveOutQuitApps { all.subtracting(bundles) }
    }
}

final class FakeInventory: MenuBarInventoryProviding {
    var isAuthorized = true
    var items: [MenuBarInventoryItem] = []
    var authorizationRequests = 0
    var snapshots = 0
    var lastSnapshotMissedMenuBar = false

    func requestAuthorization() {
        authorizationRequests += 1
    }

    func snapshot(completion: @escaping ([MenuBarInventoryItem]) -> Void) {
        snapshots += 1
        if holdsSnapshots { return heldSnapshots.append(completion) }
        completion(items)
    }
    // The real read takes a while and answers later.
    var holdsSnapshots = false
    private var heldSnapshots: [([MenuBarInventoryItem]) -> Void] = []
    func answerHeldSnapshots() {
        answer(heldSnapshots)
    }
    // Each runs on its own, so a later one can overtake a slow one.
    func answerHeldSnapshotsNewestFirst() {
        answer(heldSnapshots.reversed())
    }
    private func answer(_ held: [([MenuBarInventoryItem]) -> Void]) {
        heldSnapshots = []
        held.forEach { $0(items) }
    }
    var partialSnapshots = 0
    func snapshot(of bundles: Set<String>, completion: @escaping ([MenuBarInventoryItem]) -> Void) {
        partialSnapshots += 1
        let wanted = { (items: [MenuBarInventoryItem]) in
            completion(items.filter { $0.bundleIdentifier.map(bundles.contains) ?? false })
        }
        if holdsSnapshots { return heldSnapshots.append(wanted) }
        wanted(items)
    }
}

final class FakeAssertion: NativeVisibilityAssertion {
    let allowed: [String]
    private(set) var isInvalidated = false
    var onInvalidate: (() -> Void)?

    init(allowed: [String]) {
        self.allowed = allowed
    }

    func invalidate() {
        isInvalidated = true
        onInvalidate?()
    }
}

// Hands every activation to the test, which decides when and how it completes.
final class FakeVisibility: NativeVisibilityProviding {
    struct Request {
        let systemItems: [Int]
        let bundles: [String]
        let completion: (Result<NativeVisibilityAssertion, Error>) -> Void
    }

    var isAvailable = true
    var requests: [Request] = []

    func activate(allowedSystemItems: [Int],
                  allowedBundleIdentifiers: [String],
                  completion: @escaping (Result<NativeVisibilityAssertion, Error>) -> Void) {
        requests.append(Request(systemItems: allowedSystemItems, bundles: allowedBundleIdentifiers, completion: completion))
    }

    @discardableResult
    func succeed(_ index: Int) -> FakeAssertion {
        let assertion = FakeAssertion(allowed: requests[index].bundles)
        requests[index].completion(.success(assertion))
        return assertion
    }

    func fail(_ index: Int) {
        requests[index].completion(.failure(NSError(domain: "test", code: 1)))
    }
}

final class FakeCaptureActivity: CaptureActivityMonitoring {
    var isActive = false
    var onChange: (() -> Void)?

    func set(_ active: Bool) {
        isActive = active
        onChange?()
    }
}

// Stands in for the menu-bar clock: the test clicks it and decides when a press
// has been handled.
final class FakeClock: MenuBarClockProviding {
    var onClick: ((CGPoint) -> Void)?
    var presses: [(location: CGPoint, completion: () -> Void)] = []

    func press(at location: CGPoint, completion: @escaping () -> Void) {
        presses.append((location, completion))
    }

    func click(at location: CGPoint = CGPoint(x: 1900, y: 12)) {
        onClick?(location)
    }
}

private func item(_ bundle: String?, x: CGFloat, width: CGFloat = 24) -> MenuBarInventoryItem {
    return MenuBarInventoryItem(bundleIdentifier: bundle, frame: CGRect(x: x, y: 0, width: width, height: 24))
}

// LTR bar used throughout: always-hidden separator at 1000, the boundary at 1300
// (the separator for the resolver, the arrow for the native engine).
private let alwaysHiddenSeparator = CGRect(x: 1000, y: 0, width: 20, height: 24)
private let separator = CGRect(x: 1300, y: 0, width: 20, height: 24)
private let mainDisplay = MenuBarDisplay(identifier: "main",
                                         appKitFrame: CGRect(x: 0, y: 0, width: 2000, height: 1000),
                                         accessibilityFrame: CGRect(x: 0, y: 0, width: 2000, height: 1000))

// MARK: - Layout resolver

final class MenuBarLayoutResolverTests: XCTestCase {
    func testLTRSectionsFollowSeparators() {
        let layout = MenuBarLayoutResolver.resolve(
            inventory: [item("com.always", x: 900), item("com.hidden", x: 1100), item("com.visible", x: 1400)],
            separatorFrame: separator, alwaysHiddenSeparatorFrame: alwaysHiddenSeparator, displays: [mainDisplay],
            isLTR: true, excludingBundle: nil)
        XCTAssertEqual(layout?.sections, ["com.always": .alwaysHidden, "com.hidden": .hidden, "com.visible": .visible])
    }

    // Accessibility may report the icons on another display than the arrow's window.
    func testTuckawaysOwnItemIsFoundOnAnotherDisplay() {
        let other = MenuBarDisplay(identifier: "other", appKitFrame: CGRect(x: 2000, y: 0, width: 1000, height: 800),
                                   accessibilityFrame: CGRect(x: 2000, y: 200, width: 1000, height: 800))
        func matches(_ x: CGFloat, y: CGFloat = 0, isLTR: Bool = true) -> Bool {
            MenuBarLayoutResolver.isOwnItem(at: CGRect(x: x, y: y, width: 20, height: 24), window: CGRect(x: 1300, y: 970, width: 20, height: 24),
                                            displays: [mainDisplay, other], isLTR: isLTR)
        }
        XCTAssertTrue(matches(1301))
        XCTAssertFalse(matches(1304))
        XCTAssertTrue(matches(2300, y: 200), "as far from the right edge")
        XCTAssertFalse(matches(2320, y: 200))
        XCTAssertFalse(matches(2300, y: 200, isLTR: false))
    }

    func testRTLSectionsAreMirrored() {
        // RTL: arrow on the left, separator just right of it, hidden further right.
        let rtlSeparator = CGRect(x: 300, y: 0, width: 20, height: 24)
        let rtlAlwaysHidden = CGRect(x: 600, y: 0, width: 20, height: 24)
        let layout = MenuBarLayoutResolver.resolve(
            inventory: [item("com.visible", x: 200), item("com.hidden", x: 450), item("com.always", x: 700)],
            separatorFrame: rtlSeparator, alwaysHiddenSeparatorFrame: rtlAlwaysHidden, displays: [mainDisplay],
            isLTR: false, excludingBundle: nil)
        XCTAssertEqual(layout?.sections, ["com.always": .alwaysHidden, "com.hidden": .hidden, "com.visible": .visible])
    }

    func testWithoutAlwaysHiddenSeparatorEverythingLeftIsHidden() {
        let layout = MenuBarLayoutResolver.resolve(
            inventory: [item("com.far", x: 100), item("com.near", x: 1200)],
            separatorFrame: separator, alwaysHiddenSeparatorFrame: nil, displays: [mainDisplay],
            isLTR: true, excludingBundle: nil)
        XCTAssertEqual(layout?.sections, ["com.far": .hidden, "com.near": .hidden])
    }

    func testMostVisibleItemWinsForABundle() {
        let layout = MenuBarLayoutResolver.resolve(
            inventory: [item("com.split", x: 1100), item("com.split", x: 1400),
                        item("com.pair", x: 900), item("com.pair", x: 1100)],
            separatorFrame: separator, alwaysHiddenSeparatorFrame: alwaysHiddenSeparator, displays: [mainDisplay],
            isLTR: true, excludingBundle: nil)
        XCTAssertEqual(layout?.sections["com.split"], .visible)
        XCTAssertEqual(layout?.sections["com.pair"], .hidden)
    }

    func testSkipsOwnSystemAndUnidentifiedItems() {
        let layout = MenuBarLayoutResolver.resolve(
            inventory: [item("com.brunoalumn.tuckaway", x: 1100), item("com.apple.MenuBarAgent", x: 1100),
                        item(nil, x: 1100), item("com.app", x: 1100)],
            separatorFrame: separator, alwaysHiddenSeparatorFrame: nil, displays: [mainDisplay],
            isLTR: true, excludingBundle: "com.brunoalumn.tuckaway")
        XCTAssertEqual(layout?.sections, ["com.app": .hidden])
    }

    func testBundlesAreFilteredAndSorted() {
        let layout = MenuBarLayout(sections: ["b": .visible, "a": .visible, "c": .hidden, "d": .alwaysHidden])
        XCTAssertEqual(layout.bundles(in: [.visible]), ["a", "b"])
        XCTAssertEqual(layout.bundles(in: [.visible, .hidden]), ["a", "b", "c"])
    }

    func testVisibleOnEitherDisplayWinsForABundle() {
        let builtIn = MenuBarDisplay(identifier: "built-in",
                                     appKitFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                     accessibilityFrame: CGRect(x: 0, y: 0, width: 1512, height: 982))
        let external = MenuBarDisplay(identifier: "external",
                                     appKitFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
                                     accessibilityFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1440))
        // The arrow is 200 points from the right edge of the built-in display.
        // It therefore projects to x=3872 on the external display, not x=1310.
        let boundary = CGRect(x: 1300, y: 950, width: 20, height: 24)
        let layout = MenuBarLayoutResolver.resolve(
            inventory: [item("com.visible.somewhere", x: 1400),
                        MenuBarInventoryItem(bundleIdentifier: "com.visible.somewhere", frame: CGRect(x: 3900, y: 12, width: 24, height: 24)),
                        MenuBarInventoryItem(bundleIdentifier: "com.hidden.everywhere", frame: CGRect(x: 3700, y: 12, width: 24, height: 24))],
            separatorFrame: boundary, alwaysHiddenSeparatorFrame: nil,
            displays: [builtIn, external], isLTR: true, excludingBundle: nil)

        XCTAssertEqual(layout?.sections["com.visible.somewhere"], .visible)
        XCTAssertEqual(layout?.sections["com.hidden.everywhere"], .hidden)
    }

    func testUnassignedThirdPartyItemMakesLayoutUnavailable() {
        let layout = MenuBarLayoutResolver.resolve(
            inventory: [MenuBarInventoryItem(bundleIdentifier: "com.unknown", frame: CGRect(x: 5000, y: 0, width: 24, height: 24))],
            separatorFrame: separator, alwaysHiddenSeparatorFrame: nil,
            displays: [mainDisplay], isLTR: true, excludingBundle: nil)
        XCTAssertNil(layout)
    }

    func testUnreadableAppFailsOpenToVisible() {
        let unreadable = MenuBarInventoryItem(bundleIdentifier: "com.busy.app", frame: .zero, isUnreadable: true)
        let layout = MenuBarLayoutResolver.resolve(
            inventory: [unreadable, item("com.hidden", x: 1100)],
            separatorFrame: separator, alwaysHiddenSeparatorFrame: nil,
            displays: [mainDisplay], isLTR: true, excludingBundle: nil)

        XCTAssertEqual(layout?.sections["com.busy.app"], .visible)
        XCTAssertEqual(layout?.sections["com.hidden"], .hidden)
    }

    func testUnreadableAppWinsOverAReadableHiddenItem() {
        let unreadable = MenuBarInventoryItem(bundleIdentifier: "com.busy.app", frame: .zero, isUnreadable: true)
        let layout = MenuBarLayoutResolver.resolve(
            inventory: [item("com.busy.app", x: 1100), unreadable],
            separatorFrame: separator, alwaysHiddenSeparatorFrame: nil,
            displays: [mainDisplay], isLTR: true, excludingBundle: nil)

        XCTAssertEqual(layout?.sections["com.busy.app"], .visible)
    }

    func testOffDisplaySeparatorReturnsNil() {
        let offDisplay = CGRect(x: 5000, y: 0, width: 20, height: 24)
        let items = [item("com.hidden", x: 1100), item("com.visible", x: 1400)]
        XCTAssertNil(MenuBarLayoutResolver.resolve(
            inventory: items, separatorFrame: offDisplay, alwaysHiddenSeparatorFrame: nil,
            displays: [mainDisplay], isLTR: true, excludingBundle: nil))
        XCTAssertNil(MenuBarLayoutResolver.resolve(
            inventory: items, separatorFrame: separator, alwaysHiddenSeparatorFrame: offDisplay,
            displays: [mainDisplay], isLTR: true, excludingBundle: nil))
    }

    func testExactMidpointTiesResolveToHiddenInLTRAndRTL() {
        // LTR: always-hidden midX is 1010, separator midX is 1310.
        let ltr = MenuBarLayoutResolver.resolve(
            inventory: [item("com.atSep", x: 1298), item("com.atAlways", x: 998)],
            separatorFrame: separator, alwaysHiddenSeparatorFrame: alwaysHiddenSeparator,
            displays: [mainDisplay], isLTR: true, excludingBundle: nil)
        XCTAssertEqual(ltr?.sections, ["com.atSep": .hidden, "com.atAlways": .hidden])

        // RTL: separator midX is 310, always-hidden midX is 610.
        let rtlSeparator = CGRect(x: 300, y: 0, width: 20, height: 24)
        let rtlAlwaysHidden = CGRect(x: 600, y: 0, width: 20, height: 24)
        let rtl = MenuBarLayoutResolver.resolve(
            inventory: [item("com.atSep", x: 298), item("com.atAlways", x: 598)],
            separatorFrame: rtlSeparator, alwaysHiddenSeparatorFrame: rtlAlwaysHidden,
            displays: [mainDisplay], isLTR: false, excludingBundle: nil)
        XCTAssertEqual(rtl?.sections, ["com.atSep": .hidden, "com.atAlways": .hidden])
    }

    func testMultiDisplayRTLProjectsBothSeparatorsAcrossDifferentWidths() {
        let builtIn = MenuBarDisplay(identifier: "built-in",
                                     appKitFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                     accessibilityFrame: CGRect(x: 0, y: 0, width: 1512, height: 982))
        let external = MenuBarDisplay(identifier: "external",
                                      appKitFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
                                      accessibilityFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1440))
        // RTL anchors to each display's left edge: separator at 310pt from builtIn.minX
        // projects to 1822 on external; always-hidden at 610pt from external.minX projects to 610 on builtIn.
        let rtlSeparator = CGRect(x: 300, y: 950, width: 20, height: 24)
        let rtlAlwaysHidden = CGRect(x: 2112, y: 1410, width: 20, height: 24)
        let layout = MenuBarLayoutResolver.resolve(
            inventory: [
                item("com.in.visible", x: 200), item("com.in.hidden", x: 450), item("com.in.always", x: 700),
                item("com.ext.visible", x: 1700), item("com.ext.hidden", x: 1950), item("com.ext.always", x: 2200),
            ],
            separatorFrame: rtlSeparator, alwaysHiddenSeparatorFrame: rtlAlwaysHidden,
            displays: [builtIn, external], isLTR: false, excludingBundle: nil)
        XCTAssertEqual(layout?.sections, [
            "com.in.visible": .visible, "com.in.hidden": .hidden, "com.in.always": .alwaysHidden,
            "com.ext.visible": .visible, "com.ext.hidden": .hidden, "com.ext.always": .alwaysHidden,
        ])
    }

    func testMergeAlwaysHiddenIntoHiddenPreservesVisible() {
        var layout = MenuBarLayout(sections: ["com.always": .alwaysHidden, "com.hidden": .hidden, "com.visible": .visible])
        layout.mergeAlwaysHiddenIntoHidden()
        XCTAssertEqual(layout.sections, ["com.always": .hidden, "com.hidden": .hidden, "com.visible": .visible])
    }
}

// MARK: - Native engine

final class NativeVisibilityEngineTests: XCTestCase {
    private var items: FakeItems!
    private var inventory: FakeInventory!
    private var visibility: FakeVisibility!
    private var capture: FakeCaptureActivity!
    private var clock: FakeClock!

    override func setUp() {
        super.setUp()
        items = FakeItems()
        inventory = FakeInventory()
        inventory.items = [item("com.always", x: 900), item("com.hidden", x: 1100), item("com.visible", x: 1400)]
        visibility = FakeVisibility()
        capture = FakeCaptureActivity()
        clock = FakeClock()
    }

    private func makeEngine() -> NativeVisibilityEngine {
        let items = self.items!
        return NativeVisibilityEngine(items: items, inventory: inventory, visibility: visibility,
                                      captureActivity: capture, clock: clock,
                                      ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                      itemFrame: { $0 === items.toggleItem ? separator : alwaysHiddenSeparator },
                                      displays: { [mainDisplay] },
                                      isLTR: { true })
    }

    func testCollapseKeepsOnlyVisibleAppsAndSystemItems() {
        let engine = makeEngine()
        var results: [CollapseResult] = []
        engine.collapse { results.append($0) }

        XCTAssertEqual(engine.state, .calibrating)
        XCTAssertEqual(visibility.requests.first?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
        XCTAssertEqual(visibility.requests.first?.systemItems, NativeVisibilityEngine.systemItemsToKeep)
        XCTAssertFalse(items.separatorItem.isVisible, "the arrow is the boundary; no separator needed")

        visibility.succeed(0)
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertEqual(results, [.collapsed])

        engine.expand()
        XCTAssertFalse(items.separatorItem.isVisible)
    }

    func testOnlyWhatIsntAllowedCountsAsHidden() {
        let engine = makeEngine()
        XCTAssertFalse(engine.isHiding("com.hidden"), "nothing is held yet")
        engine.collapse { _ in }
        visibility.succeed(0)
        XCTAssertTrue(engine.isHiding("com.hidden"))
        XCTAssertTrue(engine.isHiding("com.openedSince"))
        XCTAssertFalse(engine.isHiding("com.visible"))
        XCTAssertFalse(engine.isHiding("com.brunoalumn.tuckaway"))
        XCTAssertFalse(engine.isHiding("com.apple.controlcenter"))
        engine.expand()
        XCTAssertFalse(engine.isHiding("com.hidden"))
    }

    // In a full-screen Space every app reports no status items; hiding all of
    // them would empty the bar once the Space is left.
    func testAReadWhileTheMenuBarIsntShowingKeepsTheLastLayout() {
        let engine = makeEngine()
        engine.collapse { _ in }
        visibility.succeed(0)
        engine.invalidateLayout()

        inventory.items = []
        inventory.lastSnapshotMissedMenuBar = true
        engine.collapse { _ in }

        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
        XCTAssertFalse(engine.didLastReadFail)
    }

    func testAReadWhileTheMenuBarIsntShowingWithNoEarlierLayoutHidesNothing() {
        let engine = makeEngine()
        inventory.items = []
        inventory.lastSnapshotMissedMenuBar = true
        var results: [CollapseResult] = []
        engine.collapse { results.append($0) }

        XCTAssertEqual(results, [.unavailable])
        XCTAssertTrue(visibility.requests.isEmpty)
    }

    // Check Your Setup tells a bar that can't be read from one that has changed.
    func testAReadThatFailsIsRememberedUntilOneWorks() {
        let engine = makeEngine(), all = inventory.items
        XCTAssertFalse(engine.didLastReadFail, "not tried yet")
        inventory.items = []
        inventory.lastSnapshotMissedMenuBar = true
        engine.collapse { _ in }
        XCTAssertTrue(engine.didLastReadFail)
        engine.invalidateLayout()
        XCTAssertTrue(engine.didLastReadFail, "an app opening fixes nothing")
        inventory.items = all
        inventory.lastSnapshotMissedMenuBar = false
        engine.collapse { _ in }
        XCTAssertFalse(engine.didLastReadFail)
        visibility.succeed(0)
        engine.invalidateLayout()
        XCTAssertNil(engine.layout)
        XCTAssertFalse(engine.didLastReadFail)
        // An icon on no display, with an earlier reading still there.
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        engine.expand()
        XCTAssertNotNil(engine.layout)
        inventory.items = all.map { MenuBarInventoryItem(bundleIdentifier: $0.bundleIdentifier, frame: $0.frame.offsetBy(dx: 0, dy: 50_000)) }
        engine.collapse { _ in }
        XCTAssertTrue(engine.didLastReadFail)
        XCTAssertTrue(engine.isStuckOpen)
        // Presentation mode hides without a reading, and then by the earlier one.
        engine.setPresenting(true)
        XCTAssertFalse(engine.isStuckOpen)
        engine.collapse { _ in }
        engine.setPresenting(false)
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertFalse(engine.isStuckOpen)
        visibility.succeed(visibility.requests.count - 1)
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        engine.expand()
        visibility.succeed(visibility.requests.count - 1)
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertTrue(engine.didLastReadFail)
        XCTAssertFalse(engine.isStuckOpen)
        // Read with those still hidden.
        inventory.items = all
        engine.collapse { _ in }
        XCTAssertFalse(engine.didLastReadFail)
    }

    // Check Your Setup said hiding does nothing.
    func testAlwaysHiddenIconsAndTheAppInUseCountAsHidable() {
        let engine = makeEngine()
        XCTAssertEqual(engine.hidableIconCount, 0, "not read yet")
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: false)
        inventory.items = [item("com.always", x: 900), item("com.hidden", x: 1400)]
        engine.collapse { _ in }
        XCTAssertEqual(engine.hiddenItems.count, 0)
        XCTAssertEqual(engine.hidableIconCount, 1)
        visibility.succeed(visibility.requests.count - 1)
        engine.expand()
        inventory.items[1] = item("com.hidden", x: 1100)
        engine.invalidateLayout()
        engine.setActiveApp("com.hidden")
        engine.collapse { _ in }
        XCTAssertEqual(engine.hiddenItems.count, 0)
        XCTAssertEqual(engine.hidableIconCount, 2)
        engine.resolveNewApp("com.always", keepVisible: true)
        XCTAssertEqual(engine.hidableIconCount, 1)
    }

    func testAlwaysHiddenSeparatorFollowsTheSectionSetting() {
        let engine = makeEngine()
        engine.updateAlwaysHiddenSection(enabled: false, separatorHidden: false)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 0)

        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: false)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 20)

        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 0)

        engine.expand()
        XCTAssertEqual(items.alwaysHiddenItem?.length, 20)
    }

    // Hiding the always-hidden section takes its separator with it, as it did
    // before macOS 27; it only goes once the icons are actually hidden.
    func testAlwaysHiddenSeparatorHidesWithItsSection() {
        let engine = makeEngine()
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: false)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 20)

        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 20, "read where it is before hiding anything")
        visibility.succeed(visibility.requests.count - 1)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 0)
        XCTAssertEqual(items.alwaysHiddenItem?.isVisible, false, "out of the bar, not just zero width")

        engine.collapse { _ in }
        XCTAssertEqual(items.alwaysHiddenItem?.length, 0, "does not flash while collapsing")
        visibility.succeed(visibility.requests.count - 1)

        engine.expand()
        XCTAssertEqual(items.alwaysHiddenItem?.length, 0, "does not flash while expanding")
        visibility.succeed(visibility.requests.count - 1)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 0)

        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: false)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 20)
        XCTAssertEqual(items.alwaysHiddenItem?.isVisible, true)
    }

    // Enabling the section while collapsed creates a fresh, visible separator;
    // it must leave the bar like the rest of the collapsed section.
    func testAlwaysHiddenSeparatorEnabledWhileCollapsedStaysOutOfTheBar() {
        let engine = makeEngine()
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)

        items.alwaysHiddenItem?.isVisible = true
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: false)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 0)
        XCTAssertEqual(items.alwaysHiddenItem?.isVisible, false)

        engine.expand()
        XCTAssertEqual(items.alwaysHiddenItem?.length, 20)
        XCTAssertEqual(items.alwaysHiddenItem?.isVisible, true)
    }

    // Turning the section off never reached the engine, so with separators
    // hidden its icons stayed gone however often the bar was expanded.
    func testTurningTheAlwaysHiddenSectionOffShowsItsIconsAgain() {
        let engine = makeEngine()
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        let held = visibility.succeed(visibility.requests.count - 1)
        let requests = visibility.requests.count

        engine.updateAlwaysHiddenSection(enabled: false, separatorHidden: false)

        XCTAssertTrue(held.isInvalidated)
        XCTAssertEqual(visibility.requests.count, requests, "nothing is hidden any more")
    }

    func testTurningTheAlwaysHiddenSectionOffWhileCollapsedMakesItsIconsHidden() {
        let engine = makeEngine()
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        visibility.succeed(visibility.requests.count - 1)
        engine.collapse { _ in }
        let collapsed = visibility.succeed(visibility.requests.count - 1)
        XCTAssertEqual(engine.hiddenItems.compactMap(\.bundleIdentifier), ["com.hidden"])

        engine.updateAlwaysHiddenSection(enabled: false, separatorHidden: false)
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertFalse(collapsed.isInvalidated)
        XCTAssertEqual(Set(engine.hiddenItems.compactMap(\.bundleIdentifier)), ["com.always", "com.hidden"])

        engine.expand()
        XCTAssertTrue(collapsed.isInvalidated)
    }

    // With separators hidden only the apps that show are read, and one without an
    // icon goes from the last full read.
    func testAnAppThatQuitsIsLeftOutWhenTheBarIsReadInPart() {
        let engine = makeEngine()
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        visibility.succeed(visibility.requests.count - 1)
        let all = inventory.items
        func hideWithoutIt() {
            engine.quit("com.hidden")
            inventory.items = all.filter { $0.bundleIdentifier != "com.hidden" }
            engine.collapse { _ in }
            visibility.succeed(visibility.requests.count - 1)
            XCTAssertEqual(engine.hiddenItems, [])
            inventory.items = all
            engine.quit()
        }
        hideWithoutIt()
        engine.expand()
        visibility.succeed(visibility.requests.count - 1)
        inventory.holdsSnapshots = true
        engine.collapse { _ in }
        engine.quit("com.hidden")
        inventory.answerHeldSnapshots()
        inventory.holdsSnapshots = false
        visibility.succeed(visibility.requests.count - 1)
        XCTAssertEqual(engine.hiddenItems, [], "quit while the bar was read")

        engine.expand()
        visibility.succeed(visibility.requests.count - 1)
        hideWithoutIt()
        engine.peekHiddenSection { _ in }
        visibility.succeed(visibility.requests.count - 1)
        engine.refreshHiddenItemFrames { _ in }
        XCTAssertEqual(engine.hiddenItems.compactMap(\.bundleIdentifier), ["com.hidden"])
        engine.quit("com.hidden")
        XCTAssertEqual(engine.hiddenItems, [], "only the refresh had found it")

        engine.endPeek()
        engine.expand()
        visibility.succeed(visibility.requests.count - 1)
        hideWithoutIt()
        engine.peekHiddenSection { _ in }
        visibility.succeed(visibility.requests.count - 1)
        inventory.holdsSnapshots = true
        var fresh: [MenuBarInventoryItem]?
        engine.refreshHiddenItemFrames { fresh = $0 }
        engine.quit("com.hidden")
        inventory.answerHeldSnapshots()
        XCTAssertEqual(engine.hiddenItems, [], "quit while it was asked")
        XCTAssertEqual(fresh, [], "nor is its old place clicked")
    }

    // Each app that opens or quits asks.
    func testWhichAppsRunIsntAskedBeforeTheBarWasRead() {
        let engine = makeEngine()
        var asked = 0
        engine.leaveOutQuitApps { asked += 1; return [] }
        XCTAssertEqual(asked, 0)
        engine.collapse { _ in }
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(engine.hiddenItems, [])
    }

    // The engine gives no answer to a collapse the layout change cancels, so the
    // controller goes by the state from before to know to collapse again.
    func testACollapseCancelledByALayoutChangeCountsAsCollapsing() {
        let engine = makeEngine()
        var results: [CollapseResult] = []
        XCTAssertFalse(engine.state.isCollapsedOrCollapsing)
        engine.collapse { results.append($0) }
        XCTAssertTrue(engine.state.isCollapsedOrCollapsing)

        engine.invalidateLayout()
        XCTAssertTrue(visibility.succeed(0).isInvalidated)
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertTrue(results.isEmpty)

        engine.collapse { results.append($0) }
        visibility.succeed(1)
        XCTAssertEqual(results, [.collapsed])
    }

    func testAlwaysHiddenSeparatorStaysWhenItsSectionCannotBeHidden() {
        let engine = makeEngine()
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        visibility.fail(visibility.requests.count - 1)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 20)
    }

    func testUnavailableAPIFailsOpen() {
        visibility.isAvailable = false
        let engine = makeEngine()
        var result: CollapseResult?
        engine.collapse { result = $0 }

        XCTAssertEqual(result, .unavailable)
        XCTAssertEqual(engine.state, .unavailable)
        XCTAssertTrue(visibility.requests.isEmpty)
    }

    func testMissingAccessibilityAsksAndRetriesLater() {
        inventory.isAuthorized = false
        let engine = makeEngine()
        var results: [CollapseResult] = []
        engine.collapse { results.append($0) }

        XCTAssertEqual(results, [.unavailable])
        XCTAssertEqual(inventory.authorizationRequests, 1)
        XCTAssertTrue(visibility.requests.isEmpty, "never guess which icons to hide")

        inventory.isAuthorized = true
        engine.collapse { results.append($0) }
        XCTAssertEqual(visibility.requests.count, 1, "works once the permission is granted")
    }

    func testActivationFailureReportsUnavailable() {
        let engine = makeEngine()
        var result: CollapseResult?
        engine.collapse { result = $0 }
        visibility.fail(0)

        XCTAssertEqual(result, .unavailable)
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 0, "the always-hidden separator only shows when enabled")
    }

    // Timeouts are fired by hand: spinning the run loop here lets AppKit tear
    // down earlier tests' status items mid-test.
    private func makeEngine(timeouts: @escaping (@escaping () -> Void) -> Void) -> NativeVisibilityEngine {
        let items = self.items!
        return NativeVisibilityEngine(items: items, inventory: inventory, visibility: visibility,
                                      captureActivity: capture, clock: clock,
                                      ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                      itemFrame: { $0 === items.toggleItem ? separator : alwaysHiddenSeparator },
                                      displays: { [mainDisplay] },
                                      isLTR: { true },
                                      afterActivationTimeout: timeouts)
    }

    func testUnansweredActivationTimesOutSoTheNextCollapseWorks() {
        var timeouts: [() -> Void] = []
        let engine = makeEngine { timeouts.append($0) }
        var results: [CollapseResult] = []
        engine.collapse { results.append($0) }
        XCTAssertEqual(engine.state, .calibrating)

        timeouts[0]()
        XCTAssertEqual(results, [.unavailable])
        XCTAssertEqual(engine.state, .expanded)

        // The next collapse is no longer swallowed, and a late answer to the
        // first one is thrown away.
        engine.collapse { results.append($0) }
        XCTAssertEqual(visibility.requests.count, 2)
        let late = visibility.succeed(0)
        XCTAssertTrue(late.isInvalidated)
        visibility.succeed(1)
        XCTAssertEqual(results, [.unavailable, .collapsed])
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testAnsweredActivationDoesNotTimeOut() {
        var timeouts: [() -> Void] = []
        let engine = makeEngine { timeouts.append($0) }
        var results: [CollapseResult] = []
        engine.collapse { results.append($0) }
        visibility.succeed(0)

        timeouts[0]()
        XCTAssertEqual(results, [.collapsed])
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testExpandDropsTheRestriction() {
        let engine = makeEngine()
        engine.collapse { _ in }
        let collapsed = visibility.succeed(0)

        engine.expand()
        XCTAssertTrue(collapsed.isInvalidated)
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(visibility.requests.count, 1)
    }

    func testExpandKeepsAlwaysHiddenSectionHiddenAndSwapsWithoutFlashing() {
        let engine = makeEngine()
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        // Expanded with separators hidden: everything but always-hidden is shown.
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.hidden", "com.visible"])
        visibility.succeed(visibility.requests.count - 1)

        engine.collapse { _ in }
        let collapseIndex = visibility.requests.count - 1
        XCTAssertEqual(visibility.requests[collapseIndex].bundles, ["com.brunoalumn.tuckaway", "com.visible"])
        let collapsed = visibility.succeed(collapseIndex)

        var newIsActiveWhenOldDropped = false
        collapsed.onInvalidate = { newIsActiveWhenOldDropped = true }
        engine.expand()
        let expandIndex = visibility.requests.count - 1
        XCTAssertEqual(visibility.requests[expandIndex].bundles, ["com.brunoalumn.tuckaway", "com.hidden", "com.visible"])
        XCTAssertFalse(collapsed.isInvalidated, "the old restriction stays until the new one is active")
        visibility.succeed(expandIndex)
        XCTAssertTrue(newIsActiveWhenOldDropped)
    }

    func testSectionsAreNotReadWhileSomethingIsHidden() {
        let engine = makeEngine()
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        visibility.succeed(visibility.requests.count - 1)
        let snapshotsBefore = inventory.snapshots

        // Hidden items would report stale positions now: the always-hidden app
        // isn't re-read (only the shown ones are), and there's no full read.
        inventory.items = [item("com.always", x: 1450), item("com.hidden", x: 1100), item("com.visible", x: 1400)]
        engine.collapse { _ in }
        XCTAssertEqual(inventory.snapshots, snapshotsBefore)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
    }

    func testExpandDuringActivationDropsTheLateResult() {
        let engine = makeEngine()
        var results: [CollapseResult] = []
        engine.collapse { results.append($0) }

        engine.expand()
        let late = visibility.succeed(0)

        XCTAssertTrue(late.isInvalidated, "a restriction nobody wants any more is released")
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(results, [])
    }

    func testDisplayChangeFailsOpenUntilTheNextFreshSnapshot() {
        let engine = makeEngine()
        engine.collapse { _ in }
        let collapsed = visibility.succeed(0)

        engine.invalidateLayout()
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertTrue(collapsed.isInvalidated)
    }

    // MARK: Microphone and camera (#437)

    func testCollapseWhileCapturingHoldsNoRestriction() {
        capture.isActive = true
        let engine = makeEngine()
        var results: [CollapseResult] = []
        engine.collapse { results.append($0) }

        XCTAssertEqual(results, [.collapsed], "the bar keeps the state the user asked for")
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertTrue(visibility.requests.isEmpty, "assessment mode would hide the recording indicators")
    }

    func testCaptureStartingWhileCollapsedDropsTheRestriction() {
        let engine = makeEngine()
        engine.collapse { _ in }
        let collapsed = visibility.succeed(0)

        capture.set(true)
        XCTAssertTrue(collapsed.isInvalidated)
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertEqual(visibility.requests.count, 1)
    }

    func testCaptureStoppingHidesAgainFromAFreshRead() {
        let engine = makeEngine()
        engine.collapse { _ in }
        visibility.succeed(0)
        capture.set(true)
        let snapshotsBefore = inventory.snapshots

        // The bar is unrestricted while capturing, so the sections are re-read.
        inventory.items = [item("com.hidden", x: 1100), item("com.moved", x: 1400)]
        capture.set(false)
        XCTAssertEqual(inventory.snapshots, snapshotsBefore + 1)
        XCTAssertEqual(visibility.requests.count, 2)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.moved"])
        let restored = visibility.succeed(1)
        XCTAssertFalse(restored.isInvalidated)
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testExpandWhileCapturingThenStoppingRestoresTheExpandedPresentation() {
        let engine = makeEngine()
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        visibility.succeed(visibility.requests.count - 1)
        engine.collapse { _ in }
        let collapsed = visibility.succeed(visibility.requests.count - 1)

        capture.set(true)
        XCTAssertTrue(collapsed.isInvalidated)
        let requestsWhileCapturing = visibility.requests.count
        engine.expand()
        XCTAssertEqual(visibility.requests.count, requestsWhileCapturing, "nothing is hidden while capturing, not even always-hidden")

        capture.set(false)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.hidden", "com.visible"])
    }

    func testCaptureStartingDuringActivationDropsTheResultButStillCollapses() {
        let engine = makeEngine()
        var results: [CollapseResult] = []
        engine.collapse { results.append($0) }

        capture.set(true)
        let late = visibility.succeed(0)

        XCTAssertTrue(late.isInvalidated)
        XCTAssertEqual(results, [.collapsed])
        XCTAssertEqual(engine.state, .collapsed)
    }

    // The notice of a short recording comes after it ended, so the activation
    // that ran into it is the only thing that saw it.
    func testACaptureOnlyAnActivationSawStillHidesAgain() {
        let engine = makeEngine()
        engine.collapse { _ in }
        capture.isActive = true
        XCTAssertTrue(visibility.succeed(0).isInvalidated)
        capture.set(false)
        XCTAssertEqual(visibility.requests.count, 2)
        visibility.succeed(1)
        XCTAssertTrue(engine.isHiding("com.hidden"))
    }

    func testUnchangedCaptureStateLeavesTheRestrictionAlone() {
        let engine = makeEngine()
        engine.collapse { _ in }
        let collapsed = visibility.succeed(0)

        capture.set(false)
        XCTAssertFalse(collapsed.isInvalidated)
        XCTAssertEqual(visibility.requests.count, 1)
    }

    // MARK: Clock → Notification Center (#410)

    func testClockIsWatchedOnlyWhileARestrictionIsHeld() {
        let engine = makeEngine()
        XCTAssertNil(clock.onClick)

        engine.collapse { _ in }
        XCTAssertNil(clock.onClick, "nothing is restricted until the activation lands")
        visibility.succeed(0)
        XCTAssertNotNil(clock.onClick)

        engine.expand()
        XCTAssertNil(clock.onClick, "an unrestricted clock opens Notification Center by itself")
    }

    func testClockClickLiftsTheRestrictionAroundAPress() {
        let engine = makeEngine()
        engine.collapse { _ in }
        let collapsed = visibility.succeed(0)

        let location = CGPoint(x: 1950, y: 12)
        clock.click(at: location)
        XCTAssertTrue(collapsed.isInvalidated, "macOS ignores the clock while restricted")
        XCTAssertEqual(clock.presses.count, 1)
        XCTAssertEqual(clock.presses.first?.location, location)
        XCTAssertEqual(visibility.requests.count, 1, "the restriction comes back only after the press")

        clock.presses[0].completion()
        XCTAssertEqual(visibility.requests.count, 2)
        XCTAssertEqual(visibility.requests[1].bundles, visibility.requests[0].bundles, "the same apps stay visible")
        visibility.succeed(1)
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertNotNil(clock.onClick, "the next click is handled the same way")
    }

    func testClockClickWhileExpandedKeepsTheAlwaysHiddenSectionHidden() {
        let engine = makeEngine()
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        let expanded = visibility.succeed(visibility.requests.count - 1)

        clock.click()
        XCTAssertTrue(expanded.isInvalidated)
        clock.presses[0].completion()
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.hidden", "com.visible"])
    }

    func testExpandDuringAClockPressIsNotUndone() {
        let engine = makeEngine()
        engine.collapse { _ in }
        visibility.succeed(0)

        clock.click()
        engine.expand()
        clock.presses[0].completion()

        XCTAssertEqual(visibility.requests.count, 1, "no restriction comes back after the user expanded")
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertNil(clock.onClick)
    }

    func testClockClickDuringAnActivationLeavesItAlone() {
        let engine = makeEngine()
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        let expanded = visibility.succeed(visibility.requests.count - 1)
        var results: [CollapseResult] = []
        engine.collapse { results.append($0) }

        // Lifting the held assertion now would cancel the collapse in flight, and
        // a cancelled collapse never reports back.
        clock.click()
        XCTAssertTrue(clock.presses.isEmpty)
        XCTAssertFalse(expanded.isInvalidated)

        visibility.succeed(visibility.requests.count - 1)
        XCTAssertEqual(results, [.collapsed])
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testVisibleAppChangesDuringClockPressWaitAndApplyAfterPress() {
        let engine = makeEngine()
        engine.collapse { _ in }
        visibility.succeed(0)

        clock.click()
        XCTAssertEqual(clock.presses.count, 1)
        XCTAssertEqual(visibility.requests.count, 1)

        engine.setActiveApp("com.hidden")
        XCTAssertEqual(visibility.requests.count, 1, "must not re-activate before the clock press finishes")

        clock.presses[0].completion()
        XCTAssertEqual(visibility.requests.count, 2)
        XCTAssertEqual(visibility.requests[1].bundles, ["com.brunoalumn.tuckaway", "com.hidden", "com.visible"])
        visibility.succeed(1)

        clock.click()
        XCTAssertEqual(clock.presses.count, 2)
        engine.setActiveApp(nil)
        engine.setProfile(["com.hidden"])
        XCTAssertEqual(visibility.requests.count, 2, "profile change waits for the clock press too")

        clock.presses[1].completion()
        XCTAssertEqual(visibility.requests.count, 3)
        XCTAssertEqual(visibility.requests[2].bundles, ["com.brunoalumn.tuckaway", "com.hidden"])
        visibility.succeed(2)
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testResolveAllowsAlwaysHiddenSeparatorOnAnotherDisplay() throws {
        let external = MenuBarDisplay(identifier: "external",
                                      appKitFrame: CGRect(x: 2000, y: 0, width: 1000, height: 800),
                                      accessibilityFrame: CGRect(x: 2000, y: 200, width: 1000, height: 800))
        // Arrow is 690pt from mainDisplay's right edge (midX = 1310); always-hidden
        // separator is 990pt from external's right edge (midX = 2010 -> projects to midX = 1010 on mainDisplay).
        let layout = try XCTUnwrap(MenuBarLayoutResolver.resolve(
            inventory: [item("com.visible", x: 1400), item("com.hidden", x: 1100), item("com.always", x: 900)],
            separatorFrame: separator,
            alwaysHiddenSeparatorFrame: CGRect(x: 2000, y: 776, width: 20, height: 24),
            displays: [mainDisplay, external],
            isLTR: true,
            excludingBundle: "com.brunoalumn.tuckaway"))
        XCTAssertEqual(layout.sections["com.visible"], .visible)
        XCTAssertEqual(layout.sections["com.hidden"], .hidden)
        XCTAssertEqual(layout.sections["com.always"], .alwaysHidden)
    }

    func testCaptureRoundTripPreservesAlwaysHiddenWithVisibleSeparator() {
        let items = self.items!
        items.alwaysHiddenItem?.isVisible = true
        let engine = NativeVisibilityEngine(items: items, inventory: inventory, visibility: visibility,
                                            captureActivity: capture, clock: clock,
                                            ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                            itemFrame: { item in
                                                guard item.isVisible else { return nil }
                                                return item === items.toggleItem ? separator : alwaysHiddenSeparator
                                            },
                                            displays: { [mainDisplay] },
                                            isLTR: { true })
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: false)
        engine.collapse { _ in }
        visibility.succeed(0)
        XCTAssertFalse(items.alwaysHiddenItem!.isVisible)

        capture.set(true)
        XCTAssertTrue(items.alwaysHiddenItem!.isVisible, "separator returns while the whole bar is shown")

        capture.set(false)
        visibility.succeed(visibility.requests.count - 1)
        XCTAssertFalse(items.alwaysHiddenItem!.isVisible, "separator hides again once capture ends")
        XCTAssertEqual(engine.hiddenItems.compactMap { $0.bundleIdentifier }, ["com.hidden"])
    }

    func testCaptureRoundTripPreservesAlwaysHiddenWithHiddenSeparators() {
        let items = self.items!
        items.alwaysHiddenItem?.isVisible = true
        // Uses an itemFrame that does not filter isVisible itself, matching a real
        // hidden NSStatusItem whose window frame is still non-nil.
        let engine = NativeVisibilityEngine(items: items, inventory: inventory, visibility: visibility,
                                            captureActivity: capture, clock: clock,
                                            ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                            itemFrame: { item in
                                                if item === items.toggleItem { return separator }
                                                return item.isVisible ? alwaysHiddenSeparator : .zero
                                            },
                                            displays: { [mainDisplay] },
                                            isLTR: { true })
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        visibility.succeed(0)
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        XCTAssertFalse(items.alwaysHiddenItem!.isVisible)

        capture.set(true)
        capture.set(false)
        visibility.succeed(visibility.requests.count - 1)
        // Always-hidden app must not be demoted into regular hidden when peeking.
        engine.peekHiddenSection { _ in }
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.hidden", "com.visible"])
    }

    func testCaptureRestartingMidRestoreKeepsVisibleSeparatorShown() {
        let items = self.items!
        items.alwaysHiddenItem?.isVisible = true
        let engine = makeEngine()
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: false)
        engine.collapse { _ in }
        visibility.succeed(0)
        XCTAssertFalse(items.alwaysHiddenItem!.isVisible)

        capture.set(true)
        XCTAssertTrue(items.alwaysHiddenItem!.isVisible)

        // Capture ends, restore starts activation, then capture resumes before it completes.
        capture.set(false)
        let pending = visibility.requests.count - 1
        capture.set(true)
        visibility.succeed(pending)
        XCTAssertTrue(items.alwaysHiddenItem!.isVisible, "separator must stay visible while capture is active")
    }

    func testHasCachedSectionReflectsCurrentLayout() {
        let engine = makeEngine()
        XCTAssertFalse(engine.hasCachedSection(for: "com.hidden"))
        engine.collapse { _ in }
        visibility.succeed(0)
        XCTAssertTrue(engine.hasCachedSection(for: "com.visible"))
        XCTAssertTrue(engine.hasCachedSection(for: "com.hidden"))
        XCTAssertFalse(engine.hasCachedSection(for: "com.unknown"))
        engine.invalidateLayout()
        XCTAssertFalse(engine.hasCachedSection(for: "com.hidden"))
    }

    func testExpandClearsPendingVisibleAppChangeFromCancelledCollapse() {
        let engine = makeEngine()
        engine.collapse { _ in }
        engine.setActiveApp("com.hidden")
        engine.expand()
        let requestsBeforeNextCollapse = visibility.requests.count
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        XCTAssertEqual(visibility.requests.count, requestsBeforeNextCollapse + 1, "no stale second activation")
    }

    // MARK: Command-drag suspension

    func testCommandDragSuspendsAndResumesAlwaysHiddenRestrictionWhileExpanded() {
        let engine = makeEngine()
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        let held = visibility.succeed(0)
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertTrue(engine.isHoldingRestriction)
        XCTAssertEqual(items.alwaysHiddenItem?.isVisible, false)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 0)

        engine.suspendRestrictionForCommandDrag()
        XCTAssertTrue(engine.isCommandDragSuspended)
        XCTAssertFalse(engine.isHoldingRestriction)
        XCTAssertTrue(held.isInvalidated)
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(items.alwaysHiddenItem?.isVisible, true)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 20)

        // Calling expand() while suspended must not re-apply the Always Hidden restriction.
        let requestsWhileSuspended = visibility.requests.count
        engine.expand()
        XCTAssertEqual(visibility.requests.count, requestsWhileSuspended)
        XCTAssertFalse(engine.isHoldingRestriction)
        XCTAssertEqual(items.alwaysHiddenItem?.isVisible, true)

        // Resuming re-reads the unrestricted bar (picking up moved icons) and hides the separator again.
        inventory.items = [item("com.always", x: 1100), item("com.hidden", x: 900), item("com.visible", x: 1400)]
        engine.resumeRestrictionAfterCommandDrag()
        XCTAssertFalse(engine.isCommandDragSuspended)
        XCTAssertEqual(visibility.requests.count, requestsWhileSuspended + 1)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.always", "com.visible"])
        let resumed = visibility.succeed(visibility.requests.count - 1)
        XCTAssertFalse(resumed.isInvalidated)
        XCTAssertTrue(engine.isHoldingRestriction)
        XCTAssertEqual(items.alwaysHiddenItem?.isVisible, false)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 0)
    }

    func testCommandDragWhileCollapsedWithHiddenSeparatorsRevealsAllAndResumesOnCollapse() {
        let engine = makeEngine()
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        visibility.succeed(0)
        engine.collapse { _ in }
        let collapsed = visibility.succeed(1)
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertTrue(engine.isHoldingRestriction)
        XCTAssertEqual(items.alwaysHiddenItem?.isVisible, false)

        engine.suspendRestrictionForCommandDrag()
        XCTAssertTrue(collapsed.isInvalidated)
        XCTAssertFalse(engine.isHoldingRestriction)
        XCTAssertEqual(items.alwaysHiddenItem?.isVisible, true)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 20)

        let requests = visibility.requests.count
        engine.expand()
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(visibility.requests.count, requests, "expand while suspended leaves all icons draggable")
        XCTAssertFalse(engine.isHoldingRestriction)
        XCTAssertEqual(items.alwaysHiddenItem?.isVisible, true)

        inventory.items = [item("com.always", x: 1450), item("com.hidden", x: 1100), item("com.visible", x: 1400)]
        var results: [CollapseResult] = []
        engine.collapse { results.append($0) }
        XCTAssertFalse(engine.isCommandDragSuspended)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.always", "com.visible"])
        visibility.succeed(visibility.requests.count - 1)
        XCTAssertEqual(results, [.collapsed])
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertTrue(engine.isHoldingRestriction)
        XCTAssertEqual(items.alwaysHiddenItem?.isVisible, false)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 0)
    }

    func testCommandDragSuspendAndResumeDirectlyWhileCollapsed() {
        let engine = makeEngine()
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: false)
        engine.collapse { _ in }
        let collapsed = visibility.succeed(0)
        XCTAssertTrue(engine.isHoldingRestriction)
        XCTAssertEqual(items.alwaysHiddenItem?.isVisible, false)

        engine.suspendRestrictionForCommandDrag()
        XCTAssertTrue(engine.isCommandDragSuspended)
        XCTAssertTrue(collapsed.isInvalidated)
        XCTAssertFalse(engine.isHoldingRestriction)
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertEqual(items.alwaysHiddenItem?.isVisible, true)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 20)

        // Capture ending while suspended must not re-activate a restriction mid-drag.
        capture.set(true)
        capture.set(false)
        XCTAssertEqual(visibility.requests.count, 1)

        engine.resumeRestrictionAfterCommandDrag()
        XCTAssertFalse(engine.isCommandDragSuspended)
        XCTAssertEqual(visibility.requests.count, 2)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
        visibility.succeed(1)
        XCTAssertTrue(engine.isHoldingRestriction)
        XCTAssertEqual(items.alwaysHiddenItem?.isVisible, false)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 0)
    }

    func testCommandDragDoesNotSuspendPresentationMode() {
        let engine = makeEngine()
        engine.setPresenting(true)
        let presenting = visibility.succeed(0)

        engine.suspendRestrictionForCommandDrag()
        XCTAssertFalse(engine.isCommandDragSuspended)
        XCTAssertFalse(presenting.isInvalidated)
        XCTAssertTrue(engine.isHoldingRestriction)
    }

    func testClockPressWhilePeekingRecomputesLiveAllowListAfterPress() {
        let engine = makeEngine()
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: false)
        engine.collapse { _ in }
        visibility.succeed(0)

        var peeked = false
        engine.peekHiddenSection { peeked = $0 }
        visibility.succeed(1)
        XCTAssertTrue(peeked)

        clock.click()
        XCTAssertEqual(clock.presses.count, 1)

        // While the clock press is in flight, keep an always-hidden app visible;
        // changeVisibleApps waits, and the press completion recomputes the live peek allow-list.
        engine.resolveNewApp("com.always", keepVisible: true)
        let requestsDuringPress = visibility.requests.count
        clock.presses[0].completion()
        XCTAssertEqual(visibility.requests.count, requestsDuringPress + 1)
        XCTAssertEqual(visibility.requests.last?.bundles,
                       ["com.brunoalumn.tuckaway", "com.always", "com.hidden", "com.visible"])
    }
}

// MARK: - Legacy engine

final class LegacyLengthEngineTests: XCTestCase {
    private var suite: TestDefaults!

    override func setUp() {
        super.setUp()
        suite = TestDefaults("LegacyLengthEngine")
    }

    override func tearDown() {
        suite?.remove()
        suite = nil
        super.tearDown()
    }

    func testUsesWidestScreenRegardlessOfDisplayOrder() {
        // Synthetic logical widths, independent of any developer's hardware.
        let configurations: [([CGFloat], CGFloat)] = [
            ([1200], 2400),
            ([800, 1600, 1200], 3200),
            ([2560, 1440, 3840, 1920], 7680)
        ]
        for (configuration, expected) in configurations {
            for widths in [configuration, Array(configuration.reversed())] {
                let items = FakeItems()
                let engine = LegacyLengthEngine(items: items, screenWidths: { widths }, defaults: suite.defaults)
                engine.collapse { _ in }
                XCTAssertEqual(items.separatorItem.length, expected)
            }
        }
    }

    func testDisplayChangesRefreshHiddenSectionsIndependently() {
        // Ordinary expansion must not prevent the always-hidden section from
        // adapting to a newly connected wider display, or to its removal.
        for collapsed in [false, true] {
            for alwaysHiddenEnabled in [false, true] {
                for separatorHidden in [false, true] {
                    let items = FakeItems()
                    var widths: [CGFloat] = [900]
                    let engine = LegacyLengthEngine(items: items, screenWidths: { widths }, defaults: suite.defaults)
                    engine.expand()
                    if collapsed { engine.collapse { _ in } }
                    engine.updateAlwaysHiddenSection(enabled: alwaysHiddenEnabled, separatorHidden: separatorHidden)

                    let transitions: [([CGFloat], CGFloat)] = [
                        ([900, 1800, 1200], 3600), // attach wider screens
                        ([900], 1800),             // detach them
                        ([], 3456),                // temporary empty inventory
                        ([6000], 10000)            // very wide logical display
                    ]
                    for (nextWidths, hiddenLength) in transitions {
                        widths = nextWidths
                        engine.invalidateLayout()
                        let context = "collapsed=\(collapsed), alwaysHidden=\(alwaysHiddenEnabled), separatorHidden=\(separatorHidden), screens=\(widths)"
                        XCTAssertEqual(items.separatorItem.length, collapsed ? hiddenLength : 20, context)
                        XCTAssertEqual(items.alwaysHiddenItem?.length,
                                       alwaysHiddenEnabled ? (separatorHidden ? hiddenLength : 20) : 0, context)
                        XCTAssertEqual(engine.state, collapsed ? .collapsed : .expanded, context)
                    }
                }
            }
        }
    }

    func testRotationAndScalingChangesUseLatestWidths() {
        let items = FakeItems()
        var widths: [CGFloat] = [2400, 1200]
        let engine = LegacyLengthEngine(items: items, screenWidths: { widths }, defaults: suite.defaults)
        engine.collapse { _ in }
        widths = [1350, 2000]
        engine.invalidateLayout()
        XCTAssertEqual(items.separatorItem.length, 4000)
        widths = [1600, 1000]
        engine.invalidateLayout()
        XCTAssertEqual(items.separatorItem.length, 3200)
    }

    func testMissingScreensAndExtremeWidthsStayBounded() {
        for (widths, expected): ([CGFloat], CGFloat) in [([], 3456), ([100], 500), ([8000], 10000)] {
            let items = FakeItems()
            let engine = LegacyLengthEngine(items: items, screenWidths: { widths }, defaults: suite.defaults)
            engine.collapse { _ in }
            XCTAssertEqual(items.separatorItem.length, expected)
        }
    }

    // Widening the separator there only pushes icons around.
    func testAlwaysHiddenSectionStaysNarrowAfterHidingIsGivenUp() {
        suite.defaults.set(true, forKey: "didShowMacOS27HideUnavailableNotice")
        let items = FakeItems()
        let engine = LegacyLengthEngine(items: items, screenWidths: { [900] }, isMacOS27OrLater: true, defaults: suite.defaults)
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 20, "an earlier launch gave up")
        var result: CollapseResult?
        engine.collapse { result = $0 }
        XCTAssertEqual(result, .unavailable)
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 20)
        engine.updateAlwaysHiddenSection(enabled: false, separatorHidden: true)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 0)

        let older = LegacyLengthEngine(items: items, screenWidths: { [900] }, isMacOS27OrLater: false, defaults: suite.defaults)
        older.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 1800)
    }

    func testCollapseAndExpandFlipSeparatorLength() {
        let items = FakeItems()
        let engine = LegacyLengthEngine(items: items, defaults: suite.defaults)
        XCTAssertEqual(engine.state, .expanded)

        var result: CollapseResult?
        engine.collapse { result = $0 }
        XCTAssertEqual(result, .collapsed)
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertEqual(items.alwaysHiddenItem?.length, 20, "collapse leaves the always-hidden item alone")

        engine.expand()
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(items.separatorItem.length, 20)
    }

    func testDegradeHideUnavailableShrinksSeparatorsAndPostsNotificationOnce() {
        for separatorsHidden in [true, false] {
            let localSuite = TestDefaults("LegacyDegrade")
            defer { localSuite.remove() }
            localSuite.defaults.set(true, forKey: "didShowMacOS27HideUnavailableNotice")
            localSuite.defaults.set(separatorsHidden, forKey: "areSeparatorsHidden")

            let items = FakeItems()
            items.separatorItem.length = 1800
            items.alwaysHiddenItem?.length = separatorsHidden ? 1800 : 0

            var notifications = 0
            let observer = NotificationCenter.default.addObserver(
                forName: Notification.Name("legacyHideUnavailable"), object: nil, queue: nil
            ) { _ in
                notifications += 1
            }
            defer { NotificationCenter.default.removeObserver(observer) }

            let engine = LegacyLengthEngine(items: items, screenWidths: { [900] }, isMacOS27OrLater: true,
                                            defaults: localSuite.defaults)
            var results: [CollapseResult] = []
            engine.collapse { results.append($0) }
            engine.collapse { results.append($0) }

            XCTAssertEqual(results, [.unavailable, .unavailable])
            XCTAssertEqual(items.separatorItem.length, 20)
            XCTAssertEqual(items.alwaysHiddenItem?.length, separatorsHidden ? 20 : 0)
            XCTAssertEqual(notifications, 1, "separatorsHidden=\(separatorsHidden)")
        }
    }

    func testHideUnavailableFlagDoesNotAffectOlderMacOS() {
        suite.defaults.set(true, forKey: "didShowMacOS27HideUnavailableNotice")
        var notifications = 0
        let observer = NotificationCenter.default.addObserver(
            forName: Notification.Name("legacyHideUnavailable"), object: nil, queue: nil
        ) { _ in
            notifications += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let items = FakeItems()
        let engine = LegacyLengthEngine(items: items, screenWidths: { [900] }, isMacOS27OrLater: false,
                                        defaults: suite.defaults)
        var result: CollapseResult?
        engine.collapse { result = $0 }

        XCTAssertEqual(result, .collapsed)
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertEqual(items.separatorItem.length, 1800)
        XCTAssertEqual(notifications, 0)
    }

    func testReleasedItemsReportExpandedAndIgnoreMutations() {
        var engine: LegacyLengthEngine!
        weak var weakItems: FakeItems?
        autoreleasepool {
            let items = FakeItems()
            weakItems = items
            engine = LegacyLengthEngine(items: items, screenWidths: { [900] }, isMacOS27OrLater: false,
                                        defaults: suite.defaults)
            engine.collapse { _ in }
            XCTAssertEqual(engine.state, .collapsed)
        }
        XCTAssertNil(weakItems)
        XCTAssertEqual(engine.state, .expanded)

        var result: CollapseResult?
        engine.collapse { result = $0 }
        XCTAssertEqual(result, .collapsed)
        XCTAssertEqual(engine.state, .expanded)
        engine.expand()
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        engine.invalidateLayout()
        XCTAssertEqual(engine.state, .expanded)
    }
}

final class ExpandIconStyleTests: XCTestCase {
    func testStylesCoverStandardTransparentAndEllipsis() {
        XCTAssertEqual(ExpandIconStyle.allCases, [.standard, .transparent, .ellipsis])
        XCTAssertNil(ExpandIconStyle.ellipsis.imageName(expands: true, isLTR: true))
    }

    func testTheArrowsTradePlacesRightToLeft() {
        XCTAssertEqual(ExpandIconStyle.standard.imageName(expands: true, isLTR: true), "ic_expand")
        XCTAssertEqual(ExpandIconStyle.standard.imageName(expands: false, isLTR: true), "ic_collapse")
        XCTAssertEqual(ExpandIconStyle.standard.imageName(expands: true, isLTR: false), "ic_collapse")
        XCTAssertEqual(ExpandIconStyle.standard.imageName(expands: false, isLTR: false), "ic_expand")
    }

    // It vanished from the open bar instead, right to left.
    func testTheTransparentArrowIsTheCollapsedBars() {
        for isLTR in [true, false] {
            XCTAssertEqual(ExpandIconStyle.transparent.imageName(expands: true, isLTR: isLTR), "ic_expand_hidden")
        }
        XCTAssertEqual(ExpandIconStyle.transparent.imageName(expands: false, isLTR: true), "ic_collapse")
        XCTAssertEqual(ExpandIconStyle.transparent.imageName(expands: false, isLTR: false), "ic_expand")
    }
}

final class ActivitySignatureReadingTests: XCTestCase {
    func testMissingAttributesReadAsEmpty() {
        let signature = ActivityRevealMonitor.signature(size: nil, texts: [nil, nil, nil, nil])
        XCTAssertEqual(signature, ActivitySignature(width: 0, text: "\u{1F}\u{1F}\u{1F}"))
    }

    func testSizeAndTextAreRead() {
        var size = CGSize(width: 21.6, height: 22)
        let value = AXValueCreate(.cgSize, &size)
        let signature = ActivityRevealMonitor.signature(size: value, texts: ["Wi-Fi" as CFString, nil, "on" as CFString, nil])
        XCTAssertEqual(signature, ActivitySignature(width: 22, text: "Wi-Fi\u{1F}\u{1F}on\u{1F}"))
    }

    func testANonSizeValueIsIgnored() {
        var point = CGPoint(x: 5, y: 5)
        XCTAssertEqual(ActivityRevealMonitor.signature(size: AXValueCreate(.cgPoint, &point), texts: []).width, 0)
    }
}

// Keeps the listeners as the services do: a second one for the same thing isn't
// added, and a restart loses them all.
private final class FakeCaptureHardware: CaptureHardware {
    struct Listener: Hashable {
        let selector, object: UInt32
        let kind: CaptureKind
    }

    var onChange: (([UInt32]) -> Void)?
    var lists: [CaptureKind: [UInt32]] = [:]
    var capturing: [CaptureKind: Set<UInt32>] = [:]
    var listeners: Set<Listener> = []
    var doubled = 0

    func objects(_ kind: CaptureKind) -> [UInt32] { lists[kind] ?? [] }
    func isCapturing(_ object: UInt32, _ kind: CaptureKind) -> Bool { capturing[kind]?.contains(object) == true }
    func setListening(_ listening: Bool, to selector: UInt32, of object: UInt32, _ kind: CaptureKind) {
        let listener = Listener(selector: selector, object: object, kind: kind)
        if !listening { listeners.remove(listener) } else if !listeners.insert(listener).inserted { doubled += 1 }
    }

    // Tells only who listens, as the services do.
    func change(_ selector: UInt32, of object: UInt32, _ kind: CaptureKind) {
        if listeners.contains(Listener(selector: selector, object: object, kind: kind)) { onChange?([selector]) }
    }

    func watched(_ kind: CaptureKind) -> Set<UInt32> {
        Set(listeners.filter { $0.kind == kind && $0.selector == kind.running }.map(\.object))
    }
}

final class CaptureActivityMonitorTests: XCTestCase {
    private func monitor(_ hardware: FakeCaptureHardware) -> CaptureActivityMonitor {
        CaptureActivityMonitor(hardware: hardware, onMain: { $0() })
    }

    func testAMicrophoneOrCameraInUseIsReported() {
        for kind in CaptureKind.allCases {
            let hardware = FakeCaptureHardware()
            hardware.lists = [kind: [7]]
            let monitor = monitor(hardware)
            var states: [Bool] = []
            monitor.onChange = { [unowned monitor] in states.append(monitor.isActive) }
            hardware.capturing[kind] = [7]
            hardware.change(kind.running, of: 7, kind)
            hardware.capturing[kind] = []
            hardware.change(kind.running, of: 7, kind)
            XCTAssertEqual(states, [true, false], "\(kind)")
        }
    }

    func testAnAppThatStartsUsingSoundIsWatched() {
        let hardware = FakeCaptureHardware()
        hardware.lists = [.microphone: [7, 8], .camera: [7]]
        let monitor = monitor(hardware)
        hardware.lists[.microphone] = [8, 9]
        hardware.capturing[.microphone] = [9]
        hardware.change(CaptureKind.microphone.list, of: CaptureKind.microphone.systemObject, .microphone)
        XCTAssertTrue(monitor.isActive)
        XCTAssertEqual(hardware.watched(.microphone), [8, 9])
        XCTAssertEqual(hardware.watched(.camera), [7])
        XCTAssertEqual(hardware.doubled, 0)
    }

    // A call after the sound service restarted went unnoticed, and the bar hid
    // its recording indicator.
    func testACallIsStillNoticedAfterTheSoundServiceRestarts() throws {
        let hardware = FakeCaptureHardware()
        hardware.lists = [.microphone: [7, 8], .camera: [5]]
        hardware.capturing[.microphone] = [7]
        let monitor = monitor(hardware)
        var states: [Bool] = []
        monitor.onChange = { [unowned monitor] in states.append(monitor.isActive) }
        let restart = try XCTUnwrap(CaptureKind.microphone.restart), system = CaptureKind.microphone.systemObject
        for _ in 0..<2 {
            // The call ended with the old service, and 8 is another app's number now.
            hardware.capturing[.microphone] = []
            hardware.lists[.microphone] = [8, 9]
            hardware.listeners = hardware.listeners.filter { $0.kind == .camera }
            states = []
            hardware.onChange?([restart])
            XCTAssertEqual(states, [false])
            XCTAssertEqual(hardware.watched(.microphone), [8, 9])
            XCTAssertEqual(hardware.watched(.camera), [5])
            for (selector, object) in [(CaptureKind.microphone.running, UInt32(8)), (CaptureKind.microphone.list, system)] {
                hardware.capturing[.microphone] = [8]
                hardware.change(selector, of: object, .microphone)
                XCTAssertEqual(states.last, true)
            }
            XCTAssertEqual(states.count, 3)
        }
        XCTAssertEqual(hardware.doubled, 0)
        // Told again, it still knows: a service can restart more than once.
        states = []
        hardware.change(restart, of: system, .microphone)
        XCTAssertEqual(states.count, 1)
        XCTAssertEqual(hardware.doubled, 0, "ones that survived aren't added twice")
    }

    func testNothingListensOnceTheMonitorIsGone() {
        let hardware = FakeCaptureHardware()
        hardware.lists = [.microphone: [7], .camera: [5]]
        weak var gone: CaptureActivityMonitor?
        autoreleasepool {
            let monitor = monitor(hardware)
            gone = monitor
            XCTAssertEqual(hardware.listeners.count, 5)
        }
        XCTAssertNil(gone)
        XCTAssertTrue(hardware.listeners.isEmpty)
    }

    func testListSelectorsReRegister() {
        XCTAssertEqual(CaptureActivityMonitor.route([kAudioHardwarePropertyProcessObjectList]), .listChanged)
        XCTAssertEqual(CaptureActivityMonitor.route([UInt32(kCMIOHardwarePropertyDevices)]), .listChanged)
    }

    func testRunningStateOnlyReports() {
        XCTAssertEqual(CaptureActivityMonitor.route([kAudioProcessPropertyIsRunningInput]), .stateChanged)
        XCTAssertEqual(CaptureActivityMonitor.route([UInt32(kCMIODevicePropertyDeviceIsRunningSomewhere)]), .stateChanged)
    }

    func testDiffRegistersOnlyNewObjects() {
        let change = CaptureActivityMonitor.diff(old: [1, 2, 3], new: [2, 3, 4, 4])
        XCTAssertEqual(change.added, [4])
        XCTAssertEqual(change.removed, [1])
        XCTAssertEqual(change.current, [2, 3, 4])
    }

    func testDiffOfUnchangedListDoesNothing() {
        let change = CaptureActivityMonitor.diff(old: [5, 6], new: [5, 6])
        XCTAssertTrue(change.added.isEmpty)
        XCTAssertTrue(change.removed.isEmpty)
    }

    func testAlwaysOnCoreSpeechListenerIsIgnored() {
        XCTAssertTrue(CaptureActivityMonitor.isAlwaysOnSpeechListener(
            path: "/System/Library/PrivateFrameworks/CoreSpeech.framework/corespeechd"))
    }

    func testOrdinaryAudioProcessesAreNotIgnored() {
        XCTAssertFalse(CaptureActivityMonitor.isAlwaysOnSpeechListener(path: "/Applications/Music.app/Contents/MacOS/Music"))
        XCTAssertFalse(CaptureActivityMonitor.isAlwaysOnSpeechListener(path: "/usr/local/bin/corespeechd"))
    }
}

// MARK: - Separate bar on macOS 27

final class HiddenSectionPeekTests: XCTestCase {
    private var items: FakeItems!
    private var inventory: FakeInventory!
    private var visibility: FakeVisibility!

    override func setUp() {
        super.setUp()
        items = FakeItems()
        inventory = FakeInventory()
        inventory.items = [item("com.always", x: 900), item("com.hidden", x: 1100), item("com.visible", x: 1400)]
        visibility = FakeVisibility()
    }

    private func makeCollapsedEngine() -> NativeVisibilityEngine {
        let items = self.items!
        let engine = NativeVisibilityEngine(items: items, inventory: inventory, visibility: visibility,
                                            captureActivity: FakeCaptureActivity(), clock: FakeClock(),
                                            ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                            itemFrame: { $0 === items.toggleItem ? separator : alwaysHiddenSeparator },
                                            displays: { [mainDisplay] },
                                            isLTR: { true })
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: false)
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        return engine
    }

    func testHiddenItemsAreTheHiddenSectionsIcons() {
        let engine = makeCollapsedEngine()
        XCTAssertEqual(engine.hiddenItems, [item("com.hidden", x: 1100)])
    }

    // Listed, they'd be counted, clicked at the corner of the screen, and keep
    // the other icons' frames from being refreshed.
    func testItemsWithoutAnIconArentListed() {
        inventory.items += [MenuBarInventoryItem(bundleIdentifier: "com.hung", frame: .zero, isUnreadable: true),
                            MenuBarInventoryItem(bundleIdentifier: "com.blank", frame: CGRect(x: 1080, y: 0, width: 0, height: 24))]
        let engine = makeCollapsedEngine()
        // A profile hides what it doesn't name, the ones that didn't answer too.
        engine.setProfile(["com.visible"])
        XCTAssertEqual(engine.hiddenItems, [item("com.hidden", x: 1100)])
        XCTAssertTrue(engine.appsWatchedForActivity.isSuperset(of: ["com.hidden", "com.hung"]), "it may show an icon later")

        engine.expand()
        inventory.items = [item("com.hidden", x: 1130), item("com.visible", x: 1400),
                           MenuBarInventoryItem(bundleIdentifier: "com.hung", frame: .zero, isUnreadable: true)]
        var fresh: [MenuBarInventoryItem] = []
        engine.refreshHiddenItemFrames { fresh = $0 }
        XCTAssertEqual(fresh, [item("com.hidden", x: 1130)])
    }

    func testPeekShowsTheHiddenSectionAndStaysCollapsed() {
        let engine = makeCollapsedEngine()
        let snapshots = inventory.snapshots
        var results: [Bool] = []
        engine.peekHiddenSection { results.append($0) }

        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.hidden", "com.visible"])
        visibility.succeed(visibility.requests.count - 1)
        XCTAssertEqual(results, [true])
        XCTAssertTrue(engine.isPeeking)
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertEqual(inventory.snapshots, snapshots, "the cached layout is reused, not re-read")

        engine.endPeek()
        XCTAssertFalse(engine.isPeeking)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
    }

    func testCollapseWhilePeekingHidesAgain() {
        let engine = makeCollapsedEngine()
        engine.peekHiddenSection { _ in }
        visibility.succeed(visibility.requests.count - 1)

        var results: [CollapseResult] = []
        engine.collapse { results.append($0) }
        XCTAssertEqual(results, [.collapsed])
        XCTAssertFalse(engine.isPeeking)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
    }

    func testExpandEndsThePeekWithoutHidingAgain() {
        let engine = makeCollapsedEngine()
        engine.peekHiddenSection { _ in }
        let peek = visibility.succeed(visibility.requests.count - 1)
        let requests = visibility.requests.count

        engine.expand()
        XCTAssertFalse(engine.isPeeking)
        XCTAssertTrue(peek.isInvalidated)
        engine.endPeek()
        XCTAssertEqual(visibility.requests.count, requests)
    }

    func testKeepingAnAppVisibleTakesItOutOfTheSeparateBar() {
        let engine = makeCollapsedEngine()
        engine.resolveNewApp("com.hidden", keepVisible: true)
        XCTAssertEqual(engine.hiddenItems, [])
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.hidden", "com.visible"])
    }

    func testPeekNeedsACollapsedBar() {
        let engine = makeCollapsedEngine()
        engine.expand()
        var results: [Bool] = []
        engine.peekHiddenSection { results.append($0) }
        XCTAssertEqual(results, [false])
        XCTAssertFalse(engine.isPeeking)
    }
}

final class MenuBarStripGeometryTests: XCTestCase {
    func testStripSpansTheIconsAtMenuBarHeight() {
        let frames = [CGRect(x: 1205, y: 7.5, width: 36, height: 24), CGRect(x: 1346, y: 7.5, width: 40, height: 24)]
        XCTAssertEqual(MenuBarStripGeometry.strip(covering: frames, menuBarHeight: 39, on: mainDisplay),
                       CGRect(x: 1205, y: 0, width: 181, height: 39))
        XCTAssertNil(MenuBarStripGeometry.strip(covering: [], menuBarHeight: 39, on: mainDisplay))
    }

    func testPixelRectIsLocalScaledAndClipped() {
        let strip = CGRect(x: 1205, y: 0, width: 181, height: 39)
        XCTAssertEqual(MenuBarStripGeometry.pixelRect(of: CGRect(x: 1285, y: 7.5, width: 24, height: 24), in: strip, scale: 2),
                       CGRect(x: 160, y: 15, width: 48, height: 48))
        XCTAssertEqual(MenuBarStripGeometry.pixelRect(of: CGRect(x: 1380, y: 0, width: 20, height: 39), in: strip, scale: 1),
                       CGRect(x: 175, y: 0, width: 6, height: 39), "kept inside the image")
        XCTAssertNil(MenuBarStripGeometry.pixelRect(of: CGRect(x: 10, y: 0, width: 20, height: 20), in: strip, scale: 2))
    }

    // The same icons on a Retina laptop and on a 1x monitor left of and above it:
    // each capture is in its own display's pixels, wherever the display is.
    func testCapturesOnMixedScaleDisplays() {
        let displays = MenuBarDisplayInventory.displays([
            ("laptop", CGRect(x: 0, y: 0, width: 1800, height: 1169)),
            ("monitor", CGRect(x: -2560, y: 600, width: 2560, height: 1440)),
        ])
        for (display, height, scale) in [(displays[0], 39.0, 2.0), (displays[1], 24.0, 1.0)] {
            let frame = display.accessibilityFrame
            let icons = [700.0, 660.0].map { CGRect(x: frame.maxX - $0, y: frame.minY, width: 24, height: height) }
            let strip = MenuBarStripGeometry.strip(covering: icons, menuBarHeight: height, on: display)
            XCTAssertEqual(strip, CGRect(x: frame.maxX - 700, y: frame.minY, width: 64, height: height))
            XCTAssertEqual(strip.flatMap { MenuBarStripGeometry.pixelRect(of: icons[1], in: $0, scale: scale) },
                           CGRect(x: 40 * scale, y: 0, width: 24 * scale, height: height * scale))
        }
    }

    func testAccessibilityAndAppKitRectsRoundTrip() {
        // A second display above the main one: AX y grows downward from the desktop's top.
        let upper = MenuBarDisplay(identifier: "upper",
                                   appKitFrame: CGRect(x: 0, y: 1000, width: 1600, height: 900),
                                   accessibilityFrame: CGRect(x: 0, y: 0, width: 1600, height: 900))
        let icon = CGRect(x: 1200, y: 4, width: 24, height: 24)
        XCTAssertEqual(upper.appKitRect(fromAccessibility: icon), CGRect(x: 1200, y: 1872, width: 24, height: 24))
        XCTAssertEqual(upper.accessibilityRect(fromAppKit: upper.appKitRect(fromAccessibility: icon)), icon)
    }
}

// MARK: - New menu bar apps

final class NewMenuBarAppTrackerTests: XCTestCase {
    func testFirstReadOnlyRecordsWhatIsThere() {
        var tracker = NewMenuBarAppTracker()
        XCTAssertEqual(tracker.observe(MenuBarLayout(sections: ["com.a": .hidden, "com.b": .visible])), [])
        XCTAssertEqual(tracker.known, ["com.a", "com.b"])
        XCTAssertEqual(tracker.pending, [])
        tracker = NewMenuBarAppTracker()
        XCTAssertEqual(tracker.observe(MenuBarLayout(sections: ["com.a": .visible]), unreadable: ["com.a"]), [])
        XCTAssertEqual(tracker.known, ["com.a"], "not new, so not asked about later")
    }

    func testNewAppOnTheHiddenSideStaysVisibleUntilDecided() {
        var tracker = NewMenuBarAppTracker(known: ["com.a"])
        let layout = MenuBarLayout(sections: ["com.a": .hidden, "com.new": .hidden, "com.right": .visible, "com.far": .alwaysHidden])
        XCTAssertEqual(tracker.observe(layout), ["com.far", "com.new"], "a new app already visible needs no question")
        XCTAssertEqual(tracker.applied(to: layout).sections,
                       ["com.a": .hidden, "com.new": .visible, "com.right": .visible, "com.far": .visible])

        XCTAssertEqual(tracker.observe(layout), [], "asked about once")
        tracker.resolve("com.new", keepVisible: false)
        XCTAssertEqual(tracker.applied(to: layout).sections["com.new"], .hidden)

        tracker.resolve("com.far", keepVisible: true)
        XCTAssertEqual(tracker.pending, [])
        XCTAssertEqual(tracker.applied(to: layout).sections["com.far"], .visible, "kept visible wherever its icon is")
        tracker.resolve("com.far", keepVisible: false)
        XCTAssertEqual(tracker.applied(to: layout).sections["com.far"], .alwaysHidden)
    }

    func testStoreRoundTripsThroughUserDefaults() {
        let suite = TestDefaults("NewMenuBarAppTrackerTests")
        defer { suite.remove() }
        let defaults = suite.defaults
        let store = UserDefaultsNewMenuBarAppStore(defaults: defaults)
        XCTAssertNil(store.tracker.known)

        store.tracker = NewMenuBarAppTracker(known: ["com.a", "com.b", "com.c"], pending: ["com.b"], kept: ["com.c"])
        XCTAssertEqual(UserDefaultsNewMenuBarAppStore(defaults: defaults).tracker,
                       NewMenuBarAppTracker(known: ["com.a", "com.b", "com.c"], pending: ["com.b"], kept: ["com.c"]))
    }

    func testPostBaselineUnreadableNewAppWaitsUntilReadable() {
        var tracker = NewMenuBarAppTracker(known: ["com.a"])
        XCTAssertEqual(tracker.observe(MenuBarLayout(sections: ["com.a": .hidden, "com.new": .visible]),
                                       unreadable: ["com.new"]), [])
        XCTAssertEqual(tracker.known, ["com.a"])
        XCTAssertEqual(tracker.pending, [])

        XCTAssertEqual(tracker.observe(MenuBarLayout(sections: ["com.a": .hidden, "com.new": .hidden])), ["com.new"])
        XCTAssertEqual(tracker.known, ["com.a", "com.new"])
        XCTAssertEqual(tracker.pending, ["com.new"])
    }

    func testAppliedDoesNotFabricateAbsentBundles() {
        let tracker = NewMenuBarAppTracker(known: ["com.a", "com.absent"],
                                           pending: ["com.pendingAbsent"],
                                           kept: ["com.keptAbsent"])
        let layout = MenuBarLayout(sections: ["com.a": .hidden])
        XCTAssertEqual(tracker.applied(to: layout).sections, ["com.a": .hidden])
    }
}

final class NativeVisibilityEngineNewAppTests: XCTestCase {
    private var items: FakeItems!
    private var inventory: FakeInventory!
    private var visibility: FakeVisibility!
    private var store: InMemoryNewMenuBarAppStore!

    override func setUp() {
        super.setUp()
        items = FakeItems()
        inventory = FakeInventory()
        inventory.items = [item("com.hidden", x: 1100), item("com.visible", x: 1400)]
        visibility = FakeVisibility()
        store = InMemoryNewMenuBarAppStore()
        store.tracker = NewMenuBarAppTracker(known: ["com.hidden", "com.visible"])
    }

    private func makeEngine() -> NativeVisibilityEngine {
        let items = self.items!
        return NativeVisibilityEngine(items: items, inventory: inventory, visibility: visibility,
                                      captureActivity: FakeCaptureActivity(), clock: FakeClock(),
                                      newApps: store,
                                      ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                      itemFrame: { _ in separator },
                                      displays: { [mainDisplay] },
                                      isLTR: { true })
    }

    func testNewAppIsKeptVisibleAndReported() {
        inventory.items.append(item("com.new", x: 1050))
        let engine = makeEngine()
        var reported: [[String]] = []
        engine.onNewApps = { reported.append($0) }

        engine.collapse { _ in }
        XCTAssertEqual(reported, [["com.new"]])
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.new", "com.visible"])
        visibility.succeed(visibility.requests.count - 1)
        XCTAssertEqual(engine.hiddenItems, [item("com.hidden", x: 1100)], "not offered in the separate bar while undecided")

        engine.expand()
        engine.collapse { _ in }
        XCTAssertEqual(reported, [["com.new"], ["com.new"]], "still undecided, so asked about again")
    }

    func testOnlyUndecidedAppsAreAskedAboutWhenTheyComeBack() {
        inventory.items.append(item("com.new", x: 1050))
        let engine = makeEngine()
        var reported: [[String]] = []
        engine.onNewApps = { reported.append($0) }
        engine.reportUndecidedApps(among: ["com.new"])
        XCTAssertEqual(reported, [], "not read yet")
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        reported = []
        engine.reportUndecidedApps(among: ["com.hidden"])
        XCTAssertEqual(reported, [])
        engine.reportUndecidedApps(among: ["com.hidden", "com.new"])
        XCTAssertEqual(reported, [["com.new"]])
        engine.resolveNewApp("com.new", keepVisible: false)
        engine.reportUndecidedApps(among: ["com.new"])
        XCTAssertEqual(reported, [["com.new"]])
    }

    // It still counted, and Find Hidden Icon listed it.
    func testAQuitAppsIconIsntListedUntilItsBack() {
        inventory.items.append(item("com.other", x: 1050))
        store.tracker.known?.insert("com.other")
        let engine = makeEngine()
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        let both = engine.hiddenItems
        XCTAssertEqual(Set(both.compactMap(\.bundleIdentifier)), ["com.hidden", "com.other"])
        var changes = 0
        let observer = NotificationCenter.default.addObserver(forName: .menuBarEngineHiddenItemsDidChange, object: engine, queue: nil) { _ in changes += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        let requests = visibility.requests.count
        engine.quit("com.other")
        XCTAssertEqual(engine.hiddenItems, [item("com.hidden", x: 1100)])
        engine.quit()
        XCTAssertEqual(engine.hiddenItems, both)
        XCTAssertEqual(changes, 2, "the number by the arrow follows")
        XCTAssertEqual(visibility.requests.count, requests, "without touching the bar")

        // One that quits during a read can still be in what it found.
        engine.quit("com.other")
        engine.expand()
        engine.invalidateLayout()
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        XCTAssertEqual(engine.hiddenItems, [item("com.hidden", x: 1100)])

        // A new app makes the layout unknown, not which apps run.
        engine.expand()
        engine.invalidateLayout()
        engine.quit()
        XCTAssertEqual(engine.hiddenItems, both)
        engine.quit("com.hidden")
        XCTAssertEqual(engine.hiddenItems, [item("com.other", x: 1050)])
    }

    // They went back to what the last full read had found.
    func testAnotherAppQuittingLeavesRefreshedIconsAlone() {
        inventory.items.append(item("com.other", x: 1050))
        store.tracker.known?.insert("com.other")
        let engine = makeEngine()
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        engine.peekHiddenSection { _ in }
        visibility.succeed(visibility.requests.count - 1)
        let all = inventory.items
        inventory.items = [item("com.hidden", x: 1090), item("com.other", x: 1040)]
        engine.refreshHiddenItemFrames { _ in }
        engine.quit("com.visible")
        XCTAssertEqual(engine.hiddenItems, [item("com.other", x: 1040), item("com.hidden", x: 1090)])

        // Put back in its old place, it lay over the one that had moved there, and
        // picking one clicked the other.
        engine.quit("com.hidden")
        inventory.items = [item("com.other", x: 1100)]
        engine.refreshHiddenItemFrames { _ in }
        inventory.items = all
        engine.quit()
        XCTAssertEqual(engine.hiddenItems, [item("com.other", x: 1100)])
        var fresh: [MenuBarInventoryItem] = []
        engine.refreshHiddenItemFrames { fresh = $0 }
        XCTAssertEqual(engine.hiddenItems, fresh)
        XCTAssertEqual(Set(fresh.compactMap(\.bundleIdentifier)), ["com.hidden", "com.other"], "asked for again, it's there")
    }

    // It counted as seen, so the next read hid it without the question.
    func testANewAppThatDoesntAnswerAtFirstIsAskedAboutOnceItDoes() {
        for profile in [nil, ["com.visible"]] as [Set<String>?] {
            store.tracker = NewMenuBarAppTracker(known: ["com.hidden", "com.visible"])
            inventory.items = [item("com.hidden", x: 1100), item("com.visible", x: 1400),
                               MenuBarInventoryItem(bundleIdentifier: "com.new", frame: .zero, isUnreadable: true)]
            let engine = makeEngine()
            engine.setProfile(profile)
            var reported: [[String]] = []
            engine.onNewApps = { reported.append($0) }
            engine.collapse { _ in }
            XCTAssertEqual(reported, [], "nothing to say about it yet")
            XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.new", "com.visible"])
            visibility.succeed(visibility.requests.count - 1)

            engine.expand()
            inventory.items = [item("com.hidden", x: 1100), item("com.visible", x: 1400), item("com.new", x: 1050)]
            engine.collapse { _ in }
            XCTAssertEqual(reported, [["com.new"]])
            XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.new", "com.visible"])
        }
    }

    // macOS puts a new icon at the far left, which is Always Hidden with that
    // section on. The question says the icon shows until it's answered.
    func testANewAppInAlwaysHiddenShowsWithAProfileToo() {
        let separators = self.items!
        let engine = NativeVisibilityEngine(items: separators, inventory: inventory, visibility: visibility,
                                            captureActivity: FakeCaptureActivity(), clock: FakeClock(),
                                            newApps: store, ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                            itemFrame: { $0 === separators.toggleItem ? separator : alwaysHiddenSeparator },
                                            displays: { [mainDisplay] }, isLTR: { true })
        store.tracker = NewMenuBarAppTracker(known: ["com.always", "com.visible"])
        inventory.items = [item("com.new", x: 850), item("com.always", x: 900), item("com.visible", x: 1400)]
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: false)
        // com.always is in the profile, but moving it to Always Hidden wins.
        engine.setProfile(["com.always", "com.visible"])
        engine.collapse { _ in }
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.new", "com.visible"])
        visibility.succeed(visibility.requests.count - 1)

        // As Keep Visible does.
        engine.resolveNewApp("com.new", keepVisible: true)
        engine.setProfile(["com.always", "com.new", "com.visible"])
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.new", "com.visible"])
        visibility.succeed(visibility.requests.count - 1)

        engine.setProfile(["com.visible"])
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"],
                       "a profile without it still hides it")
    }

    // A decision counts even if no read has found the app.
    func testANewAppThatNeverAnswersCanBeHidden() {
        inventory.items.append(MenuBarInventoryItem(bundleIdentifier: "com.new", frame: .zero, isUnreadable: true))
        let engine = makeEngine()
        engine.setProfile(["com.visible"])
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        engine.resolveNewApp("com.new", keepVisible: false)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
        visibility.succeed(visibility.requests.count - 1)
        engine.expand()
        engine.collapse { _ in }
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
    }

    // It may be any app that was busy just then.
    func testANewAppThatDoesntAnswerIsntSavedInAProfile() {
        inventory.items.append(MenuBarInventoryItem(bundleIdentifier: "com.new", frame: .zero, isUnreadable: true))
        var saved: [String]?
        makeEngine().readVisibleApps { saved = $0 }
        XCTAssertEqual(saved, ["com.visible"])

        // Chosen before, in imported settings.
        let engine = makeEngine()
        engine.setProfile(["com.new"])
        engine.readVisibleApps { saved = $0 }
        XCTAssertEqual(saved, ["com.new"])
        store.tracker.kept = ["com.new"]
        let other = makeEngine()
        other.setProfile(["com.visible"])
        other.readVisibleApps { saved = $0 }
        XCTAssertEqual(saved, ["com.visible"], "the profile leaves it out")
        makeEngine().readVisibleApps { saved = $0 }
        XCTAssertEqual(saved, ["com.new", "com.visible"])
    }

    // One Tuckaway knows has a place already.
    func testAKnownAppThatDoesntAnswerIsLeftToTheProfile() {
        inventory.items = [item("com.visible", x: 1400),
                           MenuBarInventoryItem(bundleIdentifier: "com.hidden", frame: .zero, isUnreadable: true)]
        let engine = makeEngine()
        engine.setProfile(["com.visible"])
        engine.collapse { _ in }
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
    }

    func testHidingANewAppWhileCollapsedHidesItRightAway() {
        inventory.items.append(item("com.new", x: 1050))
        let engine = makeEngine()
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)

        engine.resolveNewApp("com.new", keepVisible: false)
        XCTAssertEqual(store.tracker.pending, [])
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
    }

    func testKeepingANewAppVisibleSurvivesTheNextRead() {
        inventory.items.append(item("com.new", x: 1050))
        let engine = makeEngine()
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        engine.resolveNewApp("com.new", keepVisible: true)
        XCTAssertEqual(engine.keptVisibleApps, ["com.new"])

        var reported: [[String]] = []
        engine.onNewApps = { reported.append($0) }
        engine.expand()
        engine.collapse { _ in }
        XCTAssertEqual(reported, [], "decided, so not asked again")
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.new", "com.visible"])
    }
}

// MARK: - Presentation mode

final class PresentationModeTests: XCTestCase {
    private var items: FakeItems!
    private var inventory: FakeInventory!
    private var visibility: FakeVisibility!
    private var capture: FakeCaptureActivity!

    override func setUp() {
        super.setUp()
        items = FakeItems()
        inventory = FakeInventory()
        inventory.items = [item("com.hidden", x: 1100), item("com.visible", x: 1400)]
        visibility = FakeVisibility()
        capture = FakeCaptureActivity()
    }

    private func makeEngine() -> NativeVisibilityEngine {
        let items = self.items!
        return NativeVisibilityEngine(items: items, inventory: inventory, visibility: visibility,
                                      captureActivity: capture, clock: FakeClock(),
                                      ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                      itemFrame: { _ in separator },
                                      displays: { [mainDisplay] },
                                      isLTR: { true })
    }

    private func collapsed() -> NativeVisibilityEngine {
        let engine = makeEngine()
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        return engine
    }

    func testPresentingShowsOnlyTuckaway() {
        let engine = collapsed()
        engine.setPresenting(true)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway"])
        XCTAssertEqual(visibility.requests.last?.systemItems, NativeVisibilityEngine.systemItemsToKeep, "the clock and other system items stay")
    }

    func testExpandingAndCollapsingWhilePresentingChangeNothingUntilItEnds() {
        let engine = collapsed()
        engine.setPresenting(true)
        visibility.succeed(visibility.requests.count - 1)
        let requests = visibility.requests.count

        engine.expand()
        engine.collapse { _ in }
        var peeked: [Bool] = []
        engine.peekHiddenSection { peeked.append($0) }
        XCTAssertEqual(visibility.requests.count, requests)
        XCTAssertEqual(peeked, [false])
        XCTAssertEqual(engine.state, .collapsed)

        engine.setPresenting(false)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
    }

    func testEndingWhileExpandedShowsEverything() {
        let engine = collapsed()
        engine.setPresenting(true)
        let presenting = visibility.succeed(visibility.requests.count - 1)
        engine.expand()

        engine.setPresenting(false)
        XCTAssertTrue(presenting.isInvalidated)
        XCTAssertEqual(engine.state, .expanded)
    }

    func testCaptureEndingWhilePresentingKeepsPresenting() {
        let engine = collapsed()
        engine.setPresenting(true)
        visibility.succeed(visibility.requests.count - 1)

        capture.set(true)
        capture.set(false)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway"])
    }

    func testLayoutInvalidationWhilePresentingKeepsCollapsedUntilPresentationEnds() {
        let engine = collapsed()
        engine.setPresenting(true)
        let presenting = visibility.succeed(visibility.requests.count - 1)
        var stateChanges: [MenuBarEngineState] = []
        let token = NotificationCenter.default.addObserver(
            forName: .menuBarEngineStateDidChange, object: engine, queue: nil
        ) { _ in
            stateChanges.append(engine.state)
        }
        defer { NotificationCenter.default.removeObserver(token) }

        engine.invalidateLayout()
        XCTAssertEqual(engine.state, .collapsed, "arrow must not flip while presentation mode is active")
        XCTAssertFalse(presenting.isInvalidated)
        XCTAssertTrue(stateChanges.isEmpty)

        // Once presentation ends, the invalidated layout transitions to .expanded so the controller re-collapses cleanly.
        engine.setPresenting(false)
        XCTAssertTrue(presenting.isInvalidated)
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(stateChanges, [.expanded])
    }
}

final class MenuBarItemNamingTests: XCTestCase {
    func testSystemExtrasAreNamedByTheirTitle() {
        XCTAssertEqual(MenuBarItemNaming.displayName(appName: "SystemUIServer", title: "Siri", isSystemExtra: true), "Siri")
        XCTAssertEqual(MenuBarItemNaming.displayName(appName: "SystemUIServer", title: "Item-0", isSystemExtra: true), "SystemUIServer")
        XCTAssertEqual(MenuBarItemNaming.displayName(appName: "LuLu", title: "Firewall", isSystemExtra: false), "LuLu",
                       "other apps keep their own name")
    }

    func testPlaceholderTitlesAreDropped() {
        XCTAssertNil(MenuBarItemNaming.cleanedTitle(" - "))
        XCTAssertNil(MenuBarItemNaming.cleanedTitle(""))
        XCTAssertNil(MenuBarItemNaming.cleanedTitle(nil))
        XCTAssertEqual(MenuBarItemNaming.cleanedTitle("  Siri "), "Siri")
    }
}

final class PresentationModeRobustnessTests: XCTestCase {
    private var items: FakeItems!
    private var inventory: FakeInventory!
    private var visibility: FakeVisibility!
    private var capture: FakeCaptureActivity!

    override func setUp() {
        super.setUp()
        items = FakeItems()
        inventory = FakeInventory()
        inventory.items = [item("com.hidden", x: 1100), item("com.visible", x: 1400)]
        visibility = FakeVisibility()
        capture = FakeCaptureActivity()
    }

    private func makeEngine() -> NativeVisibilityEngine {
        let items = self.items!
        return NativeVisibilityEngine(items: items, inventory: inventory, visibility: visibility,
                                      captureActivity: capture, clock: FakeClock(),
                                      ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                      itemFrame: { _ in separator },
                                      displays: { [mainDisplay] },
                                      isLTR: { true })
    }

    // An app launch, a wake or a display change used to drop presentation
    // mode's restriction while it still showed as on.
    // The arrow's label follows it.
    func testPresentingLateOrRefusedIsAnnounced() {
        let engine = makeEngine()
        var changes: [Bool] = []
        let observer = NotificationCenter.default.addObserver(forName: .menuBarEnginePresentingDidChange, object: engine, queue: nil) { _ in
            changes.append(engine.isPresenting)
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        engine.collapse { _ in }
        engine.setPresenting(true)
        XCTAssertEqual(changes, [], "once the collapse is answered")
        visibility.succeed(visibility.requests.count - 1)
        XCTAssertEqual(changes, [true])
        engine.setPresenting(false)
        XCTAssertEqual(changes, [true, false])
    }

    func testLayoutChangesKeepPresenting() {
        let engine = makeEngine()
        engine.setPresenting(true)
        let presenting = visibility.succeed(visibility.requests.count - 1)

        engine.invalidateLayout()
        XCTAssertFalse(presenting.isInvalidated)
        XCTAssertTrue(engine.isPresenting)
    }

    func testPresentingDuringACollapseWaitsForIt() {
        let engine = makeEngine()
        var results: [CollapseResult] = []
        engine.collapse { results.append($0) }
        XCTAssertEqual(engine.state, .calibrating)

        engine.setPresenting(true)
        XCTAssertFalse(engine.isPresenting, "applied once the collapse is answered")
        visibility.succeed(visibility.requests.count - 1)
        XCTAssertEqual(results, [.collapsed])
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertTrue(engine.isPresenting)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway"])
    }

    func testPresentingHoldsWhileACameraIsOn() {
        let engine = makeEngine()
        capture.set(true)
        engine.setPresenting(true)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway"], "restricted despite the camera")
        let presenting = visibility.succeed(visibility.requests.count - 1)
        capture.set(false)
        capture.set(true)
        XCTAssertFalse(presenting.isInvalidated)
    }
}

final class NewAppSeparateBarTests: XCTestCase {
    private var visibility: FakeVisibility!
    private var store: InMemoryNewMenuBarAppStore!
    private var items: FakeItems!
    private var inventory: FakeInventory!

    override func setUp() {
        super.setUp()
        items = FakeItems()
        inventory = FakeInventory()
        inventory.items = [item("com.new", x: 1050), item("com.hidden", x: 1100), item("com.visible", x: 1400)]
        visibility = FakeVisibility()
        store = InMemoryNewMenuBarAppStore()
        store.tracker = NewMenuBarAppTracker(known: ["com.hidden", "com.visible"])
    }

    private func collapsedEngine() -> NativeVisibilityEngine {
        let items = self.items!
        let engine = NativeVisibilityEngine(items: items, inventory: inventory, visibility: visibility,
                                            captureActivity: FakeCaptureActivity(), clock: FakeClock(),
                                            newApps: store,
                                            ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                            itemFrame: { _ in separator },
                                            displays: { [mainDisplay] },
                                            isLTR: { true })
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        return engine
    }

    func testHidingANewAppPutsItInTheSeparateBar() {
        let engine = collapsedEngine()
        XCTAssertEqual(engine.hiddenItems.map(\.bundleIdentifier), ["com.hidden"])
        XCTAssertEqual(engine.keptVisibleApps, ["com.new"], "undecided apps show by name too")

        engine.resolveNewApp("com.new", keepVisible: false)
        XCTAssertEqual(engine.hiddenItems.map(\.bundleIdentifier), ["com.new", "com.hidden"])
        XCTAssertEqual(engine.keptVisibleApps, [])
    }
}

// Menu Bar Items compares every icon with the arrow, which may be on another display.
final class ItemOnAnotherDisplayTests: XCTestCase {
    // The arrow is on the laptop, 500 pt from its right edge.
    private let arrow = CGRect(x: 1300, y: 1140, width: 24, height: 24)

    private func displays(monitorAt origin: CGPoint) -> [MenuBarDisplay] {
        MenuBarDisplayInventory.displays([
            ("laptop", CGRect(x: 0, y: 0, width: 1800, height: 1169)),
            ("monitor", CGRect(origin: origin, size: CGSize(width: 2560, height: 1440))),
        ])
    }

    // An icon `inset` points in from the monitor's trailing (or leading) edge.
    private func x(monitorAt origin: CGPoint, inset: CGFloat, isLTR: Bool = true) -> CGFloat {
        let displays = displays(monitorAt: origin)
        let monitor = displays[1].accessibilityFrame
        let midX = isLTR ? monitor.maxX - inset : monitor.minX + inset
        return MenuBarLayoutResolver.x(of: CGRect(x: midX - 12, y: monitor.minY + 3, width: 24, height: 24),
                                       alignedWith: arrow, displays: displays, isLTR: isLTR)
    }

    func testIconsKeepTheirDistanceFromTheEdgeWhereverTheMonitorIs() {
        let places = [CGPoint(x: 1800, y: -271), CGPoint(x: -2560, y: 0), CGPoint(x: -200, y: 1169), CGPoint(x: 0, y: -1440)]
        for origin in places {
            // Further from the edge than the arrow: hidden. Nearer: visible.
            XCTAssertEqual(MenuBarSection.of(centerX: x(monitorAt: origin, inset: 700), hiddenBoundaryX: arrow.minX,
                                             alwaysHiddenBoundaryX: nil), .hidden, "\(origin)")
            XCTAssertEqual(MenuBarSection.of(centerX: x(monitorAt: origin, inset: 100), hiddenBoundaryX: arrow.minX,
                                             alwaysHiddenBoundaryX: nil), .visible, "\(origin)")
            XCTAssertEqual(x(monitorAt: origin, inset: 700), 1100, "\(origin)")
        }
    }

    func testRightToLeftMeasuresFromTheLeftEdge() {
        for (inset, section) in [(700.0, MenuBarSection.visible), (1500, .hidden)] {
            let x = x(monitorAt: CGPoint(x: 1800, y: -271), inset: inset, isLTR: false)
            XCTAssertEqual(x, inset)
            XCTAssertEqual(MenuBarSection.of(centerX: x, hiddenBoundaryX: arrow.maxX, alwaysHiddenBoundaryX: nil,
                                             isLTR: false), section)
        }
    }

    func testAnIconOnTheArrowsDisplayOrOnNoneIsUnchanged() {
        let displays = displays(monitorAt: CGPoint(x: 1800, y: -271))
        for icon in [CGRect(x: 900, y: 3, width: 24, height: 24), CGRect(x: 9000, y: 3, width: 24, height: 24)] {
            XCTAssertEqual(MenuBarLayoutResolver.x(of: icon, alignedWith: arrow, displays: displays, isLTR: true), icon.midX)
        }
    }
}

final class MenuBarDisplayInventoryTests: XCTestCase {
    // Accessibility measures from the top of the primary display. A monitor
    // arranged above it must not shift the primary display's frame.
    func testDisplayAboveThePrimaryOneHasNegativeAccessibilityY() {
        let displays = MenuBarDisplayInventory.displays([
            ("laptop", CGRect(x: 0, y: 0, width: 1800, height: 1169)),
            ("monitor", CGRect(x: -200, y: 1169, width: 2560, height: 1440)),
        ])
        XCTAssertEqual(displays[0].accessibilityFrame, CGRect(x: 0, y: 0, width: 1800, height: 1169))
        XCTAssertEqual(displays[1].accessibilityFrame, CGRect(x: -200, y: -1440, width: 2560, height: 1440))
    }

    func testDisplayBesideThePrimaryOneSharesItsTop() {
        let displays = MenuBarDisplayInventory.displays([
            ("laptop", CGRect(x: 0, y: 0, width: 1800, height: 1169)),
            ("monitor", CGRect(x: 1800, y: -271, width: 2560, height: 1440)),
        ])
        XCTAssertEqual(displays[1].accessibilityFrame.minY, 0)
    }
}

final class FreshHiddenFramesTests: XCTestCase {
    func testPeekingRereadsWhereHiddenIconsAreNow() {
        let items = FakeItems()
        let inventory = FakeInventory()
        inventory.items = [item("com.hidden", x: 1100), item("com.visible", x: 1400)]
        let visibility = FakeVisibility()
        let engine = NativeVisibilityEngine(items: items, inventory: inventory, visibility: visibility,
                                            captureActivity: FakeCaptureActivity(), clock: FakeClock(),
                                            ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                            itemFrame: { _ in separator },
                                            displays: { [mainDisplay] },
                                            isLTR: { true })
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)

        var refreshed: [MenuBarInventoryItem] = []
        engine.refreshHiddenItemFrames { refreshed = $0 }
        XCTAssertEqual(inventory.partialSnapshots, 0, "only while peeking")
        XCTAssertEqual(refreshed, [item("com.hidden", x: 1100)])

        engine.peekHiddenSection { _ in }
        visibility.succeed(visibility.requests.count - 1)
        inventory.items = [item("com.hidden", x: 1130), item("com.visible", x: 1400)]
        engine.refreshHiddenItemFrames { refreshed = $0 }
        XCTAssertEqual(inventory.partialSnapshots, 1)
        XCTAssertEqual(refreshed, [item("com.hidden", x: 1130)])
        XCTAssertEqual(engine.hiddenItems, [item("com.hidden", x: 1130)])
    }

    // One busy app kept every icon's old place, so a click went to a neighbour.
    func testABusyHiddenAppDoesntHoldBackTheOthers() {
        let (engine, inventory) = makePeekableEngine()
        inventory.items = [MenuBarInventoryItem(bundleIdentifier: "com.busy", frame: .zero, isUnreadable: true),
                           item("com.hidden", x: 1101, width: 40), item("com.visible", x: 1400)]
        engine.refreshHiddenItemFrames { _ in }
        XCTAssertEqual(engine.hiddenItems, [item("com.busy", x: 1060), item("com.hidden", x: 1101, width: 40)])
        // Behind a full-screen app nothing has an icon.
        inventory.items = []
        var fresh = engine.hiddenItems
        engine.refreshHiddenItemFrames { fresh = $0 }
        XCTAssertEqual(engine.hiddenItems, [item("com.busy", x: 1060), item("com.hidden", x: 1101, width: 40)])
        XCTAssertEqual(fresh, [], "nothing to click")
        inventory.items = [item("com.busy", x: 1060), MenuBarInventoryItem(bundleIdentifier: "com.hidden", frame: .zero, isUnreadable: true)]
        engine.refreshHiddenItemFrames { fresh = $0 }
        XCTAssertEqual(fresh.map(\.bundleIdentifier), ["com.busy", "com.hidden"])
        inventory.items = [MenuBarInventoryItem(bundleIdentifier: "com.hidden", frame: .zero, isUnreadable: true)]
        engine.refreshHiddenItemFrames { fresh = $0 }
        XCTAssertEqual(fresh.map(\.bundleIdentifier), ["com.hidden"], "busy, not gone like the other, which held nothing in place")
        XCTAssertEqual(engine.hiddenItems.count, 2)
    }

    // A pick clicked whatever was at the busy app's old place, often an icon of
    // another app or the empty bar.
    func testABusyAppsPlaceIsUnknownOnceTheBarShifted() {
        func icon(_ bundle: String, _ x: CGFloat, _ width: CGFloat = 24) -> MenuBarInventoryItem {
            MenuBarInventoryItem(bundleIdentifier: bundle, frame: CGRect(x: x, y: 0, width: width, height: 24))
        }
        let old = [icon("left", 1000), icon("busy", 1040), icon("right", 1080)]
        // In a left-to-right bar the arrow is on the right.
        let cases: [(name: String, now: [MenuBarInventoryItem], known: [Bool])] = [
            ("nothing moved", [old[0], old[2]], [true, true]),
            ("the next icon moved", [old[0], icon("right", 1110)], [false, true]),
            ("it grew away from the busy one", [old[0], icon("right", 1080, 60)], [true, true]),
            ("it is gone", [old[0]], [false, true]),
            ("the one further out is gone", [old[2]], [true, false]),
            ("the one further out moved", [icon("left", 960), old[2]], [true, false]),
            ("a point is rounding", [icon("left", 999), icon("right", 1081)], [true, true]),
        ]
        for (name, now, known) in cases {
            for (isLTR, isKnown) in zip([true, false], known) {
                // Hidden icons are left of the arrow, or right of it right-to-left.
                let arrow = CGRect(x: isLTR ? 1200 : 900, y: 0, width: 24, height: 24)
                let inventory = FakeInventory()
                inventory.items = old
                let engine = NativeVisibilityEngine(items: items, inventory: inventory, visibility: FakeVisibility(),
                                                    captureActivity: FakeCaptureActivity(), clock: FakeClock(),
                                                    ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                                    itemFrame: { _ in arrow }, displays: { [mainDisplay] }, isLTR: { isLTR })
                engine.readVisibleApps { _ in }
                XCTAssertEqual(engine.hiddenItems, old)
                inventory.items = now + [MenuBarInventoryItem(bundleIdentifier: "busy", frame: .zero, isUnreadable: true)]
                var fresh: [MenuBarInventoryItem] = []
                engine.refreshHiddenItemFrames(listed: old) { fresh = $0 }
                XCTAssertEqual(fresh.contains(old[1]), isKnown, "\(name), LTR \(isLTR)")
                XCTAssertEqual(MenuBarStripGeometry.currentFrame(ofItemAt: old[1].frame, in: old, among: fresh), isKnown ? old[1].frame : nil)
                XCTAssertEqual(fresh.filter { $0.bundleIdentifier != "busy" }, now)
                // Without the place it had then, the shift isn't forgotten.
                engine.refreshHiddenItemFrames(listed: old) { fresh = $0 }
                XCTAssertEqual(fresh.contains(old[1]), isKnown, "again: \(name), LTR \(isLTR)")
                inventory.items = now + [icon("busy", 1050)]
                engine.refreshHiddenItemFrames(listed: old) { fresh = $0 }
                XCTAssertTrue(fresh.contains(icon("busy", 1050)), "back once it answers")
            }
        }
    }

    // Its icon left the list, and with it the sign that the ones beside it moved.
    func testABusyAppsPlaceIsUnknownOnceTheAppBesideItQuit() {
        let inventory = FakeInventory()
        inventory.items = [item("com.busy", x: 1040), item("com.quit", x: 1070), item("com.next", x: 1100)]
        let engine = NativeVisibilityEngine(items: items, inventory: inventory, visibility: FakeVisibility(),
                                            captureActivity: FakeCaptureActivity(), clock: FakeClock(),
                                            ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                            itemFrame: { _ in CGRect(x: 1200, y: 0, width: 24, height: 24) },
                                            displays: { [mainDisplay] }, isLTR: { true })
        engine.readVisibleApps { _ in }
        engine.quit("com.quit")
        let listed = engine.hiddenItems
        XCTAssertEqual(listed.compactMap(\.bundleIdentifier), ["com.busy", "com.next"])
        inventory.items = [busy("com.busy"), item("com.next", x: 1100)]
        var fresh: [MenuBarInventoryItem] = []
        engine.refreshHiddenItemFrames(listed: listed) { fresh = $0 }
        XCTAssertEqual(fresh, [item("com.next", x: 1100)])
    }

    private func busy(_ bundle: String) -> MenuBarInventoryItem {
        MenuBarInventoryItem(bundleIdentifier: bundle, frame: .zero, isUnreadable: true)
    }

    // With separators hidden, an open bar is read without the Always Hidden apps and
    // macOS's own icons, which aren't gone.
    func testIconsThatWerentAskedDontMakeABusyAppsPlaceUnknown() {
        let items = self.items
        let inventory = FakeInventory(), visibility = FakeVisibility()
        let system = MenuBarLayoutResolver.systemItemOwners.sorted()[0]
        inventory.items = [item("com.always", x: 900), item("com.other", x: 1060), item("com.busy", x: 1100), item(system, x: 1350)]
        let engine = NativeVisibilityEngine(items: items, inventory: inventory, visibility: visibility,
                                            captureActivity: FakeCaptureActivity(), clock: FakeClock(),
                                            ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                            itemFrame: { $0 === items.toggleItem ? separator : alwaysHiddenSeparator },
                                            displays: { [mainDisplay] }, isLTR: { true })
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        visibility.succeed(visibility.requests.count - 1)
        let hidden = [item("com.other", x: 1060), item("com.busy", x: 1100)]
        XCTAssertEqual(engine.hiddenItems, hidden)
        inventory.items[2] = busy("com.busy")
        engine.readVisibleApps { _ in }
        XCTAssertEqual(inventory.partialSnapshots, 1)
        XCTAssertEqual(engine.hiddenItems.sorted { $0.frame.minX < $1.frame.minX }, hidden)
        inventory.items[1] = item("com.other", x: 1030)
        engine.readVisibleApps { _ in }
        XCTAssertEqual(engine.hiddenItems, [item("com.other", x: 1030)], "the bar shifted")
    }

    // An app that doesn't answer holds up the read for a second, and an icon may
    // start or stop showing for now meanwhile. Nothing moved, so the pick works.
    func testAListChangedDuringTheReadDoesntLoseABusyApp() {
        for (before, meanwhile) in [(["com.busy"], []), (["com.hidden"], []), ([], ["com.busy"]), ([], ["com.hidden"])] as [([String], [String])] {
            for listsThem in [true, false] where listsThem || before != ["com.busy"] {
                let (engine, inventory) = makePeekableEngine()
                let listed = engine.hiddenItems
                engine.setRevealedApps(Set(before))
                inventory.holdsSnapshots = true
                var fresh: [MenuBarInventoryItem] = []
                engine.refreshHiddenItemFrames(listed: listsThem ? listed : []) { fresh = $0 }
                engine.setRevealedApps(Set(meanwhile))
                inventory.items[0] = busy("com.busy")
                inventory.holdsSnapshots = false
                inventory.answerHeldSnapshots()
                XCTAssertEqual(fresh.filter { $0.bundleIdentifier == "com.busy" }, [listed[0]], "\(before) \(meanwhile) \(listsThem)")
                XCTAssertEqual(MenuBarStripGeometry.currentFrame(ofItemAt: listed[0].frame, in: listed, among: fresh), listed[0].frame)
            }
        }
    }

    // The next icon shows for now since the list was made, so only the list has it.
    func testAShownNeighbourStillTellsThatTheBarShifted() {
        for (x, isKnown) in [(1100, true), (1130, false)] as [(CGFloat, Bool)] {
            let (engine, inventory) = makePeekableEngine()
            let listed = engine.hiddenItems
            engine.setRevealedApps(["com.hidden"])
            inventory.items = [busy("com.busy"), item("com.hidden", x: x), item("com.visible", x: 1400)]
            var fresh: [MenuBarInventoryItem] = []
            engine.refreshHiddenItemFrames(listed: listed) { fresh = $0 }
            XCTAssertEqual(fresh.contains(listed[0]), isKnown)
        }
    }

    // Only one of its two icons had moved since the list, and the other alone was
    // forgotten.
    func testABusyAppWithTwoIconsKeepsBothPlacesOrNeither() {
        func icon(_ bundle: String, _ x: CGFloat, _ width: CGFloat = 24) -> MenuBarInventoryItem {
            MenuBarInventoryItem(bundleIdentifier: bundle, frame: CGRect(x: x, y: 0, width: width, height: 24))
        }
        var displayReads = 0
        let inventory = FakeInventory()
        let listed = [icon("busy", 1000), icon("other", 1040), icon("busy", 1080), icon("right", 1120)]
        inventory.items = listed
        let engine = NativeVisibilityEngine(items: items, inventory: inventory, visibility: FakeVisibility(),
                                            captureActivity: FakeCaptureActivity(), clock: FakeClock(),
                                            ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                            itemFrame: { _ in separator }, displays: { displayReads += 1; return [mainDisplay] }, isLTR: { true })
        engine.readVisibleApps { _ in }
        let newer = [icon("busy", 990), icon("other", 1030, 34), icon("busy", 1080), icon("right", 1120)]
        inventory.items = newer
        displayReads = 0
        engine.refreshHiddenItemFrames(listed: listed) { _ in }
        XCTAssertEqual(engine.hiddenItems, newer)
        XCTAssertEqual(displayReads, 0, "every app answered")
        inventory.items = [busy("busy"), newer[1], newer[3]]
        var fresh: [MenuBarInventoryItem] = []
        engine.refreshHiddenItemFrames(listed: listed) { fresh = $0 }
        XCTAssertEqual(fresh, [newer[1], newer[3]])
        XCTAssertEqual(engine.hiddenItems, fresh)
        // Both are back once it answers, and with a list as new as the last read both stay.
        inventory.items = newer
        engine.refreshHiddenItemFrames(listed: listed) { _ in }
        XCTAssertEqual(engine.hiddenItems, newer)
        inventory.items = [busy("busy"), newer[1], newer[3]]
        engine.refreshHiddenItemFrames(listed: newer) { fresh = $0 }
        XCTAssertEqual(fresh, newer)
    }

    func testAnIconOnAnotherDisplayDoesntTellWhetherTheBarShifted() {
        func display(_ y: CGFloat) -> MenuBarDisplay {
            let frame = CGRect(x: 0, y: y, width: 1800, height: 1000)
            return MenuBarDisplay(identifier: "\(y)", appKitFrame: frame, accessibilityFrame: frame)
        }
        func below(_ x: CGFloat) -> MenuBarInventoryItem {
            MenuBarInventoryItem(bundleIdentifier: "com.below", frame: CGRect(x: x, y: 1000, width: 24, height: 24))
        }
        var displays = [mainDisplay]
        let inventory = FakeInventory()
        inventory.items = [item("com.busy", x: 1060), item("com.hidden", x: 1100)]
        let engine = NativeVisibilityEngine(items: items, inventory: inventory, visibility: FakeVisibility(),
                                            captureActivity: FakeCaptureActivity(), clock: FakeClock(),
                                            ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                            itemFrame: { _ in separator }, displays: { displays }, isLTR: { true })
        engine.readVisibleApps { _ in }
        displays = [display(0), display(1000)]
        // Shown for now, so the places come from the list.
        engine.setRevealedApps(["com.busy"])
        let listed = [item("com.busy", x: 1060), below(1080), item("com.hidden", x: 1100)]
        inventory.items = [busy("com.busy"), below(1200), item("com.hidden", x: 1100)]
        var fresh: [MenuBarInventoryItem] = []
        engine.refreshHiddenItemFrames(listed: listed) { fresh = $0 }
        XCTAssertTrue(fresh.contains(below(1200)))
        XCTAssertTrue(fresh.contains(listed[0]))
    }

    // With no icon on the arrow's side to tell, the one further out does.
    func testABusyIconNextToTheArrowIsJudgedByItsOtherNeighbour() {
        let (engine, inventory) = makePeekableEngine()
        for (x, isKnown) in [(1060, true), (1030, false)] as [(CGFloat, Bool)] {
            inventory.items = [item("com.busy", x: 1060), item("com.hidden", x: 1100)]
            engine.refreshHiddenItemFrames { _ in }
            inventory.items = [item("com.busy", x: x), MenuBarInventoryItem(bundleIdentifier: "com.hidden", frame: .zero, isUnreadable: true)]
            var fresh: [MenuBarInventoryItem] = []
            engine.refreshHiddenItemFrames { fresh = $0 }
            XCTAssertEqual(fresh.contains(item("com.hidden", x: 1100)), isKnown)
        }
    }

    // Everything shifted left by one icon: the busy app's old place is the other's
    // now, and a pick there would go to the wrong one of them.
    func testABusyAppsOldPlaceGivesWayToTheIconNowThere() {
        let (engine, inventory) = makePeekableEngine()
        let listed = engine.hiddenItems
        inventory.items = [MenuBarInventoryItem(bundleIdentifier: "com.busy", frame: .zero, isUnreadable: true),
                           item("com.hidden", x: 1062), item("com.visible", x: 1400)]
        var fresh: [MenuBarInventoryItem] = []
        engine.refreshHiddenItemFrames { fresh = $0 }
        XCTAssertEqual(fresh, [item("com.hidden", x: 1062)])
        XCTAssertNil(MenuBarStripGeometry.currentFrame(ofItemAt: item("com.busy", x: 1060).frame, in: listed, among: fresh), "not the neighbour")
        inventory.items = [item("com.busy", x: 1022), item("com.hidden", x: 1062), item("com.visible", x: 1400)]
        engine.refreshHiddenItemFrames { fresh = $0 }
        XCTAssertEqual(fresh, [item("com.busy", x: 1022), item("com.hidden", x: 1062)], "back once it answers")
        // Either of the two may be the wider one, so only one covers the other's middle.
        for (old, new) in [((1022, 24), (1000, 100)), ((1022, 100), (1030, 24))] as [((CGFloat, CGFloat), (CGFloat, CGFloat))] {
            func icon(_ bundle: String, _ place: (CGFloat, CGFloat)) -> MenuBarInventoryItem {
                MenuBarInventoryItem(bundleIdentifier: bundle, frame: CGRect(x: place.0, y: 0, width: place.1, height: 24))
            }
            inventory.items = [icon("com.busy", old), item("com.hidden", x: 1200)]
            engine.refreshHiddenItemFrames { _ in }
            inventory.items = [MenuBarInventoryItem(bundleIdentifier: "com.busy", frame: .zero, isUnreadable: true), icon("com.hidden", new)]
            engine.refreshHiddenItemFrames { fresh = $0 }
            XCTAssertEqual(fresh, [icon("com.hidden", new)])
        }
    }

    // The list changed while a slow read was out: a profile switched, or an app was
    // shown for now. The new list stays, and a click still gets the places just read.
    func testAListChangedMeanwhileStaysButTheClickGetsFreshPlaces() {
        let (engine, inventory) = makePeekableEngine()
        let listed = engine.hiddenItems
        inventory.holdsSnapshots = true
        var fresh: [MenuBarInventoryItem] = []
        engine.refreshHiddenItemFrames { fresh = $0 }
        engine.setProfile(["com.visible", "com.busy"])
        inventory.items = [item("com.busy", x: 1100), item("com.hidden", x: 1140), item("com.visible", x: 1400)]
        inventory.holdsSnapshots = false
        inventory.answerHeldSnapshotsNewestFirst()
        XCTAssertEqual(engine.hiddenItems.map(\.bundleIdentifier), ["com.hidden"])
        for (old, x) in zip(listed, [1100, 1140] as [CGFloat]) {
            XCTAssertEqual(MenuBarStripGeometry.currentFrame(ofItemAt: old.frame, in: listed, among: fresh)?.minX, x)
        }
    }

    // Shown for now after the list was made, so no longer hidden, but still picked.
    func testAPickedAppThatShowsMeanwhileIsRead() {
        let (engine, inventory) = makePeekableEngine()
        let listed = engine.hiddenItems
        engine.setRevealedApps(["com.busy"])
        XCTAssertEqual(engine.hiddenItems.map(\.bundleIdentifier), ["com.hidden"])
        inventory.items = [item("com.busy", x: 1030), item("com.hidden", x: 1070), item("com.visible", x: 1400)]
        var fresh: [MenuBarInventoryItem] = []
        engine.refreshHiddenItemFrames(listed: listed) { fresh = $0 }
        XCTAssertEqual(MenuBarStripGeometry.currentFrame(ofItemAt: listed[0].frame, in: listed, among: fresh)?.minX, 1030)
        XCTAssertEqual(engine.hiddenItems, [item("com.hidden", x: 1070)], "it isn't hidden now")
        // Too busy to answer, it is where the list had it.
        inventory.items[0] = MenuBarInventoryItem(bundleIdentifier: "com.busy", frame: .zero, isUnreadable: true)
        inventory.items[1] = item("com.hidden", x: 1100)
        engine.refreshHiddenItemFrames(listed: listed) { fresh = $0 }
        XCTAssertEqual(fresh, listed)
        XCTAssertEqual(engine.hiddenItems, [item("com.hidden", x: 1100)])
        // Unless the bar shifted since that list.
        inventory.items[1] = item("com.hidden", x: 1130)
        engine.refreshHiddenItemFrames(listed: listed) { fresh = $0 }
        XCTAssertEqual(fresh, [item("com.hidden", x: 1130)])
    }

    func testAPickOfAnIconInAlwaysHiddenFindsNothing() {
        let items = self.items
        let inventory = FakeInventory(), visibility = FakeVisibility()
        inventory.items = [item("com.always", x: 900), item("com.hidden", x: 1100), item("com.visible", x: 1400)]
        let engine = NativeVisibilityEngine(items: items, inventory: inventory, visibility: visibility,
                                            captureActivity: FakeCaptureActivity(), clock: FakeClock(),
                                            ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                            itemFrame: { $0 === items.toggleItem ? separator : alwaysHiddenSeparator },
                                            displays: { [mainDisplay] },
                                            isLTR: { true })
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        visibility.succeed(visibility.requests.count - 1)
        // Listed before it was ⌘-dragged there.
        let listed = [item("com.always", x: 1050), item("com.hidden", x: 1100)]
        var fresh: [MenuBarInventoryItem] = []
        engine.refreshHiddenItemFrames(listed: listed) { fresh = $0 }
        XCTAssertEqual(fresh, [item("com.hidden", x: 1100)])
    }

    func testAShownAppThatHangsIsStillWhereItWas() {
        let (engine, inventory) = makePeekableEngine()
        let listed = engine.hiddenItems
        engine.setRevealedApps(["com.busy"])
        inventory.items = ["com.busy", "com.hidden"].map { MenuBarInventoryItem(bundleIdentifier: $0, frame: .zero, isUnreadable: true) }
        var fresh: [MenuBarInventoryItem] = []
        engine.refreshHiddenItemFrames(listed: listed) { fresh = $0 }
        XCTAssertEqual(MenuBarStripGeometry.currentFrame(ofItemAt: listed[0].frame, in: listed, among: fresh), listed[0].frame)
        XCTAssertEqual(engine.hiddenItems, [item("com.hidden", x: 1100)])
    }

    func testAnAppShownDuringTheReadThatFindsItIsntHidden() {
        let (engine, inventory) = makePeekableEngine()
        inventory.items[1] = item("com.hidden", x: 1100, width: 0)
        engine.readVisibleApps { _ in }
        XCTAssertEqual(engine.hiddenItems, [item("com.busy", x: 1060)])
        inventory.holdsSnapshots = true
        engine.refreshHiddenItemFrames { _ in }
        engine.setRevealedApps(["com.hidden"])
        inventory.items[1] = item("com.hidden", x: 1100)
        inventory.holdsSnapshots = false
        inventory.answerHeldSnapshots()
        XCTAssertEqual(engine.hiddenItems, [item("com.busy", x: 1060)])
    }

    // An app that doesn't answer shows, but that isn't the user's layout.
    func testSavingLeavesOutAHiddenAppThatHangs() {
        let (engine, inventory) = makePeekableEngine()
        let known = inventory.items
        func save() -> [String]? {
            var saved: [String]?
            engine.readVisibleApps { saved = $0 }
            return saved
        }
        XCTAssertEqual(save(), ["com.visible"])
        inventory.items[0] = MenuBarInventoryItem(bundleIdentifier: "com.busy", frame: .zero, isUnreadable: true)
        XCTAssertEqual(save(), ["com.visible"])
        XCTAssertEqual(save(), ["com.visible"], "still")
        engine.resolveNewApp("com.busy", keepVisible: true)
        XCTAssertEqual(save(), ["com.busy", "com.visible"], "kept visible")
        engine.resolveNewApp("com.busy", keepVisible: false)
        inventory.items = [item("com.busy", x: 1350)] + known.dropFirst()
        XCTAssertEqual(save(), ["com.busy", "com.visible"], "moved")
        inventory.items[0] = MenuBarInventoryItem(bundleIdentifier: "com.busy", frame: .zero, isUnreadable: true)
        XCTAssertEqual(save(), ["com.busy", "com.visible"], "it was visible")
    }

    // The engine doesn't keep it.
    private let items = FakeItems()
    private func makePeekableEngine() -> (NativeVisibilityEngine, FakeInventory) {
        let inventory = FakeInventory()
        inventory.items = [item("com.busy", x: 1060), item("com.hidden", x: 1100), item("com.visible", x: 1400)]
        let engine = NativeVisibilityEngine(items: items, inventory: inventory, visibility: FakeVisibility(),
                                            captureActivity: FakeCaptureActivity(), clock: FakeClock(),
                                            ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                            itemFrame: { _ in separator },
                                            displays: { [mainDisplay] },
                                            isLTR: { true })
        engine.readVisibleApps { _ in }
        return (engine, inventory)
    }

    func testCounterpartFollowsAnAppsIconsInOrder() {
        let previous = [item("com.a", x: 100), item("com.a", x: 130), item("com.b", x: 160)]
        let shifted = [item("com.a", x: 120), item("com.a", x: 150), item("com.b", x: 180)]
        XCTAssertEqual(MenuBarStripGeometry.counterpart(of: previous[1], among: shifted, in: previous), shifted[1])
        XCTAssertEqual(MenuBarStripGeometry.counterpart(of: previous[2], among: shifted, in: previous), shifted[2])
        XCTAssertNil(MenuBarStripGeometry.counterpart(of: previous[1], among: [item("com.a", x: 120)], in: previous))
        XCTAssertNil(MenuBarStripGeometry.counterpart(of: previous[0], among: [item("com.a", x: 120)], in: previous), "either may be left")
        let blank = MenuBarInventoryItem(bundleIdentifier: "com.b", frame: CGRect(x: 200, y: 0, width: 0, height: 24))
        XCTAssertEqual(MenuBarStripGeometry.counterpart(of: previous[2], among: shifted, in: previous + [blank]), shifted[2])
    }
}

final class HiddenIconSearchTests: XCTestCase {
    private let names = ["Dropbox", "LuLu", "Kimi Code", "Tailscale", "Bartender Café"]

    func testEmptyQueryKeepsEveryIconInOrder() {
        XCTAssertEqual(HiddenIconSearch.matches(names, query: " ", name: { $0 }), names)
    }

    func testNamesStartingWithTheQueryComeFirst() {
        XCTAssertEqual(HiddenIconSearch.matches(names, query: "l", name: { $0 }), ["LuLu", "Tailscale"])
        XCTAssertEqual(HiddenIconSearch.matches(names, query: "code", name: { $0 }), ["Kimi Code"])
    }

    func testCaseAndAccentsDontMatter() {
        XCTAssertEqual(HiddenIconSearch.matches(names, query: "CAFE", name: { $0 }), ["Bartender Café"])
        XCTAssertEqual(HiddenIconSearch.matches(names, query: "zzz", name: { $0 }), [])
    }

    // As a Japanese or Chinese input method types them.
    func testFullWidthLettersMatch() {
        XCTAssertEqual(HiddenIconSearch.matches(names, query: "ｌｕ", name: { $0 }), ["LuLu"])
        XCTAssertEqual(HiddenIconSearch.matches(names, query: "ｃｏｄｅ", name: { $0 }), ["Kimi Code"])
    }
}

final class ActiveAppIconTests: XCTestCase {
    private var visibility: FakeVisibility!
    private var engine: NativeVisibilityEngine!
    // The engine holds its items weakly.
    private var items: FakeItems!

    override func setUp() {
        super.setUp()
        items = FakeItems()
        let inventory = FakeInventory()
        inventory.items = [item("com.hidden", x: 1100), item("com.other", x: 1150), item("com.visible", x: 1400)]
        visibility = FakeVisibility()
        engine = NativeVisibilityEngine(items: items, inventory: inventory, visibility: visibility,
                                        captureActivity: FakeCaptureActivity(), clock: FakeClock(),
                                        ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                        itemFrame: { _ in separator },
                                        displays: { [mainDisplay] },
                                        isLTR: { true })
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
    }

    func testTheFrontmostHiddenAppIsShownUntilAnotherComesForward() {
        engine.setActiveApp("com.hidden")
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.hidden", "com.visible"])
        XCTAssertEqual(engine.hiddenItems.map(\.bundleIdentifier), ["com.other"], "not offered in the separate bar meanwhile")

        engine.setActiveApp("com.other")
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.other", "com.visible"])

        engine.setActiveApp(nil)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
    }

    func testAppsThatChangeNothingDontRedoTheRestriction() {
        let requests = visibility.requests.count
        engine.setActiveApp("com.visible")
        engine.setActiveApp("com.not.in.bar")
        XCTAssertEqual(visibility.requests.count, requests)
    }

    func testPresentationModeWins() {
        engine.setPresenting(true)
        visibility.succeed(visibility.requests.count - 1)
        let requests = visibility.requests.count
        engine.setActiveApp("com.hidden")
        XCTAssertEqual(visibility.requests.count, requests)
    }
}

final class MenuBarProfilesTests: XCTestCase {
    func testSavingSwitchingAndDeleting() {
        var profiles = MenuBarProfiles()
        profiles.save("Work", apps: ["com.slack", "com.calendar"])
        profiles.active = "Work"
        XCTAssertEqual(profiles.activeApps, ["com.slack", "com.calendar"])
        profiles.add("com.zoom", to: "Work")
        profiles.add("com.zoom", to: "Deleted")
        XCTAssertEqual(profiles.profiles["Work"], ["com.calendar", "com.slack", "com.zoom"])
        profiles.remove("com.slack", from: "Work")
        XCTAssertEqual(profiles.profiles["Work"], ["com.calendar", "com.zoom"])
        profiles.delete("Work")
        XCTAssertNil(profiles.active)
        XCTAssertNil(profiles.activeApps)
    }

    func testRenamingMovesEveryReferenceToTheProfile() {
        var profiles = MenuBarProfiles(profiles: ["Work": ["com.a"], "Home": ["com.b"]], active: "Work",
                                       displayProfile: "Work")
        profiles.displaysChanged(external: true)
        XCTAssertTrue(profiles.rename("Work", to: "Office"))
        var expected = MenuBarProfiles(profiles: ["Office": ["com.a"], "Home": ["com.b"]], active: "Office",
                                       displayProfile: "Office")
        expected.displaysChanged(external: true)
        XCTAssertEqual(profiles, expected)
    }

    func testRenamingRefusesATakenOrEmptyName() {
        var profiles = MenuBarProfiles(profiles: ["Work": ["com.a"], "Home": ["com.b"]], active: "Home")
        let before = profiles
        XCTAssertFalse(profiles.rename("Work", to: "Home"))
        XCTAssertFalse(profiles.rename("Work", to: ""))
        XCTAssertFalse(profiles.rename("Missing", to: "New"))
        XCTAssertEqual(profiles, before)
        XCTAssertTrue(profiles.rename("Work", to: "Work"))
        XCTAssertEqual(profiles, before)
    }

    func testSettingAppsOnlyChangesAnExistingProfile() {
        var profiles = MenuBarProfiles(profiles: ["Work": ["com.a"]])
        profiles.setApps(["com.c", "com.b"], for: "Work")
        profiles.setApps(["com.d"], for: "Missing")
        XCTAssertEqual(profiles.profiles, ["Work": ["com.b", "com.c"]])
    }

    func testAScheduleWindowCanRunPastMidnight() {
        let day = ProfileSchedule(start: 9 * 60, end: 17 * 60)
        XCTAssertTrue(day.contains(9 * 60))
        XCTAssertFalse(day.contains(17 * 60))
        XCTAssertFalse(day.contains(8 * 60 + 59))
        let night = ProfileSchedule(start: 22 * 60, end: 7 * 60)
        XCTAssertTrue(night.contains(23 * 60))
        XCTAssertTrue(night.contains(0))
        XCTAssertFalse(night.contains(12 * 60))
        XCTAssertFalse(ProfileSchedule(start: 600, end: 600).contains(600))
    }

    // The editor shows a whole day from a settings file as midnight to midnight.
    func testTheEditorKeepsAWholeDay() {
        XCTAssertEqual(ProfileSchedule.edited(start: 0, end: 0), ProfileSchedule(start: 0, end: 1440))
        XCTAssertEqual(ProfileSchedule.edited(start: 0, end: 0)?.contains(23 * 60 + 59), true)
        XCTAssertNil(ProfileSchedule.edited(start: 540, end: 540))
        XCTAssertEqual(ProfileSchedule.edited(start: 1320, end: 0), ProfileSchedule(start: 1320, end: 0))
    }

    func testTheScheduleSwitchesInAndBackOut() {
        var profiles = MenuBarProfiles(profiles: ["Work": ["com.a"], "Home": ["com.b"]], active: "Home",
                                       schedules: ["Work": ProfileSchedule(start: 540, end: 1020)])
        profiles.timeChanged(minute: 500)
        XCTAssertEqual(profiles.active, "Home")
        profiles.timeChanged(minute: 540)
        XCTAssertEqual(profiles.active, "Work")
        XCTAssertEqual(profiles.switched[.schedule], "Work")
        profiles.timeChanged(minute: 600)
        XCTAssertEqual(profiles.active, "Work")
        profiles.timeChanged(minute: 1020)
        XCTAssertEqual(profiles.active, "Home")
        XCTAssertNil(profiles.switched[.schedule])
        XCTAssertTrue(profiles.switches.isEmpty)
    }

    func testAChoiceMadeInsideTheWindowStays() {
        var profiles = MenuBarProfiles(profiles: ["Work": ["com.a"], "Home": ["com.b"]],
                                       schedules: ["Work": ProfileSchedule(start: 540, end: 1020)])
        profiles.timeChanged(minute: 540)
        XCTAssertEqual(profiles.active, "Work")
        profiles.active = "Home"
        // Not re-applied every minute, and not undone when the window ends.
        profiles.timeChanged(minute: 541)
        XCTAssertEqual(profiles.active, "Home")
        profiles.timeChanged(minute: 1020)
        XCTAssertEqual(profiles.active, "Home")
    }

    func testRenamingAndDeletingCarryTheSchedule() {
        var profiles = MenuBarProfiles(profiles: ["Work": ["com.a"], "Home": ["com.b"]], active: "Home",
                                       schedules: ["Work": ProfileSchedule(start: 540, end: 1020)])
        profiles.timeChanged(minute: 600)
        XCTAssertTrue(profiles.rename("Work", to: "Office"))
        XCTAssertEqual(profiles.schedules, ["Office": ProfileSchedule(start: 540, end: 1020)])
        XCTAssertEqual(profiles.switched[.schedule], "Office")
        XCTAssertTrue(profiles.rename("Home", to: "House"))
        XCTAssertEqual(profiles.chosen, "House")
        profiles.timeChanged(minute: 1020)
        XCTAssertEqual(profiles.active, "House")

        profiles.timeChanged(minute: 600)
        profiles.delete("Office")
        XCTAssertEqual(profiles.active, "House", "back to what the schedule switched from")
        XCTAssertTrue(profiles.schedules.isEmpty)
        XCTAssertNil(profiles.switched[.schedule])
    }

    func testStoreRoundTripsSchedules() {
        let suite = TestDefaults("MenuBarProfilesTests")
        defer { suite.remove() }
        let defaults = suite.defaults
        let store = UserDefaultsMenuBarProfilesStore(defaults: defaults)
        var profiles = MenuBarProfiles(profiles: ["Work": ["com.a"]],
                                       schedules: ["Work": ProfileSchedule(start: 1320, end: 420)])
        profiles.timeChanged(minute: 1320)
        store.profiles = profiles
        XCTAssertEqual(UserDefaultsMenuBarProfilesStore(defaults: defaults).profiles, profiles)
    }

    func testAnOpenAppSwitchesAndQuittingItSwitchesBack() {
        var profiles = MenuBarProfiles(profiles: ["Meetings": ["us.zoom"], "Home": ["com.b"]], active: "Home",
                                       appTriggers: ["Meetings": "us.zoom.xos"])
        profiles.appsChanged(running: ["com.apple.finder"])
        XCTAssertEqual(profiles.active, "Home")
        profiles.appsChanged(running: ["com.apple.finder", "us.zoom.xos"])
        XCTAssertEqual(profiles.active, "Meetings")
        XCTAssertEqual(profiles.switched[.app], "Meetings")
        profiles.appsChanged(running: ["com.apple.finder"])
        XCTAssertEqual(profiles.active, "Home")
        XCTAssertNil(profiles.switched[.app])
    }

    func testAChoiceMadeWhileTheAppIsOpenStays() {
        var profiles = MenuBarProfiles(profiles: ["Meetings": ["us.zoom"], "Home": ["com.b"]],
                                       appTriggers: ["Meetings": "us.zoom.xos"])
        profiles.appsChanged(running: ["us.zoom.xos"])
        profiles.active = "Home"
        profiles.appsChanged(running: ["us.zoom.xos", "com.other"])
        XCTAssertEqual(profiles.active, "Home")
        profiles.appsChanged(running: [])
        XCTAssertEqual(profiles.active, "Home")
    }

    func testRenamingAndDeletingCarryTheAppTrigger() {
        var profiles = MenuBarProfiles(profiles: ["Meetings": ["us.zoom"]], appTriggers: ["Meetings": "us.zoom.xos"])
        profiles.appsChanged(running: ["us.zoom.xos"])
        XCTAssertTrue(profiles.rename("Meetings", to: "Calls", running: ["us.zoom.xos"]))
        XCTAssertEqual(profiles.appTriggers, ["Calls": "us.zoom.xos"])
        XCTAssertEqual(profiles.switched[.app], "Calls")
        profiles.delete("Calls")
        XCTAssertTrue(profiles.appTriggers.isEmpty)
        XCTAssertNil(profiles.switched[.app])
        XCTAssertNil(profiles.active)
    }

    func testStoreRoundTripsAppTriggers() {
        let suite = TestDefaults("MenuBarProfilesTests")
        defer { suite.remove() }
        let defaults = suite.defaults
        let store = UserDefaultsMenuBarProfilesStore(defaults: defaults)
        var profiles = MenuBarProfiles(profiles: ["Meetings": ["us.zoom"]], appTriggers: ["Meetings": "us.zoom.xos"])
        profiles.appsChanged(running: ["us.zoom.xos"])
        store.profiles = profiles
        XCTAssertEqual(UserDefaultsMenuBarProfilesStore(defaults: defaults).profiles, profiles)
    }

    // Office in Madrid; 250 m north is about 0.00225 degrees of latitude.
    private let office = ProfilePlace(latitude: 40.4168, longitude: -3.7038, radius: 250)

    func testAPlaceHoldsPointsWithinItsRadius() {
        XCTAssertTrue(office.contains(latitude: 40.4168, longitude: -3.7038))
        XCTAssertTrue(office.contains(latitude: 40.4168 + 0.0020, longitude: -3.7038))
        XCTAssertFalse(office.contains(latitude: 40.4168 + 0.0025, longitude: -3.7038))
    }

    func testArrivingAtAPlaceSwitchesAndLeavingSwitchesBack() {
        var profiles = MenuBarProfiles(profiles: ["Work": ["com.a"], "Home": ["com.b"]], active: "Home",
                                       places: ["Work": office])
        profiles.locationChanged(latitude: 41.0, longitude: 2.0)
        XCTAssertEqual(profiles.active, "Home")
        profiles.locationChanged(latitude: 40.4169, longitude: -3.7039)
        XCTAssertEqual(profiles.active, "Work")
        XCTAssertEqual(profiles.switched[.place], "Work")
        // Moving around inside the place changes nothing.
        profiles.locationChanged(latitude: 40.4170, longitude: -3.7037)
        XCTAssertEqual(profiles.active, "Work")
        profiles.locationChanged(latitude: 41.0, longitude: 2.0)
        XCTAssertEqual(profiles.active, "Home")
        XCTAssertNil(profiles.switched[.place])
    }

    // Just outside the radius, within the fix's uncertainty: still there.
    func testAWobblyFixNearTheEdgeDoesntLeaveThePlace() {
        var profiles = MenuBarProfiles(profiles: ["Work": ["com.a"], "Home": ["com.b"]], active: "Home",
                                       places: ["Work": office])
        // About 280 m north: outside 250 m, so arriving there doesn't count.
        profiles.locationChanged(latitude: 40.4168 + 0.0025, longitude: -3.7038, accuracy: 65)
        XCTAssertEqual(profiles.active, "Home")
        profiles.locationChanged(latitude: 40.4168, longitude: -3.7038, accuracy: 65)
        XCTAssertEqual(profiles.active, "Work")
        // Same 280 m point, now while there: within 250 + 65.
        profiles.locationChanged(latitude: 40.4168 + 0.0025, longitude: -3.7038, accuracy: 65)
        XCTAssertEqual(profiles.active, "Work")
        // About 400 m north is clearly gone.
        profiles.locationChanged(latitude: 40.4168 + 0.0036, longitude: -3.7038, accuracy: 65)
        XCTAssertEqual(profiles.active, "Home")
    }

    func testPlaceExitHysteresisHasFiftyMeterFloorWithZeroAccuracy() {
        var profiles = MenuBarProfiles(profiles: ["Work": ["com.a"], "Home": ["com.b"]], active: "Home",
                                       places: ["Work": office])
        profiles.locationChanged(latitude: 40.4168, longitude: -3.7038, accuracy: 0)
        XCTAssertEqual(profiles.active, "Work")
        // About 278 m north: outside 250 m, but within the 50 m minimum exit margin (300 m).
        profiles.locationChanged(latitude: 40.4168 + 0.0025, longitude: -3.7038, accuracy: 0)
        XCTAssertEqual(profiles.active, "Work")
        // About 311 m north: past 300 m.
        profiles.locationChanged(latitude: 40.4168 + 0.0028, longitude: -3.7038, accuracy: 0)
        XCTAssertEqual(profiles.active, "Home")
    }

    func testOverlappingPlacesStickUntilCurrentPlaceExitMarginIsPassed() {
        let alpha = ProfilePlace(latitude: 40.4168, longitude: -3.7038, radius: 250)
        let beta = ProfilePlace(latitude: 40.4168 + 0.0030, longitude: -3.7038, radius: 250)
        var profiles = MenuBarProfiles(profiles: ["Alpha": ["com.a"], "Beta": ["com.b"], "Home": ["com.c"]],
                                       active: "Home",
                                       places: ["Alpha": alpha, "Beta": beta])
        // Inside Beta only (~56 m from Beta, ~389 m from Alpha).
        profiles.locationChanged(latitude: 40.4168 + 0.0035, longitude: -3.7038, accuracy: 0)
        XCTAssertEqual(profiles.active, "Beta")
        // Overlap (~167 m from both): stays sticky on Beta even though Alpha sorts first.
        profiles.locationChanged(latitude: 40.4168 + 0.0015, longitude: -3.7038, accuracy: 0)
        XCTAssertEqual(profiles.active, "Beta")
        // Inside Alpha only (~334 m from Beta, past Beta's 250 + 50 m exit margin).
        profiles.locationChanged(latitude: 40.4168, longitude: -3.7038, accuracy: 0)
        XCTAssertEqual(profiles.active, "Alpha")
    }

    func testNaturalSortBreaksTiesAcrossAllTriggerQueries() {
        let window = ProfileSchedule(start: 540, end: 1020)
        let profiles = MenuBarProfiles(profiles: ["Work 10": ["com.a"], "Work 2": ["com.b"]],
                                       schedules: ["Work 10": window, "Work 2": window],
                                       appTriggers: ["Work 10": "com.app", "Work 2": "com.app"],
                                       places: ["Work 10": office, "Work 2": office])
        XCTAssertEqual(profiles.names, ["Work 2", "Work 10"])
        XCTAssertEqual(profiles.scheduledProfile(at: 600), "Work 2")
        XCTAssertEqual(profiles.appTriggeredProfile(running: ["com.app"]), "Work 2")
        XCTAssertEqual(profiles.placeProfile(latitude: office.latitude, longitude: office.longitude), "Work 2")
    }

    func testAChoiceMadeAtThePlaceStays() {
        var profiles = MenuBarProfiles(profiles: ["Work": ["com.a"], "Home": ["com.b"]], places: ["Work": office])
        profiles.locationChanged(latitude: 40.4168, longitude: -3.7038)
        profiles.active = "Home"
        profiles.locationChanged(latitude: 41.0, longitude: 2.0)
        XCTAssertEqual(profiles.active, "Home")
    }

    func testRenamingAndDeletingCarryThePlace() {
        var profiles = MenuBarProfiles(profiles: ["Work": ["com.a"]], places: ["Work": office])
        profiles.locationChanged(latitude: 40.4168, longitude: -3.7038)
        XCTAssertTrue(profiles.rename("Work", to: "Office"))
        XCTAssertEqual(profiles.places, ["Office": office])
        XCTAssertEqual(profiles.switched[.place], "Office")
        profiles.delete("Office")
        XCTAssertTrue(profiles.places.isEmpty)
        XCTAssertNil(profiles.switched[.place])
        XCTAssertNil(profiles.active)
    }

    func testTheMenuSaysWhyAProfileSwitched() {
        var profiles = MenuBarProfiles(profiles: ["Work": ["com.a"], "Home": ["com.b"]], active: "Home",
                                       places: ["Work": office])
        XCTAssertNil(profiles.switchReason(for: "Home"))
        profiles.locationChanged(latitude: 40.4168, longitude: -3.7038)
        XCTAssertEqual(profiles.switchReason(for: "Work"), .place(nil))
        XCTAssertNil(profiles.switchReason(for: "Home"))
        // Picked by hand: no reason, even though the place still holds.
        profiles.active = "Home"
        profiles.active = "Work"
        XCTAssertNil(profiles.switchReason(for: "Work"))
    }

    func testStoreRoundTripsPlaceLabels() {
        let suite = TestDefaults("MenuBarProfilesTests")
        defer { suite.remove() }
        var named = office
        named.label = "Office"
        let profiles = MenuBarProfiles(profiles: ["Work": ["com.a"], "Gym": ["com.b"]],
                                       places: ["Work": named, "Gym": office])
        UserDefaultsMenuBarProfilesStore(defaults: suite.defaults).profiles = profiles
        XCTAssertEqual(UserDefaultsMenuBarProfilesStore(defaults: suite.defaults).profiles, profiles)
    }

    func testStoreRoundTripsPlaces() {
        let suite = TestDefaults("MenuBarProfilesTests")
        defer { suite.remove() }
        let defaults = suite.defaults
        let store = UserDefaultsMenuBarProfilesStore(defaults: defaults)
        var profiles = MenuBarProfiles(profiles: ["Work": ["com.a"]], places: ["Work": office])
        profiles.locationChanged(latitude: 40.4168, longitude: -3.7038)
        store.profiles = profiles
        XCTAssertEqual(UserDefaultsMenuBarProfilesStore(defaults: defaults).profiles, profiles)
    }

    func testAProfileDecidesWhatShowsButKeepsAlwaysHidden() {
        let layout = MenuBarLayout(sections: ["com.a": .visible, "com.b": .hidden, "com.c": .alwaysHidden, "com.new": .hidden])
        // com.c is in the profile, but moving it to Always Hidden wins.
        let applied = MenuBarProfiles.applied(["com.b", "com.c"], alsoVisible: ["com.new"], to: layout)
        XCTAssertEqual(applied.sections, ["com.a": .hidden, "com.b": .visible, "com.c": .alwaysHidden, "com.new": .visible])
    }

    func testAppliedLetsAlsoVisibleOverrideAlwaysHiddenWithoutFabricatingAbsentBundles() {
        let layout = MenuBarLayout(sections: ["com.a": .visible, "com.b": .hidden,
                                              "com.c": .alwaysHidden, "com.d": .alwaysHidden])
        let applied = MenuBarProfiles.applied(["com.b", "com.c", "com.absent.profile"],
                                              alsoVisible: ["com.d", "com.absent.also"],
                                              to: layout)
        XCTAssertEqual(applied.sections, ["com.a": .hidden, "com.b": .visible,
                                          "com.c": .alwaysHidden, "com.d": .visible])
    }

    func testStoreRoundTrips() {
        let suite = TestDefaults("MenuBarProfilesTests")
        defer { suite.remove() }
        let defaults = suite.defaults
        let store = UserDefaultsMenuBarProfilesStore(defaults: defaults)
        store.profiles = MenuBarProfiles(profiles: ["Quiet": ["com.a"]], active: "Quiet")
        XCTAssertEqual(UserDefaultsMenuBarProfilesStore(defaults: defaults).profiles,
                       MenuBarProfiles(profiles: ["Quiet": ["com.a"]], active: "Quiet"))
    }

    func testEngineShowsTheProfilesAppsWhileCollapsed() {
        let items = FakeItems()
        let inventory = FakeInventory()
        inventory.items = [item("com.hidden", x: 1100), item("com.visible", x: 1400)]
        let visibility = FakeVisibility()
        let engine = NativeVisibilityEngine(items: items, inventory: inventory, visibility: visibility,
                                            captureActivity: FakeCaptureActivity(), clock: FakeClock(),
                                            ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                            itemFrame: { _ in separator },
                                            displays: { [mainDisplay] },
                                            isLTR: { true })
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)

        engine.setProfile(["com.hidden"])
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.hidden"])
        XCTAssertEqual(engine.hiddenItems.map(\.bundleIdentifier), ["com.visible"], "what the profile hides is offered in the separate bar")
        var saved: [String]?
        engine.readVisibleApps { saved = $0 }
        XCTAssertEqual(saved, ["com.hidden"])

        engine.setProfile(nil)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
    }
}

final class FreshReadKeepsChoicesTests: XCTestCase {
    private var visibility: FakeVisibility!
    private var engine: NativeVisibilityEngine!
    private var inventory: FakeInventory!
    // The engine holds its items weakly.
    private var items: FakeItems!

    override func setUp() {
        super.setUp()
        items = FakeItems()
        inventory = FakeInventory()
        inventory.items = [item("com.hidden", x: 1100), item("com.other", x: 1150), item("com.visible", x: 1400)]
        visibility = FakeVisibility()
        engine = NativeVisibilityEngine(items: items, inventory: inventory, visibility: visibility,
                                        captureActivity: FakeCaptureActivity(), clock: FakeClock(),
                                        ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                        itemFrame: { _ in separator },
                                        displays: { [mainDisplay] },
                                        isLTR: { true })
    }

    // A collapse re-reads the bar; it used to build its list without the
    // frontmost app or the active profile, undoing both.
    func testCollapsingKeepsTheFrontmostAppAndTheProfile() {
        engine.setActiveApp("com.hidden")
        engine.collapse { _ in }
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.hidden", "com.visible"])
        visibility.succeed(visibility.requests.count - 1)

        engine.expand()
        engine.setActiveApp(nil)
        engine.setProfile(["com.other"])
        engine.collapse { _ in }
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.other"])
    }

    // The bar is hidden from the last read then, and the list of hidden icons
    // has to follow a profile that changed since.
    func testHidingBehindAFullScreenAppListsWhatTheProfileHides() {
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        engine.invalidateLayout()
        engine.setProfile(["com.hidden"])
        inventory.items = []
        inventory.lastSnapshotMissedMenuBar = true
        engine.collapse { _ in }
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.hidden"])
        XCTAssertEqual(engine.hiddenItems.compactMap(\.bundleIdentifier), ["com.other", "com.visible"])
    }

    func testASwitchDuringACollapseIsAppliedOnceItLands() {
        engine.collapse { _ in }
        let collapse = visibility.requests.count - 1
        engine.setActiveApp("com.hidden")
        XCTAssertEqual(visibility.requests.count, collapse + 1, "nothing new while the collapse is in flight")
        visibility.succeed(collapse)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.hidden", "com.visible"])
    }
}

final class SavingProfilesTests: XCTestCase {
    private var items: FakeItems!
    private var inventory: FakeInventory!
    private var visibility: FakeVisibility!
    private var engine: NativeVisibilityEngine!
    private var capture: FakeCaptureActivity!

    override func setUp() {
        super.setUp()
        items = FakeItems()
        inventory = FakeInventory()
        inventory.items = [item("com.hidden", x: 1100), item("com.visible", x: 1400)]
        visibility = FakeVisibility()
        capture = FakeCaptureActivity()
        engine = NativeVisibilityEngine(items: items, inventory: inventory, visibility: visibility,
                                        captureActivity: capture, clock: FakeClock(),
                                        ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                        itemFrame: { _ in separator },
                                        displays: { [mainDisplay] },
                                        isLTR: { true })
    }

    // Before any read there used to be nothing to save, which made a profile
    // that hid every icon; and an expanded bar may have changed since.
    func testSavingReadsTheBarAsItIsNow() {
        var saved: [String]?
        engine.readVisibleApps { saved = $0 }
        XCTAssertEqual(saved, ["com.visible"])

        inventory.items = [item("com.hidden", x: 1350), item("com.visible", x: 1400)]
        engine.readVisibleApps { saved = $0 }
        XCTAssertEqual(saved, ["com.hidden", "com.visible"], "moved right of the arrow since the last read")
    }

    // It never answered, so Save Current Layout did nothing at all.
    func testSavingAnswersWhenTheBarChangesDuringTheRead() {
        inventory.holdsSnapshots = true
        var answers: [[String]?] = []
        engine.readVisibleApps { answers.append($0) }
        engine.invalidateLayout()
        XCTAssertTrue(answers.isEmpty)
        inventory.answerHeldSnapshots()
        XCTAssertEqual(answers, [nil])
    }

    // Superseded, the read says nothing about where the icons are.
    func testSavingDuringAReadThatIsDroppedSaysSo() {
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        capture.set(true)
        inventory.holdsSnapshots = true
        capture.set(false)
        var answers: [[String]?] = []
        engine.readVisibleApps { answers.append($0) }
        engine.expand()
        inventory.answerHeldSnapshots()
        XCTAssertEqual(answers, [nil])
    }

    // The hide's read was given up on, so there's nothing to wait for.
    func testSavingAfterOpeningTheBarMidHideReadsItAgain() {
        inventory.holdsSnapshots = true
        engine.collapse { _ in }
        engine.expand()
        var answers: [[String]?] = []
        engine.readVisibleApps { answers.append($0) }
        inventory.answerHeldSnapshots()
        XCTAssertEqual(answers, [["com.visible"]])
    }

    func testSavingAnUnresolvableBarSaysSo() {
        var answers: [[String]?] = []
        engine.readVisibleApps { answers.append($0) }
        inventory.items = [item("com.hidden", x: 5000), item("com.visible", x: 1400)]
        inventory.holdsSnapshots = true
        engine.readVisibleApps { answers.append($0) }
        engine.readVisibleApps { answers.append($0) }
        inventory.answerHeldSnapshots()
        XCTAssertEqual(answers, [["com.visible"], nil, nil], "not where the icons were before")
    }

    // Reading again then dropped the hide that was waiting for the first read.
    func testSavingRightAfterACallStillHidesTheIcons() {
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        capture.set(true)
        inventory.holdsSnapshots = true
        capture.set(false)
        let requests = visibility.requests.count
        var answers: [[String]?] = []
        engine.readVisibleApps { answers.append($0) }
        engine.readVisibleApps { answers.append($0) }
        XCTAssertEqual(answers, [])
        inventory.answerHeldSnapshots()
        XCTAssertEqual(answers, [["com.visible"], ["com.visible"]])
        XCTAssertEqual(visibility.requests.count, requests + 1)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
    }

    func testTheAppInFrontIsntSaved() {
        engine.setActiveApp("com.hidden")
        var saved: [String]?
        engine.readVisibleApps { saved = $0 }
        XCTAssertEqual(saved, ["com.visible"])
    }

    func testNothingVisibleSavesNothing() {
        inventory.items = [item("com.hidden", x: 1100)]
        var saved: [String]? = ["placeholder"]
        engine.readVisibleApps { saved = $0 }
        XCTAssertNil(saved)
    }
}

final class DisplayProfileTests: XCTestCase {
    private func profiles(active: String?) -> MenuBarProfiles {
        MenuBarProfiles(profiles: ["Laptop": ["com.a"], "Desk": ["com.a", "com.b"]], active: active, displayProfile: "Desk")
    }

    func testSwitchesWhileDockedAndBackAfter() {
        var p = profiles(active: "Laptop")
        p.displaysChanged(external: true)
        XCTAssertEqual(p.active, "Desk")
        p.displaysChanged(external: true)
        XCTAssertEqual(p.active, "Desk", "repeated display changes don't stack")
        p.displaysChanged(external: false)
        XCTAssertEqual(p.active, "Laptop")
        XCTAssertTrue(p.switches.isEmpty)
    }

    func testRestoresTheArrowToo() {
        var p = profiles(active: nil)
        p.displaysChanged(external: true)
        XCTAssertEqual(p.active, "Desk")
        p.displaysChanged(external: false)
        XCTAssertNil(p.active)
    }

    func testAManualChoiceWhileDockedSticks() {
        var p = profiles(active: "Laptop")
        p.displaysChanged(external: true)
        p.active = "Laptop"
        p.displaysChanged(external: false)
        XCTAssertEqual(p.active, "Laptop")
    }

    func testChangingTheDisplayProfileWhileSwitchedUndoesTheSwitch() {
        var p = profiles(active: "Laptop")
        p.profiles["Work"] = ["com.c"]
        p.displaysChanged(external: true)
        p.setDisplayProfile("Work")
        XCTAssertEqual(p.active, "Laptop")
        p.displaysChanged(external: true)
        XCTAssertEqual(p.active, "Work", "the new choice applies right away while docked")
        p.displaysChanged(external: false)
        XCTAssertEqual(p.active, "Laptop")

        p.displaysChanged(external: true)
        p.delete("Work")
        XCTAssertEqual(p.active, "Laptop", "deleting the display profile while switched goes back")
        XCTAssertTrue(p.switches.isEmpty)
    }

    func testNoDisplayProfileChangesNothing() {
        var p = MenuBarProfiles(profiles: ["Laptop": []], active: "Laptop")
        p.displaysChanged(external: true)
        XCTAssertEqual(p.active, "Laptop")
    }

    func testSwitchSurvivesARelaunch() {
        let suite = TestDefaults("DisplayProfileTests")
        defer { suite.remove() }
        let defaults = suite.defaults
        let store = UserDefaultsMenuBarProfilesStore(defaults: defaults)
        var p = profiles(active: nil)
        p.displaysChanged(external: true)
        store.profiles = p
        var reloaded = UserDefaultsMenuBarProfilesStore(defaults: defaults).profiles
        XCTAssertEqual(reloaded, p)
        reloaded.displaysChanged(external: false)
        XCTAssertNil(reloaded.active)
    }

    func testDanglingDisplayProfileAndNonexistentTriggerTargetsAreIgnored() {
        var p = MenuBarProfiles(profiles: ["Laptop": ["com.a"]], active: "Laptop", displayProfile: "Ghost")
        p.displaysChanged(external: true)
        XCTAssertEqual(p.active, "Laptop")
        XCTAssertTrue(p.switches.isEmpty)
        p.displaysChanged(external: false)
        XCTAssertEqual(p.active, "Laptop")

        p.setSchedule(ProfileSchedule(start: 540, end: 1020), for: "Ghost")
        p.setAppTrigger("com.app", for: "Ghost")
        p.setPlace(ProfilePlace(latitude: 40.4168, longitude: -3.7038, radius: 250), for: "Ghost")
        XCTAssertTrue(p.schedules.isEmpty)
        XCTAssertTrue(p.appTriggers.isEmpty)
        XCTAssertTrue(p.places.isEmpty)
    }

    func testClearingDisplayProfileWhileDockedRestoresPreviousAndStopsFutureSwitches() {
        var p = profiles(active: "Laptop")
        p.displaysChanged(external: true)
        XCTAssertEqual(p.active, "Desk")
        p.setDisplayProfile(nil)
        XCTAssertEqual(p.active, "Laptop")
        XCTAssertNil(p.displayProfile)
        XCTAssertTrue(p.switches.isEmpty)
        p.displaysChanged(external: true)
        XCTAssertEqual(p.active, "Laptop")
        XCTAssertTrue(p.switches.isEmpty)
    }
}

final class DeletedProfileTests: XCTestCase {
    // A pick made over a schedule stays when the scheduled profile is deleted
    // and another schedule covers the same time.
    func testAPickOutlivesADeletedProfilesSchedule() {
        let day = ProfileSchedule(start: 0, end: 1439)
        var p = MenuBarProfiles(profiles: ["One": [], "Two": [], "Mine": []], schedules: ["One": day, "Two": day])
        p.timeChanged(minute: 60)
        XCTAssertEqual(p.active, "One")
        p.active = "Mine"
        p.delete("One", minute: 60)
        p.timeChanged(minute: 61)
        XCTAssertEqual(p.active, "Mine")

        p.active = nil
        p.timeChanged(minute: 1439)
        p.timeChanged(minute: 60)
        XCTAssertEqual(p.active, "Two", "the next time it starts")
    }

    // Every trigger, ended by deleting its profile or by removing the trigger, over
    // each kind of choice.
    func testAChoiceStandsHoweverItsTriggerEnds() {
        let day = ProfileSchedule(start: 0, end: 1439)
        let here = ProfilePlace(latitude: 52, longitude: 4, radius: 200)
        let now = MenuBarProfiles.Conditions(running: ["com.app"], minute: 60, day: 1,
                                             location: MenuBarProfiles.Location(latitude: 52, longitude: 4))
        func check(_ p: inout MenuBarProfiles) {
            p.appsChanged(running: now.running)
            p.timeChanged(minute: 61, day: 1)
            p.locationChanged(latitude: 52, longitude: 4)
        }
        for trigger in [MenuBarProfiles.Trigger.app, .schedule, .place] {
            for choice in ["Mine", nil, "One"] {
                for deletes in [true, false] {
                    var p = MenuBarProfiles(profiles: ["One": [], "Two": [], "Mine": []])
                    for name in ["One", "Two"] {
                        switch trigger {
                        case .app: p.setAppTrigger("com.app", for: name)
                        case .schedule: p.setSchedule(day, for: name)
                        default: p.setPlace(here, for: name)
                        }
                    }
                    check(&p)
                    XCTAssertEqual(p.active, "One")
                    p.active = choice
                    if deletes {
                        p.delete("One", now: now)
                    } else {
                        switch trigger {
                        case .app: p.setAppTrigger(nil, for: "One", now: now)
                        case .schedule: p.setSchedule(nil, for: "One", now: now)
                        default: p.setPlace(nil, for: "One", now: now)
                        }
                    }
                    check(&p)
                    // Deleting the very profile that was picked leaves no choice.
                    let expected = deletes && choice == "One" ? "Two" : choice
                    XCTAssertEqual(p.active, expected, "\(trigger), \(choice ?? "none"), \(deletes ? "deleted" : "removed")")
                }
            }
        }
    }

    // The triggers it stood against apply again.
    func testDeletingTheChosenProfileLetsTheTriggerSwitchAgain() {
        var p = MenuBarProfiles(profiles: ["Work": [], "Mine": []], schedules: ["Work": ProfileSchedule(start: 540, end: 1020)])
        p.timeChanged(minute: 600)
        p.active = "Mine"
        p.delete("Mine", minute: 601)
        XCTAssertEqual(p.active, "Work")
        p.timeChanged(minute: 602)
        XCTAssertEqual(p.active, "Work")
        p.timeChanged(minute: 1020)
        XCTAssertNil(p.active)
    }

    func testDeletingAChoiceUnderASwitchKeepsTheSwitch() {
        var p = MenuBarProfiles(profiles: ["Work": [], "Mine": [], "Game": []], schedules: ["Work": ProfileSchedule(start: 540, end: 1020)],
                                appTriggers: ["Game": "com.game"])
        p.timeChanged(minute: 600)
        p.active = "Mine"
        p.appsChanged(running: ["com.game"])
        p.delete("Mine", running: ["com.game"], minute: 601)
        p.timeChanged(minute: 602)
        XCTAssertEqual(p.active, "Game")
        p.appsChanged(running: [])
        XCTAssertEqual(p.active, "Work")
    }

    // The next profile the trigger wants takes the old one's place, below a newer
    // trigger, whichever way the old one stopped applying.
    func testAnEditDoesntPutAnOlderTriggerOnTop() {
        typealias Edit = (inout MenuBarProfiles, MenuBarProfiles.Conditions) -> Void
        let day = ProfileSchedule(start: 540, end: 1020)
        let edits: [(String, choice: String?, Edit)] = [
            ("deleted, picked", "Mine", { $0.delete("Mine", now: $1) }),
            ("deleted", nil, { $0.delete("Mine", now: $1) }),
            ("schedule removed", nil, { $0.setSchedule(nil, for: "Mine", now: $1) }),
            ("schedule moved", nil, { $0.setSchedule(ProfileSchedule(start: 780, end: 1020), for: "Mine", now: $1) }),
            ("renamed", nil, { _ = $0.rename("Mine", to: "Zed", now: $1) }),
        ]
        for (name, choice, edit) in edits {
            var p = MenuBarProfiles(profiles: ["Mine": [], "Work": [], "Game": []], schedules: ["Mine": day, "Work": day],
                                    appTriggers: ["Game": "com.game"])
            p.timeChanged(minute: 600, day: 1)
            XCTAssertEqual(p.active, "Mine", name)
            if let choice { p.active = choice }
            p.appsChanged(running: ["com.game"])
            edit(&p, MenuBarProfiles.Conditions(running: ["com.game"], minute: 601, day: 1))
            XCTAssertEqual(p.active, "Game", name)
            p.timeChanged(minute: 602, day: 1)
            XCTAssertEqual(p.active, "Game", name)
            p.appsChanged(running: [])
            XCTAssertEqual(p.active, "Work", name)
            p.timeChanged(minute: 1020, day: 1)
            XCTAssertNil(p.active, name)
        }
    }

    // The next profile the trigger wants isn't a reason to leave the user's pick.
    func testAChoiceStandsWhenItsTriggerIsChanged() {
        let day = ProfileSchedule(start: 540, end: 1020)
        let now = MenuBarProfiles.Conditions(running: ["x"], minute: 600, day: 1)
        var p = MenuBarProfiles(profiles: ["Home": [], "Mine": [], "Work": []], schedules: ["Mine": day, "Work": day])
        p.timeChanged(minute: 600, day: 1)
        p.active = "Home"
        p.setSchedule(ProfileSchedule(start: 780, end: 1020), for: "Mine", now: now)
        p.timeChanged(minute: 601, day: 1)
        XCTAssertEqual(p.active, "Home")

        p = MenuBarProfiles(profiles: ["Home": [], "Mine": [], "Work": []], appTriggers: ["Mine": "x", "Work": "x"])
        p.appsChanged(running: ["x"])
        p.active = nil
        p.setAppTrigger("y", for: "Mine", now: now)
        p.appsChanged(running: ["x"])
        XCTAssertNil(p.active, "the arrow is a choice too")

        // Moved to where the Mac is, before that location was reported.
        let home = MenuBarProfiles.Location(latitude: 52, longitude: 4), away = MenuBarProfiles.Location(latitude: 40, longitude: 4)
        p = MenuBarProfiles(profiles: ["Home": [], "Mine": []], places: ["Home": ProfilePlace(latitude: 52, longitude: 4, radius: 200)])
        p.locationChanged(latitude: home.latitude, longitude: home.longitude)
        p.active = "Mine"
        p.setPlace(ProfilePlace(latitude: away.latitude, longitude: away.longitude, radius: 200), for: "Home",
                   now: MenuBarProfiles.Conditions(location: home))
        p.locationChanged(latitude: away.latitude, longitude: away.longitude)
        XCTAssertEqual(p.active, "Mine")
    }

    func testDeletingAPlaceWithoutALocationEndsItsSwitch() {
        var p = MenuBarProfiles(profiles: ["Home": [], "Mine": []], active: "Mine",
                                places: ["Home": ProfilePlace(latitude: 52, longitude: 4, radius: 200)])
        p.locationChanged(latitude: 52, longitude: 4)
        XCTAssertEqual(p.active, "Home")
        p.delete("Home", now: MenuBarProfiles.Conditions(minute: 600))
        XCTAssertEqual(p.active, "Mine")
        XCTAssertNil(p.switched[.place])
    }

    // Any order of edits, choices and triggers leaves switches that make sense,
    // and deleting or renaming a profile never overrides another one's choice.
    func testRandomEditsKeepSwitchesConsistent() {
        struct Generator: RandomNumberGenerator {
            var state: UInt64
            mutating func next() -> UInt64 {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return state ^ (state >> 31)
            }
        }
        var random = Generator(state: 7)
        let names = ["A", "B", "C", "D"]
        for round in 0..<150 {
            let suite = TestDefaults("RandomEdits")
            defer { suite.remove() }
            let store = UserDefaultsMenuBarProfilesStore(defaults: suite.defaults)
            var p = MenuBarProfiles()
            var now = MenuBarProfiles.Conditions(running: [], minute: 0, day: 1)
            for step in 0..<40 {
                let name = names.randomElement(using: &random)!
                func check(_ p: inout MenuBarProfiles) {
                    p.timeChanged(minute: now.minute!, day: now.day)
                    p.appsChanged(running: now.running)
                    if let place = now.location { p.locationChanged(latitude: place.latitude, longitude: place.longitude) }
                }
                let before = p
                // What must be active afterwards, if that's certain.
                var expected: String??
                switch Int.random(in: 0..<12, using: &random) {
                case 0, 1: p.save(name, apps: [name])
                case 2: p.setSchedule(Bool.random(using: &random) ? ProfileSchedule(start: 300, end: 1200) : nil, for: name, now: now)
                case 3: p.setAppTrigger(["x", "y", nil].randomElement(using: &random)!, for: name, now: now)
                case 4: p.setPlace(Bool.random(using: &random) ? ProfilePlace(latitude: 52, longitude: 4, radius: 200) : nil, for: name, now: now)
                case 5:
                    p.delete(name, now: now)
                    if before.active != name, before.chosen != name { expected = .some(before.active) }
                case 6:
                    let newName = names.randomElement(using: &random)!
                    let renamed = p.rename(name, to: newName, now: now)
                    if before.switches.isEmpty { expected = .some(renamed && before.active == name ? newName : before.active) }
                case 7:
                    p.active = p.names.randomElement(using: &random)
                case 8:
                    now.minute = Int.random(in: 0..<1440, using: &random)
                    now.day! += 1
                    p.timeChanged(minute: now.minute!, day: now.day)
                case 9:
                    now.running = Set(["x", "y"].filter { _ in Bool.random(using: &random) })
                    p.appsChanged(running: now.running)
                case 10:
                    now.location = MenuBarProfiles.Location(latitude: Bool.random(using: &random) ? 52 : 40, longitude: 4)
                    p.locationChanged(latitude: now.location!.latitude, longitude: 4)
                default: p.displaysChanged(external: Bool.random(using: &random))
                }
                let message = "round \(round), step \(step)"
                XCTAssertEqual(Set(p.switches.map(\.trigger)).count, p.switches.count, message)
                for item in p.switches {
                    XCTAssertEqual(p.switched[item.trigger], item.profile, message)
                }
                XCTAssertTrue(p.switched.values.allSatisfy { p.profiles[$0] != nil }, message)
                check(&p)
                if let expected { XCTAssertEqual(p.active, expected, message) }
                store.profiles = p
                XCTAssertEqual(store.profiles, p, message)
            }
        }
    }

    func testRenamingWithoutALocationKeepsAChoice() {
        var p = MenuBarProfiles(profiles: ["Home": [], "Mine": []], places: ["Home": ProfilePlace(latitude: 52, longitude: 4, radius: 200)])
        p.locationChanged(latitude: 52, longitude: 4)
        p.active = "Mine"
        XCTAssertTrue(p.rename("Home", to: "House", now: MenuBarProfiles.Conditions(minute: 600)))
        p.locationChanged(latitude: 52, longitude: 4)
        XCTAssertEqual(p.active, "Mine")
    }

    // The first name wins where two windows overlap.
    func testRenamingDoesntOverrideAChoice() {
        let day = ProfileSchedule(start: 0, end: 1440)
        for (old, new) in [("One", "Zed"), ("Two", "Aaa")] {
            var p = MenuBarProfiles(profiles: ["One": [], "Two": [], "Mine": []], schedules: ["One": day, "Two": day])
            p.timeChanged(minute: 600)
            p.active = "Mine"
            XCTAssertTrue(p.rename(old, to: new, now: MenuBarProfiles.Conditions(minute: 601)))
            p.timeChanged(minute: 602)
            XCTAssertEqual(p.active, "Mine", old)
        }
    }

    // Asleep from inside one window to inside the next, the same profile is
    // wanted before and after.
    func testAScheduleStartsAgainTheNextDay() {
        for (schedule, minute, next) in [(ProfileSchedule(start: 540, end: 1020), 600, 2),
                                         (ProfileSchedule(start: 0, end: 1440), 600, 2),
                                         (ProfileSchedule(start: 1320, end: 360), 1380, 2)] {
            var p = MenuBarProfiles(profiles: ["Work": [], "Mine": []], schedules: ["Work": schedule])
            p.timeChanged(minute: minute, day: 1)
            XCTAssertEqual(p.active, "Work")
            p.active = "Mine"
            p.timeChanged(minute: minute + 1, day: 1)
            XCTAssertEqual(p.active, "Mine")
            p.timeChanged(minute: minute, day: next)
            XCTAssertEqual(p.active, "Work")
        }
    }

    func testANightIsOneWindow() {
        var p = MenuBarProfiles(profiles: ["Night": [], "Mine": []], schedules: ["Night": ProfileSchedule(start: 1320, end: 360)])
        p.timeChanged(minute: 1380, day: 1)
        p.active = "Mine"
        p.timeChanged(minute: 60, day: 2)
        XCTAssertEqual(p.active, "Mine", "past midnight")
        p.timeChanged(minute: 1380, day: 2)
        XCTAssertEqual(p.active, "Night", "the next night")
    }

    // Settings from before the day was saved.
    func testAnUnknownStartDayDoesntOverrideAChoice() {
        var p = MenuBarProfiles(profiles: ["Work": [], "Mine": []], schedules: ["Work": ProfileSchedule(start: 540, end: 1020)])
        p.timeChanged(minute: 600, day: nil)
        p.active = "Mine"
        p.timeChanged(minute: 601, day: 5)
        XCTAssertEqual(p.active, "Mine")
        p.setSchedule(ProfileSchedule(start: 560, end: 1000), for: "Work")
        p.timeChanged(minute: 602, day: 5)
        XCTAssertEqual(p.active, "Mine", "other times for the same window")
        p.timeChanged(minute: 600, day: 6)
        XCTAssertEqual(p.active, "Work")

        // One that began yesterday, changed to one that began today.
        p.setSchedule(ProfileSchedule(start: 1320, end: 1200), for: "Work")
        p.timeChanged(minute: 601, day: 6)
        p.active = "Mine"
        p.setSchedule(ProfileSchedule(start: 540, end: 1020), for: "Work")
        p.timeChanged(minute: 602, day: 6)
        XCTAssertEqual(p.active, "Mine")
    }

    // A switch in effect isn't made again, which would put it over a newer one.
    func testANewDayDoesntReorderSwitches() {
        var p = MenuBarProfiles(profiles: ["Work": [], "Desk": []], displayProfile: "Desk",
                                schedules: ["Work": ProfileSchedule(start: 0, end: 1440)])
        p.timeChanged(minute: 600, day: 1)
        p.displaysChanged(external: true)
        p.timeChanged(minute: 600, day: 2)
        XCTAssertEqual(p.active, "Desk")
    }

    func testTheStartDayIsSaved() {
        let suite = TestDefaults("StartDay")
        defer { suite.remove() }
        let store = UserDefaultsMenuBarProfilesStore(defaults: suite.defaults)
        var p = MenuBarProfiles(profiles: ["Work": [], "Mine": []], schedules: ["Work": ProfileSchedule(start: 540, end: 1020)])
        p.timeChanged(minute: 600, day: 1)
        p.active = "Mine"
        store.profiles = p
        p = store.profiles
        p.timeChanged(minute: 600, day: 2)
        XCTAssertEqual(p.active, "Work")
    }

    func testAKeptAppIsntAskedAbout() {
        var tracker = NewMenuBarAppTracker(known: [], kept: ["x"])
        XCTAssertEqual(tracker.observe(MenuBarLayout(sections: ["x": .hidden, "y": .hidden])), ["y"])
        XCTAssertEqual(tracker.pending, ["y"])
    }

    func testDeletingTheProfileInUseMovesOnToTheNextTrigger() {
        let day = ProfileSchedule(start: 0, end: 1439)
        var p = MenuBarProfiles(profiles: ["One": [], "Two": []], schedules: ["One": day, "Two": day])
        p.timeChanged(minute: 60)
        p.delete("One", minute: 60)
        p.timeChanged(minute: 60)
        XCTAssertEqual(p.active, "Two")
    }

    func testOvernightOverrideAfterMidnightStaysForTheNightAndRearmsNextNight() {
        var p = MenuBarProfiles(profiles: ["Night": [], "Mine": []],
                                schedules: ["Night": ProfileSchedule(start: 1320, end: 360)])
        // Entered after midnight: startDay is day - 1 (1).
        p.timeChanged(minute: 60, day: 2)
        XCTAssertEqual(p.active, "Night")
        p.active = "Mine"
        p.timeChanged(minute: 300, day: 2)
        XCTAssertEqual(p.active, "Mine", "still the same night")
        // Next night starts (startDay == 2 > 1).
        p.timeChanged(minute: 1380, day: 2)
        XCTAssertEqual(p.active, "Night")

        p.active = "Mine"
        p.timeChanged(minute: 60, day: 3)
        XCTAssertEqual(p.active, "Mine", "still overridden past midnight")
        p.timeChanged(minute: 60, day: 4)
        XCTAssertEqual(p.active, "Night", "re-arms on a later night even if daytime was skipped")
    }

    func testOverridingWindowStillSwitchesToBackToBackWindow() {
        var p = MenuBarProfiles(profiles: ["A": [], "B": [], "Mine": []],
                                schedules: ["A": ProfileSchedule(start: 540, end: 720),
                                            "B": ProfileSchedule(start: 720, end: 1020)])
        p.timeChanged(minute: 600, day: 1)
        XCTAssertEqual(p.active, "A")
        p.active = "Mine"
        p.timeChanged(minute: 719, day: 1)
        XCTAssertEqual(p.active, "Mine")
        p.timeChanged(minute: 720, day: 1)
        XCTAssertEqual(p.active, "B")
        p.timeChanged(minute: 1020, day: 1)
        XCTAssertEqual(p.active, "Mine")
    }

    func testBackwardDayStepDoesNotDiscardUserOverride() {
        var p = MenuBarProfiles(profiles: ["Work": [], "Mine": []],
                                schedules: ["Work": ProfileSchedule(start: 540, end: 1020)])
        p.timeChanged(minute: 600, day: 5)
        XCTAssertEqual(p.active, "Work")
        p.active = "Mine"
        p.timeChanged(minute: 605, day: 4)
        XCTAssertEqual(p.active, "Mine")
    }

    func testDeletingChosenRestoresOverriddenTriggersInAllCasesOrder() {
        let here = ProfilePlace(latitude: 52, longitude: 4, radius: 200)
        let now = MenuBarProfiles.Conditions(running: ["com.app"], minute: 600, day: 1,
                                             location: MenuBarProfiles.Location(latitude: 52, longitude: 4))
        var p = MenuBarProfiles(profiles: ["Mine": [], "Desk": [], "Sched": [], "App": [], "Place": []],
                                displayProfile: "Desk",
                                schedules: ["Sched": ProfileSchedule(start: 540, end: 1020)],
                                appTriggers: ["App": "com.app"],
                                places: ["Place": here])
        // Fire triggers in reverse of Trigger.allCases order, then override all four.
        p.locationChanged(latitude: 52, longitude: 4)
        p.appsChanged(running: ["com.app"])
        p.timeChanged(minute: 600, day: 1)
        p.displaysChanged(external: true)
        p.active = "Mine"

        p.delete("Mine", now: now)
        XCTAssertNil(p.chosen)
        XCTAssertEqual(p.switches.map(\.trigger), MenuBarProfiles.Trigger.allCases)
        XCTAssertEqual(p.switches.map(\.profile), ["Desk", "Sched", "App", "Place"])
        XCTAssertEqual(p.active, "Place")

        // When another trigger sits above the user's choice, restored triggers go beneath it in Trigger.allCases order.
        p = MenuBarProfiles(profiles: ["Mine": [], "Desk": [], "Sched": [], "App": [], "Place": []],
                            displayProfile: "Desk",
                            schedules: ["Sched": ProfileSchedule(start: 540, end: 1020)],
                            appTriggers: ["App": "com.app"],
                            places: ["Place": here])
        p.locationChanged(latitude: 52, longitude: 4)
        p.timeChanged(minute: 600, day: 1)
        p.displaysChanged(external: true)
        p.active = "Mine"
        p.appsChanged(running: ["com.app"])
        p.delete("Mine", now: now)
        XCTAssertEqual(p.switches.map(\.trigger), [.display, .schedule, .place, .app])
        XCTAssertEqual(p.active, "App")
    }
}

final class EngineInteractionTests: XCTestCase {
    private var items: FakeItems!
    private var inventory: FakeInventory!
    private var visibility: FakeVisibility!
    private var clock: FakeClock!
    private var store: InMemoryNewMenuBarAppStore!
    private var timeouts: [() -> Void] = []

    override func setUp() {
        super.setUp()
        items = FakeItems()
        inventory = FakeInventory()
        inventory.items = [item("com.new", x: 1050), item("com.hidden", x: 1100), item("com.visible", x: 1400)]
        visibility = FakeVisibility()
        clock = FakeClock()
        store = InMemoryNewMenuBarAppStore()
        store.tracker = NewMenuBarAppTracker(known: ["com.hidden", "com.visible"])
        timeouts = []
    }

    private func makeEngine() -> NativeVisibilityEngine {
        let items = self.items!
        return NativeVisibilityEngine(items: items, inventory: inventory, visibility: visibility,
                                      captureActivity: FakeCaptureActivity(), clock: clock,
                                      newApps: store,
                                      ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                      itemFrame: { _ in separator },
                                      displays: { [mainDisplay] },
                                      isLTR: { true },
                                      afterActivationTimeout: { [weak self] in self?.timeouts.append($0) })
    }

    func testPresentationAskedDuringACollapseSurvivesAnExpand() {
        let engine = makeEngine()
        engine.collapse { _ in }
        engine.setPresenting(true)
        engine.expand()
        XCTAssertTrue(engine.isPresenting)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway"])
    }

    // The collapse's answer expanding the bar (an external display holds it
    // open) must not be followed by the restriction again.
    func testExpandingFromTheAnswerIsNotUndoneByAChangedApp() {
        let engine = makeEngine()
        engine.collapse { _ in engine.expand() }
        engine.setRevealedApps(["com.hidden"])
        visibility.succeed(0)
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(visibility.requests.count, 1)
    }

    func testHidingANewAppDuringACollapseLandsAfterIt() {
        let engine = makeEngine()
        engine.collapse { _ in }
        let collapse = visibility.requests.count - 1
        XCTAssertEqual(visibility.requests[collapse].bundles, ["com.brunoalumn.tuckaway", "com.new", "com.visible"])
        engine.resolveNewApp("com.new", keepVisible: false)
        visibility.succeed(collapse)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
    }

    func testALayoutChangeMidCollapseDropsIt() {
        let engine = makeEngine()
        var results: [CollapseResult] = []
        engine.collapse { results.append($0) }
        engine.invalidateLayout()
        XCTAssertEqual(engine.state, .expanded)
        let late = visibility.succeed(0)
        XCTAssertTrue(late.isInvalidated, "the old layout's restriction isn't kept")
        XCTAssertEqual(engine.state, .expanded)
    }

    func testATimedOutRestoreFailsOpen() {
        let engine = makeEngine()
        engine.collapse { _ in }
        let collapsed = visibility.succeed(visibility.requests.count - 1)
        engine.setPresenting(true)
        visibility.succeed(visibility.requests.count - 1)

        engine.setPresenting(false)
        timeouts.last?()
        XCTAssertTrue(collapsed.isInvalidated)
        XCTAssertEqual(engine.state, .expanded, "nothing held, so not collapsed")
        XCTAssertFalse(engine.isPresenting)

        engine.collapse { _ in }
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.new", "com.visible"], "the next collapse hides again")
    }

    func testAFailedPeekFailsOpen() {
        let engine = makeEngine()
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        engine.peekHiddenSection { _ in }
        visibility.fail(visibility.requests.count - 1)
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertFalse(engine.isPeeking)
    }

    // Find Hidden Icon clicks in the open bar too.
    func testAnOpenBarsIconsAreReadAgainBeforeAClick() {
        let engine = makeEngine()
        store.tracker = NewMenuBarAppTracker(known: ["com.hidden", "com.new", "com.visible"])
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        engine.expand()
        let old = engine.hiddenItems
        inventory.items = [item("com.new", x: 1000), item("com.hidden", x: 1060), item("com.visible", x: 1400)]
        var fresh: [MenuBarInventoryItem] = []
        engine.refreshHiddenItemFrames { fresh = $0 }
        let hidden = old.first { $0.bundleIdentifier == "com.hidden" }!
        XCTAssertEqual(MenuBarStripGeometry.currentFrame(ofItemAt: hidden.frame, in: old, among: fresh)?.minX, 1060)
        XCTAssertNil(MenuBarStripGeometry.currentFrame(ofItemAt: hidden.frame, in: old, among: []), "gone")
        XCTAssertEqual(MenuBarStripGeometry.currentFrame(ofItemAt: hidden.frame, in: [], among: fresh), hidden.frame)

        inventory.items = [item("com.hidden", x: 1060)]
        engine.refreshHiddenItemFrames { fresh = $0 }
        XCTAssertEqual(fresh.map(\.frame.minX), [1060], "com.new took its icon away")
        inventory.items = [MenuBarInventoryItem(bundleIdentifier: "com.new", frame: .zero, isUnreadable: true), item("com.hidden", x: 1070)]
        engine.refreshHiddenItemFrames { fresh = $0 }
        XCTAssertEqual(fresh.map(\.frame.minX), [1070], "and no longer holds up the others")
        inventory.items = [item("com.new", x: 1000), item("com.hidden", x: 1060)]
        engine.refreshHiddenItemFrames { fresh = $0 }
        XCTAssertEqual(fresh.map(\.frame.minX), [1000, 1060], "and put it back")

        inventory.items = [item("com.new", x: 1000), MenuBarInventoryItem(bundleIdentifier: "com.hidden", frame: .zero, isUnreadable: true)]
        engine.refreshHiddenItemFrames { fresh = $0 }
        XCTAssertEqual(fresh.map(\.frame.minX), [1000, 1060], "an app that doesn't answer keeps its place")
        inventory.items = []
        engine.refreshHiddenItemFrames { fresh = $0 }
        XCTAssertEqual(fresh, [], "behind a full-screen app a click would go to that")
        XCTAssertEqual(engine.hiddenItems.map(\.frame.minX), [1000, 1060])

        engine.setPresenting(true)
        inventory.items = [item("com.new", x: 1), item("com.hidden", x: 2), item("com.visible", x: 1400)]
        engine.refreshHiddenItemFrames { fresh = $0 }
        XCTAssertEqual(fresh.map(\.frame.minX), [1000, 1060], "not while they're hidden")
    }

    func testSavingDoesntCancelAnActivationInFlight() {
        let engine = makeEngine()
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        let expanding = visibility.requests.count - 1
        var saved: [String]?
        engine.readVisibleApps { saved = $0 }
        XCTAssertNotNil(saved)
        let assertion = visibility.succeed(expanding)
        XCTAssertFalse(assertion.isInvalidated, "the expanded restriction still lands")
    }
}

final class HiddenSeparatorsRereadTests: XCTestCase {
    private var items: FakeItems!
    private var inventory: FakeInventory!
    private var visibility: FakeVisibility!
    private var engine: NativeVisibilityEngine!
    private var clock: FakeClock!
    private var store: InMemoryNewMenuBarAppStore!
    private var separatorPlace: CGRect!

    private func unreadable(_ bundle: String) -> MenuBarInventoryItem {
        MenuBarInventoryItem(bundleIdentifier: bundle, frame: .zero, isUnreadable: true)
    }

    override func setUp() {
        super.setUp()
        items = FakeItems()
        inventory = FakeInventory()
        inventory.items = [item("com.always", x: 900), item("com.hidden", x: 1100), item("com.visible", x: 1400)]
        visibility = FakeVisibility()
        clock = FakeClock()
        store = InMemoryNewMenuBarAppStore()
        separatorPlace = alwaysHiddenSeparator
        let items = self.items!
        engine = NativeVisibilityEngine(items: items, inventory: inventory, visibility: visibility,
                                        captureActivity: FakeCaptureActivity(), clock: clock, newApps: store,
                                        ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                        itemFrame: { [unowned self] in $0 === items.toggleItem ? separator : separatorPlace },
                                        displays: { [mainDisplay] },
                                        isLTR: { true })
        // Expanded with "hide separators": a restriction is held from the start.
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        visibility.succeed(visibility.requests.count - 1)
    }

    func testCollapseUsesWhereTheShownIconsAreNow() {
        // ⌘-dragged right of the arrow while expanded.
        inventory.items = [item("com.always", x: 900), item("com.hidden", x: 1350), item("com.visible", x: 1400)]
        engine.collapse { _ in }
        XCTAssertEqual(inventory.partialSnapshots, 1)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.hidden", "com.visible"])
    }

    // The separator is out of the bar with its section, so where its window was
    // last says nothing.
    func testTheSeparatorThatIsntInTheBarDecidesNothing() {
        for (place, hidden) in [(alwaysHiddenSeparator, CGFloat(950)), (CGRect(x: 5000, y: 0, width: 20, height: 24), 1350)] {
            separatorPlace = place
            inventory.items = [item("com.always", x: 900), item("com.hidden", x: hidden), item("com.visible", x: 1400)]
            engine.collapse { _ in }
            visibility.succeed(visibility.requests.count - 1)
            XCTAssertEqual(visibility.requests.last?.bundles.contains("com.hidden"), hidden > 1300)
            engine.expand()
            visibility.succeed(visibility.requests.count - 1)
            XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.hidden", "com.visible"])
        }
    }

    // A kept app shows out of Always Hidden, and goes back there after.
    func testAKeptAppsSectionStaysAlwaysHidden() {
        engine.resolveNewApp("com.always", keepVisible: true)
        engine.invalidateLayout()
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        visibility.succeed(visibility.requests.count - 1)
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        XCTAssertEqual(visibility.requests.last?.bundles.contains("com.always"), true)
        XCTAssertEqual(engine.layout?.sections["com.always"], .alwaysHidden)
    }

    // It shows until it answers, but that doesn't take it out of Always Hidden.
    func testAnAppThatHungIsStillInAlwaysHidden() {
        let icons = inventory.items
        inventory.items[0] = unreadable("com.always")
        for _ in 0..<2 {
            engine.invalidateLayout()
            engine.collapse { _ in }
            visibility.succeed(visibility.requests.count - 1)
        }
        XCTAssertEqual(visibility.requests.last?.bundles.contains("com.always"), true, "hanging")
        engine.expand()
        visibility.succeed(visibility.requests.count - 1)
        inventory.items = icons
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        XCTAssertEqual(visibility.requests.last?.bundles.contains("com.always"), false)
        XCTAssertEqual(engine.layout?.sections["com.always"], .alwaysHidden)
        engine.expand()
        visibility.succeed(visibility.requests.count - 1)
        XCTAssertEqual(visibility.requests.last?.bundles.contains("com.always"), false)
    }

    func testAnAppThatAnsweredFromVisibleStaysThereWhenItHangsAgain() {
        let icons = inventory.items
        func reread() {
            engine.invalidateLayout()
            engine.collapse { _ in }
            visibility.succeed(visibility.requests.count - 1)
            engine.expand()
            visibility.succeed(visibility.requests.count - 1)
        }
        inventory.items[1] = unreadable("com.hidden")
        reread()
        // Dragged there meanwhile.
        inventory.items = [icons[0], item("com.hidden", x: 1350), icons[2]]
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        engine.expand()
        visibility.succeed(visibility.requests.count - 1)
        XCTAssertEqual(engine.layout?.sections["com.hidden"], .visible)
        inventory.items[1] = unreadable("com.hidden")
        reread()
        var saved: [String]?
        engine.readVisibleApps { saved = $0 }
        XCTAssertEqual(saved, ["com.hidden", "com.visible"])
    }

    // No app reports an icon then, which emptied Find Hidden Icon and the count
    // until the bar was opened and hidden again.
    func testHidingBehindAFullScreenAppKeepsTheHiddenIcons() {
        XCTAssertEqual(engine.hiddenItems.compactMap(\.bundleIdentifier), ["com.hidden"])
        for icons in [[], [MenuBarInventoryItem(bundleIdentifier: "com.visible", frame: .zero, isUnreadable: true)]] {
            inventory.items = icons
            engine.collapse { _ in }
            visibility.succeed(visibility.requests.count - 1)
            XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
            XCTAssertEqual(engine.hiddenItems.compactMap(\.bundleIdentifier), ["com.hidden"])
            engine.expand()
            visibility.succeed(visibility.requests.count - 1)
        }
    }

    // The last known places stand in while a full-screen app covers the bar.
    func testAnIconMovedInTheOpenBarStaysMoved() {
        inventory.items = [item("com.always", x: 900), item("com.hidden", x: 1350), item("com.visible", x: 1400)]
        engine.collapse { _ in }
        visibility.succeed(visibility.requests.count - 1)
        engine.invalidateLayout()
        inventory.lastSnapshotMissedMenuBar = true
        engine.collapse { _ in }
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.hidden", "com.visible"])
    }

    func testSavingALayoutReadsTheOpenBar() {
        inventory.items = [item("com.always", x: 900), item("com.hidden", x: 1350), item("com.visible", x: 1400)]
        let requests = visibility.requests.count
        var saved: [String]?
        engine.readVisibleApps { saved = $0 }
        XCTAssertEqual(saved, ["com.hidden", "com.visible"])
        XCTAssertEqual(visibility.requests.count, requests, "reading changes nothing in the bar")

        // Nor does it end what the held restriction does.
        clock.onClick?(.zero)
        XCTAssertEqual(clock.presses.count, 1)
    }

    func testSavingAnswersWhenTheOpenBarChangesDuringTheRead() {
        inventory.holdsSnapshots = true
        var answers: [[String]?] = []
        engine.readVisibleApps { answers.append($0) }
        engine.invalidateLayout()
        inventory.answerHeldSnapshots()
        XCTAssertEqual(answers, [nil])
    }

    // Only the read of the open bar ever finds it here, and that one hid it
    // without the question.
    func testANewAppThatAnswersInTheOpenBarIsAskedAbout() {
        for profile in [nil, ["com.visible"]] as [Set<String>?] {
            store.tracker = NewMenuBarAppTracker(known: ["com.always", "com.hidden", "com.visible"])
            let known = [item("com.always", x: 900), item("com.hidden", x: 1100), item("com.visible", x: 1400)]
            inventory.items = known + [unreadable("com.new")]
            engine.setProfile(profile)
            engine.invalidateLayout()
            engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
            visibility.succeed(visibility.requests.count - 1)
            var reported: [[String]] = []
            engine.onNewApps = { reported.append($0) }
            // Still busy.
            engine.collapse { _ in }
            visibility.succeed(visibility.requests.count - 1)
            engine.expand()
            visibility.succeed(visibility.requests.count - 1)
            XCTAssertEqual(reported, [])

            inventory.items = known + [item("com.new", x: 850)]
            engine.collapse { _ in }
            XCTAssertEqual(reported, [["com.new"]])
            XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.new", "com.visible"])
            visibility.succeed(visibility.requests.count - 1)
            engine.resolveNewApp("com.new", keepVisible: false)
            XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
            visibility.succeed(visibility.requests.count - 1)
        }
    }

    // It counted as visible, for good once a profile was saved.
    func testABusyAppKeepsItsPlaceInTheOpenBar() {
        inventory.items = [item("com.always", x: 900), unreadable("com.hidden"), item("com.visible", x: 1400)]
        var saved: [String]?
        engine.readVisibleApps { saved = $0 }
        XCTAssertEqual(saved, ["com.visible"])
        XCTAssertEqual(engine.hiddenItems, [item("com.hidden", x: 1100)], "still there to find and click")
        engine.collapse { _ in }
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
        XCTAssertEqual(engine.hiddenItems, [item("com.hidden", x: 1100)])
    }

    // Two icons in one place: the pick went to the busy one.
    func testABusyAppGivesUpItsPlaceToTheIconNowThere() {
        inventory.items = [item("com.always", x: 900), unreadable("com.hidden"), item("com.visible", x: 1102)]
        engine.collapse { _ in }
        XCTAssertEqual(engine.hiddenItems, [item("com.visible", x: 1102)])
        engine.expand()
        inventory.items = [item("com.always", x: 900), item("com.hidden", x: 1062), item("com.visible", x: 1102)]
        engine.refreshHiddenItemFrames { _ in }
        XCTAssertEqual(engine.hiddenItems, [item("com.hidden", x: 1062), item("com.visible", x: 1102)], "back once it answers")
    }

    // An item without a width takes no place, so nothing can take it away.
    func testABusyAppsEmptyItemDoesntCostItItsIcon() {
        inventory.items = [item("com.always", x: 900), item("com.hidden", x: 1100), item("com.hidden", x: 1200, width: 0), item("com.visible", x: 1200)]
        engine.readVisibleApps { _ in }
        XCTAssertEqual(engine.hiddenItems, [item("com.hidden", x: 1100), item("com.visible", x: 1200)])
        inventory.items = [item("com.always", x: 900), unreadable("com.hidden"), item("com.visible", x: 1200)]
        engine.readVisibleApps { _ in }
        XCTAssertEqual(engine.hiddenItems, [item("com.hidden", x: 1100), item("com.visible", x: 1200)])
    }

    // Right of the arrow it needs no question, and the profile decides.
    func testANewAppThatAnswersOnTheVisibleSideFollowsTheProfile() {
        store.tracker = NewMenuBarAppTracker(known: ["com.always", "com.hidden", "com.visible"])
        inventory.items = [item("com.visible", x: 1400), unreadable("com.new")]
        engine.setProfile(["com.visible"])
        engine.invalidateLayout()
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        visibility.succeed(visibility.requests.count - 1)
        inventory.items = [item("com.visible", x: 1400), item("com.new", x: 1450)]
        engine.collapse { _ in }
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
    }

    func testASaveOvertakenByTheReadThatReplacedItIsAnswered() {
        inventory.holdsSnapshots = true
        var answers: [[String]?] = []
        engine.readVisibleApps { answers.append($0) }
        engine.collapse { _ in }
        inventory.answerHeldSnapshotsNewestFirst()
        XCTAssertEqual(answers, [["com.visible"]])
    }

    // The hide then took the places from before the icons were moved.
    func testHidingDuringASaveReadsTheBarToo() {
        inventory.items = [item("com.always", x: 900), item("com.hidden", x: 1350), item("com.visible", x: 1400)]
        inventory.holdsSnapshots = true
        var answers: [[String]?] = []
        engine.readVisibleApps { answers.append($0) }
        engine.readVisibleApps { answers.append($0) }
        engine.collapse { _ in }
        inventory.answerHeldSnapshots()
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.hidden", "com.visible"])
        XCTAssertEqual(answers, [["com.hidden", "com.visible"], ["com.hidden", "com.visible"]])
    }

    func testAlwaysHiddenAppsKeepTheirSection() {
        // Hidden by the held restriction, so its frame is stale; it isn't re-read.
        inventory.items = [item("com.always", x: 1450), item("com.hidden", x: 1100), item("com.visible", x: 1400)]
        engine.collapse { _ in }
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
    }

    func testEndingPresentationModeAfterALayoutChangeReadsTheBarAgain() {
        engine.setPresenting(true)
        let presenting = visibility.succeed(visibility.requests.count - 1)
        engine.invalidateLayout()
        XCTAssertFalse(presenting.isInvalidated)
        XCTAssertEqual(items.alwaysHiddenItem?.isVisible, false)
        let requests = visibility.requests.count

        engine.setPresenting(false)
        XCTAssertTrue(presenting.isInvalidated)
        XCTAssertEqual(visibility.requests.count, requests, "a new app's icon may not be there yet")
        XCTAssertEqual(items.alwaysHiddenItem?.isVisible, true, "the read needs its position")

        // What the controller asks for once things settle.
        let reads = inventory.snapshots
        engine.updateAlwaysHiddenSection(enabled: true, separatorHidden: true)
        XCTAssertEqual(inventory.snapshots, reads + 1)
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.hidden", "com.visible"])
        XCTAssertFalse(visibility.succeed(visibility.requests.count - 1).isInvalidated)
    }

    func testAnUnresolvableReadKeepsTheCachedLayout() {
        inventory.items = [item("com.hidden", x: 5000), item("com.visible", x: 1400)]
        engine.collapse { _ in }
        XCTAssertEqual(visibility.requests.last?.bundles, ["com.brunoalumn.tuckaway", "com.visible"])
    }
}

// Triggers overlap: a display, a schedule, an app and a place can each switch.
final class OverlappingProfileTriggerTests: XCTestCase {
    private func profiles(active: String?) -> MenuBarProfiles {
        var p = MenuBarProfiles(profiles: ["Home": ["h"], "Desk": ["d"], "Night": ["n"]], active: active, displayProfile: "Desk")
        p.setSchedule(ProfileSchedule(start: 1200, end: 1400), for: "Night")
        return p
    }

    func testUnpluggingDuringAWindowIsNotUndoneWhenItEnds() {
        var p = profiles(active: "Home")
        p.displaysChanged(external: true)
        p.timeChanged(minute: 1200)
        XCTAssertEqual(p.active, "Night")
        p.displaysChanged(external: false)
        XCTAssertEqual(p.active, "Night")
        p.timeChanged(minute: 1400)
        XCTAssertEqual(p.active, "Home", "not Desk, whose display is gone")
    }

    func testAWindowEndingWhileAnAppIsOpenIsNotUndoneWhenItQuits() {
        var p = profiles(active: "Home")
        p.setAppTrigger("com.game", for: "Desk")
        p.timeChanged(minute: 1200)
        p.appsChanged(running: ["com.game"])
        p.timeChanged(minute: 1400)
        XCTAssertEqual(p.active, "Desk")
        p.appsChanged(running: [])
        XCTAssertEqual(p.active, "Home")
    }

    // Both want the same profile: it stays until the last one ends.
    func testAProfileStaysWhileAnotherTriggerWantsIt() {
        var p = profiles(active: "Home")
        p.setAppTrigger("com.game", for: "Night")
        p.timeChanged(minute: 1200)
        p.appsChanged(running: ["com.game"])
        p.timeChanged(minute: 1400)
        XCTAssertEqual(p.active, "Night")
        p.appsChanged(running: [])
        XCTAssertEqual(p.active, "Home")
    }

    func testAChoiceAfterDockingWithTheDisplaysProfileActiveSticks() {
        var p = profiles(active: "Desk")
        p.displaysChanged(external: true)
        XCTAssertNil(p.switchReason(for: "Desk"), "the user picked it")
        p.active = "Home"
        p.displaysChanged(external: true)
        XCTAssertEqual(p.active, "Home")
        p.displaysChanged(external: false)
        XCTAssertEqual(p.active, "Home")
    }

    // The user's pick survives triggers that share a profile.
    func testAPickSurvivesTwoTriggersForTheSameProfile() {
        var p = profiles(active: "Home")
        p.profiles["Play"] = ["p"]
        p.setSchedule(ProfileSchedule(start: 1200, end: 1400), for: "Desk")
        p.displaysChanged(external: true)
        p.active = "Play"
        p.timeChanged(minute: 1200)
        XCTAssertEqual(p.active, "Desk")
        XCTAssertEqual(p.chosen, "Play")
        p.timeChanged(minute: 1400)
        XCTAssertEqual(p.active, "Play")
        p.displaysChanged(external: false)
        XCTAssertEqual(p.active, "Play")
    }

    // However triggers start and end between each other, the newest one still
    // on decides, and the user's choice returns after the last.
    func testEveryOrderOfStartingAndEnding() {
        let wants = ["Desk", "Night", "Night"]
        // Every sequence of six turns of three triggers.
        for sequence in 0..<729 {
            var p = profiles(active: "Home")
            p.setAppTrigger("com.game", for: "Night")
            var on: [Int] = []
            var rest = sequence
            for step in 0..<6 {
                let trigger = rest % 3
                rest /= 3
                let starts = !on.contains(trigger)
                on.removeAll { $0 == trigger }
                if starts { on.append(trigger) }
                switch trigger {
                case 0: p.displaysChanged(external: starts)
                case 1: p.timeChanged(minute: starts ? 1200 : 1400)
                default: p.appsChanged(running: starts ? ["com.game"] : [])
                }
                XCTAssertEqual(p.active, on.last.map { wants[$0] } ?? "Home", "sequence \(sequence), step \(step)")
            }
        }
    }

    func testDeletingTheSharedProfileGoesBackToTheChoice() {
        var p = profiles(active: "Home")
        p.setSchedule(ProfileSchedule(start: 1200, end: 1400), for: "Desk")
        p.displaysChanged(external: true)
        p.timeChanged(minute: 1200)
        p.delete("Desk")
        XCTAssertEqual(p.active, "Home")
    }

    func testEditingAScheduleInItsWindowKeepsTheSwitchAndRemovingItEndsIt() {
        var p = profiles(active: "Home")
        p.timeChanged(minute: 1200)
        p.setSchedule(ProfileSchedule(start: 1200, end: 1300), for: "Night")
        XCTAssertEqual(p.active, "Night")
        p.timeChanged(minute: 1201)
        XCTAssertEqual(p.active, "Night")
        p.setSchedule(nil, for: "Night")
        XCTAssertEqual(p.active, "Home")
    }

    // Settings saved by 2.0 in the middle of two switches.
    func testReadsSwitchesSavedByEarlierVersions() {
        let suite = TestDefaults("EarlierProfileSwitches")
        defer { suite.remove() }
        let defaults = suite.defaults
        let store = UserDefaultsMenuBarProfilesStore(defaults: defaults)
        store.profiles = profiles(active: "Home")
        UserDefaultsMenuBarProfilesStore.switchKeys.forEach(defaults.removeObject)
        defaults.set("Night", forKey: "activeMenuBarProfile")
        defaults.set("Home", forKey: "menuBarProfileBeforeDisplay")
        defaults.set("Night", forKey: "scheduledMenuBarProfile")
        defaults.set("Desk", forKey: "menuBarProfileBeforeSchedule")

        var p = store.profiles
        XCTAssertEqual(p.chosen, "Home")
        XCTAssertEqual(p.active, "Night")
        p.timeChanged(minute: 1400)
        XCTAssertEqual(p.active, "Desk")
        p.displaysChanged(external: false)
        XCTAssertEqual(p.active, "Home")
        store.profiles = p
        XCTAssertNil(defaults.string(forKey: "menuBarProfileBeforeDisplay"))
        XCTAssertEqual(store.profiles, p)
    }

    // 2.0 kept the link of a switch the user had overridden.
    func testReadsAChoiceMadeDuringASwitchByEarlierVersions() {
        let suite = TestDefaults("EarlierOverriddenSwitch")
        defer { suite.remove() }
        let defaults = suite.defaults
        let store = UserDefaultsMenuBarProfilesStore(defaults: defaults)
        store.profiles = profiles(active: "Home")
        UserDefaultsMenuBarProfilesStore.switchKeys.forEach(defaults.removeObject)
        defaults.set("Night", forKey: "activeMenuBarProfile")
        defaults.set("Home", forKey: "menuBarProfileBeforeDisplay")

        var p = store.profiles
        p.displaysChanged(external: true)
        XCTAssertEqual(p.active, "Night")
        p.displaysChanged(external: false)
        XCTAssertEqual(p.active, "Night")
    }

    // 2.0 saved no link for a trigger that wanted the profile already in use.
    func testReadsASharedProfileSavedByEarlierVersions() {
        let suite = TestDefaults("EarlierSharedProfile")
        defer { suite.remove() }
        let defaults = suite.defaults
        let store = UserDefaultsMenuBarProfilesStore(defaults: defaults)
        store.profiles = profiles(active: "Home")
        UserDefaultsMenuBarProfilesStore.switchKeys.forEach(defaults.removeObject)
        defaults.set("Night", forKey: "activeMenuBarProfile")
        defaults.set("Night", forKey: "scheduledMenuBarProfile")
        defaults.set("", forKey: "menuBarProfileBeforeSchedule")
        defaults.set("Night", forKey: "appMenuBarProfile")

        var p = store.profiles
        XCTAssertNil(p.chosen, "the arrow's layout")
        p.timeChanged(minute: 1400)
        XCTAssertEqual(p.active, "Night", "its app is still open")
        p.appsChanged(running: [])
        XCTAssertNil(p.active)
    }

    // An older copy shares the settings but knows nothing of the newer keys.
    func testAChoiceMadeInAnOlderCopyIsKept() {
        let suite = TestDefaults("OlderCopyProfiles")
        defer { suite.remove() }
        let store = UserDefaultsMenuBarProfilesStore(defaults: suite.defaults)
        var p = profiles(active: "Home")
        p.displaysChanged(external: true)
        store.profiles = p
        XCTAssertEqual(store.profiles, p)

        suite.defaults.set("Night", forKey: "activeMenuBarProfile")
        XCTAssertEqual(store.profiles.active, "Night")
        XCTAssertEqual(store.profiles.chosen, "Night")
        p = store.profiles
        p.displaysChanged(external: true)
        XCTAssertEqual(p.active, "Night", "still docked, so the choice stays")

        suite.defaults.set("Desk", forKey: "activeMenuBarProfile")
        suite.defaults.set("Night", forKey: "menuBarProfileBeforeDisplay")
        XCTAssertEqual(store.profiles.active, "Desk")
        XCTAssertEqual(store.profiles.chosen, "Night")
    }

    // What each set of keys left by 2.0 reads as: [trigger: (profile, before)],
    // a nil `before` for a trigger that switched nothing.
    private func reading(active: String?, _ links: [MenuBarProfiles.Trigger: (profile: String, before: String?)],
                         saved: MenuBarProfiles? = nil) -> MenuBarProfiles {
        let suite = TestDefaults("ProfileLinks")
        defer { suite.remove() }
        let defaults = suite.defaults
        let store = UserDefaultsMenuBarProfilesStore(defaults: defaults)
        store.profiles = saved ?? profiles(active: active)
        if saved == nil { UserDefaultsMenuBarProfilesStore.switchKeys.forEach(defaults.removeObject) }
        defaults.set(active, forKey: "activeMenuBarProfile")
        let names: [MenuBarProfiles.Trigger: (String, String)] = [
            .display: ("", "Display"), .schedule: ("scheduledMenuBarProfile", "Schedule"),
            .app: ("appMenuBarProfile", "App"), .place: ("placeMenuBarProfile", "Place")]
        for (trigger, link) in links {
            if trigger != .display { defaults.set(link.profile, forKey: names[trigger]!.0) }
            defaults.set(link.before, forKey: "menuBarProfileBefore" + names[trigger]!.1)
        }
        return store.profiles
    }

    // Two ways lead down from Desk; only one of them uses every link.
    func testReadsEveryTriggerThatWasOnInEarlierVersions() {
        // Docked, then an app, then a schedule for the display's profile.
        var p = reading(active: "Desk", [.display: ("Desk", "Home"), .app: ("Night", "Desk"), .schedule: ("Desk", "Night")])
        XCTAssertEqual(p.switches.map(\.trigger), [.display, .app, .schedule])
        XCTAssertEqual(p.chosen, "Home")
        p.setSchedule(ProfileSchedule(start: 0, end: 1), for: "Desk")
        p.timeChanged(minute: 700)
        XCTAssertEqual(p.active, "Night", "its app is still open")

        // Docked, an app that wants the same profile, then the schedule's.
        p = reading(active: "Night", [.display: ("Desk", "Home"), .app: ("Desk", nil), .schedule: ("Night", "Desk")])
        XCTAssertEqual(p.switches.map(\.trigger), [.display, .app, .schedule])
        p.timeChanged(minute: 1400)
        p.displaysChanged(external: false)
        XCTAssertEqual(p.active, "Desk", "its app is still open")
        p.appsChanged(running: [])
        XCTAssertEqual(p.active, "Home")
    }

    // A pick made while one trigger was on survives another one.
    func testReadsAPickBetweenTwoSwitchesOfEarlierVersions() {
        var p = reading(active: "Night", [.display: ("Desk", "Home"), .schedule: ("Night", "Play")])
        XCTAssertNil(p.chosen, "there is no such profile")
        p = reading(active: "Desk", [.schedule: ("Night", "Desk"), .display: ("Desk", "Home")])
        XCTAssertEqual(p.chosen, "Home")
        XCTAssertEqual(p.switches.map(\.trigger), [.display])
        p.timeChanged(minute: 1400)
        XCTAssertEqual(p.active, "Desk")
    }

    // An older copy running in between ends, adds and deletes on its own.
    func testAnOlderCopyRunningInBetween() {
        // It saw the schedule's window end.
        var night = profiles(active: "Home")
        night.timeChanged(minute: 1200)
        let suite = TestDefaults("OlderCopyEndedASwitch")
        defer { suite.remove() }
        let store = UserDefaultsMenuBarProfilesStore(defaults: suite.defaults)
        store.profiles = night
        suite.defaults.removeObject(forKey: "scheduledMenuBarProfile")
        XCTAssertEqual(store.profiles.active, "Home")

        // It started one over the display's.
        var docked = profiles(active: "Home")
        docked.displaysChanged(external: true)
        var p = reading(active: "Night", [.schedule: ("Night", "Desk")], saved: docked)
        XCTAssertEqual(p.switches.map(\.trigger), [.display, .schedule])
        p.timeChanged(minute: 1400)
        p.displaysChanged(external: false)
        XCTAssertEqual(p.active, "Home")

        // It moved the schedule to the profile an app already used, with no link.
        var shared = profiles(active: "Home")
        shared.setAppTrigger("com.game", for: "Desk")
        shared.timeChanged(minute: 1200)
        shared.appsChanged(running: ["com.game"])
        p = reading(active: "Desk", [.schedule: ("Desk", nil)], saved: shared)
        p.appsChanged(running: [])
        XCTAssertEqual(p.active, "Desk", "the schedule's window is still on")
        p.timeChanged(minute: 1000)
        XCTAssertEqual(p.active, "Home")

        // It renamed the profiles in use.
        var renamed = night
        renamed.profiles["Late"] = renamed.profiles.removeValue(forKey: "Night")
        p = reading(active: "Late", [.schedule: ("Late", nil)], saved: renamed)
        p.timeChanged(minute: 1000)
        XCTAssertEqual(p.active, "Home")
        renamed = MenuBarProfiles(profiles: ["Home": [], "Desk": []], active: "Home", displayProfile: "Desk")
        renamed.displaysChanged(external: true)
        store.profiles = renamed
        suite.defaults.set(["Home": [], "Office": []] as [String: [String]], forKey: "menuBarProfiles")
        suite.defaults.set("Office", forKey: "activeMenuBarProfile")
        suite.defaults.set("Office", forKey: "displayMenuBarProfile")
        p = store.profiles
        p.displaysChanged(external: true)
        XCTAssertEqual(p.active, "Office")
        p.displaysChanged(external: false)
        XCTAssertEqual(p.active, "Home")

        // It deleted the display's profile and picked another one for displays.
        store.profiles = renamed
        suite.defaults.set(["Home": [], "Office": []] as [String: [String]], forKey: "menuBarProfiles")
        suite.defaults.removeObject(forKey: "activeMenuBarProfile")
        suite.defaults.set("Office", forKey: "displayMenuBarProfile")
        p = store.profiles
        p.displaysChanged(external: true)
        XCTAssertEqual(p.active, "Office")

        // It deleted the profile to go back to.
        docked.profiles["Home"] = nil
        p = reading(active: "Desk", [:], saved: docked)
        p.displaysChanged(external: false)
        XCTAssertNil(p.active)
    }

    func testTheChoiceUnderSeveralSwitches() {
        var p = profiles(active: "Home")
        p.displaysChanged(external: true)
        p.timeChanged(minute: 1200)
        XCTAssertEqual(p.chosen, "Home")
        p.active = nil
        XCTAssertNil(p.chosen)
    }

    func testSwitchReasonCoversAllTriggersStackRevealAndChosenSuppression() {
        let hq = ProfilePlace(latitude: 40.4168, longitude: -3.7038, radius: 250, label: "HQ")
        let gym = ProfilePlace(latitude: 41.0, longitude: 2.0, radius: 250)
        var p = MenuBarProfiles(
            profiles: ["Home": ["h"], "Desk": ["d"], "Night": ["n"], "Meetings": ["m"], "Office": ["o"], "Gym": ["g"]],
            active: "Home",
            displayProfile: "Desk",
            schedules: ["Night": ProfileSchedule(start: 1200, end: 1400)],
            appTriggers: ["Meetings": "us.zoom.xos"],
            places: ["Office": hq, "Gym": gym]
        )
        XCTAssertNil(p.switchReason(for: "Home"))

        p.displaysChanged(external: true)
        XCTAssertEqual(p.switchReason(for: "Desk"), .display)
        XCTAssertNil(p.switchReason(for: "Home"))

        p.timeChanged(minute: 1200)
        XCTAssertEqual(p.switchReason(for: "Night"), .schedule)
        XCTAssertNil(p.switchReason(for: "Desk"))

        p.appsChanged(running: ["us.zoom.xos"])
        XCTAssertEqual(p.switchReason(for: "Meetings"), .app("us.zoom.xos"))
        XCTAssertNil(p.switchReason(for: "Night"))

        p.locationChanged(latitude: hq.latitude, longitude: hq.longitude)
        XCTAssertEqual(p.switchReason(for: "Office"), .place("HQ"))
        XCTAssertNil(p.switchReason(for: "Meetings"))

        // Popping from the top reveals the underlying trigger's reason at each step.
        p.locationChanged(latitude: 0, longitude: 0)
        XCTAssertEqual(p.switchReason(for: "Meetings"), .app("us.zoom.xos"))
        XCTAssertNil(p.switchReason(for: "Office"))

        p.appsChanged(running: [])
        XCTAssertEqual(p.switchReason(for: "Night"), .schedule)

        p.timeChanged(minute: 1400)
        XCTAssertEqual(p.switchReason(for: "Desk"), .display)

        p.displaysChanged(external: false)
        XCTAssertEqual(p.active, "Home")
        XCTAssertNil(p.switchReason(for: "Home"))

        // Unlabeled place reports .place(nil).
        p.locationChanged(latitude: gym.latitude, longitude: gym.longitude)
        XCTAssertEqual(p.switchReason(for: "Gym"), .place(nil))
        p.locationChanged(latitude: 0, longitude: 0)

        // When chosen matches the triggered profile, switchReason is suppressed.
        p.active = "Night"
        p.timeChanged(minute: 1200)
        XCTAssertEqual(p.active, "Night")
        XCTAssertNil(p.switchReason(for: "Night"))
    }

    func testStoreDropsCorruptArraysOrphanLabelsUnknownTriggersAndDanglingNames() {
        let suite = TestDefaults("CorruptProfilesStore")
        defer { suite.remove() }
        let defaults = suite.defaults
        let store = UserDefaultsMenuBarProfilesStore(defaults: defaults)

        defaults.set(["Work": ["com.a"], "Home": ["com.b"]], forKey: "menuBarProfiles")
        defaults.set(["Work": [540, 1020], "Truncated": [540], "TooLong": [540, 1020, 1]],
                     forKey: "menuBarProfileSchedules")
        defaults.set(["Work": [40.4168, -3.7038, 250.0], "Truncated": [40.4168, -3.7038], "TooLong": [1.0, 2.0, 3.0, 4.0]],
                     forKey: "menuBarProfilePlaces")
        defaults.set(["Work": "HQ", "Orphan": "Nowhere", "Truncated": "Broken"],
                     forKey: "menuBarProfilePlaceLabels")
        defaults.set("GhostSched", forKey: "activeMenuBarProfile")
        defaults.set("GhostChosen", forKey: "chosenMenuBarProfile")
        defaults.set([["unknown", "Work"], ["display"], ["display", "GhostSwitch"], ["schedule", "GhostSched"]],
                     forKey: "menuBarProfileSwitches")
        defaults.set("GhostSwitch", forKey: "displaySwitchedMenuBarProfile")
        defaults.set("GhostSched", forKey: "scheduledMenuBarProfile")

        let loaded = store.profiles
        XCTAssertEqual(loaded.schedules, ["Work": ProfileSchedule(start: 540, end: 1020)])
        XCTAssertEqual(loaded.places, ["Work": ProfilePlace(latitude: 40.4168, longitude: -3.7038, radius: 250, label: "HQ")])
        XCTAssertTrue(loaded.switches.isEmpty)
        XCTAssertNil(loaded.chosen)
        XCTAssertNil(loaded.active)

        // Unknown/truncated switch entries and dangling chosen are dropped while valid switches survive.
        defaults.set("Work", forKey: "activeMenuBarProfile")
        defaults.set("GhostChosen", forKey: "chosenMenuBarProfile")
        defaults.set([["bogus", "Work"], ["app"], ["schedule", "Work"]], forKey: "menuBarProfileSwitches")
        defaults.set("Work", forKey: "scheduledMenuBarProfile")
        let partial = store.profiles
        XCTAssertEqual(partial.switches, [MenuBarProfiles.Switch(trigger: .schedule, profile: "Work")])
        XCTAssertNil(partial.chosen)
        XCTAssertEqual(partial.active, "Work")

        // Dangling active with no switches loads as nil.
        UserDefaultsMenuBarProfilesStore.switchKeys.forEach(defaults.removeObject)
        defaults.set("GhostActive", forKey: "activeMenuBarProfile")
        let danglingActive = store.profiles
        XCTAssertNil(danglingActive.chosen)
        XCTAssertNil(danglingActive.active)
    }
}

final class ProfileShortcutToggleTests: XCTestCase {
    private var profiles = MenuBarProfiles(profiles: ["Work": ["a"], "Home": ["b"]])

    func testShortcutSwitchesToItsProfileAndBackToTheArrow() {
        profiles.toggle("Work")
        XCTAssertEqual(profiles.active, "Work")
        profiles.toggle("Work")
        XCTAssertNil(profiles.active)
    }

    func testAnotherProfilesShortcutSwitchesStraightToIt() {
        profiles.active = "Work"
        profiles.toggle("Home")
        XCTAssertEqual(profiles.active, "Home")
    }

    func testShortcutForADeletedProfileDoesNothing() {
        profiles.active = "Work"
        profiles.toggle("Gone")
        XCTAssertEqual(profiles.active, "Work")
    }
}

// Most tests don't care about the day, or about what else a trigger could want.
extension MenuBarProfiles {
    mutating func timeChanged(minute: Int) { timeChanged(minute: minute, day: nil) }
    mutating func delete(_ name: String, running: Set<String> = [], minute: Int? = nil) {
        delete(name, now: Conditions(running: running, minute: minute))
    }
    mutating func rename(_ name: String, to newName: String, running: Set<String> = []) -> Bool {
        rename(name, to: newName, now: Conditions(running: running))
    }
    mutating func setSchedule(_ schedule: ProfileSchedule?, for name: String) { setSchedule(schedule, for: name, now: Conditions()) }
    mutating func setAppTrigger(_ bundle: String?, for name: String) { setAppTrigger(bundle, for: name, now: Conditions()) }
    mutating func setPlace(_ place: ProfilePlace?, for name: String) { setPlace(place, for: name, now: Conditions()) }
}
