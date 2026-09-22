import XCTest
@testable import VideoModes

final class VideoZoomPolicyTests: XCTestCase {
    func testHardwareAndDisplayFactorsApplyMultiplierFloorAndHardwareLimits() {
        let range = VideoZoomRange(minimum: 0.5, maximum: 8)

        XCTAssertEqual(VideoZoomPolicy.hardwareFactor(
            forDisplayFactor: 0.1,
            displayMultiplier: 1,
            within: range
        ), 0.5)
        XCTAssertEqual(VideoZoomPolicy.hardwareFactor(
            forDisplayFactor: 100,
            displayMultiplier: 1,
            within: range
        ), 8)
        XCTAssertEqual(VideoZoomPolicy.hardwareFactor(
            forDisplayFactor: 0.25,
            displayMultiplier: 0.5,
            within: range
        ), 0.5)
        XCTAssertEqual(VideoZoomPolicy.displayFactor(
            forHardwareFactor: 2,
            displayMultiplier: 0
        ), 0.002, accuracy: 0.000_000_001)
    }

    func testCinematicClampUsesValidIntersectionAndFallsBackForInvalidRange() throws {
        let hardwareRange = VideoZoomRange(minimum: 0.5, maximum: 8)
        let cinematicRange = VideoZoomRange(minimum: 1, maximum: 3)

        let effectiveRange = try XCTUnwrap(VideoZoomPolicy.effectiveCinematicRange(
            within: hardwareRange,
            and: cinematicRange
        ))
        XCTAssertEqual(effectiveRange, cinematicRange)
        XCTAssertEqual(VideoZoomPolicy.displayRange(
            for: effectiveRange,
            displayMultiplier: 2
        ), VideoZoomRange(minimum: 2, maximum: 6))
        XCTAssertNil(VideoZoomPolicy.effectiveCinematicRange(
            within: hardwareRange,
            and: VideoZoomRange(minimum: 9, maximum: 10)
        ))
        XCTAssertEqual(VideoZoomPolicy.clampedHardwareFactor(
            forDisplayFactor: 8,
            displayMultiplier: 2,
            within: hardwareRange,
            cinematicRange: cinematicRange
        ), 3)
        XCTAssertEqual(VideoZoomPolicy.clampedHardwareFactor(
            forDisplayFactor: 8,
            displayMultiplier: 2,
            within: hardwareRange,
            cinematicRange: VideoZoomRange(minimum: 9, maximum: 10)
        ), 4)
    }

    func testActivePresetsRoundDeduplicateAndKeepExistingRangeTolerance() {
        let input = VideoZoomPresetInput(
            hardwareRange: VideoZoomRange(minimum: 0.5, maximum: 4),
            displayMultiplier: 2,
            switchOverHardwareFactors: [0.496, 0.5, 0.501, 4.004]
        )

        XCTAssertEqual(VideoZoomPolicy.activePresets(for: input), [0.99, 1, 2, 4, 8, 8.01])
        XCTAssertTrue(VideoZoomPolicy.activePresets(
            for: input,
            cinematicRange: VideoZoomRange(minimum: 8, maximum: 10)
        ).isEmpty)
    }

    func testCinematicPresetsMergeAcrossDevicesAfterFilteringAndRounding() {
        let inputs = [
            VideoZoomPresetInput(
                hardwareRange: VideoZoomRange(minimum: 0.5, maximum: 4),
                displayMultiplier: 1.5,
                switchOverHardwareFactors: [0.666, 1.001, 3]
            ),
            VideoZoomPresetInput(
                hardwareRange: VideoZoomRange(minimum: 1, maximum: 6),
                displayMultiplier: 1,
                switchOverHardwareFactors: [1, 4.5]
            )
        ]

        XCTAssertEqual(VideoZoomPolicy.cinematicPresets(for: inputs), [0.75, 1, 1.5, 2, 3, 4, 4.5, 6])
    }

    func testReadbackClassificationAndFallbackReasons() {
        let physical = VideoZoomPolicy.classifyReadback(
            requestedDisplayFactor: 2,
            appliedDisplayFactor: 2.02,
            activeLensNativeFactor: 2.04,
            physicalNativeDisplayFactors: [2.05],
            usesCinematicRange: false
        )
        XCTAssertEqual(physical.source, .physical)
        XCTAssertEqual(physical.fallbackReason, "none")

        let inactivePhysicalLens = VideoZoomPolicy.classifyReadback(
            requestedDisplayFactor: 2,
            appliedDisplayFactor: 2,
            activeLensNativeFactor: 1,
            physicalNativeDisplayFactors: [2],
            usesCinematicRange: false
        )
        XCTAssertEqual(inactivePhysicalLens.source, .digital)
        XCTAssertEqual(inactivePhysicalLens.fallbackReason, "physical_constituent_not_active")

        let unavailablePhysicalLens = VideoZoomPolicy.classifyReadback(
            requestedDisplayFactor: 2,
            appliedDisplayFactor: 2,
            activeLensNativeFactor: 1,
            physicalNativeDisplayFactors: [1],
            usesCinematicRange: false
        )
        XCTAssertEqual(unavailablePhysicalLens.fallbackReason, "physical_lens_unavailable_at_requested_factor")

        let cinematicClamp = VideoZoomPolicy.classifyReadback(
            requestedDisplayFactor: 2,
            appliedDisplayFactor: 2.07,
            activeLensNativeFactor: 2,
            physicalNativeDisplayFactors: [2],
            usesCinematicRange: true
        )
        XCTAssertEqual(cinematicClamp.source, .clamped)
        XCTAssertEqual(cinematicClamp.fallbackReason, "cinematic_zoom_range_clamp")

        let deviceClamp = VideoZoomPolicy.classifyReadback(
            requestedDisplayFactor: 10,
            appliedDisplayFactor: 10.31,
            activeLensNativeFactor: 10.31,
            physicalNativeDisplayFactors: [10],
            usesCinematicRange: false
        )
        XCTAssertEqual(deviceClamp.fallbackReason, "device_zoom_range_clamp")

        let unavailable = VideoZoomPolicy.classifyReadback(
            requestedDisplayFactor: 2,
            appliedDisplayFactor: 2,
            activeLensNativeFactor: nil,
            physicalNativeDisplayFactors: [],
            usesCinematicRange: false
        )
        XCTAssertEqual(unavailable.source, .unavailable)
        XCTAssertEqual(unavailable.fallbackReason, "primary_constituent_unavailable")
    }

    func testZoomDistanceAtAndBeyondRangeBoundaries() {
        let range = VideoZoomRange(minimum: 1, maximum: 3)

        XCTAssertEqual(VideoZoomPolicy.distance(0.5, from: range), 0.5)
        XCTAssertEqual(VideoZoomPolicy.distance(1, from: range), 0)
        XCTAssertEqual(VideoZoomPolicy.distance(3, from: range), 0)
        XCTAssertEqual(VideoZoomPolicy.distance(3.5, from: range), 0.5)
    }
}
