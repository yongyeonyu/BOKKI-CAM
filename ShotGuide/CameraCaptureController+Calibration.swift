import CameraMediaProcessing
import CoreImage
import Foundation

/// CALIB1101: the camera operations the BOKKI Chart calibration needs.
extension CameraCaptureController {
    var canCalibrate: Bool { calibrationBlocker == nil }

    /// CALIBLUT1101 (user): each look is calibrated on its own; Apple default and Apple ProRAW never are.
    var calibrationLook: CameraLUTItem? {
        guard settings.photoCodec != .raw, selectedLUTIdentifier != "identity" else { return nil }
        return availableLUTs.first { $0.id == selectedLUTIdentifier }
    }

    /// Why a run cannot start now, if it cannot.
    var calibrationBlocker: CameraCalibrationRunError? {
        guard accessState == .ready, settings.mode == .photo, !isRecording else { return .notPhotoMode }
        return calibrationLook == nil ? .noLook : nil
    }

    /// CALIBEND1101: fails after 10 s instead of leaving the Checker on its target.
    func setCalibrationLocks(_ locked: Bool) async throws {
        try await calibrationDeadline("exposure lock") { try await self.captureService.setCalibrationLocks(locked) }
    }

    /// Runs `body`, or fails with `timedOut(what)` after `seconds` — without waiting for `body`
    /// to notice, so a stuck camera call cannot hold the run.
    func calibrationDeadline<T: Sendable>(_ what: String, seconds: Double = 10,
                                          _ body: @escaping @MainActor () async throws -> T) async throws -> T {
        let once = CalibrationOnce()
        return try await withCheckedThrowingContinuation { continuation in
            Task { @MainActor in
                do {
                    let value = try await body()
                    if once.take() { continuation.resume(returning: value) }
                } catch {
                    if once.take() { continuation.resume(throwing: error) }
                }
            }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                if once.take() { continuation.resume(throwing: CameraCalibrationRunError.timedOut(what)) }
            }
        }
    }

    func calibrationCameraID() async -> String? {
        await captureService.calibrationCameraID()
    }

    func calibrationSensorFields() async -> [String: String] {
        await captureService.currentSensorContext()?.fields ?? [:]
    }

    /// CALIBRAW1101: turns off what hides Bayer RAW for a run (and back on); returns the output state.
    func prepareCalibrationRAW(_ on: Bool) async -> String {
        await captureService.prepareCalibrationRAW(on)
    }

    /// CALIBV2-1101: whether this lens can give the Bayer RAW the calibration measures.
    func calibrationRAWAvailable() async -> Bool {
        await captureService.calibrationRAWAvailable()
    }

    /// LUTRECIPE1102: one processed photo at the locked exposure, not saved to Photos.
    func captureCalibrationProcessed() async throws -> (data: Data, iso: Double, duration: Double) {
        guard canCalibrate, !isBusy else { throw CameraCalibrationRunError.cameraBusy }
        isBusy = true
        defer { isBusy = false }
        return try await calibrationDeadline("photo", seconds: 12) { try await self.captureService.captureCalibrationProcessed() }
    }

    /// CALIBV2-1101: one Bayer RAW at the locked exposure, not saved to Photos, with the ISO and
    /// shutter it used (checked against the lock).
    func captureCalibrationRAW() async throws -> (data: Data, iso: Double, duration: Double) {
        guard canCalibrate, !isBusy else { throw CameraCalibrationRunError.cameraBusy }
        isBusy = true
        defer { isBusy = false }
        return try await calibrationDeadline("RAW photo", seconds: 12) { try await self.captureService.captureCalibrationRAW() }
    }
}

enum CameraCalibrationRunError: Error, LocalizedError {
    case cameraBusy, noPhoto, notPhotoMode, noLook, noRAW, exposureNotLocked, holdStill
    case timedOut(String)

    var errorDescription: String? {
        switch self {
        case .cameraBusy: "The camera is busy. Try again in a moment."
        case .noPhoto: "The calibration photo could not be read."
        case .notPhotoMode: "Switch to Photo mode to calibrate."
        case .noLook: "Choose a look to calibrate. Apple default and Apple ProRAW are not calibrated."
        case .noRAW: "This lens cannot take the RAW photos calibration needs. Choose 1x."
        case .exposureNotLocked: "Exposure did not stay locked. Dim the room and try again."
        case .holdStill: "The phone moved. Hold it still with the whole screen in the frame."
        case .timedOut(let what): "The camera did not answer (\(what)). Try again."
        }
    }
}

/// Lets exactly one of several racing paths resume a continuation.
final class CalibrationOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func take() -> Bool {
        lock.withLock {
            defer { done = true }
            return !done
        }
    }
}
