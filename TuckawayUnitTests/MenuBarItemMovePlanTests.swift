//
//  MenuBarItemMovePlanTests.swift
//  TuckawayUnitTests
//

import ApplicationServices
import CoreGraphics
import XCTest

final class MenuBarItemMovePlanTests: XCTestCase {
    func testAppsAreVisibleByNameOnlyWhereTheyCanBeKept() {
        let arrow = CGRect(x: 500, y: 0, width: 20, height: 24)
        let centers: [String: CGFloat] = ["left": 480, "right": 540]
        func byName(marks: Bool, isLTR: Bool = true) -> Set<String> {
            MenuBarItemMovePlan.visibleByName(centers, arrow: arrow, marksVisibleApps: marks, isLTR: isLTR)
        }
        XCTAssertEqual(byName(marks: true), ["left"])
        XCTAssertEqual(byName(marks: true, isLTR: false), ["right"])
        // On macOS 13–26 what is between the separator and the arrow is visible by its place.
        XCTAssertEqual(byName(marks: false), [])
    }

    func testMoveUpAndDown() {
        let ids = ["a", "b", "c"]
        func moved(_ step: MenuBarItemMovePlan.Step, _ index: Int, skipping: Set<String> = []) -> [String]? {
            MenuBarItemMovePlan.row(moving: step, ids[index], in: ids, skipping: skipping).map {
                MenuBarItemMovePlan.inserting(ids[index], into: ids, aboveRow: $0)
            }
        }
        XCTAssertNil(moved(.up, 0))
        XCTAssertEqual(moved(.down, 0), ["b", "a", "c"])
        XCTAssertEqual(moved(.up, 1), ["b", "a", "c"])
        XCTAssertEqual(moved(.down, 1), ["a", "c", "b"])
        XCTAssertEqual(moved(.up, 2), ["a", "c", "b"])
        XCTAssertNil(moved(.down, 2))
        // An app kept visible by name: its icon is elsewhere in the bar.
        XCTAssertNil(moved(.up, 1, skipping: ["a"]))
        XCTAssertNil(moved(.down, 1, skipping: ["c"]))
        XCTAssertEqual(moved(.up, 2, skipping: ["b"]), ["c", "a", "b"])
        XCTAssertEqual(moved(.down, 0, skipping: ["b"]), ["b", "c", "a"])
        XCTAssertNil(MenuBarItemMovePlan.row(moving: .up, "gone", in: ids))
    }

    func testInsertsIntoAnotherListAtTheDropRow() {
        XCTAssertEqual(MenuBarItemMovePlan.inserting("x", into: ["a", "b", "c"], aboveRow: 0), ["x", "a", "b", "c"])
        XCTAssertEqual(MenuBarItemMovePlan.inserting("x", into: ["a", "b", "c"], aboveRow: 2), ["a", "b", "x", "c"])
        XCTAssertEqual(MenuBarItemMovePlan.inserting("x", into: ["a", "b", "c"], aboveRow: 3), ["a", "b", "c", "x"])
        XCTAssertEqual(MenuBarItemMovePlan.inserting("x", into: [], aboveRow: 0), ["x"])
    }

    func testReordersWithinOneList() {
        // Moving down: NSTableView counts the row with the item still in place.
        XCTAssertEqual(MenuBarItemMovePlan.inserting("a", into: ["a", "b", "c", "d"], aboveRow: 3), ["b", "c", "a", "d"])
        XCTAssertEqual(MenuBarItemMovePlan.inserting("a", into: ["a", "b", "c", "d"], aboveRow: 4), ["b", "c", "d", "a"])
        // Moving up.
        XCTAssertEqual(MenuBarItemMovePlan.inserting("d", into: ["a", "b", "c", "d"], aboveRow: 1), ["a", "d", "b", "c"])
        // Dropping where it already is.
        XCTAssertEqual(MenuBarItemMovePlan.inserting("b", into: ["a", "b", "c"], aboveRow: 1), ["a", "b", "c"])
        XCTAssertEqual(MenuBarItemMovePlan.inserting("b", into: ["a", "b", "c"], aboveRow: 2), ["a", "b", "c"])
    }

    func testSortsItemsIntoSectionsByBoundary() {
        XCTAssertEqual(MenuBarSection.of(centerX: 100, hiddenBoundaryX: 500, alwaysHiddenBoundaryX: 300), .alwaysHidden)
        XCTAssertEqual(MenuBarSection.of(centerX: 400, hiddenBoundaryX: 500, alwaysHiddenBoundaryX: 300), .hidden)
        XCTAssertEqual(MenuBarSection.of(centerX: 600, hiddenBoundaryX: 500, alwaysHiddenBoundaryX: 300), .visible)
        // Without the always-hidden section everything left of the boundary is hidden.
        XCTAssertEqual(MenuBarSection.of(centerX: 100, hiddenBoundaryX: 500, alwaysHiddenBoundaryX: nil), .hidden)
    }

    func testEmptyListsLandBesideTheirBoundary() {
        for (section, side, mirrored): (MenuBarSection, MenuBarDropSide, MenuBarDropSide) in
            [(.alwaysHidden, .before, .after), (.hidden, .before, .after), (.visible, .after, .before)] {
            XCTAssertEqual(section.emptyListSide(isLTR: true), side)
            XCTAssertEqual(section.emptyListSide(isLTR: false), mirrored)
        }
    }

    func testTheMenuIsAboutTheClickedRowOrFromTheKeyboardTheSelectedOne() {
        XCTAssertEqual(MenuBarItemMovePlan.menuRow(clicked: 2, selected: 0, isClick: true), 2)
        XCTAssertEqual(MenuBarItemMovePlan.menuRow(clicked: -1, selected: 0, isClick: true), -1, "the empty space")
        XCTAssertEqual(MenuBarItemMovePlan.menuRow(clicked: -1, selected: 3, isClick: false), 3)
    }

    func testClampsOutOfRangeRows() {
        XCTAssertEqual(MenuBarItemMovePlan.inserting("x", into: ["a"], aboveRow: 9), ["a", "x"])
        XCTAssertEqual(MenuBarItemMovePlan.inserting("x", into: ["a"], aboveRow: -3), ["x", "a"])
    }

    func testAnchorsToTheNextItemThenThePreviousOne() {
        XCTAssertEqual(MenuBarItemMovePlan.anchor(for: "x", in: ["a", "x", "b"]), .before("b"))
        XCTAssertEqual(MenuBarItemMovePlan.anchor(for: "x", in: ["x", "a"]), .before("a"))
        XCTAssertEqual(MenuBarItemMovePlan.anchor(for: "x", in: ["a", "b", "x"]), .after("b"))
        XCTAssertEqual(MenuBarItemMovePlan.anchor(for: "x", in: ["x"]), .emptyList)
    }

    func testFirstReleaseIsJustInsideTheAnchorsNearEdge() {
        let item = CGRect(x: 0, y: 0, width: 30, height: 22)
        let anchor = CGRect(x: 100, y: 0, width: 24, height: 22)
        XCTAssertEqual(MenuBarItemMovePlan.releaseX(placing: item, .before, of: anchor), 104)
        XCTAssertEqual(MenuBarItemMovePlan.releaseX(placing: item, .after, of: anchor), 120)
        XCTAssertEqual(MenuBarItemMovePlan.releaseX(placing: item, .before, of: CGRect(x: 100, y: 0, width: 8, height: 22)), 102)
    }

    func testNextStepIsNilOnceTheItemIsInPlace() {
        XCTAssertNil(MenuBarItemMovePlan.nextStep(in: ["a", "x", "b"], item: "x", .before, of: "b"))
        XCTAssertNil(MenuBarItemMovePlan.nextStep(in: ["a", "x", "b"], item: "x", .after, of: "a"))
        XCTAssertNil(MenuBarItemMovePlan.nextStep(in: ["a", "b"], item: "x", .before, of: "b"))
    }

    func testNextStepIsNilWhenItemIsItsOwnAnchor() {
        XCTAssertNil(MenuBarItemMovePlan.nextStep(in: ["x", "a"], item: "x", .before, of: "x"))
        XCTAssertNil(MenuBarItemMovePlan.nextStep(in: ["a", "x"], item: "x", .after, of: "x"))
    }

    func testNextStepPassesOneNeighbourTowardsTheGoal() {
        // Before c from the far left: pass a, then b.
        let first = MenuBarItemMovePlan.nextStep(in: ["x", "a", "b", "c", "d"], item: "x", .before, of: "c")
        XCTAssertEqual(first?.pass, "a")
        XCTAssertEqual(first?.direction, .right)
        XCTAssertEqual(MenuBarItemMovePlan.nextStep(in: ["a", "x", "b", "c", "d"], item: "x", .before, of: "c")?.pass, "b")
        // After c from the left: passes c itself last.
        XCTAssertEqual(MenuBarItemMovePlan.nextStep(in: ["a", "b", "x", "c", "d"], item: "x", .after, of: "c")?.pass, "c")
        // Before b from the far right: pass d, c, then b.
        let left = MenuBarItemMovePlan.nextStep(in: ["a", "b", "c", "d", "x"], item: "x", .before, of: "b")
        XCTAssertEqual(left?.pass, "d")
        XCTAssertEqual(left?.direction, .left)
        XCTAssertEqual(MenuBarItemMovePlan.nextStep(in: ["a", "b", "x", "c", "d"], item: "x", .before, of: "b")?.pass, "b")
        // After b from the right stops short of b.
        XCTAssertEqual(MenuBarItemMovePlan.nextStep(in: ["a", "b", "c", "x"], item: "x", .after, of: "b")?.pass, "c")
        XCTAssertNil(MenuBarItemMovePlan.nextStep(in: ["a", "b", "x", "c"], item: "x", .after, of: "b"))
    }

    func testNextStepAlwaysReachesTheGoal() {
        let others = ["a", "b", "c", "d"]
        for start in 0...others.count {
            for anchor in others {
                for side in [MenuBarDropSide.before, .after] {
                    var bar = others
                    bar.insert("x", at: start)
                    var steps = 0
                    while steps < 10, let step = MenuBarItemMovePlan.nextStep(in: bar, item: "x", side, of: anchor) {
                        bar.swapAt(bar.firstIndex(of: "x")!, bar.firstIndex(of: step.pass)!)
                        steps += 1
                    }
                    let item = bar.firstIndex(of: "x")!, target = bar.firstIndex(of: anchor)!
                    XCTAssertEqual(item, side == .before ? target - 1 : target + 1, "start \(start), \(side) \(anchor)")
                    XCTAssertLessThanOrEqual(steps, others.count)
                }
            }
        }
    }

    func testMovesIntoVisibleMarkTheAppOnMacOS27() {
        XCTAssertEqual(MenuBarItemMovePlan.action(from: .hidden, to: .visible, isKept: false, marksVisibleApps: true), .keepVisible)
        XCTAssertEqual(MenuBarItemMovePlan.action(from: .alwaysHidden, to: .visible, isKept: false, marksVisibleApps: true), .keepVisible)
        XCTAssertEqual(MenuBarItemMovePlan.action(from: .visible, to: .visible, isKept: false, marksVisibleApps: true), .drag)
        XCTAssertEqual(MenuBarItemMovePlan.action(from: .visible, to: .visible, isKept: true, marksVisibleApps: true), .none,
                       "a kept app's icon sits left of the arrow")
        XCTAssertEqual(MenuBarItemMovePlan.action(from: .visible, to: .hidden, isKept: true, marksVisibleApps: true), .stopKeepingAndDrag)
        XCTAssertEqual(MenuBarItemMovePlan.action(from: .hidden, to: .alwaysHidden, isKept: false, marksVisibleApps: true), .drag)
    }

    func testEverythingIsDraggedBeforeMacOS27() {
        for from in MenuBarSection.leftToRight {
            for to in MenuBarSection.leftToRight {
                XCTAssertEqual(MenuBarItemMovePlan.action(from: from, to: to, isKept: false, marksVisibleApps: false), .drag)
            }
        }
    }

    // It stayed visible, and the row jumped back without a word.
    func testAKeptAppCanLeaveVisibleOnceTuckawayMayArrangeTheBar() {
        for to in [MenuBarSection.hidden, .alwaysHidden] {
            XCTAssertEqual(MenuBarItemMovePlan.action(from: .visible, to: to, isKept: true, marksVisibleApps: false), .stopKeepingAndDrag)
        }
        XCTAssertEqual(MenuBarItemMovePlan.action(from: .visible, to: .visible, isKept: true, marksVisibleApps: false), .drag)
    }

    // Placed by the table already, its icons were dragged past each other and back.
    func testAnAppsIconsInPlaceNeedNoDrag() {
        for (side, bar) in [(MenuBarDropSide.before, ["x", "e1", "e2", "e3", "a", "y"]), (.after, ["x", "a", "e1", "e2", "e3", "y"])] {
            let placements = MenuBarItemMovePlan.placements(of: ["e1", "e2", "e3"], side, of: "a")
            XCTAssertEqual(placements.count, 3)
            for step in placements {
                XCTAssertNil(MenuBarItemMovePlan.nextStep(in: bar, item: step.element, side, of: step.anchor!))
            }
            // From anywhere, they end up there.
            var order = ["e3", "a", "e1", "x", "y", "e2"]
            for step in placements {
                order.removeAll { $0 == step.element }
                let index = order.firstIndex(of: step.anchor!)!
                order.insert(step.element, at: side == .before ? index : index + 1)
            }
            XCTAssertEqual(order.filter { !["x", "y"].contains($0) }, bar.filter { !["x", "y"].contains($0) })
        }
        let empty = MenuBarItemMovePlan.placements(of: ["e1", "e2"], .after, of: nil)
        XCTAssertEqual(empty.map(\.element), ["e1", "e2"])
        XCTAssertEqual(empty.map(\.anchor), [nil, "e1"])
    }

    // Its left icon is in Always Hidden, and so was what landed beside that.
    func testAnchorIsNotTheIconASplitAppHasInAnotherList() {
        func anchor(_ ids: [String], isLTR: Bool = true, excluding: Set<String> = []) -> MenuBarDropAnchor {
            MenuBarItemMovePlan.anchor(for: "x", in: ids, excluding: excluding, split: ["s", "x"], isLTR: isLTR)
        }
        XCTAssertEqual(anchor(["x", "s", "b"]), .before("b"))
        XCTAssertEqual(anchor(["b", "x", "s"]), .after("b"))
        XCTAssertEqual(anchor(["x", "s"]), .emptyList)
        XCTAssertEqual(anchor(["b", "s", "x"]), .after("s"), "its right icon is in this one")
        XCTAssertEqual(anchor(["b", "s", "x"], isLTR: false), .after("b"))
        XCTAssertEqual(anchor(["x", "s"], isLTR: false), .before("s"))
        XCTAssertEqual(anchor(["x", "b", "c"], excluding: ["b"]), .before("c"))
    }

    func testAnchorSkipsKeptAppsWhoseIconsSitLeftOfTheArrow() {
        // Visible lists a kept app first, though its icon is on the hidden side.
        XCTAssertEqual(MenuBarItemMovePlan.anchor(for: "clock", in: ["clock", "kept", "wifi"], excluding: ["kept"]), .before("wifi"))
        XCTAssertEqual(MenuBarItemMovePlan.anchor(for: "clock", in: ["kept", "clock"], excluding: ["kept"]), .emptyList)
        XCTAssertEqual(MenuBarItemMovePlan.anchor(for: "clock", in: ["wifi", "clock"], excluding: []), .after("wifi"))
    }

    func testSectionOfRTLAndExactBoundaryTies() {
        // RTL: visible is left of hiddenBoundaryX, always-hidden is right of alwaysHiddenBoundaryX.
        XCTAssertEqual(MenuBarSection.of(centerX: 200, hiddenBoundaryX: 300, alwaysHiddenBoundaryX: 500, isLTR: false), .visible)
        XCTAssertEqual(MenuBarSection.of(centerX: 400, hiddenBoundaryX: 300, alwaysHiddenBoundaryX: 500, isLTR: false), .hidden)
        XCTAssertEqual(MenuBarSection.of(centerX: 600, hiddenBoundaryX: 300, alwaysHiddenBoundaryX: 500, isLTR: false), .alwaysHidden)
        XCTAssertEqual(MenuBarSection.of(centerX: 600, hiddenBoundaryX: 300, alwaysHiddenBoundaryX: nil, isLTR: false), .hidden)
        XCTAssertEqual(MenuBarSection.of(centerX: 200, hiddenBoundaryX: 300, alwaysHiddenBoundaryX: nil, isLTR: false), .visible)

        // Exact boundary ties stay on the less-hidden side in both directions.
        XCTAssertEqual(MenuBarSection.of(centerX: 500, hiddenBoundaryX: 500, alwaysHiddenBoundaryX: 300, isLTR: true), .visible)
        XCTAssertEqual(MenuBarSection.of(centerX: 300, hiddenBoundaryX: 500, alwaysHiddenBoundaryX: 300, isLTR: true), .hidden)
        XCTAssertEqual(MenuBarSection.of(centerX: 500, hiddenBoundaryX: 500, alwaysHiddenBoundaryX: nil, isLTR: true), .visible)

        XCTAssertEqual(MenuBarSection.of(centerX: 300, hiddenBoundaryX: 300, alwaysHiddenBoundaryX: 500, isLTR: false), .visible)
        XCTAssertEqual(MenuBarSection.of(centerX: 500, hiddenBoundaryX: 300, alwaysHiddenBoundaryX: 500, isLTR: false), .hidden)
        XCTAssertEqual(MenuBarSection.of(centerX: 300, hiddenBoundaryX: 300, alwaysHiddenBoundaryX: nil, isLTR: false), .visible)
    }

    func testKeptAppActionMatrixAcrossAllSectionPairs() {
        for from in MenuBarSection.leftToRight {
            for to in MenuBarSection.leftToRight {
                let expectedWhenMarking: MenuBarMoveAction
                if to == .visible {
                    expectedWhenMarking = from == .visible ? .none : .keepVisible
                } else {
                    expectedWhenMarking = .stopKeepingAndDrag
                }
                XCTAssertEqual(MenuBarItemMovePlan.action(from: from, to: to, isKept: true, marksVisibleApps: true),
                               expectedWhenMarking, "marks=true, \(from) -> \(to)")

                let expectedWithoutMarking: MenuBarMoveAction = to == .visible ? .drag : .stopKeepingAndDrag
                XCTAssertEqual(MenuBarItemMovePlan.action(from: from, to: to, isKept: true, marksVisibleApps: false),
                               expectedWithoutMarking, "marks=false, \(from) -> \(to)")
            }
        }
    }

    func testAnchorEdgeCasesForMissingExcludedAndRTLSplit() {
        // Missing id returns emptyList across every overload.
        XCTAssertEqual(MenuBarItemMovePlan.anchor(for: "missing", in: ["a", "b"]), .emptyList)
        XCTAssertEqual(MenuBarItemMovePlan.anchor(for: "missing", in: ["a", "b"], excluding: ["a"]), .emptyList)
        XCTAssertEqual(MenuBarItemMovePlan.anchor(for: "missing", in: ["a", "b"], excluding: [], split: [], isLTR: true), .emptyList)

        // Having the moved id itself in `excluded` never drops it from the lookup.
        XCTAssertEqual(MenuBarItemMovePlan.anchor(for: "x", in: ["a", "x", "b"], excluding: ["x"]), .before("b"))
        XCTAssertEqual(MenuBarItemMovePlan.anchor(for: "x", in: ["a", "x"], excluding: ["x"]), .after("a"))
        XCTAssertEqual(MenuBarItemMovePlan.anchor(for: "x", in: ["a", "x", "b"], excluding: ["x", "b"], split: [], isLTR: true), .after("a"))

        // RTL with only a split neighbour on its left skips it (its left icon is in a more hidden section).
        XCTAssertEqual(MenuBarItemMovePlan.anchor(for: "x", in: ["s", "x"], excluding: [], split: ["s"], isLTR: false), .emptyList)
        XCTAssertEqual(MenuBarItemMovePlan.anchor(for: "x", in: ["s", "x"], excluding: [], split: ["s"], isLTR: true), .after("s"))
    }
}

final class AccessibilityAnswerTests: XCTestCase {
    // A helper without an Accessibility server refuses at once, with the same error.
    func testOnlyAnAppThatUsedUpTheTimeIsBusy() {
        func isBusy(_ error: AXError, _ time: TimeInterval) -> Bool {
            if case .busy = AccessibilityAnswer<Int>(error, took: time, limit: 0.25) { return true }
            return false
        }
        XCTAssertTrue(isBusy(.cannotComplete, 0.25))
        XCTAssertFalse(isBusy(.cannotComplete, 0.004))
        XCTAssertFalse(isBusy(.noValue, 0.3))
        XCTAssertFalse(isBusy(.attributeUnsupported, 0.3))
    }

    func testABusyAppGetsMoreTimeAndTheOthersAreAskedOnce() {
        var limits: [Float] = []
        func ask(_ answers: [AccessibilityAnswer<Int>]) -> AccessibilityAnswer<Int> {
            limits = []
            return .asking { limits.append($0); return answers[limits.count - 1] }
        }
        guard case .value(1) = ask([.value(1)]) else { return XCTFail("answered") }
        XCTAssertEqual(limits, [0.25])
        guard case .nothing = ask([.nothing]) else { return XCTFail("has no icons") }
        XCTAssertEqual(limits, [0.25])
        guard case .value(2) = ask([.busy(1), .value(2)]) else { return XCTFail("answered late") }
        XCTAssertEqual(limits, [0.25, 1])
        guard case .busy(nil) = ask([.busy(nil), .busy(nil)]) else { return XCTFail("never answered") }
        // What it did say is kept.
        guard case .busy(3) = ask([.busy(3), .busy(nil)]) else { return XCTFail("said something at first") }
        guard case .busy(4) = ask([.busy(3), .busy(4)]) else { return XCTFail("said more later") }
        guard case .busy([1, 2]) = AccessibilityAnswer.asking(fuller: { $0.count > $1.count ? $0 : $1 }, {
            $0 == 0.25 ? .busy([1, 2]) : .busy([1])
        }) else { return XCTFail("said more at first") }
    }
}

final class MenuBarAppRestartTests: XCTestCase {
    private func app(_ id: String, path: String? = nil) -> RestartableApp {
        RestartableApp(name: id, bundleIdentifier: id,
                       bundleURL: URL(fileURLWithPath: path ?? "/Applications/\(id).app"), processIdentifiers: [1])
    }

    private func item(_ id: String, unreadable: Bool = false) -> MenuBarInventoryItem {
        MenuBarInventoryItem(bundleIdentifier: id, frame: .zero, isUnreadable: unreadable)
    }

    func testPlanKeepsOnlyReadableIconOwnersOtherThanTuckawayAndSystemExtras() {
        let running = [app("a"), app("b"), app("c"), app("tuckaway"),
                       app("cc", path: "/System/Library/CoreServices/ControlCenter.app")]
        let items = [item("a"), item("a"), item("b", unreadable: true), item("tuckaway"), item("cc")]

        let plan = MenuBarAppRestartPlan.apps(owning: items, running: running, ownBundleIdentifier: "tuckaway")

        XCTAssertEqual(plan.map(\.bundleIdentifier), ["a"])
    }

    // A fake clock: `after` queues work, and the test fires it by hand.
    private final class Harness {
        var running: Set<String>
        var terminated: [String] = []
        var opened: [String] = []
        var broken: Set<String> = []
        var isSlow = false
        var clock: TimeInterval = 100
        var answers: [(Bool) -> Void] = []
        var delays: [TimeInterval] = []
        var pending: [() -> Void] = []
        init(running: Set<String>) { self.running = running }

        lazy var restarter = MenuBarAppRestarter(
            terminate: { [unowned self] in terminated.append($0.bundleIdentifier) },
            isRunning: { [unowned self] in running.contains($0.bundleIdentifier) },
            open: { [unowned self] app, done in
                opened.append(app.bundleIdentifier)
                if isSlow { answers.append(done) } else { done(!broken.contains(app.bundleIdentifier)) }
            },
            after: { [unowned self] delay, work in
                delays.append(delay)
                pending.append(work)
            },
            now: { [unowned self] in clock })

        func tick() {
            let work = pending
            pending = []
            clock += delays.last ?? 0
            work.forEach { $0() }
        }
    }

    private let ticksToDeadline = Int(MenuBarAppRestarter.deadline / MenuBarAppRestarter.pollInterval)

    func testEachAppReopensOnceItHasQuit() {
        let harness = Harness(running: ["a", "b"])
        var results: [MenuBarAppRestarter.Outcome] = []
        harness.restarter.restart([app("a"), app("b")]) { results.append($0) }

        XCTAssertEqual(harness.terminated, ["a", "b"])
        XCTAssertEqual(harness.opened, [])
        harness.running.remove("a")
        harness.tick()
        XCTAssertEqual(harness.opened, ["a"])
        XCTAssertEqual(results, [])
        harness.running.remove("b")
        harness.tick()
        XCTAssertEqual(harness.opened, ["a", "b"])
        XCTAssertEqual(results, [.init()])
        XCTAssertTrue(harness.pending.isEmpty)
    }

    // It asked to save, and the user took longer than the deadline to answer.
    func testAnAppThatQuitsAfterTheDeadlineIsStillReopened() {
        let harness = Harness(running: ["a"])
        var results: [MenuBarAppRestarter.Outcome] = []
        harness.restarter.restart([app("a")]) { results.append($0) }
        for _ in 0..<ticksToDeadline { harness.tick() }
        XCTAssertEqual(results, [.init(stillOpen: [app("a")])])
        XCTAssertEqual(harness.opened, [])

        harness.running = []
        harness.tick()
        XCTAssertEqual(harness.opened, ["a"])
        XCTAssertEqual(results.count, 1, "said once")
        XCTAssertTrue(harness.pending.isEmpty)
    }

    func testAnAppThatNeverQuitsIsLeftAloneInTheEnd() {
        let harness = Harness(running: ["a"])
        harness.restarter.restart([app("a")]) { _ in }
        var ticks = 0
        while !harness.pending.isEmpty, ticks < 1000 { harness.tick(); ticks += 1 }
        XCTAssertEqual(ticks, ticksToDeadline + 120)
        XCTAssertEqual(harness.delays.reduce(0, +), MenuBarAppRestarter.deadline + MenuBarAppRestarter.lateDeadline, "in real time, too")
        harness.running = []
        harness.restarter.handOver([])
        XCTAssertEqual(harness.opened, [], "the user quit it long after")
    }

    func testAnAppThatWontOpenIsTriedAgainAndThenReported() {
        let harness = Harness(running: ["a", "b"])
        harness.broken = ["a"]
        var results: [MenuBarAppRestarter.Outcome] = []
        harness.restarter.restart([app("a"), app("b")]) { results.append($0) }
        harness.running = []
        harness.tick()
        XCTAssertEqual(results, [], "not while it's still trying")
        harness.tick()
        harness.tick()
        XCTAssertEqual(harness.opened, ["a", "b", "a", "a"])
        XCTAssertEqual(results, [.init(notReopened: [app("a")])])
    }

    func testAnAppThatWontOpenLateIsReportedToo() {
        let harness = Harness(running: ["a"])
        harness.broken = ["a"]
        var results: [MenuBarAppRestarter.Outcome] = []
        harness.restarter.restart([app("a")]) { results.append($0) }
        for _ in 0..<ticksToDeadline { harness.tick() }
        harness.running = []
        while !harness.pending.isEmpty { harness.tick() }
        XCTAssertEqual(results, [.init(stillOpen: [app("a")]), .init(notReopened: [app("a")])])
    }

    // The question was open for a while.
    func testAnAppTheUserQuitMeanwhileStaysClosed() {
        let harness = Harness(running: ["b"])
        harness.restarter.restart([app("a"), app("b")]) { _ in }
        XCTAssertEqual(harness.terminated, ["b"])
        XCTAssertEqual(harness.opened, [])
    }

    // macOS may be slow to say how opening went.
    func testAnAppThatTakesLongToOpenDoesntHoldUpTheReport() {
        let harness = Harness(running: ["a"])
        harness.isSlow = true
        var results: [MenuBarAppRestarter.Outcome] = []
        harness.restarter.restart([app("a")]) { results.append($0) }
        harness.running = []
        for _ in 0..<ticksToDeadline { harness.tick() }
        XCTAssertEqual(results, [.init()])
        XCTAssertTrue(harness.pending.isEmpty)
    }

    func testAnotherRestartTakesOverOnlyItsOwnApps() {
        let harness = Harness(running: ["a", "b", "c"])
        harness.restarter.restart([app("a"), app("b"), app("c")]) { _ in }
        for _ in 0..<ticksToDeadline { harness.tick() }
        harness.running = ["a", "b"]
        harness.restarter.handOver([app("a"), app("c")])
        XCTAssertEqual(harness.opened, ["c"], "it quit before the other one could wait for it")
        XCTAssertTrue(harness.restarter.isWaiting)
        harness.running = []
        harness.tick()
        XCTAssertEqual(harness.opened, ["c", "b"], "the other restart opens a")
        XCTAssertFalse(harness.restarter.isWaiting)
    }

    // They would stay closed.
    func testQuittingWaitsForTheAppsBeingRestarted() {
        var quits = 0
        let quit = { quits += 1 }
        XCTAssertFalse(MenuBarAppRestarter.finishAll(then: quit), "nothing to wait for")
        let harnesses = [Harness(running: ["a"]), Harness(running: ["b", "c"])]
        var reports = 0
        harnesses[0].restarter.restart([app("a")]) { _ in reports += 1 }
        harnesses[1].restarter.restart([app("b"), app("c")]) { _ in reports += 1 }
        XCTAssertTrue(MenuBarAppRestarter.finishAll(then: quit))
        harnesses[0].running = []
        harnesses[0].tick()
        XCTAssertEqual(harnesses[0].opened, ["a"])
        XCTAssertEqual(quits, 0, "the other one isn't done")
        // C asks to save.
        harnesses[1].running = ["c"]
        for _ in 0..<ticksToDeadline {
            XCTAssertEqual(quits, 0)
            harnesses[1].tick()
        }
        XCTAssertEqual(harnesses[1].opened, ["b"])
        XCTAssertEqual(quits, 1, "no longer than the deadline")
        XCTAssertEqual(reports, 0, "no message while quitting")
        XCTAssertFalse(MenuBarAppRestarter.finishAll(then: quit), "it quits now")
    }

    func testQuittingTwiceDoesntWait() {
        let harness = Harness(running: ["a"])
        harness.restarter.restart([app("a")]) { _ in }
        XCTAssertTrue(MenuBarAppRestarter.finishAll(then: {}))
        XCTAssertFalse(MenuBarAppRestarter.finishAll(then: {}))
    }

    // An earlier restart had already reported, and its app only quit later.
    func testAnEarlierRestartSaysNothingWhileQuitting() {
        let earlier = Harness(running: ["a"]), later = Harness(running: ["b"])
        earlier.broken = ["a"]
        var results: [MenuBarAppRestarter.Outcome] = []
        earlier.restarter.restart([app("a")]) { results.append($0) }
        for _ in 0..<ticksToDeadline { earlier.tick() }
        XCTAssertEqual(results.count, 1)
        later.restarter.restart([app("b")]) { _ in }
        XCTAssertTrue(MenuBarAppRestarter.finishAll(then: {}))
        earlier.running = []
        while !earlier.pending.isEmpty { earlier.tick() }
        XCTAssertEqual(earlier.opened, ["a", "a", "a"])
        XCTAssertEqual(results.count, 1)
    }

    func testQuittingDuringALogoutDoesntWait() {
        let harness = Harness(running: ["a"])
        harness.restarter.restart([app("a")]) { _ in }
        harness.restarter.stopWaiting()
        XCTAssertFalse(MenuBarAppRestarter.finishAll(then: {}))
    }

    // Also with an app that still hasn't quit, which was reported.
    func testQuittingAfterARestartDoesntWait() {
        let harness = Harness(running: ["a"])
        harness.restarter.restart([app("a")]) { _ in }
        for _ in 0..<ticksToDeadline { harness.tick() }
        XCTAssertTrue(harness.restarter.isWaiting)
        XCTAssertFalse(MenuBarAppRestarter.finishAll(then: {}))
    }

    func testNothingReopensDuringALogout() {
        let harness = Harness(running: ["a"])
        harness.restarter.restart([app("a")]) { _ in }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willPowerOffNotification, object: nil)
        harness.running = []
        harness.tick()
        XCTAssertEqual(harness.opened, [])
        XCTAssertTrue(harness.pending.isEmpty)
    }

    // Timers stand still while the Mac sleeps; the two minutes don't.
    func testAnAppQuitAfterTheMacSleptStaysClosed() {
        let harness = Harness(running: ["a"])
        harness.restarter.restart([app("a")]) { _ in }
        for _ in 0..<ticksToDeadline { harness.tick() }
        harness.clock += 8 * 3600
        harness.tick()
        XCTAssertFalse(harness.restarter.isWaiting)
        XCTAssertTrue(harness.pending.isEmpty)
    }

    // The report promises two minutes, however late it comes.
    func testTheTwoMinutesStartWithTheReport() {
        let harness = Harness(running: ["a"])
        var results: [MenuBarAppRestarter.Outcome] = []
        harness.restarter.restart([app("a")]) { results.append($0) }
        harness.clock += 8 * 3600
        harness.tick()
        XCTAssertEqual(results, [.init(stillOpen: [app("a")])])
        harness.tick()
        harness.running = []
        harness.tick()
        XCTAssertEqual(harness.opened, ["a"])
    }

    // Its answer comes during the logout: no alert about it either.
    func testAnOpenThatFailsDuringALogoutIsNotReported() {
        for isLate in [false, true] {
            let harness = Harness(running: ["a"])
            harness.isSlow = true
            var results: [MenuBarAppRestarter.Outcome] = []
            harness.restarter.restart([app("a")]) { results.append($0) }
            harness.running = []
            for _ in 0..<(isLate ? ticksToDeadline : 1) { harness.tick() }
            harness.restarter.stopWaiting()
            harness.answers.forEach { $0(false) }
            while !harness.pending.isEmpty { harness.tick() }
            XCTAssertEqual(harness.opened, ["a"])
            XCTAssertEqual(results, [.init()], "late: \(isLate)")
        }
    }

    func testALastTryThatFailsDuringALogoutIsNotReported() {
        let harness = Harness(running: ["a"])
        harness.isSlow = true
        var results: [MenuBarAppRestarter.Outcome] = []
        harness.restarter.restart([app("a")]) { results.append($0) }
        for _ in 0..<ticksToDeadline { harness.tick() }
        harness.running = []
        for tries in 1...MenuBarAppRestarter.openAttempts {
            harness.tick()
            XCTAssertEqual(harness.opened.count, tries)
            if tries == MenuBarAppRestarter.openAttempts { harness.restarter.stopWaiting() }
            harness.answers.removeLast()(false)
        }
        XCTAssertEqual(results, [.init(stillOpen: [app("a")])], "nothing after the first report")
    }

    func testAFailedOpenIsNotTriedAgainDuringALogout() {
        let harness = Harness(running: ["a"])
        harness.broken = ["a"]
        var reports = 0
        harness.restarter.restart([app("a")]) { _ in reports += 1 }
        harness.running = []
        harness.tick()
        harness.restarter.stopWaiting()
        while !harness.pending.isEmpty { harness.tick() }
        XCTAssertEqual(harness.opened, ["a"])
        XCTAssertEqual(reports, 1, "Settings' button waits for it")
    }
}

final class ActivityRevealTests: XCTestCase {
    private let quiet = ActivitySignature(width: 24, text: "")
    private let busy = ActivitySignature(width: 40, text: "3 new")

    func testFirstReadOnlySetsTheBaseline() {
        var tracker = ActivityTracker()
        XCTAssertEqual(tracker.changes(in: ["com.a": [quiet]]), [])
        XCTAssertEqual(tracker.changes(in: ["com.a": [busy], "com.b": [quiet]]), ["com.a"])
        XCTAssertEqual(tracker.changes(in: ["com.a": [busy], "com.b": [quiet]]), [])
    }

    func testAnAppThatLeftTheWatchListStartsOver() {
        var tracker = ActivityTracker()
        _ = tracker.changes(in: ["com.a": [quiet]])
        _ = tracker.changes(in: [:])
        XCTAssertEqual(tracker.changes(in: ["com.a": [busy]]), [])
    }

    func testAChangedIconShowsForAWhileThenHides() {
        var reads: [[String: [ActivitySignature]]] = [["com.a": [quiet]], ["com.a": [busy]], [:], [:]]
        var clock = Date(timeIntervalSinceReferenceDate: 0)
        var watched: [Set<String>] = []
        let monitor = ActivityRevealMonitor(read: { bundles, completion in
            watched.append(bundles)
            completion(reads.removeFirst())
        }, now: { clock })
        var revealed: [Set<String>] = []
        let record: (Set<String>) -> Void = { revealed.append($0) }

        monitor.tick(watching: ["com.a", "com.apple.MenuBarAgent"], reveal: record)
        XCTAssertEqual(watched, [["com.a"]])
        XCTAssertEqual(revealed, [])
        monitor.tick(watching: ["com.a"], reveal: record)
        XCTAssertEqual(revealed, [["com.a"]])
        clock += ActivityRevealMonitor.revealDuration - 1
        monitor.tick(watching: [], reveal: record)
        XCTAssertEqual(revealed, [["com.a"]])
        clock += 1
        monitor.tick(watching: [], reveal: record)
        XCTAssertEqual(revealed, [["com.a"], []])
    }

    func testExpandingEndsRevealsAndForgetsTheBaseline() {
        var reads: [[String: [ActivitySignature]]] = [["com.a": [quiet]], ["com.a": [busy]], ["com.a": [quiet]]]
        let monitor = ActivityRevealMonitor(read: { _, completion in completion(reads.removeFirst()) }, now: Date.init)
        var revealed: [Set<String>] = []
        monitor.tick(watching: ["com.a"]) { revealed.append($0) }
        monitor.tick(watching: ["com.a"]) { revealed.append($0) }
        monitor.tick(watching: nil) { revealed.append($0) }
        XCTAssertEqual(revealed, [["com.a"], []])
        // After collapsing again, the first read is a baseline, not a change.
        monitor.tick(watching: ["com.a"]) { revealed.append($0) }
        XCTAssertEqual(revealed, [["com.a"], []])
    }

    // A busy app that misses one read is not an app whose icon went and came back.
    func testAnAppThatDoesNotAnswerIsNotAChange() {
        var tracker = ActivityTracker()
        _ = tracker.changes(in: ActivityRevealMonitor.merged([("com.a", [quiet])]))
        XCTAssertEqual(tracker.changes(in: ActivityRevealMonitor.merged([("com.a", nil)])), [])
        XCTAssertEqual(tracker.changes(in: ActivityRevealMonitor.merged([("com.a", [quiet])])), [])
        // An icon that really goes away still counts.
        _ = tracker.changes(in: ActivityRevealMonitor.merged([("com.a", [quiet]), ("com.b", [quiet])]))
        XCTAssertEqual(tracker.changes(in: ActivityRevealMonitor.merged([("com.a", []), ("com.b", [quiet])])), ["com.a"])
    }

    // On a full-screen Space no app reports an icon.
    func testAFullScreenAppIsNotEveryIconChanging() {
        var tracker = ActivityTracker()
        func read(_ reads: [(bundle: String, signatures: [ActivitySignature]?)], showing: Bool) -> [String: [ActivitySignature]] {
            ActivityRevealMonitor.signatures(read: { reads }, isMenuBarShowing: { showing })
        }
        let shown = read([("com.a", [quiet]), ("com.b", [busy])], showing: true)
        _ = tracker.changes(in: shown)
        XCTAssertEqual(tracker.changes(in: read([("com.a", []), ("com.b", [])], showing: false)), [])
        XCTAssertEqual(tracker.changes(in: shown), [])
    }

    func testTheOnlyWatchedIconGoingAndComingBackIsAChange() {
        var tracker = ActivityTracker()
        func read(_ icons: [ActivitySignature]) -> [String: [ActivitySignature]] {
            ActivityRevealMonitor.signatures(read: { [("com.a", icons)] }, isMenuBarShowing: { true })
        }
        _ = tracker.changes(in: read([quiet]))
        XCTAssertEqual(tracker.changes(in: read([])), ["com.a"])
        XCTAssertEqual(tracker.changes(in: read([quiet])), ["com.a"])
    }

    // Read behind the full-screen app, with the menu bar back a moment later.
    func testLeavingAFullScreenAppMidReadIsNotAChange() {
        var reads: [[(bundle: String, signatures: [ActivitySignature]?)]] = [[("com.a", [])], [("com.a", [quiet])]]
        XCTAssertEqual(ActivityRevealMonitor.signatures(read: { reads.removeFirst() }, isMenuBarShowing: { true }), ["com.a": [quiet]])
    }

    func testMovingWithoutDraggingLandsBesideTheBoundary() {
        XCTAssertEqual(MenuBarItemMovePlan.row(movingFrom: .visible, to: .hidden, count: 3, isLTR: true), 3)
        XCTAssertEqual(MenuBarItemMovePlan.row(movingFrom: .hidden, to: .alwaysHidden, count: 2, isLTR: true), 2)
        XCTAssertEqual(MenuBarItemMovePlan.row(movingFrom: .hidden, to: .visible, count: 3, isLTR: true), 0)
        XCTAssertEqual(MenuBarItemMovePlan.row(movingFrom: .alwaysHidden, to: .hidden, count: 3, isLTR: true), 0)
        // Right to left, Visible is on the left and its boundary at the end.
        XCTAssertEqual(MenuBarItemMovePlan.row(movingFrom: .hidden, to: .visible, count: 3, isLTR: false), 3)
        XCTAssertEqual(MenuBarItemMovePlan.row(movingFrom: .visible, to: .hidden, count: 3, isLTR: false), 0)
    }

    func testAnAppWithSeveralProcessesNeedsAnAnswerFromEach() {
        XCTAssertEqual(ActivityRevealMonitor.merged([("com.a", [quiet]), ("com.b", [quiet]), ("com.a", [busy])]),
                       ["com.a": [quiet, busy], "com.b": [quiet]])
        XCTAssertEqual(ActivityRevealMonitor.merged([("com.a", [quiet]), ("com.a", nil), ("com.b", [quiet])]),
                       ["com.b": [quiet]])
    }

    func testAReadStillRunningIsNotStartedAgain() {
        var pending: (([String: [ActivitySignature]]) -> Void)?
        var reads = 0
        let monitor = ActivityRevealMonitor(read: { _, completion in
            reads += 1
            pending = completion
        }, now: Date.init)
        monitor.tick(watching: ["com.a"]) { _ in }
        monitor.tick(watching: ["com.a"]) { _ in }
        XCTAssertEqual(reads, 1)
        pending?([:])
        monitor.tick(watching: ["com.a"]) { _ in }
        XCTAssertEqual(reads, 2)
    }

    // The bar opened meanwhile, so what it saw is no baseline for the next time.
    func testAReadThatOutlivesTheWatchingIsDropped() {
        var pending: [([String: [ActivitySignature]]) -> Void] = []
        var revealed: [Set<String>] = []
        let monitor = ActivityRevealMonitor(read: { _, completion in pending.append(completion) }, now: Date.init)
        monitor.tick(watching: ["com.a"]) { revealed.append($0) }
        monitor.tick(watching: nil) { revealed.append($0) }
        pending[0](["com.a": [quiet]])
        monitor.tick(watching: ["com.a"]) { revealed.append($0) }
        XCTAssertEqual(pending.count, 2)
        pending[1](["com.a": [busy]])
        XCTAssertEqual(revealed, [])
    }

    func testActivitySignatureHandlesInvalidAXValuesNumbersAndFieldSeparators() throws {
        var cgSize = CGSize(width: 24.6, height: 22)
        let sizeValue = try XCTUnwrap(AXValueCreate(.cgSize, &cgSize))
        var point = CGPoint(x: 99, y: 12)
        let pointValue = try XCTUnwrap(AXValueCreate(.cgPoint, &point))
        var axError = AXError.noValue
        let errorValue = try XCTUnwrap(AXValueCreate(.axError, &axError))

        XCTAssertEqual(ActivityRevealMonitor.signature(size: sizeValue, texts: [nil, nil, nil, nil]),
                       ActivitySignature(width: 25, text: "\u{1F}\u{1F}\u{1F}"))
        XCTAssertEqual(ActivityRevealMonitor.signature(size: nil, texts: []).width, 0)
        XCTAssertEqual(ActivityRevealMonitor.signature(size: "42" as CFString, texts: []).width, 0)
        XCTAssertEqual(ActivityRevealMonitor.signature(size: NSNumber(value: 42), texts: []).width, 0)
        XCTAssertEqual(ActivityRevealMonitor.signature(size: pointValue, texts: []).width, 0)
        XCTAssertEqual(ActivityRevealMonitor.signature(size: errorValue, texts: []).width, 0)

        let withNumber = ActivityRevealMonitor.signature(
            size: sizeValue,
            texts: ["Mail" as CFString, nil, NSNumber(value: 3), "Unread" as CFString]
        )
        XCTAssertEqual(withNumber, ActivitySignature(width: 25, text: "Mail\u{1F}\u{1F}3\u{1F}Unread"))
        XCTAssertNotEqual(
            ActivityRevealMonitor.signature(size: sizeValue, texts: [NSNumber(value: 3)]),
            ActivityRevealMonitor.signature(size: sizeValue, texts: [NSNumber(value: 4)])
        )

        // Field boundaries stay distinct so text shifting between attributes still registers as a change.
        XCTAssertNotEqual(
            ActivityRevealMonitor.signature(size: sizeValue, texts: ["ab" as CFString, "c" as CFString, nil, nil]),
            ActivityRevealMonitor.signature(size: sizeValue, texts: ["a" as CFString, "bc" as CFString, nil, nil])
        )
        XCTAssertNotEqual(
            ActivityRevealMonitor.signature(size: sizeValue, texts: ["a" as CFString, nil, "b" as CFString, nil]),
            ActivityRevealMonitor.signature(size: sizeValue, texts: ["a" as CFString, "b" as CFString, nil, nil])
        )
    }
}

final class MenuBarSpacersTests: XCTestCase {
    func testOnlyHiddenSideSpacersShrinkWhileCollapsed() {
        let frames: [CGFloat] = [100, 300, 500]
        XCTAssertEqual(MenuBarSpacers.lengths(spacerMinX: frames, arrowMinX: 400, isLTR: true,
                                              collapsed: true, width: .medium), [0, 0, 16])
        XCTAssertEqual(MenuBarSpacers.lengths(spacerMinX: frames, arrowMinX: 400, isLTR: true,
                                              collapsed: false, width: .wide), [32, 32, 32])
    }

    func testRightToLeftHidesTheOtherSide() {
        XCTAssertEqual(MenuBarSpacers.lengths(spacerMinX: [100, 500], arrowMinX: 400, isLTR: false,
                                              collapsed: true, width: .narrow), [8, 0])
    }

    func testSpacersAtArrowEdgeExpandedRTLNegativeCoordinatesAndEmptyInput() {
        // Exact tie at arrowMinX is not strictly on the hidden side in either direction.
        XCTAssertEqual(MenuBarSpacers.lengths(spacerMinX: [400], arrowMinX: 400, isLTR: true,
                                              collapsed: true, width: .medium), [16])
        XCTAssertEqual(MenuBarSpacers.lengths(spacerMinX: [400], arrowMinX: 400, isLTR: false,
                                              collapsed: true, width: .medium), [16])
        // Expanded RTL keeps every spacer at full width.
        XCTAssertEqual(MenuBarSpacers.lengths(spacerMinX: [100, 400, 500], arrowMinX: 400, isLTR: false,
                                              collapsed: false, width: .wide), [32, 32, 32])
        // Secondary display positioned to the left of the primary display (negative X coordinates).
        XCTAssertEqual(MenuBarSpacers.lengths(spacerMinX: [-800, -500, -200], arrowMinX: -500, isLTR: true,
                                              collapsed: true, width: .medium), [0, 16, 16])
        XCTAssertEqual(MenuBarSpacers.lengths(spacerMinX: [-800, -500, -200], arrowMinX: -500, isLTR: false,
                                              collapsed: true, width: .narrow), [8, 8, 0])
        // Empty input stays empty.
        XCTAssertEqual(MenuBarSpacers.lengths(spacerMinX: [], arrowMinX: 400, isLTR: true,
                                              collapsed: true, width: .narrow), [])
        XCTAssertEqual(MenuBarSpacers.lengths(spacerMinX: [], arrowMinX: 400, isLTR: false,
                                              collapsed: false, width: .wide), [])

        XCTAssertEqual(MenuBarSpacers.Width.allCases.map(\.rawValue), [8, 16, 32])
        XCTAssertEqual((0..<MenuBarSpacers.maxCount).map(MenuBarSpacers.autosaveName), [
            "tuckaway_spacer_0",
            "tuckaway_spacer_1",
            "tuckaway_spacer_2",
            "tuckaway_spacer_3",
            "tuckaway_spacer_4",
        ])
    }

    func testSpacersProjectAcrossDisplaysAndKeepUnplacedSpacersExpanded() {
        let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let rightExternal = CGRect(x: 1512, y: 0, width: 2560, height: 1440)
        let leftExternal = CGRect(x: -1440, y: 0, width: 1440, height: 900)
        let arrow = CGRect(x: 1100, y: 958, width: 20, height: 24) // midX = 1110 -> 402pt from laptop right edge

        let frames: [(frame: CGRect, screenFrame: CGRect?)] = [
            // Hidden side on right external: midX = 3508 -> 564pt from right edge > 402pt -> collapses to 0.
            (CGRect(x: 3500, y: 1416, width: 16, height: 24), rightExternal),
            // Visible side on left external: midX = -192 -> 192pt from right edge < 402pt -> stays 16.
            (CGRect(x: -200, y: 876, width: 16, height: 24), leftExternal),
            // Exact arrow-edge midX tie on right external: midX = 3670 -> 402pt from right edge -> stays 16.
            (CGRect(x: 3662, y: 1416, width: 16, height: 24), rightExternal),
            // Brand-new unplaced spacer with .zero origin -> stays 16 instead of shrinking to 0.
            (CGRect(x: 0, y: 0, width: 16, height: 24), laptop),
            // Already-collapsed width-0 spacer flush against arrow.minX in LTR -> stays 0 on re-fit.
            (CGRect(x: 1100, y: 958, width: 0, height: 24), laptop),
            // Already-collapsed width-0 spacer on another display's hidden side -> stays 0 on re-fit.
            (CGRect(x: 3500, y: 1416, width: 0, height: 24), rightExternal),
        ]
        XCTAssertEqual(
            MenuBarSpacers.lengths(spacerFrames: frames, arrowFrame: arrow, arrowScreenFrame: laptop,
                                   isLTR: true, collapsed: true, width: .medium),
            [0, 16, 16, 16, 0, 0]
        )

        // Unplaced arrow keeps every spacer at full width.
        XCTAssertEqual(
            MenuBarSpacers.lengths(spacerFrames: frames, arrowFrame: .zero, arrowScreenFrame: laptop,
                                   isLTR: true, collapsed: true, width: .narrow),
            [8, 8, 8, 8, 8, 8]
        )

        // RTL across displays: arrow midX = 310 (310pt from laptop left edge).
        let rtlArrow = CGRect(x: 300, y: 958, width: 20, height: 24)
        let rtlFrames: [(frame: CGRect, screenFrame: CGRect?)] = [
            (CGRect(x: 1912, y: 1416, width: 16, height: 24), rightExternal), // 408pt from left -> hidden
            (CGRect(x: 1712, y: 1416, width: 16, height: 24), rightExternal), // 208pt from left -> visible
            (CGRect(x: 1814, y: 1416, width: 16, height: 24), rightExternal), // 310pt midX tie -> visible
            // Already-collapsed width-0 spacer flush against rtlArrow.maxX -> stays 0 on re-fit.
            (CGRect(x: 320, y: 958, width: 0, height: 24), laptop),
        ]
        XCTAssertEqual(
            MenuBarSpacers.lengths(spacerFrames: rtlFrames, arrowFrame: rtlArrow, arrowScreenFrame: laptop,
                                   isLTR: false, collapsed: true, width: .medium),
            [0, 16, 16, 0]
        )
    }
}

final class AppUpdateRevealTests: XCTestCase {
    func testOnlyAChangedVersionCountsAsAnUpdate() {
        var versions = AppVersions()
        XCTAssertFalse(versions.launched("com.a", version: "1.0 (1)"))
        XCTAssertFalse(versions.launched("com.a", version: "1.0 (1)"))
        XCTAssertTrue(versions.launched("com.a", version: "1.1 (2)"))
        XCTAssertEqual(versions.known, ["com.a": "1.1 (2)"])
    }

    func testVersionReadsShortAndBuild() {
        XCTAssertEqual(AppVersions.version(of: ["CFBundleShortVersionString": "2.3", "CFBundleVersion": "77"]), "2.3 (77)")
        XCTAssertEqual(AppVersions.version(of: ["CFBundleVersion": "77"]), " (77)")
        XCTAssertNil(AppVersions.version(of: [:]))
        XCTAssertNil(AppVersions.version(of: nil))
    }

    func testAppVersionsHandlesPartialNonStringAndDowngradeVersions() {
        XCTAssertEqual(AppVersions.version(of: ["CFBundleShortVersionString": "2.3"]), "2.3 ()")
        XCTAssertEqual(AppVersions.version(of: ["CFBundleShortVersionString": 2.3, "CFBundleVersion": "77"]), " (77)")
        XCTAssertEqual(AppVersions.version(of: ["CFBundleShortVersionString": "2.3", "CFBundleVersion": 77]), "2.3 ()")
        XCTAssertNil(AppVersions.version(of: ["CFBundleShortVersionString": 1, "CFBundleVersion": 2]))
        XCTAssertEqual(AppVersions.version(of: ["CFBundleShortVersionString": "", "CFBundleVersion": ""]), " ()")

        var versions = AppVersions()
        XCTAssertFalse(versions.launched("com.a", version: "2.0 (20)"))
        XCTAssertTrue(versions.launched("com.a", version: "1.9 (19)"), "a downgrade is still a version change")
        XCTAssertEqual(versions.known["com.a"], "1.9 (19)")
        XCTAssertFalse(versions.launched("com.a", version: "1.9 (19)"))
        XCTAssertFalse(versions.launched("com.b", version: "1.0 (1)"))
        XCTAssertEqual(versions.known, ["com.a": "1.9 (19)", "com.b": "1.0 (1)"])
    }

    func testAnUpdatedAppShowsForLongerAndNothingIsReadWithoutTheActivityOption() {
        var clock = Date(timeIntervalSinceReferenceDate: 0)
        var reads = 0
        let monitor = ActivityRevealMonitor(read: { _, completion in reads += 1; completion([:]) }, now: { clock })
        XCTAssertNil(monitor.barDidHide())
        monitor.updated(["com.a"])
        XCTAssertEqual(monitor.barDidHide(), ["com.a"])
        var revealed: [Set<String>] = []
        clock += ActivityRevealMonitor.updateRevealDuration - 1
        monitor.tick(watching: []) { revealed.append($0) }
        XCTAssertEqual(revealed, [])
        clock += 1
        monitor.tick(watching: []) { revealed.append($0) }
        XCTAssertEqual(revealed, [[]])
        XCTAssertEqual(reads, 0)
        XCTAssertNil(monitor.barDidHide())
    }

    // Another app opening opens the bar for a moment too.
    func testAnInterruptedRevealOfAnUpdatedAppGoesOnForTheRestOfItsTime() {
        var clock = Date(timeIntervalSinceReferenceDate: 0)
        let monitor = ActivityRevealMonitor(read: { _, completion in completion([:]) }, now: { clock })
        monitor.updated(["com.a"])
        clock += 100
        XCTAssertEqual(monitor.barDidHide(), ["com.a"], "its time starts when it shows")
        clock += 5
        monitor.tick(watching: nil) { _ in }
        XCTAssertFalse(monitor.isRevealing)
        XCTAssertEqual(monitor.barDidHide(), ["com.a"])
        clock += ActivityRevealMonitor.updateRevealDuration - 5
        var revealed: [Set<String>] = []
        monitor.tick(watching: []) { revealed.append($0) }
        XCTAssertEqual(revealed, [[]])

        monitor.updated(["com.a"])
        monitor.forgetUpdated()
        XCTAssertNil(monitor.barDidHide())
    }

    func testUpdatedAppDeadlinesPruneOnExpiryHandleEmptyInputAndExtendOnSecondUpdate() {
        var clock = Date(timeIntervalSinceReferenceDate: 0)
        let monitor = ActivityRevealMonitor(read: { _, completion in completion([:]) }, now: { clock })

        monitor.updated([])
        XCTAssertNil(monitor.barDidHide())

        // An expired updated app is pruned while a newly updated one starts fresh.
        monitor.updated(["com.a"])
        XCTAssertEqual(monitor.barDidHide(), ["com.a"])
        clock += 10
        monitor.tick(watching: nil) { _ in }
        monitor.updated(["com.b"])
        clock += ActivityRevealMonitor.updateRevealDuration - 5
        XCTAssertEqual(monitor.barDidHide(), ["com.b"])

        // A second update refreshes the deadline past the original expiry.
        clock += 20
        monitor.updated(["com.b"])
        clock += 5
        XCTAssertEqual(monitor.barDidHide(), ["com.b"])
        var revealed: [Set<String>] = []
        clock += 10 // past original deadline (updateRevealDuration + 5 + 30), still inside extended window
        monitor.tick(watching: []) { revealed.append($0) }
        XCTAssertEqual(revealed, [])
        XCTAssertTrue(monitor.isRevealing)

        clock += ActivityRevealMonitor.updateRevealDuration - 10
        monitor.tick(watching: []) { revealed.append($0) }
        XCTAssertEqual(revealed, [[]])
        XCTAssertFalse(monitor.isRevealing)
        XCTAssertNil(monitor.barDidHide())
    }
}

final class HiddenIconCountTests: XCTestCase {
    func testTheCountShowsOnlyWhileCollapsedWithIconsHidden() {
        XCTAssertEqual(HiddenIconCount.title(count: 5, collapsed: true, enabled: true), "5")
        XCTAssertEqual(HiddenIconCount.title(count: 0, collapsed: true, enabled: true), "")
        XCTAssertEqual(HiddenIconCount.title(count: 5, collapsed: false, enabled: true), "")
        XCTAssertEqual(HiddenIconCount.title(count: 5, collapsed: true, enabled: false), "")
    }

    func testNegativeAndSingleHiddenIconCounts() {
        XCTAssertEqual(HiddenIconCount.title(count: -1, collapsed: true, enabled: true), "")
        XCTAssertEqual(HiddenIconCount.title(count: -1, collapsed: false, enabled: true), "")
        XCTAssertEqual(HiddenIconCount.title(count: 1, collapsed: true, enabled: true), "1")
        XCTAssertEqual(HiddenIconCount.title(count: 1, collapsed: false, enabled: true), "")
        XCTAssertEqual(HiddenIconCount.title(count: 1, collapsed: true, enabled: false), "")
    }
}
