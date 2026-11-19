import CameraContracts

public struct TimeLapseCadence: Equatable, Sendable {
    public static let supportedCaptureIntervals: [Double] = [0.5, 1, 2, 5, 10, 30]
    public static let legacyDefaultCaptureInterval = 0.5
    public static let captureIntervalRange: ClosedRange<Double> = 0.5...60
    public static let defaultPlaybackFrameRate = 30.0

    public let captureInterval: Double
    public let playbackFrameRate: Double

    public init(
        captureInterval: Double? = nil,
        playbackFrameRate: Double = TimeLapseCadence.defaultPlaybackFrameRate
    ) {
        self.captureInterval = Self.resolveCaptureInterval(captureInterval)
        self.playbackFrameRate = Self.resolvePlaybackFrameRate(playbackFrameRate)
    }

    public static func resolveCaptureInterval(_ requested: Double?) -> Double {
        // PAIDQA1120: the Video interval menu offers every whole second from 1 to 60; values
        // outside the old fixed list were recorded at 0.5 s.
        guard let requested,
              requested.isFinite,
              captureIntervalRange.contains(requested) else {
            return legacyDefaultCaptureInterval
        }
        return requested
    }

    private static func resolvePlaybackFrameRate(_ requested: Double) -> Double {
        guard requested.isFinite else { return defaultPlaybackFrameRate }
        return max(1, requested)
    }

    public func playbackDuration(forAcceptedFrameCount count: Int) -> Double {
        guard count > 0 else { return 0 }
        return Double(count) / playbackFrameRate
    }
}

public struct TimeLapseLowLightSnapshot: Equatable, Sendable {
    public let isLowLight: Bool
    public let isoRatio: Double
    public let exposureDurationSeconds: Double

    public init(iso: Double, maximumISO: Double, exposureDurationSeconds: Double) {
        let validISO = iso.isFinite ? max(0, iso) : 0
        let validMaximumISO = maximumISO.isFinite ? max(0, maximumISO) : 0
        self.isoRatio = validMaximumISO > 0 ? min(1, validISO / validMaximumISO) : 0
        self.exposureDurationSeconds = exposureDurationSeconds.isFinite
            ? max(0, exposureDurationSeconds)
            : 0
        self.isLowLight = isoRatio >= 0.45 || self.exposureDurationSeconds >= 1.0 / 30.0
    }
}

public struct TimeLapseFrameTimestamp: Equatable, Sendable {
    public let seconds: Double

    public init(seconds: Double) {
        self.seconds = seconds
    }

    public var isValid: Bool {
        seconds.isFinite && seconds >= 0
    }
}

public enum TimeLapseFrameAcceptance: Equatable, Sendable {
    case accepted
    case rejectedInvalidTimestamp
    case rejectedBeforePreviousFrame
    case rejectedBeforeInterval
}

public struct TimeLapseFrameAcceptancePolicy: Equatable, Sendable {
    public let cadence: TimeLapseCadence

    public init(cadence: TimeLapseCadence) {
        self.cadence = cadence
    }

    public func evaluate(
        frame: TimeLapseFrameTimestamp,
        lastAcceptedFrame: TimeLapseFrameTimestamp? = nil
    ) -> TimeLapseFrameAcceptance {
        guard frame.isValid else {
            return .rejectedInvalidTimestamp
        }

        guard let lastAcceptedFrame else {
            return .accepted
        }

        guard lastAcceptedFrame.isValid else {
            return .rejectedInvalidTimestamp
        }

        let elapsed = frame.seconds - lastAcceptedFrame.seconds
        guard elapsed.isFinite else {
            return .rejectedInvalidTimestamp
        }
        guard elapsed >= 0 else {
            return .rejectedBeforePreviousFrame
        }
        return elapsed >= cadence.captureInterval ? .accepted : .rejectedBeforeInterval
    }
}

public struct TimeLapseRecordingReadback: Codable, Equatable, Sendable {
    public let captureDurationSeconds: Double
    public let selectedIntervalSeconds: Double
    public let playbackFrameRate: Double
    public let receivedFrameCount: Int
    public let acceptedFrameCount: Int
    public let droppedFrameCount: Int
    public let playbackDurationSeconds: Double

    public var outputDurationSeconds: Double {
        playbackDurationSeconds
    }

    public init(
        cadence: TimeLapseCadence,
        firstFrame: TimeLapseFrameTimestamp? = nil,
        lastFrame: TimeLapseFrameTimestamp? = nil,
        receivedFrameCount: Int,
        acceptedFrameCount: Int,
        droppedFrameCount: Int
    ) {
        let normalizedReceivedFrameCount = max(0, receivedFrameCount)
        let normalizedAcceptedFrameCount = min(
            max(0, acceptedFrameCount),
            normalizedReceivedFrameCount
        )
        let normalizedDroppedFrameCount = min(
            max(0, droppedFrameCount),
            normalizedReceivedFrameCount - normalizedAcceptedFrameCount
        )
        self.captureDurationSeconds = Self.captureDuration(
            firstFrame: firstFrame,
            lastFrame: lastFrame
        )
        self.selectedIntervalSeconds = cadence.captureInterval
        self.playbackFrameRate = cadence.playbackFrameRate
        self.receivedFrameCount = normalizedReceivedFrameCount
        self.acceptedFrameCount = normalizedAcceptedFrameCount
        self.droppedFrameCount = normalizedDroppedFrameCount
        self.playbackDurationSeconds = cadence.playbackDuration(
            forAcceptedFrameCount: normalizedAcceptedFrameCount
        )
    }

    private static func captureDuration(
        firstFrame: TimeLapseFrameTimestamp?,
        lastFrame: TimeLapseFrameTimestamp?
    ) -> Double {
        guard let firstFrame, firstFrame.isValid,
              let lastFrame, lastFrame.isValid,
              lastFrame.seconds >= firstFrame.seconds else {
            return 0
        }
        return lastFrame.seconds - firstFrame.seconds
    }
}

public enum TimeLapseRotationPolicy {
    public static func residualRotationDegrees(
        capture: Double,
        applied: Double,
        mirrored: Bool
    ) -> Double {
        CameraSourceToDisplayTransform(
            rotationDegrees: mirrored ? applied - capture : capture - applied,
            mirrorsHorizontally: false
        ).rotationDegrees
    }
}
