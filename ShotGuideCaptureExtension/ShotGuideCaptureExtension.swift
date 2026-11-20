import ExtensionKit
import LockedCameraCapture
import SwiftUI

@main
struct ShotGuideCaptureExtension: LockedCameraCaptureExtension {
    var body: some LockedCameraCaptureExtensionScene {
        LockedCameraCaptureUIScene { session in
            LockedCaptureGate(session: session)
                .ignoresSafeArea()
        }
    }
}

/// PAY1120: with no trial running and nothing unlocked, the Lock Screen camera does not open. The decision uses the date the
/// app published in the camera intent's app context (this extension cannot read the app's keychain or StoreKit state).
/// No date, or one in the past, shows a plain black screen; there is nothing to tap.
private struct LockedCaptureGate: View {
    let session: LockedCameraCaptureSession
    private enum Phase { case checking, allowed, locked }
    @State private var phase = Phase.checking

    var body: some View {
        ZStack {
            Color.black
            switch phase {
            case .allowed:
                LockedCameraViewFinder(session: session)
            case .locked:
                Text("Open BOKKI CAM to start your free week or unlock it.")
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(32)
            case .checking:
                EmptyView()
            }
        }
        .task {
            let context = try? await ShotGuideCameraCaptureIntent.appContext
            phase = context?.allowsCapture(at: Date()) == true ? .allowed : .locked
        }
    }
}
