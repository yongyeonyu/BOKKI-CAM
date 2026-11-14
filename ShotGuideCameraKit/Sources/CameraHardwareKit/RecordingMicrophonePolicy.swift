import Foundation

/// AUDIT1113 (C3): the one place that decides what a declined microphone means for a take.
///
/// Before, a declined (or restricted) microphone threw `microphoneDenied` at the start of every
/// video mode except time-lapse, so a user who said no to the microphone could not record video
/// at all. Now the take is recorded without audio, exactly as time-lapse already records
/// (`includeAudio == false` for that take only), and the user is told once at the start.
///
/// The user's stored settings are never changed by this: only the settings snapshot handed to
/// the capture service for this one take carries `includeAudio == false`.
public struct RecordingAudioPlan: Equatable, Sendable {
    /// The mode wants sound for this take (after the mode's own audio rule).
    public let audioPlanned: Bool
    /// The microphone permission after the (first-ever) system prompt.
    public let microphone: HardwareAuthorizationState

    public init(audioPlanned: Bool, microphone: HardwareAuthorizationState) {
        self.audioPlanned = audioPlanned
        self.microphone = microphone
    }

    /// The `includeAudio` value of this take's settings snapshot.
    public var recordsAudio: Bool { audioPlanned && microphone == .authorized }

    /// Sound was wanted but the microphone may not be used: a silent take was planned.
    public var silentBecauseMicrophoneUnavailable: Bool { audioPlanned && microphone != .authorized }

    /// Notice shown once, when the take starts.
    public var startNotice: String? {
        silentBecauseMicrophoneUnavailable ? RecordingMicrophonePolicy.microphoneUnavailableNotice : nil
    }

    /// Diagnostics fields for `recording_audio_plan`.
    public var diagnosticFields: [String: String] {
        [
            "audit": "AUDIT1113",
            "audio_planned": String(audioPlanned),
            "microphone": microphone.rawValue,
            "records_audio": String(recordsAudio),
            "silent_microphone_unavailable": String(silentBecauseMicrophoneUnavailable)
        ]
    }
}

public enum RecordingMicrophonePolicy {
    /// Shown at the start of a take recorded without sound because of the permission.
    public static let microphoneUnavailableNotice = "Recording without sound. Allow the microphone in Settings."
    /// AUDIT1113 (A4): shown when a take that had sound planned lost it (the route died mid-take).
    public static let microphoneStoppedNotice = "Video saved without sound. The microphone stopped."

    /// The plan for one take. `audioPlanned` is the mode's resolved audio inclusion; `microphone`
    /// is the answer of `CameraHardwareDiscovery.requestAuthorization(for: .audio)`, which shows
    /// the system prompt only while the permission is still undetermined.
    public static func plan(audioPlanned: Bool, microphone: HardwareAuthorizationState) -> RecordingAudioPlan {
        // Nothing to ask when the take has no sound (time-lapse): the permission does not matter.
        RecordingAudioPlan(audioPlanned: audioPlanned, microphone: audioPlanned ? microphone : .authorized)
    }

    /// Resolves the plan, asking for the permission only when the take wants sound.
    public static func resolve(
        audioPlanned: Bool,
        requestAuthorization: () async -> HardwareAuthorizationState
    ) async -> RecordingAudioPlan {
        guard audioPlanned else { return plan(audioPlanned: false, microphone: .authorized) }
        return plan(audioPlanned: true, microphone: await requestAuthorization())
    }

    /// Whether a readback must find an audio track. A take planned silent never requires one,
    /// whatever the mode's default is.
    public static func readbackRequiresAudio(plan: RecordingAudioPlan?, modeExpectsAudio: Bool) -> Bool {
        guard let plan else { return modeExpectsAudio }
        return modeExpectsAudio && plan.recordsAudio
    }

    /// The notice for a finished take, so that a recording gets at most one sound notice: the
    /// permission notice at the start, or the "microphone stopped" notice at the end, never both.
    public static func stopNotice(plan: RecordingAudioPlan?, savedWithoutAudio: Bool) -> String? {
        guard savedWithoutAudio else { return nil }
        if plan?.silentBecauseMicrophoneUnavailable == true { return nil }
        return microphoneStoppedNotice
    }
}
