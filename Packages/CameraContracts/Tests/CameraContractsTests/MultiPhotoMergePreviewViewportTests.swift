import CoreGraphics
import XCTest
@testable import CameraContracts

// MERGEZOOM1113
final class MultiPhotoMergePreviewViewportTests: XCTestCase {
    private let content = CGRect(x: 0, y: 40, width: 390, height: 520)
    private let view = CGRect(x: 0, y: 0, width: 390, height: 600)

    func testIdentityDrawsEverythingWhereItWas() {
        let identity = MultiPhotoMergePreviewViewport.identity
        XCTAssertTrue(identity.isIdentity)
        let box = CGRect(x: 94, y: 165, width: 202, height: 270)
        XCTAssertEqual(identity.screenRect(forUnzoomedRect: box, content: content), box)
        XCTAssertEqual(identity.visibleUnitRect(ofView: view, content: content), CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(identity.screenPoint(forContentPoint: CGPoint(x: 0, y: 0), content: content), content.origin)
        XCTAssertEqual(identity.contentPoint(forScreenPoint: CGPoint(x: 390, y: 560), content: content), CGPoint(x: 1, y: 1))
    }

    func testScaleIsKeptBetweenOneAndEight() {
        XCTAssertEqual(MultiPhotoMergePreviewViewport(scale: 0.2).scale, 1)
        XCTAssertEqual(MultiPhotoMergePreviewViewport(scale: 30).scale, 8)
        XCTAssertEqual(MultiPhotoMergePreviewViewport(scale: .nan).scale, 1)
        XCTAssertEqual(MultiPhotoMergePreviewViewport(scale: 4).scale, 4)
    }

    func testCentreIsClampedSoThePictureAlwaysFillsItsRectangle() {
        // At 1x nothing can move.
        XCTAssertTrue(MultiPhotoMergePreviewViewport(scale: 1, centerX: 0.9, centerY: 0.1).isIdentity)
        let corner = MultiPhotoMergePreviewViewport(scale: 4, centerX: 2, centerY: -1)
        XCTAssertEqual(corner.centerX, 0.875)
        XCTAssertEqual(corner.centerY, 0.125)
        // The picture's top-right corner sits exactly on the rectangle's corner, not inside it.
        let drawn = corner.screenRect(forUnzoomedRect: content, content: content)
        XCTAssertEqual(drawn.maxX, content.maxX, accuracy: 1e-9)
        XCTAssertEqual(drawn.minY, content.minY, accuracy: 1e-9)
        XCTAssertEqual(drawn.width, content.width * 4, accuracy: 1e-9)
        XCTAssertEqual(MultiPhotoMergePreviewViewport(scale: 2, centerX: .nan, centerY: .infinity).centerX, 0.5)
    }

    func testScreenAndContentPointsAreInverses() {
        let viewport = MultiPhotoMergePreviewViewport(scale: 3.5, centerX: 0.7, centerY: 0.3)
        for point in [CGPoint(x: 0.7, y: 0.3), CGPoint(x: 0.61, y: 0.38), CGPoint(x: 0, y: 1)] {
            let screen = viewport.screenPoint(forContentPoint: point, content: content)
            let back = viewport.contentPoint(forScreenPoint: screen, content: content)
            XCTAssertEqual(back.x, point.x, accuracy: 1e-12)
            XCTAssertEqual(back.y, point.y, accuracy: 1e-12)
        }
        // The centre is drawn in the middle of the content rectangle.
        let middle = viewport.screenPoint(forContentPoint: CGPoint(x: 0.7, y: 0.3), content: content)
        XCTAssertEqual(middle.x, content.midX, accuracy: 1e-9)
        XCTAssertEqual(middle.y, content.midY, accuracy: 1e-9)
    }

    func testRectanglesFollowTheSameMappingAsPoints() {
        let viewport = MultiPhotoMergePreviewViewport(scale: 4, centerX: 0.75, centerY: 0.25)
        let box = CGRect(x: 94, y: 165, width: 202, height: 270)
        let drawn = viewport.screenRect(forUnzoomedRect: box, content: content)
        func unit(_ point: CGPoint) -> CGPoint {
            CGPoint(x: (point.x - content.minX) / content.width, y: (point.y - content.minY) / content.height)
        }
        let topRight = viewport.screenPoint(forContentPoint: unit(CGPoint(x: box.maxX, y: box.minY)), content: content)
        XCTAssertEqual(drawn.maxX, topRight.x, accuracy: 1e-9)
        XCTAssertEqual(drawn.minY, topRight.y, accuracy: 1e-9)
        XCTAssertEqual(drawn.width, box.width * 4, accuracy: 1e-9)
        XCTAssertEqual(drawn.height, box.height * 4, accuracy: 1e-9)
        // A box moved by one point at 1x moves by four on screen: the adjustment steps are easier to see.
        let moved = viewport.screenRect(forUnzoomedRect: box.offsetBy(dx: 1, dy: 0), content: content)
        XCTAssertEqual(moved.minX - drawn.minX, 4, accuracy: 1e-9)
    }

    func testVisibleUnitRectIsThePartOfTheViewThatIsDrawn() {
        let viewport = MultiPhotoMergePreviewViewport(scale: 4, centerX: 0.75, centerY: 0.25)
        let region = viewport.visibleUnitRect(ofView: view, content: content)
        XCTAssertEqual(region.width, 0.25, accuracy: 1e-12)
        XCTAssertEqual(region.height, 0.25, accuracy: 1e-12)
        // The renderer lays the 1x view out `scale` times larger and shifts it by the region's origin:
        // a 1x point must land where `screenRect` puts it.
        let point = CGPoint(x: 296, y: 165)
        let rendered = CGPoint(
            x: view.minX + ((point.x - view.minX) / view.width - region.minX) / region.width * view.width,
            y: view.minY + ((point.y - view.minY) / view.height - region.minY) / region.height * view.height
        )
        let expected = viewport.screenRect(forUnzoomedRect: CGRect(origin: point, size: .zero), content: content).origin
        XCTAssertEqual(rendered.x, expected.x, accuracy: 1e-9)
        XCTAssertEqual(rendered.y, expected.y, accuracy: 1e-9)
    }

    func testPinchKeepsThePointUnderTheFingers() {
        let start = MultiPhotoMergePreviewViewport(scale: 2, centerX: 0.5, centerY: 0.5)
        let fingers = CGPoint(x: 250, y: 260)
        let anchor = start.contentPoint(forScreenPoint: fingers, content: content)
        let zoomed = MultiPhotoMergePreviewViewport.placing(
            contentPoint: anchor, atScreenPoint: fingers, scale: 5, content: content
        )
        XCTAssertEqual(zoomed.scale, 5)
        let after = zoomed.screenPoint(forContentPoint: anchor, content: content)
        XCTAssertEqual(after.x, fingers.x, accuracy: 1e-9)
        XCTAssertEqual(after.y, fingers.y, accuracy: 1e-9)
        // The fingers also move while pinching: the point follows them.
        let movedFingers = CGPoint(x: 230, y: 300)
        let followed = MultiPhotoMergePreviewViewport.placing(
            contentPoint: anchor, atScreenPoint: movedFingers, scale: 5, content: content
        )
        let followedPoint = followed.screenPoint(forContentPoint: anchor, content: content)
        XCTAssertEqual(followedPoint.x, movedFingers.x, accuracy: 1e-9)
        XCTAssertEqual(followedPoint.y, movedFingers.y, accuracy: 1e-9)
    }

    func testPinchPastTheLimitsStopsAtThem() {
        let anchor = CGPoint(x: 0.5, y: 0.5)
        let middle = CGPoint(x: content.midX, y: content.midY)
        XCTAssertEqual(MultiPhotoMergePreviewViewport.placing(
            contentPoint: anchor, atScreenPoint: middle, scale: 40, content: content
        ).scale, 8)
        XCTAssertTrue(MultiPhotoMergePreviewViewport.placing(
            contentPoint: CGPoint(x: 0.9, y: 0.9), atScreenPoint: CGPoint(x: 10, y: 50), scale: 0.3, content: content
        ).isIdentity)
    }

    func testDragMovesThePictureWithTheFingerAndStopsAtTheEdge() {
        let start = MultiPhotoMergePreviewViewport(scale: 4, centerX: 0.5, centerY: 0.5)
        let down = CGPoint(x: 200, y: 300)
        let anchor = start.contentPoint(forScreenPoint: down, content: content)
        // 39 points to the right at 4x: the picture's centre moves left by 39 / (390 * 4).
        let dragged = MultiPhotoMergePreviewViewport.placing(
            contentPoint: anchor, atScreenPoint: CGPoint(x: 239, y: 300), scale: start.scale, content: content
        )
        XCTAssertEqual(dragged.centerX, 0.5 - 0.025, accuracy: 1e-12)
        XCTAssertEqual(dragged.centerY, 0.5, accuracy: 1e-12)
        // A drag far past the edge stops with the picture's left edge on the rectangle's left edge.
        let far = MultiPhotoMergePreviewViewport.placing(
            contentPoint: anchor, atScreenPoint: CGPoint(x: 5000, y: 300), scale: start.scale, content: content
        )
        XCTAssertEqual(far.centerX, 0.125)
        XCTAssertEqual(far.screenRect(forUnzoomedRect: content, content: content).minX, content.minX, accuracy: 1e-9)
    }

    func testCentreArgument() {
        XCTAssertEqual(MultiPhotoMergePreviewViewport.contentPoint(fromArgument: "0.76,0.24"), CGPoint(x: 0.76, y: 0.24))
        XCTAssertEqual(MultiPhotoMergePreviewViewport.contentPoint(fromArgument: " 0.5 , 2 "), CGPoint(x: 0.5, y: 1))
        XCTAssertNil(MultiPhotoMergePreviewViewport.contentPoint(fromArgument: "0.5"))
        XCTAssertNil(MultiPhotoMergePreviewViewport.contentPoint(fromArgument: "a,b"))
        XCTAssertNil(MultiPhotoMergePreviewViewport.contentPoint(fromArgument: nil))
    }
}
