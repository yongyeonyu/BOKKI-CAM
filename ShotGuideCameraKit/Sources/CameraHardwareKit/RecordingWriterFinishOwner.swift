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
    /// AUDIT1113: the writers are fragmented (`RecordingMovieFragments`), so the hard link
    /// made here plays up to the last complete fragment. A `.failed` writer is never
    /// cancelled (that is a no-op for it anyway); its bytes get the same recovery name so a
    /// later adoption step finds every abandoned take by one contract
    /// (`CaptureCallbackDeadline.preserveIncompleteOutput`). A completed writer is untouched.
    @discardableResult
    public static func cancelPreservingOutput(_ writer: AVAssetWriter?) -> Bool {
        preservedOutput(cancelling: writer) != nil || writer.map { !needsPreservation($0) } ?? true
    }

    /// AUDIT1113: as `cancelPreservingOutput`, returning the recovery file when one was made.
    @discardableResult
    public static func preservedOutput(cancelling writer: AVAssetWriter?) -> URL? {
        guard let writer, needsPreservation(writer) else { return nil }
        guard let recovery = CaptureCallbackDeadline.preservedIncompleteOutput(at: writer.outputURL) else { return nil }
        if writer.status == .writing || writer.status == .unknown { writer.cancelWriting() }
        return recovery
    }

    /// AUDIT1113: the recorder, not AVAssetWriter, gave up on this take (its own backlog or
    /// pacing limit, a missing required stream, a cancelled finish task). A writer still in
    /// `.writing` is finished, so the bytes become an ordinary complete movie, and then handed
    /// off under the recovery name; the original name is removed as `cancelWriting` would
    /// have done, so callers see the same files as before. A writer that is already
    /// `.failed`, or whose finish fails or times out, falls back to `preservedOutput`.
    /// Whether the take is REPORTED as failed stays with the caller.
    /// Call only after every append to this writer has returned and no new one can start.
    public static func finishPreservingOutput(_ writer: AVAssetWriter?) async -> URL? {
        guard let writer else { return nil }
        guard writer.status == .writing else { return preservedOutput(cancelling: writer) }
        writer.inputs.forEach { $0.markAsFinished() }
        _ = await RecordingWriterFinishOwner(writers: [writer]).finish()
        guard writer.status == .completed else {
            // A timed-out finish was already preserved and cancelled by the deadline.
            return writer.status == .cancelled ? nil : preservedOutput(cancelling: writer)
        }
        guard let recovery = CaptureCallbackDeadline.preservedIncompleteOutput(at: writer.outputURL) else {
            return nil // The complete movie stays under its original name.
        }
        try? FileManager.default.removeItem(at: writer.outputURL)
        return recovery
    }

    private static func needsPreservation(_ writer: AVAssetWriter) -> Bool {
        writer.status == .writing || writer.status == .unknown || writer.status == .failed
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
