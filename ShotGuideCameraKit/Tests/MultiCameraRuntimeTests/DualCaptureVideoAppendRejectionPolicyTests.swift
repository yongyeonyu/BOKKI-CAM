import XCTest
@testable import MultiCameraRecordingPolicy

final class DualCaptureLongStallTests: XCTestCase {
    func testLITE1103BackPressureKeepsTheTakeAndOtherFailuresDoNot() {
        XCTAssertTrue(DualCaptureVideoAppendRejectionPolicy.keepsTake(reason: "input_not_ready"))
        XCTAssertFalse(DualCaptureVideoAppendRejectionPolicy.keepsTake(reason: "missing_video_input"))
    }
}

/// MCBP1029: a momentary `input_not_ready` is a dropped frame; a long one is a frozen interval.
final class DualCaptureVideoAppendRejectionPolicyTests: XCTestCase {
    func testAOneFrameBackPressureGapIsTolerated() {
        XCTAssertTrue(DualCaptureVideoAppendRejectionPolicy.tolerates(
            reason: "input_not_ready", gapSinceLastAcceptedSeconds: 1.0 / 30, secondsSinceSegmentStart: 0.4))
        XCTAssertTrue(DualCaptureVideoAppendRejectionPolicy.tolerates(
            reason: "input_not_ready", gapSinceLastAcceptedSeconds: 0.25, secondsSinceSegmentStart: 5))
        // MCBP1029C: the 267 ms mid-take stall seen on iPhone 11 Pro is kept.
        XCTAssertTrue(DualCaptureVideoAppendRejectionPolicy.tolerates(
            reason: "input_not_ready", gapSinceLastAcceptedSeconds: 0.267, secondsSinceSegmentStart: 5))
        XCTAssertTrue(DualCaptureVideoAppendRejectionPolicy.tolerates(
            reason: "input_not_ready", gapSinceLastAcceptedSeconds: 0.5, secondsSinceSegmentStart: 5))
    }

    func testALongGapStillFailsTheTake() {
        XCTAssertFalse(DualCaptureVideoAppendRejectionPolicy.tolerates(
            reason: "input_not_ready", gapSinceLastAcceptedSeconds: 0.6, secondsSinceSegmentStart: 5))
        XCTAssertFalse(DualCaptureVideoAppendRejectionPolicy.tolerates(
            reason: "input_not_ready", gapSinceLastAcceptedSeconds: .infinity, secondsSinceSegmentStart: 5))
    }

    func testTheStartupBurstIsToleratedWhateverTheGap() {
        // iPhone 11 Pro, dual 4K30: a 267 ms gap about one second into the take.
        XCTAssertTrue(DualCaptureVideoAppendRejectionPolicy.tolerates(
            reason: "input_not_ready", gapSinceLastAcceptedSeconds: 0.267, secondsSinceSegmentStart: 1.0))
        XCTAssertTrue(DualCaptureVideoAppendRejectionPolicy.tolerates(
            reason: "input_not_ready", gapSinceLastAcceptedSeconds: nil, secondsSinceSegmentStart: 0.2))
        XCTAssertFalse(DualCaptureVideoAppendRejectionPolicy.tolerates(
            reason: "input_not_ready", gapSinceLastAcceptedSeconds: 0.6, secondsSinceSegmentStart: 1.6))
        XCTAssertFalse(DualCaptureVideoAppendRejectionPolicy.tolerates(
            reason: "input_not_ready", gapSinceLastAcceptedSeconds: nil, secondsSinceSegmentStart: 1.6))
        XCTAssertFalse(DualCaptureVideoAppendRejectionPolicy.tolerates(
            reason: "input_not_ready", gapSinceLastAcceptedSeconds: nil, secondsSinceSegmentStart: nil))
    }

    func testOtherRejectionsAreNeverTolerated() {
        for reason in ["missing_video_input", "sample_buffer_append_failed", "segment_pixel_buffer_conversion_failed"] {
            XCTAssertFalse(DualCaptureVideoAppendRejectionPolicy.tolerates(
                reason: reason, gapSinceLastAcceptedSeconds: 0.01, secondsSinceSegmentStart: 0.1), reason)
        }
    }
}
