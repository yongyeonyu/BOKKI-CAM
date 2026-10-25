import CameraUI
import CoreGraphics
import Foundation
import XCTest

final class CameraSinglePreviewLayoutTests: XCTestCase {
    func testPRVZM1015AFullSensorPreviewMovesOnlyTheOverlapAboveZoomRail() {
        let canvas = CGRect(x: 0, y: 0, width: 375, height: 812)
        let original = CameraSinglePreviewLayout.viewport(in: canvas, aspectRatio: 0.75)
        XCTAssertEqual(original, CGRect(x: 0, y: 156, width: 375, height: 500))
        let moved = CameraSinglePreviewLayout.viewport(in: canvas, aspectRatio: 0.75, controlsTop: 630)
        XCTAssertEqual(moved, CGRect(x: 0, y: 122, width: 375, height: 500))
        XCTAssertEqual(moved.maxY + CameraSinglePreviewLayout.controlClearance, 630)
    }

    func testPRVZM1015ANoShrinkWhenPreviewAlreadyClearsControls() {
        let canvas = CGRect(x: 0, y: 0, width: 440, height: 956)
        let original = CameraSinglePreviewLayout.viewport(in: canvas, aspectRatio: 0.75)
        XCTAssertEqual(CameraSinglePreviewLayout.viewport(in: canvas, aspectRatio: 0.75, controlsTop: 820), original)
    }

    func testPRVZM1015APortraitLandscapeAndSafeOriginKeepAspectAndClearance() {
        for canvas in [CGRect(x: 0, y: 0, width: 375, height: 812),
                       CGRect(x: -20, y: -59, width: 440, height: 956),
                       CGRect(x: -59, y: 0, width: 812, height: 375),
                       CGRect(x: 0, y: -20, width: 956, height: 440)] {
            for ratio: CGFloat in [0.75, 9.0 / 16.0, 1, 4.0 / 3.0, 16.0 / 9.0] {
                let controlsTop = canvas.maxY - 150
                let frame = CameraSinglePreviewLayout.viewport(in: canvas, aspectRatio: ratio, controlsTop: controlsTop)
                XCTAssertTrue(canvas.contains(frame), "\(frame) in \(canvas)")
                XCTAssertLessThanOrEqual(frame.maxY + CameraSinglePreviewLayout.controlClearance, controlsTop + 0.001)
                XCTAssertEqual(frame.width / frame.height, ratio, accuracy: 0.00001)
                XCTAssertEqual(frame.midX, canvas.midX, accuracy: 0.001)
            }
        }
    }

    func testPRVZM1015ATallPreviewRefitsInsteadOfCroppingOrStretching() {
        let frame = CameraSinglePreviewLayout.viewport(in: CGRect(x: 0, y: 0, width: 375, height: 812),
                                                      aspectRatio: 9.0 / 16.0, controlsTop: 500)
        XCTAssertEqual(frame.height, 492)
        XCTAssertEqual(frame.width, 492 * 9 / 16)
        XCTAssertEqual(frame.minY, 0)
    }

    func testPRVZM1015AUnmeasuredAndStaleRailsRetainAValidPreview() {
        let canvas = CGRect(x: 0, y: -59, width: 440, height: 956)
        let original = CameraSinglePreviewLayout.viewport(in: canvas, aspectRatio: 0.75)
        for top: CGFloat? in [nil, .nan, -.infinity, -60, 2_000] {
            XCTAssertEqual(CameraSinglePreviewLayout.viewport(in: canvas, aspectRatio: 0.75, controlsTop: top), original)
        }
        XCTAssertEqual(CameraSinglePreviewLayout.viewport(in: .zero, aspectRatio: 0.75), .zero)
    }

    // MARK: - TOPCLR1025: the preview must sit below the measured top chrome.

    func testTOPCLR1025SixteenByNineKeepsFullWidthAndGrowsBelowTheRail() {
        let canvas = CGRect(x: 0, y: 0, width: 375, height: 812)
        let legacy = CameraSinglePreviewLayout.viewport(in: canvas, aspectRatio: 9.0 / 16.0, controlsTop: 752)
        // Without a top limit the 16:9 frame rides up to the top of the canvas.
        XCTAssertEqual(legacy.height, 666.667, accuracy: 0.01)
        XCTAssertEqual(legacy.minY, 72.667, accuracy: 0.01)

        let frame = CameraSinglePreviewLayout.viewport(in: canvas, aspectRatio: 9.0 / 16.0,
                                                      controlsTop: 752, controlsBottom: 100)
        // Full width is kept; the frame grows downward instead of being narrowed
        // into side bars, so it runs under the floating zoom rail.
        XCTAssertEqual(frame.minY, 108, accuracy: 0.001)
        XCTAssertEqual(frame.width, canvas.width, accuracy: 0.001)
        XCTAssertEqual(frame.height, 666.667, accuracy: 0.01)
        XCTAssertEqual(frame.width / frame.height, 9.0 / 16.0, accuracy: 0.00001)
        XCTAssertGreaterThan(frame.maxY, 752)
        XCTAssertLessThanOrEqual(frame.maxY, canvas.maxY)
        XCTAssertEqual(frame.midX, canvas.midX, accuracy: 0.001)
    }

    func testTOPCLR1025PreviewAlreadyBelowTheTopBarIsNotMoved() {
        let canvas = CGRect(x: 0, y: 0, width: 375, height: 812)
        let legacy = CameraSinglePreviewLayout.viewport(in: canvas, aspectRatio: 0.75, controlsTop: 630)
        let frame = CameraSinglePreviewLayout.viewport(in: canvas, aspectRatio: 0.75,
                                                       controlsTop: 630, controlsBottom: 60)
        XCTAssertEqual(frame, legacy)
    }

    func testTOPCLR1025UnmeasuredTopChromeKeepsTheLegacyViewport() {
        let canvas = CGRect(x: 0, y: 0, width: 375, height: 812)
        let legacy = CameraSinglePreviewLayout.viewport(in: canvas, aspectRatio: 0.75, controlsTop: 630)
        for bottom: CGFloat? in [nil, .nan, -.infinity, -200, 5_000] {
            XCTAssertEqual(
                CameraSinglePreviewLayout.viewport(in: canvas, aspectRatio: 0.75,
                                                   controlsTop: 630, controlsBottom: bottom),
                legacy,
                "controlsBottom=\(String(describing: bottom))"
            )
        }
    }

    func testTOPCLR1025EveryRatioStaysBelowTopChromeAndEitherClearsTheRailOrKeepsFullWidth() {
        for canvas in [CGRect(x: 0, y: 0, width: 375, height: 812),
                       CGRect(x: -20, y: -59, width: 440, height: 956),
                       CGRect(x: -59, y: 0, width: 812, height: 375)] {
            for ratio: CGFloat in [0.75, 9.0 / 16.0, 1, 4.0 / 3.0, 16.0 / 9.0] {
                let controlsBottom = canvas.minY + 52
                let controlsTop = canvas.maxY - 150
                let frame = CameraSinglePreviewLayout.viewport(
                    in: canvas, aspectRatio: ratio,
                    controlsTop: controlsTop, controlsBottom: controlsBottom
                )
                XCTAssertTrue(canvas.contains(frame), "\(frame) in \(canvas)")
                XCTAssertGreaterThanOrEqual(
                    frame.minY,
                    controlsBottom + CameraSinglePreviewLayout.controlClearance - 0.001,
                    "\(frame) rides under the top chrome"
                )
                // The rail is respected unless keeping the full width had to win;
                // a narrowed frame with side bars is never the answer.
                if frame.maxY + CameraSinglePreviewLayout.controlClearance > controlsTop + 0.001 {
                    XCTAssertEqual(frame.width, canvas.width, accuracy: 0.001,
                                   "\(frame) overflows the rail without keeping full width")
                }
                XCTAssertEqual(frame.width / frame.height, ratio, accuracy: 0.00001)
                XCTAssertEqual(frame.midX, canvas.midX, accuracy: 0.001)
            }
        }
    }
}
