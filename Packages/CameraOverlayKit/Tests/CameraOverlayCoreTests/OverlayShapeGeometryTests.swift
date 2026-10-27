import CameraContracts
@testable import CameraOverlayCore
import Foundation
import XCTest

final class OverlayShapeGeometryTests: XCTestCase {
    // MARK: - Smooth closed curve

    func testOVLDRAW1027FourAnchorsOnACircleSampleThatCircle() {
        let anchors = [
            OverlayNormalizedPoint(x: 0.5, y: 0.2),
            OverlayNormalizedPoint(x: 0.8, y: 0.5),
            OverlayNormalizedPoint(x: 0.5, y: 0.8),
            OverlayNormalizedPoint(x: 0.2, y: 0.5)
        ]
        let samples = OverlaySmoothCurve.sampled(anchors)
        XCTAssertEqual(samples.count, 64)
        for sample in samples {
            // The cubic circle approximation is within 0.03 % of the radius.
            XCTAssertEqual(hypot(sample.x - 0.5, sample.y - 0.5), 0.3, accuracy: 0.0003)
        }
    }

    func testOVLDRAW1027SampledCurvePassesThroughEveryAnchor() {
        let anchors = [
            OverlayNormalizedPoint(x: 0.4, y: 0.1),
            OverlayNormalizedPoint(x: 0.9, y: 0.4),
            OverlayNormalizedPoint(x: 0.6, y: 0.9),
            OverlayNormalizedPoint(x: 0.2, y: 0.7),
            OverlayNormalizedPoint(x: 0.1, y: 0.3)
        ]
        let samples = OverlaySmoothCurve.sampled(anchors, samplesPerSegment: 10)
        for (index, anchor) in anchors.enumerated() {
            XCTAssertEqual(samples[index * 10], anchor)
        }
    }

    func testOVLDRAW1027ProjectorDrawsASmoothPathAsAClosedOutline() {
        let path = OverlayVectorPath(
            points: [
                OverlayNormalizedPoint(x: 0.5, y: 0),
                OverlayNormalizedPoint(x: 1, y: 0.5),
                OverlayNormalizedPoint(x: 0.5, y: 1),
                OverlayNormalizedPoint(x: 0, y: 0.5)
            ],
            kind: .smoothClosed
        )
        XCTAssertTrue(path.isRenderable)
        let projected = OverlayVectorProjector().project(
            OverlayVectorDocument(paths: [path], version: 3),
            in: OverlayProjectionRect(x: 0, y: 0, width: 200, height: 100)
        )
        let outline = try! XCTUnwrap(projected.first)
        XCTAssertTrue(outline.closed)
        XCTAssertEqual(outline.kind, .freehand)
        XCTAssertEqual(outline.points.count, 64)
        XCTAssertEqual(outline.points[0], OverlayProjectedPoint(x: 100, y: 0))
    }

    func testOVLDRAW1027SmoothPathNeedsThreeAnchors() {
        let two = OverlayVectorPath(
            points: [OverlayNormalizedPoint(x: 0, y: 0), OverlayNormalizedPoint(x: 1, y: 1)],
            kind: .smoothClosed
        )
        XCTAssertFalse(two.isRenderable)
    }

    func testOVLDRAW1027HitTesterFindsTheCurveNotTheAnchorPolygon() {
        let circle = OverlayVectorPath(
            points: [
                OverlayNormalizedPoint(x: 0.5, y: 0),
                OverlayNormalizedPoint(x: 1, y: 0.5),
                OverlayNormalizedPoint(x: 0.5, y: 1),
                OverlayNormalizedPoint(x: 0, y: 0.5)
            ],
            kind: .smoothClosed
        )
        let document = OverlayVectorDocument(paths: [circle], version: 3)
        let rect = OverlayProjectionRect(x: 0, y: 0, width: 200, height: 200)
        // On the circle at 45°, about 29 pt outside the straight diamond edge.
        let onCircle = OverlayProjectedPoint(x: 100 + 100 * cos(.pi / 4), y: 100 - 100 * sin(.pi / 4))
        XCTAssertEqual(OverlayVectorHitTester().topmostPathIndex(in: document, at: onCircle, projectionRect: rect), 0)
    }

    // MARK: - Shape recognition

    private let recognizer = OverlayShapeRecognizer()

    private func points(_ values: [(Double, Double)]) -> [OverlayProjectedPoint] {
        values.map { OverlayProjectedPoint(x: $0.0, y: $0.1) }
    }

    /// Straight segments between corners, sampled every few points like a finger stroke.
    private func polyline(_ corners: [(Double, Double)], wobble: Double = 0) -> [OverlayProjectedPoint] {
        var result: [OverlayProjectedPoint] = []
        for (a, b) in zip(corners, corners.dropFirst()) {
            for step in 0..<20 {
                let t = Double(step) / 20
                let jitter = wobble * sin(Double(result.count) * 1.7)
                result.append(OverlayProjectedPoint(x: a.0 + (b.0 - a.0) * t + jitter,
                                                    y: a.1 + (b.1 - a.1) * t - jitter))
            }
        }
        if let last = corners.last { result.append(OverlayProjectedPoint(x: last.0, y: last.1)) }
        return result
    }

    func testOVLDRAW1027StraightStrokeBecomesALineBetweenItsEnds() {
        let stroke = polyline([(20, 300), (300, 120)], wobble: 2)
        guard case let .line(start, end) = recognizer.recognize(stroke) else {
            return XCTFail("Expected a line")
        }
        XCTAssertEqual(start, stroke.first)
        XCTAssertEqual(end, stroke.last)
    }

    func testOVLDRAW1027RoundStrokeBecomesAFourAnchorEllipse() {
        let stroke = (0...60).map { step -> OverlayProjectedPoint in
            let angle = Double(step) / 60 * 2 * .pi - .pi / 2
            let wobble = 1 + 0.03 * sin(Double(step) * 2.3)
            return OverlayProjectedPoint(x: 200 + 120 * wobble * cos(angle), y: 300 + 80 * wobble * sin(angle))
        }
        guard case let .ellipse(anchors) = recognizer.recognize(stroke) else {
            return XCTFail("Expected an ellipse")
        }
        XCTAssertEqual(anchors.count, 4)
        XCTAssertEqual(anchors[0].y, stroke.map(\.y).min()!, accuracy: 0.001)
        XCTAssertEqual(anchors[1].x, stroke.map(\.x).max()!, accuracy: 0.001)
    }

    func testOVLDRAW1027BoxStrokeBecomesAnAxisAlignedRectangle() {
        // Starts mid-edge, as people often do.
        let stroke = polyline([(150, 100), (250, 102), (252, 260), (98, 258), (100, 99), (148, 101)], wobble: 1.5)
        guard case let .rectangle(corners) = recognizer.recognize(stroke) else {
            return XCTFail("Expected a rectangle")
        }
        XCTAssertEqual(corners.count, 4)
        XCTAssertEqual(corners[0].x, stroke.map(\.x).min()!, accuracy: 0.001)
        XCTAssertEqual(corners[2].y, stroke.map(\.y).max()!, accuracy: 0.001)
    }

    func testOVLDRAW1027ThreeCornerStrokeBecomesATriangle() {
        let stroke = polyline([(200, 80), (320, 300), (80, 300), (198, 84)], wobble: 1.5)
        guard case let .triangle(corners) = recognizer.recognize(stroke) else {
            return XCTFail("Expected a triangle")
        }
        XCTAssertEqual(corners.count, 3)
    }

    func testOVLDRAW1027OpenCurlAndTinyStrokesStayFreehand() {
        // An S curve: neither straight nor closed.
        let curl = (0...60).map { step -> OverlayProjectedPoint in
            let t = Double(step) / 60
            return OverlayProjectedPoint(x: 50 + 250 * t, y: 200 + 90 * sin(t * 2 * .pi))
        }
        XCTAssertNil(recognizer.recognize(curl))
        XCTAssertNil(recognizer.recognize(points([(10, 10), (14, 12)])))
        XCTAssertNil(recognizer.recognize([]))
    }
}
