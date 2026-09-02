import Testing
import CameraContracts
@testable import CameraOverlayCore

@Test func overlayRectClampsToNormalizedBounds() {
    let rect = NormalizedRect(x: 0.8, y: 0.9, width: 0.8, height: 0.8)
    #expect(rect.x + rect.width == 1)
    #expect(rect.y + rect.height == 1)
}

@Test func vectorProjectorUsesPaneBoundsRotationAndMirroring() {
    let document = OverlayVectorDocument(paths: [
        .init(
            points: [.init(x: 0.2, y: 0.3), .init(x: 0.8, y: 0.7)],
            kind: .line
        )
    ])
    let projected = OverlayVectorProjector().project(
        document,
        in: OverlayProjectionRect(x: 10, y: 20, width: 200, height: 100),
        rotation: .degrees90,
        mirrored: true
    )

    #expect(projected.count == 1)
    #expect(projected[0].kind == .line)
    #expect(projected[0].points[0] == OverlayProjectedPoint(x: 70, y: 40))
    #expect(projected[0].points[1] == OverlayProjectedPoint(x: 150, y: 100))
}

@Test func vectorProjectorSkipsEmptyPathsAndKeepsBezierControls() {
    let document = OverlayVectorDocument(paths: [
        .init(points: [.init(x: 0, y: 0)], kind: .freehand),
        .init(
            points: [
                .init(x: 0, y: 0),
                .init(x: 0.25, y: 0.5),
                .init(x: 0.75, y: 0.5),
                .init(x: 1, y: 1)
            ],
            kind: .cubicBezier
        )
    ])
    let projected = OverlayVectorProjector().project(
        document,
        in: OverlayProjectionRect(x: 0, y: 0, width: 300, height: 600)
    )

    #expect(projected.count == 1)
    #expect(projected[0].points.count == 4)
    #expect(projected[0].points.last == OverlayProjectedPoint(x: 300, y: 600))
}

@Test func vectorHitTesterSelectsTheLastDrawnOverlappingPath() {
    let document = OverlayVectorDocument(paths: [
        .init(
            points: [.init(x: 0.1, y: 0.5), .init(x: 0.9, y: 0.5)],
            kind: .line
        ),
        .init(
            points: [.init(x: 0.1, y: 0.5), .init(x: 0.9, y: 0.5)],
            kind: .freehand
        )
    ])

    let selected = OverlayVectorHitTester().topmostPathIndex(
        in: document,
        at: OverlayProjectedPoint(x: 150, y: 300),
        projectionRect: OverlayProjectionRect(x: 0, y: 0, width: 300, height: 600),
        tolerance: 12
    )

    #expect(selected == 1)
}

@Test func vectorHitTesterSamplesCubicBezierAndRejectsDistantPoint() {
    let document = OverlayVectorDocument(paths: [
        .init(
            points: [
                .init(x: 0.1, y: 0.8),
                .init(x: 0.25, y: 0.1),
                .init(x: 0.75, y: 0.1),
                .init(x: 0.9, y: 0.8)
            ],
            kind: .cubicBezier
        )
    ])
    let tester = OverlayVectorHitTester()
    let rect = OverlayProjectionRect(x: 0, y: 0, width: 400, height: 400)

    #expect(tester.topmostPathIndex(
        in: document,
        at: OverlayProjectedPoint(x: 200, y: 110),
        projectionRect: rect,
        tolerance: 18
    ) == 0)
    #expect(tester.topmostPathIndex(
        in: document,
        at: OverlayProjectedPoint(x: 200, y: 390),
        projectionRect: rect,
        tolerance: 18
    ) == nil)
}
