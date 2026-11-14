import Foundation

/// RECSP1015A: Missing/duplicate platform callbacks cannot hold capture forever.
/// Caller cancellation does not abandon durable finalization callback ownership.
public enum CaptureCallbackDeadline {
    public static let writerTimeout: TimeInterval = 30

    public static func value<Value: Sendable>(
        timeout: TimeInterval, timeoutValue: Value,
        onTimeout: @escaping @Sendable () -> Void = {},
        begin: @Sendable (@escaping @Sendable (Value) -> Void) -> Void
    ) async -> Value {
        await withCheckedContinuation { continuation in
            let gate = CompletionGate(continuation, onTimeout: onTimeout)
            let timer = DispatchWorkItem { gate.resolve(timeoutValue, timedOut: true) }
            gate.install(timer)
            let interval = timeout.isFinite ? max(0, timeout) : writerTimeout
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + interval, execute: timer)
            begin { value in gate.resolve(value) }
        }
    }

    /// Keep the bytes of this take before AVAssetWriter cancellation can unlink
    /// its output. Only an abandoned take creates this recovery file; never overwrite it.
    public static func preserveIncompleteOutput(at url: URL) -> Bool {
        preservedIncompleteOutput(at: url) != nil
    }

    /// AUDIT1113: naming/location contract for an abandoned take, for launch-time adoption.
    /// The recovery file is a hard link in the SAME directory as the writer output, named
    /// `<output stem>.unfinished-<UUID>.<output extension>` (e.g.
    /// `ShotGuide-<id>.unfinished-<UUID>.mov`, `front.segment-0000.unfinished-<UUID>.mov`).
    /// Its content is either a complete movie (the writer was finished after the recorder
    /// gave up) or a fragmented movie that plays up to its last complete fragment; validate it
    /// with `AVURLAsset` before adopting. The same inode may still be reachable under the
    /// writer's original name (a `.failed` writer does not unlink it), so de-duplicate by
    /// `URLResourceKey.fileResourceIdentifierKey`.
    public static let incompleteOutputMarker = "unfinished-"

    /// AUDIT1113: whether `url` follows the recovery naming contract above.
    public static func isIncompleteOutputRecovery(_ url: URL) -> Bool {
        let stemExtension = url.deletingPathExtension().pathExtension
        guard stemExtension.hasPrefix(incompleteOutputMarker) else { return false }
        return UUID(uuidString: String(stemExtension.dropFirst(incompleteOutputMarker.count))) != nil
    }

    /// AUDIT1113: as `preserveIncompleteOutput`, returning the recovery URL.
    public static func preservedIncompleteOutput(at url: URL) -> URL? {
        var recovery = url.deletingPathExtension()
            .appendingPathExtension("\(incompleteOutputMarker)\(UUID().uuidString)")
        if !url.pathExtension.isEmpty { recovery = recovery.appendingPathExtension(url.pathExtension) }
        do { try FileManager.default.linkItem(at: url, to: recovery); return recovery }
        catch { return nil } // Leave the original and writer intact if preservation fails.
    }
}

private final class CompletionGate<Value: Sendable>: @unchecked Sendable {
    // All mutable state, including the non-Sendable timer, is lock-owned.
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?
    private var timer: DispatchWorkItem?
    private var onTimeout: (@Sendable () -> Void)?

    init(_ continuation: CheckedContinuation<Value, Never>, onTimeout: @escaping @Sendable () -> Void) {
        self.continuation = continuation
        self.onTimeout = onTimeout
    }

    func install(_ timer: DispatchWorkItem) { lock.lock(); self.timer = timer; lock.unlock() }

    func resolve(_ value: Value, timedOut: Bool = false) {
        lock.lock()
        guard let continuation else { lock.unlock(); return }
        self.continuation = nil
        let timer = self.timer
        self.timer = nil
        let cleanup = timedOut ? onTimeout : nil
        // Release writer captures immediately on normal completion, rather
        // than retaining them until the cancelled timer's deadline elapses.
        onTimeout = nil
        lock.unlock()
        timer?.cancel()
        cleanup?()
        continuation.resume(returning: value)
    }
}
