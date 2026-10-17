import CoreVideo
import XCTest
@testable import StillModes

final class StillModeFormatSelectionPolicyTests: XCTestCase {
    func testPreviewDepthFormatFiltersFPSAndUsesLargestRaster() throws {
        let formats = [
            previewDepthFormat(
                order: 0,
                size: (4_032, 3_024),
                frameRates: [(24, 30)],
                pixelFormat: kCVPixelFormatType_DepthFloat32
            ),
            previewDepthFormat(order: 1, size: (1_920, 1_080), frameRates: [(60, 120)]),
            previewDepthFormat(order: 2, size: (1_280, 720), frameRates: [(24, 120)])
        ]

        XCTAssertEqual(
            StillModeFormatSelectionPolicy.selectPreviewDepthFormatDeviceOrder(
                from: formats,
                requestedFrameRate: 60
            ),
            1
        )
        XCTAssertEqual(
            StillModeFormatSelectionPolicy.selectPreviewDepthFormatDeviceOrder(
                from: formats,
                requestedFrameRate: 0
            ),
            0
        )
    }

    func testPreviewDepthFormatPrefersFloat32AndPreservesNativeOrderOnTies() {
        let formats = [
            previewDepthFormat(order: 0, pixelFormat: 0xDEAD_BEEF),
            previewDepthFormat(order: 1, pixelFormat: kCVPixelFormatType_DepthFloat32),
            previewDepthFormat(order: 2, pixelFormat: kCVPixelFormatType_DepthFloat32)
        ]

        XCTAssertEqual(
            StillModeFormatSelectionPolicy.selectPreviewDepthFormatDeviceOrder(
                from: formats,
                requestedFrameRate: 30
            ),
            1
        )
    }

    func testPreviewDepthFormatReturnsNilWithoutEligibleCandidate() {
        let formats = [previewDepthFormat(order: 0, frameRates: [(24, 30)])]

        XCTAssertNil(StillModeFormatSelectionPolicy.selectPreviewDepthFormatDeviceOrder(
            from: formats,
            requestedFrameRate: 60
        ))
        XCTAssertNil(StillModeFormatSelectionPolicy.selectPreviewDepthFormatDeviceOrder(
            from: [],
            requestedFrameRate: 30
        ))
    }

    func testExactPhotoDimensionsWinBeforeFormatRanking() throws {
        let formats = [
            photoFormat(
                order: 0,
                preview: (4_032, 3_024),
                photoDimensions: [(8_064, 6_048)],
                highestQuality: true
            ),
            photoFormat(
                order: 1,
                preview: (1_920, 1_080),
                photoDimensions: [(5_712, 4_284)]
            )
        ]

        let selection = try XCTUnwrap(StillModeFormatSelectionPolicy.selectPhotoFormatDeviceOrder(
            from: formats,
            requestedDimensions: dimensions(5_712, 4_284),
            requiresDepth: false
        ))

        XCTAssertEqual(selection, 1)
    }

    func testPortraitRequiresDepthCapableFormat() throws {
        let formats = [
            photoFormat(order: 0, photoDimensions: [(5_712, 4_284)]),
            photoFormat(order: 1, photoDimensions: [(4_032, 3_024)], supportsDepth: true)
        ]

        let selection = try XCTUnwrap(StillModeFormatSelectionPolicy.selectPhotoFormatDeviceOrder(
            from: formats,
            requestedDimensions: dimensions(5_712, 4_284),
            requiresDepth: true
        ))

        XCTAssertEqual(selection, 1)
        XCTAssertNil(StillModeFormatSelectionPolicy.selectPhotoFormatDeviceOrder(
            from: [formats[0]],
            requestedDimensions: dimensions(5_712, 4_284),
            requiresDepth: true
        ))
    }

    func testEquallyRankedFormatWithVariableApertureIsPreferred() throws {
        let formats = [
            photoFormat(order: 0, photoDimensions: [(4_032, 3_024)], supportsDepth: true, highestQuality: true),
            photoFormat(order: 1, photoDimensions: [(4_032, 3_024)], supportsDepth: true, highestQuality: true,
                        variableAperture: true)
        ]
        XCTAssertEqual(StillModeFormatSelectionPolicy.selectPhotoFormatDeviceOrder(
            from: formats, requestedDimensions: dimensions(4_032, 3_024), requiresDepth: true), 1)
    }

    func testVariableApertureNeverLowersQualityOrResolution() throws {
        let formats = [
            photoFormat(order: 0, photoDimensions: [(4_032, 3_024)], supportsDepth: true, highestQuality: true),
            photoFormat(order: 1, photoDimensions: [(4_032, 3_024)], supportsDepth: true, highQuality: true,
                        variableAperture: true),
            photoFormat(order: 2, preview: (1_920, 1_080), photoDimensions: [(4_032, 3_024)], supportsDepth: true,
                        highestQuality: true, variableAperture: true)
        ]
        XCTAssertEqual(StillModeFormatSelectionPolicy.selectPhotoFormatDeviceOrder(
            from: formats, requestedDimensions: dimensions(4_032, 3_024), requiresDepth: true), 0)
    }

    func testPhotoQualityRanksAbovePreviewResolution() throws {
        let formats = [
            photoFormat(
                order: 0,
                preview: (1_920, 1_080),
                highQuality: true
            ),
            photoFormat(
                order: 1,
                preview: (4_032, 3_024),
                highestQuality: true
            )
        ]

        let selection = try XCTUnwrap(StillModeFormatSelectionPolicy.selectPhotoFormatDeviceOrder(
            from: formats,
            requestedDimensions: dimensions(4_032, 3_024),
            requiresDepth: false
        ))

        XCTAssertEqual(selection, 1)
    }

    func testHighPhotoQualityRanksAboveUnsupportedFormat() throws {
        let formats = [
            photoFormat(order: 0, preview: (4_032, 3_024)),
            photoFormat(order: 1, preview: (1_920, 1_080), highQuality: true)
        ]

        let selection = try XCTUnwrap(StillModeFormatSelectionPolicy.selectPhotoFormatDeviceOrder(
            from: formats,
            requestedDimensions: dimensions(4_032, 3_024),
            requiresDepth: false
        ))

        XCTAssertEqual(selection, 1)
    }

    func testPreviewResolutionRanksAboveFrameRate() throws {
        let formats = [
            photoFormat(order: 0, preview: (1_920, 1_080), frameRates: [(30, 60)]),
            photoFormat(order: 1, preview: (4_032, 3_024), frameRates: [(24, 30)])
        ]

        let selection = try XCTUnwrap(StillModeFormatSelectionPolicy.selectPhotoFormatDeviceOrder(
            from: formats,
            requestedDimensions: dimensions(4_032, 3_024),
            requiresDepth: false
        ))

        XCTAssertEqual(selection, 1)
    }

    func testFrameRateRanksAboveMaximumPhotoPixels() throws {
        let formats = [
            photoFormat(order: 0, frameRates: [(24, 30)], photoDimensions: [(8_064, 6_048)]),
            photoFormat(order: 1, frameRates: [(30, 60)], photoDimensions: [(5_712, 4_284)])
        ]

        let selection = try XCTUnwrap(StillModeFormatSelectionPolicy.selectPhotoFormatDeviceOrder(
            from: formats,
            requestedDimensions: dimensions(4_032, 3_024),
            requiresDepth: false
        ))

        XCTAssertEqual(selection, 1)
    }

    func testMaximumPhotoPixelsBreakTheRemainingRankTie() throws {
        let formats = [
            photoFormat(order: 0, photoDimensions: [(5_712, 4_284)]),
            photoFormat(order: 1, photoDimensions: [(8_064, 6_048)])
        ]

        let selection = try XCTUnwrap(StillModeFormatSelectionPolicy.selectPhotoFormatDeviceOrder(
            from: formats,
            requestedDimensions: dimensions(4_032, 3_024),
            requiresDepth: false
        ))

        XCTAssertEqual(selection, 1)
    }

    func testPhotoFallbackUsesAllFormatsWhenNoneMaintainsRequestedPixels() throws {
        let formats = [
            photoFormat(order: 0, photoDimensions: [(4_032, 3_024)]),
            photoFormat(order: 1, photoDimensions: [(5_712, 4_284)], highestQuality: true)
        ]

        let selection = try XCTUnwrap(StillModeFormatSelectionPolicy.selectPhotoFormatDeviceOrder(
            from: formats,
            requestedDimensions: dimensions(8_064, 6_048),
            requiresDepth: false
        ))

        XCTAssertEqual(selection, 1)
    }

    func testPhotoFormatTieKeepsNativeOrder() throws {
        let formats = [photoFormat(order: 0), photoFormat(order: 1)]

        let selection = try XCTUnwrap(StillModeFormatSelectionPolicy.selectPhotoFormatDeviceOrder(
            from: formats,
            requestedDimensions: dimensions(4_032, 3_024),
            requiresDepth: false
        ))

        XCTAssertEqual(selection, 0)
    }

    func testPanoramaSelectsLargest30FPSFormatWithinPreviewLimit() throws {
        let formats = [
            panoramaFormat(order: 0, preview: (1_920, 1_080), frameRates: [(30, 30)]),
            panoramaFormat(order: 1, preview: (1_920, 1_440), frameRates: [(24, 60)]),
            panoramaFormat(order: 2, preview: (3_840, 2_160), frameRates: [(24, 30)])
        ]

        let selection = try XCTUnwrap(StillModeFormatSelectionPolicy.selectPanoramaFormatDeviceOrder(
            from: formats
        ))

        XCTAssertEqual(selection, 1)
    }

    func testPanoramaFallsBackToUnboundedFormatsWhenNoneFitPreviewLimit() throws {
        let formats = [
            panoramaFormat(order: 0, preview: (3_840, 2_160), frameRates: [(30, 60)]),
            panoramaFormat(order: 1, preview: (4_032, 3_024), frameRates: [(30, 30)])
        ]

        let selection = try XCTUnwrap(StillModeFormatSelectionPolicy.selectPanoramaFormatDeviceOrder(
            from: formats
        ))

        XCTAssertEqual(selection, 1)
    }

    func testPanoramaFallsBackToAllFormatsWhenNoFormatSupports30FPS() throws {
        let formats = [
            panoramaFormat(order: 0, preview: (1_920, 1_080), frameRates: [(24, 24)]),
            panoramaFormat(order: 1, preview: (1_920, 1_440), frameRates: [(20, 25)])
        ]

        let selection = try XCTUnwrap(StillModeFormatSelectionPolicy.selectPanoramaFormatDeviceOrder(
            from: formats
        ))

        XCTAssertEqual(selection, 1)
    }

    func testPanoramaFormatTieKeepsNativeOrder() throws {
        let formats = [panoramaFormat(order: 0), panoramaFormat(order: 1)]

        let selection = try XCTUnwrap(StillModeFormatSelectionPolicy.selectPanoramaFormatDeviceOrder(
            from: formats
        ))

        XCTAssertEqual(selection, 0)
    }

    func testPhotoOutputDimensionsPreferExactThenLargestNotAboveRequest() throws {
        let supported = [dimensions(4_032, 3_024), dimensions(5_712, 4_284), dimensions(8_064, 6_048)]

        XCTAssertEqual(
            StillModeFormatSelectionPolicy.selectPhotoOutputDimensions(
                from: supported,
                requestedDimensions: dimensions(5_712, 4_284)
            ),
            dimensions(5_712, 4_284)
        )
        XCTAssertEqual(
            StillModeFormatSelectionPolicy.selectPhotoOutputDimensions(
                from: supported,
                requestedDimensions: dimensions(6_000, 4_500)
            ),
            dimensions(5_712, 4_284)
        )
    }

    func testPhotoOutputDimensionsFallBackToSmallestOrNil() {
        let supported = [dimensions(5_712, 4_284), dimensions(8_064, 6_048)]

        XCTAssertEqual(
            StillModeFormatSelectionPolicy.selectPhotoOutputDimensions(
                from: supported,
                requestedDimensions: dimensions(4_032, 3_024)
            ),
            dimensions(5_712, 4_284)
        )
        XCTAssertNil(StillModeFormatSelectionPolicy.selectPhotoOutputDimensions(
            from: [],
            requestedDimensions: dimensions(4_032, 3_024)
        ))
    }

    private func photoFormat(
        order: Int,
        preview: (Int, Int) = (4_032, 3_024),
        frameRates: [(Double, Double)] = [(30, 60)],
        photoDimensions: [(Int, Int)] = [(4_032, 3_024)],
        supportsDepth: Bool = false,
        highQuality: Bool = false,
        highestQuality: Bool = false,
        variableAperture: Bool = false
    ) -> StillPhotoFormatFacts {
        StillPhotoFormatFacts(
            deviceOrder: order,
            previewWidth: preview.0,
            previewHeight: preview.1,
            frameRateRanges: frameRates.map { StillModeFrameRateRange(minimum: $0.0, maximum: $0.1) },
            supportedPhotoDimensions: photoDimensions.map { dimensions($0.0, $0.1) },
            supportsDepth: supportsDepth,
            isHighPhotoQualitySupported: highQuality,
            isHighestPhotoQualitySupported: highestQuality,
            supportsVariableAperture: variableAperture
        )
    }

    private func panoramaFormat(
        order: Int,
        preview: (Int, Int) = (1_920, 1_080),
        frameRates: [(Double, Double)] = [(30, 60)]
    ) -> PanoramaFormatFacts {
        PanoramaFormatFacts(
            deviceOrder: order,
            previewWidth: preview.0,
            previewHeight: preview.1,
            frameRateRanges: frameRates.map { StillModeFrameRateRange(minimum: $0.0, maximum: $0.1) }
        )
    }

    private func previewDepthFormat(
        order: Int,
        size: (Int, Int) = (1_920, 1_080),
        frameRates: [(Double, Double)] = [(30, 60)],
        pixelFormat: OSType = 0xDEAD_BEEF
    ) -> PreviewDepthFormatFacts {
        PreviewDepthFormatFacts(
            deviceOrder: order,
            width: size.0,
            height: size.1,
            frameRateRanges: frameRates.map {
                StillModeFrameRateRange(minimum: $0.0, maximum: $0.1)
            },
            pixelFormat: pixelFormat
        )
    }

    private func dimensions(_ width: Int, _ height: Int) -> StillPhotoDimensions {
        StillPhotoDimensions(width: width, height: height)
    }
}
