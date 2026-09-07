import Foundation

public enum CaptureGraphFamily: String, CaseIterable, Codable, Hashable, Sendable {
    case single
    case multiCam
    case dualAspect
    case multiPhoto
}

public struct CaptureGraphSignature: Codable, Equatable, Sendable {
    public let family: CaptureGraphFamily
    public let primaryPosition: CameraPosition
    public let primaryLensID: String?
    public let secondaryLensID: String?

    public init(
        family: CaptureGraphFamily,
        primaryPosition: CameraPosition,
        primaryLensID: String?,
        secondaryLensID: String?
    ) {
        self.family = family
        self.primaryPosition = primaryPosition
        self.primaryLensID = primaryLensID
        self.secondaryLensID = secondaryLensID
    }

    public func canReconfigureInPlace(to target: CaptureGraphSignature) -> Bool {
        guard family == target.family else { return false }
        switch family {
        case .single:
            return true
        case .multiCam:
            return primaryLensID == target.primaryLensID
                && secondaryLensID == target.secondaryLensID
        case .dualAspect, .multiPhoto:
            return false
        }
    }
}

public struct CaptureGeneration: RawRepresentable, Codable, Comparable, Hashable, Sendable {
    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public static let initial = CaptureGeneration(rawValue: 0)

    public func advanced() -> CaptureGeneration {
        CaptureGeneration(rawValue: rawValue &+ 1)
    }

    public static func < (lhs: CaptureGeneration, rhs: CaptureGeneration) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public struct CaptureGraphPlan: Codable, Equatable, Sendable {
    public let generation: CaptureGeneration
    public let signature: CaptureGraphSignature
    public let settings: CaptureSettings

    public init(
        generation: CaptureGeneration,
        signature: CaptureGraphSignature,
        settings: CaptureSettings
    ) {
        self.generation = generation
        self.signature = signature
        self.settings = settings
    }
}

public enum CaptureResourceReadiness: String, Codable, Sendable {
    case unavailable
    case preparing
    case degraded
    case ready
}

public struct CaptureReadiness: Codable, Equatable, Sendable {
    public let generation: CaptureGeneration
    public let mode: CameraMode
    public let camera: CaptureResourceReadiness
    public let preview: CaptureResourceReadiness
    public let microphone: CaptureResourceReadiness

    public init(
        generation: CaptureGeneration,
        mode: CameraMode,
        camera: CaptureResourceReadiness,
        preview: CaptureResourceReadiness,
        microphone: CaptureResourceReadiness
    ) {
        self.generation = generation
        self.mode = mode
        self.camera = camera
        self.preview = preview
        self.microphone = microphone
    }

    public var isReady: Bool {
        guard camera == .ready, preview == .ready else { return false }
        guard mode.requiresVideoRecording, mode != .timeLapse else { return true }
        return microphone == .ready || microphone == .degraded
    }
}

public enum CameraIntent: Codable, Equatable, Sendable {
    case selectMode(CameraMode)
    case applySettings(CaptureSettings)
    case startPreview
    case capture
    case stop
}

public struct CameraViewState: Codable, Equatable, Sendable {
    public let generation: CaptureGeneration
    public let settings: CaptureSettings
    public let lifecycle: CameraEngineLifecycle
    public let readiness: CaptureReadiness
    public let lastError: String?

    public init(
        generation: CaptureGeneration,
        settings: CaptureSettings,
        lifecycle: CameraEngineLifecycle,
        readiness: CaptureReadiness,
        lastError: String? = nil
    ) {
        self.generation = generation
        self.settings = settings
        self.lifecycle = lifecycle
        self.readiness = readiness
        self.lastError = lastError
    }
}
