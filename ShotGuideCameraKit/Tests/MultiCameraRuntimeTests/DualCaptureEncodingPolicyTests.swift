import XCTest
@testable import MultiCameraRecordingPolicy

final class DualCaptureEncodingPolicyTests: XCTestCase {
    func testBitratePlannerKeepsFHD60BelowAggregateBudget() {
        let plan = DualCaptureBitratePlanner.plan(
            frontDimensions: DualCaptureVideoDimensions(width: 1_920, height: 1_080),
            frontFrameRate: 60,
            backDimensions: DualCaptureVideoDimensions(width: 1_920, height: 1_080),
            backFrameRate: 60,
            codec: .hevc,
            bitrateMultiplier: 1
        )

        XCTAssertFalse(plan.wasConstrained)
        XCTAssertEqual(plan.requestedFrontBitsPerSecond, 13_685_760)
        XCTAssertEqual(plan.appliedFrontBitsPerSecond, plan.requestedFrontBitsPerSecond)
        XCTAssertEqual(plan.appliedBackBitsPerSecond, plan.requestedBackBitsPerSecond)
    }

    func testBitratePlannerCapsDual4K30WithoutReducingFormat() {
        let plan = DualCaptureBitratePlanner.plan(
            frontDimensions: DualCaptureVideoDimensions(width: 3_840, height: 2_160),
            frontFrameRate: 30,
            backDimensions: DualCaptureVideoDimensions(width: 3_840, height: 2_160),
            backFrameRate: 30,
            codec: .hevc,
            bitrateMultiplier: 1
        )

        XCTAssertTrue(plan.wasConstrained)
        XCTAssertEqual(plan.requestedFrontBitsPerSecond, 27_371_520)
        XCTAssertEqual(plan.appliedFrontBitsPerSecond, 15_000_000)
        XCTAssertEqual(plan.appliedBackBitsPerSecond, 15_000_000)
        XCTAssertLessThanOrEqual(
            plan.appliedFrontBitsPerSecond + plan.appliedBackBitsPerSecond,
            DualCaptureBitratePlanner.maximumAggregateBitsPerSecond
        )
    }

    func testBitratePlannerPreservesQualityLevelsBelow4KCap() {
        let dimensions = DualCaptureVideoDimensions(width: 3_840, height: 2_160)
        let balanced = DualCaptureBitratePlanner.plan(
            frontDimensions: dimensions,
            frontFrameRate: 30,
            backDimensions: dimensions,
            backFrameRate: 30,
            codec: .hevc,
            bitrateMultiplier: 0.82
        )
        let economy = DualCaptureBitratePlanner.plan(
            frontDimensions: dimensions,
            frontFrameRate: 30,
            backDimensions: dimensions,
            backFrameRate: 30,
            codec: .hevc,
            bitrateMultiplier: 0.65
        )

        XCTAssertEqual(balanced.appliedFrontBitsPerSecond, 12_300_000)
        XCTAssertEqual(balanced.appliedBackBitsPerSecond, 12_300_000)
        XCTAssertEqual(economy.appliedFrontBitsPerSecond, 9_750_000)
        XCTAssertEqual(economy.appliedBackBitsPerSecond, 9_750_000)
        XCTAssertLessThan(
            economy.appliedFrontBitsPerSecond,
            balanced.appliedFrontBitsPerSecond
        )
    }

    func testBitratePlannerPreservesFloorForAsymmetricAndNonHEVCStreams() {
        let asymmetric = DualCaptureBitratePlanner.plan(
            frontDimensions: DualCaptureVideoDimensions(width: 3_840, height: 2_160),
            frontFrameRate: 60,
            backDimensions: DualCaptureVideoDimensions(width: 640, height: 480),
            backFrameRate: 30,
            codec: .hevc,
            bitrateMultiplier: 1
        )
        let h264 = DualCaptureBitratePlanner.plan(
            frontDimensions: DualCaptureVideoDimensions(width: 1_920, height: 1_080),
            frontFrameRate: 60,
            backDimensions: DualCaptureVideoDimensions(width: 1_920, height: 1_080),
            backFrameRate: 60,
            codec: .other,
            bitrateMultiplier: 1
        )

        XCTAssertEqual(
            asymmetric.appliedBackBitsPerSecond,
            DualCaptureBitratePlanner.minimumStreamBitsPerSecond
        )
        XCTAssertLessThanOrEqual(
            asymmetric.appliedFrontBitsPerSecond + asymmetric.appliedBackBitsPerSecond,
            DualCaptureBitratePlanner.maximumAggregateBitsPerSecond
        )
        XCTAssertTrue(h264.wasConstrained)
        XCTAssertEqual(h264.appliedFrontBitsPerSecond, 15_000_000)
        XCTAssertEqual(h264.appliedBackBitsPerSecond, 15_000_000)
    }

    func testSegmentProfilePlannerChangesOnlyAtPressureLevel() {
        let base = DualCaptureSegmentProfile(
            width: 3_840,
            height: 2_160,
            frameRate: 60,
            videoBitsPerSecond: 40_000_000
        )

        XCTAssertEqual(
            DualCaptureSegmentProfilePlanner.profile(for: .normal, base: base),
            base
        )
        let bitrate = DualCaptureSegmentProfilePlanner.profile(for: .bitrateReduce, base: base)
        XCTAssertEqual(bitrate.width, 3_840)
        XCTAssertEqual(bitrate.height, 2_160)
        XCTAssertEqual(bitrate.frameRate, 60)
        XCTAssertLessThan(bitrate.videoBitsPerSecond, base.videoBitsPerSecond)

        let reduced = DualCaptureSegmentProfilePlanner.profile(
            for: .resolutionFPSReduce,
            base: base
        )
        XCTAssertEqual(reduced.width, 1_920)
        XCTAssertEqual(reduced.height, 1_080)
        XCTAssertEqual(reduced.frameRate, 30)
        XCTAssertLessThan(reduced.videoBitsPerSecond, bitrate.videoBitsPerSecond)
        XCTAssertEqual(
            DualCaptureSegmentProfilePlanner.profile(for: .emergencyDrop, base: base),
            reduced
        )
        XCTAssertEqual(DualCaptureSegmentProfilePlanner.segmentDurationSeconds, 3)
    }
}
