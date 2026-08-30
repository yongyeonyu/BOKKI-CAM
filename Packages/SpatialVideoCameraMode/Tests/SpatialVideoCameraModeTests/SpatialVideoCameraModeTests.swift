import CameraContracts
import Testing
@testable import SpatialVideoCameraMode

@Test func spatialVideoForcesRearCamera() throws {
    var settings = CaptureSettings.default
    settings.position = .front
    settings.includeAudio = false
    let capability = CaptureCapability(
        hasBackCamera: true,
        supportsSpatialVideo: true,
        supportsAudio: true
    )
    let result = try SpatialVideoModePolicy().validated(settings, capability: capability)
    #expect(result.mode == .spatialVideo)
    #expect(result.position == .back)
    #expect(result.includeAudio)
}
