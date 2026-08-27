import CameraContracts
import Testing
@testable import SpatialVideoCameraMode

@Test func spatialVideoForcesRearCamera() throws {
    var settings = CaptureSettings.default
    settings.position = .front
    let capability = CaptureCapability(hasBackCamera: true, supportsSpatialVideo: true)
    let result = try SpatialVideoModePolicy().validated(settings, capability: capability)
    #expect(result.mode == .spatialVideo)
    #expect(result.position == .back)
}
