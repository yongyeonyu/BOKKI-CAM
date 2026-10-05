import CameraUI
import Foundation
import XCTest

final class HUDRasterSizeTests: XCTestCase {
    func testGPSHUD1004BothOrientationsKeepAspectAndTheSamePixelBudget() {
        for source in [CGSize(width: 1080, height: 1920), .init(width: 1920, height: 1080),
                       .init(width: 320, height: 480), .init(width: 1, height: 10)] {
            let size = HUDRasterSize.dashboard(for: source)
            XCTAssertEqual(size.width / size.height, source.width / source.height, accuracy: 0.0001)
            XCTAssertLessThanOrEqual(size.width * size.height, 540 * 960 + 0.0001)
            XCTAssertLessThanOrEqual(max(size.width, size.height), 1280)
        }
        XCTAssertEqual(HUDRasterSize.dashboard(for: .init(width: 1920, height: 1080)),
                       CGSize(width: 960, height: 540))
    }

    func testGPSHUD1004InvalidExtentsCannotCreateUnboundedRasters() {
        for source in [CGSize.zero, .init(width: -1, height: 100),
                       .init(width: CGFloat.infinity, height: 1), .init(width: CGFloat.nan, height: 100),
                       .init(width: 1e200, height: 1e200)] {
            XCTAssertEqual(HUDRasterSize.dashboard(for: source), CGSize(width: 540, height: 960))
        }
    }
}
