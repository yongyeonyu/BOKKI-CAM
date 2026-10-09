import CameraPreviewCore
import Testing

struct MultiCamPreviewRotationPolicyTests {
    @Test func autoPreviewStaysInPortraitCanvasWhileCaptureTurns() {
        for capture in [0.0, 90, 180, 270] {
            #expect(MultiCamPreviewRotationPolicy.deviceAngle(
                captureAngle: capture, paneOverride: nil, fixedCanvasAngle: 90) == 90)
        }
    }

    @Test func independentManualPaneSelectionTakesPrecedenceOverCanvas() {
        for capture in [0.0, 90, 180, 270] {
            for manual in [0.0, 90, 180, 270] {
                #expect(MultiCamPreviewRotationPolicy.deviceAngle(
                    captureAngle: capture, paneOverride: manual, fixedCanvasAngle: 90) == manual)
                #expect(MultiCamPreviewRotationPolicy.deviceAngle(
                    captureAngle: capture, paneOverride: nil, fixedCanvasAngle: 90) == 90)
            }
        }
    }

    @Test func unlockedCanvasAndLockedCaptureKeepTheirExistingBasis() {
        for capture in [0.0, 90, 180, 270] {
            #expect(MultiCamPreviewRotationPolicy.deviceAngle(
                captureAngle: capture, paneOverride: nil, fixedCanvasAngle: nil) == capture)
            #expect(MultiCamPreviewRotationPolicy.deviceAngle(
                captureAngle: capture, paneOverride: 90, fixedCanvasAngle: nil) == 90)
        }
    }
}
