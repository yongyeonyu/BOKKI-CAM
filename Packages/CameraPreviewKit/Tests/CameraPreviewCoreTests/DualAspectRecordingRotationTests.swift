import CameraContracts
import CoreGraphics
import Foundation
import Testing
@testable import CameraPreviewCore

@Test func dualAspectRecordingTimelineSanitizesAndSortsSamples() {
    let timeline = DualAspectRecordingRotationTimeline(
        startPhysicalOrientation: .portrait,
        samples: [
            DualAspectRecordingOrientationSample(
                timeSeconds: 2,
                physicalOrientation: .landscapeLeft
            ),
            DualAspectRecordingOrientationSample(
                timeSeconds: -1,
                physicalOrientation: .landscapeRight
            ),
            DualAspectRecordingOrientationSample(
                timeSeconds: 1,
                physicalOrientation: .portraitUpsideDown
            )
        ]
    )

    #expect(timeline.samples.map(\.timeSeconds) == [0, 1, 2])
    #expect(timeline.physicalOrientation(at: -1) == .landscapeRight)
    #expect(timeline.physicalOrientation(at: 0.5) == .landscapeRight)
    #expect(timeline.physicalOrientation(at: 1) == .portraitUpsideDown)
    #expect(timeline.physicalOrientation(at: 2) == .landscapeLeft)
    #expect(timeline.physicalOrientation(at: .infinity) == .landscapeRight)
}

@Test func dualAspectRecordingTimelinePreservesCodableShape() throws {
    let timeline = DualAspectRecordingRotationTimeline(
        startPhysicalOrientation: .landscapeRight,
        samples: [
            DualAspectRecordingOrientationSample(
                timeSeconds: 1.25,
                physicalOrientation: .portraitUpsideDown
            )
        ]
    )

    let data = try JSONEncoder().encode(timeline)
    let decoded = try JSONDecoder().decode(
        DualAspectRecordingRotationTimeline.self,
        from: data
    )
    #expect(decoded == timeline)
}

@Test func dualAspectRecordingRotationMatchesPaneAndPhysicalDelta() {
    let timeline = DualAspectRecordingRotationTimeline(
        startPhysicalOrientation: .portrait,
        samples: [
            DualAspectRecordingOrientationSample(
                timeSeconds: 1,
                physicalOrientation: .landscapeRight
            )
        ]
    )

    #expect(
        timeline.rotationDegrees(
            at: 0,
            paneOrientation: .portrait,
            defaultPaneOrientation: .portrait
        ) == 0
    )
    #expect(
        timeline.rotationDegrees(
            at: 1,
            paneOrientation: .portrait,
            defaultPaneOrientation: .portrait
        ) == 90
    )
    #expect(
        DualAspectRecordingRotation.presentationDegrees(
            paneOrientation: .landscapeLeft,
            defaultPaneOrientation: .portrait,
            startPhysicalOrientation: .portrait,
            currentPhysicalOrientation: .portrait
        ) == 90
    )
}

@Test func dualAspectRecordingAspectFitKeepsCanvasAndMirrorsRotation() {
    let canvas = CGSize(width: 1_080, height: 1_920)
    let initial = DualAspectRecordingRotation.aspectFitPlacement(
        sourceSize: canvas,
        canvasSize: canvas,
        rotationDegrees: 0
    )
    let rotated = DualAspectRecordingRotation.aspectFitPlacement(
        sourceSize: canvas,
        canvasSize: canvas,
        rotationDegrees: -90,
        mirrored: true
    )

    #expect(initial == DualAspectRecordingFramePlacement(
        frame: CGRect(origin: .zero, size: canvas),
        rotationDegrees: 0
    ))
    #expect(abs(rotated.frame.width - canvas.width) < 0.001)
    #expect(rotated.frame.height < canvas.height)
    #expect(abs(rotated.frame.midX - canvas.width / 2) < 0.001)
    #expect(abs(rotated.frame.midY - canvas.height / 2) < 0.001)
    #expect(rotated.rotationDegrees == -270)
}

@Test func dualAspectRecordingAspectFitRejectsInvalidSizes() {
    let placement = DualAspectRecordingRotation.aspectFitPlacement(
        sourceSize: .zero,
        canvasSize: CGSize(width: 100, height: 100),
        rotationDegrees: 90
    )

    #expect(placement == DualAspectRecordingFramePlacement(frame: .zero, rotationDegrees: 0))
}
