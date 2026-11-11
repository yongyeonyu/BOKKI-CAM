import CameraCore
import CoreGraphics
import XCTest
@testable import CameraUI

/// OVLPROP1112: an overlay keeps the proportions of the frame it was drawn in.
final class OverlayProportionTests: XCTestCase {
    func testPhotoOverlayFillsATallerPaneEvenly() {
        let pane = CGRect(x: 0, y: 0, width: 900, height: 1600)  // 9:16
        let rect = CameraFramingOverlay.proportionalOverlayRect(
            for: OverlayVectorDocument(paths: [], aspectRatio: 0.75), in: pane)
        XCTAssertEqual(rect.height, 1600, accuracy: 0.001)
        XCTAssertEqual(rect.width / rect.height, 0.75, accuracy: 0.0001)
        XCTAssertEqual(rect.midX, pane.midX, accuracy: 0.001)
    }

    func testVideoOverlayFillsAWiderPaneEvenly() {
        let pane = CGRect(x: 10, y: 20, width: 1600, height: 900)
        let rect = CameraFramingOverlay.proportionalOverlayRect(
            for: OverlayVectorDocument(paths: [], aspectRatio: 9.0 / 16.0), in: pane)
        XCTAssertEqual(rect.width, 1600, accuracy: 0.001)
        XCTAssertEqual(rect.width / rect.height, 9.0 / 16.0, accuracy: 0.0001)
        XCTAssertEqual(rect.midY, pane.midY, accuracy: 0.001)
    }

    func testSameShapeIsUnchanged() {
        let pane = CGRect(x: 0, y: 0, width: 300, height: 400)
        XCTAssertEqual(CameraFramingOverlay.proportionalOverlayRect(
            for: OverlayVectorDocument(paths: [], aspectRatio: 0.75), in: pane), pane)
    }

    func testOverlaysSavedBeforeTheShapeWasRecordedAreTreatedAsPhoto() throws {
        let legacy = try JSONDecoder().decode(OverlayVectorDocument.self, from: Data(#"{"paths":[],"version":3}"#.utf8))
        XCTAssertNil(legacy.aspectRatio)
        let pane = CGRect(x: 0, y: 0, width: 300, height: 400)
        XCTAssertEqual(CameraFramingOverlay.proportionalOverlayRect(for: legacy, in: pane), pane)
        let saved = OverlayVectorDocument(paths: [], version: 3, aspectRatio: 0.5625)
        XCTAssertEqual(try JSONDecoder().decode(OverlayVectorDocument.self, from: JSONEncoder().encode(saved)), saved)
    }
}
