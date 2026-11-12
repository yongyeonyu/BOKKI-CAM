import XCTest
@testable import CameraContracts

final class LensPairDistortionFitterTests: XCTestCase {
    /// Matches on a grid over the middle of the picture, as the wide lens covers it.
    private func matches(scale: Double, shift: (Double, Double), k1: Double, k2: Double, reach: Double = 0.24) -> [LensPairMatch] {
        var result: [LensPairMatch] = []
        for row in 0..<9 {
            for column in 0..<9 {
                let x = (Double(column) / 8 - 0.5) * 2 * reach * 0.75
                let y = (Double(row) / 8 - 0.5) * 2 * reach
                let truth = LensPairDistortionFitter.predicted(
                    LensPairMatch(idealX: x, idealY: y, capturedX: 0, capturedY: 0),
                    [scale, shift.0, shift.1, k1, k2]
                )
                result.append(LensPairMatch(idealX: x, idealY: y, capturedX: truth.x, capturedY: truth.y))
            }
        }
        return result
    }

    func testRecoversKnownDistortionScaleAndShift() throws {
        let fit = try LensPairDistortionFitter.fit(matches: matches(scale: 1.03, shift: (0.004, -0.006), k1: -0.08, k2: 0))
        XCTAssertEqual(fit.coefficients.count, 1)
        XCTAssertEqual(fit.coefficients[0], -0.08, accuracy: 1e-5)
        XCTAssertEqual(fit.scale, 1.03, accuracy: 1e-6)
        XCTAssertEqual(fit.shiftX, 0.004, accuracy: 1e-7)
        XCTAssertEqual(fit.shiftY, -0.006, accuracy: 1e-7)
        XCTAssertLessThan(fit.rmsResidual, 1e-8)
        XCTAssertGreaterThan(fit.rmsResidualWithoutDistortion, fit.rmsResidual * 100)
    }

    func testSecondOrderRecoversBothCoefficients() throws {
        let fit = try LensPairDistortionFitter.fit(
            matches: matches(scale: 0.98, shift: (0, 0.002), k1: 0.05, k2: -0.3, reach: 0.45), order: 2
        )
        XCTAssertEqual(fit.coefficients[0], 0.05, accuracy: 1e-4)
        XCTAssertEqual(fit.coefficients[1], -0.3, accuracy: 1e-3)
    }

    func testStraightLensGivesNoDistortion() throws {
        let fit = try LensPairDistortionFitter.fit(matches: matches(scale: 1, shift: (0, 0), k1: 0, k2: 0))
        XCTAssertEqual(fit.coefficients[0], 0, accuracy: 1e-7)
        XCTAssertEqual(fit.scale, 1, accuracy: 1e-8)
    }

    func testWrongMatchesAreDropped() throws {
        var all = matches(scale: 1.01, shift: (0, 0), k1: -0.06, k2: 0)
        for index in [3, 40, 77] {
            let match = all[index]
            all[index] = LensPairMatch(idealX: match.idealX, idealY: match.idealY,
                                       capturedX: match.capturedX + 0.02, capturedY: match.capturedY - 0.015)
        }
        let fit = try LensPairDistortionFitter.fit(matches: all)
        XCTAssertEqual(fit.rejectedMatches, 3)
        XCTAssertEqual(fit.coefficients[0], -0.06, accuracy: 1e-5)
    }

    /// A room: every match is pushed sideways by its own amount (things at different distances).
    func testParallaxAlongTheAxisDoesNotDisturbTheFit() throws {
        var all = matches(scale: 1.015, shift: (0, 0.004), k1: -0.07, k2: 0)
        for index in all.indices {
            let match = all[index]
            let parallax = 0.001 + 0.004 * Double((index * 37) % 11) / 10   // 4 to 20 px on a 4000 px picture
            all[index] = LensPairMatch(idealX: match.idealX, idealY: match.idealY,
                                       capturedX: match.capturedX + parallax, capturedY: match.capturedY)
        }
        let blind = try LensPairDistortionFitter.fit(matches: all)
        let aware = try LensPairDistortionFitter.fit(matches: all, parallaxAxis: .horizontal)
        XCTAssertEqual(aware.coefficients[0], -0.07, accuracy: 1e-5)
        XCTAssertEqual(aware.scale, 1.015, accuracy: 1e-6)
        XCTAssertEqual(aware.shiftY, 0.004, accuracy: 1e-7)
        XCTAssertEqual(aware.parallaxAngleDegrees ?? -1, 0, accuracy: 1e-9)
        XCTAssertLessThan(aware.rmsResidual, 1e-8)
        XCTAssertGreaterThan(blind.rmsResidual, 1e-4)
    }

    /// A phone's lenses sit apart on a diagonal: parallax along 66 degrees, found from the matches themselves.
    func testAutomaticAxisFindsADiagonalBaseline() throws {
        var all = matches(scale: 1.004, shift: (0.001, 0.003), k1: 0.09, k2: 0)
        let direction = (cos(66 * Double.pi / 180), sin(66 * Double.pi / 180))
        for index in all.indices {
            let match = all[index]
            let parallax = 0.004 * (Double((index * 37) % 11) / 10 - 0.3)
            all[index] = LensPairMatch(idealX: match.idealX, idealY: match.idealY,
                                       capturedX: match.capturedX + parallax * direction.0,
                                       capturedY: match.capturedY + parallax * direction.1)
        }
        let fit = try LensPairDistortionFitter.fit(matches: all, parallaxAxis: .automatic)
        XCTAssertEqual(fit.coefficients[0], 0.09, accuracy: 0.004)
        XCTAssertEqual(fit.scale, 1.004, accuracy: 3e-4)
        let angle = try XCTUnwrap(fit.parallaxAngleDegrees)
        XCTAssertEqual((angle + 180).truncatingRemainder(dividingBy: 180), 66, accuracy: 2)
        XCTAssertLessThan(fit.rmsResidual, 2e-5)
    }

    func testTooFewMatchesIsRefused() {
        let few = Array(matches(scale: 1, shift: (0, 0), k1: -0.05, k2: 0).prefix(8))
        XCTAssertThrowsError(try LensPairDistortionFitter.fit(matches: few)) {
            XCTAssertEqual($0 as? LensPairDistortionFitError, .tooFewMatches)
        }
    }

    func testMatchesOnlyNearTheCentreAreRefused() {
        let narrow = matches(scale: 1, shift: (0, 0), k1: -0.05, k2: 0, reach: 0.04)
        XCTAssertThrowsError(try LensPairDistortionFitter.fit(matches: narrow)) {
            XCTAssertEqual($0 as? LensPairDistortionFitError, .tooNarrow)
        }
    }
}
