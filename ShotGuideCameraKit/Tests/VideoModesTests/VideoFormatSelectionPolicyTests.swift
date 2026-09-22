import CameraContracts
import XCTest
@testable import CameraHardwareKit
@testable import VideoModes

final class VideoFormatSelectionPolicyTests: XCTestCase {
    func testExactFullSensorGateKeepsEnhancedMicrophoneVideoFallback() {
        XCTAssertTrue(VideoFormatSelectionPolicy.requiresExactFullSensorVideoFormat(
            width: 4_032,
            height: 3_024,
            for: .video,
            enhancedMicrophoneEnabled: false
        ))
        XCTAssertFalse(VideoFormatSelectionPolicy.requiresExactFullSensorVideoFormat(
            width: 4_032,
            height: 3_024,
            for: .video,
            enhancedMicrophoneEnabled: true
        ))
        XCTAssertTrue(VideoFormatSelectionPolicy.requiresExactFullSensorVideoFormat(
            width: 4_032,
            height: 3_024,
            for: .timeLapse,
            enhancedMicrophoneEnabled: true
        ))
        XCTAssertFalse(VideoFormatSelectionPolicy.requiresExactFullSensorVideoFormat(
            width: 3_840,
            height: 2_160,
            for: .video,
            enhancedMicrophoneEnabled: false
        ))
    }

    func testRequestedFrameRateWinsOverResolutionAndHDRScore() throws {
        let formats = [
            makeFormat(
                order: 0,
                width: 3_840,
                height: 2_160,
                ranges: [(24, 30)],
                supportsHDR: true
            ),
            makeFormat(
                order: 1,
                width: 1_920,
                height: 1_080,
                ranges: [(30, 60)]
            )
        ]

        let selection = try XCTUnwrap(VideoFormatSelectionPolicy.select(
            from: formats,
            request: makeRequest(
                width: 3_840,
                height: 2_160,
                frameRate: 60,
                wantsHDR: true
            )
        ))

        XCTAssertEqual(selection.deviceOrder, 1)
        XCTAssertEqual(selection.selectedFrameRate, 60)
        XCTAssertEqual(selection.bestAvailableFrameRate, 60)
    }

    func testFallsBackToBestFormatAndReportsShortfallWhenNoFormatReachesRate() throws {
        let formats = [
            makeFormat(order: 0, width: 3_840, height: 2_160, ranges: [(24, 30)]),
            makeFormat(order: 1, width: 1_920, height: 1_080, ranges: [(24, 30)])
        ]

        let selection = try XCTUnwrap(VideoFormatSelectionPolicy.select(
            from: formats,
            request: makeRequest(width: 3_840, height: 2_160, frameRate: 60)
        ))

        XCTAssertEqual(selection.deviceOrder, 0)
        XCTAssertEqual(selection.selectedFrameRate, 30)
        XCTAssertEqual(selection.bestAvailableFrameRate, 30)
    }

    func testUsesHigherRateWhenFrameRateDistancesTie() throws {
        let formats = [
            makeFormat(order: 0, width: 3_840, height: 2_160, ranges: [(24, 40)]),
            makeFormat(order: 1, width: 3_840, height: 2_160, ranges: [(60, 60)])
        ]

        let selection = try XCTUnwrap(VideoFormatSelectionPolicy.select(
            from: formats,
            request: makeRequest(width: 3_840, height: 2_160, frameRate: 50)
        ))

        XCTAssertEqual(selection.deviceOrder, 1)
        XCTAssertEqual(selection.selectedFrameRate, 60)
    }

    func testRequiresMultiCamCapabilityOnlyWhenRequested() throws {
        let formats = [
            makeFormat(order: 0, width: 3_840, height: 2_160, ranges: [(30, 60)]),
            makeFormat(
                order: 1,
                width: 1_920,
                height: 1_080,
                ranges: [(30, 60)],
                supportsMultiCam: true
            )
        ]

        let selection = try XCTUnwrap(VideoFormatSelectionPolicy.select(
            from: formats,
            request: makeRequest(
                width: 3_840,
                height: 2_160,
                frameRate: 30,
                requiresMultiCam: true
            )
        ))

        XCTAssertEqual(selection.deviceOrder, 1)
    }

    func testExactDimensionRequestRequiresBothDimensionsAndExactFrameRate() throws {
        let formats = [
            makeFormat(order: 0, width: 4_032, height: 3_024, ranges: [(24, 30)]),
            makeFormat(order: 1, width: 4_032, height: 3_024, ranges: [(60, 60)]),
            makeFormat(order: 2, width: 3_840, height: 2_160, ranges: [(60, 60)])
        ]

        let selection = try XCTUnwrap(VideoFormatSelectionPolicy.select(
            from: formats,
            request: makeRequest(
                width: 4_032,
                height: 3_024,
                frameRate: 60,
                requiresExactDimensions: true
            )
        ))

        XCTAssertEqual(selection.deviceOrder, 1)
        XCTAssertNil(VideoFormatSelectionPolicy.select(
            from: formats,
            request: makeRequest(
                width: 4_032,
                height: 3_024,
                frameRate: 60,
                requiresMultiCam: true,
                requiresExactDimensions: true
            )
        ))
    }

    func testExactDimensionRequestPrefersHDRThenKeepsNativeOrder() throws {
        let formats = [
            makeFormat(order: 0, width: 3_840, height: 2_160, ranges: [(30, 60)]),
            makeFormat(
                order: 1,
                width: 3_840,
                height: 2_160,
                ranges: [(30, 60)],
                supportsHDR: true
            ),
            makeFormat(
                order: 2,
                width: 3_840,
                height: 2_160,
                ranges: [(30, 60)],
                supportsHDR: true
            ),
            makeFormat(
                order: 3,
                width: 4_032,
                height: 3_024,
                ranges: [(30, 60)],
                supportsHDR: true
            )
        ]

        let selection = try XCTUnwrap(VideoFormatSelectionPolicy.select(
            from: formats,
            request: makeRequest(
                width: 3_840,
                height: 2_160,
                frameRate: 30,
                wantsHDR: true,
                requiresExactDimensions: true
            )
        ))

        XCTAssertEqual(selection.deviceOrder, 1)
    }

    func testHDRAndResolutionScoringThenNativeOrderBreakTies() throws {
        let formats = [
            makeFormat(order: 0, width: 1_920, height: 1_080, ranges: [(30, 60)]),
            makeFormat(
                order: 1,
                width: 3_840,
                height: 2_160,
                ranges: [(30, 60)],
                supportsHDR: true
            ),
            makeFormat(
                order: 2,
                width: 3_840,
                height: 2_160,
                ranges: [(30, 60)],
                supportsHDR: true
            )
        ]

        let selection = try XCTUnwrap(VideoFormatSelectionPolicy.select(
            from: formats,
            request: makeRequest(
                width: 3_840,
                height: 2_160,
                frameRate: 30,
                wantsHDR: true
            )
        ))

        XCTAssertEqual(selection.deviceOrder, 1)
    }

    func testAutomaticResolutionPrefersLargestRaster() throws {
        let formats = [
            makeFormat(order: 0, width: 4_000, height: 2_250, ranges: [(30, 60)]),
            makeFormat(order: 1, width: 1_920, height: 1_080, ranges: [(24, 30)])
        ]

        let selection = try XCTUnwrap(VideoFormatSelectionPolicy.select(
            from: formats,
            request: makeRequest(width: nil, height: nil, frameRate: 30)
        ))

        XCTAssertEqual(selection.deviceOrder, 0)
        XCTAssertEqual(selection.selectedFrameRate, 30)
    }

    func testZeroRequestedRateDefaultsToThirty() throws {
        let formats = [
            makeFormat(order: 0, width: 3_840, height: 2_160, ranges: [(24, 24)]),
            makeFormat(order: 1, width: 1_920, height: 1_080, ranges: [(24, 30)])
        ]

        let selection = try XCTUnwrap(VideoFormatSelectionPolicy.select(
            from: formats,
            request: makeRequest(width: nil, height: nil, frameRate: 0)
        ))

        XCTAssertEqual(selection.deviceOrder, 1)
        XCTAssertEqual(selection.selectedFrameRate, 30)
    }

    func testNearestRateUsesHighestLowerRangeOrLowestAvailableRange() {
        let ranges = [
            CameraDeviceFrameRateRange(minimumFrameRate: 24, maximumFrameRate: 30),
            CameraDeviceFrameRateRange(minimumFrameRate: 60, maximumFrameRate: 60)
        ]

        XCTAssertEqual(
            VideoFormatSelectionPolicy.nearestSupportedFrameRate(requested: 30, ranges: ranges),
            30
        )
        XCTAssertEqual(
            VideoFormatSelectionPolicy.nearestSupportedFrameRate(requested: 45, ranges: ranges),
            30
        )
        XCTAssertEqual(
            VideoFormatSelectionPolicy.nearestSupportedFrameRate(requested: 20, ranges: ranges),
            24
        )
        XCTAssertNil(VideoFormatSelectionPolicy.nearestSupportedFrameRate(requested: 30, ranges: []))
    }

    private func makeRequest(
        width: Int?,
        height: Int?,
        frameRate: Double,
        wantsHDR: Bool = false,
        requiresMultiCam: Bool = false,
        requiresExactDimensions: Bool = false
    ) -> VideoFormatSelectionRequest {
        VideoFormatSelectionRequest(
            targetWidth: width,
            targetHeight: height,
            requestedFrameRate: frameRate,
            wantsHDR: wantsHDR,
            requiresMultiCam: requiresMultiCam,
            requiresExactDimensions: requiresExactDimensions
        )
    }

    private func makeFormat(
        order: Int,
        width: Int,
        height: Int,
        ranges: [(Double, Double)],
        supportsHDR: Bool = false,
        supportsMultiCam: Bool = false
    ) -> CameraDeviceVideoFormatFacts {
        CameraDeviceVideoFormatFacts(
            deviceOrder: order,
            width: width,
            height: height,
            frameRateRanges: ranges.map {
                CameraDeviceFrameRateRange(minimumFrameRate: $0.0, maximumFrameRate: $0.1)
            },
            supportsHDR: supportsHDR,
            supportsMultiCam: supportsMultiCam
        )
    }
}
