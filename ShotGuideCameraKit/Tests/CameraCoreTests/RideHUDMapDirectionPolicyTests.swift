import XCTest
@testable import CameraCore

final class RideHUDMapDirectionPolicyTests: XCTestCase {
    func testDirectionHistoryUsesOnlyPastEventsAndCoalescesRepeatedSensorValues() throws {
        var history = RideHUDMapDirectionTimeline()
        history.append(atHostSeconds: 100, headingDegrees: 90, orientation: .northUp)
        history.append(atHostSeconds: 100.2, headingDegrees: 90, orientation: .northUp)
        history.append(atHostSeconds: 100.4, headingDegrees: 90, orientation: .courseUp)
        XCTAssertEqual(history.samples.count, 2)
        XCTAssertNil(history.latest(atHostSeconds: 99))
        XCTAssertEqual(history.latest(atHostSeconds: 100.399)?.orientation, .northUp)
        XCTAssertEqual(history.latest(atHostSeconds: 100.4)?.orientation, .courseUp)
        XCTAssertEqual(history.orientationChangeHostTimes(fallback: .northUp), [100.4])
        XCTAssertEqual(try JSONDecoder().decode(RideHUDMapDirectionTimeline.self,
            from: JSONEncoder().encode(history)), history)
    }

    func testDirectionHistoryRejectsRegressionsAndClearsInvalidHeadingWithoutLosingMode() {
        var history = RideHUDMapDirectionTimeline()
        history.append(atHostSeconds: 100, headingDegrees: 90, orientation: .courseUp)
        history.append(atHostSeconds: 99, headingDegrees: 0, orientation: .northUp)
        history.append(atHostSeconds: .nan, headingDegrees: 0, orientation: .northUp)
        history.append(atHostSeconds: 100.2, headingDegrees: .nan, orientation: .courseUp)
        XCTAssertEqual(history.samples.count, 2)
        XCTAssertEqual(history.latest(atHostSeconds: 100.2)?.orientation, .courseUp)
        XCTAssertNil(history.latest(atHostSeconds: 100.2)?.headingDegrees)
        history.append(atHostSeconds: 100.2, headingDegrees: 270, orientation: .northUp)
        XCTAssertEqual(history.samples.count, 2)
        XCTAssertEqual(history.latest(atHostSeconds: 100.2)?.headingDegrees, 270)
        XCTAssertEqual(history.latest(atHostSeconds: 100.2)?.orientation, .northUp)
    }

    func testCompassRejectsStaleFutureAndInvalidSensorSamples() {
        func heading(accuracy: Double = 2, sample: Double = 100, now: Double = 100) -> Double? {
            RideHUDMapDirectionPolicy.compassHeadingDegrees(trueHeading: 90, magneticHeading: 87,
                accuracyDegrees: accuracy, timestampSeconds: sample, nowSeconds: now)
        }
        XCTAssertEqual(heading(now: 105), 90)
        XCTAssertNil(heading(now: 105.01))
        XCTAssertNil(heading(sample: 102.01))
        XCTAssertNil(heading(accuracy: -1))
        XCTAssertNil(heading(accuracy: .nan))
        XCTAssertNil(heading(sample: .infinity))
        XCTAssertNil(heading(now: .nan))
    }

    func testCompassPrefersTrueNorthAndFallsBackToValidMagneticHeading() {
        XCTAssertEqual(RideHUDMapDirectionPolicy.compassHeadingDegrees(trueHeading: 359,
            magneticHeading: 355, accuracyDegrees: 4, timestampSeconds: 100, nowSeconds: 100), 359)
        XCTAssertEqual(RideHUDMapDirectionPolicy.compassHeadingDegrees(trueHeading: -1,
            magneticHeading: 0, accuracyDegrees: 4, timestampSeconds: 100, nowSeconds: 100), 0)
        XCTAssertNil(RideHUDMapDirectionPolicy.compassHeadingDegrees(trueHeading: .nan,
            magneticHeading: 360, accuracyDegrees: 4, timestampSeconds: 100, nowSeconds: 100))
    }

    func testNorthUpPreservesLegacyNorthReference() {
        for course in [nil, 90, 359] as [Double?] {
            XCTAssertEqual(RideHUDMapDirectionPolicy.bearingDegrees(
                orientation: .northUp,
                courseDegrees: course,
                headingDegrees: 180,
                speedMetersPerSecond: 8
            ), 0)
        }
        XCTAssertEqual(RideHUDMapDirectionPolicy.northRotationDegrees(bearingDegrees: 0), 0)
        XCTAssertEqual(RideHUDMapDirectionPolicy.markerRotationDegrees(
            courseDegrees: 90,
            headingDegrees: nil,
            speedMetersPerSecond: 8,
            bearingDegrees: 0
        ), 90)
    }

    func testCourseUpChoosesCourseWhileMovingAndHeadingWhenStationary() {
        func bearing(_ speed: Double?) -> Double {
            RideHUDMapDirectionPolicy.bearingDegrees(
                orientation: .courseUp,
                courseDegrees: 90,
                headingDegrees: 270,
                speedMetersPerSecond: speed
            )
        }

        XCTAssertEqual(bearing(0), 270)
        XCTAssertEqual(bearing(0.34), 270)
        XCTAssertEqual(bearing(0.35), 270, "The existing 0.35 m/s stationary boundary is inclusive")
        XCTAssertEqual(bearing(0.350_001), 90)
        XCTAssertEqual(bearing(nil), 270)
        XCTAssertEqual(bearing(-1), 270)
        XCTAssertEqual(bearing(.nan), 270)
        XCTAssertEqual(bearing(.infinity), 270)
    }

    func testMissingAndInvalidSensorsFallBackToCourseThenNorth() {
        for invalidCourse in [nil, -1, 360, .nan, .infinity] as [Double?] {
            XCTAssertEqual(RideHUDMapDirectionPolicy.bearingDegrees(
                orientation: .courseUp,
                courseDegrees: invalidCourse,
                headingDegrees: 45,
                speedMetersPerSecond: 5
            ), 45)
            XCTAssertEqual(RideHUDMapDirectionPolicy.bearingDegrees(
                orientation: .courseUp,
                courseDegrees: invalidCourse,
                headingDegrees: invalidCourse,
                speedMetersPerSecond: 0
            ), 0)
        }

        XCTAssertEqual(RideHUDMapDirectionPolicy.bearingDegrees(
            orientation: .courseUp,
            courseDegrees: 123,
            headingDegrees: 270,
            speedMetersPerSecond: 0
        ), 270, "When stopped, a missing heading falls back to course")
    }

    func testHeadingAndCourseRequireFiniteNorthReferencedAngles() {
        for invalid in [nil, -1, 360, .nan, .infinity, -.infinity] as [Double?] {
            XCTAssertEqual(RideHUDMapDirectionPolicy.bearingDegrees(
                orientation: .courseUp,
                courseDegrees: invalid,
                headingDegrees: invalid,
                speedMetersPerSecond: 2
            ), 0)
        }
        XCTAssertEqual(RideHUDMapDirectionPolicy.bearingDegrees(
            orientation: .courseUp,
            courseDegrees: 0,
            headingDegrees: nil,
            speedMetersPerSecond: 2
        ), 0)
        XCTAssertEqual(RideHUDMapDirectionPolicy.bearingDegrees(
            orientation: .courseUp,
            courseDegrees: 359,
            headingDegrees: nil,
            speedMetersPerSecond: 2
        ), 359)
    }

    func testMarkerRotationUsesShortestSignedAngleAcrossNorth() {
        let oneDegreeClockwise = RideHUDMapDirectionPolicy.markerRotationDegrees(
            courseDegrees: 1,
            headingDegrees: nil,
            speedMetersPerSecond: 2,
            bearingDegrees: 359
        )
        let oneDegreeCounterClockwise = RideHUDMapDirectionPolicy.markerRotationDegrees(
            courseDegrees: 359,
            headingDegrees: nil,
            speedMetersPerSecond: 2,
            bearingDegrees: 1
        )
        XCTAssertEqual(oneDegreeClockwise, 2, accuracy: 1e-12)
        XCTAssertEqual(oneDegreeCounterClockwise, -2, accuracy: 1e-12)
        XCTAssertEqual(RideHUDMapDirectionPolicy.markerRotationDegrees(
            courseDegrees: 90,
            headingDegrees: 180,
            speedMetersPerSecond: 2,
            bearingDegrees: 350
        ), 100, accuracy: 1e-12)
    }

    func testNorthRotationIsNegativeBearingWithShortSignedWrap() {
        XCTAssertEqual(RideHUDMapDirectionPolicy.northRotationDegrees(bearingDegrees: 90), -90)
        XCTAssertEqual(RideHUDMapDirectionPolicy.northRotationDegrees(bearingDegrees: 270), 90)
        XCTAssertEqual(RideHUDMapDirectionPolicy.northRotationDegrees(bearingDegrees: 359), 1)
        XCTAssertEqual(RideHUDMapDirectionPolicy.northRotationDegrees(bearingDegrees: -90), 90)
        XCTAssertEqual(RideHUDMapDirectionPolicy.northRotationDegrees(bearingDegrees: .nan), 0)
        XCTAssertEqual(RideHUDMapDirectionPolicy.northRotationDegrees(bearingDegrees: .infinity), 0)
    }

    func testRotatedOffsetAlignsCardinalDirectionsAndPreservesLength() {
        let east = RideHUDMapCameraPolicy.Offset(x: 3, y: 0)
        let south = RideHUDMapCameraPolicy.Offset(x: 0, y: 4)
        let eastAtEastBearing = RideHUDMapDirectionPolicy.rotatedOffset(east, bearingDegrees: 90)
        XCTAssertEqual(eastAtEastBearing.x, 0, accuracy: 1e-12)
        XCTAssertEqual(eastAtEastBearing.y, -3, accuracy: 1e-12)

        let cardinals: [(RideHUDMapCameraPolicy.Offset, Double, Double, Double)] = [
            (.init(x: 1, y: 0), 0, 1, 0),
            (.init(x: 1, y: 0), 90, 0, -1),
            (.init(x: 1, y: 0), 180, -1, 0),
            (.init(x: 1, y: 0), 270, 0, 1)
        ]
        for (offset, bearing, expectedX, expectedY) in cardinals {
            let rotated = RideHUDMapDirectionPolicy.rotatedOffset(offset, bearingDegrees: bearing)
            XCTAssertEqual(rotated.x, expectedX, accuracy: 1e-12)
            XCTAssertEqual(rotated.y, expectedY, accuracy: 1e-12)
            XCTAssertEqual(hypot(rotated.x, rotated.y), hypot(offset.x, offset.y), accuracy: 1e-12)
        }

        let rotatedSouth = RideHUDMapDirectionPolicy.rotatedOffset(south, bearingDegrees: 90)
        XCTAssertEqual(rotatedSouth.x, 4, accuracy: 1e-12)
        XCTAssertEqual(rotatedSouth.y, 0, accuracy: 1e-12)
        XCTAssertEqual(hypot(rotatedSouth.x, rotatedSouth.y), 4, accuracy: 1e-12)
    }

    func testOrientationEncodesAndEnumeratesStableValues() throws {
        XCTAssertEqual(RideHUDMapOrientation.allCases, [.northUp, .courseUp])
        XCTAssertEqual(try JSONDecoder().decode(RideHUDMapOrientation.self,
            from: JSONEncoder().encode(RideHUDMapOrientation.courseUp)), .courseUp)
        XCTAssertEqual(RideHUDMapOrientation(rawValue: "northUp"), .northUp)
    }
}
