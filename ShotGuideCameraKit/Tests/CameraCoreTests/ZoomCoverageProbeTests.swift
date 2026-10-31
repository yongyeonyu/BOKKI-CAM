import XCTest
import CoreGraphics
@testable import CameraCore

final class ZoomCoverageProbeTests: XCTestCase {
    func testAutoZoomCoversOutput() {
        for (w, h) in [(3840, 2160), (2160, 3840), (1920, 1080)] {
            for deg in stride(from: -90.0, through: 90.0, by: 5.0) {
                for maxDeg in [0.0, 15.0, 30.0] {
                    var filter = HorizonLockAngleFilter(mode: .lock360, fixedCropMaximumDegrees: maxDeg)
                    let t = filter.transform(rollRadians: -deg * .pi / 180, timestamp: 0, width: w, height: h)
                    let out = t.outputDimensions
                    let inv = t.affineTransform.inverted()
                    let corners = [CGPoint(x: 0, y: 0), CGPoint(x: CGFloat(out.width), y: 0),
                                   CGPoint(x: 0, y: CGFloat(out.height)), CGPoint(x: CGFloat(out.width), y: CGFloat(out.height))]
                    for c in corners {
                        let p = c.applying(inv)
                        let ok = p.x >= -1 && p.x <= CGFloat(w) + 1 && p.y >= -1 && p.y <= CGFloat(h) + 1
                        if !ok { XCTFail("uncovered \(w)x\(h) deg=\(deg) max=\(maxDeg) rot=\(t.rotationDegrees) zoom=\(t.zoom) crop=\(t.cropScale) corner=\(c) -> \(p)"); return }
                    }
                }
            }
        }
    }
}
