#if os(iOS) || os(tvOS) || os(visionOS) || targetEnvironment(macCatalyst)

// RFC0071006: collect one phase without changing callback or lock ownership.
@preconcurrency import AVFoundation
import CameraCore
import Foundation
import MultiPhotoModeKit

struct CapturedPhoto: Sendable {
    let role: MultiCameraRole
    let deviceID: String
    let appliedPhotoDimensions: MultiPhotoDimensions
    let data: Data
    let presentationTimestamp: CaptureClock
    let hostTimestamp: CaptureClock
    let hasNativeCaptureTimestamp: Bool
    let orientationResolution: CameraOrientationResolution
    /// DISTTABLE1112: lens values delivered with the shot, when the request could ask for them.
    var calibrationSample: LensCalibrationSample?
}

final class CapturePhaseCoordinator: @unchecked Sendable {
    private let lock = NSLock()
    private let expectedCount: Int
    private let maxBytes: Int
    private let completion: (Result<[CapturedPhoto], Error>) -> Void
    private var results: [CapturedPhoto] = []
    private var totalBytes = 0
    private var isComplete = false

    init(expectedCount: Int, maxBytes: Int, completion: @escaping (Result<[CapturedPhoto], Error>) -> Void) {
        self.expectedCount = expectedCount
        self.maxBytes = maxBytes
        self.completion = completion
    }

    func receive(_ result: Result<CapturedPhoto, Error>) {
        lock.lock()
        guard !isComplete else {
            lock.unlock()
            return
        }
        switch result {
        case .failure(let error):
            isComplete = true
            lock.unlock()
            completion(.failure(error))
        case .success(let photo):
            totalBytes += photo.data.count
            guard totalBytes <= maxBytes else {
                isComplete = true
                lock.unlock()
                completion(.failure(MultiPhotoCaptureError.memoryLimitExceeded))
                return
            }
            results.append(photo)
            if results.count == expectedCount {
                isComplete = true
                let completed = results
                lock.unlock()
                completion(.success(completed))
            } else {
                lock.unlock()
            }
        }
    }

    func cancel(with error: Error) {
        lock.lock()
        guard !isComplete else {
            lock.unlock()
            return
        }
        isComplete = true
        lock.unlock()
        completion(.failure(error))
    }
}

final class MultiPhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private let lock = NSLock()
    private let role: MultiCameraRole
    private let deviceID: String
    private let appliedPhotoDimensions: MultiPhotoDimensions
    private let fallbackTimestamp: CaptureClock
    private let orientationResolution: CameraOrientationResolution
    private let completion: (Result<CapturedPhoto, Error>) -> Void
    private var data: Data?
    private var timestamp: CaptureClock?
    private var hostTimestamp: CaptureClock?
    private var processingError: Error?
    private var calibrationSample: LensCalibrationSample?
    private var didComplete = false

    init(
        role: MultiCameraRole,
        deviceID: String,
        appliedPhotoDimensions: MultiPhotoDimensions,
        fallbackTimestamp: CaptureClock,
        orientationResolution: CameraOrientationResolution,
        completion: @escaping (Result<CapturedPhoto, Error>) -> Void
    ) {
        self.role = role
        self.deviceID = deviceID
        self.appliedPhotoDimensions = appliedPhotoDimensions
        self.fallbackTimestamp = fallbackTimestamp
        self.orientationResolution = orientationResolution
        self.completion = completion
        super.init()
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        lock.lock()
        defer { lock.unlock() }
        if let error {
            processingError = error
            return
        }
        guard let data = photo.fileDataRepresentation() else {
            processingError = MultiPhotoCaptureError.captureFailed("There is no photo data.")
            return
        }
        self.data = data
        calibrationSample = photo.cameraCalibrationData.map(LensCalibrationSample.init)
        let seconds = photo.timestamp.seconds
        if photo.timestamp.isValid, seconds.isFinite, seconds >= 0 {
            timestamp = CaptureClock(seconds: seconds)
        }
        hostTimestamp = CaptureClock(nanoseconds: Int64(DispatchTime.now().uptimeNanoseconds))
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        lock.lock()
        guard !didComplete else {
            lock.unlock()
            return
        }
        didComplete = true
        let result: Result<CapturedPhoto, Error>
        if let error = error ?? processingError {
            result = .failure(MultiPhotoCaptureError.captureFailed(error.localizedDescription))
        } else if let data {
            result = .success(CapturedPhoto(
                role: role,
                deviceID: deviceID,
                appliedPhotoDimensions: appliedPhotoDimensions,
                data: data,
                presentationTimestamp: timestamp ?? fallbackTimestamp,
                hostTimestamp: hostTimestamp ?? fallbackTimestamp,
                hasNativeCaptureTimestamp: timestamp != nil,
                orientationResolution: orientationResolution,
                calibrationSample: calibrationSample
            ))
        } else {
            result = .failure(MultiPhotoCaptureError.captureFailed("There is no photo data."))
        }
        lock.unlock()
        completion(result)
    }
}


#endif
