import CameraContracts
import XCTest
@testable import CameraModesKit

final class SingleCameraPreviewRoutePolicyTests: XCTestCase {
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
