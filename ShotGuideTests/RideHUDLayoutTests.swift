import CameraUI
import CoreLocation
import SwiftUI
import enum CameraCore.RideHUDMapCameraPolicy
import enum CameraCore.RideHUDMapOrientation
import enum CameraCore.RideHUDMapDirectionPolicy
import MapLibre
import Foundation
import UIKit
import XCTest
@testable import ShotGuide

final class RideHUDLayoutTests: XCTestCase {
    func testMAPDIR1005DirectionTicksNeverExtendGPSValidityOrRouteHistory() throws {
        let fix = RideTelemetryState(timestamp: Date(), latitude: 37.5, longitude: 127,
            speedMetersPerSecond: 5, altitudeMeters: 20, horizontalAccuracy: 4, courseDegrees: 90,
            distanceMeters: 100, gradePercent: 0, elapsedSeconds: 1)
        var timeline = RideTelemetryTimeline()
        timeline.append(.init(hostTimeSeconds: 100, state: fix))
        timeline.appendMapDirection(atHostSeconds: 100.4, headingDegrees: 270, orientation: .courseUp)
        timeline.appendMapDirection(atHostSeconds: 109.9, headingDegrees: 250, orientation: .courseUp)
        XCTAssertEqual(timeline.samples.count, 1, "Heading events are not geographic fixes")
        XCTAssertEqual(timeline.state(atMediaSeconds: 0.39, commonStartSeconds: 100)?.mapOrientation, nil)
        XCTAssertEqual(timeline.state(atMediaSeconds: 0.4, commonStartSeconds: 100)?.mapOrientation, .courseUp)
        XCTAssertEqual(timeline.state(atMediaSeconds: 0.4, commonStartSeconds: 100)?.distanceMeters, 100)
        XCTAssertNil(timeline.state(atMediaSeconds: 10.01, commonStartSeconds: 100),
            "A recent compass event must not resurrect an expired GPS fix")
        let restored = try JSONDecoder().decode(RideTelemetryTimeline.self, from: JSONEncoder().encode(timeline))
        XCTAssertEqual(restored, timeline)
        XCTAssertEqual(restored.state(atMediaSeconds: 0.4, commonStartSeconds: 100)?.headingDegrees, 270)
    }

    @MainActor
    func testMAPDIR1005AuthorizedPhysicalCompassPublishesFreshHeading() async throws {
        let service = CameraLocationService()
        try XCTSkipUnless(CLLocationManager.headingAvailable(), "Physical compass is unavailable")
        try XCTSkipUnless(service.authorizationStatus == .authorizedWhenInUse || service.authorizationStatus == .authorizedAlways,
            "Existing location permission is required; this test does not request new permission")
        service.updateMapOrientation(.courseUp)
        var notifications = 0
        service.mapDirectionDidChange = { if service.currentHeadingDegrees() != nil { notifications += 1 } }
        service.update(enabled: false, active: true, rideHUD: true)
        defer { service.update(enabled: false, active: false, rideHUD: false) }
        var actual: Double?
        for _ in 0..<60 {
            try await Task.sleep(nanoseconds: 100_000_000)
            actual = service.currentHeadingDegrees()
            if actual != nil { break }
        }
        let heading = try XCTUnwrap(actual, "No valid physical compass sample arrived in six seconds")
        XCTAssertTrue((0..<360).contains(heading))
        XCTAssertGreaterThan(notifications, 0)
        print("MAPDIR1005 physical_heading=\(heading) callbacks=\(notifications)")
        service.updateMapOrientation(.northUp)
        XCTAssertNil(service.currentHeadingDegrees())
    }

    func testMAPDIR1005LegacyLayoutsAndJournalsPreserveNorthAndWidgetPositions() throws {
        var layout = RideHUDLayoutSnapshot.dashboardDefault
        layout.set(.init(normalizedX: 0.31, normalizedY: 0.42, scale: 0.7), for: .map)
        func withoutMode<T: Encodable>(_ value: T) throws -> Data {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
            object.removeValue(forKey: "mapOrientation")
            return try JSONSerialization.data(withJSONObject: object)
        }
        let restored = try JSONDecoder().decode(RideHUDLayoutSnapshot.self, from: withoutMode(layout))
        XCTAssertEqual(restored.mapOrientation, .northUp)
        XCTAssertEqual(restored.widgets, layout.widgets)
        let exported = layout.exportLayout(style: .dashboard, opacity: 0.65)
        let oldJournal = try JSONDecoder().decode(RideHUDExportLayout.self, from: withoutMode(exported))
        XCTAssertEqual(oldJournal.mapOrientation, .northUp)
        XCTAssertEqual(oldJournal.widgets, exported.widgets)
        XCTAssertEqual(oldJournal.opacity, 0.65)
    }

    func testMAPDIR1005DirectionPreferenceRoundTripsWithoutMovingWidgets() throws {
        let suite = "MAPDIR1005-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var layout = RideHUDLayoutSnapshot.dashboardDefault
        layout.mapOrientation = .courseUp
        layout.save(defaults: defaults)
        let restored = RideHUDLayoutSnapshot.load(defaults: defaults)
        XCTAssertEqual(restored, layout)
        XCTAssertEqual(restored.widgets, RideHUDLayoutSnapshot.dashboardDefault.widgets)
        XCTAssertEqual(restored.exportLayout(style: .dashboard, opacity: 0.65).mapOrientation, .courseUp)
    }

    func testMAPDIR1005RecordedModeChangesAtTapTimestampAndOldTelemetryDecodes() throws {
        let first = RideTelemetryState(timestamp: Date(), latitude: 37.5, longitude: 127,
            speedMetersPerSecond: 4, altitudeMeters: 20, horizontalAccuracy: 4, courseDegrees: 90,
            distanceMeters: 100, gradePercent: 0, elapsedSeconds: 1)
        let old = try JSONDecoder().decode(RideTelemetryState.self, from: JSONEncoder().encode(first))
        XCTAssertNil(old.mapOrientation)
        XCTAssertNil(old.headingDegrees)
        var north = first
        north.mapOrientation = .northUp
        north.headingDegrees = 270
        var following = north
        following.mapOrientation = .courseUp
        var timeline = RideTelemetryTimeline()
        timeline.append(.init(hostTimeSeconds: 100, state: north))
        timeline.append(.init(hostTimeSeconds: 100.8, state: following))
        XCTAssertEqual(timeline.state(atMediaSeconds: 0.79, commonStartSeconds: 100)?.mapOrientation, .northUp)
        XCTAssertEqual(timeline.state(atMediaSeconds: 0.8, commonStartSeconds: 100)?.mapOrientation, .courseUp)
        XCTAssertEqual(timeline.state(atMediaSeconds: 0.79, commonStartSeconds: 100)?.distanceMeters, 100)
    }

    @MainActor
    func testMAPDIR1005DirectionUpdatesPreserveTelemetryAndNeverReviveStaleGPS() throws {
        let now = Date()
        let service = CameraLocationService()
        service.updateMapOrientation(.courseUp)
        let fix = RideLocationSnapshot(latitude: 37.5, longitude: 127, speedMetersPerSecond: 8,
            altitude: 21, horizontalAccuracy: 4, verticalAccuracy: 4, courseDegrees: 90,
            isFullAccuracy: true, timestamp: now)
        let telemetry = RideTelemetryState(timestamp: now, latitude: 37.5, longitude: 127,
            speedMetersPerSecond: 5, altitudeMeters: 21, horizontalAccuracy: 4, courseDegrees: 90,
            distanceMeters: 321, gradePercent: 4, elapsedSeconds: 27, accelerationG: 0.09)
        let updated = try XCTUnwrap(service.applyingMapDirection(to: fix, telemetry: telemetry, now: now))
        XCTAssertEqual(updated.telemetry?.mapOrientation, .courseUp)
        XCTAssertEqual(updated.telemetry?.speedMetersPerSecond, 5)
        XCTAssertEqual(updated.telemetry?.distanceMeters, 321)
        XCTAssertEqual(updated.telemetry?.gradePercent, 4)
        XCTAssertEqual(updated.telemetry?.elapsedSeconds, 27)
        XCTAssertEqual(updated.telemetry?.accelerationG, 0.09)
        XCTAssertEqual(updated.location.timestamp, now)
        XCTAssertNil(service.applyingMapDirection(to: fix, telemetry: telemetry, now: now.addingTimeInterval(6)))
        XCTAssertNil(service.applyingMapDirection(to: nil, telemetry: telemetry, now: now))
    }

    @MainActor
    func testMAPDIR1005LiveDirectionSwitchPreservesMapCoverageAndUsesStationaryHeading() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 280)
        var fix = RideLocationSnapshot(latitude: 37.56648, longitude: 126.97795,
            speedMetersPerSecond: 5, altitude: 21, horizontalAccuracy: 4, verticalAccuracy: 4,
            courseDegrees: 90, isFullAccuracy: true, timestamp: Date(), headingDegrees: 270)
        func surface(_ mode: RideHUDMapOrientation) -> RacingHUDMapSurface {
            RacingHUDMapSurface(location: fix, track: [], forceRadar: false,
                layoutAccessibilityValue: nil, orientation: mode)
        }
        let host = UIHostingController(rootView: surface(.northUp))
        window.rootViewController = host; window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        func findMap(_ view: UIView) -> MLNMapView? {
            if let map = view as? MLNMapView { return map }
            return view.subviews.lazy.compactMap { findMap($0) }.first
        }
        var originalMap: MLNMapView?
        for (mode, stationary, expected) in [(RideHUDMapOrientation.northUp, false, 0.0),
                                            (.courseUp, false, 90), (.northUp, false, 0),
                                            (.courseUp, true, 270)] {
            if stationary {
                fix = RideLocationSnapshot(latitude: fix.latitude, longitude: fix.longitude,
                    speedMetersPerSecond: 0, altitude: 21, horizontalAccuracy: 4, verticalAccuracy: 4,
                    courseDegrees: 90, isFullAccuracy: true, timestamp: fix.timestamp, headingDegrees: 270)
            }
            host.rootView = surface(mode)
            var current: MLNMapView?
            for _ in 0..<60 {
                try await Task.sleep(nanoseconds: 100_000_000)
                current = findMap(host.view)
                if let map = current, map.bounds.width > 0, map.style != nil,
                   abs(map.direction - expected) < 0.001,
                   abs(map.zoomLevel - RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: fix.speedMetersPerSecond,
                        viewportSize: map.bounds.size)) < 0.001 { break }
            }
            let map = try XCTUnwrap(current)
            if let originalMap { XCTAssertTrue(originalMap === map) } else { originalMap = map }
            XCTAssertEqual(map.direction, expected, accuracy: 0.001)
            XCTAssertEqual(map.centerCoordinate.latitude, fix.latitude, accuracy: 0.000001)
            XCTAssertEqual(map.centerCoordinate.longitude, fix.longitude, accuracy: 0.000001)
            XCTAssertEqual(map.zoomLevel, RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: fix.speedMetersPerSecond,
                viewportSize: map.bounds.size), accuracy: 0.001)
            let east = CLLocationCoordinate2D(latitude: fix.latitude, longitude: fix.longitude + 0.0001)
            let pixel = map.convert(east, toPointTo: map)
            let offset = try XCTUnwrap(RideHUDMapCameraPolicy.routeOffset(latitude: east.latitude,
                longitude: east.longitude, centerLatitude: fix.latitude, centerLongitude: fix.longitude,
                zoomLevel: RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: fix.speedMetersPerSecond,
                    viewportSize: map.bounds.size), viewportSize: map.bounds.size))
            let rotated = RideHUDMapDirectionPolicy.rotatedOffset(offset, bearingDegrees: expected)
            XCTAssertEqual(pixel.x - map.bounds.midX, rotated.x, accuracy: 0.05)
            XCTAssertEqual(pixel.y - map.bounds.midY, rotated.y, accuracy: 0.05)
            print("MAPDIR1005 mode=\(mode.rawValue) stationary=\(stationary) direction=\(map.direction) zoom=\(map.zoomLevel)")
            let attachment = XCTAttachment(image: UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            })
            attachment.name = "MAPDIR1005-live-\(mode.rawValue)-\(Int(expected))"
            attachment.lifetime = .keepAlways; add(attachment)
        }
    }

    @MainActor
    func testMAPEXP1004LiveViewportResizeUpdatesCoverageWithoutANewFix() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let fix = RideLocationSnapshot(latitude: 37.56648, longitude: 126.97795,
            speedMetersPerSecond: 0, altitude: 21, horizontalAccuracy: 4, verticalAccuracy: 4,
            courseDegrees: 90, isFullAccuracy: true, timestamp: Date())
        let host = UIHostingController(rootView: RacingHUDMapSurface(location: fix, track: [],
            forceRadar: false, layoutAccessibilityValue: nil))
        host.view.backgroundColor = .black
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previousKeyWindow?.makeKeyAndVisible() }
        func findMap(_ view: UIView) -> MLNMapView? {
            if let map = view as? MLNMapView { return map }
            return view.subviews.lazy.compactMap { findMap($0) }.first
        }
        var firstMap: MLNMapView?
        var logicalZooms: [Double] = []
        for size in [CGSize(width: 390, height: 280), CGSize(width: 844, height: 70), CGSize(width: 390, height: 280)] {
            window.frame = CGRect(origin: .zero, size: size)
            host.view.frame = window.bounds
            window.layoutIfNeeded(); host.view.layoutIfNeeded()
            var currentMap: MLNMapView?
            for _ in 0..<60 {
                try await Task.sleep(nanoseconds: 100_000_000)
                currentMap = findMap(host.view)
                if let map = currentMap, map.bounds.width > 0, map.style != nil,
                   abs(map.zoomLevel - RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: 0,
                       viewportSize: map.bounds.size)) < 0.001 { break }
            }
            let map = try XCTUnwrap(currentMap)
            if let firstMap { XCTAssertTrue(firstMap === map, "Resize must preserve map and loaded tile identity") }
            else { firstMap = map }
            XCTAssertEqual(map.bounds.width, size.width, accuracy: 1)
            XCTAssertEqual(map.zoomLevel, RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: 0,
                viewportSize: map.bounds.size), accuracy: 0.001)
            XCTAssertEqual(map.direction, 0, accuracy: 0.001)
            XCTAssertEqual(map.centerCoordinate.latitude, fix.latitude, accuracy: 0.000001)
            XCTAssertEqual(map.centerCoordinate.longitude, fix.longitude, accuracy: 0.000001)
            logicalZooms.append(RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: 0, viewportSize: map.bounds.size))
        }
        XCTAssertLessThan(logicalZooms[1], logicalZooms[0] - 1)
        XCTAssertEqual(logicalZooms[2], logicalZooms[0], accuracy: 0.001)
    }
    @MainActor
    func testHUDSPD1003LiveMapFollowsPositionAtEverySpeedWithNorthFixed() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 280)
        window.backgroundColor = .black
        func location(_ kmh: Double, _ index: Int) -> RideLocationSnapshot {
            RideLocationSnapshot(latitude: 37.56648 + Double(index) * 0.00003,
                longitude: 126.97795 + Double(index) * 0.00003, speedMetersPerSecond: kmh / 3.6,
                altitude: 21, horizontalAccuracy: 4, verticalAccuracy: 4,
                courseDegrees: Double(index) * 60, isFullAccuracy: true, timestamp: Date())
        }
        func surface(_ location: RideLocationSnapshot) -> RacingHUDMapSurface {
            RacingHUDMapSurface(location: location, track: [], forceRadar: false, layoutAccessibilityValue: nil)
        }
        let host = UIHostingController(rootView: surface(location(0, 0)))
        host.view.backgroundColor = .black
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previousKeyWindow?.makeKeyAndVisible() }
        func findMap(_ view: UIView) -> MLNMapView? {
            if let map = view as? MLNMapView { return map }
            return view.subviews.lazy.compactMap { findMap($0) }.first
        }
        for (index, kmh) in [0.0, 10, 25, 50, 100, 140].enumerated() {
            let fix = location(kmh, index)
            host.rootView = surface(fix)
            var currentMap: MLNMapView?
            for _ in 0..<60 {
                try await Task.sleep(nanoseconds: 100_000_000)
                currentMap = findMap(host.view)
                if let map = currentMap, map.style != nil,
                   abs(map.zoomLevel - RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: fix.speedMetersPerSecond, viewportSize: map.bounds.size)) < 0.001,
                   abs(map.centerCoordinate.latitude - fix.latitude) < 0.000001,
                   abs(map.centerCoordinate.longitude - fix.longitude) < 0.000001 { break }
            }
            let map = try XCTUnwrap(currentMap)
            XCTAssertEqual(map.zoomLevel, RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: fix.speedMetersPerSecond, viewportSize: map.bounds.size), accuracy: 0.001)
            XCTAssertEqual(map.direction, 0, accuracy: 0.001, "GPS course must not rotate north")
            XCTAssertEqual(map.centerCoordinate.latitude, fix.latitude, accuracy: 0.000001)
            XCTAssertEqual(map.centerCoordinate.longitude, fix.longitude, accuracy: 0.000001)
            XCTAssertEqual(map.maximumZoomLevel, RideHUDMapCameraPolicy.rendererZoomLevel(logicalZoomLevel: 18.6, viewportSize: map.bounds.size), accuracy: 0.001)
            let probe = CLLocationCoordinate2D(latitude: fix.latitude + 0.00002,
                longitude: fix.longitude + 0.00002)
            let point = map.convert(probe, toPointTo: map)
            let offset = try XCTUnwrap(RideHUDMapCameraPolicy.routeOffset(latitude: probe.latitude,
                longitude: probe.longitude, centerLatitude: fix.latitude, centerLongitude: fix.longitude,
                zoomLevel: RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: fix.speedMetersPerSecond, viewportSize: map.bounds.size), viewportSize: map.bounds.size))
            XCTAssertEqual(point.x - map.bounds.midX, offset.x, accuracy: 0.05)
            XCTAssertEqual(point.y - map.bounds.midY, offset.y, accuracy: 0.05,
                "Offline radar and vector map must share the actual centered pixel scale")
            print("HUDSPD1003 live speed_kmh=\(kmh) applied_zoom=\(map.zoomLevel) north=\(map.direction) coordinate=\(map.centerCoordinate)")
            try await Task.sleep(nanoseconds: 600_000_000) // Allow tile rendering before the visual attachment.
            let attachment = XCTAttachment(image: UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            })
            attachment.name = "HUDSPD1003-live-\(Int(kmh))kmh"; attachment.lifetime = .keepAlways; add(attachment)
        }

        // More than one fix inside the throttle window must still apply the final fix.
        host.rootView = surface(location(20, 6))
        try await Task.sleep(nanoseconds: 40_000_000)
        let finalFix = location(45, 7)
        host.rootView = surface(finalFix)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let finalMap = try XCTUnwrap(findMap(host.view))
        XCTAssertEqual(finalMap.centerCoordinate.latitude, finalFix.latitude, accuracy: 0.000001)
        XCTAssertEqual(finalMap.centerCoordinate.longitude, finalFix.longitude, accuracy: 0.000001)
        XCTAssertEqual(finalMap.zoomLevel, RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: 45 / 3.6, viewportSize: finalMap.bounds.size), accuracy: 0.001)
    }

    func testHUDSPD1003LiveUsesRecordedFilteredSpeedWithoutMovingFix() throws {
        let timestamp = Date()
        let location = RideLocationSnapshot(latitude: 37.5, longitude: 127,
            speedMetersPerSecond: 12, altitude: 21, horizontalAccuracy: 4, verticalAccuracy: 4,
            courseDegrees: 90, isFullAccuracy: true, timestamp: timestamp)
        let telemetry = RideTelemetryState(timestamp: timestamp, latitude: 37.5, longitude: 127,
            speedMetersPerSecond: 5, altitudeMeters: 21, horizontalAccuracy: 4, courseDegrees: 90,
            distanceMeters: 20, gradePercent: 0, elapsedSeconds: 1)
        let filtered = try XCTUnwrap(RacingHUDMapStyle.mapLocation(location, telemetry: telemetry))
        XCTAssertEqual(filtered.speedMetersPerSecond, 5)
        XCTAssertEqual(filtered.coordinate.latitude, location.latitude)
        XCTAssertEqual(filtered.coordinate.longitude, location.longitude)
        XCTAssertEqual(filtered.courseDegrees, 90)
        XCTAssertEqual(RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: filtered.speedMetersPerSecond),
            RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: telemetry.speedMetersPerSecond))
        XCTAssertEqual(RacingHUDMapStyle.mapLocation(location, telemetry: nil), location)
        XCTAssertNil(RacingHUDMapStyle.mapLocation(nil, telemetry: telemetry))
    }

    @MainActor
    func testHUDFADE03ASavedDateFollowsBothEdges() throws {
        let size = CGSize(width: 600, height: 1000)
        let state = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0), latitude: 0, longitude: 0,
            speedMetersPerSecond: 3, altitudeMeters: 1, horizontalAccuracy: 1, courseDegrees: 0,
            distanceMeters: 10, gradePercent: 0, elapsedSeconds: 1)
        for center in [0.25, 0.5, 0.75] {
            var snapshot = RideHUDLayoutSnapshot.dashboardDefault
            var date = snapshot.layout(for: .date); date.normalizedX = center
            snapshot.set(date, for: .date)
            let layout = snapshot.exportLayout(style: .dashboard, opacity: 1)
            let frame = RideHUDDashboardLayoutMetrics.frame(for: .date, layout: layout, in: size)
            let format = UIGraphicsImageRendererFormat(); format.scale = 1
            let image = UIGraphicsImageRenderer(size: size, format: format).image {
                RideHUDDashboardRenderer.draw(in: $0.cgContext, canvasSize: size, state: state,
                    measurementSystem: .metric, layout: layout)
            }
            let cg = try XCTUnwrap(image.cgImage)
            var rgba = [UInt8](repeating: 0, count: 600 * 1000 * 4)
            let context = try XCTUnwrap(CGContext(data: &rgba, width: 600, height: 1000, bitsPerComponent: 8,
                bytesPerRow: 600 * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(cg, in: CGRect(origin: .zero, size: size))
            var xs: [Int] = []
            for y in Int(frame.minY)..<Int(frame.maxY) {
                for x in max(0, Int(frame.minX) - 2)..<min(600, Int(frame.maxX) + 2) {
                    let offset = (y * 600 + x) * 4
                    if rgba[offset] > 180 && rgba[offset + 1] > 180 && rgba[offset + 2] > 180 { xs.append(x) }
                }
            }
            XCTAssertFalse(xs.isEmpty)
            if center > 0.5 {
                XCTAssertEqual(Double(try XCTUnwrap(xs.max())), frame.maxX, accuracy: 5)
            } else {
                XCTAssertEqual(Double(try XCTUnwrap(xs.min())), frame.minX, accuracy: 5)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "HUDFADE03A-saved-date-\(center)"; attachment.lifetime = .keepAlways; add(attachment)
        }
    }

    @MainActor
    func testHUDTXT1004SavedTextKeepsContrastOnWhiteAtBothEdgesAndRespectsOpacity() throws {
        let size = CGSize(width: 600, height: 1000)
        let widgets: [RideHUDWidgetID] = [.date, .altitude, .grade, .acceleration, .distance, .pace]
        let state = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0), latitude: 0, longitude: 0,
            speedMetersPerSecond: 3, altitudeMeters: 21, horizontalAccuracy: 1, courseDegrees: 0,
            distanceMeters: 260, gradePercent: -2, elapsedSeconds: 1)
        for center in [0.25, 0.75] {
            var snapshot = RideHUDLayoutSnapshot.dashboardDefault
            for (index, widget) in widgets.enumerated() {
                snapshot.set(.init(normalizedX: center, normalizedY: 0.15 + Double(index) * 0.12), for: widget)
            }
            for opacity in [0.0, 0.45, 1.0] {
                let layout = RideHUDExportLayout(style: .dashboard, opacity: opacity,
                    widgets: snapshot.exportLayout(style: .dashboard, opacity: 1).widgets)
                let format = UIGraphicsImageRendererFormat(); format.scale = 1
                let image = UIGraphicsImageRenderer(size: size, format: format).image {
                    UIColor.white.setFill(); $0.fill(CGRect(origin: .zero, size: size))
                    RideHUDDashboardRenderer.draw(in: $0.cgContext, canvasSize: size, state: state,
                        measurementSystem: .metric, layout: layout, accelerationG: 0.08)
                }
                var rgba = [UInt8](repeating: 0, count: 600 * 1000 * 4)
                let context = try XCTUnwrap(CGContext(data: &rgba, width: 600, height: 1000,
                    bitsPerComponent: 8, bytesPerRow: 600 * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(try XCTUnwrap(image.cgImage), in: CGRect(origin: .zero, size: size))
                for widget in widgets {
                    let frame = RideHUDDashboardLayoutMetrics.frame(for: widget, layout: layout, in: size)
                    var darkNeutralPixels = 0
                    for y in max(0, Int(frame.minY))..<min(1000, Int(frame.maxY)) {
                        for x in max(0, Int(frame.minX))..<min(600, Int(frame.maxX)) {
                            let offset = (y * 600 + x) * 4
                            let channels = [rgba[offset], rgba[offset + 1], rgba[offset + 2]]
                            let darkest = channels.min()!, brightest = channels.max()!
                            // Exclude the cyan accent; white text alone is invisible on white.
                            if brightest < 250 && brightest - darkest < 10 { darkNeutralPixels += 1 }
                        }
                    }
                    if opacity == 0 {
                        XCTAssertEqual(darkNeutralPixels, 0, "Hidden HUD must not leave a shadow")
                    } else {
                        XCTAssertGreaterThan(darkNeutralPixels, 20,
                            "\(widget.rawValue) needs text contrast at x=\(center), opacity=\(opacity)")
                    }
                    print("HUDTXT1004 widget=\(widget.rawValue) x=\(center) opacity=\(opacity) contrast_pixels=\(darkNeutralPixels)")
                }
                let attachment = XCTAttachment(image: image)
                attachment.name = "HUDTXT1004-white-\(center)-\(opacity)"
                attachment.lifetime = .keepAlways; add(attachment)
            }
        }
    }

    @MainActor
    func testMAPNEO1002LiveMapRendersRoads() async throws {
        let location = RideLocationSnapshot(
            latitude: 37.56648, longitude: 126.97795, speedMetersPerSecond: 2.58,
            altitude: 21, horizontalAccuracy: 4, verticalAccuracy: 4,
            courseDegrees: 180, isFullAccuracy: true, timestamp: Date()
        )
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 260)
        let host = UIHostingController(rootView: RacingHUDMapSurface(
            location: location, track: [], forceRadar: false, layoutAccessibilityValue: nil
        ))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        func findMap(_ view: UIView) -> MLNMapView? {
            if let map = view as? MLNMapView { return map }
            return view.subviews.lazy.compactMap { findMap($0) }.first
        }
        var map: MLNMapView?
        var roadCount = 0
        for _ in 0..<150 {
            try await Task.sleep(nanoseconds: 200_000_000)
            map = findMap(host.view)
            if let map {
                roadCount = map.visibleFeatures(in: map.bounds, styleLayerIdentifiers: ["road"]).count
                if roadCount > 0 { break }
            }
        }
        let renderedMap = try XCTUnwrap(map, "Live MapLibre view missing")
        print("MAPNEO1002 center=\(renderedMap.centerCoordinate.latitude),\(renderedMap.centerCoordinate.longitude) zoom=\(renderedMap.zoomLevel) roads=\(roadCount) layers=\(renderedMap.style?.layers.map(\.identifier) ?? [])")
        XCTAssertEqual(renderedMap.centerCoordinate.latitude, location.latitude, accuracy: 0.001)
        XCTAssertEqual(renderedMap.centerCoordinate.longitude, location.longitude, accuracy: 0.001)
        XCTAssertGreaterThan(roadCount, 0, "Expected real vector roads at Seoul City Hall, not a background-only map")
        XCTAssertNotNil(renderedMap.style?.source(withIdentifier: "shotguide-route-source"))
        let attachment = XCTAttachment(image: UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        })
        attachment.name = "MAPNEO1002-native-neon-map"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testMAPNEO1002SavedAccentTracksWidgetSide() throws {
        let size = CGSize(width: 600, height: 1000)
        let state = RideTelemetryState(
            timestamp: Date(), latitude: 37.56648, longitude: 126.97795,
            speedMetersPerSecond: 3, altitudeMeters: 21, horizontalAccuracy: 4,
            courseDegrees: 0, distanceMeters: 1620, gradePercent: 3, elapsedSeconds: 10
        )
        for id in [RideHUDWidgetID.altitude, .grade, .acceleration, .distance, .pace] {
            for center in [0.25, 0.5, 0.75] {
                var snapshot = RideHUDLayoutSnapshot.dashboardDefault
                var position = snapshot.layout(for: id)
                position.normalizedX = center
                snapshot.set(position, for: id)
                let layout = snapshot.exportLayout(style: .dashboard, opacity: 1)
                let frame = RideHUDDashboardLayoutMetrics.frame(for: id, layout: layout, in: size)
                let format = UIGraphicsImageRendererFormat(); format.scale = 1
                let image = UIGraphicsImageRenderer(size: size, format: format).image {
                    RideHUDDashboardRenderer.draw(in: $0.cgContext, canvasSize: size, state: state,
                                                  measurementSystem: .metric, layout: layout, accelerationG: 0.08)
                }
                let cg = try XCTUnwrap(image.cgImage)
                var rgba = [UInt8](repeating: 0, count: 600 * 1000 * 4)
                let context = try XCTUnwrap(CGContext(data: &rgba, width: 600, height: 1000,
                    bitsPerComponent: 8, bytesPerRow: 600 * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(cg, in: CGRect(origin: .zero, size: size))
                var xs: [Int] = []
                for y in Int(frame.minY)..<Int(frame.minY + 4) {
                    for x in max(0, Int(frame.minX))..<min(600, Int(frame.maxX)) {
                        let offset = (y * 600 + x) * 4
                        if rgba[offset] < 70 && rgba[offset + 1] > 150 && rgba[offset + 2] > 150 {
                            xs.append(x)
                        }
                    }
                }
                XCTAssertFalse(xs.isEmpty, "Missing accent: \(id), x=\(center)")
                let expectedX = center > 0.5 ? frame.maxX - frame.width * 0.12 : frame.minX + frame.width * 0.12
                if !xs.isEmpty {
                    XCTAssertEqual(Double(xs.reduce(0, +)) / Double(xs.count), expectedX, accuracy: 2,
                                   "Accent must follow widget center: \(id), x=\(center)")
                }
            }
        }
    }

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

    @MainActor
    func testHUDPOS1004LiveMapReusesViewAndTogglesOnlyNonRoadLayers() async throws {
        final class Presentation: ObservableObject {
            @Published var placement = HUDMapFadeLayout.Placement.bottom
        }
        struct Surface: View {
            @ObservedObject var presentation: Presentation
            let location: RideLocationSnapshot
            var body: some View {
                RacingHUDMapSurface(location: location, track: [], forceRadar: false,
                    layoutAccessibilityValue: nil, placement: presentation.placement)
            }
        }
        let presentation = Presentation()
        let location = RideLocationSnapshot(latitude: 37.56648, longitude: 126.97795,
            speedMetersPerSecond: 2.58, altitude: 21, horizontalAccuracy: 4,
            verticalAccuracy: 4, courseDegrees: 90, isFullAccuracy: true, timestamp: Date())
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previousWindow = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        let host = UIHostingController(rootView: Surface(presentation: presentation, location: location))
        host.view.backgroundColor = .clear
        window.rootViewController = host; window.makeKeyAndVisible()
        defer { window.isHidden = true; previousWindow?.makeKeyAndVisible() }
        func findMap(_ view: UIView) -> MLNMapView? {
            if let map = view as? MLNMapView { return map }
            return view.subviews.lazy.compactMap { findMap($0) }.first
        }
        var originalMap: MLNMapView?
        for _ in 0..<60 {
            if let map = findMap(host.view), map.style != nil { originalMap = map; break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let map = try XCTUnwrap(originalMap)
        for placement in [HUDMapFadeLayout.Placement.bottom, .floating, .top, .bottom] {
            presentation.placement = placement
            try await Task.sleep(nanoseconds: 250_000_000)
            XCTAssertTrue(findMap(host.view) === map, "Dragging must preserve the MapLibre view and tiles")
            let style = try XCTUnwrap(map.style)
            for id in ["background", "water", "landuse", "building", "road-label"] {
                XCTAssertEqual(try XCTUnwrap(style.layer(withIdentifier: id)).isVisible,
                               placement.hasBackground, "Layer: " + id)
            }
            for id in ["road-casing", "road-glow", "road", "shotguide-route-line"] {
                XCTAssertTrue(try XCTUnwrap(style.layer(withIdentifier: id)).isVisible, "Road layer: " + id)
            }
            XCTAssertEqual(map.direction, 0, accuracy: 0.001)
            XCTAssertEqual(map.centerCoordinate.latitude, location.latitude, accuracy: 0.001)
            let attachment = XCTAttachment(image: UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            })
            attachment.name = "HUDPOS1004-live-" + placement.rawValue
            attachment.lifetime = .keepAlways; add(attachment)
        }
        print("HUDPOS1004 native live: bottom/floating/top/bottom; same MapLibre view; layer visibility and north fixed")
    }

    func testHUDPOS1004DefaultDockAndExportClassificationPreserveCustomPositions() throws {
        let defaultLayout = RideHUDLayoutSnapshot.dashboardDefault
        XCTAssertEqual(defaultLayout.layout(for: .map).normalizedY, 1)
        for canvas in [CGSize(width: 390, height: 844), CGSize(width: 844, height: 390)] {
            for scale in [0.55, 1.0, 1.6] {
                for (y, expected) in [(0.0, HUDMapFadeLayout.Placement.top), (0.45, .floating), (1.0, .bottom)] {
                    var snapshot = defaultLayout
                    snapshot.set(.init(normalizedX: 0.5, normalizedY: y, scale: scale), for: .map)
                    let export = snapshot.exportLayout(style: .dashboard, opacity: 1)
                    let frame = RideHUDDashboardLayoutMetrics.frame(for: .map, layout: export, in: canvas)
                    XCTAssertGreaterThanOrEqual(frame.minY, 0)
                    XCTAssertLessThanOrEqual(frame.maxY, canvas.height)
                    XCTAssertEqual(RideHUDDashboardLayoutMetrics.mapPlacement(layout: export, in: canvas), expected)
                    XCTAssertEqual(export.mapPlacement(snapshotSize: frame.size), expected)
                    let restored = try JSONDecoder().decode(RideHUDLayoutSnapshot.self,
                        from: JSONEncoder().encode(snapshot))
                    XCTAssertEqual(restored.layout(for: .map), snapshot.layout(for: .map))
                }
            }
        }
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
        XCTAssertEqual(smallValueFont / small.width, largeValueFont / (large.height * 540 / 960), accuracy: 0.0001)
        XCTAssertLessThan(largeValueFont, large.height * 0.083,
            "Landscape values must fit the widget height instead of growing with width")

        let exported = RideHUDLayoutSnapshot.dashboardDefault.exportLayout(style: .dashboard, opacity: 1)
        let smallFrame = RideHUDDashboardLayoutMetrics.frame(for: .map, layout: exported, in: small)
        let largeFrame = RideHUDDashboardLayoutMetrics.frame(for: .map, layout: exported, in: large)
        // MAPHUD1001: default map fills both portrait and landscape canvases.
        XCTAssertEqual(smallFrame.minX, 0, accuracy: 0.0001)
        XCTAssertEqual(smallFrame.maxX, small.width, accuracy: 0.0001)
        XCTAssertEqual(largeFrame.minX, 0, accuracy: 0.0001)
        XCTAssertEqual(largeFrame.maxX, large.width, accuracy: 0.0001)
        XCTAssertEqual(smallFrame.midX / small.width, largeFrame.midX / large.width, accuracy: 0.0001)
        XCTAssertEqual(RideHUDDashboardLayoutMetrics.mapPlacement(layout: exported, in: small), .bottom)
        XCTAssertEqual(RideHUDDashboardLayoutMetrics.mapPlacement(layout: exported, in: large), .bottom)
        XCTAssertEqual(smallFrame.width / small.width, largeFrame.width / large.width, accuracy: 0.0001)
        XCTAssertEqual(smallFrame.height / small.height, largeFrame.height / large.height, accuracy: 0.0001)
    }
}
