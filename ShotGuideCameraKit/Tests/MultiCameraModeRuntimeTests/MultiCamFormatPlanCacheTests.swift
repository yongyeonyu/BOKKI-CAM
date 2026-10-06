import CameraContracts
import MultiCameraModeRuntime
import MultiCameraModes
import XCTest

final class MultiCamFormatPlanCacheTests: XCTestCase {
    func testStabilizationChoicesCannotReuseAnIncompatibleCachedPlan() {
        var cache = MultiCamFormatPlanCache(capacity: 2)
        let high = key(frontID: "front", stabilizationModeRawValue: 3)
        let action = key(frontID: "front", stabilizationModeRawValue: 5)
        cache.insert(plan("high-format"), for: high)
        XCTAssertNil(cache.plan(for: action))
        cache.insert(plan("action-format"), for: action)
        XCTAssertEqual(cache.plan(for: high)?.frontFormatID, "high-format")
        XCTAssertEqual(cache.plan(for: action)?.frontFormatID, "action-format")
    }

    func testCapacityEvictsOldestInsertion() {
        var cache = MultiCamFormatPlanCache(capacity: 2)
        let first = key(frontID: "front-1")
        let second = key(frontID: "front-2")
        let third = key(frontID: "front-3")

        cache.insert(plan("one"), for: first)
        cache.insert(plan("two"), for: second)
        cache.insert(plan("three"), for: third)

        XCTAssertNil(cache.plan(for: first))
        XCTAssertEqual(cache.plan(for: second)?.frontFormatID, "two")
        XCTAssertEqual(cache.plan(for: third)?.frontFormatID, "three")
    }

    func testReplacingKeyRefreshesItsInsertionPosition() {
        var cache = MultiCamFormatPlanCache(capacity: 2)
        let first = key(frontID: "front-1")
        let second = key(frontID: "front-2")
        let third = key(frontID: "front-3")

        cache.insert(plan("one"), for: first)
        cache.insert(plan("two"), for: second)
        cache.insert(plan("one-new"), for: first)
        cache.insert(plan("three"), for: third)

        XCTAssertNil(cache.plan(for: second))
        XCTAssertEqual(cache.plan(for: first)?.frontFormatID, "one-new")
        XCTAssertEqual(cache.plan(for: third)?.frontFormatID, "three")
    }

    func testRemovingPlanKeepsOtherEntries() {
        var cache = MultiCamFormatPlanCache(capacity: 2)
        let first = key(frontID: "front-1")
        let second = key(frontID: "front-2")

        cache.insert(plan("one"), for: first)
        cache.insert(plan("two"), for: second)
        cache.removePlan(for: first)

        XCTAssertNil(cache.plan(for: first))
        XCTAssertEqual(cache.plan(for: second)?.backFormatID, "two")
    }

    func testFormatPlanKeyIgnoresEncodingQualityButIncludesOutputAffectingFields() {
        let high = MultiCameraCaptureConfiguration(
            resolution: .hd1080,
            frameRate: 30,
            codec: .hevc,
            encodingQuality: .high
        )
        let economy = MultiCameraCaptureConfiguration(
            resolution: .hd1080,
            frameRate: 30,
            codec: .hevc,
            encodingQuality: .economy
        )
        let highKey = key(frontID: "front", configuration: high)
        XCTAssertEqual(highKey, key(frontID: "front", configuration: economy))

        let frontMainPane = MultiCameraCaptureConfiguration(
            resolution: .hd1080,
            frameRate: 30,
            codec: .hevc,
            mainPane: .front
        )
        XCTAssertNotEqual(highKey, key(frontID: "front", configuration: frontMainPane))

        let hdr = MultiCameraCaptureConfiguration(
            resolution: .hd1080,
            frameRate: 30,
            codec: .hevc,
            hdrEnabled: true
        )
        XCTAssertNotEqual(highKey, key(frontID: "front", configuration: hdr))
    }

    private func key(
        frontID: String,
        configuration: MultiCameraCaptureConfiguration = .default1080p30,
        stabilizationModeRawValue: Int = 0
    ) -> MultiCamFormatPlanKey {
        MultiCamFormatPlanKey(
            frontDeviceID: frontID,
            backDeviceID: "back",
            frontSensorGeneration: 1,
            backSensorGeneration: 1,
            configuration: configuration,
            stabilizationModeRawValue: stabilizationModeRawValue
        )
    }

    private func plan(_ id: String) -> ValidatedMultiCamFormatPlan {
        let option = MultiCameraVideoOption(
            resolution: .hd1080,
            frameRate: 30,
            width: 1_920,
            height: 1_080
        )
        return ValidatedMultiCamFormatPlan(
            frontOption: option,
            backOption: option,
            frontFormatID: id,
            backFormatID: id,
            hdrApplied: false
        )
    }
}
