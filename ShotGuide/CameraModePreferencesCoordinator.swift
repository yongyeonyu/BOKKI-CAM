import Combine
import Foundation
import Observation

// RFC1231006: Own preference observation and its pending work independently
// of capture/session tasks. The controller supplies the live profile adapter.
@MainActor
final class CameraModePreferencesCoordinator {
    private let notificationCenter: NotificationCenter
    private var persistTask: Task<Void, Never>?
    private var defaultsSubscription: AnyCancellable?
    private var track: (@MainActor () -> Void)?
    private var persist: (@MainActor () -> Void)?
    private var generation: UInt64 = 0

    init(notificationCenter: NotificationCenter = .default) {
        self.notificationCenter = notificationCenter
    }

    deinit {
        persistTask?.cancel()
    }

    func start(
        tracking track: @escaping @MainActor () -> Void,
        persist: @escaping @MainActor () -> Void
    ) {
        stop()
        self.track = track
        self.persist = persist
        schedulePersist()
        observeChanges()
        defaultsSubscription = notificationCenter.publisher(for: UserDefaults.didChangeNotification)
            .debounce(for: .milliseconds(200), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.persist?() }
    }

    func stop() {
        generation &+= 1
        persistTask?.cancel()
        persistTask = nil
        defaultsSubscription?.cancel()
        defaultsSubscription = nil
        track = nil
        persist = nil
    }

    private func schedulePersist() {
        persistTask?.cancel()
        persistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            self?.persist?()
        }
    }

    /// Re-arm one-shot Observation after each change, retaining the existing
    /// 200 ms trailing debounce and independent defaults-notification stream.
    private func observeChanges() {
        let observedGeneration = generation
        withObservationTracking {
            track?()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.generation == observedGeneration else { return }
                self.schedulePersist()
                self.observeChanges()
            }
        }
    }
}
