import CameraContracts

public struct TimeLapseCadence: Equatable, Sendable {
    public let captureInterval: Double
    public let playbackFrameRate: Double
    public init(captureInterval: Double, playbackFrameRate: Double = 30) {
        self.captureInterval = [0.5, 1, 2, 5, 10].contains(captureInterval)
            ? captureInterval
            : 0.5
        self.playbackFrameRate = max(1, playbackFrameRate)
    }

}

public struct TimeLapseFrameTimestamp: Equatable, Sendable {
    public let seconds: Double

    public init(seconds: Double) {
        self.seconds = seconds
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
        guard frame.seconds.isFinite, frame.seconds >= 0 else {
            return .rejectedInvalidTimestamp
        }

        guard let lastAcceptedFrame else {
            return .accepted
        }

        guard lastAcceptedFrame.seconds.isFinite, lastAcceptedFrame.seconds >= 0 else {
            return .rejectedInvalidTimestamp
        }

        let elapsed = frame.seconds - lastAcceptedFrame.seconds
        guard elapsed >= 0 else {
            return .rejectedBeforePreviousFrame
        }
        return elapsed >= cadence.captureInterval ? .accepted : .rejectedBeforeInterval
    }
}
