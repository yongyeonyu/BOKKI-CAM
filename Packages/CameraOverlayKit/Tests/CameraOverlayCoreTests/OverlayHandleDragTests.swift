import CameraContracts
@testable import CameraOverlayCore
import XCTest

final class OverlayHandleDragTests: XCTestCase {
    /// 25 points along the bottom edge, handles every 3rd point (0, 3, ..., 24).
    private let line = (0..<25).map { OverlayNormalizedPoint(x: Double($0) / 24, y: 0.5) }

    func testOVLDRG1029DraggedHandleCarriesTheSpansToItsNeighbours() {
        let handles = OverlayHandleDrag.handleIndices(pointCount: 25, kind: .freehand)
        XCTAssertEqual(handles, [0, 3, 6, 9, 12, 15, 18, 21, 24])
        let moved = OverlayHandleDrag.points(line, movingHandleAt: 12, to: OverlayNormalizedPoint(x: 0.5, y: 0.8),
                                             kind: .freehand, closed: false)
        XCTAssertEqual(moved[12].y, 0.8)
        // Neighbouring handles do not move; the points between them rise with a smooth falloff.
        XCTAssertEqual(moved[9].y, 0.5); XCTAssertEqual(moved[15].y, 0.5)
        XCTAssertGreaterThan(moved[11].y, moved[10].y); XCTAssertGreaterThan(moved[10].y, 0.5)
        XCTAssertEqual(moved[11].y, moved[13].y, accuracy: 1e-9)
        XCTAssertEqual(moved[10].y, 0.5 + 0.3 * 0.25, accuracy: 1e-9)
        // Nothing beyond the neighbouring handles changes.
        for index in [0, 5, 8, 16, 20, 24] { XCTAssertEqual(moved[index], line[index]) }
    }

    func testOVLDRG1029SparsePathsAndOtherKindsMoveOnlyThePoint() {
        let square = [OverlayNormalizedPoint(x: 0, y: 0), OverlayNormalizedPoint(x: 1, y: 0),
                      OverlayNormalizedPoint(x: 1, y: 1), OverlayNormalizedPoint(x: 0, y: 1)]
        let moved = OverlayHandleDrag.points(square, movingHandleAt: 1, to: OverlayNormalizedPoint(x: 0.9, y: 0.1),
                                             kind: .freehand, closed: true)
        XCTAssertEqual(moved[1], OverlayNormalizedPoint(x: 0.9, y: 0.1))
        XCTAssertEqual(moved[0], square[0]); XCTAssertEqual(moved[2], square[2])
    }

    func testOVLDRG1029ClosedPathWrapsAroundTheSeam() {
        let ring = (0..<25).map { step -> OverlayNormalizedPoint in
            let angle = Double(step) / 24 * 2 * .pi
            return OverlayNormalizedPoint(x: 0.5 + 0.3 * cos(angle), y: 0.5 + 0.3 * sin(angle))
        }
        let moved = OverlayHandleDrag.points(ring, movingHandleAt: 0, to: OverlayNormalizedPoint(x: 0.9, y: 0.5),
                                             kind: .freehand, closed: true)
        XCTAssertEqual(moved[0], moved[24], "the seam stays joined")
        XCTAssertGreaterThan(moved[1].x, ring[1].x)
        XCTAssertGreaterThan(moved[23].x, ring[23].x, "the span before the seam moves too")
        XCTAssertEqual(moved[3], ring[3]); XCTAssertEqual(moved[21], ring[21])
    }

    /// A stroke closed by the editor keeps distinct ends: dragging the first handle must not
    /// teleport the last point, and the wrapped neighbour is the last handle itself.
    func testOVLDRG1029ClosedStrokeWithDistinctEndsKeepsItsLastPoint() {
        let moved = OverlayHandleDrag.points(line, movingHandleAt: 0, to: OverlayNormalizedPoint(x: 0, y: 0.8),
                                             kind: .freehand, closed: true)
        XCTAssertEqual(moved[0].y, 0.8)
        XCTAssertEqual(moved[24], line[24], "the last handle is the wrapped neighbour and stays put")
        XCTAssertEqual(moved[3], line[3])
        XCTAssertGreaterThan(moved[1].y, 0.5)
        XCTAssertEqual(moved[23], line[23], "the ends are adjacent, so no point lies in the wrapped span")
    }

    func testOVLSTR1029StraightenedStrokeKeepsOnlyItsHandles() {
        let straight = OverlayHandleDrag.straightened(line, kind: .freehand)
        XCTAssertEqual(straight, [0, 3, 6, 9, 12, 15, 18, 21, 24].map { line[$0] })
        XCTAssertEqual(OverlayHandleDrag.handleIndices(pointCount: straight.count, kind: .freehand), Array(0..<9),
                       "every remaining point is a handle, so a drag moves just that vertex")
        let sparse = Array(line.prefix(5))
        XCTAssertEqual(OverlayHandleDrag.straightened(sparse, kind: .freehand), sparse)
        XCTAssertEqual(OverlayHandleDrag.straightened(line, kind: .smoothClosed), line)
    }
}
