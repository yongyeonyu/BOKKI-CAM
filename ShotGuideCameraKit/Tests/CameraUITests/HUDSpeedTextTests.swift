import XCTest
@testable import CameraUI

final class HUDSpeedTextTests: XCTestCase {
    func testMissingInvalidSpeedIsUnavailableRatherThanZero() {
        let invalid: [Double?] = [nil, -.infinity, .infinity, .nan, -1]
        for speed in invalid {
            XCTAssertEqual(HUDSpeedText.format(speed), "--")
        }
    }

    func testStoppedAndMovingSpeedUseTheSamePrecisionInBothRenderers() {
        XCTAssertEqual(HUDSpeedText.format(0), "0.0")
        XCTAssertEqual(HUDSpeedText.format(9.288), "9.3")
        XCTAssertEqual(HUDSpeedText.format(5.771), "5.8")
        XCTAssertEqual(HUDSpeedText.format(36), "36.0")
        XCTAssertEqual(HUDSpeedText.format(100), "100")
        XCTAssertEqual(HUDSpeedText.format(123.6), "124")
    }
}
