import CoreGraphics
import XCTest
@testable import CameraUI

/// The golden ratio card's spiral must be one smooth curve: no cusp where two quarter arcs meet and always turning
/// the same way, in every orientation and in both landscape and portrait frames.
final class GoldenSpiralSmoothnessTests: XCTestCase {
    private let arcSegmentCount = 16
    private let squares = 9

    private func spiral(_ preset: CameraGridPreset, _ size: CGSize) -> [(CGPoint, CGPoint)] {
        let all = preset.segments(in: size)
        XCTAssertEqual(all.count, squares * (arcSegmentCount + 1))
        // Each square adds its divider, then its arc.
        return all.enumerated().filter { $0.offset % (arcSegmentCount + 1) != 0 }.map(\.element)
    }

    func testSpiralIsContinuousWithoutCuspsAndTurnsOneWay() {
        for preset in CameraGridPreset.goldenRatioFamily {
            for size in [CGSize(width: 1618, height: 1000), CGSize(width: 390, height: 844)] {
                let arc = spiral(preset, size)
                var turnSign: CGFloat = 0
                for (a, b) in zip(arc, arc.dropFirst()) {
                    XCTAssertEqual(a.1.x, b.0.x, accuracy: 0.001, "\(preset) \(size) gap")
                    XCTAssertEqual(a.1.y, b.0.y, accuracy: 0.001, "\(preset) \(size) gap")
                    let u = CGVector(dx: a.1.x - a.0.x, dy: a.1.y - a.0.y)
                    let v = CGVector(dx: b.1.x - b.0.x, dy: b.1.y - b.0.y)
                    let dot = u.dx * v.dx + u.dy * v.dy
                    let cross = u.dx * v.dy - u.dy * v.dx
                    let cosine = dot / max(hypot(u.dx, u.dy) * hypot(v.dx, v.dy), .ulpOfOne)
                    // 16 steps per quarter turn: neighbours differ by about 5.6°, never a reversal.
                    XCTAssertGreaterThan(cosine, 0.98, "\(preset) \(size) cusp")
                    if turnSign == 0 { turnSign = cross.sign == .minus ? -1 : 1 }
                    XCTAssertGreaterThan(cross * turnSign, 0, "\(preset) \(size) inflection")
                }
            }
        }
    }
}
