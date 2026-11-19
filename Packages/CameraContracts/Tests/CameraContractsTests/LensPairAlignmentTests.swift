import XCTest
@testable import CameraContracts

// MERGEAUTO1119
final class LensPairAlignmentTests: XCTestCase {
    /// Matches on a grid over the wide's footprint (about ±0.27 × ±0.2 of the long side), moved by a known
    /// homography and k1, with a little noise.
    private func matches(
        homography h: [Double], k1: Double, grid: Int = 11, noise: Double = 0, outliers: Int = 0
    ) -> [LensPairMatch] {
        var generator = SystemRandomNumberGenerator()
        var result: [LensPairMatch] = []
        for row in 0..<grid {
            for column in 0..<grid {
                let x = -0.27 + 0.54 * Double(column) / Double(grid - 1)
                let y = -0.2 + 0.4 * Double(row) / Double(grid - 1)
                var point = LensPairAlignmentFitter.predicted(x, y, homography: h, k1: k1)
                if noise > 0 {
                    point.x += Double.random(in: -noise...noise, using: &generator)
                    point.y += Double.random(in: -noise...noise, using: &generator)
                }
                result.append(LensPairMatch(idealX: x, idealY: y, capturedX: point.x, capturedY: point.y))
            }
        }
        for index in 0..<outliers {
            let match = result[index * 7 % result.count]
            result[index * 7 % result.count] = LensPairMatch(
                idealX: match.idealX, idealY: match.idealY,
                capturedX: match.capturedX + 0.01, capturedY: match.capturedY - 0.008
            )
        }
        return result
    }

    private func rotation(degrees: Double, scale: Double = 1, tx: Double = 0, ty: Double = 0) -> [Double] {
        let angle = degrees * .pi / 180
        return [scale * cos(angle), -scale * sin(angle), tx, scale * sin(angle), scale * cos(angle), ty, 0, 0, 1]
    }

    func testRecoversARotationWithPerspectiveAndK1() {
        var h = rotation(degrees: 0.6, scale: 1.008, tx: 0.002, ty: -0.0015)
        h[6] = 0.012
        h[7] = -0.008
        let fit = LensPairAlignmentFitter.fit(matches: matches(homography: h, k1: -0.04, noise: 0.0001))
        XCTAssertEqual(fit.model, .homography, fit.reason ?? "")
        XCTAssertEqual(fit.rotationDegrees, 0.6, accuracy: 0.05)
        // What matters is where the points land: under half a pixel on a 1024-pixel picture (the pull
        // towards no perspective and no k1 costs a little).
        XCTAssertLessThan(fit.rmsResidual, 0.0005)
        XCTAssertLessThan(fit.rmsResidual, fit.rmsResidualBefore * 0.2)
        let truth = LensPairAlignmentFitter.predicted(0.2, -0.15, homography: h, k1: -0.04)
        let found = fit.captured(idealX: 0.2, idealY: -0.15)
        XCTAssertEqual(found.x, truth.x, accuracy: 0.0006)
        XCTAssertEqual(found.y, truth.y, accuracy: 0.0006)
    }

    func testOutliersAreDropped() {
        let h = rotation(degrees: -0.4, tx: 0.001)
        let fit = LensPairAlignmentFitter.fit(matches: matches(homography: h, k1: 0, noise: 0.00005, outliers: 10))
        XCTAssertNotEqual(fit.model, .none, fit.reason ?? "")
        XCTAssertGreaterThanOrEqual(fit.rejectedMatches, 8)
        XCTAssertEqual(fit.rotationDegrees, -0.4, accuracy: 0.05)
    }

    func testFewMatchesFallBackToSimilarityAndFewerToNone() {
        let h = rotation(degrees: 0.5, scale: 1.01)
        let some = LensPairAlignmentFitter.fit(matches: matches(homography: h, k1: 0, grid: 5))
        XCTAssertEqual(some.model, .similarity)
        XCTAssertEqual(some.reason, "few_matches")
        XCTAssertEqual(some.rotationDegrees, 0.5, accuracy: 0.02)
        let few = LensPairAlignmentFitter.fit(matches: matches(homography: h, k1: 0, grid: 3))
        XCTAssertEqual(few.model, .none)
        XCTAssertEqual(few.reason, "too_few_matches")
    }

    func testAnswerPastTheLimitsIsRefused() {
        // A 5 degree turn is not a lens pair: wrong matches.
        let fit = LensPairAlignmentFitter.fit(matches: matches(homography: rotation(degrees: 5), k1: 0))
        XCTAssertEqual(fit.model, .none)
        XCTAssertTrue(fit.reason?.contains("rotation") == true, fit.reason ?? "")
        // After a manual adjustment the room is smaller.
        let small = matches(homography: rotation(degrees: 1.5), k1: 0)
        XCTAssertEqual(LensPairAlignmentFitter.fit(matches: small).model, .homography)
        XCTAssertEqual(LensPairAlignmentFitter.fit(matches: small, limits: .afterManualAdjustment).model, .none)
    }

    func testAlreadyAlignedPicturesAreLeftAlone() {
        let fit = LensPairAlignmentFitter.fit(
            matches: matches(homography: LensPairAlignment.identityHomography, k1: 0, noise: 0.0002)
        )
        XCTAssertEqual(fit.model, .none)
        XCTAssertTrue(fit.reason?.contains("no_gain") == true, fit.reason ?? "")
    }

    func testInverse() throws {
        var h = rotation(degrees: 1, scale: 1.02, tx: 0.01, ty: -0.02)
        h[6] = 0.01
        let inverse = try XCTUnwrap(LensPairAlignmentFitter.inverse(h))
        let point = LensPairAlignmentFitter.predicted(0.3, -0.1, homography: h, k1: 0)
        let back = LensPairAlignmentFitter.predicted(point.x, point.y, homography: inverse, k1: 0)
        XCTAssertEqual(back.x, 0.3, accuracy: 1e-9)
        XCTAssertEqual(back.y, -0.1, accuracy: 1e-9)
    }

    /// A textured picture seen twice: the matcher finds the shift and the turn, and the seam error falls.
    func testMatcherAndSeamErrorOnASyntheticPair() throws {
        func scene(_ x: Double, _ y: Double) -> Float {
            Float(0.5 + 0.2 * sin(x * 0.11) * cos(y * 0.07) + 0.15 * sin((x + y) * 0.23) + 0.1 * cos(x * 0.37 - y * 0.29))
        }
        let ultraWidth = 512, ultraHeight = 384
        var ultraPixels = [Float](repeating: 0, count: ultraWidth * ultraHeight)
        for y in 0..<ultraHeight { for x in 0..<ultraWidth { ultraPixels[y * ultraWidth + x] = scene(Double(x), Double(y)) } }
        let ultra = LensPairGrayImage(width: ultraWidth, height: ultraHeight, pixels: ultraPixels)
        // The wide shows the middle, turned by 0.5 degrees and moved by (2.5, -1.5) pixels against where
        // the footprint says it is.
        let wideWidth = 256, wideHeight = 192
        let footprint = LensPairFootprint(originX: 128, originY: 96, width: 256, height: 192)
        let angle = 0.5 * Double.pi / 180
        var widePixels = [Float](repeating: 0, count: wideWidth * wideHeight)
        for y in 0..<wideHeight {
            for x in 0..<wideWidth {
                let cx = Double(x) + 128 - Double(ultraWidth - 1) / 2, cy = Double(y) + 96 - Double(ultraHeight - 1) / 2
                let sx = cos(angle) * cx - sin(angle) * cy + 2.5 + Double(ultraWidth - 1) / 2
                let sy = sin(angle) * cx + cos(angle) * cy - 1.5 + Double(ultraHeight - 1) / 2
                widePixels[y * wideWidth + x] = scene(sx, sy) * 0.8 + 0.05   // another exposure
            }
        }
        let wide = LensPairGrayImage(width: wideWidth, height: wideHeight, pixels: widePixels)
        let found = LensPairMatcher.matches(wide: wide, ultraWide: ultra, footprint: footprint)
        XCTAssertGreaterThan(found.count, 80)
        let fit = LensPairAlignmentFitter.fit(matches: found)
        XCTAssertNotEqual(fit.model, .none, fit.reason ?? "")
        XCTAssertEqual(fit.rotationDegrees, 0.5, accuracy: 0.08)
        XCTAssertEqual(fit.homography[2] * 512, 2.5, accuracy: 0.4)
        XCTAssertEqual(fit.homography[5] * 512, -1.5, accuracy: 0.4)
        let before = try XCTUnwrap(LensPairAlignmentFitter.seamError(
            wide: wide, ultraWide: ultra, footprint: footprint, alignment: nil
        ))
        let after = try XCTUnwrap(LensPairAlignmentFitter.seamError(
            wide: wide, ultraWide: ultra, footprint: footprint, alignment: fit
        ))
        XCTAssertLessThan(after, before * 0.5)
    }
}

// MERGEAUTO1119 (local warp)
final class LensPairResidualFieldTests: XCTestCase {
    private func matches(residual: (Double, Double) -> (Double, Double)) -> [LensPairMatch] {
        var result: [LensPairMatch] = []
        for row in 0..<9 {
            for column in 0..<9 {
                let x = -0.27 + 0.54 * Double(column) / 8, y = -0.2 + 0.4 * Double(row) / 8
                let moved = residual(x, y)
                result.append(LensPairMatch(idealX: x, idealY: y, capturedX: x + moved.0, capturedY: y + moved.1))
            }
        }
        return result
    }

    private let identity = LensPairAlignment(
        model: .homography, homography: LensPairAlignment.identityHomography, k1Delta: 0,
        rmsResidualBefore: 0, rmsResidual: 0, usedMatches: 0, rejectedMatches: 0, reason: nil
    )

    func testRecoversASmoothResidualAndFadesOutsideTheMatches() throws {
        // A residual that grows to the right (the near side of the scene): 0.002 at the right edge.
        let field = try XCTUnwrap(LensPairResidualField.fit(
            matches: matches { x, _ in (0.002 * (x + 0.27) / 0.54, -0.0005) }, alignment: identity
        ))
        let inside = field.displacement(atX: 0.25, y: 0)
        XCTAssertEqual(inside.x, 0.002, accuracy: 0.0007)
        XCTAssertEqual(inside.y, -0.0005, accuracy: 0.0003)
        let left = field.displacement(atX: -0.25, y: 0)
        XCTAssertLessThan(abs(left.x), 0.0007)
        // Far outside the measured part it fades towards nothing.
        let far = field.displacement(atX: 0.55, y: 0.45)
        XCTAssertLessThan(abs(far.x), abs(inside.x))
        XCTAssertLessThanOrEqual(field.maximumDisplacement, 0.006)
    }

    func testNoResidualGivesNoField() {
        XCTAssertNil(LensPairResidualField.fit(matches: matches { _, _ in (0, 0) }, alignment: identity))
        XCTAssertNil(LensPairResidualField.fit(matches: [], alignment: identity))
    }

    func testWrongMatchesAreLeftOut() throws {
        var set = matches { _, _ in (0.0012, 0) }
        set[10] = LensPairMatch(idealX: set[10].idealX, idealY: set[10].idealY, capturedX: set[10].idealX + 0.05, capturedY: set[10].idealY)
        let field = try XCTUnwrap(LensPairResidualField.fit(matches: set, alignment: identity))
        XCTAssertEqual(field.usedMatches, 80)
        XCTAssertEqual(field.displacement(atX: 0, y: 0).x, 0.0012, accuracy: 0.0004)
    }
}
