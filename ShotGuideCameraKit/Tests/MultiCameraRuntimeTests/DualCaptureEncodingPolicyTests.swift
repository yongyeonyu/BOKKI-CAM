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

    func testBitratePlannerKeepsDual4K30AtRequestedHighBitrateByDefault() {
        let plan = DualCaptureBitratePlanner.plan(
            frontDimensions: DualCaptureVideoDimensions(width: 3_840, height: 2_160),
            frontFrameRate: 30,
            backDimensions: DualCaptureVideoDimensions(width: 3_840, height: 2_160),
            backFrameRate: 30,
            codec: .hevc,
            bitrateMultiplier: 1
        )

        XCTAssertFalse(plan.wasConstrained)
        XCTAssertEqual(plan.requestedFrontBitsPerSecond, 27_371_520)
        XCTAssertEqual(plan.appliedFrontBitsPerSecond, plan.requestedFrontBitsPerSecond)
        XCTAssertEqual(plan.appliedBackBitsPerSecond, plan.requestedBackBitsPerSecond)
    }

    func testBitratePlannerKeepsDual4K60HEVCAndH264AtRequestedRatesByDefault() {
        let dimensions = DualCaptureVideoDimensions(width: 3_840, height: 2_160)
        let hevc = DualCaptureBitratePlanner.plan(
            frontDimensions: dimensions,
            frontFrameRate: 60,
            backDimensions: dimensions,
            backFrameRate: 60,
            codec: .hevc,
            bitrateMultiplier: 1
        )
        let h264 = DualCaptureBitratePlanner.plan(
            frontDimensions: dimensions,
            frontFrameRate: 60,
            backDimensions: dimensions,
            backFrameRate: 60,
            codec: .other,
            bitrateMultiplier: 1
        )

        XCTAssertFalse(hevc.wasConstrained)
        XCTAssertEqual(hevc.requestedFrontBitsPerSecond, 54_743_040)
        XCTAssertEqual(hevc.appliedFrontBitsPerSecond, 54_743_040)
        XCTAssertEqual(hevc.appliedBackBitsPerSecond, 54_743_040)
        XCTAssertFalse(h264.wasConstrained)
        XCTAssertEqual(h264.requestedFrontBitsPerSecond, 89_579_520)
        XCTAssertEqual(h264.appliedFrontBitsPerSecond, 89_579_520)
        XCTAssertEqual(h264.appliedBackBitsPerSecond, 89_579_520)
    }

    func testBitratePlannerPreservesSelectedBalancedAndEconomyBitratesByDefault() {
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

        XCTAssertEqual(balanced.appliedFrontBitsPerSecond, 22_444_646)
        XCTAssertEqual(balanced.appliedBackBitsPerSecond, 22_444_646)
        XCTAssertEqual(economy.appliedFrontBitsPerSecond, 17_791_488)
        XCTAssertEqual(economy.appliedBackBitsPerSecond, 17_791_488)
        XCTAssertLessThan(
            economy.appliedFrontBitsPerSecond,
            balanced.appliedFrontBitsPerSecond
        )
    }

    func testBitratePlannerKeepsAsymmetricHEVCAndH264RatesByDefault() {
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

        XCTAssertFalse(asymmetric.wasConstrained)
        XCTAssertEqual(asymmetric.requestedFrontBitsPerSecond, 54_743_040)
        XCTAssertEqual(asymmetric.requestedBackBitsPerSecond, 5_000_000)
        XCTAssertEqual(asymmetric.appliedFrontBitsPerSecond, asymmetric.requestedFrontBitsPerSecond)
        XCTAssertEqual(asymmetric.appliedBackBitsPerSecond, asymmetric.requestedBackBitsPerSecond)
        XCTAssertFalse(h264.wasConstrained)
        XCTAssertEqual(h264.requestedFrontBitsPerSecond, 22_394_880)
        XCTAssertEqual(h264.appliedFrontBitsPerSecond, 22_394_880)
        XCTAssertEqual(h264.appliedBackBitsPerSecond, 22_394_880)
    }

    func testBitratePlannerHonorsExplicitAggregateCap() {
        let dimensions = DualCaptureVideoDimensions(width: 3_840, height: 2_160)
        let plan = DualCaptureBitratePlanner.plan(
            frontDimensions: dimensions,
            frontFrameRate: 30,
            backDimensions: dimensions,
            backFrameRate: 30,
            codec: .hevc,
            bitrateMultiplier: 1,
            maximumAggregateBitsPerSecond: 30_000_000
        )

        XCTAssertTrue(plan.wasConstrained)
        XCTAssertEqual(plan.requestedFrontBitsPerSecond, 27_371_520)
        XCTAssertEqual(plan.appliedFrontBitsPerSecond, 15_000_000)
        XCTAssertEqual(plan.appliedBackBitsPerSecond, 15_000_000)
        XCTAssertLessThanOrEqual(
            plan.appliedFrontBitsPerSecond + plan.appliedBackBitsPerSecond,
            30_000_000
        )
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
