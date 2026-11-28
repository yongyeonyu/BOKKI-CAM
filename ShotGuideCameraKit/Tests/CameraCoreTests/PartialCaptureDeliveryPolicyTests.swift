import CameraCore
import Foundation
import Testing

/// AUDIT1113 (A4/D4): what is kept when part of a capture fails.
struct PartialCaptureDeliveryPolicyTests {
    // MARK: Horizon / shared-writer video

    @Test func takeWithVideoAndAudioIsComplete() {
        #expect(RecordingTakeAcceptancePolicy.outcome(writtenVideoFrames: 300, writtenAudioSamples: 470, audioRequested: true) == .complete)
    }

    @Test func takeWithVideoButNoAudioIsASavedSilentTake() {
        #expect(RecordingTakeAcceptancePolicy.outcome(writtenVideoFrames: 300, writtenAudioSamples: 0, audioRequested: true) == .silent)
    }

    @Test func takeWithoutRequestedAudioIsComplete() {
        #expect(RecordingTakeAcceptancePolicy.outcome(writtenVideoFrames: 1, writtenAudioSamples: 0, audioRequested: false) == .complete)
    }

    @Test func onlyATakeWithoutVideoFails() {
        #expect(RecordingTakeAcceptancePolicy.outcome(writtenVideoFrames: 0, writtenAudioSamples: 470, audioRequested: true) == .failedNoVideo)
        #expect(RecordingTakeAcceptancePolicy.outcome(writtenVideoFrames: 0, writtenAudioSamples: 0, audioRequested: false) == .failedNoVideo)
    }

    @Test func sourceGapNeverFailsTheTake() {
        #expect(!RecordingTakeAcceptancePolicy.sourceGapFailsTake(gapSeconds: 1.5))
        #expect(!RecordingTakeAcceptancePolicy.sourceGapFailsTake(gapSeconds: 30))
    }

    @Test func pacingKeepsALongGapInsteadOfInvalidatingTheTake() throws {
        var pacing = try #require(RegularVideoFramePacing(frameRate: 30))
        let first = pacing.plan(sourceSeconds: 10)
        #expect(first == .emit(repeatedStart: 10, repeatedCount: 0, current: 10))
        guard case .resume(let gap, let current) = pacing.plan(sourceSeconds: 13) else {
            Issue.record("a 3 s gap must resume, not fail")
            return
        }
        #expect(current == 13)
        let expectedGap: Double = 3 - 1.0 / 30
        #expect(abs(gap - expectedGap) < 0.000_001)
        // Pacing continues normally after the gap.
        let next: Double = 13 + 1.0 / 30
        let following = pacing.plan(sourceSeconds: next)
        #expect(following == .emit(repeatedStart: next, repeatedCount: 0, current: next))
    }

    @Test func pacingStillHoldsFramesAcrossShortGaps() throws {
        var pacing = try #require(RegularVideoFramePacing(frameRate: 30))
        _ = pacing.plan(sourceSeconds: 0)
        guard case .emit(_, let repeated, _) = pacing.plan(sourceSeconds: 0.5) else {
            Issue.record("a 0.5 s gap is filled with held frames")
            return
        }
        #expect(repeated == 14)
    }

    // MARK: media-services reset (-11819)

    @Test func recognisesTheResetByDomainAndCodeOnly() {
        #expect(MediaServicesResetPolicy.isMediaServicesReset(domain: "AVFoundationErrorDomain", code: -11819))
        #expect(!MediaServicesResetPolicy.isMediaServicesReset(domain: "AVFoundationErrorDomain", code: -11800))
        #expect(!MediaServicesResetPolicy.isMediaServicesReset(domain: "NSOSStatusErrorDomain", code: -11819))
        #expect(MediaServicesResetPolicy.isMediaServicesReset(NSError(domain: "AVFoundationErrorDomain", code: -11819)))
        let wrapped = NSError(domain: "AVFoundationErrorDomain", code: -11800, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: "AVFoundationErrorDomain", code: -11819)
        ])
        #expect(MediaServicesResetPolicy.isMediaServicesReset(wrapped))
    }

    @Test func runtimeResetShowsTheNoticeNotTheAlert() {
        #expect(MediaServicesResetPolicy.runtimeErrorPresentation(isMediaServicesReset: true) == .notice)
        #expect(MediaServicesResetPolicy.runtimeErrorPresentation(isMediaServicesReset: false) == .alert)
    }

    @Test func unexposedPhotoIsRetriedExactlyOnce() {
        #expect(MediaServicesResetPolicy.photoFailureAction(isMediaServicesReset: true, wasExposed: false, isRetry: false) == .retryAfterRecovery)
        #expect(MediaServicesResetPolicy.photoFailureAction(isMediaServicesReset: true, wasExposed: false, isRetry: true) == .notice)
        #expect(MediaServicesResetPolicy.photoFailureAction(isMediaServicesReset: true, wasExposed: true, isRetry: false) == .notice)
        #expect(MediaServicesResetPolicy.photoFailureAction(isMediaServicesReset: false, wasExposed: false, isRetry: false) == .alert)
    }

    @Test func multiPhotoRetriesOnlyResetLensesAndAtMostTwice() {
        let failures: [(role: String, isMediaServicesReset: Bool)] = [
            ("backUltraWide", true), ("backWide", false), ("backTelephoto", true), ("backTelephoto", true)
        ]
        #expect(MediaServicesResetPolicy.rolesToRetry(failures: failures, retriesUsed: 0) == ["backUltraWide", "backTelephoto"])
        #expect(MediaServicesResetPolicy.rolesToRetry(failures: failures, retriesUsed: 1) == ["backUltraWide", "backTelephoto"])
        #expect(MediaServicesResetPolicy.rolesToRetry(failures: failures, retriesUsed: 2).isEmpty)
        #expect(MediaServicesResetPolicy.rolesToRetry(failures: [("backWide", false)], retriesUsed: 0).isEmpty)
    }

    // MARK: late photos

    @Test func latePhotoIsSavedUnlessTheUserCancelledThatShot() {
        #expect(LatePhotoDeliveryPolicy.savesLateDelivery(endReason: .timedOut, hasPhotoData: true))
        #expect(LatePhotoDeliveryPolicy.savesLateDelivery(endReason: .graphReset, hasPhotoData: true))
        #expect(LatePhotoDeliveryPolicy.savesLateDelivery(endReason: .taskCancelled, hasPhotoData: true))
        #expect(!LatePhotoDeliveryPolicy.savesLateDelivery(endReason: .userCancelled, hasPhotoData: true))
        #expect(!LatePhotoDeliveryPolicy.savesLateDelivery(endReason: .timedOut, hasPhotoData: false))
    }
}
