import CameraContracts
import CoreGraphics
import XCTest
@testable import CameraCore

final class BubbleLevelProjectionTests: XCTestCase {
    func testUprightCenterInEveryPhotoOrientationAndDisplayRotation() {
        let poses: [(CameraPhysicalOrientation, SIMD3<Double>)] = [
            (.portrait, SIMD3(0, -1, 0)), (.portraitUpsideDown, SIMD3(0, 1, 0)),
            (.landscapeLeft, SIMD3(-1, 0, 0)), (.landscapeRight, SIMD3(1, 0, 0))
        ]
        for (orientation, gravity) in poses {
            for rotation in [0.0, 90, -90, 180] {
                let result = BubbleLevelProjection.offset(bubbleX: 1, bubbleY: 1, gravity: gravity,
                    physicalOrientation: orientation, contentRotationDegrees: rotation)
                XCTAssertEqual(result.x, 0, accuracy: 0.000_001)
                XCTAssertEqual(result.y, 0, accuracy: 0.000_001)
            }
        }
    }

    func testPhotoUsesPhysicalGravityRatherThanStaleVideoBubble() {
        let result = BubbleLevelProjection.offset(bubbleX: 0, bubbleY: 0,
            gravity: SIMD3(0.1, -sqrt(0.99), 0), physicalOrientation: .portrait)
        XCTAssertGreaterThan(abs(result.x), BubbleLevelHapticPolicy.releaseDistance)
        XCTAssertEqual(result.y, 0)
    }

    func testVideoAxesRotateWithDisplayedBubbleAndRequireBothAxesCentered() {
        let scale = BubbleLevelProjection.fullScaleGravity
        let result = BubbleLevelProjection.offset(bubbleX: 0.1 * scale, bubbleY: -0.2 * scale,
            gravity: SIMD3(0, -1, 0), contentRotationDegrees: 90)
        XCTAssertEqual(result.x, 0.2, accuracy: 0.000_001)
        XCTAssertEqual(result.y, 0.1, accuracy: 0.000_001)
        var policy = BubbleLevelHapticPolicy()
        XCTAssertNil(policy.update(x: result.x, y: result.y, at: 0, enabled: true))
    }

    func testNearFlatPhotoCannotProduceFalseCenter() {
        let result = BubbleLevelProjection.offset(bubbleX: 0, bubbleY: 0,
            gravity: SIMD3(0.01, 0.01, 0.999), physicalOrientation: .portrait)
        XCTAssertEqual(result.x, 0)
        XCTAssertEqual(result.y, 1)
    }

    func testInvalidProjectionCannotTriggerCenteredHaptic() {
        for result in [
            BubbleLevelProjection.offset(bubbleX: .nan, bubbleY: 0, gravity: SIMD3(0, -1, 0)),
            BubbleLevelProjection.offset(bubbleX: 0, bubbleY: 0, gravity: SIMD3(0, .nan, 0), physicalOrientation: .portrait),
            BubbleLevelProjection.offset(bubbleX: 0, bubbleY: 0, gravity: SIMD3(0, -1, 0), contentRotationDegrees: .infinity)
        ] {
            XCTAssertFalse(result.x.isFinite)
            var policy = BubbleLevelHapticPolicy()
            XCTAssertNil(policy.update(x: result.x, y: result.y, at: 0, enabled: true))
        }
    }
}
