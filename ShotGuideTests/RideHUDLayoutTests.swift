import Foundation
import XCTest
@testable import ShotGuide

final class RideHUDLayoutTests: XCTestCase {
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
        XCTAssertEqual(smallFrame.midX / small.width, largeFrame.midX / large.width, accuracy: 0.0001)
        XCTAssertEqual(smallFrame.midY / small.height, largeFrame.midY / large.height, accuracy: 0.0001)
        XCTAssertEqual(smallFrame.width / small.width, largeFrame.width / large.width, accuracy: 0.0001)
        XCTAssertEqual(smallFrame.height / small.height, largeFrame.height / large.height, accuracy: 0.0001)
    }
}
