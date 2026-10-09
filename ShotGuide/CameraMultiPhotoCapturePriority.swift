import CameraCore
import Foundation

extension CameraCaptureController {
    // MP4FOC1009: capture preference follows the actual physical role selected
    // in a sensor menu or focused tile. Zoom labels are SDK-derived UI only.
    func preferMultiPhotoCaptureRole(_ role: MultiCameraRole?) {
        guard !isBusy else { return }
        let preferred = role.flatMap { multiPhotoRoles.contains($0) ? $0 : nil }
        guard preferred != preferredMultiPhotoCaptureRole else { return }
        preferredMultiPhotoCaptureRole = preferred
        CameraDiagnostics.shared.record("multi_photo_capture_priority_changed", fields: [
            "preferred_capture_role": preferred?.rawValue ?? "none"
        ])
    }
}
