import CameraContracts
import XCTest
@testable import CameraModesKit

final class SingleCameraSettingsReconciliationPolicyTests: XCTestCase {
    func testPortraitResolutionThenPhotoFallbackPreservesLastSupportedChoice() {
        let result = SingleCameraSettingsReconciliationPolicy.reconcile(
            .init(
                mode: .portrait,
                requestedPhotoResolution: .init(width: 4_032, height: 3_024),
                activePhotoResolution: .init(width: 5_712, height: 4_284),
                supportedPhotoResolutions: [
                    .init(width: 8_064, height: 6_048)
                ],
                requestedVideoResolution: .init(width: 1_920, height: 1_080),
                requestedFrameRate: 30,
                requestedZoomFactor: 1
            )
        )

        XCTAssertEqual(
            result.portraitPhotoResolution,
            .init(width: 5_712, height: 4_284)
        )
        XCTAssertEqual(
            result.photoResolutionFallback,
            .init(
                requested: .init(width: 5_712, height: 4_284),
                applied: .init(width: 8_064, height: 6_048)
            )
        )
    }

    func testPhotoResolutionFallbackUsesLastSupportedChoiceAndSupportedIsNoOp() {
        let fallback = SingleCameraSettingsReconciliationPolicy.reconcile(
            .init(
                mode: .photo,
                requestedPhotoResolution: .init(width: 4_032, height: 3_024),
                supportedPhotoResolutions: [
                    .init(width: 5_712, height: 4_284),
                    .init(width: 8_064, height: 6_048)
                ],
                requestedVideoResolution: .init(width: 1_920, height: 1_080),
                requestedFrameRate: 30,
                requestedZoomFactor: 1
            )
        )
        XCTAssertEqual(
            fallback.photoResolutionFallback,
            .init(
                requested: .init(width: 4_032, height: 3_024),
                applied: .init(width: 8_064, height: 6_048)
            )
        )

        let supported = SingleCameraSettingsReconciliationPolicy.reconcile(
            .init(
                mode: .photo,
                requestedPhotoResolution: .init(width: 5_712, height: 4_284),
                supportedPhotoResolutions: [
                    .init(width: 5_712, height: 4_284),
                    .init(width: 8_064, height: 6_048)
                ],
                requestedVideoResolution: .init(width: 1_920, height: 1_080),
                requestedFrameRate: 30,
                requestedZoomFactor: 1
            )
        )
        XCTAssertNil(supported.photoResolutionFallback)
        XCTAssertTrue(SingleCameraResolution(width: 0, height: 720).isAutomatic)
    }

    func testVideoResolutionFallbackIsObservationOnlyAndAutomaticIsIgnored() {
        let fallback = SingleCameraSettingsReconciliationPolicy.reconcile(
            .init(
                mode: .video,
                requestedPhotoResolution: .init(width: 8_064, height: 6_048),
                requestedVideoResolution: .init(width: 3_840, height: 2_160),
                activeVideoResolution: .init(width: 1_920, height: 1_080),
                requestedFrameRate: 30,
                requestedZoomFactor: 1
            )
        )
        XCTAssertEqual(
            fallback.videoResolutionFallback,
            .init(
                requested: .init(width: 3_840, height: 2_160),
                applied: .init(width: 1_920, height: 1_080)
            )
        )

        let automatic = SingleCameraSettingsReconciliationPolicy.reconcile(
            .init(
                mode: .video,
                requestedPhotoResolution: .init(width: 8_064, height: 6_048),
                requestedVideoResolution: .init(width: 0, height: 0),
                activeVideoResolution: .init(width: 1_920, height: 1_080),
                requestedFrameRate: 30,
                requestedZoomFactor: 1
            )
        )
        XCTAssertNil(automatic.videoResolutionFallback)
    }

    func testFrameRateThresholdsAndCinematicRoundingStayModeSpecific() {
        let belowThreshold = SingleCameraSettingsReconciliationPolicy.reconcile(
            .init(
                mode: .cinematic,
                requestedPhotoResolution: .init(width: 8_064, height: 6_048),
                requestedVideoResolution: .init(width: 1_920, height: 1_080),
                requestedFrameRate: 30,
                appliedFrameRate: 30.09,
                requestedZoomFactor: 1
            )
        )
        XCTAssertNil(belowThreshold.cinematicFrameRate)

        let rounded = SingleCameraSettingsReconciliationPolicy.reconcile(
            .init(
                mode: .cinematic,
                requestedPhotoResolution: .init(width: 8_064, height: 6_048),
                requestedVideoResolution: .init(width: 1_920, height: 1_080),
                requestedFrameRate: 30,
                appliedFrameRate: 30.11,
                requestedZoomFactor: 1
            )
        )
        XCTAssertEqual(rounded.cinematicFrameRate, 30)

        let slowMotion = SingleCameraSettingsReconciliationPolicy.reconcile(
            .init(
                mode: .slowMotion,
                requestedPhotoResolution: .init(width: 8_064, height: 6_048),
                requestedVideoResolution: .init(width: 1_920, height: 1_080),
                requestedFrameRate: 240,
                appliedFrameRate: 239.5,
                requestedZoomFactor: 1
            )
        )
        XCTAssertEqual(slowMotion.slowMotionFrameRate, 239.5)
        XCTAssertNil(slowMotion.cinematicFrameRate)

        let slowMotionNoOp = SingleCameraSettingsReconciliationPolicy.reconcile(
            .init(
                mode: .slowMotion,
                requestedPhotoResolution: .init(width: 8_064, height: 6_048),
                requestedVideoResolution: .init(width: 1_920, height: 1_080),
                requestedFrameRate: 240,
                appliedFrameRate: 240,
                requestedZoomFactor: 1
            )
        )
        XCTAssertNil(slowMotionNoOp.slowMotionFrameRate)
    }

    func testCinematicResolutionFrameRateAndZoomCanReconcileTogether() {
        let result = SingleCameraSettingsReconciliationPolicy.reconcile(
            .init(
                mode: .cinematic,
                requestedPhotoResolution: .init(width: 8_064, height: 6_048),
                requestedVideoResolution: .init(width: 3_840, height: 2_160),
                activeVideoResolution: .init(width: 1_920, height: 1_080),
                requestedFrameRate: 30,
                appliedFrameRate: 24.4,
                requestedZoomFactor: 1,
                appliedZoomFactor: 1.25
            )
        )

        XCTAssertNotNil(result.videoResolutionFallback)
        XCTAssertEqual(result.cinematicFrameRate, 24)
        XCTAssertEqual(result.cinematicZoomFactor, 1.25)
    }

    func testCinematicZoomRequiresAvailableReadbackAndThreshold() {
        let unavailable = SingleCameraSettingsReconciliationPolicy.reconcile(
            .init(
                mode: .cinematic,
                requestedPhotoResolution: .init(width: 8_064, height: 6_048),
                requestedVideoResolution: .init(width: 1_920, height: 1_080),
                requestedFrameRate: 30,
                requestedZoomFactor: 1,
                appliedZoomFactor: nil
            )
        )
        XCTAssertNil(unavailable.cinematicZoomFactor)

        let withinThreshold = SingleCameraSettingsReconciliationPolicy.reconcile(
            .init(
                mode: .cinematic,
                requestedPhotoResolution: .init(width: 8_064, height: 6_048),
                requestedVideoResolution: .init(width: 1_920, height: 1_080),
                requestedFrameRate: 30,
                requestedZoomFactor: 1,
                appliedZoomFactor: 1.009
            )
        )
        XCTAssertNil(withinThreshold.cinematicZoomFactor)

        let applied = SingleCameraSettingsReconciliationPolicy.reconcile(
            .init(
                mode: .cinematic,
                requestedPhotoResolution: .init(width: 8_064, height: 6_048),
                requestedVideoResolution: .init(width: 1_920, height: 1_080),
                requestedFrameRate: 30,
                requestedZoomFactor: 1,
                appliedZoomFactor: 1.02
            )
        )
        XCTAssertEqual(applied.cinematicZoomFactor, 1.02)
    }
}
