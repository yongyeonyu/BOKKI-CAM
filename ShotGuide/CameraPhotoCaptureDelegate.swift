@preconcurrency import AVFoundation
import CameraCore
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import StillModes
import UniformTypeIdentifiers
import CameraQualityRender

/// AUDIT1113 (D4): the shot failed because iOS restarted its media services (AVError -11819).
/// `wasExposed` says whether the sensor exposure had already happened (`didCapturePhotoFor`):
/// an unexposed shot is taken again once after the camera graph comes back.
struct PhotoCaptureMediaServicesResetError: LocalizedError, Sendable {
    let wasExposed: Bool
    let message: String

    var errorDescription: String? { "Capture failed: \(message)" }
}

/// NATRAW1121: carries the Bayer DNG of a Natural shot from the photo callback to the capture service.
final class NaturalOriginalBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Data?

    var data: Data? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

// RFC0181006: native photo result assembly; CameraCaptureService owns its lifetime.
final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private let settings: ShotGuideCaptureSettings
    private let capturedAt: Date
    private let lensPosition: Float?
    private let focusStackPlan: FocusStackPlan
    private let completion: (Result<CaptureResult, Error>) -> Void
    /// NATRAW1121: non-nil for a Natural shot; the RAW that arrives is developed with these values.
    private let naturalDevelop: NaturalRAWDevelopSettings?
    private let naturalOriginal: NaturalOriginalBox?
    /// SHUTFREE1101: called once the sensor exposure is done (processing still runs), so the
    /// shutter can be released for the next photo.
    private let onCaptured: (() -> Void)?
    private var photoData: Data?
    /// RAWSTACK1122: every RAW frame of a Natural shot, the reference first. One entry without a bracket.
    private var naturalFrames: [NaturalBurstFrame] = []
    private var metadata: [String: String] = [:]
    private var depthData: Data?
    private var portraitEffectsMatte: Data?
    private var calibrationData: Data?
    private var timestampSeconds: Double = 0
    private var livePhotoURL: URL?
    private var processingError: Error?
    private var livePhotoMovieError: Error?
    private var didComplete = false
    private var didExpose = false

    init(
        settings: ShotGuideCaptureSettings,
        livePhotoURL: URL?,
        capturedAt: Date,
        lensPosition: Float?,
        focusStackPlan: FocusStackPlan,
        naturalDevelop: NaturalRAWDevelopSettings? = nil,
        naturalOriginal: NaturalOriginalBox? = nil,
        onCaptured: (() -> Void)? = nil,
        completion: @escaping (Result<CaptureResult, Error>) -> Void
    ) {
        self.naturalDevelop = naturalDevelop
        self.naturalOriginal = naturalOriginal
        self.settings = settings
        self.capturedAt = capturedAt
        self.lensPosition = lensPosition
        self.focusStackPlan = focusStackPlan
        self.livePhotoURL = livePhotoURL
        self.completion = completion
        self.onCaptured = onCaptured
        super.init()
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings) {
        Self.trace("exposed", resolvedSettings.uniqueID)
        didExpose = true
        onCaptured?()
    }

    /// IP11NIGHT1101: which callback a shot reached, so a shot that never finishes can be placed.
    private static func trace(_ stage: String, _ id: Int64, _ extra: String = "") {
        guard CameraPerformanceProbe.enabled else { return }
        CameraDiagnostics.shared.record("photo_delegate_event", fields: ["stage": stage, "request_id": String(id), "extra": extra])
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        Self.trace("processed", photo.resolvedSettings.uniqueID, error.map { String(describing: $0) } ?? "")
        // RAWSTACK1122: the later frames of a Natural bracket only join the stack. The first frame is
        // the photo; a later one that failed is left out and the shot goes on with fewer frames.
        if naturalDevelop != nil, photoData != nil {
            if error == nil, photo.isRawPhoto, let data = photo.fileDataRepresentation() {
                naturalFrames.append(NaturalBurstFrame(photo: photo, data: data))
            }
            return
        }
        if let error {
            processingError = error
            return
        }
        guard let data = photo.fileDataRepresentation() else {
            processingError = CaptureError.captureFailed("There is no photo data.")
            return
        }
        photoData = data
        if naturalDevelop != nil, photo.isRawPhoto { naturalFrames = [NaturalBurstFrame(photo: photo, data: data)] }
        // OISAU1014A: maxPhotoDimensions is an upper bound, not the delivered size.
        metadata["photoResolvedWidth"] = String(photo.resolvedSettings.photoDimensions.width)
        metadata["photoResolvedHeight"] = String(photo.resolvedSettings.photoDimensions.height)
        if photo.isRawPhoto, let pixelBuffer = photo.pixelBuffer {
            let pixelFormat = CVPixelBufferGetPixelFormatType(pixelBuffer)
            metadata["bayerRAW"] = String(AVCapturePhotoOutput.isBayerRAWPixelFormat(pixelFormat))
            metadata["appleProRAW"] = String(AVCapturePhotoOutput.isAppleProRAWPixelFormat(pixelFormat))
            metadata["rawPixelFormat"] = String(pixelFormat)
        }
        timestampSeconds = photo.timestamp.seconds
        let exifOrientation = (photo.metadata[kCGImagePropertyOrientation as String] as? NSNumber)
            .flatMap { CGImagePropertyOrientation(rawValue: $0.uint32Value) }
        if let value = photo.depthData {
            let sourcePixelFormat = CVPixelBufferGetPixelFormatType(value.depthDataMap)
            let orientedDepth = exifOrientation.map(value.applyingExifOrientation) ?? value
            let depthQualityIsUsable = value.depthDataQuality == .high
            metadata["depthDataAccuracy"] = String(describing: value.depthDataAccuracy)
            metadata["depthDataQuality"] = String(describing: value.depthDataQuality)
            metadata["depthDataSourcePixelFormat"] = String(sourcePixelFormat)
            let metricDepth: AVDepthData?
            if orientedDepth.depthDataType == kCVPixelFormatType_DepthFloat32 {
                metricDepth = orientedDepth
            } else if orientedDepth.availableDepthDataTypes.contains(kCVPixelFormatType_DepthFloat32) {
                metricDepth = orientedDepth.converting(
                    toDepthDataType: kCVPixelFormatType_DepthFloat32
                )
            } else {
                metricDepth = nil
            }
            if depthQualityIsUsable,
               let metricDepth,
               let normalized = PhotoDepthMapNormalizer.encode(metricDepth.depthDataMap) {
                depthData = normalized.data
                metadata["depthDataAvailable"] = "true"
                metadata["depthDataDelivered"] = "true"
                metadata["depthDataPixelFormat"] = String(kCVPixelFormatType_DepthFloat32)
                metadata["depthDataEncoding"] = "normalized_metric_depth_png"
                metadata["depthDataNearMeters"] = String(normalized.nearDepthMeters)
                metadata["depthDataFarMeters"] = String(normalized.farDepthMeters)
                metadata["depthDataValidPixelRatio"] = String(normalized.validPixelRatio)
            } else {
                metadata["depthDataAvailable"] = "false"
                metadata["depthDataDelivered"] = "true"
                if !depthQualityIsUsable {
                    metadata["depthDataEncoding"] = "quality_low_vision_fallback"
                } else {
                    metadata["depthDataEncoding"] = metricDepth == nil
                        ? "depth_float32_conversion_unsupported"
                        : "normalization_failed"
                }
            }
        } else {
            metadata["depthDataAvailable"] = "false"
            metadata["depthDataDelivered"] = "false"
        }
        if let value = photo.portraitEffectsMatte {
            let orientedMatte = exifOrientation.map(value.applyingExifOrientation) ?? value
            portraitEffectsMatte = auxiliaryImageData(from: orientedMatte.mattingImage)
            // PORFIX1003: report the mask actually serialized for processing.
            metadata["portraitEffectsMatteAvailable"] = String(portraitEffectsMatte != nil)
        } else {
            metadata["portraitEffectsMatteAvailable"] = "false"
        }
        if let value = photo.cameraCalibrationData {
            calibrationData = try? NSKeyedArchiver.archivedData(
                withRootObject: value,
                requiringSecureCoding: false
            )
            metadata["calibrationDataAvailable"] = "true"
        } else {
            metadata["calibrationDataAvailable"] = "false"
        }
        for (key, value) in photo.metadata {
            metadata[key] = String(describing: value)
        }
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingLivePhotoToMovieFileAt outputFileURL: URL,
        duration: CMTime,
        photoDisplayTime: CMTime,
        resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        if let error {
            // REVIEW1111: the still is already delivered; only its companion movie is missing.
            livePhotoMovieError = error
        } else {
            livePhotoURL = outputFileURL
        }
    }

    #if !targetEnvironment(macCatalyst)
    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCapturingDeferredPhotoProxy deferredPhotoProxy: AVCaptureDeferredPhotoProxy?,
        error: Error?
    ) {
        Self.trace("proxy", deferredPhotoProxy?.resolvedSettings.uniqueID ?? -1, error.map { String(describing: $0) } ?? "")
        if let error {
            processingError = error
            return
        }
        guard let data = deferredPhotoProxy?.fileDataRepresentation() else {
            processingError = CaptureError.captureFailed("There is no deferred photo data.")
            return
        }
        photoData = data
        metadata["resourceType"] = "photoProxy"
    }
    #endif

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        Self.trace("finished", resolvedSettings.uniqueID, error.map { String(describing: $0) } ?? "")
        guard !didComplete else { return }
        didComplete = true
        let stillOnly = photoData != nil && processingError == nil && livePhotoMovieError != nil
        if let error = stillOnly ? nil : (error ?? processingError ?? livePhotoMovieError) {
            if MediaServicesResetPolicy.isMediaServicesReset(error) {
                completion(.failure(PhotoCaptureMediaServicesResetError(
                    wasExposed: didExpose, message: error.localizedDescription)))
                return
            }
            completion(.failure(CaptureError.captureFailed(error.localizedDescription)))
            return
        }
        if let livePhotoMovieError {
            CameraDiagnostics.shared.record(error: livePhotoMovieError, event: "live_photo_movie_failed_still_kept")
            metadata["livePhotoMovieFailed"] = "true"
            livePhotoURL = nil
        }
        guard let photoData else {
            completion(.failure(CaptureError.captureFailed("There is no photo data.")))
            return
        }
        if let naturalDevelop {
            developNatural(photoData, settings: naturalDevelop, resolvedSettings: resolvedSettings)
            return
        }
        finish(photoData, resolvedSettings: resolvedSettings)
    }

    /// NATRAW1121: the RAW is developed off the capture callback queue; the pipeline then receives
    /// an ordinary HEIF/JPEG. A RAW that cannot be developed is passed on undeveloped and the
    /// service saves it rather than losing the shot.
    private func developNatural(
        _ dng: Data,
        settings develop: NaturalRAWDevelopSettings,
        resolvedSettings: AVCaptureResolvedPhotoSettings
    ) {
        naturalOriginal?.data = dng
        let codec = settings.photoCodec
        let burst = naturalFrames
        naturalFrames = []
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let started = ProcessInfo.processInfo.systemUptime
            if let output = NaturalRAWDeveloper.develop(dng, codec: codec, settings: develop, burst: burst) {
                metadata.merge(output.readback) { _, new in new }
                metadata["photoResolvedWidth"] = String(output.width)
                metadata["photoResolvedHeight"] = String(output.height)
                // The developed pixels are upright; the DNG's tag no longer describes them.
                metadata[kCGImagePropertyOrientation as String] = "1"
                metadata["naturalDevelopMilliseconds"] = String(
                    Int((ProcessInfo.processInfo.systemUptime - started) * 1_000))
                finish(output.data, resolvedSettings: resolvedSettings)
            } else {
                metadata["naturalDeveloped"] = "false"
                finish(dng, resolvedSettings: resolvedSettings)
            }
        }
    }

    private func finish(_ photoData: Data, resolvedSettings: AVCaptureResolvedPhotoSettings) {
        var resultMetadata = metadata
        resultMetadata["captureTimestampSeconds"] = String(timestampSeconds)
        resultMetadata["rawPhotoDimensions"] = "\(resolvedSettings.rawPhotoDimensions.width)x\(resolvedSettings.rawPhotoDimensions.height)"
        resultMetadata["focusStackFrameCountRecommended"] = String(focusStackPlan.frameCount)
        resultMetadata["focusStackCaptureExecuted"] = "false"
        if let lensPosition {
            resultMetadata["lensPosition"] = String(lensPosition)
        }
        let payload = PhotoCapturePayload(
            imageData: photoData,
            depthData: depthData,
            portraitEffectsMatte: portraitEffectsMatte,
            calibrationData: calibrationData,
            timestampSeconds: timestampSeconds,
            capturedAt: capturedAt,
            lensPosition: lensPosition,
            focusStackPlan: focusStackPlan
        )
        completion(.success(CaptureResult(
            kind: .photo,
            data: photoData,
            pairedVideoURL: livePhotoURL,
            mode: settings.mode,
            capturedAt: capturedAt,
            metadata: resultMetadata,
            photoPayload: payload
        )))
    }

    private func auxiliaryImageData(from pixelBuffer: CVPixelBuffer) -> Data? {
        // HWPATH-H3: shared context instead of one per photo.
        let context = CameraGPUResources.context(.realtime)
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        guard let cgImage = context.createCGImage(image, from: image.extent) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, cgImage, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}

extension NaturalBurstFrame {
    /// RAWSTACK1122: the bias the bracket asked for and the exposure the frame's own metadata reports.
    init(photo: AVCapturePhoto, data: Data) {
        let bias = (photo.bracketSettings as? AVCaptureAutoExposureBracketedStillImageSettings)?.exposureTargetBias ?? 0
        let exif = photo.metadata[kCGImagePropertyExifDictionary as String] as? [String: Any]
        let seconds = (exif?[kCGImagePropertyExifExposureTime as String] as? NSNumber)?.doubleValue
        let iso = (exif?[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first?.doubleValue
        var exposure: Double?
        if let seconds, let iso, seconds > 0, iso > 0 { exposure = seconds * iso }
        self.init(data: data, requestedBias: bias.isFinite ? bias : 0, exposure: exposure)
    }
}

// MACCAT1206: Mac Catalyst lacks these AVFoundation APIs; on Mac they read as off and ignore writes.
extension AVCapturePhotoOutput {
    var sgAutoDeferredPhotoDeliverySupported: Bool {
        #if targetEnvironment(macCatalyst)
        false
        #else
        isAutoDeferredPhotoDeliverySupported
        #endif
    }
    var sgAutoDeferredPhotoDeliveryEnabled: Bool {
        get {
            #if targetEnvironment(macCatalyst)
            false
            #else
            isAutoDeferredPhotoDeliveryEnabled
            #endif
        }
        set {
            #if !targetEnvironment(macCatalyst)
            isAutoDeferredPhotoDeliveryEnabled = newValue
            #endif
        }
    }
}

extension AVCaptureSession {
    var sgBluetoothHighQualityRecording: Bool {
        get {
            #if targetEnvironment(macCatalyst)
            false
            #else
            configuresApplicationAudioSessionForBluetoothHighQualityRecording
            #endif
        }
        set {
            #if !targetEnvironment(macCatalyst)
            configuresApplicationAudioSessionForBluetoothHighQualityRecording = newValue
            #endif
        }
    }
}

extension AVCaptureDevice.Format {
    var sgSupportsLowLatencyStabilization: Bool {
        #if targetEnvironment(macCatalyst)
        false
        #else
        isVideoStabilizationModeSupported(.lowLatency)
        #endif
    }
}
