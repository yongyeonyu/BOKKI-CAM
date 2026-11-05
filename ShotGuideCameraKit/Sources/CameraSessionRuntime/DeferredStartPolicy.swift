import Foundation

public enum DeferredStartOutputKind: String, CaseIterable, Equatable, Hashable, Sendable {
    case photo
    case movie
    case metadata
    case audio
    case videoData = "video_data"
    case depthData = "depth_data"
}

public struct DeferredStartPolicyDecision: Equatable, Sendable {
    public let automaticallyRunsDeferredStart: Bool
    public let manualDeferredStartSupported: Bool
    public let deferredOutputs: Set<DeferredStartOutputKind>

    public init(
        automaticallyRunsDeferredStart: Bool,
        manualDeferredStartSupported: Bool,
        deferredOutputs: Set<DeferredStartOutputKind>
    ) {
        self.automaticallyRunsDeferredStart = automaticallyRunsDeferredStart
        self.manualDeferredStartSupported = manualDeferredStartSupported
        self.deferredOutputs = deferredOutputs
    }

    public func defers(_ output: DeferredStartOutputKind) -> Bool {
        deferredOutputs.contains(output)
    }
}

public enum DeferredStartPolicy {
    public static func resolve(
        hasVideoDataConsumer: Bool,
        manualDeferredStartSupported: Bool
    ) -> DeferredStartPolicyDecision {
        // CRTFX1015A: the audio meter and frame writers require a negotiated
        // audio stream at startup. A video consumer must not defer its audio.
        // APICAM1105: deferring on a native preview too did not start sooner on iPhone 11 Pro
        // (1553, 2056, 1908 ms against 1574, 1553, 1555 ms), so it stays immediate.
        let deferredOutputs: Set<DeferredStartOutputKind> = hasVideoDataConsumer
            ? [.photo, .movie, .metadata]
            : []
        return DeferredStartPolicyDecision(
            automaticallyRunsDeferredStart: hasVideoDataConsumer || !manualDeferredStartSupported,
            manualDeferredStartSupported: manualDeferredStartSupported,
            deferredOutputs: deferredOutputs
        )
    }
}
