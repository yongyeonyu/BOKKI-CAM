import CameraContracts
import DeviceHealthKit
import MultiCameraModeRuntime
import XCTest

final class MultiCameraResourceTierPolicyTests: XCTestCase {
    func testManualPolicyPreservesEveryRequestedValueAtEveryTier() {
        let requested = configuration(
            resolution: .uhd4K,
            frameRate: 120,
            frontResolution: .hd1080,
            frontFrameRate: 60,
            backResolution: .uhd4K,
            backFrameRate: 120,
            codec: .proRes422,
            performancePolicy: .manual,
            encodingQuality: .high
        )

        for tier in CaptureResourceTier.allCases {
            XCTAssertEqual(
                MultiCameraResourceTierPolicy.constrainedConfiguration(
                    requested,
                    decision: decision(tier)
                ),
                requested,
                "manual must bypass \(tier.rawValue)"
            )
        }
    }

    func testMaximumTierPreservesAutomaticConfiguration() {
        let requested = configuration(
            resolution: .uhd4K,
            frameRate: 60,
            frontResolution: .hd1080,
            frontFrameRate: 60,
            backResolution: .uhd4K,
            backFrameRate: 60,
            codec: .proRes422,
            performancePolicy: .automatic,
            encodingQuality: .high
        )

        XCTAssertEqual(
            MultiCameraResourceTierPolicy.constrainedConfiguration(requested, decision: decision(.maximum)),
            requested
        )
    }

    func testEnhancedTierCapsAutomaticFrameRatesAndQualityWithoutChangingResolution() {
        let requested = configuration(
            resolution: .uhd4K,
            frameRate: 60,
            frontResolution: .uhd4K,
            frontFrameRate: 60,
            backResolution: .hd1080,
            backFrameRate: 60,
            codec: .proRes422,
            performancePolicy: .automatic,
            encodingQuality: .high
        )

        let constrained = MultiCameraResourceTierPolicy.constrainedConfiguration(
            requested,
            decision: decision(.enhanced)
        )

        XCTAssertEqual(constrained.resolution, .uhd4K)
        XCTAssertEqual(constrained.frameRate, 30)
        XCTAssertEqual(constrained.frontResolution, .uhd4K)
        XCTAssertEqual(constrained.frontFrameRate, 30)
        XCTAssertEqual(constrained.backResolution, .hd1080)
        XCTAssertEqual(constrained.backFrameRate, 30)
        XCTAssertEqual(constrained.encodingQuality, .balanced)
        XCTAssertEqual(constrained.codec, .hevc)
    }

    func testBalancedTierDowngradesOnlyFourKAndPreservesPerSideResolutionFloor() {
        let requested = configuration(
            resolution: .uhd4K,
            frameRate: 60,
            frontResolution: .uhd4K,
            frontFrameRate: 60,
            backResolution: .hd1080,
            backFrameRate: 24,
            codec: .hevc,
            performancePolicy: .automatic,
            encodingQuality: .balanced
        )

        let constrained = MultiCameraResourceTierPolicy.constrainedConfiguration(
            requested,
            decision: decision(.balanced)
        )

        XCTAssertEqual(constrained.resolution, .hd1080)
        XCTAssertEqual(constrained.frameRate, 30)
        XCTAssertEqual(constrained.frontResolution, .hd1080)
        XCTAssertEqual(constrained.frontFrameRate, 30)
        XCTAssertEqual(constrained.backResolution, .hd1080)
        XCTAssertEqual(constrained.backFrameRate, 24)
        XCTAssertEqual(constrained.encodingQuality, .economy)
    }

    func testSurvivalTierUses720pAndEconomyForAutomaticPolicy() {
        let requested = configuration(
            resolution: .uhd4K,
            frameRate: 60,
            frontResolution: .hd1080,
            frontFrameRate: 60,
            backResolution: .uhd4K,
            backFrameRate: 24,
            codec: .hevc,
            performancePolicy: .automatic,
            encodingQuality: .high
        )

        let constrained = MultiCameraResourceTierPolicy.constrainedConfiguration(
            requested,
            decision: decision(.survival)
        )

        XCTAssertEqual(constrained.resolution, .hd720)
        XCTAssertEqual(constrained.frameRate, 30)
        XCTAssertEqual(constrained.frontResolution, .hd720)
        XCTAssertEqual(constrained.frontFrameRate, 30)
        XCTAssertEqual(constrained.backResolution, .hd720)
        XCTAssertEqual(constrained.backFrameRate, 24)
        XCTAssertEqual(constrained.encodingQuality, .economy)
    }

    func testQualityPriorityKeepsHighQualityButAllowsTierResolutionAndFrameRateCaps() {
        let requested = configuration(
            resolution: .uhd4K,
            frameRate: 60,
            frontResolution: .uhd4K,
            frontFrameRate: 60,
            backResolution: .hd1080,
            backFrameRate: 60,
            codec: .hevc,
            performancePolicy: .qualityPriority,
            encodingQuality: .economy
        )

        let constrained = MultiCameraResourceTierPolicy.constrainedConfiguration(
            requested,
            decision: decision(.balanced)
        )

        XCTAssertEqual(constrained.resolution, .hd1080)
        XCTAssertEqual(constrained.frameRate, 30)
        XCTAssertEqual(constrained.frontResolution, .hd1080)
        XCTAssertEqual(constrained.frontFrameRate, 30)
        XCTAssertEqual(constrained.backResolution, .hd1080)
        XCTAssertEqual(constrained.backFrameRate, 30)
        XCTAssertEqual(constrained.encodingQuality, .high)
    }

    func testResolutionAndFrameRatePriorityPreservesGlobalAndPerSideFormats() {
        let requested = configuration(
            resolution: .uhd4K,
            frameRate: 60,
            frontResolution: .hd1080,
            frontFrameRate: 120,
            backResolution: .uhd4K,
            backFrameRate: 60,
            codec: .proRes422,
            performancePolicy: .resolutionAndFrameRatePriority,
            encodingQuality: .high
        )

        let constrained = MultiCameraResourceTierPolicy.constrainedConfiguration(
            requested,
            decision: decision(.survival)
        )

        XCTAssertEqual(constrained.resolution, .uhd4K)
        XCTAssertEqual(constrained.frameRate, 60)
        XCTAssertEqual(constrained.frontResolution, .hd1080)
        XCTAssertEqual(constrained.frontFrameRate, 120)
        XCTAssertEqual(constrained.backResolution, .uhd4K)
        XCTAssertEqual(constrained.backFrameRate, 60)
        XCTAssertEqual(constrained.encodingQuality, .economy)
        XCTAssertEqual(constrained.codec, .hevc)
    }

    private func configuration(
        resolution: MultiCameraCaptureResolution,
        frameRate: Double,
        frontResolution: MultiCameraCaptureResolution,
        frontFrameRate: Double,
        backResolution: MultiCameraCaptureResolution,
        backFrameRate: Double,
        codec: MultiCameraCaptureCodec,
        performancePolicy: VideoPerformancePolicy,
        encodingQuality: VideoEncodingQualityFloor
    ) -> MultiCameraCaptureConfiguration {
        MultiCameraCaptureConfiguration(
            resolution: resolution,
            frameRate: frameRate,
            frontResolution: frontResolution,
            frontFrameRate: frontFrameRate,
            backResolution: backResolution,
            backFrameRate: backFrameRate,
            codec: codec,
            performancePolicy: performancePolicy,
            encodingQuality: encodingQuality
        )
    }

    private func decision(_ tier: CaptureResourceTier) -> ResourceDecision {
        ResourceDecision(
            tier: tier,
            maxConcurrentWorkers: 1,
            usesHighCostPreview: tier != .survival,
            usesMachineLearning: tier != .survival,
            shouldReduceFrameRate: tier == .balanced || tier == .survival,
            shouldReduceResolution: tier == .balanced || tier == .survival,
            shouldSafelyFinishRecording: tier == .survival
        )
    }
}
