import CameraContracts
import XCTest
@testable import CameraModesKit

final class SingleCameraPreviewRoutePolicyTests: XCTestCase {
    func testStabilizedVideoRouteRequiresFramesAndFallbackKeepsItsReason() {
        for mode in [CameraMode.video, .photo, .portrait, .creator, .dualCapture] {
            let decision = SingleCameraPreviewRoutePolicy.resolve(
                mode: mode, hasPreviewLUT: false, hasRegionalLUT: false,
                horizonLockEnabled: false, portraitLightingEnabled: false,
                stabilizedVideoPreviewEnabled: true
            )
            let delivered = SingleCameraPreviewFrameDeliveryPolicy.requiresSoftwarePreviewFrames(
                mode: mode, dualAspectUsesIndependentLenses: false,
                horizonLockEnabled: false, lutRequiresFrames: false, qualityLabEnabled: false,
                analysisOverlaysEnabled: false, portraitLightingEnabled: false,
                stabilizedVideoPreviewEnabled: true
            )
            XCTAssertEqual(decision.route, mode == .video ? .processedFrames : .nativePreview)
            XCTAssertEqual(delivered, mode == .video,
                           "A stabilized render route must not be left without frames")
            let fallback = decision.overriding(route: .nativePreview)
            XCTAssertTrue(fallback.stabilizedVideoPreviewEnabled)
            XCTAssertEqual(fallback.route, .nativePreview)
        }
    }

    func testNativePreviewIsUsedWhenNoProcessedEffectIsActive() {
        let decision = resolve(.photo)

        XCTAssertEqual(decision.route, .nativePreview)
        XCTAssertFalse(decision.hasPreviewLUT)
        XCTAssertFalse(decision.hasRegionalLUT)
    }

    func testLUTAndRegionalEffectsUseProcessedFrames() {
        XCTAssertEqual(resolve(.video, previewLUT: true).route, .processedFrames)
        XCTAssertEqual(resolve(.photo, regionalLUT: true).route, .processedFrames)
    }

    func testHorizonLockAppliesToVideoCinematicAndPhotoFamilies() {
        for mode in [CameraMode.video, .cinematic, .photo, .portrait, .spatialPhoto] {
            XCTAssertEqual(resolve(mode, horizonLock: true).route, .processedFrames)
        }
        for mode in [CameraMode.slowMotion, .timeLapse, .spatialVideo] {
            XCTAssertEqual(resolve(mode, horizonLock: true).route, .nativePreview)
        }
    }

    func testPortraitLightingOnlySelectsProcessedPortraitPreview() {
        XCTAssertEqual(resolve(.portrait, portraitLighting: true).route, .processedFrames)
        XCTAssertEqual(resolve(.photo, portraitLighting: true).route, .nativePreview)
    }

    private func resolve(
        _ mode: CameraMode,
        previewLUT: Bool = false,
        regionalLUT: Bool = false,
        horizonLock: Bool = false,
        portraitLighting: Bool = false
    ) -> SingleCameraPreviewRouteDecision {
        SingleCameraPreviewRoutePolicy.resolve(
            mode: mode,
            hasPreviewLUT: previewLUT,
            hasRegionalLUT: regionalLUT,
            horizonLockEnabled: horizonLock,
            portraitLightingEnabled: portraitLighting
        )
    }
}
