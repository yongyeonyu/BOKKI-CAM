/// AUDIT1113 (A4, review A6/A7): Multi Camera and Dual Aspect write one movie per side. A failure on
/// one side must not cost the other side, and a step after both movies are finished must not cost
/// either of them.
public enum DualCaptureSideDeliveryPolicy {
    /// How a side ended, read from its writer after the append queues drained.
    public enum SideState: Equatable, Sendable {
        /// No append failure on this side.
        case healthy
        /// The recorder stopped appending to this side (a frame it could not convert or append),
        /// but the writer itself is still writing: it is finished normally and ends early.
        case stoppedWriterWriting
        /// AVAssetWriter failed. Its file is fragmented (`RecordingMovieFragments`) and plays up to
        /// its last complete fragment; that part is re-muxed into an ordinary movie.
        case writerFailed
    }

    /// What finish() does with one side.
    public enum SideAction: Equatable, Sendable {
        case finishNormally
        case finishEarly
        case salvageFragments
    }

    public static func action(for state: SideState) -> SideAction {
        switch state {
        case .healthy: .finishNormally
        case .stoppedWriterWriting: .finishEarly
        case .writerFailed: .salvageFragments
        }
    }

    public enum TakeOutcome: Equatable, Sendable {
        /// Both movies exist. `partial` names the sides that end early.
        case bothSides(partialFront: Bool, partialBack: Bool)
        /// Only one movie could be kept; the other side is reported missing.
        case oneSide(keptFront: Bool)
        /// Neither side has a playable movie.
        case none
    }

    /// `playable`: the side's finished (or salvaged) movie exists and has at least one video frame.
    public static func outcome(
        front: SideState, frontPlayable: Bool,
        back: SideState, backPlayable: Bool
    ) -> TakeOutcome {
        switch (frontPlayable, backPlayable) {
        case (true, true): .bothSides(partialFront: front != .healthy, partialBack: back != .healthy)
        case (true, false): .oneSide(keptFront: true)
        case (false, true): .oneSide(keptFront: false)
        case (false, false): .none
        }
    }

    /// Audio-to-video alignment (movie tail trim, WAV stem trim) runs after both movies are
    /// finished; when it fails the take is delivered un-aligned with a diagnostic.
    public static func alignmentFailureKeepsTake() -> Bool { true }
}
