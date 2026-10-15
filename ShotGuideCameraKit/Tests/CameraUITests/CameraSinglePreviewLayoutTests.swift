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
}
