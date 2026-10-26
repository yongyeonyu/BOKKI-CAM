import XCTest
@testable import StillModes

/// TFIX1026A: pins which still captures must keep Apple's deferred photo
/// delivery off. A proxy capture cannot carry app-rendered pixels, so every
/// path listed here has to force the switch off before the session is
/// configured — otherwise the 24MP path silently returns ungraded, uncropped or
/// unlevelled photos while 12MP and 48MP look correct.
final class StillPhotoBakedEffectPolicyTests: XCTestCase {
    func testPlainPhotoNeedsNoBaking() {
        XCTAssertFalse(StillPhotoBakedEffectPolicy.requiresBakedEffects(facts()))
    }

    func testCreativeLUTForcesBaking() {
        XCTAssertTrue(StillPhotoBakedEffectPolicy.requiresBakedEffects(
            facts(hasCreativeLUT: true)
        ))
    }

    func testRegionalLUTForcesBaking() {
        XCTAssertTrue(StillPhotoBakedEffectPolicy.requiresBakedEffects(
            facts(regionalLUTHasEffect: true)
        ))
    }

    func testSoftwareApertureForcesBaking() {
        XCTAssertTrue(StillPhotoBakedEffectPolicy.requiresBakedEffects(
            facts(softwareApertureActive: true)
        ))
    }

    func testPortraitLightingForcesBaking() {
        XCTAssertTrue(StillPhotoBakedEffectPolicy.requiresBakedEffects(
            facts(portraitRenderingRequired: true)
        ))
    }

    func testRawNeverBakes() {
        XCTAssertFalse(StillPhotoBakedEffectPolicy.requiresBakedEffects(
            facts(hasCreativeLUT: true, usesProcessedPhoto: false)
        ))
        XCTAssertFalse(StillPhotoBakedEffectPolicy.requiresBakedEffects(
            facts(usesProcessedPhoto: false, cropsPhotoAspect: true)
        ))
        XCTAssertFalse(StillPhotoBakedEffectPolicy.requiresBakedEffects(
            facts(usesProcessedPhoto: false, horizonLockEnabled: true)
        ))
    }

    func testPhotoAspectCropForcesBaking() {
        XCTAssertTrue(StillPhotoBakedEffectPolicy.requiresBakedEffects(
            facts(cropsPhotoAspect: true)
        ))
    }

    func testPortraitAspectCropForcesBaking() {
        XCTAssertTrue(StillPhotoBakedEffectPolicy.requiresBakedEffects(
            facts(portraitCropsAspect: true)
        ))
    }

    func testHorizonLockForcesBaking() {
        XCTAssertTrue(StillPhotoBakedEffectPolicy.requiresBakedEffects(
            facts(horizonLockEnabled: true)
        ))
    }

    func testPortraitCropRatioMatchesTheFourByThreeRaster() {
        // 4032x3024, 5712x4284 and 8064x6048 are all 4:3.
        XCTAssertFalse(StillPhotoBakedEffectPolicy.portraitCropsAspect(longShortRatio: 4032.0 / 3024.0))
        XCTAssertFalse(StillPhotoBakedEffectPolicy.portraitCropsAspect(longShortRatio: 5712.0 / 4284.0))
        XCTAssertFalse(StillPhotoBakedEffectPolicy.portraitCropsAspect(longShortRatio: 8064.0 / 6048.0))
        // A square sensor-menu size and 16:9 both need the crop.
        XCTAssertTrue(StillPhotoBakedEffectPolicy.portraitCropsAspect(longShortRatio: 1.0))
        XCTAssertTrue(StillPhotoBakedEffectPolicy.portraitCropsAspect(longShortRatio: 16.0 / 9.0))
    }

    private func facts(
        hasCreativeLUT: Bool = false,
        regionalLUTHasEffect: Bool = false,
        softwareApertureActive: Bool = false,
        portraitRenderingRequired: Bool = false,
        usesProcessedPhoto: Bool = true,
        cropsPhotoAspect: Bool = false,
        portraitCropsAspect: Bool = false,
        horizonLockEnabled: Bool = false
    ) -> StillPhotoBakedEffectFacts {
        StillPhotoBakedEffectFacts(
            hasCreativeLUT: hasCreativeLUT,
            regionalLUTHasEffect: regionalLUTHasEffect,
            softwareApertureActive: softwareApertureActive,
            portraitRenderingRequired: portraitRenderingRequired,
            usesProcessedPhoto: usesProcessedPhoto,
            cropsPhotoAspect: cropsPhotoAspect,
            portraitCropsAspect: portraitCropsAspect,
            horizonLockEnabled: horizonLockEnabled
        )
    }
}
