import CoreGraphics
import CameraCore
import XCTest
@testable import VideoModes

final class TimeLapsePolicyTests: XCTestCase {
    func testCadenceUsesSelectedFixedIntervals() {
        XCTAssertEqual(TimeLapseCadence.supportedCaptureIntervals, [0.5, 1, 2, 5, 10, 30])
        for interval in TimeLapseCadence.supportedCaptureIntervals {
            XCTAssertEqual(TimeLapseCadence(captureInterval: interval).captureInterval, interval)
        }
        // PAIDQA1120: every value the Video interval menu offers (1...60 s) is kept.
        for interval in [3.0, 4, 15, 45, 60] {
            XCTAssertEqual(TimeLapseCadence(captureInterval: interval).captureInterval, interval)
        }
        for interval in [0.0, 0.1, 61, -1, .nan, .infinity] {
            XCTAssertEqual(
                TimeLapseCadence(captureInterval: interval).captureInterval,
                TimeLapseCadence.legacyDefaultCaptureInterval
            )
        }
        XCTAssertEqual(
            TimeLapseCadence(captureInterval: nil).captureInterval,
            TimeLapseCadence.legacyDefaultCaptureInterval
        )
        XCTAssertEqual(
            TimeLapseCadence().captureInterval,
            TimeLapseCadence.legacyDefaultCaptureInterval
        )
    }

    func testCadenceClampsPlaybackFrameRate() {
        XCTAssertEqual(TimeLapseCadence(captureInterval: 0.5, playbackFrameRate: 0).playbackFrameRate, 1)
        XCTAssertEqual(TimeLapseCadence(captureInterval: 0.5, playbackFrameRate: -24).playbackFrameRate, 1)
        XCTAssertEqual(TimeLapseCadence(captureInterval: 0.5, playbackFrameRate: .nan).playbackFrameRate, 30)
        XCTAssertEqual(TimeLapseCadence(captureInterval: 0.5, playbackFrameRate: .infinity).playbackFrameRate, 30)
        XCTAssertEqual(TimeLapseCadence(captureInterval: 0.5, playbackFrameRate: 24).playbackFrameRate, 24)
    }

    func testPlaybackDurationUsesAcceptedFrameCount() {
        let cadence = TimeLapseCadence(captureInterval: 0.5, playbackFrameRate: 30)

        XCTAssertEqual(cadence.playbackDuration(forAcceptedFrameCount: 3), 0.1, accuracy: 0.000_001)
        XCTAssertEqual(cadence.playbackDuration(forAcceptedFrameCount: 0), 0)
        XCTAssertEqual(cadence.playbackDuration(forAcceptedFrameCount: -1), 0)
    }

    func testLowLightSnapshotUsesPublicExposureValuesWithoutChangingCadence() {
        let bright = TimeLapseLowLightSnapshot(
            iso: 80,
            maximumISO: 800,
            exposureDurationSeconds: 1.0 / 120.0
        )
        XCTAssertFalse(bright.isLowLight)
        XCTAssertEqual(bright.isoRatio, 0.1, accuracy: 0.000_001)

        XCTAssertTrue(TimeLapseLowLightSnapshot(
            iso: 400,
            maximumISO: 800,
            exposureDurationSeconds: 1.0 / 120.0
        ).isLowLight)
        XCTAssertTrue(TimeLapseLowLightSnapshot(
            iso: 80,
            maximumISO: 800,
            exposureDurationSeconds: 1.0 / 15.0
        ).isLowLight)
        XCTAssertEqual(TimeLapseCadence(captureInterval: 5).captureInterval, 5)
    }

    func testFrameAcceptanceIsPureAndDeterministic() {
        let policy = TimeLapseFrameAcceptancePolicy(
            cadence: TimeLapseCadence(captureInterval: 0.5)
        )
        let last = TimeLapseFrameTimestamp(seconds: 10)

        XCTAssertEqual(policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: 10)), .accepted)
        XCTAssertEqual(
            policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: 10), lastAcceptedFrame: last),
            .rejectedBeforeInterval
        )
        XCTAssertEqual(
            policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: 10.499), lastAcceptedFrame: last),
            .rejectedBeforeInterval
        )
        XCTAssertEqual(
            policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: 10.5), lastAcceptedFrame: last),
            .accepted
        )
        XCTAssertEqual(
            policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: 9), lastAcceptedFrame: last),
            .rejectedBeforePreviousFrame
        )
    }

    func testFrameAcceptanceRejectsInvalidTimestamps() {
        let policy = TimeLapseFrameAcceptancePolicy(
            cadence: TimeLapseCadence(captureInterval: 0.5)
        )

        XCTAssertEqual(
            policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: -1)),
            .rejectedInvalidTimestamp
        )
        XCTAssertEqual(
            policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: .infinity)),
            .rejectedInvalidTimestamp
        )
        XCTAssertEqual(
            policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: .nan)),
            .rejectedInvalidTimestamp
        )
        XCTAssertEqual(
            policy.evaluate(
                frame: TimeLapseFrameTimestamp(seconds: 2),
                lastAcceptedFrame: TimeLapseFrameTimestamp(seconds: .infinity)
            ),
            .rejectedInvalidTimestamp
        )
        XCTAssertEqual(
            policy.evaluate(
                frame: TimeLapseFrameTimestamp(seconds: 2),
                lastAcceptedFrame: TimeLapseFrameTimestamp(seconds: .nan)
            ),
            .rejectedInvalidTimestamp
        )
    }

    func testReadbackPreservesCadenceAndRejectsInvalidCaptureRange() {
        let cadence = TimeLapseCadence(captureInterval: 2, playbackFrameRate: 24)
        let readback = TimeLapseRecordingReadback(
            cadence: cadence,
            firstFrame: TimeLapseFrameTimestamp(seconds: 10),
            lastFrame: TimeLapseFrameTimestamp(seconds: 16),
            receivedFrameCount: 100,
            acceptedFrameCount: 4,
            droppedFrameCount: 96
        )

        XCTAssertEqual(readback.captureDurationSeconds, 6)
        XCTAssertEqual(readback.selectedIntervalSeconds, 2)
        XCTAssertEqual(readback.playbackFrameRate, 24)
        XCTAssertEqual(readback.receivedFrameCount, 100)
        XCTAssertEqual(readback.acceptedFrameCount, 4)
        XCTAssertEqual(readback.droppedFrameCount, 96)
        XCTAssertEqual(readback.playbackDurationSeconds, 1.0 / 6.0, accuracy: 0.000_001)
        XCTAssertEqual(readback.outputDurationSeconds, readback.playbackDurationSeconds)

        let invalidRange = TimeLapseRecordingReadback(
            cadence: cadence,
            firstFrame: TimeLapseFrameTimestamp(seconds: 16),
            lastFrame: TimeLapseFrameTimestamp(seconds: 10),
            receivedFrameCount: -1,
            acceptedFrameCount: -2,
            droppedFrameCount: -3
        )
        XCTAssertEqual(invalidRange.captureDurationSeconds, 0)
        XCTAssertEqual(invalidRange.receivedFrameCount, 0)
        XCTAssertEqual(invalidRange.acceptedFrameCount, 0)
        XCTAssertEqual(invalidRange.droppedFrameCount, 0)
        XCTAssertEqual(invalidRange.playbackDurationSeconds, 0)

        let inconsistentCounts = TimeLapseRecordingReadback(
            cadence: cadence,
            receivedFrameCount: 3,
            acceptedFrameCount: 5,
            droppedFrameCount: 5
        )
        XCTAssertEqual(inconsistentCounts.receivedFrameCount, 3)
        XCTAssertEqual(inconsistentCounts.acceptedFrameCount, 3)
        XCTAssertEqual(inconsistentCounts.droppedFrameCount, 0)
        XCTAssertEqual(inconsistentCounts.playbackDurationSeconds, 0.125, accuracy: 0.000_001)
    }

    func testResidualRotationAccountsForAppliedConnectionAngleAndMirroring() {
        XCTAssertEqual(TimeLapseRotationPolicy.residualRotationDegrees(
            capture: 90,
            applied: 90,
            mirrored: false
        ), 0)
        XCTAssertEqual(TimeLapseRotationPolicy.residualRotationDegrees(
            capture: 90,
            applied: 0,
            mirrored: false
        ), 90)
        XCTAssertEqual(TimeLapseRotationPolicy.residualRotationDegrees(
            capture: 90,
            applied: 0,
            mirrored: true
        ), 270)
        XCTAssertEqual(TimeLapseRotationPolicy.residualRotationDegrees(
            capture: 10,
            applied: 350,
            mirrored: false
        ), 20)
    }

    func testResidualRotationPreservesPointTransformsAcrossRotationAndMirroring() {
        let point = CGPoint(x: 0.17, y: 0.73)
        for mirrored in [false, true] {
            for capture in [0.0, 90, 180, 270] {
                for applied in [0.0, 90, 180, 270] {
                    let residual = TimeLapseRotationPolicy.residualRotationDegrees(
                        capture: capture,
                        applied: applied,
                        mirrored: mirrored
                    )
                    let writer = CameraSourceToDisplayTransform(
                        rotationDegrees: Double(residual),
                        mirrorsHorizontally: false
                    )
                    let buffer = CameraSourceToDisplayTransform(
                        rotationDegrees: applied,
                        mirrorsHorizontally: mirrored
                    )
                    let target = CameraSourceToDisplayTransform(
                        rotationDegrees: capture,
                        mirrorsHorizontally: mirrored
                    )
                    let actual = buffer.sourcePoint(
                        fromDisplayPoint: writer.sourcePoint(fromDisplayPoint: point)
                    )
                    let expected = target.sourcePoint(fromDisplayPoint: point)
                    XCTAssertEqual(actual.x, expected.x, accuracy: 0.0001)
                    XCTAssertEqual(actual.y, expected.y, accuracy: 0.0001)
                    if capture == applied { XCTAssertEqual(residual, 0) }
                }
            }
        }
    }
}
