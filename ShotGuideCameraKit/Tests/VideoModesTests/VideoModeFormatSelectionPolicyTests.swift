import XCTest
@testable import CameraHardwareKit
@testable import VideoModes

final class VideoModeFormatSelectionPolicyTests: XCTestCase {
    func testSlowMotionApplies120FPSFloorAndCapsFallbackRate() throws {
        let format = makeFormat(order: 0, width: 1_920, height: 1_080, ranges: [(100, 150)])

        let floorSelection = try XCTUnwrap(VideoModeFormatSelectionPolicy.selectSlowMotion(
            from: [format],
            requestedFrameRate: 60,
            requiresFullSensorFormat: false
        ))
        XCTAssertEqual(floorSelection.effectiveFrameRate, 120)

        let fallbackSelection = try XCTUnwrap(VideoModeFormatSelectionPolicy.selectSlowMotion(
            from: [makeFormat(order: 0, width: 1_920, height: 1_080, ranges: [(120, 180)])],
            requestedFrameRate: 240,
            requiresFullSensorFormat: false
        ))
        XCTAssertEqual(fallbackSelection.effectiveFrameRate, 180)
    }

    func testSlowMotionRanksFrameRateBeforeRasterSize() throws {
        let formats = [
            makeFormat(order: 0, width: 4_032, height: 3_024, ranges: [(120, 120)]),
            makeFormat(order: 1, width: 1_920, height: 1_080, ranges: [(120, 240)])
        ]

        let selection = try XCTUnwrap(VideoModeFormatSelectionPolicy.selectSlowMotion(
            from: formats,
            requestedFrameRate: 240,
            requiresFullSensorFormat: false
        ))

        XCTAssertEqual(selection.deviceOrder, 1)
        XCTAssertEqual(selection.effectiveFrameRate, 240)
    }

    func testSlowMotionFullSensorRequestFiltersBeforeFallbackRanking() throws {
        let formats = [
            makeFormat(order: 0, width: 3_840, height: 2_160, ranges: [(120, 240)]),
            makeFormat(order: 1, width: 4_032, height: 3_024, ranges: [(120, 180)])
        ]

        let selection = try XCTUnwrap(VideoModeFormatSelectionPolicy.selectSlowMotion(
            from: formats,
            requestedFrameRate: 240,
            requiresFullSensorFormat: true
        ))

        XCTAssertEqual(selection.deviceOrder, 1)
        XCTAssertEqual(selection.effectiveFrameRate, 180)
        XCTAssertNil(VideoModeFormatSelectionPolicy.selectSlowMotion(
            from: [formats[0]],
            requestedFrameRate: 240,
            requiresFullSensorFormat: true
        ))
    }

    func testSlowMotionEligibilityRequiresA120FPSCapableRangeWithinRequest() {
        XCTAssertFalse(VideoModeFormatSelectionPolicy.supportsSlowMotion(
            from: [makeFormat(order: 0, width: 1_920, height: 1_080, ranges: [(30, 119)])],
            requestedFrameRate: 120
        ))
        XCTAssertTrue(VideoModeFormatSelectionPolicy.supportsSlowMotion(
            from: [makeFormat(order: 0, width: 1_920, height: 1_080, ranges: [(120, 240)])],
            requestedFrameRate: 240
        ))
    }

    func testCinematicSelectionRanksFrameRateThenZoomThenFormatScore() {
        let formats = [
            makeFormat(
                order: 0,
                width: 3_840,
                height: 2_160,
                ranges: [(24, 30)],
                supportsCinematic: true,
                cinematicRange: (24, 30),
                cinematicZoom: (1, 2)
            ),
            makeFormat(
                order: 1,
                width: 1_920,
                height: 1_080,
                ranges: [(24, 60)],
                supportsCinematic: true,
                cinematicRange: (24, 60),
                cinematicZoom: (7, 10)
            )
        ]

        let fpsSelection = VideoModeFormatSelectionPolicy.selectCinematic(
            from: formats,
            request: cinematicRequest(
                width: 1_920,
                height: 1_080,
                frameRate: 60,
                zoom: 8
            )
        )
        XCTAssertEqual(fpsSelection, 1)

        let zoomSelection = VideoModeFormatSelectionPolicy.selectCinematic(
            from: [
                formats[0],
                makeFormat(
                    order: 1,
                    width: 1_920,
                    height: 1_080,
                    ranges: [(24, 30)],
                    supportsCinematic: true,
                    cinematicRange: (24, 30),
                    cinematicZoom: (7, 10)
                )
            ],
            request: cinematicRequest(
                width: 1_920,
                height: 1_080,
                frameRate: 30,
                zoom: 8
            )
        )
        XCTAssertEqual(zoomSelection, 1)

        let scoreSelection = VideoModeFormatSelectionPolicy.selectCinematic(
            from: [
                makeFormat(
                    order: 0,
                    width: 1_920,
                    height: 1_080,
                    ranges: [(24, 30)],
                    supportsHDR: false,
                    supportsCinematic: true,
                    cinematicRange: (24, 30),
                    cinematicZoom: (1, 10)
                ),
                makeFormat(
                    order: 1,
                    width: 3_840,
                    height: 2_160,
                    ranges: [(24, 30)],
                    supportsHDR: true,
                    supportsCinematic: true,
                    cinematicRange: (24, 30),
                    cinematicZoom: (1, 10)
                )
            ],
            request: cinematicRequest(
                width: 1_920,
                height: 1_080,
                frameRate: 30,
                zoom: 2,
                wantsHDR: true
            )
        )
        XCTAssertEqual(scoreSelection, 1)
    }

    func testCinematicSelectionRequiresSupportedFormatAndCinematicRange() {
        XCTAssertNil(VideoModeFormatSelectionPolicy.selectCinematic(
            from: [
                makeFormat(
                    order: 0,
                    width: 1_920,
                    height: 1_080,
                    ranges: [(24, 30)],
                    supportsCinematic: true
                ),
                makeFormat(
                    order: 1,
                    width: 1_920,
                    height: 1_080,
                    ranges: [(24, 30)],
                    cinematicRange: (24, 30)
                )
            ],
            request: cinematicRequest(width: nil, height: nil, frameRate: 30, zoom: 1)
        ))
    }

    func testSpatialVideoPrefersThirtyFPSFormatsBeforeResolution() {
        let formats = [
            makeFormat(
                order: 0,
                width: 3_840,
                height: 2_160,
                ranges: [(60, 60)],
                supportsSpatial: true
            ),
            makeFormat(
                order: 1,
                width: 1_920,
                height: 1_080,
                ranges: [(24, 30)],
                supportsSpatial: true
            )
        ]

        XCTAssertEqual(VideoModeFormatSelectionPolicy.selectSpatialVideo(
            from: formats,
            request: spatialRequest(width: 3_840, height: 2_160)
        ), 1)
    }

    func testSpatialVideoFallsBackWhenNoFormatSupportsThirtyFPS() {
        let formats = [
            makeFormat(
                order: 0,
                width: 3_840,
                height: 2_160,
                ranges: [(60, 60)],
                supportsSpatial: true
            ),
            makeFormat(
                order: 1,
                width: 1_920,
                height: 1_080,
                ranges: [(24, 24)],
                supportsSpatial: true
            )
        ]

        XCTAssertEqual(VideoModeFormatSelectionPolicy.selectSpatialVideo(
            from: formats,
            request: spatialRequest(width: 1_920, height: 1_080)
        ), 1)
    }

    func testSpatialVideoAutomaticSelectionChoosesLargestRasterWithinThirtyFPSCohort() {
        let formats = [
            makeFormat(
                order: 0,
                width: 4_032,
                height: 3_024,
                ranges: [(60, 60)],
                supportsSpatial: true
            ),
            makeFormat(
                order: 1,
                width: 1_920,
                height: 1_080,
                ranges: [(24, 30)],
                supportsSpatial: true
            ),
            makeFormat(
                order: 2,
                width: 2_560,
                height: 1_440,
                ranges: [(24, 30)],
                supportsSpatial: true
            )
        ]

        XCTAssertEqual(VideoModeFormatSelectionPolicy.selectSpatialVideo(
            from: formats,
            request: spatialRequest(width: nil, height: nil, prefersLargestRaster: true)
        ), 2)
    }

    func testSpatialVideoRanksTargetAndHDRWithinThirtyFPSCohort() {
        let formats = [
            makeFormat(
                order: 0,
                width: 1_920,
                height: 1_080,
                ranges: [(24, 30)],
                supportsSpatial: true
            ),
            makeFormat(
                order: 1,
                width: 3_840,
                height: 2_160,
                ranges: [(24, 30)],
                supportsHDR: true,
                supportsSpatial: true
            )
        ]

        XCTAssertEqual(VideoModeFormatSelectionPolicy.selectSpatialVideo(
            from: formats,
            request: spatialRequest(width: 1_920, height: 1_080, wantsHDR: true)
        ), 1)
        XCTAssertEqual(VideoModeFormatSelectionPolicy.selectSpatialVideo(
            from: formats,
            request: spatialRequest(width: 1_920, height: 1_080)
        ), 0)
    }

    private func cinematicRequest(
        width: Int?,
        height: Int?,
        frameRate: Double,
        zoom: Double,
        multiplier: Double = 1,
        wantsHDR: Bool = false
    ) -> CinematicVideoFormatSelectionRequest {
        CinematicVideoFormatSelectionRequest(
            targetWidth: width,
            targetHeight: height,
            requestedFrameRate: frameRate,
            requestedZoomFactor: zoom,
            displayVideoZoomFactorMultiplier: multiplier,
            wantsHDR: wantsHDR
        )
    }

    private func spatialRequest(
        width: Int?,
        height: Int?,
        prefersLargestRaster: Bool = false,
        wantsHDR: Bool = false
    ) -> SpatialVideoFormatSelectionRequest {
        SpatialVideoFormatSelectionRequest(
            targetWidth: width,
            targetHeight: height,
            prefersLargestRaster: prefersLargestRaster,
            wantsHDR: wantsHDR
        )
    }

    private func makeFormat(
        order: Int,
        width: Int,
        height: Int,
        ranges: [(Double, Double)],
        supportsHDR: Bool = false,
        supportsMultiCam: Bool = false,
        supportsCinematic: Bool = false,
        supportsSpatial: Bool = false,
        cinematicRange: (Double, Double)? = nil,
        cinematicZoom: (Double, Double) = (0, 0)
    ) -> CameraDeviceVideoFormatFacts {
        CameraDeviceVideoFormatFacts(
            deviceOrder: order,
            width: width,
            height: height,
            frameRateRanges: ranges.map {
                CameraDeviceFrameRateRange(minimumFrameRate: $0.0, maximumFrameRate: $0.1)
            },
            supportsHDR: supportsHDR,
            supportsMultiCam: supportsMultiCam,
            supportsCinematicVideo: supportsCinematic,
            supportsSpatialVideo: supportsSpatial,
            minimumCinematicZoomFactor: cinematicZoom.0,
            maximumCinematicZoomFactor: cinematicZoom.1,
            cinematicFrameRateRange: cinematicRange.map {
                CameraDeviceFrameRateRange(minimumFrameRate: $0.0, maximumFrameRate: $0.1)
            }
        )
    }
}
