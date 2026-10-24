import SwiftUI
import UIKit
import CameraContracts

// MDMUIX1001: display fixtures shared by UI-only device tests and simulator tests.
// These values never represent physical camera capability or capture readiness.
enum CameraUIOnlyPreview {
    static var fixtureCapability: CaptureCapability {
        var capability = CaptureCapability()
        capability.lenses = [
            CameraLens(
                id: "demo-back",
                position: .back,
                kind: .triple,
                localizedName: "Back Camera",
                minimumZoomFactor: 0.5,
                maximumZoomFactor: 10,
                supportsFlash: true,
                supportsTorch: true,
                supportsDepth: true,
                isVirtualDevice: true
            ),
            CameraLens(
                id: "demo-front",
                position: .front,
                kind: .trueDepth,
                localizedName: "Front Camera",
                supportsDepth: true
            )
        ]
        capability.hasBackCamera = true
        capability.hasFrontCamera = true
        capability.supportsDepth = true
        capability.hasRearLiDARDepthDevice = true
        capability.supportsRAW = true
        capability.supportsLivePhoto = true
        capability.supportsHDR = true
        capability.supportsSlowMotion = true
        capability.supportsCinematic = true
        capability.cinematicMinimumAperture = 1.4
        capability.cinematicMaximumAperture = 16
        capability.cinematicDefaultAperture = 4.5
        capability.cinematicMinimumZoomFactor = 1
        capability.cinematicMaximumZoomFactor = 3
        capability.cinematicMinimumFrameRate = 24
        capability.cinematicMaximumFrameRate = 30
        capability.minimumISO = 25
        capability.maximumISO = 3_200
        capability.minimumExposureDurationSeconds = 1.0 / 12_000.0
        capability.maximumExposureDurationSeconds = 1
        capability.maximumWhiteBalanceGain = 8
        capability.supportsManualExposure = true
        capability.supportsManualFocus = true
        capability.supportsManualWhiteBalance = true
        capability.supportsDualCapture = true
        capability.supportsDualAspect = true
        capability.supportsCreator = true
        capability.supportsPano = true
        capability.supportsCameraControls = true
        capability.supportsTorch = true
        capability.supportsFlash = true
        capability.supportsVideoStabilization = true
        capability.supportsAudio = true
        capability.supportsPauseResume = true
        capability.supportsPhotoDuringRecording = true
        capability.supportsBurst = true
        capability.supportsQuickTake = true
        capability.supportsAEAFLock = true
        capability.supportsAutoMacro = true
        capability.zoomPresets = [0.5, 1, 2, 3].map(CameraZoomPreset.init(factor:))
        capability.supportedPhotoResolutions = CapturePhotoResolution.sortedUnique([
            .megapixels12,
            .megapixels24,
            .megapixels48
        ])
        capability.activeVideoDeviceID = "demo-back"
        capability.activeVideoResolution = .hd1080
        capability.activeVideoFrameRate = 30
        capability.formats = [
            (640, 360, 24.0, 60.0),
            (960, 540, 24.0, 60.0),
            (1_280, 720, 24.0, 120.0),
            (1_920, 1_080, 24.0, 120.0),
            (2_560, 1_440, 24.0, 60.0),
            (3_840, 2_160, 24.0, 60.0)
        ].enumerated().map { index, dimensions in
            CameraFormat(
                id: "demo-back-format-\(index)",
                deviceID: "demo-back",
                position: .back,
                width: dimensions.0,
                height: dimensions.1,
                minimumFrameRate: dimensions.2,
                maximumFrameRate: dimensions.3,
                pixelFormatType: 875704438,
                supportsHDR: true,
                supportsMultiCam: true,
                supportsCinematicVideo: true,
                supportsSpatialVideo: false
            )
        }
        capability.supportedVideoCodecs = [.h264, .hevc]
        return capability
    }
}

struct CameraUIOnlyPreviewView: View {
    let accessState: CameraAccessState
    let readback: String
    let onRetry: () -> Void

    var body: some View {
        ZStack {
            Color.black
            VStack(spacing: 10) {
                // OISAU1014A: the former compound name is absent from SF Symbols.
                Image(systemName: "camera.fill")
                    .font(.title)
                Text(cameraUIString(accessState == .restricted
                    ? "camera.access.state.restricted" : "camera.access.state.denied"))
                    .font(.headline)
                Text(cameraUIString("camera.access.detail.uiOnly"))
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                if accessState == .denied {
                    Button("Open Settings") {
                        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                        UIApplication.shared.open(url)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("shotguide.camera.access.openSettings")
                }
                Button(cameraUIString("camera.action.retry"), action: onRetry)
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("shotguide.camera.uiOnly.retry")
            }
            .foregroundStyle(.white.opacity(0.8))
            .padding(24)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.camera.uiOnly.preview")
        .accessibilityValue(readback)
    }
}
