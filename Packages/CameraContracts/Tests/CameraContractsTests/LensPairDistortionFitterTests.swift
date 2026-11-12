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
