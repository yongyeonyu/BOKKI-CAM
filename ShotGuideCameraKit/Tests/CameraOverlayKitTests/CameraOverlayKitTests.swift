import XCTest
import CameraCore
@testable import CameraOverlayKit

final class CameraOverlayKitTests: XCTestCase {
    func testDualLayoutsDoNotOverlapExceptPIP() {
        let engine = OverlayLayoutEngine()
        let speaker = engine.frames(for: .speaker)
        XCTAssertEqual(speaker.main.width + speaker.sub.width, 1, accuracy: 0.0001)
        XCTAssertEqual(speaker.main.x + speaker.main.width, speaker.sub.x, accuracy: 0.0001)
        let split = engine.frames(for: .equalSplit)
        XCTAssertEqual(split.main.width, split.sub.width, accuracy: 0.0001)
    }

    func testCenteredPortraitCropPreservesTargetRatio() {
        let crop = AspectCropCalculator().centeredCrop(sourceWidth: 4_000, sourceHeight: 3_000, target: .nineBySixteen)
        XCTAssertEqual(crop.width / crop.height, 9.0 / 16.0, accuracy: 0.0001)
        XCTAssertEqual(crop.x, 1_156.25, accuracy: 0.001)
    }

    func testPositionedCropMovesWithinSourceWithoutChangingOutputRatio() {
        let crop = AspectCropCalculator().crop(
            sourceWidth: 4000,
            sourceHeight: 3000,
            target: .nineBySixteen,
            centerX: 0.8,
            centerY: 0.5
        )
        XCTAssertEqual(crop.width / crop.height, 9.0 / 16.0, accuracy: 0.0001)
        XCTAssertGreaterThan(crop.x, 2000)
        XCTAssertGreaterThanOrEqual(crop.x, 0)
        XCTAssertLessThanOrEqual(crop.x + crop.width, 4000)
    }
}
