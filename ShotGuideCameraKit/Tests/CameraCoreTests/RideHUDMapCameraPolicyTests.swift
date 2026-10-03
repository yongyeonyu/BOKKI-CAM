import XCTest
@testable import CameraCore

final class RideHUDMapCameraPolicyTests: XCTestCase {
    func testGPSLossRemainsUnavailableUntilANewFixAndPreventsCrossGapInterpolation() throws {
        var availability = RideHUDMapCameraPolicy.LocationAvailability()
        availability.markUnavailable(at: 100.5, latestFixHostTime: 100)
        XCTAssertFalse(availability.isUnavailable(at: 100.4, latestFixHostTime: 100))
        XCTAssertTrue(availability.isUnavailable(at: 100.5, latestFixHostTime: 100))
        XCTAssertTrue(availability.isUnavailable(at: 103, latestFixHostTime: 100))
        XCTAssertFalse(availability.isUnavailable(at: 103, latestFixHostTime: 103))
        XCTAssertTrue(availability.interruptsSegment(from: 100, to: 103))
        XCTAssertFalse(availability.interruptsSegment(from: 103, to: 104))
        let restored = try JSONDecoder().decode(RideHUDMapCameraPolicy.LocationAvailability.self,
            from: JSONEncoder().encode(availability))
        XCTAssertEqual(restored, availability)
    }

    func testDuplicateGPSFailuresCannotOverrideARecoveredFix() {
        var availability = RideHUDMapCameraPolicy.LocationAvailability()
        availability.markUnavailable(at: 100, latestFixHostTime: nil)
        availability.markUnavailable(at: 101, latestFixHostTime: nil)
        availability.markUnavailable(at: .nan, latestFixHostTime: 102)
        availability.markUnavailable(at: 99, latestFixHostTime: 102)
        XCTAssertFalse(availability.isUnavailable(at: 102, latestFixHostTime: 102))
        availability.markUnavailable(at: 103, latestFixHostTime: 102)
        XCTAssertTrue(availability.isUnavailable(at: 103, latestFixHostTime: 102))
    }

    func testLiveFixAcceptanceMatchesRecordedTelemetryBounds() {
        func usable(_ accuracy: Double = 4, latitude: Double = 37.5, longitude: Double = 127,
                    timestamp: Double = 100, now: Double = 100) -> Bool {
            RideHUDMapCameraPolicy.isUsableFix(latitude: latitude, longitude: longitude,
                horizontalAccuracy: accuracy, timestampSeconds: timestamp, nowSeconds: now)
        }
        XCTAssertTrue(usable())
        XCTAssertTrue(usable(65, timestamp: 95))
        XCTAssertTrue(usable(0, latitude: 0, longitude: 0), "The equator/prime meridian is a legitimate GPS fix")
        XCTAssertFalse(usable(65.01))
        XCTAssertFalse(usable(-1))
        XCTAssertFalse(usable(.nan))
        XCTAssertFalse(usable(latitude: 91))
        XCTAssertFalse(usable(longitude: .infinity))
        XCTAssertFalse(usable(timestamp: 94.99))
        XCTAssertFalse(usable(timestamp: .nan))
        XCTAssertFalse(usable(now: .infinity))
    }

    func testStationaryBaselineIsTwoZoomLevelsCloser() {
        XCTAssertEqual(RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: 0), 16.6 + 2, accuracy: 1e-10)
        XCTAssertEqual(pow(2, RideHUDMapCameraPolicy.stationaryZoomLevel - 16.6), 4, accuracy: 1e-10)
        for speed in [0.0, 0.1, 0.34, 0.35] {
            XCTAssertEqual(RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: speed), 18.6)
        }
    }

    func testBicycleBandChangesContinuouslyAndMoreThanHighSpeedBand() {
        func zoom(_ kmh: Double) -> Double { RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: kmh / 3.6) }
        var previous = zoom(0)
        for tenth in 1...1000 {
            let value = zoom(Double(tenth) / 10)
            XCTAssertLessThanOrEqual(value, previous)
            XCTAssertLessThan(previous - value, 0.01, "No old threshold jumps")
            previous = value
        }
        XCTAssertGreaterThan(zoom(10) - zoom(50), 2)
        XCTAssertGreaterThan(zoom(10) - zoom(50), zoom(50) - zoom(100))
        for kmh in [10.0, 20, 30, 40, 50] {
            XCTAssertGreaterThan(zoom(kmh), zoom(kmh + 1), "Every bicycle speed change affects scale")
        }
        XCTAssertEqual(zoom(100), 14.7, accuracy: 1e-10)
        XCTAssertEqual(zoom(101), zoom(100))
        XCTAssertEqual(zoom(500), zoom(100))
    }

    func testInvalidSpeedAndCourseCannotMoveNorthReference() {
        for speed in [nil, -1, Double.nan, .infinity, -.infinity] as [Double?] {
            XCTAssertEqual(RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: speed), 18.6)
        }
        XCTAssertEqual(RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: .greatestFiniteMagnitude), 14.7, accuracy: 1e-10)
        XCTAssertEqual(RideHUDMapCameraPolicy.mapBearingDegrees, 0)
        for course in [nil, -1, 360, Double.nan, .infinity] as [Double?] {
            XCTAssertNil(RideHUDMapCameraPolicy.validCourse(course))
            XCTAssertEqual(RideHUDMapCameraPolicy.markerRotationDegrees(courseDegrees: course), 0)
            XCTAssertEqual(RideHUDMapCameraPolicy.headingText(courseDegrees: course), "N")
        }
        XCTAssertEqual(RideHUDMapCameraPolicy.markerRotationDegrees(courseDegrees: 90), 90)
        XCTAssertEqual(RideHUDMapCameraPolicy.markerRotationDegrees(courseDegrees: 270), 270)
        XCTAssertEqual(RideHUDMapCameraPolicy.headingText(courseDegrees: 359.9), "0°")
    }

    func testRadarTracksActualLocationInsteadOfFittingEntireRoute() throws {
        func offset(_ latitude: Double, _ longitude: Double, _ zoom: Double = 18.6) throws -> RideHUDMapCameraPolicy.Offset {
            try XCTUnwrap(RideHUDMapCameraPolicy.routeOffset(latitude: latitude, longitude: longitude,
                centerLatitude: 37.56648, centerLongitude: 126.97795, zoomLevel: zoom))
        }
        XCTAssertEqual(try offset(37.56648, 126.97795), .init(x: 0, y: 0))
        XCTAssertGreaterThan(try offset(37.56648, 126.978).x, 0)
        XCTAssertLessThan(try offset(37.5666, 126.97795).y, 0)
        let oldScale = try offset(37.56648, 126.978, 16.6)
        XCTAssertEqual(try offset(37.56648, 126.978).x / oldScale.x, 4, accuracy: 1e-8)
        let movingScale = try offset(37.56648, 126.978, RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: 50 / 3.6))
        XCTAssertLessThan(movingScale.x, oldScale.x)
    }

    func testProjectionWrapsDatelineAndBoundsPoles() throws {
        let crossing = try XCTUnwrap(RideHUDMapCameraPolicy.routeOffset(latitude: 0, longitude: -179.9999,
            centerLatitude: 0, centerLongitude: 179.9999, zoomLevel: 18.6))
        XCTAssertGreaterThan(crossing.x, 0)
        XCTAssertLessThan(crossing.x, 200)
        let pole = try XCTUnwrap(RideHUDMapCameraPolicy.routeOffset(latitude: 90, longitude: 0,
            centerLatitude: 89, centerLongitude: 0, zoomLevel: 18.6))
        XCTAssertTrue(pole.x.isFinite && pole.y.isFinite)
        XCTAssertNil(RideHUDMapCameraPolicy.routeOffset(latitude: .nan, longitude: 0,
            centerLatitude: 0, centerLongitude: 0, zoomLevel: 18.6))
    }
}
