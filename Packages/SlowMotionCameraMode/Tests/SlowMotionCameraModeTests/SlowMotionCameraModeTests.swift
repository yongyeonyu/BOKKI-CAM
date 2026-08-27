import CameraContracts
import Testing
@testable import SlowMotionCameraMode
@Test func slowMotionUsesHighFrameRateFormat() throws {
    let format = VideoFormat(id: "1080p240", width: 1920, height: 1080, minimumFrameRate: 120, maximumFrameRate: 240, supportsHDR: false)
    var settings = CaptureSettings.default
    settings.frameRate = 120
    let result = try SlowMotionModePolicy().validated(settings, capability: CaptureCapability(formats: [format], hasBackCamera: true, supportsSlowMotion: true))
    #expect(result.mode == .slowMotion)
}
