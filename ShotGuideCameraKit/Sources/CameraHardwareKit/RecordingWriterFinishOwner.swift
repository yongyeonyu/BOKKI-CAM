@preconcurrency import AVFoundation
import CameraCore
import Foundation

/// RECSP1015A: a narrow owner for AVAssetWriter's non-Sendable finish API.
/// Construct only after sample queues have drained and inputs are marked finished.
/// No append/configuration is allowed here; callbacks retain the writers until
/// completion, and the deadline may preserve/cancel an unfinished output.
public final class RecordingWriterFinishOwner: @unchecked Sendable {
    /// RVWAP1015A: failed finalization must keep the take bytes before cancel
    /// can unlink them. A failed preservation leaves the writer/output intact.
    @discardableResult
    public static func cancelPreservingOutput(_ writer: AVAssetWriter?) -> Bool {
        guard let writer else { return true }
        guard writer.status == .writing || writer.status == .unknown else { return true }
        guard CaptureCallbackDeadline.preserveIncompleteOutput(at: writer.outputURL) else { return false }
        writer.cancelWriting()
        return true
    }

    private let writers: [AVAssetWriter]

    public init(writers: [AVAssetWriter]) { self.writers = writers }

    public func finish() async -> Bool {
        let signalled = await CaptureCallbackDeadline.value(
            timeout: CaptureCallbackDeadline.writerTimeout, timeoutValue: false,
            onTimeout: { [self] in
                for writer in writers where writer.status == .writing {
                    if CaptureCallbackDeadline.preserveIncompleteOutput(at: writer.outputURL) {
                        writer.cancelWriting()
                    }
                }
            }) { [self] completion in
                let group = DispatchGroup()
                for writer in writers {
                    group.enter()
                    writer.finishWriting { [self] in
                        withExtendedLifetime(self) { group.leave() }
                    }
                }
                group.notify(queue: .global(qos: .userInitiated)) { completion(true) }
            }
        return signalled || writers.allSatisfy { $0.status == .completed }
    }
}
