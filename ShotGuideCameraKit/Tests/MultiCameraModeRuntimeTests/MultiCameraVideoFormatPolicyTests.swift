import CoreVideo
import CameraContracts
import MultiCameraModeRuntime
import MultiCameraModes
import XCTest

final class MultiCameraVideoFormatPolicyTests: XCTestCase {
    func testMatchingFormatsAcceptsRotatedDimensionsAndInclusiveFrameRateBounds() {
        let format = sensorFormat(
            id: "rotated",
            width: 1_080,
            height: 1_920,
            range: 24...30,
            isBinned: false,
            deviceOrder: 0
        )

        XCTAssertEqual(
            MultiCameraVideoFormatPolicy.matchingFormats(
                [format],
                width: 1_920,
                height: 1_080,
                frameRate: 24
            ).map(\.id),
            ["rotated"]
        )
        XCTAssertEqual(
            MultiCameraVideoFormatPolicy.matchingFormats(
                [format],
                width: 1_080,
                height: 1_920,
                frameRate: 30
            ).map(\.id),
            ["rotated"]
        )
    }

    func testMatchingFormatsRanksFrameRateExcessThenBinningThenDeviceOrder() {
        let formats = [
            sensorFormat(id: "later", width: 1_920, height: 1_080, range: 24...30, isBinned: false, deviceOrder: 4),
            sensorFormat(id: "fast", width: 1_920, height: 1_080, range: 24...60, isBinned: true, deviceOrder: 0),
            sensorFormat(id: "unbinned", width: 1_920, height: 1_080, range: 24...30, isBinned: false, deviceOrder: 2),
            sensorFormat(id: "binned", width: 1_920, height: 1_080, range: 24...30, isBinned: true, deviceOrder: 5)
        ]

        XCTAssertEqual(
            MultiCameraVideoFormatPolicy.matchingFormats(
                formats,
                width: 1_920,
                height: 1_080,
                frameRate: 30
            ).map(\.id),
            ["binned", "unbinned", "later", "fast"]
        )
    }

    func testMatchingFormatsRejectsUnsupportedFrameRateAndInvalidRequest() {
        let format = sensorFormat(
            id: "bounded",
            width: 1_920,
            height: 1_080,
            range: 24...30,
            isBinned: false,
            deviceOrder: 0
        )

        XCTAssertTrue(MultiCameraVideoFormatPolicy.matchingFormats(
            [format],
            width: 1_920,
            height: 1_080,
            frameRate: 31
        ).isEmpty)
        XCTAssertTrue(MultiCameraVideoFormatPolicy.matchingFormats(
            [format],
            width: 1_920,
            height: 1_080,
            frameRate: .infinity
        ).isEmpty)
    }

    func testVideoOptionsSnapshotSharesCommonRatesAndKeepsSensorSpecificOptions() {
        let frontFormats = [
            sensorFormat(id: "front-1080", width: 1_920, height: 1_080, range: 24...120, isBinned: false, deviceOrder: 0),
            sensorFormat(id: "front-4k", width: 3_840, height: 2_160, range: 24...30, isBinned: false, deviceOrder: 1),
            sensorFormat(id: "front-720", width: 1_280, height: 720, range: 24...240, isBinned: false, deviceOrder: 2)
        ]
        let backFormats = [
            sensorFormat(id: "back-1080", width: 1_920, height: 1_080, range: 30...240, isBinned: false, deviceOrder: 0),
            sensorFormat(id: "back-4k", width: 3_840, height: 2_160, range: 24...60, isBinned: false, deviceOrder: 1)
        ]

        let snapshot = MultiCameraVideoFormatPolicy.videoOptionsSnapshot(
            frontFormats: frontFormats,
            backFormats: backFormats
        )

        XCTAssertEqual(snapshot.front, [
            option(.hd1080, fps: 24, width: 1_920, height: 1_080),
            option(.hd1080, fps: 25, width: 1_920, height: 1_080),
            option(.hd1080, fps: 30, width: 1_920, height: 1_080),
            option(.hd1080, fps: 60, width: 1_920, height: 1_080),
            option(.hd1080, fps: 120, width: 1_920, height: 1_080),
            option(.uhd4K, fps: 24, width: 3_840, height: 2_160),
            option(.uhd4K, fps: 25, width: 3_840, height: 2_160),
            option(.uhd4K, fps: 30, width: 3_840, height: 2_160)
        ])
        XCTAssertEqual(snapshot.back, [
            option(.hd1080, fps: 30, width: 1_920, height: 1_080),
            option(.hd1080, fps: 60, width: 1_920, height: 1_080),
            option(.hd1080, fps: 240, width: 1_920, height: 1_080),
            option(.uhd4K, fps: 24, width: 3_840, height: 2_160),
            option(.uhd4K, fps: 25, width: 3_840, height: 2_160),
            option(.uhd4K, fps: 30, width: 3_840, height: 2_160),
            option(.uhd4K, fps: 60, width: 3_840, height: 2_160)
        ])
        XCTAssertEqual(snapshot.common, [
            option(.hd1080, fps: 30, width: 1_920, height: 1_080),
            option(.hd1080, fps: 60, width: 1_920, height: 1_080),
            option(.hd1080, fps: 120, width: 1_920, height: 1_080),
            option(.uhd4K, fps: 24, width: 3_840, height: 2_160),
            option(.uhd4K, fps: 25, width: 3_840, height: 2_160),
            option(.uhd4K, fps: 30, width: 3_840, height: 2_160)
        ])
    }

    func testDualAspectVideoOptionsCombinesPerFormatOutputsAndSupportedRates() {
        let formats = [
            sensorFormat(id: "wide", width: 3_840, height: 2_160, range: 24...30, isBinned: false, deviceOrder: 0),
            sensorFormat(id: "slow", width: 4_032, height: 3_024, range: 60...120, isBinned: false, deviceOrder: 1)
        ]

        let options = MultiCameraVideoFormatPolicy.dualAspectVideoOptions(
            for: formats,
            outputResolutionsByFormatID: [
                "wide": [.hd720, .hd1080, .hd720],
                "slow": [.hd720]
            ]
        )

        XCTAssertEqual(options, [
            option(.hd720, fps: 24, width: 3_840, height: 2_160),
            option(.hd720, fps: 25, width: 3_840, height: 2_160),
            option(.hd720, fps: 30, width: 3_840, height: 2_160),
            option(.hd720, fps: 60, width: 4_032, height: 3_024),
            option(.hd720, fps: 120, width: 4_032, height: 3_024),
            option(.hd1080, fps: 24, width: 3_840, height: 2_160),
            option(.hd1080, fps: 25, width: 3_840, height: 2_160),
            option(.hd1080, fps: 30, width: 3_840, height: 2_160)
        ])
    }

    func testDualAspectVideoOptionsKeepsRangeEndpointsAndDeduplicates() {
        let format = sensorFormat(
            id: "custom-rate",
            width: 4_096,
            height: 2_160,
            range: 32...46,
            isBinned: false,
            deviceOrder: 0
        )

        XCTAssertEqual(
            MultiCameraVideoFormatPolicy.dualAspectVideoOptions(
                for: [format],
                outputResolutionsByFormatID: ["custom-rate": [.hd1080, .hd1080]]
            ),
            [
                option(.hd1080, fps: 32, width: 4_096, height: 2_160),
                option(.hd1080, fps: 46, width: 4_096, height: 2_160)
            ]
        )
    }

    func testDualAspectVideoOptionEndpointsDoNotLeakAcrossFormats() {
        let formats = [
            sensorFormat(id: "wide", width: 3_840, height: 2_160, range: 24...60, isBinned: false, deviceOrder: 0),
            sensorFormat(id: "custom", width: 2_560, height: 1_440, range: 25.5...30.5, isBinned: false, deviceOrder: 1)
        ]
        let options = MultiCameraVideoFormatPolicy.dualAspectVideoOptions(
            for: formats,
            outputResolutionsByFormatID: ["wide": [.hd720], "custom": [.hd720]]
        )

        XCTAssertEqual(
            Set(options.filter { $0.width == 3_840 }.map(\.frameRate)),
            Set([24.0, 25.0, 30.0, 48.0, 50.0, 60.0])
        )
        XCTAssertEqual(
            Set(options.filter { $0.width == 2_560 }.map(\.frameRate)),
            Set([25.5, 30.0, 30.5])
        )
    }

    func testFixedResolutionFallbacksStayWithinRequestedResolutionAndFrameRate() {
        let requested = MultiCameraCaptureConfiguration(
            resolution: .hd1080,
            frameRate: 30,
            codec: .hevc
        )
        let exact = option(.hd1080, fps: 30, width: 1_920, height: 1_080)
        let exactResolutionLowerFrameRate = option(.hd1080, fps: 24, width: 1_920, height: 1_080)
        let lowerResolutionExactFrameRate = option(.hd720, fps: 30, width: 1_280, height: 720)
        let tooLarge = option(.uhd4K, fps: 24, width: 3_840, height: 2_160)
        let tooFast = option(.hd1080, fps: 60, width: 1_920, height: 1_080)

        let ranked = MultiCameraVideoFormatPolicy.rankedFallbacks(
            for: requested,
            options: [tooFast, lowerResolutionExactFrameRate, tooLarge, exactResolutionLowerFrameRate, exact]
        )

        XCTAssertEqual(ranked, [exact, lowerResolutionExactFrameRate, exactResolutionLowerFrameRate])
    }

    func testAutomaticResolutionPrefersExactRateThenInRangeRateAndLargestImage() {
        let requested = MultiCameraCaptureConfiguration(
            resolution: .automatic,
            frameRate: 30,
            codec: .hevc
        )
        let exactFrameRate = option(.hd1080, fps: 30, width: 1_920, height: 1_080)
        let largestWithinRate = option(.uhd4K, fps: 24, width: 3_840, height: 2_160)
        let smallerWithinRate = option(.hd720, fps: 24, width: 1_280, height: 720)
        let smallerFast = option(.hd1080, fps: 60, width: 1_920, height: 1_080)
        let largestFast = option(.uhd4K, fps: 60, width: 3_840, height: 2_160)

        let ranked = MultiCameraVideoFormatPolicy.rankedFallbacks(
            for: requested,
            options: [smallerFast, smallerWithinRate, exactFrameRate, largestFast, largestWithinRate]
        )

        XCTAssertEqual(
            ranked,
            [exactFrameRate, largestWithinRate, smallerWithinRate, largestFast, smallerFast]
        )
    }

    func testPreferredPixelFormatsMatchHDRAndSDRFallbackContracts() {
        XCTAssertEqual(
            MultiCameraVideoFormatPolicy.preferredPixelFormatTypes(hdrApplied: true),
            [kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange]
        )
        XCTAssertEqual(
            MultiCameraVideoFormatPolicy.preferredPixelFormatTypes(hdrApplied: false),
            [
                kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                kCVPixelFormatType_32BGRA
            ]
        )
    }

    private func option(
        _ resolution: MultiCameraCaptureResolution,
        fps: Double,
        width: Int,
        height: Int
    ) -> MultiCameraVideoOption {
        MultiCameraVideoOption(resolution: resolution, frameRate: fps, width: width, height: height)
    }

    private func sensorFormat(
        id: String,
        width: Int,
        height: Int,
        range: ClosedRange<Double>,
        isBinned: Bool,
        deviceOrder: Int
    ) -> MultiCameraSensorVideoFormat {
        MultiCameraSensorVideoFormat(
            id: id,
            width: width,
            height: height,
            frameRateRanges: [SensorFrameRateRange(minimum: range.lowerBound, maximum: range.upperBound)],
            isBinned: isBinned,
            deviceOrder: deviceOrder
        )
    }
}
