import XCTest
@testable import MultiCameraModeRuntime

#if os(iOS)
@preconcurrency import AVFoundation
#endif

final class MultiCameraSessionResourceCostSnapshotTests: XCTestCase {
    func testSnapshotKeepsHardwareAndSystemPressureCostsTogether() {
        let snapshot = MultiCameraSessionResourceCostSnapshot(
            hardwareCost: 0.42,
            systemPressureCost: 0.73
        )

        XCTAssertEqual(snapshot.hardwareCost, 0.42)
        XCTAssertEqual(snapshot.systemPressureCost, 0.73)
    }

#if os(iOS)
    func testGraphRuntimeSnapshotReadsBothSessionCosts() {
        let runtime = MultiCameraCaptureGraphRuntime()
        let snapshot = runtime.resourceCostSnapshot()

        XCTAssertEqual(snapshot.hardwareCost.bitPattern, runtime.session.hardwareCost.bitPattern)
        XCTAssertEqual(
            snapshot.systemPressureCost.bitPattern,
            runtime.session.systemPressureCost.bitPattern
        )
    }
#endif
}
