import ExtensionKit
import LockedCameraCapture
import SwiftUI

@main
struct ShotGuideCaptureExtension: LockedCameraCaptureExtension {
    var body: some LockedCameraCaptureExtensionScene {
        LockedCameraCaptureUIScene { session in
            LockedCameraViewFinder(session: session)
                .ignoresSafeArea()
        }
    }
}
