import CameraUI
import XCTest

final class DepthMonitorAvailabilityTests: XCTestCase {
    func testLIDAR1025RearLiDARRunsWhenEnabled() {
        XCTAssertTrue(DepthMonitorAvailability.isActive(
            enabled: true, hasDepthDevice: true
        ))
        XCTAssertTrue(DepthMonitorAvailability.isSupported(hasDepthDevice: true))
    }

    /// LIDAR1025: the front TrueDepth camera delivers depth frames, so a front lens that
    /// exposes depth formats runs the monitor instead of being blocked by its camera side.
    func testLIDAR1025FrontDepthDeviceRunsWhenEnabled() {
        XCTAssertTrue(DepthMonitorAvailability.isActive(
            enabled: true, hasDepthDevice: true
        ))
    }

    func testLIDAR1025FrontLensWithoutDepthNeverRunsTheMonitor() {
        // The reported bug: the preference was saved on the back camera and the overlay kept
        // drawing after flipping to a front lens that has no depth formats.
        XCTAssertFalse(DepthMonitorAvailability.isActive(
            enabled: true, hasDepthDevice: false
        ))
        XCTAssertFalse(DepthMonitorAvailability.isSupported(hasDepthDevice: false))
    }

    func testLIDAR1025DisabledStaysOffOnEveryDevice() {
        for hasDevice in [true, false] {
            XCTAssertFalse(DepthMonitorAvailability.isActive(
                enabled: false, hasDepthDevice: hasDevice
            ))
        }
    }

    func testLIDAR1025ReasonNamesTheActualCause() {
        XCTAssertEqual(DepthMonitorAvailability.reason(isRearCamera: false),
                       "This front lens has no depth sensor")
        XCTAssertEqual(DepthMonitorAvailability.reason(isRearCamera: true),
                       "Rear depth needs a LiDAR sensor")
    }
}
