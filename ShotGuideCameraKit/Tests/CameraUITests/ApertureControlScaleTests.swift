import CameraUI
import XCTest

final class ApertureControlScaleTests: XCTestCase {
    func testReportedEndpointsRemainReachableWithoutDecimalQuantization() {
        let scale = ApertureControlScale(range: 1.485...3.774)
        XCTAssertEqual(scale.rounded(1.485), 1.485)
        XCTAssertEqual(scale.rounded(3.774), 3.774)
        XCTAssertEqual(scale.rounded(-10), 1.485)
        XCTAssertEqual(scale.rounded(50), 3.774)
        XCTAssertEqual(scale.stepped(3.77, by: 1), 3.774)
        XCTAssertFalse(scale.canStep(3.774, by: 1))
    }

    func testFineEditsRetainHundredthsAndStopAtBothHardwareEndpoints() {
        let scale = ApertureControlScale(range: Double(Float(1.48))...4)
        XCTAssertEqual(scale.stepped(2.2, by: 1), 2.21, accuracy: 0.000001)
        XCTAssertEqual(scale.stepped(2.2, by: -1), 2.19, accuracy: 0.000001)
        XCTAssertEqual(ApertureControlScale.title(scale.stepped(2.2, by: 1)), "f/2.21")
        XCTAssertEqual(scale.stepped(scale.range.lowerBound, by: -1), scale.range.lowerBound)
        XCTAssertEqual(scale.stepped(4, by: 1), 4)
        XCTAssertFalse(scale.canStep(scale.range.lowerBound, by: -1))
        XCTAssertFalse(scale.canStep(4, by: 1))
        XCTAssertTrue(scale.canStep(4, by: -1))
        XCTAssertEqual(scale.rounded(2.214), 2.21, accuracy: 0.000001)
        XCTAssertEqual(scale.rounded(2.216), 2.22, accuracy: 0.000001)
    }

    func testIrisClosesMonotonicallyAcrossHardwareAndDepthOfFieldRanges() {
        for range in [1.48...4, 1.4...16] {
            let scale = ApertureControlScale(range: range)
            XCTAssertEqual(scale.openingFraction(range.lowerBound), 0.78, accuracy: 0.000001)
            XCTAssertEqual(scale.openingFraction(range.upperBound), 0.16, accuracy: 0.000001)
            var previous = 1.0
            for value in stride(from: range.lowerBound, through: range.upperBound, by: 0.01) {
                let opening = scale.openingFraction(value)
                XCTAssertTrue(opening.isFinite)
                XCTAssertLessThan(opening, previous)
                previous = opening
            }
        }
    }

    func testInvalidAndFixedRangesCannotProduceAnInvalidIrisOrOutOfRangeEdits() {
        let invalid = ApertureControlScale(range: -1 ... .infinity)
        XCTAssertEqual(invalid.range, 1.4...16)
        for value in [Double.nan, .infinity, -.infinity, -100, 100] {
            XCTAssertTrue(invalid.openingFraction(value).isFinite)
            XCTAssertTrue(invalid.range.contains(invalid.rounded(value)))
        }
        let fixed = ApertureControlScale(range: 2.2...2.2)
        XCTAssertEqual(fixed.openingFraction(2.2), 0.47)
        XCTAssertFalse(fixed.canStep(2.2, by: -1))
        XCTAssertFalse(fixed.canStep(2.2, by: 1))
        XCTAssertEqual(fixed.stepped(2.2, by: 1), 2.2)
    }
}
