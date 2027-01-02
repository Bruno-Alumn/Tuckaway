//
//  CollapseSupervisorTests.swift
//  TuckawayUnitTests
//

import AppKit
import XCTest

// Drives the real macOS 27 engine through the supervisor, with the visibility
// API answered by hand and the delays fired by hand, so every order of events
// can be played without waiting.
final class CollapseSupervisorTests: XCTestCase {
    private var items: FakeItems!
    private var inventory: FakeInventory!
    private var visibility: FakeVisibility!
    private var capture: FakeCaptureActivity!
    private var engine: NativeVisibilityEngine!
    private var supervisor: CollapseSupervisor!
    private var scheduled: [(delay: TimeInterval, work: DispatchWorkItem)] = []
    // What the controller's hooks saw, in order.
    private var arrowShowsCollapsed: Bool?
    private var collapses = 0
    private var failures = 0
    private var autoCollapses = 0
    private var cancelledAutoCollapses = 0
    private var requests = 0
    private var isUserBusy = false
    private var isHeldOpen = false
    private static let display = MenuBarDisplay(identifier: "main", appKitFrame: CGRect(x: 0, y: 0, width: 2000, height: 1000),
                                                accessibilityFrame: CGRect(x: 0, y: 0, width: 2000, height: 1000))
    private var displays = [display]

    override func setUp() {
        super.setUp()
        items = FakeItems()
        inventory = FakeInventory()
        inventory.items = [Self.icon("com.hidden", x: 1100), Self.icon("com.visible", x: 1400)]
        visibility = FakeVisibility()
        capture = FakeCaptureActivity()
        engine = makeEngine()
        supervisor = CollapseSupervisor(engine: engine) { [unowned self] in scheduled.append(($0, $1)) }
        supervisor.hooks = CollapseSupervisor.Hooks(
            isUserBusy: { [unowned self] in isUserBusy },
            isHeldOpen: { [unowned self] in isHeldOpen },
            requestCollapse: { [unowned self] in
                requests += 1
                supervisor.collapse()
            },
            startAutoCollapse: { [unowned self] in autoCollapses += 1 },
            cancelAutoCollapse: { [unowned self] in cancelledAutoCollapses += 1 },
            updateArrow: { [unowned self] in arrowShowsCollapsed = engine.state == .collapsed },
            didCollapse: { [unowned self] in collapses += 1 },
            didFailToCollapse: { [unowned self] in failures += 1 })
    }

    private static func icon(_ bundle: String, x: CGFloat) -> MenuBarInventoryItem {
        MenuBarInventoryItem(bundleIdentifier: bundle, frame: CGRect(x: x, y: 0, width: 24, height: 24))
    }

    private func makeEngine() -> NativeVisibilityEngine {
        return NativeVisibilityEngine(items: items, inventory: inventory, visibility: visibility,
                                      captureActivity: capture, clock: FakeClock(),
                                      ownBundleIdentifier: "com.brunoalumn.tuckaway",
                                      itemFrame: { _ in CGRect(x: 1300, y: 0, width: 20, height: 24) },
                                      displays: { [unowned self] in displays }, isLTR: { true },
                                      afterActivationTimeout: { _ in })
    }

    // Runs the newest delay, as the clock would; superseded ones are cancelled.
    private func fireLastDelay() {
        scheduled.last?.work.perform()
    }

    private func collapseSuccessfully() {
        supervisor.collapse()
        visibility.succeed(visibility.requests.count - 1)
    }

    // MARK: Interrupted collapses

    func testAnAppOpeningMidCollapseHidesAgainOnceThingsSettle() {
        supervisor.collapse()
        XCTAssertEqual(engine.state, .calibrating)

        XCTAssertTrue(supervisor.layoutMayHaveChanged())
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(failures, 1, "the controller has to hear it, or its arrow stays wrong")
        XCTAssertEqual(scheduled.map(\.delay), [CollapseSupervisor.settleDelay])

        // The cancelled activation answering late must not count.
        XCTAssertTrue(visibility.succeed(0).isInvalidated)
        XCTAssertEqual(collapses, 0)

        fireLastDelay()
        visibility.succeed(1)
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertEqual(collapses, 1)
        XCTAssertEqual(arrowShowsCollapsed, true)
    }

    func testAWakeOrDisplayChangeWhileCollapsedHidesAgain() {
        collapseSuccessfully()
        XCTAssertTrue(supervisor.layoutMayHaveChanged())
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(arrowShowsCollapsed, false)

        fireLastDelay()
        visibility.succeed(1)
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testLayoutChangeWhileHiddenCancelsAutoCollapseWithoutStartingIt() {
        collapseSuccessfully()
        autoCollapses = 0
        cancelledAutoCollapses = 0

        XCTAssertTrue(supervisor.layoutMayHaveChanged())
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(autoCollapses, 0, "the settle delay handles hiding again, not auto-collapse")
        XCTAssertEqual(cancelledAutoCollapses, 1)
        XCTAssertTrue(supervisor.isCollapsePending)

        // An interrupted collapse behaves the same way while invalidateLayout() runs.
        fireLastDelay()
        XCTAssertEqual(engine.state, .calibrating)
        XCTAssertTrue(supervisor.layoutMayHaveChanged())
        XCTAssertEqual(autoCollapses, 0)
        XCTAssertEqual(cancelledAutoCollapses, 2)
    }

    func testABarTheUserLeftOpenStaysOpen() {
        XCTAssertFalse(supervisor.layoutMayHaveChanged())
        XCTAssertTrue(scheduled.isEmpty)
        XCTAssertEqual(failures, 0)
    }

    // A dock sends several display changes, and login opens many apps.
    func testEachChangeRestartsTheWait() {
        collapseSuccessfully()
        supervisor.layoutMayHaveChanged()
        // The bar is already open by the second change.
        supervisor.layoutMayHaveChanged()
        XCTAssertEqual(scheduled.map(\.work.isCancelled), [true, false])
        scheduled.forEach { $0.work.perform() }
        XCTAssertEqual(requests, 1)
    }

    // A display connecting right after a wake: the controller asks whether the bar
    // was hidden to know if the display should hold it open.
    func testABarWaitingToHideCountsAsHiddenUntilItDoes() {
        collapseSuccessfully()
        supervisor.layoutMayHaveChanged()
        XCTAssertTrue(supervisor.layoutMayHaveChanged())

        isHeldOpen = true
        fireLastDelay()
        XCTAssertFalse(supervisor.layoutMayHaveChanged(), "the wait is over")
    }

    func testABarTheUserOpenedWhileWaitingIsTheirs() {
        collapseSuccessfully()
        supervisor.layoutMayHaveChanged()
        supervisor.cancelCollapseSoon()
        XCTAssertFalse(supervisor.layoutMayHaveChanged())
    }

    // The collapse is dropped while macOS is still reading the icons.
    func testAChangeWhileTheIconsAreReadHidesAgain() {
        inventory.holdsSnapshots = true
        supervisor.collapse()
        XCTAssertTrue(visibility.requests.isEmpty)
        supervisor.layoutMayHaveChanged()
        inventory.answerHeldSnapshots()
        XCTAssertTrue(visibility.requests.isEmpty, "the stale read must not hide anything")
        XCTAssertEqual(engine.state, .expanded)

        inventory.holdsSnapshots = false
        fireLastDelay()
        visibility.succeed(0)
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testAChangeDuringTheRetryStartsOver() {
        supervisor.collapse()
        supervisor.layoutMayHaveChanged()
        fireLastDelay()
        XCTAssertEqual(engine.state, .calibrating)
        supervisor.layoutMayHaveChanged()
        XCTAssertEqual(scheduled.count, 2)

        fireLastDelay()
        visibility.succeed(2)
        XCTAssertEqual(engine.state, .collapsed)
        XCTAssertTrue(visibility.succeed(1).isInvalidated)
        XCTAssertEqual(engine.state, .collapsed, "the dropped try can't undo the one that worked")
    }

    // MARK: When not to hide again

    func testItWaitsWhileTheUserIsInTheMenuBar() {
        collapseSuccessfully()
        supervisor.layoutMayHaveChanged()
        isUserBusy = true
        fireLastDelay()
        XCTAssertEqual(requests, 0)
        XCTAssertEqual(scheduled.last?.delay, CollapseSupervisor.busyDelay)

        isUserBusy = false
        fireLastDelay()
        XCTAssertEqual(requests, 1)
    }

    func testAnExternalDisplayKeepsTheBarOpen() {
        collapseSuccessfully()
        supervisor.layoutMayHaveChanged()
        isHeldOpen = true
        fireLastDelay()
        XCTAssertEqual(requests, 0)
        XCTAssertEqual(scheduled.count, 1, "not asked again until something changes")
    }

    func testTheUserDecidingMeanwhileCancelsIt() {
        collapseSuccessfully()
        supervisor.layoutMayHaveChanged()
        supervisor.cancelCollapseSoon()
        fireLastDelay()
        XCTAssertEqual(requests, 0)
    }

    func testNothingHappensIfItIsAlreadyHidden() {
        supervisor.collapseSoon()
        collapseSuccessfully()
        fireLastDelay()
        XCTAssertEqual(requests, 0)
    }

    // MARK: Failed collapses

    func testAFailedCollapseAsksForAutoCollapseThreeTimesThenStops() {
        for attempt in 0..<6 {
            supervisor.collapse()
            visibility.fail(attempt)
            XCTAssertEqual(engine.state, .expanded)
            XCTAssertEqual(arrowShowsCollapsed, false)
        }
        XCTAssertEqual(failures, 6)
        XCTAssertEqual(autoCollapses, CollapseSupervisor.maxFailures)
    }

    func testASuccessAllowsRetriesAgain() {
        for attempt in 0..<4 {
            supervisor.collapse()
            visibility.fail(attempt)
        }
        XCTAssertEqual(autoCollapses, 3)
        collapseSuccessfully()
        engine.expand()
        XCTAssertEqual(autoCollapses, 4)
    }

    // An interrupted collapse says nothing about whether collapsing works.
    func testInterruptionsDoNotUseUpTheRetries() {
        for _ in 0..<5 {
            supervisor.collapse()
            supervisor.layoutMayHaveChanged()
        }
        let before = autoCollapses
        supervisor.collapse()
        visibility.fail(visibility.requests.count - 1)
        XCTAssertEqual(autoCollapses, before + 1)
    }

    func testRetryingAfterFailuresOnlyWhenTheBarShouldBeHidden() {
        supervisor.retryAfterFailure()
        XCTAssertTrue(scheduled.isEmpty, "nothing failed")
        supervisor.collapse()
        visibility.fail(0)
        supervisor.retryAfterFailure()
        fireLastDelay()
        visibility.succeed(1)
        XCTAssertEqual(engine.state, .collapsed)

        supervisor.willExpand()
        engine.expand()
        supervisor.retryAfterFailure()
        XCTAssertEqual(scheduled.count, 1, "the user opened it")
    }

    // Nobody asked for this one, so nobody would click again either.
    func testHidingAgainIsRetriedWithoutAutoCollapse() {
        collapseSuccessfully()
        supervisor.layoutMayHaveChanged()
        for attempt in 1...CollapseSupervisor.maxFailures {
            let waiting = scheduled.count
            fireLastDelay()
            visibility.fail(attempt)
            XCTAssertEqual(scheduled.count, waiting + (attempt < CollapseSupervisor.maxFailures ? 1 : 0))
        }
        XCTAssertEqual(engine.state, .expanded)
    }

    func testHidingAgainLeavesTheRetryToAutoCollapse() {
        supervisor.hooks.isAutoCollapseOn = { true }
        collapseSuccessfully()
        supervisor.layoutMayHaveChanged()
        fireLastDelay()
        visibility.fail(1)
        XCTAssertEqual(scheduled.count, 1)
    }

    func testAFailedCollapseTheUserAskedForIsNotRepeated() {
        supervisor.collapse()
        visibility.fail(0)
        XCTAssertTrue(scheduled.isEmpty)
    }

    func testMissingAccessibilityReportsAFailure() {
        inventory.isAuthorized = false
        supervisor.collapse()
        XCTAssertEqual(failures, 1)
        XCTAssertTrue(visibility.requests.isEmpty)
        XCTAssertTrue(scheduled.isEmpty)
    }

    // MARK: The arrow

    // A capture ending needs the restriction again; when macOS refuses, the
    // engine opens the bar without anyone having asked.
    func testTheArrowFollowsABarTheEngineOpenedItself() {
        collapseSuccessfully()
        XCTAssertEqual(arrowShowsCollapsed, true)
        capture.set(true)
        capture.set(false)
        visibility.fail(visibility.requests.count - 1)
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(arrowShowsCollapsed, false)
        XCTAssertEqual(autoCollapses, 1)
    }

    // A display change in a call makes the engine forget the layout, and when
    // the call ends the bar can't be read yet.
    func testABarThatCouldntHideAgainAfterACallIsRetried() {
        collapseSuccessfully()
        capture.set(true)
        supervisor.layoutMayHaveChanged()
        fireLastDelay()
        XCTAssertEqual(engine.state, .collapsed)
        scheduled = []
        displays = []
        capture.set(false)
        XCTAssertEqual(engine.state, .expanded)
        XCTAssertEqual(arrowShowsCollapsed, false)
        displays = [Self.display]
        fireLastDelay()
        visibility.succeed(visibility.requests.count - 1)
        XCTAssertEqual(engine.state, .collapsed)
    }

    // Nothing said that anything changed, as when a dock with the microphone goes.
    func testABarThatCouldntBeReadAfterACallIsRetried() {
        collapseSuccessfully()
        capture.set(true)
        displays = []
        capture.set(false)
        XCTAssertEqual(engine.state, .expanded)
        displays = [Self.display]
        fireLastDelay()
        visibility.succeed(visibility.requests.count - 1)
        XCTAssertEqual(engine.state, .collapsed)
    }

    func testABarTheUserOpenedInACallStaysOpen() {
        collapseSuccessfully()
        capture.set(true)
        supervisor.layoutMayHaveChanged()
        supervisor.willExpand()
        scheduled = []
        engine.expand()
        XCTAssertTrue(scheduled.isEmpty)
    }

    func testAnotherEnginesChangesAreIgnored() {
        let other = makeEngine()
        other.collapse { _ in }
        XCTAssertEqual(other.state, .calibrating)
        XCTAssertNil(arrowShowsCollapsed)
    }

    // MARK: Memory

    func testNothingKeepsTheSupervisorOrTheEngineAlive() {
        weak var weakSupervisor: CollapseSupervisor?
        weak var weakEngine: NativeVisibilityEngine?
        var work: [DispatchWorkItem] = []
        autoreleasepool {
            let engine = makeEngine()
            let supervisor = CollapseSupervisor(engine: engine) { work.append($1) }
            weakEngine = engine
            weakSupervisor = supervisor
            // Both an unanswered activation and a waiting retry hold closures.
            supervisor.collapse()
            supervisor.layoutMayHaveChanged()
            supervisor.collapse()
        }
        XCTAssertNil(weakSupervisor)
        XCTAssertNil(weakEngine)
        XCTAssertEqual(work.map(\.isCancelled), [true], "a retry must not outlive its supervisor")
    }
}
