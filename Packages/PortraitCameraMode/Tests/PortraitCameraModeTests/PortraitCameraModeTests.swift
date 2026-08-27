import CameraContracts
import Testing
@testable import PortraitCameraMode

@Test func portraitRequiresDepth() {
    #expect(throws: PortraitModeError.depthUnavailable) {
        _ = try PortraitModePolicy().validated(.default, capability: CaptureCapability(hasBackCamera: true))
    }
}
