import CameraCore
import CameraHardwareKit
import Testing

/// AUDIT1113 (C3): a declined microphone records video without sound instead of blocking it.
struct RecordingMicrophonePolicyTests {
    @Test(arguments: [HardwareAuthorizationState.denied, .restricted, .unavailable])
    func declinedMicrophoneProceedsSilent(_ microphone: HardwareAuthorizationState) {
        let plan = RecordingMicrophonePolicy.plan(audioPlanned: true, microphone: microphone)
        #expect(!plan.recordsAudio)
        #expect(plan.silentBecauseMicrophoneUnavailable)
        #expect(plan.startNotice == "Recording without sound. Allow the microphone in Settings.")
    }

    @Test func grantedMicrophoneRecordsSoundWithoutNotice() {
        let plan = RecordingMicrophonePolicy.plan(audioPlanned: true, microphone: .authorized)
        #expect(plan.recordsAudio)
        #expect(!plan.silentBecauseMicrophoneUnavailable)
        #expect(plan.startNotice == nil)
    }

    @Test func firstRequestStillAsksAndOnlyANegativeAnswerSilences() async {
        var asked = 0
        let granted = await RecordingMicrophonePolicy.resolve(audioPlanned: true) {
            asked += 1
            return .authorized
        }
        #expect(granted.recordsAudio)
        let declined = await RecordingMicrophonePolicy.resolve(audioPlanned: true) {
            asked += 1
            return .denied
        }
        #expect(declined.silentBecauseMicrophoneUnavailable)
        #expect(asked == 2)
    }

    @Test func timeLapseNeverAsksAndIsNotASilentTake() async {
        var asked = false
        let plan = await RecordingMicrophonePolicy.resolve(audioPlanned: false) {
            asked = true
            return .denied
        }
        #expect(!asked)
        #expect(!plan.recordsAudio)
        #expect(!plan.silentBecauseMicrophoneUnavailable)
        #expect(plan.startNotice == nil)
        #expect(RecordingMicrophonePolicy.plan(audioPlanned: false, microphone: .denied) == plan)
    }

    /// Told once per take: the start notice for a planned silent take, never also the A4 notice.
    @Test func exactlyOneSoundNoticePerTake() {
        let silent = RecordingMicrophonePolicy.plan(audioPlanned: true, microphone: .denied)
        let notices = [silent.startNotice,
                       RecordingMicrophonePolicy.stopNotice(plan: silent, savedWithoutAudio: true)].compactMap { $0 }
        #expect(notices == [RecordingMicrophonePolicy.microphoneUnavailableNotice])

        let granted = RecordingMicrophonePolicy.plan(audioPlanned: true, microphone: .authorized)
        #expect(granted.startNotice == nil)
        #expect(RecordingMicrophonePolicy.stopNotice(plan: granted, savedWithoutAudio: true)
            == "Video saved without sound. The microphone stopped.")
        #expect(RecordingMicrophonePolicy.stopNotice(plan: granted, savedWithoutAudio: false) == nil)
        // A caller without a plan (probes) keeps the A4 behaviour.
        #expect(RecordingMicrophonePolicy.stopNotice(plan: nil, savedWithoutAudio: true)
            == RecordingMicrophonePolicy.microphoneStoppedNotice)
    }

    @Test func readbackDoesNotRequireAudioForAPlannedSilentTake() {
        let silent = RecordingMicrophonePolicy.plan(audioPlanned: true, microphone: .denied)
        let granted = RecordingMicrophonePolicy.plan(audioPlanned: true, microphone: .authorized)
        #expect(!RecordingMicrophonePolicy.readbackRequiresAudio(plan: silent, modeExpectsAudio: true))
        #expect(RecordingMicrophonePolicy.readbackRequiresAudio(plan: granted, modeExpectsAudio: true))
        #expect(!RecordingMicrophonePolicy.readbackRequiresAudio(plan: granted, modeExpectsAudio: false))
        #expect(RecordingMicrophonePolicy.readbackRequiresAudio(plan: nil, modeExpectsAudio: true))
    }

    /// The writer-side acceptance (A4) treats the planned silent take as complete, not as a
    /// "microphone stopped" silent take, because the take's settings carry `includeAudio == false`.
    @Test func plannedSilentTakeIsCompleteForTheWriter() {
        let silent = RecordingMicrophonePolicy.plan(audioPlanned: true, microphone: .denied)
        #expect(RecordingTakeAcceptancePolicy.outcome(
            writtenVideoFrames: 300, writtenAudioSamples: 0, audioRequested: silent.recordsAudio) == .complete)
    }
}
