import CameraContracts
import XCTest
@testable import MultiPhotoModeKit

final class MultiPhotoHardwareBudgetPolicyTests: XCTestCase {
    func testRejectedThreeCameraGroupTriesTwoPlusOneBeforeAllIndividualShutters() throws {
        let phase = MultiPhotoCapturePhase(roles: [.backUltraWide, .backWide, .backTelephoto],
                                          deviceIDs: ["ultra", "wide", "tele"])
        let retry = try XCTUnwrap(MultiPhotoHardwareBudgetPolicy.reducedConcurrencyPhases(for: phase))
        XCTAssertEqual(retry.map(\.roles), [[.backUltraWide, .backWide], [.backTelephoto]])
        XCTAssertEqual(retry.map(\.deviceIDs), [["ultra", "wide"], ["tele"]])
        let singles = try XCTUnwrap(MultiPhotoHardwareBudgetPolicy.reducedConcurrencyPhases(for: retry[0]))
        XCTAssertEqual(singles.map(\.roles), [[.backUltraWide], [.backWide]])
        XCTAssertNil(MultiPhotoHardwareBudgetPolicy.reducedConcurrencyPhases(for: retry[1]))
    }

    func testConcurrencyRefinementRejectsIncompleteAndAliasedSensorMappings() {
        for phase in [MultiPhotoCapturePhase(roles: [.backWide, .backTelephoto], deviceIDs: ["wide"]),
                      MultiPhotoCapturePhase(roles: [.backWide, .backWide], deviceIDs: ["wide", "tele"]),
                      MultiPhotoCapturePhase(roles: [.backWide, .backTelephoto], deviceIDs: ["wide", "wide"])] {
            XCTAssertNil(MultiPhotoHardwareBudgetPolicy.reducedConcurrencyPhases(for: phase))
        }
    }
    func testExactKeySeparatesGeometryFormatAndDeviceConfigurations() {
        let baseline = makeKey()
        let changedGeometry = makeKey(configuration: makeConfiguration(
            selectedVideoWidth: 1920,
            selectedPhotoDimensions: MultiPhotoDimensions(width: 4000, height: 3000)
        ))
        let changedFormat = makeKey(configuration: makeConfiguration(
            selectedVideoMediaSubtype: 0x68657663
        ))
        let changedRotation = makeKey(configuration: makeConfiguration(captureRotationDegrees: 0))
        let changedDevice = makeKey(
            deviceIDs: ["wide-alt", "front"],
            configuration: makeConfiguration(deviceID: "wide-alt")
        )

        XCTAssertNotEqual(baseline, changedGeometry)
        XCTAssertNotEqual(baseline, changedFormat)
        XCTAssertNotEqual(baseline, changedRotation)
        XCTAssertNotEqual(baseline, changedDevice)

        var cache = MultiPhotoHardwareBudgetRejectionCache()
        cache.remember(baseline, cost: 1.2)
        XCTAssertEqual(cache[baseline], 1.2)
        XCTAssertNil(cache[changedGeometry])
        XCTAssertNil(cache[changedFormat])
        XCTAssertNil(cache[changedRotation])
        XCTAssertNil(cache[changedDevice])
    }

    func testRejectionCacheIsBoundedToSixteenEntriesAndUsesFIFO() {
        var cache = MultiPhotoHardwareBudgetRejectionCache(capacity: 100)
        let keys = (0..<17).map { index in
            makeKey(deviceIDs: ["wide-\(index)", "front"])
        }

        for (index, key) in keys.enumerated() {
            cache.remember(key, cost: Float(index + 1))
        }

        XCTAssertEqual(cache.count, 16)
        XCTAssertNil(cache[keys[0]])
        XCTAssertEqual(cache[keys[1]], 2)
        XCTAssertEqual(cache[keys[16]], 17)
    }

    func testUpdatingEntryDoesNotRefreshItsFIFOPosition() {
        var cache = MultiPhotoHardwareBudgetRejectionCache(capacity: 2)
        let first = makeKey(deviceIDs: ["wide-1", "front"])
        let second = makeKey(deviceIDs: ["wide-2", "front"])
        let third = makeKey(deviceIDs: ["wide-3", "front"])
        cache.remember(first, cost: 1.2)
        cache.remember(second, cost: 1.3)
        cache.remember(first, cost: 1.4)
        cache.remember(third, cost: 1.5)

        XCTAssertNil(cache[first])
        XCTAssertEqual(cache[second], 1.3)
        XCTAssertEqual(cache[third], 1.5)
    }

    func testOnlyFiniteOverBudgetCompleteMultiRolePhasesAreRemembered() {
        let valid = MultiPhotoCapturePhase(
            roles: [.backWide, .front],
            deviceIDs: ["wide", "front"]
        )
        XCTAssertTrue(MultiPhotoHardwareBudgetPolicy.shouldRemember(cost: 1.01, phase: valid))
        XCTAssertFalse(MultiPhotoHardwareBudgetPolicy.shouldRemember(cost: 1, phase: valid))
        XCTAssertFalse(MultiPhotoHardwareBudgetPolicy.shouldRemember(cost: .infinity, phase: valid))
        XCTAssertFalse(MultiPhotoHardwareBudgetPolicy.shouldRemember(cost: .nan, phase: valid))
        XCTAssertFalse(MultiPhotoHardwareBudgetPolicy.shouldRemember(
            cost: 1.2,
            phase: MultiPhotoCapturePhase(roles: [.backWide], deviceIDs: ["wide"])
        ))
        XCTAssertFalse(MultiPhotoHardwareBudgetPolicy.shouldRemember(
            cost: 1.2,
            phase: MultiPhotoCapturePhase(roles: [.backWide, .front], deviceIDs: ["wide"])
        ))
    }

    func testSequentialFallbackRequiresCompletePhaseAndPreservesRoleDevicePairs() {
        let phase = MultiPhotoCapturePhase(
            roles: [.backWide, .front, .backTelephoto],
            deviceIDs: ["wide", "front", "tele"]
        )

        let sequential = MultiPhotoHardwareBudgetPolicy.sequentialPhases(for: phase)
        XCTAssertEqual(sequential?.map(\.roles), [[.backWide], [.front], [.backTelephoto]])
        XCTAssertEqual(sequential?.map(\.deviceIDs), [["wide"], ["front"], ["tele"]])
        XCTAssertNil(MultiPhotoHardwareBudgetPolicy.sequentialPhases(
            for: MultiPhotoCapturePhase(roles: [], deviceIDs: [])
        ))
        XCTAssertNil(MultiPhotoHardwareBudgetPolicy.sequentialPhases(
            for: MultiPhotoCapturePhase(roles: [.backWide, .front], deviceIDs: ["wide"])
        ))
    }

    private func makeKey(
        deviceIDs: [String] = ["wide", "front"],
        configuration: MultiPhotoHardwareBudgetRoleConfiguration? = nil
    ) -> MultiPhotoHardwareBudgetKey {
        MultiPhotoHardwareBudgetKey(
            roles: [.backWide, .front],
            deviceIDs: deviceIDs,
            requestedPhotoDimensions: MultiPhotoDimensions(width: 4032, height: 3024),
            maximumPhotoPixelCount: 12_000_000,
            roleConfigurations: [configuration ?? makeConfiguration(deviceID: deviceIDs[0])]
        )
    }

    private func makeConfiguration(
        deviceID: String = "wide",
        selectedVideoWidth: Int = 1280,
        selectedVideoMediaSubtype: UInt32 = 0x34323076,
        captureRotationDegrees: Double = 90,
        selectedPhotoDimensions: MultiPhotoDimensions? = MultiPhotoDimensions(width: 4032, height: 3024)
    ) -> MultiPhotoHardwareBudgetRoleConfiguration {
        MultiPhotoHardwareBudgetRoleConfiguration(
            role: .backWide,
            deviceID: deviceID,
            requestedDimensionsOverride: nil,
            effectiveRequestedDimensions: MultiPhotoDimensions(width: 4032, height: 3024),
            maximumPixelCountOverride: nil,
            effectiveMaximumPixelCount: 12_000_000,
            selectedVideoWidth: selectedVideoWidth,
            selectedVideoHeight: 720,
            selectedVideoMediaSubtype: selectedVideoMediaSubtype,
            selectedVideoFormatIndex: 4,
            supportedFrameRateRanges: [MultiPhotoFrameRateRange(minimumFPS: 24, maximumFPS: 60)],
            configuredFrameRate: 30,
            captureRotationDegrees: captureRotationDegrees,
            supportedPhotoDimensions: [
                MultiPhotoDimensions(width: 4032, height: 3024),
                MultiPhotoDimensions(width: 1920, height: 1080)
            ],
            selectedPhotoDimensions: selectedPhotoDimensions
        )
    }
}
