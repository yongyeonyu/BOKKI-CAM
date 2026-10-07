import Observation

/// RFC0171006: finalization drains independently of graph/startup cancellation.
/// The caller supplies its platform's background-task identifier and API calls.
@MainActor
@Observable
public final class RecordingFinalizationTaskCoordinator<BackgroundTaskIdentifier: Equatable> {
    public var pendingTask: Task<Void, Never>?
    public private(set) var backgroundTaskIdentifier: BackgroundTaskIdentifier
    private let invalidBackgroundTaskIdentifier: BackgroundTaskIdentifier

    public init(invalidBackgroundTaskIdentifier: BackgroundTaskIdentifier) {
        self.invalidBackgroundTaskIdentifier = invalidBackgroundTaskIdentifier
        backgroundTaskIdentifier = invalidBackgroundTaskIdentifier
    }

    public func beginBackgroundTask(using begin: () -> BackgroundTaskIdentifier) {
        guard backgroundTaskIdentifier == invalidBackgroundTaskIdentifier else { return }
        backgroundTaskIdentifier = begin()
    }

    public func endBackgroundTask(using end: (BackgroundTaskIdentifier) -> Void) {
        guard backgroundTaskIdentifier != invalidBackgroundTaskIdentifier else { return }
        let identifier = backgroundTaskIdentifier
        backgroundTaskIdentifier = invalidBackgroundTaskIdentifier
        end(identifier)
    }

    // No deinit cancellation: releasing a Task handle must not abort the
    // caller's ongoing movie finish, durable staging, or retained shutdown drain.
}
