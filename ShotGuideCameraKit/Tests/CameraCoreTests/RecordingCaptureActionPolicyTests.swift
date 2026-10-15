import CameraCore
import Testing

struct RecordingCaptureActionPolicyTests {
    @Test func liveRecordingAlwaysAcceptsStopInsteadOfAnotherStart() {
        for video in [false, true] {
            #expect(RecordingCaptureActionPolicy.action(phase: .recording, isVideoMode: video,
                lifecycleActive: true, restartAlreadyQueued: false) == .stop)
        }
    }
    @Test func aSecondTapCancelsAnUncommittedStart() {
        #expect(RecordingCaptureActionPolicy.action(phase: .starting, isVideoMode: true,
            lifecycleActive: true, restartAlreadyQueued: false) == .cancelStart)
    }
    @Test func finishingRetainsOnlyOneExplicitVideoRestart() {
        #expect(RecordingCaptureActionPolicy.action(phase: .finishing, isVideoMode: true,
            lifecycleActive: true, restartAlreadyQueued: false) == .queueRestart)
        #expect(RecordingCaptureActionPolicy.action(phase: .finishing, isVideoMode: true,
            lifecycleActive: true, restartAlreadyQueued: true) == .ignore)
        #expect(RecordingCaptureActionPolicy.action(phase: .finishing, isVideoMode: false,
            lifecycleActive: true, restartAlreadyQueued: false) == .ignore)
    }
    @Test func backgroundActionsMayStopButCannotCreateOrRestartATake() {
        for phase in [RecordingControlPhase.idle, .finishing] {
            #expect(RecordingCaptureActionPolicy.action(phase: phase, isVideoMode: true,
                lifecycleActive: false, restartAlreadyQueued: false) == .ignore)
        }
        #expect(RecordingCaptureActionPolicy.action(phase: .recording, isVideoMode: true,
            lifecycleActive: false, restartAlreadyQueued: false) == .stop)
        #expect(RecordingCaptureActionPolicy.action(phase: .starting, isVideoMode: true,
            lifecycleActive: false, restartAlreadyQueued: false) == .cancelStart)
    }
    @Test func videoNeverInstallsPhotoLongPressAndHeldQuickTakeCanStillEnd() {
        for phase in [RecordingControlPhase.idle, .starting, .recording, .finishing] {
            #expect(!RecordingCaptureActionPolicy.enablesQuickTakeGesture(isPhotoMode: false,
                supported: true, phase: phase))
        }
        #expect(RecordingCaptureActionPolicy.enablesQuickTakeGesture(isPhotoMode: true,
            supported: true, phase: .idle))
        #expect(RecordingCaptureActionPolicy.enablesQuickTakeGesture(isPhotoMode: true,
            supported: true, phase: .recording, gestureAlreadyActive: true))
        #expect(!RecordingCaptureActionPolicy.enablesQuickTakeGesture(isPhotoMode: true,
            supported: false, phase: .idle))
    }
}
