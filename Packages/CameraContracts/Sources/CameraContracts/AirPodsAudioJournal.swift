import Foundation

/// Codable, Foundation-only manifest types for separately recorded iPhone and Bluetooth audio.
/// The manifest and referenced CAF files are retained together so an interrupted take can be read
/// and inspected without importing AVFoundation.
public enum AirPodsAudioJournal {
    public enum Role: String, Codable, Sendable {
        case iPhone
        case AirPods
    }

    public enum StartMode: String, Codable, Sendable {
        case dualRoute
        case bluetoothOnly
    }

    public struct Segment: Codable, Sendable {
        public let fileURL: URL
        public let hostStartSeconds: Double
        public var frameCount: Int64
        public let sampleRate: Double
        public let inputUID: String
        public let discontinuity: String?

        public init(
            fileURL: URL,
            hostStartSeconds: Double,
            frameCount: Int64,
            sampleRate: Double,
            inputUID: String,
            discontinuity: String? = nil
        ) {
            self.fileURL = fileURL
            self.hostStartSeconds = hostStartSeconds
            self.frameCount = frameCount
            self.sampleRate = sampleRate
            self.inputUID = inputUID
            self.discontinuity = discontinuity
        }
    }

    public struct Track: Codable, Sendable {
        public let role: Role
        public let inputUID: String
        public var segments: [Segment]

        public init(role: Role, inputUID: String, segments: [Segment] = []) {
            self.role = role
            self.inputUID = inputUID
            self.segments = segments
        }
    }

    public struct PauseInterval: Codable, Sendable {
        public let hostStartSeconds: Double
        public let hostEndSeconds: Double

        public init(hostStartSeconds: Double, hostEndSeconds: Double) {
            self.hostStartSeconds = hostStartSeconds
            self.hostEndSeconds = hostEndSeconds
        }
    }

    public struct Take: Codable, Sendable {
        public let version: Int
        public let createdAt: Date
        public let mode: StartMode
        public var fallbackReason: String?
        public var tracks: [Track]
        public var pauseIntervals: [PauseInterval]
        public var finishedAt: Date?
        public var failure: String?

        public init(
            version: Int = 1,
            createdAt: Date = Date(),
            mode: StartMode,
            fallbackReason: String? = nil,
            tracks: [Track] = [],
            pauseIntervals: [PauseInterval] = [],
            finishedAt: Date? = nil,
            failure: String? = nil
        ) {
            self.version = version
            self.createdAt = createdAt
            self.mode = mode
            self.fallbackReason = fallbackReason
            self.tracks = tracks
            self.pauseIntervals = pauseIntervals
            self.finishedAt = finishedAt
            self.failure = failure
        }
    }

    /// Reads a complete or interrupted take manifest. File existence and frame counts remain
    /// available to the caller so it can distinguish a recoverable partial from an empty take.
    public static func read(from url: URL) throws -> Take {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Take.self, from: Data(contentsOf: url))
    }
}
