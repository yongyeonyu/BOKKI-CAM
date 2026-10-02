import Foundation
import UIKit
import XCTest
@testable import ShotGuide

final class RideHUDLayoutTests: XCTestCase {
    func testHKDEL1002ARetiredWidgetDoesNotResetSavedMapAndMetrics() throws {
        let suiteName = "RideHUDLayoutTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let legacy = Data(#"{"widgets":["heartRate",{"normalizedX":0.8,"normalizedY":0.5,"scale":1},"map",{"normalizedX":0.73,"normalizedY":0.28,"scale":0.8},"altitude",{"normalizedX":0.37,"normalizedY":0.62,"scale":1.25}]}"#.utf8)
        defaults.set(legacy, forKey: RideHUDLayoutSnapshot.persistenceKey)

        let restored = RideHUDLayoutSnapshot.load(defaults: defaults)
        XCTAssertEqual(restored.layout(for: .map), .init(normalizedX: 0.73, normalizedY: 0.28, scale: 0.8))
        XCTAssertEqual(restored.layout(for: .altitude), .init(normalizedX: 0.37, normalizedY: 0.62, scale: 1.25))
        let exported = restored.exportLayout(style: .dashboard, opacity: 1)
        XCTAssertEqual(exported.widgets.count, 7)
        XCTAssertFalse(exported.widgets.contains { $0.id == "heartRate" })
        restored.save(defaults: defaults)
        XCTAssertEqual(RideHUDLayoutSnapshot.load(defaults: defaults), restored)
        XCTAssertEqual(defaults.data(forKey: RideHUDLayoutSnapshot.persistenceKey).map {
            String(decoding: $0, as: UTF8.self).contains("heartRate")
        }, false)
    }

    func testMAPHUD1001MapCannotCoverDistanceTextInSavedHUD() throws {
        let size = CGSize(width: 390, height: 844)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let map = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8), format: format).image {
            UIColor.black.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let layout = RideHUDLayoutSnapshot.dashboardDefault.exportLayout(style: .dashboard, opacity: 1)
        let state = RideTelemetryState(
            timestamp: Date(), latitude: 0, longitude: 0, speedMetersPerSecond: 3,
            altitudeMeters: 21, horizontalAccuracy: 1, courseDegrees: 0,
            distanceMeters: 1620, gradePercent: 3, elapsedSeconds: 10
        )
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image {
            RideHUDDashboardRenderer.draw(
                in: $0.cgContext, canvasSize: size, state: state,
                measurementSystem: .metric, layout: layout, mapImage: map.cgImage
            )
        }
        let image = try XCTUnwrap(rendered.cgImage)
        XCTAssertEqual(image.bitsPerPixel, 32)
        let data = try XCTUnwrap(image.dataProvider?.data)
        let pixels = try XCTUnwrap(CFDataGetBytePtr(data))
        let frame = RideHUDDashboardLayoutMetrics.frame(for: .distance, layout: layout, in: size)
            .intersection(CGRect(origin: .zero, size: size))
        var visibleTextPixels = 0
        for y in Int(frame.minY)..<Int(frame.maxY) {
            for x in Int(frame.minX)..<Int(frame.maxX) {
                let offset = y * image.bytesPerRow + x * 4
                if pixels[offset] > 200, pixels[offset + 1] > 200, pixels[offset + 2] > 200 {
                    visibleTextPixels += 1
                }
            }
        }
        print("MAPHUD1001 visible distance text pixels: \(visibleTextPixels)")
        XCTAssertGreaterThan(visibleTextPixels, 30, "Opaque map covered the distance label/value")
    }

    func testNormalizedWidgetPositionsAndScaleAreClamped() {
        let layout = RideHUDWidgetLayout(normalizedX: -1, normalizedY: 2, scale: 9)

        XCTAssertEqual(layout.normalizedX, 0)
        XCTAssertEqual(layout.normalizedY, 1)
        XCTAssertEqual(layout.scale, 1.6)
    }

    func testEachWidgetRoundTripsThroughPersistenceAndExport() throws {
        let suiteName = "RideHUDLayoutTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var snapshot = RideHUDLayoutSnapshot.dashboardDefault
        snapshot.set(
            RideHUDWidgetLayout(normalizedX: 0.37, normalizedY: 0.62, scale: 1.25),
            for: .altitude
        )
        snapshot.set(
            RideHUDWidgetLayout(normalizedX: 0.73, normalizedY: 0.28, scale: 0.8),
            for: .map
        )
        snapshot.save(defaults: defaults)

        let restored = RideHUDLayoutSnapshot.load(defaults: defaults)
        XCTAssertEqual(restored, snapshot)

        let exported = restored.exportLayout(style: .dashboard, opacity: 1.4)
        XCTAssertEqual(exported.style, .dashboard)
        XCTAssertEqual(exported.opacity, 1)
        XCTAssertEqual(exported.widgets.count, RideHUDWidgetID.allCases.count)
        let altitude = try XCTUnwrap(exported.widgets.first { $0.id == RideHUDWidgetID.altitude.rawValue })
        XCTAssertEqual(altitude.normalizedX, 0.37)
        XCTAssertEqual(altitude.normalizedY, 0.62)
        XCTAssertEqual(altitude.scale, 1.25)
    }

    func testLegacyMapKeysOnlyRestoreMapWidget() throws {
        let suiteName = "RideHUDLayoutTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(0.81, forKey: "camera.rideHUD.map.normalizedX")
        defaults.set(0.24, forKey: "camera.rideHUD.map.normalizedY")
        defaults.set(1.35, forKey: "camera.rideHUD.map.scale")

        let restored = RideHUDLayoutSnapshot.load(defaults: defaults)

        XCTAssertEqual(restored.layout(for: .map).normalizedX, 0.81)
        XCTAssertEqual(restored.layout(for: .map).normalizedY, 0.24)
        XCTAssertEqual(restored.layout(for: .map).scale, 1.35)
        XCTAssertEqual(
            restored.layout(for: .altitude),
            RideHUDLayoutSnapshot.dashboardDefault.layout(for: .altitude)
        )
    }

    func testMapAndFontMetricsStayProportionalAcrossCanvasSizes() {
        let small = CGSize(width: 390, height: 844)
        let large = CGSize(width: 1920, height: 1080)

        let smallMap = RideHUDDashboardLayoutMetrics.baseSize(for: .map, in: small)
        let largeMap = RideHUDDashboardLayoutMetrics.baseSize(for: .map, in: large)
        XCTAssertEqual(smallMap.width / small.width, largeMap.width / large.width, accuracy: 0.0001)
        XCTAssertEqual(smallMap.height / small.height, largeMap.height / large.height, accuracy: 0.0001)

        let smallValueFont = RideHUDDashboardLayoutMetrics.fontSize(for: .value, in: small)
        let largeValueFont = RideHUDDashboardLayoutMetrics.fontSize(for: .value, in: large)
        XCTAssertEqual(smallValueFont / small.width, largeValueFont / large.width, accuracy: 0.0001)

        let exported = RideHUDLayoutSnapshot.dashboardDefault.exportLayout(style: .dashboard, opacity: 1)
        let smallFrame = RideHUDDashboardLayoutMetrics.frame(for: .map, layout: exported, in: small)
        let largeFrame = RideHUDDashboardLayoutMetrics.frame(for: .map, layout: exported, in: large)
        // MAPHUD1001: default map fills both portrait and landscape canvases.
        XCTAssertEqual(smallFrame.minX, 0, accuracy: 0.0001)
        XCTAssertEqual(smallFrame.maxX, small.width, accuracy: 0.0001)
        XCTAssertEqual(largeFrame.minX, 0, accuracy: 0.0001)
        XCTAssertEqual(largeFrame.maxX, large.width, accuracy: 0.0001)
        XCTAssertEqual(smallFrame.midX / small.width, largeFrame.midX / large.width, accuracy: 0.0001)
        XCTAssertEqual(smallFrame.midY / small.height, largeFrame.midY / large.height, accuracy: 0.0001)
        XCTAssertEqual(smallFrame.width / small.width, largeFrame.width / large.width, accuracy: 0.0001)
        XCTAssertEqual(smallFrame.height / small.height, largeFrame.height / large.height, accuracy: 0.0001)
    }
}
