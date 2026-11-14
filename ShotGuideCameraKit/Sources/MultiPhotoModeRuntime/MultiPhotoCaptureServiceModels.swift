@preconcurrency import AVFoundation
import CameraCore
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import ImagePipeline

public enum MultiPhotoCaptureError: Error, LocalizedError, Sendable {
    case multiCamUnavailable
    case noSupportedPlan
    case deviceNotFound(String)
    case cannotAddInput(String)
    case cannotAddOutput(String)
    case hardwareBudgetExceeded(Float)
    case memoryLimitExceeded
    case operationInProgress
    case captureTimedOut
    case captureOutputNotReady(String)
    case captureFocusNotReady(String)
    case previewLayerUnavailable(String)
    case videoPortUnavailable(String)
    case roleDeviceMismatch(role: String, deviceID: String)
    case noSupportedFormat(String)
    case captureFailed(String)
    /// AUDIT1113 (D4): one lens's photo delegate failed. The AVFoundation error's domain and code are
    /// kept (they used to be flattened into a string), so a media-services reset (-11819) is
    /// recognised and retried once, and the log says which lens failed and why.
    case lensFailed(role: MultiCameraRole, domain: String, code: Int, message: String)

    public static func lensFailure(role: MultiCameraRole, error: Error) -> MultiPhotoCaptureError {
        if let existing = error as? MultiPhotoCaptureError { return existing }
        let nsError = error as NSError
        return .lensFailed(role: role, domain: nsError.domain, code: nsError.code,
                           message: nsError.localizedDescription)
    }

    /// The underlying AVFoundation error, when this failure came from one.
    public var underlyingDomain: String? {
        if case .lensFailed(_, let domain, _, _) = self { return domain }
        return nil
    }

    public var underlyingCode: Int? {
        if case .lensFailed(_, _, let code, _) = self { return code }
        return nil
    }

    public var isMediaServicesReset: Bool {
        MediaServicesResetPolicy.isMediaServicesReset(domain: underlyingDomain, code: underlyingCode)
    }

    public var errorDescription: String? {
        switch self {
        case .multiCamUnavailable: return "MultiCam is not available."
        case .noSupportedPlan: return "There is no supported multi-photo capture plan."
        case .deviceNotFound(let id): return "The camera could not be found: \(id)"
        case .cannotAddInput(let id): return "The camera input could not be added: \(id)"
        case .cannotAddOutput(let id): return "The photo output could not be added: \(id)"
        case .hardwareBudgetExceeded(let cost): return "The camera hardware cost exceeds the limit: \(cost)"
        case .memoryLimitExceeded: return "The capture result exceeded the memory limit."
        case .operationInProgress: return "Another multi-camera job is in progress."
        case .captureTimedOut: return "The multi-photo capture response timed out."
        case .captureOutputNotReady(let id): return "The photo output is not ready to capture: \(id)"
        case .captureFocusNotReady(let roles): return "Focus and exposure have not settled yet. Hold the camera steady and capture again: \(roles)"
        case .previewLayerUnavailable(let role): return "There is no preview layer: \(role)"
        case .videoPortUnavailable(let id): return "The camera has no video port: \(id)"
        case .roleDeviceMismatch(let role, let id): return "The camera role and sensor do not match: \(role), \(id)"
        case .noSupportedFormat(let id): return "There is no MultiCam-supported format: \(id)"
        case .captureFailed(let message): return message
        case .lensFailed(_, _, _, let message): return message
        }
    }
}

/// A preview-sized BGRA buffer whose lifetime is retained across the callback.
/// The UI turns this into a persistent Metal texture and performs the visible
/// swap on its single display-link tick.
public struct MultiPhotoPreviewPixelFrame: @unchecked Sendable {
    public let pixelBuffer: CVPixelBuffer
    public let presentationTimestamp: CaptureClock
    public let sourceGeneration: UInt64
    public let receivedUptimeNanoseconds: UInt64
    public let orientationResolution: CameraOrientationResolution

    public init(
        pixelBuffer: CVPixelBuffer,
        presentationTimestamp: CaptureClock,
        sourceGeneration: UInt64,
        receivedUptimeNanoseconds: UInt64,
        orientationResolution: CameraOrientationResolution
    ) {
        self.pixelBuffer = pixelBuffer
        self.presentationTimestamp = presentationTimestamp
        self.sourceGeneration = sourceGeneration
        self.receivedUptimeNanoseconds = receivedUptimeNanoseconds
        self.orientationResolution = orientationResolution
    }
}

public enum MultiPhotoFocusPhase: String, Equatable, Sendable {
    case idle
    case queued
    case adjusting
    case converged
    case locked
    case tooClose
    case failed
}

public struct MultiPhotoFocusState: Sendable {
    public let role: MultiCameraRole
    public let phase: MultiPhotoFocusPhase
    public let displayPoint: CGPoint
    public let devicePoint: CGPoint
    public let isHardwareLocked: Bool
    public let minimumFocusDistanceMillimeters: Int?
    public let updatedUptimeNanoseconds: UInt64
    public let orientationResolution: CameraOrientationResolution

    public init(
        role: MultiCameraRole,
        phase: MultiPhotoFocusPhase,
        displayPoint: CGPoint,
        devicePoint: CGPoint,
        isHardwareLocked: Bool,
        minimumFocusDistanceMillimeters: Int? = nil,
        updatedUptimeNanoseconds: UInt64 = DispatchTime.now().uptimeNanoseconds,
        orientationResolution: CameraOrientationResolution
    ) {
        self.role = role
        self.phase = phase
        self.displayPoint = displayPoint
        self.devicePoint = devicePoint
        self.isHardwareLocked = isHardwareLocked
        self.minimumFocusDistanceMillimeters = minimumFocusDistanceMillimeters
        self.updatedUptimeNanoseconds = updatedUptimeNanoseconds
        self.orientationResolution = orientationResolution
    }
}

/// The encoded bytes remain in memory until the caller persists or discards
/// them. URLs in the CameraCore manifest use the memory scheme and are not
/// presented as Photos assets.
public struct MultiPhotoMemoryResult: Sendable {
    public let take: MultiPhotoTake
    public let manifest: MultiPhotoCaptureManifest
    public let dataByAssetID: [String: Data]
    public let dataByDerivedAssetID: [String: Data]
    public let dataByCompositionAssetID: [String: Data]
    public let fusionProvenance: RearUltraWideFusionProvenance?

    public init(
        take: MultiPhotoTake,
        manifest: MultiPhotoCaptureManifest,
        dataByAssetID: [String: Data],
        dataByDerivedAssetID: [String: Data] = [:],
        dataByCompositionAssetID: [String: Data] = [:],
        fusionProvenance: RearUltraWideFusionProvenance? = nil
    ) {
        self.take = take
        self.manifest = manifest
        self.dataByAssetID = dataByAssetID
        self.dataByDerivedAssetID = dataByDerivedAssetID
        self.dataByCompositionAssetID = dataByCompositionAssetID
        self.fusionProvenance = fusionProvenance
    }
}

/// All native photo bytes captured into the bounded memory budget before any
/// derivative rendering or Photos persistence begins.
public struct MultiPhotoStagedResult: Sendable {
    public let take: MultiPhotoTake
    public let phaseTimings: [MultiPhotoPhaseTiming]
    public let dataByAssetID: [String: Data]

    public init(
        take: MultiPhotoTake,
        phaseTimings: [MultiPhotoPhaseTiming],
        dataByAssetID: [String: Data]
    ) {
        self.take = take
        self.phaseTimings = phaseTimings
        self.dataByAssetID = dataByAssetID
    }
}

public struct MultiPhotoProcessingProgress: Equatable, Sendable {
    public let completed: Int
    public let total: Int
    public let role: MultiCameraRole?

    public init(completed: Int, total: Int, role: MultiCameraRole?) {
        self.completed = max(0, completed)
        self.total = max(0, total)
        self.role = role
    }
}

public struct MultiPhotoPreviewPreparation: Equatable, Sendable {
    public let capturePlan: MultiPhotoCapturePlan
    public let previewPlan: MultiPhotoPreviewPlan

    public init(capturePlan: MultiPhotoCapturePlan, previewPlan: MultiPhotoPreviewPlan) {
        self.capturePlan = capturePlan
        self.previewPlan = previewPlan
    }
}
