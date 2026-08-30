import CameraContracts
import Testing
@testable import VideoCameraMode

@Test func videoPolicyUsesSupportedFormatAndGatesHDR() throws {
    let capability = CaptureCapability(
        formats: [VideoFormat(id: "4k30", width: 3840, height: 2160, minimumFrameRate: 24, maximumFrameRate: 30, supportsHDR: false)],
        hasBackCamera: true,
        supportsAudio: true,
        supportsVideoStabilization: true
    )
    var settings = CaptureSettings.default
    settings.includeAudio = false
    settings.width = 3840
    settings.height = 2160
    settings.hdrEnabled = true
    let result = try VideoModePolicy().validated(settings, capability: capability)
    #expect(result.mode == .video)
    #expect(result.hdrEnabled == false)
    #expect(result.includeAudio)
}
