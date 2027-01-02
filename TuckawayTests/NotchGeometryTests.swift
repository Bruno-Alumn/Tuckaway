import XCTest
@testable import Tuckaway

/// Contract: NotchGeometry.computeBoundary must tell the notch-overflow
/// feature (#350) where the notch actually is, replacing the reviewer-flagged
/// `screen.frame.width / 8` heuristic that produced the wrong boundary on
/// screens narrower or wider than the size it was tuned against.
/// Serves: NotchOverflowController, which uses the boundary to classify
/// menu-bar extras as hidden-behind-notch vs visible.
/// Behaviors covered (4): no-notch detection, notch detection via
/// safeAreaInsets, boundary sourced from auxiliaryTopRightArea when present,
/// and the fallback boundary when a notch is reported but the aux rect is
/// unavailable (older OS on notch-capable hardware).
/// Mock boundary: none — this is a pure function over caller-supplied screen
/// geometry values, no NSScreen/AppKit call inside the function under test.
final class NotchGeometryTests: XCTestCase {

    // Given a screen reporting no safe-area inset at the top
    // When computing the notch boundary
    // Then hasNotch is false
    func test_screenWithoutSafeAreaInset_reportsNoNotch() {
        let boundary = NotchGeometry.computeBoundary(
            screenFrame: CGRect(x: 0, y: 0, width: 1728, height: 1117),
            safeAreaInsetsTop: 0,
            auxiliaryTopRightAreaWidth: nil
        )

        XCTAssertFalse(boundary.hasNotch, "a zero top safe-area inset means the screen has no notch")
    }

    // Given a screen reporting a positive top safe-area inset
    // When computing the notch boundary
    // Then hasNotch is true
    func test_screenWithSafeAreaInset_reportsNotch() {
        let boundary = NotchGeometry.computeBoundary(
            screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            safeAreaInsetsTop: 32,
            auxiliaryTopRightAreaWidth: 702
        )

        XCTAssertTrue(boundary.hasNotch, "a positive top safe-area inset means the screen has a notch")
    }

    // Given a notch screen with a known area right of the notch
    // When computing the notch boundary
    // Then the threshold is that area's left edge, not a fraction of screen width
    func test_notchScreen_usesAuxiliaryTopRightAreaAsThreshold_notWidthFraction() {
        // Measured on a notched MacBook at 1800x1169: the area is x 1010...1800.
        let measured = NotchGeometry.computeBoundary(
            screenFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
            safeAreaInsetsTop: 38,
            auxiliaryTopRightAreaWidth: 790
        )
        XCTAssertEqual(measured.overflowThresholdX, 1010)
    }

    // Given the notched screen is not the primary one
    // When computing the notch boundary
    // Then the threshold moves with the screen, as the icons' frames do
    func test_notchScreenBesideThePrimaryOne_offsetsTheThreshold() {
        func threshold(screenMinX: CGFloat) -> CGFloat {
            NotchGeometry.computeBoundary(
                screenFrame: CGRect(x: screenMinX, y: -200, width: 1800, height: 1169),
                safeAreaInsetsTop: 38,
                auxiliaryTopRightAreaWidth: 790
            ).overflowThresholdX
        }

        XCTAssertEqual(threshold(screenMinX: 2560), 3570)
        XCTAssertEqual(threshold(screenMinX: -1800), -790)
    }

    // Given a notch is reported but no auxiliaryTopRightArea is available
    // When computing the notch boundary
    // Then it falls back to the center of the candidate screen rather than a
    // threshold tuned for one display size.
    func test_notchWithoutAuxiliaryArea_fallsBackToScreenMidpoint() {
        let boundary = NotchGeometry.computeBoundary(
            screenFrame: CGRect(x: 0, y: 0, width: 1728, height: 1117),
            safeAreaInsetsTop: 32,
            auxiliaryTopRightAreaWidth: nil
        )
        let offsetBoundary = NotchGeometry.computeBoundary(
            screenFrame: CGRect(x: 1000, y: 0, width: 1512, height: 982),
            safeAreaInsetsTop: 32,
            auxiliaryTopRightAreaWidth: nil
        )

        XCTAssertEqual(boundary.overflowThresholdX, 864)
        XCTAssertEqual(offsetBoundary.overflowThresholdX, 1756)
    }

    func test_nonNotchedScreenWithAuxiliaryWidth_returnsFallbackThreshold() {
        let boundary = NotchGeometry.computeBoundary(
            screenFrame: CGRect(x: 0, y: 0, width: 1728, height: 1117),
            safeAreaInsetsTop: 0,
            auxiliaryTopRightAreaWidth: 700,
            auxiliaryTopLeftAreaWidth: 700
        )

        XCTAssertEqual(boundary, NotchBoundary(hasNotch: false, overflowThresholdX: NotchGeometry.fallbackThresholdX))
    }

    func test_rtlNotchScreen_usesAuxiliaryTopLeftAreaAndMidpointFallback() {
        let primary = NotchGeometry.computeBoundary(
            screenFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
            safeAreaInsetsTop: 38,
            auxiliaryTopRightAreaWidth: 790,
            auxiliaryTopLeftAreaWidth: 760,
            isLTR: false
        )
        let offset = NotchGeometry.computeBoundary(
            screenFrame: CGRect(x: 2560, y: 0, width: 1800, height: 1169),
            safeAreaInsetsTop: 38,
            auxiliaryTopRightAreaWidth: 790,
            auxiliaryTopLeftAreaWidth: 760,
            isLTR: false
        )
        let fallback = NotchGeometry.computeBoundary(
            screenFrame: CGRect(x: 1000, y: 0, width: 1512, height: 982),
            safeAreaInsetsTop: 32,
            auxiliaryTopRightAreaWidth: 700,
            auxiliaryTopLeftAreaWidth: nil,
            isLTR: false
        )

        XCTAssertTrue(primary.hasNotch)
        XCTAssertEqual(primary.overflowThresholdX, 760)
        XCTAssertEqual(offset.overflowThresholdX, 3320)
        XCTAssertEqual(fallback.overflowThresholdX, 1756)
    }
}
