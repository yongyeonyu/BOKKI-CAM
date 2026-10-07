import CameraCore
import CameraHardwareKit
import MultiPhotoModeRuntime

// APRAUT1007: selection identity excludes the edited value; polling never writes settings.
struct CameraApertureReadbackRequest: Hashable, Sendable {
    let mode: CameraMode
    let position: CameraLensPosition
    let lensID: String?
    let frontLensID: String?
    let backLensID: String?

    init(settings: ShotGuideCaptureSettings) {
        mode = settings.mode
        position = settings.position
        lensID = settings.lensID
        frontLensID = settings.dualFrontLensID
        backLensID = settings.dualBackLensID
    }
}

/// The services retain graph ownership. The visible aperture view owns and cancels polling.
struct CameraApertureReadbackSource: Sendable {
    let single: CameraCaptureService
    let multi: MultiCamCaptureService
    let dualAspect: DualAspectLensCaptureService
    let multiPhoto: MultiPhotoCaptureService

    func read(graph: ActiveCaptureGraph, request: CameraApertureReadbackRequest) async -> CameraDeviceApertureReading? {
        switch graph {
        case .none: return nil
        case .single: return await single.apertureReading(for: request)
        case .multiCam: return await multi.apertureReading(for: request)
        case .dualAspect: return await dualAspect.apertureReading()
        case .multiPhoto: return await multiPhoto.primaryApertureReading()
        }
    }
}
