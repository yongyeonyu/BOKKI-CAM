import CoreGraphics
import XCTest
@testable import CameraUI

/// GRIDICON1112: the grid menu icons draw each grid's own lines inside the icon frame.
final class CameraGridPresetThumbnailTests: XCTestCase {
    func testNByNThumbnailHasInnerLinesOnly() {
        let size = CameraGridPresetThumbnail.size
        XCTAssertEqual(CameraGridPresetThumbnail.nByNSegments(dimension: 5, in: size).count, 8)
        XCTAssertTrue(CameraGridPresetThumbnail.nByNSegments(dimension: 1, in: size).isEmpty)
    }

    func testEveryPresetThumbnailStaysInsideItsFrame() {
        let size = CameraGridPresetThumbnail.size
        for preset in CameraGridPreset.allCases where preset.isVisible {
            let segments = preset.segments(in: size)
            XCTAssertFalse(segments.isEmpty, "\(preset)")
            for point in segments.flatMap({ [$0.0, $0.1] }) {
                XCTAssertTrue((-0.001...size.width + 0.001).contains(point.x) && (-0.001...size.height + 0.001).contains(point.y),
                              "\(preset) \(point)")
            }
        }
    }
}
