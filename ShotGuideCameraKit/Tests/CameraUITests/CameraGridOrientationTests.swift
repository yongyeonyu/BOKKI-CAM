import CoreGraphics
import XCTest
@testable import CameraUI

/// GRIDROT1112: a preset is laid out in the frame as the phone is held, then turned onto the portrait screen.
final class CameraGridOrientationTests: XCTestCase {
    private let screen = CGSize(width: 300, height: 400)

    private func endpoints(_ layer: CameraGridLayer) -> [CGPoint] {
        layer.segments(in: screen).flatMap { [$0.0, $0.1] }
    }

    func testPortraitIsUnchanged() {
        let layer = CameraGridLayer(preset: .goldenTriangle)
        XCTAssertEqual(endpoints(layer.upright(forContentRotationDegrees: 0)), endpoints(layer))
    }

    func testTurnedLayersStayOnScreen() {
        for preset in CameraGridPreset.allCases where preset.isVisible {
            for degrees in [90.0, -90, 180] {
                for p in endpoints(CameraGridLayer(preset: preset).upright(forContentRotationDegrees: degrees)) {
                    XCTAssertTrue((-0.01...screen.width + 0.01).contains(p.x) && (-0.01...screen.height + 0.01).contains(p.y),
                                  "\(preset) \(degrees) \(p)")
                }
            }
        }
    }

    /// The falling diagonal (held frame top left to bottom right) turned clockwise runs from the screen's top right
    /// to bottom left, so it still falls as seen in the photo.
    func testDiagonalFollowsTheHeldFrame() {
        let turned = CameraGridLayer(preset: .goldenTriangle).upright(forContentRotationDegrees: 90).segments(in: screen)
        XCTAssertEqual(turned[0].0.x, 300, accuracy: 0.001); XCTAssertEqual(turned[0].0.y, 0, accuracy: 0.001)
        XCTAssertEqual(turned[0].1.x, 0, accuracy: 0.001); XCTAssertEqual(turned[0].1.y, 400, accuracy: 0.001)
        let back = CameraGridLayer(preset: .goldenTriangle).upright(forContentRotationDegrees: -90).segments(in: screen)
        XCTAssertEqual(back[0].0.x, 0, accuracy: 0.001); XCTAssertEqual(back[0].0.y, 400, accuracy: 0.001)
    }

    /// A 4:5 crop is a portrait slice of the frame the photo will have: in landscape it crops the long screen side.
    func testSocialCropIsPortraitInTheHeldFrame() {
        let portrait = CameraGridLayer(preset: .crop4x5).segments(in: screen)
        XCTAssertTrue(portrait.allSatisfy { $0.0.y == $0.1.y }, "300×400 is narrower than 4:5: top and bottom lines")
        let landscape = CameraGridLayer(preset: .crop4x5).upright(forContentRotationDegrees: 90).segments(in: screen)
        XCTAssertTrue(landscape.allSatisfy { abs($0.0.y - $0.1.y) < 0.001 }, "held 400×300: lines across the short screen side")
    }

    func testOrientationIsNotSaved() throws {
        let layer = CameraGridLayer(id: "a", preset: .goldenRatio).upright(forContentRotationDegrees: 90)
        let decoded = try JSONDecoder().decode(CameraGridLayer.self, from: JSONEncoder().encode(layer))
        XCTAssertEqual(decoded, CameraGridLayer(id: "a", preset: .goldenRatio))
    }
}
