import Testing
import CameraContracts
@testable import CameraOverlayCore

@Test func overlayRectClampsToNormalizedBounds() {
    let rect = NormalizedRect(x: 0.8, y: 0.9, width: 0.8, height: 0.8)
    #expect(rect.x + rect.width == 1)
    #expect(rect.y + rect.height == 1)
}

@Test func creatorPromptLayoutReservesRequestedProportionalRegion() {
    let available = NormalizedRect(x: 0.1, y: 0.2, width: 0.8, height: 0.6)
    let engine = CreatorPromptLayoutEngine()

    let top = engine.promptRect(for: .top, in: available)
    #expect(top.x == available.x)
    #expect(top.y == available.y)
    #expect(top.width == available.width)
    #expect(top.height == available.height * 0.35)

    let bottom = engine.promptRect(for: .bottom, in: available)
    #expect(bottom.x == available.x)
    #expect(bottom.y == available.y + available.height * 0.65)
    #expect(bottom.width == available.width)
    #expect(bottom.height == available.height * 0.35)

    let side = engine.promptRect(for: .side, in: available)
    #expect(side.x == available.x + available.width * 0.60)
    #expect(side.y == available.y)
    #expect(side.width == available.width * 0.40)
    #expect(side.height == available.height)
}

@Test func creatorPromptLayoutLeavesTheRemainingCameraRegion() {
    let available = NormalizedRect(x: 0.1, y: 0.2, width: 0.8, height: 0.6)
    let engine = CreatorPromptLayoutEngine()

    let top = engine.geometry(for: .top, in: available)
    #expect(top.camera.x == available.x)
    #expect(top.camera.y == available.y + available.height * 0.35)
    #expect(top.camera.width == available.width)
    #expect(top.camera.height == available.height * 0.65)

    let bottom = engine.geometry(for: .bottom, in: available)
    #expect(bottom.camera.x == available.x)
    #expect(bottom.camera.y == available.y)
    #expect(bottom.camera.width == available.width)
    #expect(bottom.camera.height == available.height * 0.65)

    let side = engine.geometry(for: .side, in: available)
    #expect(side.camera.x == available.x)
    #expect(side.camera.y == available.y)
    #expect(side.camera.width == available.width * 0.60)
    #expect(side.camera.height == available.height)
}

// PRMBTM1002: rotate each pane back into viewer space; the prompt must
// occupy the full-width bottom strip without overlapping the camera.
@Test func creatorLandscapePromptStaysBelowCameraForEverySavedLayout() {
    let available = NormalizedRect(x: 0.1, y: 0.2, width: 0.8, height: 0.6)
    let engine = CreatorPromptLayoutEngine()
    for layout in CreatorPromptLayout.allCases {
        for orientation in [CameraPhysicalOrientation.landscapeLeft, .landscapeRight] {
            for angle in [0.0, 90, -90, 180] {
                let result = engine.geometry(for: layout, in: available,
                    physicalOrientation: orientation, contentRotationDegrees: angle)
                func viewerRect(_ rect: NormalizedRect) -> (x: Double, y: Double, w: Double, h: Double) {
                    let x = (rect.x - available.x) / available.width
                    let y = (rect.y - available.y) / available.height
                    let w = rect.width / available.width
                    let h = rect.height / available.height
                    switch angle {
                    case 90: return (y, 1 - x - w, h, w)
                    case -90: return (1 - y - h, x, h, w)
                    case 180: return (1 - x - w, 1 - y - h, w, h)
                    default: return (x, y, w, h)
                    }
                }
                let prompt = viewerRect(result.prompt)
                let camera = viewerRect(result.camera)
                #expect(abs(prompt.x) < 1e-9)
                #expect(abs(prompt.w - 1) < 1e-9)
                #expect(abs(prompt.y + prompt.h - 1) < 1e-9)
                #expect(abs(prompt.h - 0.35) < 1e-9)
                #expect(abs(camera.y) < 1e-9)
                #expect(abs(camera.y + camera.h - prompt.y) < 1e-9)
            }
        }
        for orientation in [CameraPhysicalOrientation.portrait, .portraitUpsideDown] {
            #expect(engine.geometry(for: layout, in: available, physicalOrientation: orientation)
                == engine.geometry(for: layout, in: available))
        }
    }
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

// PRMBEN1002: a five-line reader takes more room, but never overlaps the camera.
@Test func expandedCreatorReaderKeepsCameraSeparateAndBoundsSafe() {
    let available = NormalizedRect(x: 0.1, y: 0.2, width: 0.8, height: 0.6)
    let engine = CreatorPromptLayoutEngine()
    for angle in [0.0, 90, -90, 180] {
        let result = engine.geometry(for: .bottom, in: available,
            physicalOrientation: .landscapeLeft, contentRotationDegrees: angle, promptFraction: 0.55)
        let prompt = result.prompt
        let camera = result.camera
        #expect(abs(prompt.width * prompt.height + camera.width * camera.height
            - available.width * available.height) < 1e-9)
        #expect(prompt.x >= available.x && prompt.y >= available.y)
        #expect(prompt.x + prompt.width <= available.x + available.width + 1e-9)
        #expect(prompt.y + prompt.height <= available.y + available.height + 1e-9)
        #expect(abs(prompt.width * prompt.height / (available.width * available.height) - 0.55) < 1e-9)
    }
    let portrait = engine.geometry(for: .bottom, in: available, promptFraction: 0.55)
    #expect(portrait.prompt.height == available.height * 0.55)
    #expect(abs(portrait.camera.y + portrait.camera.height - portrait.prompt.y) < 1e-9)
}
