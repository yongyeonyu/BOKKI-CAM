import CameraUI
import XCTest

final class FloatingWidgetSnapTests: XCTestCase {
    private let canvas = CGRect(x: 0, y: 0, width: 600, height: 1200)

    /// WGSNAP1031: a centre within the threshold of a column line is pulled onto it.
    func testWGSNAP1031CentrePullsOntoNearbyColumn() {
        let frame = CGRect(x: 246, y: 403, width: 100, height: 100)  // midX 296 → column 300
        let snapped = FloatingWidgetSnap.snapped(frame, in: canvas)
        XCTAssertEqual(snapped.midX, 300, accuracy: 0.001)
        XCTAssertEqual(snapped.minY, 400, accuracy: 0.001)  // row 400 (1200 / 12 * 4)
    }

    /// WGSNAP1031: the magnet is weak; far from every line the frame follows the finger unchanged.
    func testWGSNAP1031FarFromLinesStaysPut() {
        let frame = CGRect(x: 130, y: 530, width: 30, height: 20)
        XCTAssertEqual(FloatingWidgetSnap.snapped(frame, in: canvas), frame)
    }

    /// WGSNAP1031: an edge snaps onto the screen-edge margin.
    func testWGSNAP1031EdgePullsOntoMargin() {
        let frame = CGRect(x: 517, y: 530, width: 66, height: 20)  // maxX 583 → 588 margin
        XCTAssertEqual(FloatingWidgetSnap.snapped(frame, in: canvas).maxX, 588, accuracy: 0.001)
    }

    func testWGSNAP1031SnappedTranslationMovesByTheSnapDelta() {
        let frame = CGRect(x: 0, y: 530, width: 30, height: 20)
        let translation = FloatingWidgetSnap.snappedTranslation(CGSize(width: 96, height: 0), frame: frame, in: canvas)
        XCTAssertEqual(translation.width, 100, accuracy: 0.001)  // minX 96 → column 100
        XCTAssertEqual(translation.height, 0, accuracy: 0.001)
    }
}
