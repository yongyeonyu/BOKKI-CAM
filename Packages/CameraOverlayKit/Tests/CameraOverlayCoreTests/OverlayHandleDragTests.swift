import CameraContracts
@testable import CameraOverlayCore
import XCTest

final class OverlayHandleDragTests: XCTestCase {
    /// 25 points along the bottom edge; six handles every 5th point (0, 5, 10, 15, 20) plus the end.
    private let line = (0..<25).map { OverlayNormalizedPoint(x: Double($0) / 24, y: 0.5) }

    func testOVLDRG1029DraggedHandleCarriesTheSpansToItsNeighbours() {
        let handles = OverlayHandleDrag.handleIndices(pointCount: 25, kind: .freehand)
        XCTAssertEqual(handles, [0, 5, 10, 15, 20, 24])
        let moved = OverlayHandleDrag.points(line, movingHandleAt: 10, to: OverlayNormalizedPoint(x: 10.0 / 24, y: 0.8),
                                             kind: .freehand, closed: false)
        XCTAssertEqual(moved[10].y, 0.8)
        // Neighbouring handles do not move; the points between them rise with a smooth falloff.
        XCTAssertEqual(moved[5].y, 0.5); XCTAssertEqual(moved[15].y, 0.5)
        XCTAssertGreaterThan(moved[9].y, moved[8].y); XCTAssertGreaterThan(moved[6].y, 0.5)
        XCTAssertEqual(moved[9].y, moved[11].y, accuracy: 1e-9)
        // Nothing beyond the neighbouring handles changes.
        for index in [0, 3, 4, 16, 20, 24] { XCTAssertEqual(moved[index], line[index]) }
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
        XCTAssertEqual(moved[5], ring[5]); XCTAssertEqual(moved[20], ring[20])
    }

    /// A stroke closed by the editor keeps distinct ends: dragging the first handle must not
    /// teleport the last point, and the wrapped neighbour is the last handle itself.
    func testOVLDRG1029ClosedStrokeWithDistinctEndsKeepsItsLastPoint() {
        let moved = OverlayHandleDrag.points(line, movingHandleAt: 0, to: OverlayNormalizedPoint(x: 0, y: 0.8),
                                             kind: .freehand, closed: true)
        XCTAssertEqual(moved[0].y, 0.8)
        XCTAssertEqual(moved[24], line[24], "the last handle is the wrapped neighbour and stays put")
        XCTAssertEqual(moved[5], line[5])
        XCTAssertGreaterThan(moved[1].y, 0.5)
        XCTAssertEqual(moved[23], line[23], "the ends are adjacent, so no point lies in the wrapped span")
    }

    func testOVLSTR1029StraightenedStrokeKeepsSixHandles() {
        let straight = OverlayHandleDrag.straightened(line, kind: .freehand)
        XCTAssertEqual(straight, [0, 5, 10, 15, 20, 24].map { line[$0] })
        XCTAssertEqual(OverlayHandleDrag.handleIndices(pointCount: straight.count, kind: .freehand), Array(0..<6),
                       "every remaining point is a handle, so a drag moves just that vertex")
        let sparse = Array(line.prefix(5))
        XCTAssertEqual(OverlayHandleDrag.straightened(sparse, kind: .freehand), sparse)
        // OVLADD1029B: a straightened path that gains points keeps every point as a handle.
        XCTAssertEqual(OverlayHandleDrag.handleIndices(pointCount: 7, kind: .freehand), Array(0..<7))
        XCTAssertEqual(OverlayHandleDrag.handleIndices(pointCount: 24, kind: .freehand), Array(0..<24))
        XCTAssertEqual(OverlayHandleDrag.straightened(line, kind: .smoothClosed), line)
    }
}
