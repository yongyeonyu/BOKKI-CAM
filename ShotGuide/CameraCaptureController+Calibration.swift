import CameraMediaProcessing
import CoreImage
import Foundation

/// CALIB1101: the camera operations the BOKKI Checker calibration needs.
extension CameraCaptureController {
    var canCalibrate: Bool { accessState == .ready && settings.mode == .photo && !isRecording }

    func setCalibrationLocks(_ locked: Bool) async throws {
        try await captureService.setCalibrationLocks(locked)
    }

    func calibrationCameraID() async -> String? {
        await captureService.calibrationCameraID()
    }

    func calibrationSensorFields() async -> [String: String] {
        await captureService.currentSensorContext()?.fields ?? [:]
    }

    /// A plain still for measuring: no look, stamp, crop, levelling or Live Photo, not saved to
    /// Photos. Returned upright, as the user framed it, with the encoded file.
    func captureCalibrationPhoto() async throws -> (image: CIImage, data: Data) {
        guard canCalibrate, !isBusy else { throw CameraCalibrationRunError.cameraBusy }
        isBusy = true
        defer { isBusy = false }
        var request = settings
        request.saveToPhotos = false
        request.timerDuration = 0
        request.livePhotoEnabled = false
        request.horizonLockMode = .off
        request.aspectRatio = .fourByThree
        request.photoStampDate = false
        request.photoStampCamera = false
        request.photoStampPlace = false
        if request.photoCodec == .raw { request.photoCodec = .heif }
        let result = try await captureService.capturePhoto(settings: request, bakesEffects: true)
        guard let data = result.data,
              let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else {
            throw CameraCalibrationRunError.noPhoto
        }
        return (image, data)
    }
}

enum CameraCalibrationRunError: Error, LocalizedError {
    case cameraBusy, noPhoto, notPhotoMode

    var errorDescription: String? {
        switch self {
        case .cameraBusy: "The camera is busy. Try again in a moment."
        case .noPhoto: "The calibration photo could not be read."
        case .notPhotoMode: "Switch to Photo mode to calibrate."
        }
    }
}
