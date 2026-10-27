import CameraContracts
import XCTest
@testable import CameraModesKit

final class SingleCameraPreviewFrameDeliveryPolicyTests: XCTestCase {
    func testOrdinaryModesDoNotRequestSoftwareFrames() {
        let modes: [CameraMode] = [
            .photo, .portrait, .spatialPhoto, .video,
            .cinematic, .slowMotion, .timeLapse, .spatialVideo
        ]
        for mode in modes {
            XCTAssertFalse(requiresFrames(mode), "Unexpected frame demand for \(mode)")
        }
    }

    func testMultiCameraAndMultiPhotoModesDoNotRequestSingleCameraFrames() {
        let modes: [CameraMode] = [.dualCapture, .creator, .multiPhoto]
        for mode in modes {
            XCTAssertFalse(requiresFrames(mode, lut: true, analysis: true))
        }
    }

    func testDualAspectRequestsFramesOnlyForSharedLensPreview() {
        XCTAssertTrue(requiresFrames(.dualAspect, independentDualAspectLenses: false))
        XCTAssertFalse(requiresFrames(.dualAspect, independentDualAspectLenses: true))
    }

    func testRemovedPanoramaNeverRequestsFrames() {
        XCTAssertFalse(requiresFrames(.pano))
        XCTAssertFalse(requiresFrames(.pano, horizonLock: true, lut: true, analysis: true))
    }

    func testHorizonLockRequestsFramesForVideoCinematicAndPhotoFamilies() {
        let photoAndVideoModes: [CameraMode] = [.video, .cinematic, .photo, .portrait, .spatialPhoto]
        for mode in photoAndVideoModes {
            XCTAssertTrue(
                requiresFrames(mode, horizonLock: true),
                "Missing Horizon Lock demand for \(mode)"
            )
        }
        let otherVideoModes: [CameraMode] = [.slowMotion, .timeLapse, .spatialVideo]
        for mode in otherVideoModes {
            XCTAssertFalse(
                requiresFrames(mode, horizonLock: true),
                "Unexpected Horizon Lock demand for \(mode)"
            )
        }
    }

    func testPreviewEffectsRequestFramesInTheirSupportedModes() {
        XCTAssertTrue(requiresFrames(.video, lut: true))
        XCTAssertTrue(requiresFrames(.video, qualityLab: true))
        XCTAssertTrue(requiresFrames(.photo, analysis: true))
        XCTAssertTrue(requiresFrames(.portrait, portraitLighting: true))
        XCTAssertFalse(requiresFrames(.photo, portraitLighting: true))
    }

    func testPORTRA1003ApertureAloneRequestsFramesWithoutLightingOrLUT() {
        for mode: CameraMode in [.portrait, .photo] {
            XCTAssertTrue(SingleCameraPreviewFrameDeliveryPolicy.requiresSoftwarePreviewFrames(
                mode: mode, dualAspectUsesIndependentLenses: false, horizonLockEnabled: false,
                lutRequiresFrames: false, qualityLabEnabled: false, analysisOverlaysEnabled: false,
                portraitLightingEnabled: false, softwareApertureEnabled: true
            ))
        }
        XCTAssertFalse(SingleCameraPreviewFrameDeliveryPolicy.requiresSoftwarePreviewFrames(
            mode: .multiPhoto, dualAspectUsesIndependentLenses: false, horizonLockEnabled: false,
            lutRequiresFrames: false, qualityLabEnabled: false, analysisOverlaysEnabled: false,
            portraitLightingEnabled: false, softwareApertureEnabled: true
        ))
    }

    // ACTIONNATIVE1027: action lookahead keeps analysis overlays off the frame tap.
    func testActionPreviewNativeKeepsAnalysisOverlaysOffTheFrameTap() {
        XCTAssertTrue(requiresFrames(.video, analysis: true))
        XCTAssertFalse(SingleCameraPreviewFrameDeliveryPolicy.requiresSoftwarePreviewFrames(
            mode: .video, dualAspectUsesIndependentLenses: false, horizonLockEnabled: false,
            lutRequiresFrames: false, qualityLabEnabled: false, analysisOverlaysEnabled: true,
            portraitLightingEnabled: false, actionPreviewNative: true
        ))
    }

    private func requiresFrames(
        _ mode: CameraMode,
        independentDualAspectLenses: Bool = false,
        horizonLock: Bool = false,
        lut: Bool = false,
        qualityLab: Bool = false,
        analysis: Bool = false,
        portraitLighting: Bool = false
    ) -> Bool {
        SingleCameraPreviewFrameDeliveryPolicy.requiresSoftwarePreviewFrames(
            mode: mode,
            dualAspectUsesIndependentLenses: independentDualAspectLenses,
            horizonLockEnabled: horizonLock,
            lutRequiresFrames: lut,
            qualityLabEnabled: qualityLab,
            analysisOverlaysEnabled: analysis,
            portraitLightingEnabled: portraitLighting
        )
    }
}
