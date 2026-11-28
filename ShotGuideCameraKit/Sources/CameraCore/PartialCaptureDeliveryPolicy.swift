import Foundation

// AUDIT1113 (A4/D4): one bad part of a capture must not throw away the parts that were captured.
// These are the platform-neutral rules; the recorders and the controller apply them.

/// AUDIT1113 (D4): `AVError.mediaServicesWereReset` (AVError.h: `AVErrorMediaServicesWereReset = -11819`).
/// The media server restarted under the app; the camera graph comes back by itself
/// (`recoverFromRuntimeError` → `recoverCameraGraph(source: "media_services_reset")`).
public enum MediaServicesResetPolicy {
    public static let avFoundationErrorDomain = "AVFoundationErrorDomain"
    public static let mediaServicesWereResetCode = -11819

    public static func isMediaServicesReset(domain: String?, code: Int?) -> Bool {
        domain == avFoundationErrorDomain && code == mediaServicesWereResetCode
    }

    public static func isMediaServicesReset(_ error: Error?) -> Bool {
        guard let error else { return false }
        let nsError = error as NSError
        if isMediaServicesReset(domain: nsError.domain, code: nsError.code) { return true }
        return (nsError.userInfo[NSUnderlyingErrorKey] as? NSError).map {
            isMediaServicesReset(domain: $0.domain, code: $0.code)
        } ?? false
    }

    public enum Presentation: Equatable, Sendable {
        /// The short status pill (`publishDiagnosticsStatus`).
        case notice
        /// The blocking error alert (`publishError`).
        case alert
    }

    /// The app recovers from a reset on its own, so the user gets the status pill, not an alert.
    public static func runtimeErrorPresentation(isMediaServicesReset: Bool) -> Presentation {
        isMediaServicesReset ? .notice : .alert
    }

    public enum PhotoFailureAction: Equatable, Sendable {
        /// Wait for the graph to come back, then take the same shot once more.
        case retryAfterRecovery
        /// Say in the status pill that the camera restarted and this shot was not saved.
        case notice
        /// Any other failure keeps today's alert.
        case alert
    }

    /// A shot that was never exposed did not happen yet, so it is taken again ONCE. A shot whose
    /// exposure already happened is not repeated (it would be a different picture), and a retry
    /// that fails again is reported, not retried. No other error is retried.
    public static func photoFailureAction(
        isMediaServicesReset: Bool,
        wasExposed: Bool,
        isRetry: Bool
    ) -> PhotoFailureAction {
        guard isMediaServicesReset else { return .alert }
        return wasExposed || isRetry ? .notice : .retryAfterRecovery
    }

    /// NEXT1128 (user decision 11/29): how many times one Multi Photo take is taken again after a reset.
    /// On iPhone 11 Pro the camera service crashed twice in a row during a take with a cinema effect on.
    public static let multiPhotoRetryLimit = 2

    /// Multi Photo: the lenses whose delegate failed with a reset are taken again after the session
    /// is restarted, at most `multiPhotoRetryLimit` times a take. Other lens errors are not retried.
    public static func rolesToRetry<Role: Hashable>(
        failures: [(role: Role, isMediaServicesReset: Bool)],
        retriesUsed: Int
    ) -> [Role] {
        guard retriesUsed < multiPhotoRetryLimit else { return [] }
        var seen = Set<Role>()
        return failures.compactMap { failure in
            failure.isMediaServicesReset && seen.insert(failure.role).inserted ? failure.role : nil
        }
    }
}

/// AUDIT1113 (A4): what makes an app-writer video take (Horizon, shared-writer 4K60/crop, live LUT,
/// the Horizon "original" companion) a saved take.
public enum RecordingTakeAcceptancePolicy {
    public enum Outcome: Equatable, Sendable {
        /// Video and (when requested) audio.
        case complete
        /// Video was written but no audio sample arrived (microphone route died, input never
        /// started). The movie is kept and saved without sound.
        case silent
        /// No video frame was written: there is nothing to play, so this is the only failed take.
        case failedNoVideo
    }

    public static func outcome(
        writtenVideoFrames: Int,
        writtenAudioSamples: Int,
        audioRequested: Bool
    ) -> Outcome {
        guard writtenVideoFrames > 0 else { return .failedNoVideo }
        return audioRequested && writtenAudioSamples == 0 ? .silent : .complete
    }

    /// A source gap longer than the pacing limit is kept as a gap in the movie (the player holds
    /// the last frame); it is a diagnostic, not a failure.
    public static func sourceGapFailsTake(gapSeconds: Double) -> Bool { false }
}

/// AUDIT1113 (A4, review A10): a photo whose bytes arrive after the shot was already ended.
public enum LatePhotoDeliveryPolicy {
    public enum EndReason: String, Equatable, Sendable {
        /// The 30 s processing deadline passed (`photoCaptureTimedOut`).
        case timedOut = "timed_out"
        /// The capture graph was reset while the photo was in flight.
        case graphReset = "graph_reset"
        /// The capture task was cancelled by the app (mode change, controller teardown).
        case taskCancelled = "task_cancelled"
        /// The user explicitly cancelled this one shot. (No control does this today.)
        case userCancelled = "user_cancelled"
    }

    /// Bytes the camera delivered are saved unless the user asked for that shot not to be kept.
    public static func savesLateDelivery(endReason: EndReason, hasPhotoData: Bool) -> Bool {
        hasPhotoData && endReason != .userCancelled
    }
}
