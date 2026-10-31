import XCTest
import CoreGraphics
@testable import CameraCore

/// HZLIB1031: the chain filter -> shake crop -> renderer transform -> held frame, tested as one unit.
/// The zoom was once dropped between the filter and the renderer; only a seam test sees that.
final class HorizonLockPipelineSeamTests: XCTestCase {
    private func covers(_ t: HorizonLockTransform) -> Bool {
        let inverse = t.affineTransform.inverted()
        let out = t.outputDimensions
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: CGFloat(out.width), y: 0),
                       CGPoint(x: 0, y: CGFloat(out.height)), CGPoint(x: CGFloat(out.width), y: CGFloat(out.height))]
        return corners.allSatisfy {
            let p = $0.applying(inverse)
            return p.x >= -1 && p.x <= CGFloat(t.sourceWidth) + 1 && p.y >= -1 && p.y <= CGFloat(t.sourceHeight) + 1
        }
    }

    func testRendererTransformKeepsZoomAndCoversTheOutputForEveryPolicy() {
        for (w, h) in [(3840, 2160), (2160, 3840), (1920, 1080), (1440, 1080)] {
            for limit in [0.0, 10.0, 15.0, 30.0] {
                for shake in [1.0, 1.05, 1.15] {
                    for deg in stride(from: -120.0, through: 120.0, by: 7.0) {
                        var filter = HorizonLockAngleFilter(mode: .lock360, fixedCropMaximumDegrees: limit)
                        let raw = filter.transform(rollRadians: deg * .pi / 180, timestamp: 0, width: w, height: h)
                            .applyingShakeCrop(shake)
                        let final = raw.forRenderer(presentationTimestamp: 0, rollEnabled: true, translationX: 0, translationY: 0)
                        XCTAssertEqual(final.zoom, raw.zoom)
                        XCTAssertEqual(final.cropScale, raw.cropScale)
                        // The renderer turns the opposite way; coverage is judged on the renderer's own affine
                        // with the sign the shader uses, so negate back for the geometric check.
                        let geometric = HorizonLockTransform(
                            presentationTimestamp: 0, hostTimestamp: 0, rotationDegrees: raw.rotationDegrees,
                            cropScale: raw.cropScale, zoom: raw.zoom, sourceWidth: w, sourceHeight: h
                        )
                        XCTAssertTrue(covers(geometric), "\(w)x\(h) limit=\(limit) shake=\(shake) deg=\(deg)")
                    }
                }
            }
        }
    }

    func testFixedLimitStopsAtTheLimitAndAutoFitNeverStops() {
        let fixed = HorizonLockGeometry.correction(targetDegrees: 40, width: 1920, height: 1080, cropScale: 1.4, fixedLimitDegrees: 15)
        XCTAssertEqual(fixed.rotationDegrees, 15); XCTAssertEqual(fixed.zoom, 1)
        let negative = HorizonLockGeometry.correction(targetDegrees: -40, width: 1920, height: 1080, cropScale: 1.4, fixedLimitDegrees: 15)
        XCTAssertEqual(negative.rotationDegrees, -15)
        let auto = HorizonLockGeometry.correction(targetDegrees: 40, width: 1920, height: 1080, cropScale: 1, fixedLimitDegrees: 0)
        XCTAssertEqual(auto.rotationDegrees, 40); XCTAssertGreaterThan(auto.zoom, 1)
        let level = HorizonLockGeometry.correction(targetDegrees: 0, width: 1920, height: 1080, cropScale: 1, fixedLimitDegrees: 0)
        XCTAssertEqual(level.zoom, 1)
    }

    func testHeldFrameKeepsItsDirection() {
        var filter = HorizonLockAngleFilter(mode: .lock360, fixedCropMaximumDegrees: 30)
        let raw = filter.transform(rollRadians: 12 * .pi / 180, timestamp: 0, width: 1920, height: 1080)
        let rendered = raw.forRenderer(presentationTimestamp: 0, rollEnabled: true, translationX: 0, translationY: 0)
        XCTAssertEqual(rendered.heldRotationDegrees(rollEnabled: true), raw.rotationDegrees, accuracy: 1e-9)
        XCTAssertEqual(rendered.heldRotationDegrees(rollEnabled: false), 0)
    }

    func testShakeCropOnlyEverEnlargesTheCropAndKeepsCoverage() {
        var filter = HorizonLockAngleFilter(mode: .lock360, fixedCropMaximumDegrees: 0)
        let raw = filter.transform(rollRadians: 35 * .pi / 180, timestamp: 0, width: 1920, height: 1080)
        XCTAssertEqual(raw.applyingShakeCrop(0.9).cropScale, raw.cropScale)
        XCTAssertGreaterThanOrEqual(raw.applyingShakeCrop(1.2).cropScale, 1.2)
    }
}
