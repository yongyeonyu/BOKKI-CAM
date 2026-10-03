#if os(iOS)
@preconcurrency import AVFoundation
import os

/// PRVCRS1003: UI issues requests; the capture-service executor applies them.
/// The revision makes queued requests harmless after dismantle or another bind.
public final class SingleCameraNativePreviewBinding: @unchecked Sendable {
    public struct Request: @unchecked Sendable {
        public let revision: UInt64
        public let session: AVCaptureSession?
    }

    public enum Outcome: String, Equatable, Sendable {
        case attached
        case unchanged
        case detached
        case superseded
        case retiredSession
        case notReady

        public var isBound: Bool { self == .attached || self == .unchanged }
    }

    public let layer: AVCaptureVideoPreviewLayer
    private let revision = OSAllocatedUnfairLock(initialState: UInt64(0))

    public init(layer: AVCaptureVideoPreviewLayer) {
        self.layer = layer
    }

    /// Does not touch AVFoundation, so requesting/cancelling never waits for a graph.
    public func request(session: AVCaptureSession?) -> Request {
        revision.withLock { value in
            value &+= 1
            return Request(revision: value, session: session)
        }
    }

    public func isCurrent(_ request: Request) -> Bool {
        revision.withLock { $0 == request.revision }
    }
}
#endif
