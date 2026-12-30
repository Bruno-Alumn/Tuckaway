//
//  SingleInstanceTests.swift
//  TuckawayUnitTests
//

import XCTest

final class SingleInstanceLockTests: XCTestCase {
    private var folder: URL!
    private var file: URL { folder.appendingPathComponent("nested/instance.lock") }

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SingleInstanceLockTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    // flock belongs to the open file, so two locks in one process compete the
    // way two processes do.
    func testOnlyOneHolderAtATime() {
        let first = SingleInstanceLock(url: file)
        let second = SingleInstanceLock(url: file)
        XCTAssertEqual(first.acquire(), .acquired)
        XCTAssertEqual(first.acquire(), .acquired)
        XCTAssertEqual(second.acquire(), .heldElsewhere)

        first.release()
        XCTAssertEqual(second.acquire(), .acquired)
        XCTAssertEqual(first.acquire(), .heldElsewhere)
    }

    func testExactlyOneOfManyRacingCopiesGetsIt() {
        let locks = (0..<32).map { _ in SingleInstanceLock(url: file) }
        var outcomes = [SingleInstanceLock.Outcome](repeating: .unavailable, count: locks.count)
        let guardLock = NSLock()
        DispatchQueue.concurrentPerform(iterations: locks.count) { index in
            let outcome = locks[index].acquire()
            guardLock.lock()
            outcomes[index] = outcome
            guardLock.unlock()
        }
        XCTAssertEqual(outcomes.filter { $0 == .acquired }.count, 1)
        XCTAssertEqual(outcomes.filter { $0 == .heldElsewhere }.count, locks.count - 1)
    }

    // The update relaunch shell outlives Tuckaway; it mustn't keep the lock.
    func testAChildProcessDoesNotKeepTheLock() throws {
        let holder = SingleInstanceLock(url: file)
        XCTAssertEqual(holder.acquire(), .acquired)
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["30"]
        try child.run()
        defer { child.terminate() }

        holder.release()
        XCTAssertEqual(SingleInstanceLock(url: file).acquire(), .acquired)
    }

    func testAPathThatCannotBeCreatedIsUnavailable() {
        XCTAssertEqual(SingleInstanceLock(url: URL(fileURLWithPath: "/dev/null/instance.lock")).acquire(), .unavailable)
    }
}

final class SingleInstanceTests: XCTestCase {
    private var paused: TimeInterval = 0

    private func mayStay(lock: @escaping (TimeInterval) -> SingleInstanceLock.Outcome,
                         otherCopy: @escaping (TimeInterval) -> Bool) -> Bool {
        paused = 0
        return SingleInstance.mayStay(acquire: { lock(self.paused) },
                                      isAnotherCopyRunning: { otherCopy(self.paused) },
                                      pause: { self.paused += $0 })
    }

    func testTheOnlyCopyStaysWithoutWaiting() {
        XCTAssertTrue(mayStay(lock: { _ in .acquired }, otherCopy: { _ in false }))
        XCTAssertEqual(paused, 0)
    }

    func testACopyThatCannotGetTheLockQuits() {
        XCTAssertFalse(mayStay(lock: { _ in .heldElsewhere }, otherCopy: { _ in true }))
    }

    // Quit and reopened at once: the old copy lets go while the new one waits.
    func testACopyLaunchedWhileTheOldOneQuitsStays() {
        XCTAssertTrue(mayStay(lock: { $0 < 0.5 ? .heldElsewhere : .acquired }, otherCopy: { $0 < 0.5 }))
    }

    // Two started together: the holder sees the other until it gives up on the
    // lock, and must not quit as well.
    func testTheHolderOutwaitsACopyThatIsGivingUp() {
        XCTAssertTrue(mayStay(lock: { _ in .acquired }, otherCopy: { $0 < SingleInstance.lockWait + 1 }))
        XCTAssertGreaterThanOrEqual(SingleInstance.otherCopiesWait, SingleInstance.lockWait + 2)
    }

    // A version from before the lock keeps running without holding it.
    func testAnOlderVersionThatStaysWins() {
        XCTAssertFalse(mayStay(lock: { _ in .acquired }, otherCopy: { _ in true }))
    }

    func testWithoutALockTheListDecides() {
        XCTAssertTrue(mayStay(lock: { _ in .unavailable }, otherCopy: { _ in false }))
        XCTAssertFalse(mayStay(lock: { _ in .unavailable }, otherCopy: { _ in true }))
        XCTAssertTrue(mayStay(lock: { _ in .unavailable }, otherCopy: { $0 < 0.5 }), "the copy that opened this one is quitting")
    }
}
