import XCTest
@testable import StillModes

final class StillPhotoOutputQualityPlanTests: XCTestCase {
    // NIGHTAUTO1027
    func testNightRaisesOnlyBalancedToQualityWhenTheOutputAllowsIt() {
        XCTAssertEqual(StillPhotoOutputQualityPrioritization.balanced.upgradedForNight(true, maximum: .quality), .quality)
        XCTAssertEqual(StillPhotoOutputQualityPrioritization.balanced.upgradedForNight(false, maximum: .quality), .balanced)
        XCTAssertEqual(StillPhotoOutputQualityPrioritization.speed.upgradedForNight(true, maximum: .quality), .speed)
        XCTAssertEqual(StillPhotoOutputQualityPrioritization.balanced.upgradedForNight(true, maximum: .balanced), .balanced)
        XCTAssertEqual(StillPhotoOutputQualityPrioritization.quality.upgradedForNight(true, maximum: .quality), .quality)
    }

    func testProcessedMaximumQualityEnablesSupportedPipelineFeatures() {
        let plan = StillPhotoOutputQualityPlan.resolve(facts: facts(
            usesProcessedPhoto: true,
            effectiveQuality: .maximum,
            requestedPhotoPixels: 24_000_000,
            supportsZeroShutterLag: true,
            supportsResponsiveCapture: true,
            supportsDeferredPhotoDelivery: true,
            supportsContentAwareDistortionCorrection: true,
            supportsHEVC: true
        ))

        XCTAssertEqual(plan.maxPhotoQualityPrioritization, .quality)
        XCTAssertTrue(plan.isZeroShutterLagEnabled)
        XCTAssertTrue(plan.isResponsiveCaptureEnabled)
        XCTAssertFalse(plan.isFastCapturePrioritizationEnabled)
        XCTAssertTrue(plan.isAutoDeferredPhotoDeliveryEnabled)
        XCTAssertTrue(plan.isContentAwareDistortionCorrectionEnabled)
    }

    func testRawPhotoDisablesProcessedPipelineFeatures() {
        let plan = StillPhotoOutputQualityPlan.resolve(facts: facts(
            usesProcessedPhoto: false,
            effectiveQuality: .maximum,
            requestedPhotoPixels: 24_000_000,
            supportsZeroShutterLag: true,
            supportsResponsiveCapture: true,
            supportsDeferredPhotoDelivery: true,
            supportsContentAwareDistortionCorrection: true,
            supportsHEVC: true
        ))

        XCTAssertFalse(plan.isZeroShutterLagEnabled)
        XCTAssertFalse(plan.isResponsiveCaptureEnabled)
        XCTAssertFalse(plan.isAutoDeferredPhotoDeliveryEnabled)
        XCTAssertFalse(plan.isContentAwareDistortionCorrectionEnabled)
    }

    func testEconomyQualityDisablesZeroShutterLagAndResponsiveCapture() {
        let plan = StillPhotoOutputQualityPlan.resolve(facts: facts(
            effectiveQuality: .economy,
            supportsZeroShutterLag: true,
            supportsResponsiveCapture: true
        ))

        XCTAssertFalse(plan.isZeroShutterLagEnabled)
        XCTAssertFalse(plan.isResponsiveCaptureEnabled)
    }

    func testDeferredDeliveryRequiresSupportedPixelWindowAndHEVC() {
        let highResolution = StillPhotoOutputQualityPlan.resolve(facts: facts(
            requestedPhotoPixels: 48_000_000,
            supportsDeferredPhotoDelivery: true,
            supportsHEVC: true
        ))
        let jpegOnly = StillPhotoOutputQualityPlan.resolve(facts: facts(
            requestedPhotoPixels: 24_000_000,
            supportsDeferredPhotoDelivery: true,
            supportsHEVC: false
        ))

        XCTAssertFalse(highResolution.isAutoDeferredPhotoDeliveryEnabled)
        XCTAssertFalse(jpegOnly.isAutoDeferredPhotoDeliveryEnabled)
    }

    /// TFIX1026A: the 24MP path is the only one inside Apple's deferred pixel
    /// window. A capture that bakes a LUT (or a crop, a levelling, portrait
    /// lighting) must not use deferred delivery, or the work is discarded when
    /// Photos replaces the proxy.
    func testDeferredDeliveryIsDisabledWhenTheCaptureBakesEffects() {
        let plain = StillPhotoOutputQualityPlan.resolve(facts: facts(
            requestedPhotoPixels: 24_470_208,
            supportsDeferredPhotoDelivery: true,
            supportsHEVC: true
        ))
        let baked = StillPhotoOutputQualityPlan.resolve(facts: facts(
            requestedPhotoPixels: 24_470_208,
            supportsDeferredPhotoDelivery: true,
            supportsHEVC: true,
            requiresBakedEffects: true
        ))

        XCTAssertTrue(plain.isAutoDeferredPhotoDeliveryEnabled)
        XCTAssertFalse(baked.isAutoDeferredPhotoDeliveryEnabled)
        // Turning the switch off must not cost the rest of the quality plan.
        XCTAssertEqual(baked.maxPhotoQualityPrioritization, .quality)
        XCTAssertTrue(baked.isZeroShutterLagEnabled)
    }

    func testDeferredDeliveryPixelWindowExcludes12And48Megapixels() {
        for pixels in [12_192_768, 48_771_072] {
            let plan = StillPhotoOutputQualityPlan.resolve(facts: facts(
                requestedPhotoPixels: pixels,
                supportsDeferredPhotoDelivery: true,
                supportsHEVC: true
            ))
            XCTAssertFalse(
                plan.isAutoDeferredPhotoDeliveryEnabled,
                "\(pixels)px must stay outside the deferred window"
            )
        }
    }

    func testNoOpStateProducesNoChanges() {
        let plan = StillPhotoOutputQualityPlan.resolve(facts: facts())
        let state = StillPhotoOutputQualityState(
            maxPhotoQualityPrioritization: .quality,
            isZeroShutterLagEnabled: true,
            isResponsiveCaptureEnabled: true,
            isFastCapturePrioritizationEnabled: false,
            isAutoDeferredPhotoDeliveryEnabled: true,
            isContentAwareDistortionCorrectionEnabled: true
        )

        XCTAssertTrue(plan.changes(from: state).isEmpty)
    }

    func testChangesIdentifyOnlyTheMismatchedSetter() {
        let plan = StillPhotoOutputQualityPlan.resolve(facts: facts())
        let state = StillPhotoOutputQualityState(
            maxPhotoQualityPrioritization: .quality,
            isZeroShutterLagEnabled: false,
            isResponsiveCaptureEnabled: true,
            isFastCapturePrioritizationEnabled: false,
            isAutoDeferredPhotoDeliveryEnabled: true,
            isContentAwareDistortionCorrectionEnabled: true
        )

        XCTAssertEqual(plan.changes(from: state), [.zeroShutterLag])
    }

    private func facts(
        usesProcessedPhoto: Bool = true,
        effectiveQuality: StillPhotoOutputQualityLevel = .maximum,
        requestedPhotoPixels: Int = 24_000_000,
        supportsZeroShutterLag: Bool = true,
        supportsResponsiveCapture: Bool = true,
        supportsDeferredPhotoDelivery: Bool = true,
        supportsContentAwareDistortionCorrection: Bool = true,
        supportsHEVC: Bool = true,
        requiresBakedEffects: Bool = false
    ) -> StillPhotoOutputQualityFacts {
        StillPhotoOutputQualityFacts(
            usesProcessedPhoto: usesProcessedPhoto,
            effectiveQuality: effectiveQuality,
            requestedPhotoPixels: requestedPhotoPixels,
            supportsZeroShutterLag: supportsZeroShutterLag,
            supportsResponsiveCapture: supportsResponsiveCapture,
            supportsDeferredPhotoDelivery: supportsDeferredPhotoDelivery,
            supportsContentAwareDistortionCorrection: supportsContentAwareDistortionCorrection,
            supportsHEVC: supportsHEVC,
            requiresBakedEffects: requiresBakedEffects
        )
    }
}
