import XCTest
@testable import CameraCore

final class RideHUDMapCameraPolicyTests: XCTestCase {
    func testHUDINT1004RendererWidthCorrectionPreservesLogicalHorizontalCoverage() {
        let widths: [CGFloat] = [390, 440, 540, 880]
        let speedsKmh = stride(from: 0.0, through: 100.0, by: 10.0).map { $0 }
        XCTAssertEqual(RideHUDMapCameraPolicy.referenceViewportWidth, 390)

        for kmh in speedsKmh {
            var referenceSpan: Double?
            for width in widths {
                let size = CGSize(width: width, height: width * 0.7)
                let logicalZoom = RideHUDMapCameraPolicy.zoomLevel(
                    speedMetersPerSecond: kmh / 3.6,
                    viewportSize: size
                )
                let rendererZoom = RideHUDMapCameraPolicy.rendererZoomLevel(
                    logicalZoomLevel: logicalZoom,
                    viewportSize: size
                )
                let normalizedHorizontalSpan = Double(width) / pow(2, rendererZoom)
                if let referenceSpan {
                    XCTAssertEqual(normalizedHorizontalSpan, referenceSpan, accuracy: 1e-10,
                        "Same-aspect view widths must preserve horizontal geographic coverage at \(kmh) km/h")
                } else {
                    referenceSpan = normalizedHorizontalSpan
                }
                XCTAssertEqual(RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: kmh / 3.6,
                    viewportSize: size), logicalZoom, accuracy: 0)
            }
        }
    }

    func testHUDINT1004RendererZoomClampsLogicalInputsAndFallsBackForInvalidSizes() {
        let valid = CGSize(width: 540, height: 312)
        XCTAssertEqual(RideHUDMapCameraPolicy.rendererZoomLevel(logicalZoomLevel: 18.6,
            viewportSize: valid), 18.6 + log2(540 / 390), accuracy: 1e-12)
        XCTAssertEqual(RideHUDMapCameraPolicy.rendererZoomLevel(logicalZoomLevel: -10,
            viewportSize: CGSize(width: 390, height: 200)), 14.7, accuracy: 1e-12)
        XCTAssertEqual(RideHUDMapCameraPolicy.rendererZoomLevel(logicalZoomLevel: 100,
            viewportSize: CGSize(width: 390, height: 200)), 18.6, accuracy: 1e-12)
        XCTAssertEqual(RideHUDMapCameraPolicy.rendererZoomLevel(logicalZoomLevel: .nan,
            viewportSize: CGSize(width: 390, height: 200)), 18.6, accuracy: 1e-12)

        let invalidSizes = [
            CGSize.zero,
            CGSize(width: 390, height: 0),
            CGSize(width: -1, height: 200),
            CGSize(width: 390, height: CGFloat.infinity),
            CGSize(width: CGFloat.nan, height: 200),
            CGSize(width: CGFloat.leastNonzeroMagnitude, height: 200)
        ]
        for size in invalidSizes {
            XCTAssertEqual(RideHUDMapCameraPolicy.rendererZoomLevel(logicalZoomLevel: 17.25,
                viewportSize: size), 17.25, accuracy: 1e-12)
        }
    }

    func testMAPEXP1004ShallowViewportKeepsCoverageSpeedAndRasterIndependence() {
        let portrait = CGSize(width: 540, height: 311.04)
        let landscape = CGSize(width: 540, height: 99)
        let stopped = RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: 0, viewportSize: landscape)
        XCTAssertEqual(RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: 0, viewportSize: portrait), 18.6)
        XCTAssertLessThan(stopped, 17.1)
        XCTAssertGreaterThan(stopped, 16.8)
        let coverage = landscape.height / pow(2, stopped)
        XCTAssertEqual(coverage, (landscape.width * 0.55) / pow(2, 18.6), accuracy: 1e-10)
        var previous = stopped
        for kmh in stride(from: 1.0, through: 100.0, by: 1) {
            let zoom = RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: kmh / 3.6, viewportSize: landscape)
            XCTAssertLessThanOrEqual(zoom, previous)
            XCTAssertLessThan(previous - zoom, 0.06)
            XCTAssertEqual(zoom, RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: kmh / 3.6,
                viewportSize: CGSize(width: landscape.width * 4, height: landscape.height * 4)), accuracy: 1e-10)
            previous = zoom
        }
        XCTAssertEqual(previous, 14.7, accuracy: 1e-10)
        let bicycleChange = RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: 10 / 3.6, viewportSize: landscape)
            - RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: 50 / 3.6, viewportSize: landscape)
        XCTAssertGreaterThan(bicycleChange, 1)
        for size in [CGSize.zero, CGSize(width: CGFloat.infinity, height: 10), CGSize(width: 10, height: CGFloat.nan)] {
            XCTAssertEqual(RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: 0, viewportSize: size), 18.6)
        }
    }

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

        let widths: [CGFloat] = [390, 440, 540, 880]
        var normalizedOffset: Double?
        for width in widths {
            let viewport = CGSize(width: width, height: width * 0.7)
            let projected = try XCTUnwrap(RideHUDMapCameraPolicy.routeOffset(
                latitude: 37.56648, longitude: 126.978,
                centerLatitude: 37.56648, centerLongitude: 126.97795,
                zoomLevel: 18.6, viewportSize: viewport
            ))
            let offsetPerPoint = projected.x / Double(width)
            if let normalizedOffset {
                XCTAssertEqual(offsetPerPoint, normalizedOffset, accuracy: 1e-10,
                    "Radar offset must use the same width-corrected renderer scale")
            } else {
                normalizedOffset = offsetPerPoint
            }
        }
        let legacyOffset = try XCTUnwrap(RideHUDMapCameraPolicy.routeOffset(
            latitude: 37.56648, longitude: 126.978,
            centerLatitude: 37.56648, centerLongitude: 126.97795, zoomLevel: 18.6
        ))
        let invalidViewportOffset = try XCTUnwrap(RideHUDMapCameraPolicy.routeOffset(
            latitude: 37.56648, longitude: 126.978,
            centerLatitude: 37.56648, centerLongitude: 126.97795,
            zoomLevel: 18.6, viewportSize: .zero
        ))
        XCTAssertEqual(invalidViewportOffset, legacyOffset,
            "Invalid optional viewport retains the legacy route scale")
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
