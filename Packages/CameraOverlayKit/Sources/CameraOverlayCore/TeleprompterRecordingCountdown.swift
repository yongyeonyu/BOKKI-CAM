import Foundation

/// FINREV1003: cancellable monotonic countdown independent of the camera backend.
@MainActor
public enum TeleprompterRecordingCountdown {
    public static func run(
        isCurrent: () -> Bool,
        present: (Int) -> Void,
        now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        sleep: (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) async throws {
        let deadline = now() + 3
        for value in stride(from: 3, through: 1, by: -1) {
            try Task.checkCancellation()
            guard isCurrent() else { throw CancellationError() }
            present(value)
            let delay = max(0, deadline - Double(value - 1) - now())
            if delay > 0 { try await sleep(delay) }
        }
        try Task.checkCancellation()
        guard isCurrent() else { throw CancellationError() }
        // The caller clears the last number when the backend commits or fails.
    }
}
