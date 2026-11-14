import CameraCore
import CameraContracts
import Foundation

public enum DualCaptureAudioAppendResult: String, Sendable {
    case queued
    case accepted
    case dropped
    case ignored
}

public struct DualCaptureAudioStem: Codable, Equatable, Sendable {
    public let routeID: String
    public let role: DualCaptureAudioRole
    public let sourcePosition: String
    public let firstSampleSeconds: Double
    public let sampleCount: Int
    public let fileURL: URL?

    public init(
        routeID: String,
        role: DualCaptureAudioRole,
        sourcePosition: String,
        firstSampleSeconds: Double,
        sampleCount: Int,
        fileURL: URL?
    ) {
        self.routeID = routeID
        self.role = role
        self.sourcePosition = sourcePosition
        self.firstSampleSeconds = firstSampleSeconds
        self.sampleCount = sampleCount
        self.fileURL = fileURL
    }
}

public struct DualCaptureRecordingResult: Sendable {
    public let commonStartSeconds: Double
    public let frontFirstSampleSeconds: Double
    public let backFirstSampleSeconds: Double
    public let audioFirstSampleSeconds: Double?
    public let frontFrameCount: Int
    public let backFrameCount: Int
    public let audioSampleCount: Int
    public let frontVideoURL: URL
    public let backVideoURL: URL
    public let audioURL: URL?
    public let audioStems: [DualCaptureAudioStem]
    public let recordingConfiguration: DualRecordingConfiguration?
    /// AUDIT1113 (A4): sides whose movie ends early because that side failed while the other kept
    /// recording (side → reason). Empty for an ordinary take. Both movies are still delivered.
    public var partialSideReasons: [DualCaptureCameraSide: String] = [:]
    /// AUDIT1113 (A4): post-finish audio alignment that could not run; the movies are delivered
    /// un-aligned (side or "stems" → reason). Empty when alignment ran or was not needed.
    public var alignmentSkippedReasons: [String: String] = [:]
}

/// AUDIT1113 (A4): one side of a Multi Camera / Dual Aspect take has no playable movie, while the other
/// side was finished normally and is kept at `keptVideoURL` (its ordinary output URL, an ordinary movie).
/// The missing side's bytes, when there are any, are kept under the recovery name
/// (`CaptureCallbackDeadline.preservedIncompleteOutput`). The caller must save `keptVideoURL` as the take.
public struct DualCaptureSideMissingError: Error, LocalizedError, Sendable {
    public let missingSide: DualCaptureCameraSide
    public let keptSide: DualCaptureCameraSide
    public let keptVideoURL: URL
    public let reason: String

    public init(missingSide: DualCaptureCameraSide, keptSide: DualCaptureCameraSide, keptVideoURL: URL, reason: String) {
        self.missingSide = missingSide
        self.keptSide = keptSide
        self.keptVideoURL = keptVideoURL
        self.reason = reason
    }

    public var errorDescription: String? {
        // Dual Aspect calls its vertical/horizontal outputs front/back, so the text names no camera.
        "One of the two videos could not be saved (\(reason)). The other video was kept."
    }
}

public enum MultiCameraRuntimeError: Error, LocalizedError, Sendable {
    case captureFailed(String)

    public var errorDescription: String? {
        switch self {
        case .captureFailed(let message): "Capture failed: \(message)"
        }
    }
}
