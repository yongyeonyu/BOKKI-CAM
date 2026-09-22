import CameraContracts
import XCTest
@testable import StillModes

final class StillPhotoCaptureSettingsPlanTests: XCTestCase {
    func testProcessedCodecsSelectSupportedEncodingAndKeepAutomaticFallback() throws {
        XCTAssertEqual(try plan(codec: .heif, supportsHEIF: true).encoding, .heif)
        XCTAssertEqual(try plan(codec: .heif, supportsHEIF: false).encoding, .automatic)
        XCTAssertEqual(try plan(codec: .jpeg, supportsJPEG: true).encoding, .jpeg)
        XCTAssertEqual(try plan(codec: .jpeg, supportsJPEG: false).encoding, .automatic)
    }

    func testRAWRequiresAppleProRAWPixelFormat() throws {
        XCTAssertEqual(
            try plan(codec: .raw, appleProRAWPixelFormat: 1_234).encoding,
            .appleProRAW(pixelFormat: 1_234)
        )
        XCTAssertThrowsError(try plan(codec: .raw, appleProRAWPixelFormat: nil)) { error in
            XCTAssertEqual(
                error as? StillPhotoCaptureSettingsPlanError,
                .appleProRAWUnavailable
            )
        }
    }

    func testQualityPolicyAndOutputMaximumDetermineFinalPrioritization() throws {
        XCTAssertEqual(
            try plan(requestedQualityPrioritization: .speed).photoQualityPrioritization,
            .speed
        )
        XCTAssertEqual(try plan(effectiveQuality: .economy).photoQualityPrioritization, .speed)
        XCTAssertEqual(try plan(effectiveQuality: .balanced).photoQualityPrioritization, .balanced)
        XCTAssertEqual(try plan(effectiveQuality: .enhanced).photoQualityPrioritization, .quality)
        XCTAssertEqual(
            try plan(maximumQualityPrioritization: .balanced).photoQualityPrioritization,
            .balanced
        )
        XCTAssertEqual(
            try plan(maximumQualityPrioritization: .speed).photoQualityPrioritization,
            .speed
        )
    }

    func testFlashOverrideIsPresentOnlyWhenRequestedModeIsSupported() throws {
        XCTAssertEqual(
            try plan(requestedFlashMode: .on, isRequestedFlashModeSupported: true).flashMode,
            .on
        )
        XCTAssertNil(
            try plan(requestedFlashMode: .auto, isRequestedFlashModeSupported: false).flashMode
        )
    }

    func testDepthAndMatteRequireDepthRequestAndEnabledDelivery() throws {
        let portrait = try plan(
            requestsDepthData: true,
            isDepthDataDeliveryEnabled: true,
            isPortraitEffectsMatteDeliveryEnabled: true
        )
        XCTAssertTrue(portrait.isDepthDataDeliveryEnabled)
        XCTAssertTrue(portrait.embedsDepthDataInPhoto)
        XCTAssertTrue(portrait.embedsPortraitEffectsMatteInPhoto)

        let disabled = try plan(
            requestsDepthData: true,
            isDepthDataDeliveryEnabled: false,
            isPortraitEffectsMatteDeliveryEnabled: true
        )
        XCTAssertFalse(disabled.isDepthDataDeliveryEnabled)
        XCTAssertFalse(disabled.embedsDepthDataInPhoto)
        XCTAssertFalse(disabled.embedsPortraitEffectsMatteInPhoto)
    }

    func testRAWRetainsRequestedDepthButDisablesProcessedEnhancements() throws {
        let raw = try plan(
            codec: .raw,
            appleProRAWPixelFormat: 9_876,
            requestsDepthData: true,
            isDepthDataDeliveryEnabled: true,
            isPortraitEffectsMatteDeliveryEnabled: true,
            supportsVirtualDeviceFusion: true,
            isContentAwareDistortionCorrectionEnabled: true,
            supportsContentAwareDistortionCorrection: true
        )

        XCTAssertTrue(raw.isDepthDataDeliveryEnabled)
        XCTAssertTrue(raw.embedsPortraitEffectsMatteInPhoto)
        XCTAssertFalse(raw.isAutoVirtualDeviceFusionEnabled)
        XCTAssertFalse(raw.isAutoContentAwareDistortionCorrectionEnabled)
    }

    func testProcessedEnhancementsRemainCapabilityGatedAfterCodecFallback() throws {
        let fallback = try plan(
            codec: .heif,
            supportsHEIF: false,
            supportsVirtualDeviceFusion: true,
            isContentAwareDistortionCorrectionEnabled: true,
            supportsContentAwareDistortionCorrection: true
        )
        XCTAssertEqual(fallback.encoding, .automatic)
        XCTAssertTrue(fallback.isAutoVirtualDeviceFusionEnabled)
        XCTAssertTrue(fallback.isAutoContentAwareDistortionCorrectionEnabled)

        let unsupportedDistortion = try plan(
            supportsVirtualDeviceFusion: false,
            isContentAwareDistortionCorrectionEnabled: true,
            supportsContentAwareDistortionCorrection: false
        )
        XCTAssertFalse(unsupportedDistortion.isAutoVirtualDeviceFusionEnabled)
        XCTAssertFalse(unsupportedDistortion.isAutoContentAwareDistortionCorrectionEnabled)
    }

    private func plan(
        codec: PhotoCodec = .heif,
        appleProRAWPixelFormat: UInt32? = nil,
        supportsHEIF: Bool = true,
        supportsJPEG: Bool = true,
        requestedFlashMode: StillPhotoCaptureFlashMode = .auto,
        isRequestedFlashModeSupported: Bool = true,
        requestsDepthData: Bool = false,
        isDepthDataDeliveryEnabled: Bool = false,
        isPortraitEffectsMatteDeliveryEnabled: Bool = false,
        requestedQualityPrioritization: StillPhotoOutputQualityPrioritization = .quality,
        effectiveQuality: StillPhotoOutputQualityLevel = .maximum,
        maximumQualityPrioritization: StillPhotoOutputQualityPrioritization = .quality,
        supportsVirtualDeviceFusion: Bool = true,
        isContentAwareDistortionCorrectionEnabled: Bool = true,
        supportsContentAwareDistortionCorrection: Bool = true
    ) throws -> StillPhotoCaptureSettingsPlan {
        try StillPhotoCaptureSettingsPlan.resolve(facts: .init(
            requestedCodec: codec,
            appleProRAWPixelFormat: appleProRAWPixelFormat,
            supportsHEIF: supportsHEIF,
            supportsJPEG: supportsJPEG,
            requestedFlashMode: requestedFlashMode,
            isRequestedFlashModeSupported: isRequestedFlashModeSupported,
            requestsDepthData: requestsDepthData,
            isDepthDataDeliveryEnabled: isDepthDataDeliveryEnabled,
            isPortraitEffectsMatteDeliveryEnabled: isPortraitEffectsMatteDeliveryEnabled,
            requestedQualityPrioritization: requestedQualityPrioritization,
            effectiveQuality: effectiveQuality,
            maximumQualityPrioritization: maximumQualityPrioritization,
            supportsVirtualDeviceFusion: supportsVirtualDeviceFusion,
            isContentAwareDistortionCorrectionEnabled: isContentAwareDistortionCorrectionEnabled,
            supportsContentAwareDistortionCorrection: supportsContentAwareDistortionCorrection
        ))
    }
}
