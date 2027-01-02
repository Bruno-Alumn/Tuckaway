//
//  MenuBarPositionPlanTests.swift
//  TuckawayUnitTests
//

import XCTest

final class MenuBarPositionPlanTests: XCTestCase {
    // Measured on macOS 27.2: larger weights sit further left.
    private let table: [String: Double] = [
        "module:Clock": 0,
        "module:BentoBox-0": 110,
        "status:com.apple.TextInputMenuAgent::Item-0": 168,
        "status:Tuckaway::hiddenbar_expandcollapse": 212,
        "status:Thockbox::Item-0": 232,
        "status:Dropbox::Item-0": 300,
        "status:Dropbox::Item-1": 290
    ]

    private func order(_ table: [String: Double]) -> [String] {
        table.sorted { $0.value > $1.value }.map(\.key)
    }

    private func applying(_ weights: [String: Double]?) -> [String] {
        order(table.merging(weights ?? [:]) { _, new in new })
    }

    func testKeysMatchBundleIdentifierOrExecutableName() {
        XCTAssertEqual(MenuBarPositionPlan.keys(in: table, forAppsNamed: ["com.getdropbox.dropbox", "Dropbox"]),
                       ["status:Dropbox::Item-0", "status:Dropbox::Item-1"])
        XCTAssertEqual(MenuBarPositionPlan.keys(in: table, forAppsNamed: ["com.apple.TextInputMenuAgent"]),
                       ["status:com.apple.TextInputMenuAgent::Item-0"])
        // A prefix of another app's name isn't a match.
        XCTAssertEqual(MenuBarPositionPlan.keys(in: table, forAppsNamed: ["Drop"]), [])
    }

    func testMovingRightOfTheArrowLandsBetweenItsNeighbours() {
        let weights = MenuBarPositionPlan.weights(moving: ["status:Thockbox::Item-0"], .after,
                                                  of: ["status:Tuckaway::hiddenbar_expandcollapse"], in: table)
        XCTAssertEqual(applying(weights), [
            "status:Dropbox::Item-0", "status:Dropbox::Item-1", "status:Tuckaway::hiddenbar_expandcollapse",
            "status:Thockbox::Item-0", "status:com.apple.TextInputMenuAgent::Item-0", "module:BentoBox-0", "module:Clock"
        ])
    }

    func testAnAppsIconsMoveTogetherInTheirOrder() {
        let weights = MenuBarPositionPlan.weights(moving: ["status:Dropbox::Item-1", "status:Dropbox::Item-0"], .before,
                                                  of: ["status:com.apple.TextInputMenuAgent::Item-0"], in: table)
        XCTAssertEqual(applying(weights), [
            "status:Thockbox::Item-0", "status:Tuckaway::hiddenbar_expandcollapse",
            "status:Dropbox::Item-0", "status:Dropbox::Item-1",
            "status:com.apple.TextInputMenuAgent::Item-0", "module:BentoBox-0", "module:Clock"
        ])
    }

    func testMovingPastTheLeftmostItem() {
        let weights = MenuBarPositionPlan.weights(moving: ["status:Thockbox::Item-0"], .before,
                                                  of: ["status:Dropbox::Item-0", "status:Dropbox::Item-1"], in: table)
        XCTAssertEqual(applying(weights).first, "status:Thockbox::Item-0")
    }

    func testNoRoomRenumbersEverythingInOrder() {
        let crowded: [String: Double] = ["a": 10, "b": 10.2, "c": 10.4, "m": 50]
        let weights = MenuBarPositionPlan.weights(moving: ["m"], .after, of: ["b"], in: crowded)
        XCTAssertEqual(order(crowded.merging(weights ?? [:]) { _, new in new }), ["c", "b", "m", "a"])
    }

    // No drag passes the arrow, so beside macOS's own icons, which have no key to go
    // by, every move into Visible failed.
    func testBesideAnIconWithoutAKeyItAtLeastCrossesTheArrow() {
        let arrow = "status:Tuckaway::hiddenbar_expandcollapse"
        let weights = MenuBarPositionPlan.weights(moving: ["status:Dropbox::Item-0"], .before, of: [], orBeside: (.after, [arrow]), in: table)
        XCTAssertLessThan(weights?["status:Dropbox::Item-0"] ?? .infinity, table[arrow]!)
        XCTAssertNil(MenuBarPositionPlan.weights(moving: ["status:Dropbox::Item-0"], .before, of: [], orBeside: nil, in: table))
        // Two icons of a program that are listed apart.
        XCTAssertEqual(MenuBarPositionPlan.weights(moving: ["status:Dropbox::Item-0"], .before, of: ["status:Dropbox::Item-0"],
                                                   orBeside: (.after, [arrow]), in: table), weights)
        // With a key, that place it is.
        XCTAssertEqual(MenuBarPositionPlan.weights(moving: ["status:Dropbox::Item-0"], .before, of: ["status:Thockbox::Item-0"],
                                                   orBeside: (.after, [arrow]), in: table),
                       MenuBarPositionPlan.weights(moving: ["status:Dropbox::Item-0"], .before, of: ["status:Thockbox::Item-0"], in: table))
    }

    func testAnAnchorWithoutAWeightGivesNothing() {
        XCTAssertNil(MenuBarPositionPlan.weights(moving: ["status:Thockbox::Item-0"], .after, of: ["status:Gone::Item-0"], in: table))
    }

    func testMovingAfterRightmostKeyPlacesItAtTheEnd() {
        let weights = MenuBarPositionPlan.weights(moving: ["status:Thockbox::Item-0"], .after,
                                                  of: ["module:Clock"], in: table)
        XCTAssertEqual(weights, ["status:Thockbox::Item-0": -MenuBarPositionPlan.spacing])
        XCTAssertEqual(applying(weights).last, "status:Thockbox::Item-0")
    }

    func testCrowdedMultiIconRenumberingPreservesMovingOrderAndAnchorIntegrity() {
        let crowded: [String: Double] = ["r": 10.0, "a2": 10.1, "a1": 10.2, "l": 10.3, "m2": 50.0, "m1": 60.0]

        let before = MenuBarPositionPlan.weights(moving: ["m2", "m1"], .before, of: ["a1", "a2"], in: crowded)
        XCTAssertEqual(order(crowded.merging(before ?? [:]) { _, new in new }),
                       ["l", "m1", "m2", "a1", "a2", "r"])

        let after = MenuBarPositionPlan.weights(moving: ["m2", "m1"], .after, of: ["a1", "a2"], in: crowded)
        XCTAssertEqual(order(crowded.merging(after ?? [:]) { _, new in new }),
                       ["l", "a1", "a2", "m1", "m2", "r"])
    }

    func testHalfPointStepUpdatesSingleKeyWhileSmallerStepRenumbersBySpacing() {
        // Gap of 1.0 gives step == 0.5 -> only the moving key is updated.
        let tight: [String: Double] = ["a": 10.0, "b": 11.0, "m": 50.0]
        XCTAssertEqual(MenuBarPositionPlan.weights(moving: ["m"], .after, of: ["b"], in: tight),
                       ["m": 10.5])

        // Gap of 0.9 gives step == 0.45 < 0.5 -> full renumber at multiples of 16.0.
        let tooTight: [String: Double] = ["a": 10.0, "b": 10.9, "m": 50.0]
        XCTAssertEqual(MenuBarPositionPlan.weights(moving: ["m"], .after, of: ["b"], in: tooTight),
                       ["a": 0.0, "m": 16.0, "b": 32.0])
    }

    func testEqualWeightTieBreakingEmptyMovingAndPartialOverlapFallback() {
        // Tied weights break deterministically by key ascending when renumbering right-to-left.
        let tied: [String: Double] = ["b": 10.0, "a": 10.0, "c": 10.2, "m": 50.0]
        XCTAssertEqual(MenuBarPositionPlan.weights(moving: ["m"], .after, of: ["c"], in: tied),
                       ["a": 0.0, "b": 16.0, "m": 32.0, "c": 48.0])

        // Empty moving array yields nil across both overloads.
        XCTAssertNil(MenuBarPositionPlan.weights(moving: [], .after, of: ["status:Thockbox::Item-0"], in: table))
        XCTAssertNil(MenuBarPositionPlan.weights(moving: [], .before, of: ["status:Thockbox::Item-0"],
                                                 orBeside: (.after, ["module:Clock"]), in: table))

        // Partial overlap between moving and anchor falls back to `orBeside` edge.
        let arrow = "status:Tuckaway::hiddenbar_expandcollapse"
        let moving = ["status:Dropbox::Item-0", "status:Dropbox::Item-1"]
        let overlappingAnchor = ["status:Dropbox::Item-1", "status:Thockbox::Item-0"]
        XCTAssertEqual(MenuBarPositionPlan.weights(moving: moving, .before, of: overlappingAnchor,
                                                   orBeside: (.after, [arrow]), in: table),
                       MenuBarPositionPlan.weights(moving: moving, .after, of: [arrow], in: table))
        XCTAssertNil(MenuBarPositionPlan.weights(moving: moving, .before, of: overlappingAnchor,
                                                 orBeside: nil, in: table))
    }
}
