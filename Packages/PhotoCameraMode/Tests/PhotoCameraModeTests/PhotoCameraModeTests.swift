import CameraContracts
import Testing
@testable import PhotoCameraMode

@Test func photoPolicyRejectsUnavailableRAW() throws {
    let policy = PhotoModePolicy()
    var settings = CaptureSettings.default
    settings.photoCodec = .raw
    #expect(throws: PhotoModeError.rawUnsupported) {
        _ = try policy.validated(settings, capability: CaptureCapability(hasBackCamera: true))
    }
}
