import XCTest
import CameraContracts
@testable import MultiPhotoModeKit

final class MultiPhotoCaptureTimingPolicyTests: XCTestCase {
    func testRearThreeAndTwoPlusOnePlansDescribeTheActualGrouping() {
        let roles: [MultiCameraRole] = [.backUltraWide, .backWide, .backTelephoto]
        let devices = roles.map { MultiCameraDevice(id: $0.rawValue, role: $0) }
        let exact = AdaptiveMultiPhotoCapturePlanner(capability: .init(devices: devices,
            supportedSets: [.init(deviceIDs: roles.map(\.rawValue))])).plan(for: roles)
        XCTAssertEqual(exact.strategy, .threeSimultaneous)
        XCTAssertTrue(exact.isExactSimultaneous)
        let split = AdaptiveMultiPhotoCapturePlanner(capability: .init(devices: devices,
            supportedSets: [.init(deviceIDs: [roles[0].rawValue, roles[1].rawValue])])).plan(for: roles)
        XCTAssertEqual(split.strategy, .twoPlusOne)
        XCTAssertFalse(split.isExactSimultaneous)
        XCTAssertEqual(split.phases.map(\.roles), [[roles[0], roles[1]], [roles[2]]])
    }
    func testNativeExposureSpreadRatherThanProcessingLatencyDeterminesSynchronization() {
        XCTAssertNil(MultiPhotoCaptureTimingPolicy.unavailableReason(
            plannedSimultaneous: true, nativeCaptureTimestamps: [100_000_000, 149_000_000, 130_000_000]))
        XCTAssertEqual(MultiPhotoCaptureTimingPolicy.unavailableReason(
            plannedSimultaneous: true, nativeCaptureTimestamps: [100_000_000, 151_000_000]),
            "measured_pts_delta_exceeded_50ms")
    }

    func testMissingAndInvalidTimestampsCannotFabricateAnExactShutterEpoch() {
        let cases: [[Int64?]] = [[], [nil, nil], [100, nil], [-1, 100]]
        for values in cases {
            XCTAssertEqual(MultiPhotoCaptureTimingPolicy.unavailableReason(
                plannedSimultaneous: true, nativeCaptureTimestamps: values),
                "native_capture_timestamp_unavailable")
        }
    }

    func testSequentialCaptureIsNeverPromotedByEqualTimestamps() {
        XCTAssertNil(MultiPhotoCaptureTimingPolicy.unavailableReason(
            plannedSimultaneous: false, nativeCaptureTimestamps: [100, 100, 100]))
    }

    func testFiftyMillisecondBoundaryAndLargeClockValues() {
        XCTAssertNil(MultiPhotoCaptureTimingPolicy.unavailableReason(
            plannedSimultaneous: true, nativeCaptureTimestamps: [100, 50_000_100]))
        XCTAssertNil(MultiPhotoCaptureTimingPolicy.unavailableReason(
            plannedSimultaneous: true, nativeCaptureTimestamps: [.max - 50_000_000, .max]))
    }
}
