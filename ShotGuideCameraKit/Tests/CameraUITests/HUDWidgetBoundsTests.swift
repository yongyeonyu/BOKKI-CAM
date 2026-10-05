import CameraUI
import Foundation
import XCTest

final class HUDWidgetBoundsTests: XCTestCase {
    func testGPSHUD1004DefaultAndEdgeTextWidgetsStayFullyInsideCanvas() {
        let canvas = CGSize(width: 540, height: 960)
        for x in [0.0, 0.16, 0.5, 0.84, 1.0] {
            for y in [0.0, 0.27, 0.7, 1.0] {
                let size = CGSize(width: canvas.width * 0.436, height: canvas.height * 0.083)
                let center = HUDWidgetBounds.center(normalizedCenter: CGPoint(x: x, y: y),
                    widgetSize: size, canvasSize: canvas)
                let frame = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                    width: size.width, height: size.height)
                XCTAssertGreaterThanOrEqual(frame.minX, 6)
                XCTAssertLessThanOrEqual(frame.maxX, canvas.width - 6)
                XCTAssertGreaterThanOrEqual(frame.minY, 6)
                XCTAssertLessThanOrEqual(frame.maxY, canvas.height - 6)
            }
        }
    }

    func testGPSHUD1004MediaCanvasHasNoShutterReserveOrCollapsedLandscapeCenters() {
        let canvas = CGSize(width: 540, height: 303.75)
        let size = CGSize(width: canvas.width * 0.385, height: canvas.height * 0.083)
        let centers = [0.4, 0.5, 0.6, 0.7].map {
            HUDWidgetBounds.center(normalizedCenter: CGPoint(x: 0.16, y: $0),
                widgetSize: size, canvasSize: canvas, canvas: .media)
        }
        for pair in zip(centers, centers.dropFirst()) {
            XCTAssertGreaterThan(pair.1.y - pair.0.y, size.height)
        }
        XCTAssertEqual(centers.first!.x - size.width / 2, 6, accuracy: 0.0001)
    }
}
