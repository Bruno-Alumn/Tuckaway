//
//  NewAppAnswerUndoTests.swift
//  TuckawayUnitTests
//

import XCTest

// The undo offered after answering the new-app question: it belongs to one app,
// it ages out, and undoing it gives the opposite answer.
final class NewAppAnswerUndoTests: XCTestCase {
    private let answered = Date(timeIntervalSince1970: 1_000_000)

    private func undo(bundle: String = "com.example.helper", kept: Bool = false) -> NewAppAnswerUndo {
        NewAppAnswerUndo(bundle: bundle, wasKeptVisible: kept, answeredAt: answered)
    }

    func testTheUndoIsOfferedForItsOwnAppRightAfterTheAnswer() {
        let offered = NewAppAnswerUndo.offered(undo(), bundle: "com.example.helper",
                                               now: answered.addingTimeInterval(5))
        XCTAssertNotNil(offered)
    }

    func testItIsNotOfferedForAnotherApp() {
        XCTAssertNil(NewAppAnswerUndo.offered(undo(), bundle: "com.example.other",
                                              now: answered.addingTimeInterval(5)))
    }

    // Five minutes is long enough to notice a mistake, short enough not to look
    // like a setting that stays.
    func testItAgesOut() {
        XCTAssertNotNil(NewAppAnswerUndo.offered(undo(), bundle: "com.example.helper",
                                                 now: answered.addingTimeInterval(NewAppAnswerUndo.lifetime - 1)))
        XCTAssertNil(NewAppAnswerUndo.offered(undo(), bundle: "com.example.helper",
                                              now: answered.addingTimeInterval(NewAppAnswerUndo.lifetime)))
        XCTAssertTrue(undo().isExpired(now: answered.addingTimeInterval(3600)))
    }

    func testNothingAnsweredOffersNothing() {
        XCTAssertNil(NewAppAnswerUndo.offered(nil, bundle: "com.example.helper", now: answered))
    }

    // Undoing Hide keeps the app visible again; undoing Keep Visible hides it.
    func testUndoingGivesTheOppositeAnswer() {
        XCTAssertTrue(undo(kept: false).undoesToKeepVisible)
        XCTAssertFalse(undo(kept: true).undoesToKeepVisible)
    }

    func testOfferedPreservesProfileAndSurvivesBackwardClockJump() {
        let withProfile = NewAppAnswerUndo(bundle: "com.example.helper", wasKeptVisible: true,
                                           answeredAt: answered, profile: "Work")
        let offered = NewAppAnswerUndo.offered(withProfile, bundle: "com.example.helper",
                                               now: answered.addingTimeInterval(5))
        XCTAssertEqual(offered, withProfile)
        XCTAssertEqual(offered?.profile, "Work")

        let earlier = answered.addingTimeInterval(-60)
        XCTAssertFalse(withProfile.isExpired(now: earlier))
        XCTAssertEqual(NewAppAnswerUndo.offered(withProfile, bundle: "com.example.helper", now: earlier),
                       withProfile)
    }

}

final class NewAppQuestionQueueTests: XCTestCase {
    private func queue(_ bundles: String...) -> NewAppQuestionQueue {
        var queue = NewAppQuestionQueue()
        queue.add(bundles)
        return queue
    }

    // The engine reports undecided apps after every read.
    func testAnAppIsAskedAboutOnceInOrder() {
        var queue = queue("a", "b")
        queue.add(["b", "a", "c", "c"])
        XCTAssertEqual(queue.bundles, ["a", "b", "c"])
        XCTAssertEqual(queue.next, "a")
    }

    func testAnAppQuittingTakesItsQuestionAlong() {
        var queue = queue("a", "b", "c")
        XCTAssertEqual(queue.dropQuit { $0 == "b" }, ["a", "c"])
        XCTAssertEqual(queue.next, "b")
        XCTAssertEqual(queue.dropQuit { _ in true }, [])
        XCTAssertEqual(queue.dropQuit { _ in false }, ["b"])
        XCTAssertNil(queue.next)
    }

    func testAnAppThatComesBackIsAskedAboutAgain() {
        var queue = queue("a")
        _ = queue.dropQuit { _ in false }
        queue.add(["a"])
        XCTAssertEqual(queue.next, "a")
    }

    func testAnAnswerMovesToTheNextApp() {
        var queue = queue("a", "b")
        queue.remove("a")
        XCTAssertEqual(queue.next, "b")
    }

    func testRemovingMidQueueOrMissingBundlePreservesHeadOrder() {
        var queue = queue("a", "b", "c")
        queue.remove("b")
        XCTAssertEqual(queue.bundles, ["a", "c"])
        XCTAssertEqual(queue.next, "a")

        queue.remove("missing")
        XCTAssertEqual(queue.bundles, ["a", "c"])
        XCTAssertEqual(queue.next, "a")
    }

    func testAddingEmptyAndDroppingFromEmptyQueueAreNoOps() {
        var empty = NewAppQuestionQueue()
        empty.add([])
        XCTAssertEqual(empty.bundles, [])
        XCTAssertNil(empty.next)
        XCTAssertEqual(empty.dropQuit { _ in false }, [])
        XCTAssertEqual(empty.bundles, [])

        var filled = queue("a", "b")
        filled.add([])
        XCTAssertEqual(filled.bundles, ["a", "b"])
        XCTAssertEqual(filled.next, "a")
    }
}
