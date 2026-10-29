import XCTest
@testable import CameraUI

/// OVLFIT1029: the overlay editor and the camera must map normalized points through the
/// same aspect-fit rectangle, or a saved grid lands away from where it was drawn.
final class CameraFramingOverlayVisibleRectTests: XCTestCase {
    func testNoAspectRatioUsesTheWholeCanvas() {
        let size = CGSize(width: 400, height: 900)
        XCTAssertEqual(CameraFramingOverlay.visibleRect(aspectRatio: nil, in: size), CGRect(origin: .zero, size: size))
        XCTAssertEqual(CameraFramingOverlay.visibleRect(aspectRatio: 0, in: size), CGRect(origin: .zero, size: size))
    }

    func testTallerCanvasLettersBoxesVertically() {
        // 9:16 video inside a 400×900 phone canvas: full width, 711 pt tall, centred.
        let rect = CameraFramingOverlay.visibleRect(aspectRatio: 9.0 / 16.0, in: CGSize(width: 400, height: 900))
        XCTAssertEqual(rect.minX, 0)
        XCTAssertEqual(rect.width, 400)
        XCTAssertEqual(rect.height, 400 * 16 / 9, accuracy: 0.001)
        XCTAssertEqual(rect.minY, (900 - 400 * 16 / 9) / 2, accuracy: 0.001)
    }

    func testWiderCanvasPillarBoxesHorizontally() {
        let rect = CameraFramingOverlay.visibleRect(aspectRatio: 3.0 / 4.0, in: CGSize(width: 900, height: 400))
        XCTAssertEqual(rect.minY, 0)
        XCTAssertEqual(rect.height, 400)
        XCTAssertEqual(rect.width, 300)
        XCTAssertEqual(rect.minX, 300)
    }
}
