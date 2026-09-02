import CameraContracts
import CameraLUTCore
import CameraQualityCore
import CoreImage
import XCTest
@testable import CameraQualityRender

final class CameraQualityRenderTests: XCTestCase {
    func testSharedQualityRendererReportsOnlyAppliedStages() throws {
        let source = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 0.8))
            .cropped(to: CGRect(x: 0, y: 0, width: 4, height: 3))
        let result = try CameraQualityRenderer().process(
            source,
            options: CameraQualityRenderOptions(
                quality: .maximum,
                style: .highContrast,
                automaticAdjustment: true,
                hdrLikeTone: true,
                lowLightRecovery: true
            ),
            lut: LUTCatalog.identity3D(),
            lutIntensity: 1
        )

        XCTAssertEqual(result.image.extent, source.extent)
        XCTAssertEqual(result.colorContract, .displayP3SDR)
        XCTAssertEqual(result.appliedFeatures, [
            "shotguide_auto_adjustment",
            "shotguide_hdr_like_tone",
            "shotguide_low_light_recovery",
            "shotguide_style_highContrast",
            "shotguide_lut_identity"
        ])
    }

    func testEconomyQualitySkipsHDRAndLowLightFilters() throws {
        let source = CIImage(color: .gray)
            .cropped(to: CGRect(x: 0, y: 0, width: 2, height: 2))
        let result = try CameraQualityRenderer().process(
            source,
            options: CameraQualityRenderOptions(
                quality: .economy,
                hdrLikeTone: true,
                lowLightRecovery: true
            )
        )

        XCTAssertTrue(result.appliedFeatures.isEmpty)
        XCTAssertEqual(result.image.extent, source.extent)
    }

    func testClassicalDenoiseUsesBoundedWindowAndReportsAppliedStages() throws {
        let source = CIImage(color: CIColor(red: 0.22, green: 0.42, blue: 0.72))
            .cropped(to: CGRect(x: 0, y: 0, width: 8, height: 6))
        let snapshot = NoiseProfileSnapshot.captureStart(
            captureID: "VIDQ828A01-render",
            mediaKind: .video,
            inputKind: .video,
            strength: .standard,
            maximumFrameWindow: 5
        )
        let plan = QualityProcessingPlan(
            tier: .reduced,
            stages: [.spatialDenoise, .temporalDenoise, .colorManagement, .outputEncode],
            maximumFrameCount: 2,
            preservesNativeISPResult: true,
            reason: "realtime_pipeline",
            qualityLevel: .q1,
            inputKind: .video,
            noiseProfile: snapshot,
            maximumInFlightFrames: 2
        )
        let result = try CameraQualityRenderer().process(
            source,
            qualityPlan: plan,
            frameWindow: Array(repeating: source, count: 9),
            ghostConfidence: 0.95,
            occlusionConfidence: 0.95
        )

        XCTAssertEqual(result.decision.appliedLevel, .q1)
        XCTAssertEqual(result.decision.selectedFrameCount, 2)
        XCTAssertTrue(result.decision.preservesOriginalInput)
        XCTAssertTrue(result.decision.appliedStages.contains(.spatialDenoise))
        XCTAssertTrue(result.decision.appliedStages.contains(.temporalDenoise))
        XCTAssertTrue(result.appliedFeatures.contains("shotguide_spatial_denoise"))
        XCTAssertTrue(result.appliedFeatures.contains("shotguide_temporal_denoise"))
        XCTAssertEqual(result.image.extent, source.extent)
    }

    func testLowGhostConfidenceAtomicallyFallsBackToNativeAndPreservesHDRContract() throws {
        let source = CIImage(color: .gray)
            .cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4))
        let snapshot = NoiseProfileSnapshot.captureStart(
            captureID: "DENOI82801-ghost",
            mediaKind: .video,
            inputKind: .video,
            inputSource: .nativeISP,
            strength: .strong
        )
        let plan = QualityProcessingPlan(
            tier: .enhanced,
            stages: [.spatialDenoise, .temporalDenoise, .colorManagement, .outputEncode],
            maximumFrameCount: 5,
            preservesNativeISPResult: true,
            reason: "saved_quality_pipeline",
            qualityLevel: .q2,
            inputKind: .video,
            noiseProfile: snapshot,
            maximumInFlightFrames: 3
        )
        let color = CameraImageColorContract(
            input: .rec2020HLG10Video,
            working: .rec2020HLG10Video,
            output: .rec2020HLG10Video
        )
        let result = try CameraQualityRenderer().process(
            source,
            colorContract: color,
            qualityPlan: plan,
            frameWindow: [source, source, source],
            ghostConfidence: 0.05,
            occlusionConfidence: 0.9
        )

        XCTAssertEqual(result.decision.appliedLevel, .q0)
        XCTAssertEqual(result.decision.reason, "ghost_or_occlusion")
        XCTAssertEqual(result.decision.fallbackPath, [.q2, .q1, .q0])
        XCTAssertEqual(result.decision.selectedFrameCount, 1)
        XCTAssertTrue(result.decision.preservesNativeISPResult)
        XCTAssertEqual(result.decision.outputColor, .rec2020HLG10Video)
        XCTAssertFalse(result.appliedFeatures.contains("shotguide_spatial_denoise"))
        XCTAssertEqual(result.image.extent, source.extent)
    }

    func testUnmeasuredConfidenceDisablesMultiFrameQualityPass() throws {
        let source = CIImage(color: .gray)
            .cropped(to: CGRect(x: 0, y: 0, width: 3, height: 3))
        let profile = NoiseProfileSnapshot.captureStart(
            captureID: "DENOI82801-unmeasured",
            mediaKind: .video,
            inputKind: .video,
            strength: .standard
        )
        let plan = QualityProcessingPlan(
            tier: .reduced,
            stages: [.spatialDenoise, .temporalDenoise, .colorManagement, .outputEncode],
            maximumFrameCount: 2,
            preservesNativeISPResult: true,
            reason: "realtime_pipeline",
            qualityLevel: .q1,
            inputKind: .video,
            noiseProfile: profile,
            maximumInFlightFrames: 2
        )

        let result = try CameraQualityRenderer().process(
            source,
            qualityPlan: plan,
            frameWindow: [source, source]
        )

        XCTAssertEqual(result.decision.appliedLevel, .q0)
        XCTAssertEqual(result.decision.reason, "ghost_or_occlusion")
        XCTAssertEqual(result.decision.selectedFrameCount, 1)
        XCTAssertFalse(result.appliedFeatures.contains("shotguide_spatial_denoise"))
        XCTAssertFalse(result.appliedFeatures.contains("shotguide_temporal_denoise"))
    }
}
