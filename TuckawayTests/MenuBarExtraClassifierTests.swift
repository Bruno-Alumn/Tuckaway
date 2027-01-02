import XCTest
@testable import Tuckaway

private func makeExtra(appName: String, x: CGFloat, y: CGFloat = 0, width: CGFloat = 22, height: CGFloat = 22, title: String? = nil) -> MenuBarExtraInfo {
    MenuBarExtraInfo(
        element: AXUIElementCreateApplication(0),
        appName: appName,
        appIcon: nil,
        title: title,
        pid: 0,
        position: CGPoint(x: x, y: y),
        size: CGSize(width: width, height: height)
    )
}

/// Contract: MenuBarExtraClassifier.classify sorts already-fetched menu-bar
/// extras into hidden-behind-notch vs visible buckets against a boundary,
/// independent of how those extras were fetched (the live AXUIElement
/// enumeration is a separate, non-unit-testable concern).
/// Serves: NotchOverflowController's overflow menu, which needs a correctly
/// ordered, correctly bucketed list to render.
/// Behaviors covered (4): left-of-boundary classifies hidden, at/right-of
/// boundary classifies visible, zero-size extras are excluded from both
/// buckets, and each bucket is ordered closest-to-boundary first.
/// Mock boundary: none — pure function over an array of value-type structs.
final class MenuBarExtraClassifierTests: XCTestCase {

    // Given an extra positioned left of the boundary
    // When classifying
    // Then it lands in the hidden bucket
    func test_extraLeftOfBoundary_isClassifiedHidden() {
        let extra = makeExtra(appName: "LeftApp", x: 100)

        let result = MenuBarExtraClassifier.classify([extra], boundary: 500)

        XCTAssertEqual(result.hidden.map(\.appName), ["LeftApp"], "an extra left of the boundary must be hidden")
        XCTAssertTrue(result.visible.isEmpty, "an extra left of the boundary must not also appear as visible")
    }

    // Given an extra positioned at or right of the boundary
    // When classifying
    // Then it lands in the visible bucket
    func test_extraAtOrRightOfBoundary_isClassifiedVisible() {
        let atBoundary = makeExtra(appName: "AtBoundary", x: 500)
        let rightOfBoundary = makeExtra(appName: "RightApp", x: 900)

        let result = MenuBarExtraClassifier.classify([atBoundary, rightOfBoundary], boundary: 500)

        XCTAssertEqual(Set(result.visible.map(\.appName)), ["AtBoundary", "RightApp"],
                       "extras at or right of the boundary must be visible")
        XCTAssertTrue(result.hidden.isEmpty)
    }

    // Given an extra with zero width or height (a non-rendering placeholder item)
    // When classifying
    // Then it is excluded from both buckets
    func test_zeroSizeExtra_isExcludedFromBothBuckets() {
        let zeroWidth = makeExtra(appName: "ZeroWidth", x: 100, width: 0)
        let zeroHeight = makeExtra(appName: "ZeroHeight", x: 900, height: 0)

        let result = MenuBarExtraClassifier.classify([zeroWidth, zeroHeight], boundary: 500)

        XCTAssertTrue(result.hidden.isEmpty, "a zero-width extra is not a real rendered icon")
        XCTAssertTrue(result.visible.isEmpty, "a zero-height extra is not a real rendered icon")
    }

    // Given multiple extras in each bucket
    // When classifying
    // Then each bucket is ordered closest-to-boundary first (descending X)
    func test_multipleExtrasPerBucket_areOrderedClosestToBoundaryFirst() {
        let far = makeExtra(appName: "Far", x: 50)
        let near = makeExtra(appName: "Near", x: 450)

        let result = MenuBarExtraClassifier.classify([far, near], boundary: 500)

        XCTAssertEqual(result.hidden.map(\.appName), ["Near", "Far"],
                       "hidden extras must be ordered with the one closest to the notch boundary first")
    }

    func test_frame_requiresMatchingAXValueTypes() {
        var point = CGPoint(x: 10, y: 20)
        var size = CGSize(width: 30, height: 22)
        var rect = CGRect(x: 0, y: 0, width: 100, height: 100)
        let pointValue = AXValueCreate(.cgPoint, &point)!
        let sizeValue = AXValueCreate(.cgSize, &size)!
        let rectValue = AXValueCreate(.cgRect, &rect)!

        XCTAssertEqual(NotchOverflowController.frame(position: pointValue, size: sizeValue),
                       CGRect(x: 10, y: 20, width: 30, height: 22))
        XCTAssertNil(NotchOverflowController.frame(position: rectValue, size: sizeValue))
        XCTAssertNil(NotchOverflowController.frame(position: pointValue, size: rectValue))
    }

    // An external display arranged left of the notched one has smaller x than
    // the notch boundary; its icons must not be listed as behind the notch.
    func testIconsOnAnotherDisplayAreLeftOut() {
        let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let external = makeExtra(appName: "External", x: -400, y: 5)
        let behindNotch = makeExtra(appName: "Behind", x: 700, y: 5)
        let visible = makeExtra(appName: "Visible", x: 1300, y: 5)
        let (hidden, shown) = MenuBarExtraClassifier.classify([external, behindNotch, visible], boundary: 800, screen: laptop)
        XCTAssertEqual(hidden.map(\.appName), ["Behind"])
        XCTAssertEqual(shown.map(\.appName), ["Visible"])
    }

    func testVisibleOrderingVerticalExclusionEdgeToleranceAndNegativeSizes() {
        let visibleOrdered = MenuBarExtraClassifier.classify([
            makeExtra(appName: "At500", x: 500),
            makeExtra(appName: "Mid700", x: 700),
            makeExtra(appName: "Right900", x: 900),
        ], boundary: 500)
        XCTAssertEqual(visibleOrdered.visible.map(\.appName), ["Right900", "Mid700", "At500"])

        let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let above = makeExtra(appName: "Above", x: 700, y: -100)
        let insideTolerance = makeExtra(appName: "EdgeIn", x: -11.5, y: 0, width: 22, height: 22) // midX = -0.5
        let outsideTolerance = makeExtra(appName: "EdgeOut", x: -13, y: 0, width: 22, height: 22) // midX = -2
        let negativeWidth = makeExtra(appName: "NegW", x: 900, width: -10)
        let negativeHeight = makeExtra(appName: "NegH", x: 900, height: -10)

        let result = MenuBarExtraClassifier.classify(
            [above, insideTolerance, outsideTolerance, negativeWidth, negativeHeight],
            boundary: 800,
            screen: laptop
        )
        XCTAssertEqual(result.hidden.map(\.appName), ["EdgeIn"])
        XCTAssertTrue(result.visible.isEmpty)
    }

    func testRTLClassificationAndClosestToNotchOrdering() {
        let farVisible = makeExtra(appName: "FarVisible", x: 100, width: 22)
        let nearVisible = makeExtra(appName: "NearVisible", x: 738, width: 22) // maxX == 760
        let nearHidden = makeExtra(appName: "NearHidden", x: 750, width: 22) // maxX == 772 > 760
        let farHidden = makeExtra(appName: "FarHidden", x: 1100, width: 22)

        let result = MenuBarExtraClassifier.classify(
            [farHidden, farVisible, nearHidden, nearVisible],
            boundary: 760,
            isLTR: false
        )
        XCTAssertEqual(result.visible.map(\.appName), ["FarVisible", "NearVisible"])
        XCTAssertEqual(result.hidden.map(\.appName), ["NearHidden", "FarHidden"])
    }
}
