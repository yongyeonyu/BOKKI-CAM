import XCTest
@testable import StillModes

final class StillPhotoOutputQualityPlanTests: XCTestCase {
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
        supportsHEVC: Bool = true
    ) -> StillPhotoOutputQualityFacts {
        StillPhotoOutputQualityFacts(
            usesProcessedPhoto: usesProcessedPhoto,
            effectiveQuality: effectiveQuality,
            requestedPhotoPixels: requestedPhotoPixels,
            supportsZeroShutterLag: supportsZeroShutterLag,
            supportsResponsiveCapture: supportsResponsiveCapture,
            supportsDeferredPhotoDelivery: supportsDeferredPhotoDelivery,
            supportsContentAwareDistortionCorrection: supportsContentAwareDistortionCorrection,
            supportsHEVC: supportsHEVC
        )
    }
}
