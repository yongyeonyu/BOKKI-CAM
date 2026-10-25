import CameraUI
import XCTest

final class DepthMonitorAvailabilityTests: XCTestCase {
    func testLIDAR1025RearLiDARRunsWhenEnabled() {
        XCTAssertTrue(DepthMonitorAvailability.isActive(
            enabled: true, isRearCamera: true, hasRearLiDARDepth: true
        ))
        XCTAssertTrue(DepthMonitorAvailability.isSupported(
            isRearCamera: true, hasRearLiDARDepth: true
        ))
    }

    func testLIDAR1025FrontCameraNeverRunsTheMonitor() {
        // The reported bug: the preference was saved on the back camera and the
        // overlay kept drawing after flipping to the front.
        XCTAssertFalse(DepthMonitorAvailability.isActive(
            enabled: true, isRearCamera: false, hasRearLiDARDepth: true
        ))
        XCTAssertFalse(DepthMonitorAvailability.isSupported(
            isRearCamera: false, hasRearLiDARDepth: true
        ))
    }

    func testLIDAR1025RearWithoutLiDARNeverRunsTheMonitor() {
        XCTAssertFalse(DepthMonitorAvailability.isActive(
            enabled: true, isRearCamera: true, hasRearLiDARDepth: false
        ))
        XCTAssertFalse(DepthMonitorAvailability.isSupported(
            isRearCamera: true, hasRearLiDARDepth: false
        ))
    }

    func testLIDAR1025DisabledStaysOffOnEveryCamera() {
        for isRear in [true, false] {
            for hasLiDAR in [true, false] {
                XCTAssertFalse(DepthMonitorAvailability.isActive(
                    enabled: false, isRearCamera: isRear, hasRearLiDARDepth: hasLiDAR
                ))
            }
        }
    }

    func testLIDAR1025ReasonNamesTheActualCause() {
        XCTAssertEqual(DepthMonitorAvailability.reason(isRearCamera: false),
                       "Depth monitor is available on the rear camera only")
        XCTAssertEqual(DepthMonitorAvailability.reason(isRearCamera: true),
                       "Rear depth needs a LiDAR sensor")
    }
}
