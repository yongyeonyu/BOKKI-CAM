import Foundation
import VideoModes

// REPRIV2-1112: bookkeeping state of CameraCaptureController that two or more of its extension
// files share. Each type keeps its fields private and exposes only the operations those files
// perform, so the controller's own surface no longer carries the raw fields. The controller
// stores every one of these `@ObservationIgnored`, exactly as the fields were stored before.

/// UXSTA1024K: clocks of the current camera start attempt and of its failure window.
struct CameraStartAttemptClock {
    /// Instant of the `camera_start_requested` row. The plan judges "the user sees a state within
    /// 1.5s" from the request, so every publish reports its distance from this instant; without it
    /// only the distance from the first failure is known and the criterion cannot be checked.
    private(set) var requestedAt: ContinuousClock.Instant?
    /// First instant of the current start failure, used to prove the 6s budget in the log.
    private(set) var failureBeganAt: ContinuousClock.Instant?
    /// Time already spent inside the retry budget for the current start attempt.
    private var retrySpent: Duration = .zero

    /// Only the first request of a failure window starts the request clock. Retries reuse it,
    /// otherwise the "≤6s to the retry button" number would reset every 500ms.
    mutating func markRequestedUnlessFailing() {
        if failureBeganAt == nil { requestedAt = ContinuousClock.now }
    }

    /// Opens the failure window at `instant` with an empty retry budget.
    mutating func beginFailureWindow(at instant: ContinuousClock.Instant) {
        failureBeganAt = instant
        retrySpent = .zero
    }

    mutating func recordRetrySpent(_ spent: Duration) {
        retrySpent = spent
    }

    /// Closes the failure window and empties the retry budget. The request instant is kept.
    mutating func clearFailureWindow() {
        failureBeganAt = nil
        retrySpent = .zero
    }
}

/// NOTICE1030: what the top-centre status pill and its sources remember between notices.
struct CameraUserNoticeLedger {
    private var statusToken = 0
    private var externalNoticeObserver: NSObjectProtocol?
    private var lastThermalNoticeState = "nominal"
    private var lastAirPodsRouteConnected: Bool?

    /// Token of the notice being shown now; a later notice makes every earlier token stale.
    mutating func nextStatusToken() -> Int {
        statusToken &+= 1
        return statusToken
    }

    func isCurrentStatusToken(_ token: Int) -> Bool {
        statusToken == token
    }

    var isObservingExternalNotices: Bool { externalNoticeObserver != nil }

    mutating func keepExternalNoticeObserver(_ observer: NSObjectProtocol) {
        externalNoticeObserver = observer
    }

    /// Records the thermal state. Returns the previous state when it changed, nil when it did not.
    mutating func recordThermalState(_ state: String) -> String? {
        guard state != lastThermalNoticeState else { return nil }
        let previous = lastThermalNoticeState
        lastThermalNoticeState = state
        return previous
    }

    /// Records whether AirPods are on the audio route. True only when an earlier reading exists
    /// and differs, so the first reading after launch is not announced.
    mutating func recordAirPodsRoute(connected: Bool) -> Bool {
        defer { lastAirPodsRouteConnected = connected }
        guard let previous = lastAirPodsRouteConnected, previous != connected else { return false }
        return true
    }
}

/// ACTMODE1024: heat debounce for the Action stabilization rung, with the notification token and
/// the timer that feed it.
struct StabilizationThermalWatch {
    private var observer: NSObjectProtocol?
    private var thermalGuard = VideoStabilizationThermalGuard()
    /// `thermalStateDidChangeNotification` fires at most twice on the way up (serious, critical),
    /// but the guard needs three consecutive hot samples. This cadence is what makes the guard
    /// reachable at all.
    private var timer: Timer?

    var isObserving: Bool { observer != nil }
    var isTimerRunning: Bool { timer != nil }
    var band: VideoStabilizationThermalBand { thermalGuard.band }

    mutating func keepObserver(_ observer: NSObjectProtocol) {
        self.observer = observer
    }

    mutating func invalidateTimer() {
        timer?.invalidate()
        timer = nil
    }

    mutating func keepTimer(_ timer: Timer) {
        self.timer = timer
    }

    /// Feeds one sample to the guard. True when the debounced band changed.
    mutating func observe(_ observed: VideoStabilizationThermalBand, at uptime: TimeInterval) -> Bool {
        thermalGuard.observe(observed, at: uptime)
    }

    /// Removes the notification observer and stops the timer. The token is cleared, or the next
    /// session's start guard returns early and no monitoring is ever registered again.
    mutating func tearDown() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        timer?.invalidate()
        timer = nil
    }
}
