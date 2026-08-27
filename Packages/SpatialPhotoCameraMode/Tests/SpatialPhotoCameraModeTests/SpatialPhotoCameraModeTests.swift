import CameraContracts
import Testing
@testable import SpatialPhotoCameraMode

@Test func spatialPhotoIsCapabilityGated() {
    #expect(throws: SpatialPhotoModeError.unsupported) {
        _ = try SpatialPhotoModePolicy().validated(.default, capability: CaptureCapability(hasBackCamera: true))
    }
}
