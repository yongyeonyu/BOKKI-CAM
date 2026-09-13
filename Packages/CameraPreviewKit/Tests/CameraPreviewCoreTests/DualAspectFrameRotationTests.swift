import CameraContracts
import Testing
@testable import CameraPreviewCore

@Test func dualAspectRecordingMatchesDeliveredPreviewRatherThanCaptureCoordinatorAngle() {
    for position: CameraPosition in [.front, .back] {
        for angle in [0.0, 90, 180, 270] {
            let sensor = SensorUprightSnapshot(position: position, deviceType: "fixture",
                previewAngle: angle, captureAngle: angle + 90, orientationEpoch: 1)
            let source = CameraOrientationResolution(sensor: sensor, canvas: .followDevice, mirror: false)
            for orientation: CameraPhysicalOrientation in [.portrait, .landscapeLeft, .landscapeRight, .portraitUpsideDown] {
                for baseline: CameraPhysicalOrientation in [.portrait, .landscapeRight] {
                    let expected = CameraSourceToDisplayTransform(
                        rotationDegrees: angle + orientation.modeTextRotationAngle - baseline.modeTextRotationAngle,
                        mirrorsHorizontally: false
                    ).rotationDegrees
                    #expect(DualAspectFrameRotation.degrees(source: source, fallback: 90,
                        orientation: orientation, defaultOrientation: baseline) == expected)
                }
            }
        }
    }
}
