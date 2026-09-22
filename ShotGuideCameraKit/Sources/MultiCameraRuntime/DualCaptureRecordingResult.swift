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
}

public enum MultiCameraRuntimeError: Error, LocalizedError, Sendable {
    case captureFailed(String)

    public var errorDescription: String? {
        switch self {
        case .captureFailed(let message): "Capture failed: \(message)"
        }
    }
}
