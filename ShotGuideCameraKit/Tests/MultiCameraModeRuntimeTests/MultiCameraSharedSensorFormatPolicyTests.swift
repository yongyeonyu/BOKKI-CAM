import CameraContracts
import MultiCameraModeRuntime
import MultiCameraModes
import XCTest

final class MultiCameraSharedSensorFormatPolicyTests: XCTestCase {
    func testSharedFormatOrderingKeepsExactResolutionThenMaxFPSBinningAndDeviceOrder() {
        let requested = configuration(front: .hd1080, back: .hd720)
        let formats = [
            format("exact-non-binned", .hd1080, rates: [(24, 30)], binned: false, order: 5),
            format("lower", .hd720, rates: [(24, 60)], binned: false, order: 2),
            format("exact-binned-early", .hd1080, rates: [(24, 30)], binned: true, order: 1),
            format("exact-binned-fast", .hd1080, rates: [(24, 60)], binned: true, order: 0)
        ]

        let plans = MultiCameraVideoFormatPolicy.sharedSensorPlans(for: requested, formats: formats)
        let orderedIDs = plans.reduce(into: [String]()) { result, plan in
            if !result.contains(plan.formatID) { result.append(plan.formatID) }
        }

        XCTAssertEqual(orderedIDs, [
            "exact-binned-fast",
            "exact-non-binned",
            "exact-binned-early",
            "lower"
        ])
    }

    func testMissingExactResolutionPreservesFullPoolFallbackOrdering() {
        let requested = configuration(front: .uhd4K, back: .uhd4K)
        let formats = [
            format("hd", .hd1080, rates: [(24, 30)], order: 0),
            format("larger-than-request", MultiCameraCaptureResolution(width: 7_680, height: 4_320),
                   rates: [(24, 30)], order: 1)
        ]

        let plans = MultiCameraVideoFormatPolicy.sharedSensorPlans(for: requested, formats: formats)

        XCTAssertEqual(plans.first?.formatID, "larger-than-request")
        XCTAssertEqual(plans.first?.frontOutputResolution, .uhd4K)
    }

    func testCandidateRatesStayAtRequestWhenSupportedAndUseFastFallbackWithoutLowerRate() {
        let requested = configuration(front: .hd1080, back: .hd1080, frontFPS: 30, backFPS: 30)
        let normalAndFast = format(
            "normal-and-fast",
            .hd1080,
            rates: [(24, 30), (50, 60)],
            order: 0
        )
        let fastOnly = format("fast-only", .hd1080, rates: [(50, 60)], order: 1)

        let plans = MultiCameraVideoFormatPolicy.sharedSensorPlans(
            for: requested,
            formats: [normalAndFast, fastOnly]
        )

        XCTAssertEqual(plans.filter { $0.formatID == "normal-and-fast" }.map(\.sourceFrameRate), [30, 25, 24])
        XCTAssertEqual(plans.filter { $0.formatID == "fast-only" }.map(\.sourceFrameRate), [60, 50])
    }

    func testSharedOutputsRespectPerPaneResolutionAndFPSCaps() {
        let requested = configuration(front: .hd1080, back: .hd720, frontFPS: 24, backFPS: 60)
        let format = format("1080", .hd1080, rates: [(24, 30)], order: 0)

        let plan = MultiCameraVideoFormatPolicy.sharedSensorPlans(
            for: requested,
            formats: [format]
        ).first

        XCTAssertEqual(plan?.sourceFrameRate, 30)
        XCTAssertEqual(plan?.frontOutputResolution, .hd1080)
        XCTAssertEqual(plan?.backOutputResolution, .hd720)
        XCTAssertEqual(plan?.frontOutputFrameRate, 24)
        XCTAssertEqual(plan?.backOutputFrameRate, 30)
    }

    func testInvalidRequestedRateUsesBestRateAtLargestEligibleResolution() {
        let formats = [
            format("720", .hd720, rates: [(24, 60)], order: 0),
            format("1080-slow", .hd1080, rates: [(24, 30)], order: 1),
            format("1080-fast", .hd1080, rates: [(48, 60)], order: 2)
        ]

        XCTAssertEqual(
            MultiCameraVideoFormatPolicy.normalizedFrameRate(
                .nan,
                resolution: .automatic,
                formats: formats
            ),
            60
        )
        XCTAssertEqual(
            MultiCameraVideoFormatPolicy.normalizedFrameRate(
                0,
                resolution: .hd1080,
                formats: formats
            ),
            60
        )
    }

    private func configuration(
        front: MultiCameraCaptureResolution,
        back: MultiCameraCaptureResolution,
        frontFPS: Double = 30,
        backFPS: Double = 30
    ) -> MultiCameraCaptureConfiguration {
        MultiCameraCaptureConfiguration(
            resolution: .hd1080,
            frameRate: 30,
            frontResolution: front,
            frontFrameRate: frontFPS,
            backResolution: back,
            backFrameRate: backFPS,
            codec: .hevc
        )
    }

    private func format(
        _ id: String,
        _ resolution: MultiCameraCaptureResolution,
        rates: [(Double, Double)],
        binned: Bool = false,
        order: Int
    ) -> MultiCameraSensorVideoFormat {
        MultiCameraSensorVideoFormat(
            id: id,
            width: resolution.width,
            height: resolution.height,
            frameRateRanges: rates.map {
                SensorFrameRateRange(minimum: $0.0, maximum: $0.1)
            },
            isBinned: binned,
            deviceOrder: order
        )
    }
}
