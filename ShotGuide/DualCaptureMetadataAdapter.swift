// RFC0081006: shared metadata adapter for the existing dual-capture owners.
@preconcurrency import AVFoundation
import Foundation

func publicCameraMetadataFields(for device: AVCaptureDevice?) -> [String: String] {
    guard let device else { return [:] }
    return [
        "cameraPosition": device.position == .front ? "front" : "back",
        "cameraDeviceType": device.deviceType.rawValue,
        "cameraModelID": device.modelID
    ]
}

func dualCaptureMetadataItems(
    snapshot: CaptureMetadataSnapshot?,
    cameraFields: [String: String],
    role: String
) -> ([String: String]) -> [AVMetadataItem] {
    { additionalFields in
        guard let snapshot else { return [] }
        let fields = cameraFields.merging(["cameraRole": role]) { current, _ in current }
        // COLORREF1118: the loaded calibration belongs to the camera the app was last set to, and a
        // PiP composite mixes two cameras, so a dual capture carries no colour reference.
        return snapshot.settingColorReference(nil)
            .addingMediaFields(fields)
            .addingMediaFields(additionalFields)
            .quickTimeMetadataItems
    }
}
