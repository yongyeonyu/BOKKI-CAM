import Foundation
import CryptoKit
import CameraCore
import CameraUI
import UIKit
import SwiftUI
import XCTest
@testable import ShotGuide

final class RideHUDMapSnapshotProviderTests: XCTestCase {
    func testMAPBGO1009OffCacheIsSeparateAndLegacyOnCacheStillLoads() throws {
        // Exact version 11 input schema before background selection existed.
        struct LegacyInput: Encodable {
            let timeline = RideTelemetryTimeline()
            let commonStartSeconds = 10.0, duration = 0.0, width = 8.0, height = 8.0
            let manifestVersion = 11
            let mapStyleSignature: String
            let placement = HUDMapFadeLayout.Placement.bottom
            let orientation = RideHUDMapOrientation.northUp
        }
        let style = try XCTUnwrap(RacingHUDMapStyle.data())
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let legacyBytes = try encoder.encode(LegacyInput(mapStyleSignature:
            SHA256.hash(data: style).map { String(format: "%02x", $0) }.joined()))
        let legacySignature = SHA256.hash(data: legacyBytes).map { String(format: "%02x", $0) }.joined()
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let size = CGSize(width: 8, height: 8), timeline = RideTelemetryTimeline()
        let on = try RideHUDMapSnapshotProvider.cacheInputSignature(timeline: timeline,
            commonStartSeconds: 10, duration: 0, size: size)
        let off = try RideHUDMapSnapshotProvider.cacheInputSignature(timeline: timeline,
            commonStartSeconds: 10, duration: 0, size: size, backgroundEnabled: false)
        XCTAssertEqual(on, legacySignature, "Default On must reuse pre-existing cache signatures")
        XCTAssertNotEqual(on, off)
        try writeManifest(in: directory, signature: legacySignature, commonStartSeconds: 10, duration: 0,
                          size: size, samples: [["mediaSeconds": 0.0, "fileName": NSNull()]])
        XCTAssertNotNil(try RideHUDMapSnapshotProvider.loadValidated(cacheDirectory: directory,
            timeline: timeline, commonStartSeconds: 10, duration: 0, size: size))
        XCTAssertNil(try RideHUDMapSnapshotProvider.loadValidated(cacheDirectory: directory,
            timeline: timeline, commonStartSeconds: 10, duration: 0, size: size, backgroundEnabled: false))
    }

    @MainActor
    func testMAPBGO1009OffRemovesPreviewSavedDimmingAndOpaqueDockStrip() throws {
        let size = CGSize(width: 320, height: 200), renderSize = HUDMapFadeLayout.renderSize(for: size)
        let card = HUDMapFadeLayout.cardFrame(in: size)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        let source = try XCTUnwrap(UIGraphicsImageRenderer(size: HUDMapFadeLayout.featureRenderSize(for: size),
            format: format).image { _ in }.cgImage)
        let state = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0), latitude: 37.56648,
            longitude: 126.97795, speedMetersPerSecond: 0, altitudeMeters: 21, horizontalAccuracy: 4,
            courseDegrees: 0, distanceMeters: 0, gradePercent: 0, elapsedSeconds: 0)
        let location = RideLocationSnapshot(latitude: state.latitude, longitude: state.longitude,
            speedMetersPerSecond: 0, altitude: 21, horizontalAccuracy: 4, verticalAccuracy: 4,
            courseDegrees: 0, isFullAccuracy: true, timestamp: state.timestamp)
        func pixels(_ image: CGImage) throws -> [UInt8] {
            var rgba = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let context = try XCTUnwrap(CGContext(data: &rgba, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return rgba
        }
        for placement in [HUDMapFadeLayout.Placement.bottom, .top, .floating] {
            let saved = try RideHUDMapSnapshotProvider.decorate(source, state: state, size: size,
                placement: placement, backgroundEnabled: false)
            let renderer = ImageRenderer(content: RacingHUDMapSurface(location: location, track: [],
                forceRadar: true, layoutAccessibilityValue: nil, placement: placement, backgroundEnabled: false)
                .frame(width: size.width, height: size.height)
                .frame(width: renderSize.width, height: renderSize.height))
            renderer.scale = 1
            let preview = try XCTUnwrap(renderer.cgImage)
            for (kind, image) in [("saved", saved), ("preview", preview)] {
                let bytes = try pixels(image)
                // Core and wide surrounds are clear; avoid the marker, roads and footer.
                for point in [CGPoint(x: card.minX + 40, y: card.midY),
                              CGPoint(x: card.minX - 80, y: card.midY),
                              CGPoint(x: card.maxX + 80, y: card.midY),
                              CGPoint(x: card.minX + 40, y: card.minY - 150),
                              CGPoint(x: card.minX + 40, y: card.maxY + 150)] {
                    XCTAssertEqual(bytes[(Int(point.y) * image.width + Int(point.x)) * 4 + 3], 0,
                        "\(placement) \(kind): background must be transparent")
                }
                XCTAssertGreaterThan(stride(from: 3, to: bytes.count, by: 4).filter { bytes[$0] > 200 }.count, 50,
                    "Position arrow and attribution must remain visible")
                let attachment = XCTAttachment(image: UIImage(cgImage: image))
                attachment.name = "MAPBGO1009-" + placement.rawValue + "-off-" + kind
                attachment.lifetime = .keepAlways; add(attachment)
            }
            guard placement.hasBackground else { continue }
            let canvas = CGSize(width: 390, height: 844)
            var layout = RideHUDLayoutSnapshot.dashboardDefault
            layout.mapBackgroundEnabled = false
            layout.set(.init(normalizedX: 0.5, normalizedY: placement == .top ? 0 : 1), for: .map)
            let composed = try XCTUnwrap(UIGraphicsImageRenderer(size: canvas, format: format).image {
                RideHUDDashboardRenderer.draw(in: $0.cgContext, canvasSize: canvas, state: state,
                    measurementSystem: .metric, layout: layout.exportLayout(style: .dashboard, opacity: 1), mapImage: saved)
            }.cgImage)
            let bytes = try pixels(composed), row = placement == .top ? 0 : composed.height - 1
            for x in 140...160 {
                XCTAssertEqual(bytes[(row * composed.width + x) * 4 + 3], 0,
                    "Off cannot leave the opaque export dock strip")
            }
        }
    }

    @MainActor
    func testMAPBGO1009RealOffSnapshotKeepsRoadsAndValidatesOnlyOffCache() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let state = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0), latitude: 37.56648,
            longitude: 126.97795, speedMetersPerSecond: 0, altitudeMeters: 21, horizontalAccuracy: 4,
            courseDegrees: 90, distanceMeters: 0, gradePercent: 0, elapsedSeconds: 0)
        var timeline = RideTelemetryTimeline(); timeline.append(.init(hostTimeSeconds: 10, state: state))
        let size = CGSize(width: 320, height: 200)
        let snapshots = try await RideHUDMapSnapshotProvider.build(timeline: timeline,
            commonStartSeconds: 10, duration: 0, size: size, cacheDirectory: directory, backgroundEnabled: false)
        let image = try XCTUnwrap(snapshots.value(atMediaSeconds: 0))
        var rgba = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try XCTUnwrap(CGContext(data: &rgba, width: image.width, height: image.height,
            bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let card = HUDMapFadeLayout.cardFrame(in: size)
        var roads = 0, clear = 0, count = 0
        for y in Int(card.minY)..<Int(card.maxY - 30) {
            for x in Int(card.minX)..<Int(card.maxX) where abs(x - image.width / 2) > 30 {
                let i = (y * image.width + x) * 4; count += 1
                if rgba[i + 3] == 0 { clear += 1 }
                if rgba[i + 3] > 100, rgba[i + 1] > 45,
                   Int(rgba[i + 2]) > Int(rgba[i + 1]) + 35,
                   Int(rgba[i + 1]) > Int(rgba[i]) + 30 { roads += 1 }
            }
        }
        XCTAssertGreaterThan(roads, 50, "Real vector roads must remain after hiding map fill layers")
        XCTAssertGreaterThan(clear, count / 2, "Road-free pixels must expose the camera")
        XCTAssertNotNil(try RideHUDMapSnapshotProvider.loadValidated(cacheDirectory: directory,
            timeline: timeline, commonStartSeconds: 10, duration: 0, size: size, backgroundEnabled: false))
        XCTAssertNil(try RideHUDMapSnapshotProvider.loadValidated(cacheDirectory: directory,
            timeline: timeline, commonStartSeconds: 10, duration: 0, size: size))
        print("MAPBGO1009 real off map: roads=\(roads), transparent=\(clear)/\(count)")
        let attachment = XCTAttachment(image: UIImage(cgImage: image))
        attachment.name = "MAPBGO1009-real-off-map"; attachment.lifetime = .keepAlways; add(attachment)
    }

    @MainActor
    func testHUDTAL1009PreviewAndSavedDimmingBlendAcrossWideSurround() throws {
        let size = CGSize(width: 320, height: 200)
        let renderSize = HUDMapFadeLayout.renderSize(for: size)
        let card = HUDMapFadeLayout.cardFrame(in: size)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        let source = try XCTUnwrap(UIGraphicsImageRenderer(size: HUDMapFadeLayout.featureRenderSize(for: size), format: format).image { _ in }.cgImage)
        let state = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0), latitude: 37.7749, longitude: -122.4194,
            speedMetersPerSecond: 0, altitudeMeters: 1, horizontalAccuracy: 1, courseDegrees: 0,
            distanceMeters: 0, gradePercent: 0, elapsedSeconds: 0)
        let location = RideLocationSnapshot(latitude: state.latitude, longitude: state.longitude,
            speedMetersPerSecond: 0, altitude: 1, horizontalAccuracy: 1, verticalAccuracy: 1,
            courseDegrees: 0, isFullAccuracy: true, timestamp: state.timestamp)
        func pixels(_ image: CGImage) throws -> [UInt8] {
            var rgba = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let context = try XCTUnwrap(CGContext(data: &rgba, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(origin: .zero, size: renderSize))
            return rgba
        }
        for placement in [HUDMapFadeLayout.Placement.bottom, .top, .floating] {
            let output = try RideHUDMapSnapshotProvider.decorate(source, state: state, size: size, placement: placement)
            // Use the production SwiftUI surface without remote tiles or route pixels.
            let renderer = ImageRenderer(content: RacingHUDMapSurface(location: location, track: [],
                forceRadar: true, layoutAccessibilityValue: nil, placement: placement)
                .frame(width: size.width, height: size.height)
                .frame(width: renderSize.width, height: renderSize.height))
            renderer.scale = 1
            let preview = try XCTUnwrap(renderer.cgImage)
            XCTAssertEqual(preview.width, output.width); XCTAssertEqual(preview.height, output.height)
            let savedPixels = try pixels(output), previewPixels = try pixels(preview)
            func alpha(_ bytes: [UInt8], _ x: Int, _ y: Int) -> Int {
                Int(bytes[(y * output.width + x) * 4 + 3])
            }
            func row(_ bottomY: Int) -> Int { placement == .top ? output.height - 1 - bottomY : bottomY }
            let coreX = Int(card.minX + 40), coreY = Int(card.maxY - 20)
            let leftX = Int(card.minX - size.width * 0.3), rightX = output.width - 1 - leftX
            let farY = Int(card.minY - size.height * 1.3), cornerY = Int(card.minY - size.height * 0.9)
            for (x, y) in [(0, coreY), (output.width - 1, coreY), (leftX, coreY), (rightX, coreY), (coreX, coreY),
                           (coreX, farY), (coreX, cornerY), (leftX, cornerY), (rightX, cornerY), (coreX, 0)] {
                XCTAssertEqual(Double(alpha(savedPixels, x, row(y))), Double(alpha(previewPixels, x, row(y))),
                    accuracy: 4, "\(placement): preview/export dim at \(x),\(row(y))")
            }
            if placement.hasBackground {
                XCTAssertGreaterThanOrEqual(alpha(savedPixels, coreX, row(coreY)), 250)
                for x in [leftX, rightX] {
                    XCTAssertTrue((110...145).contains(alpha(savedPixels, x, row(coreY))), "Both side surrounds must dim")
                    XCTAssertTrue((10...25).contains(alpha(savedPixels, x, row(cornerY))), "Corner must multiply both fades")
                }
                XCTAssertTrue((20...45).contains(alpha(savedPixels, coreX, row(cornerY))))
                XCTAssertTrue((10...21).contains(alpha(savedPixels, coreX, row(farY))),
                    "A visible 4–8% tail must reach the user's red-line distance")
                XCTAssertLessThan(alpha(savedPixels, 0, row(coreY)), 3)
                XCTAssertLessThan(alpha(savedPixels, output.width - 1, row(coreY)), 3)
            } else {
                XCTAssertEqual(alpha(savedPixels, coreX, cornerY), 0, "Floating road-only style remains transparent")
            }
            for (kind, image) in [("preview", preview), ("saved", output)] {
                let attachment = XCTAttachment(image: UIImage(cgImage: image))
                attachment.name = "HUDTAL1009-" + placement.rawValue + "-" + kind
                attachment.lifetime = .keepAlways; add(attachment)
            }
        }
    }

    @MainActor
    func testMAPDIR1005RenderedSnapshotSwitchesAtDirectionEventAndCacheMatches() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let state = RideTelemetryState(timestamp: Date(), latitude: 37.56648, longitude: 126.97795,
            speedMetersPerSecond: 5, altitudeMeters: 21, horizontalAccuracy: 4, courseDegrees: 90,
            distanceMeters: 20, gradePercent: 0, elapsedSeconds: 1)
        var timeline = RideTelemetryTimeline()
        timeline.append(.init(hostTimeSeconds: 100, state: state))
        timeline.appendMapDirection(atHostSeconds: 100.4, headingDegrees: 270, orientation: .courseUp)
        let size = CGSize(width: 320, height: 200)
        let snapshots = try await RideHUDMapSnapshotProvider.build(timeline: timeline,
            commonStartSeconds: 100, duration: 1, size: size, cacheDirectory: directory)
        let before = try XCTUnwrap(snapshots.value(atMediaSeconds: 0.399))
        let after = try XCTUnwrap(snapshots.value(atMediaSeconds: 0.401))
        let renderSize = HUDMapFadeLayout.renderSize(for: size)
        XCTAssertEqual(before.width, Int(renderSize.width)); XCTAssertEqual(after.height, Int(renderSize.height))
        XCTAssertNotEqual(UIImage(cgImage: before).pngData(), UIImage(cgImage: after).pngData())
        let cached = try XCTUnwrap(try RideHUDMapSnapshotProvider.loadValidated(cacheDirectory: directory,
            timeline: timeline, commonStartSeconds: 100, duration: 1, size: size))
        XCTAssertEqual(UIImage(cgImage: try XCTUnwrap(cached.value(atMediaSeconds: 0.401))).pngData(),
            UIImage(cgImage: after).pngData())
        for (name, image) in [("before-northUp", before), ("after-courseUp", after)] {
            let attachment = XCTAttachment(image: UIImage(cgImage: image))
            attachment.name = "MAPDIR1005-export-" + name
            attachment.lifetime = .keepAlways; add(attachment)
        }
    }

    func testMAPDIR1005SeparateDirectionEventsKeepExactSnapshotTimeWithoutAddingGPSFixes() {
        let fix = RideTelemetryState(timestamp: Date(), latitude: 37.5, longitude: 127,
            speedMetersPerSecond: 5, altitudeMeters: 20, horizontalAccuracy: 4, courseDegrees: 90,
            distanceMeters: 100, gradePercent: 0, elapsedSeconds: 1)
        var timeline = RideTelemetryTimeline()
        timeline.append(.init(hostTimeSeconds: 100, state: fix))
        timeline.appendMapDirection(atHostSeconds: 100.4, headingDegrees: 270, orientation: .courseUp)
        timeline.appendMapDirection(atHostSeconds: 100.6, headingDegrees: 271, orientation: .courseUp)
        timeline.appendMapDirection(atHostSeconds: 101.3, headingDegrees: nil, orientation: .northUp)
        let times = RideHUDMapSnapshotProvider.snapshotTimes(timeline: timeline, commonStartSeconds: 100, duration: 2)
        XCTAssertEqual(times.count, 5)
        XCTAssertEqual(times[1], 0.4, accuracy: 1e-9)
        XCTAssertEqual(times[3], 1.3, accuracy: 1e-9)
        XCTAssertEqual(timeline.samples.count, 1)
    }

    @MainActor
    func testMAPEXP1004LandscapeRoadSnapshotAndFooterClearSensorRows() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let canvas = CGSize(width: 1920, height: 1080)
        let cardSize = CGSize(width: 540, height: 303.75 * 0.18)
        let state = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0),
            latitude: 37.56648, longitude: 126.97795, speedMetersPerSecond: 0,
            altitudeMeters: 21, horizontalAccuracy: 4, courseDegrees: 90,
            distanceMeters: 1620, gradePercent: 0, elapsedSeconds: 10)
        var timeline = RideTelemetryTimeline(); timeline.append(.init(hostTimeSeconds: 10, state: state))
        let snapshots = try await RideHUDMapSnapshotProvider.build(timeline: timeline,
            commonStartSeconds: 10, duration: 0, size: cardSize, cacheDirectory: directory)
        let map = try XCTUnwrap(snapshots.value(atMediaSeconds: 0))
        var rgba = [UInt8](repeating: 0, count: map.width * map.height * 4)
        let context = try XCTUnwrap(CGContext(data: &rgba, width: map.width, height: map.height,
            bitsPerComponent: 8, bytesPerRow: map.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(map, in: CGRect(x: 0, y: 0, width: map.width, height: map.height))
        let card = HUDMapFadeLayout.cardFrame(in: cardSize)
        var blueRoads = 0
        // Public city-hall fixture, no recorded route. Exclude marker and footer:
        // a location arrow or white attribution cannot satisfy road acceptance.
        for y in Int(card.minY)..<Int(card.maxY - 15) {
            for x in 0..<map.width where abs(x - map.width / 2) > 24 {
                let i = (y * map.width + x) * 4
                if rgba[i + 3] > 100, rgba[i + 1] > 45,
                   Int(rgba[i + 2]) > Int(rgba[i + 1]) + 35,
                   Int(rgba[i + 1]) > Int(rgba[i]) + 30 { blueRoads += 1 }
            }
        }
        XCTAssertGreaterThan(blueRoads, 50, "An actual shallow vector snapshot must contain roads, not just a position arrow")
        var snapshot = RideHUDLayoutSnapshot.dashboardDefault
        // The observed user18 placement exposed the original overlap.
        for (widget, y) in [(RideHUDWidgetID.date, 0.228), (.pace, 0.295), (.altitude, 0.371),
                            (.speed, 0.441), (.acceleration, 0.515), (.distance, 0.599)] {
            snapshot.set(.init(normalizedX: 0.206, normalizedY: y, scale: 1), for: widget)
        }
        snapshot.set(.init(normalizedX: 0.5, normalizedY: 0.8221757, scale: 1), for: .map)
        let layout = snapshot.exportLayout(style: .dashboard, opacity: 1)
        let frame = RideHUDDashboardLayoutMetrics.frame(for: .map, layout: layout, in: canvas)
        XCTAssertGreaterThan(frame.minY, canvas.height * 0.70)
        let scale = HUDMapFadeLayout.decorationScale(cardSize: cardSize)
        let footerTop = frame.minY + (cardSize.height - 31 * scale) * canvas.width / cardSize.width
        for widget in [RideHUDWidgetID.acceleration, .distance] {
            XCTAssertLessThan(RideHUDDashboardLayoutMetrics.frame(for: widget, layout: layout, in: canvas).maxY,
                footerTop, "Footer must stay below the observed metric rows")
        }
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        let composed = UIGraphicsImageRenderer(size: canvas, format: format).image {
            RideHUDDashboardRenderer.draw(in: $0.cgContext, canvasSize: canvas, state: state,
                measurementSystem: .metric, layout: layout, mapImage: map)
        }
        for (name, image) in [("map", UIImage(cgImage: map)), ("dashboard", composed)] {
            let attachment = XCTAttachment(image: image)
            attachment.name = "MAPEXP1004-landscape-" + name; attachment.lifetime = .keepAlways; add(attachment)
        }
        let manifestURL = directory.appendingPathComponent("manifest.json")
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        XCTAssertEqual(manifest["version"] as? Int, 11)
        manifest["version"] = 6
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL, options: .atomic)
        XCTAssertNil(try RideHUDMapSnapshotProvider.loadValidated(cacheDirectory: directory,
            timeline: timeline, commonStartSeconds: 10, duration: 0, size: cardSize))
        print("MAPEXP1004 native landscape roads=\(blueRoads) footer_top=\(footerTop) old_cache_rejected=true")
    }

    // MACCAT1206: snapshot options are MapLibre types; MapLibre has no Mac Catalyst slice.
    #if canImport(MapLibre)
    @MainActor
    func testHUDSPD1003SnapshotCameraUsesSameSpeedScaleAndFixedNorth() throws {
        let styleURL = try XCTUnwrap(Bundle.main.url(forResource: RacingHUDMapStyle.resourceName, withExtension: "json"))
        for (index, kmh) in [0.0, 10, 25, 50, 100, 140].enumerated() {
            let state = RideTelemetryState(timestamp: Date(), latitude: 37.56648, longitude: 126.97795,
                speedMetersPerSecond: kmh / 3.6, altitudeMeters: 21, horizontalAccuracy: 4,
                courseDegrees: Double(index) * 60, distanceMeters: 20, gradePercent: 0, elapsedSeconds: 1)
            let options = RideHUDMapSnapshotProvider.snapshotOptions(state: state,
                size: CGSize(width: 320, height: 200), styleURL: styleURL)
            XCTAssertEqual(options.zoomLevel,
                RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: state.speedMetersPerSecond,
                    viewportSize: options.size), accuracy: 1e-10)
            XCTAssertEqual(options.camera.heading, 0)
            XCTAssertEqual(options.camera.centerCoordinate.latitude, state.latitude)
            XCTAssertEqual(options.camera.centerCoordinate.longitude, state.longitude)
            XCTAssertEqual(options.size, HUDMapFadeLayout.featureRenderSize(for: CGSize(width: 320, height: 200)))
            print("HUDSPD1003 saved speed_kmh=\(kmh) zoom=\(options.zoomLevel) north=\(options.camera.heading)")
        }
    }

    @MainActor
    func testMAPDIR1005SnapshotCameraUsesCourseWhenMovingAndHeadingWhenStopped() throws {
        let styleURL = try XCTUnwrap(Bundle.main.url(forResource: RacingHUDMapStyle.resourceName, withExtension: "json"))
        var state = RideTelemetryState(timestamp: Date(), latitude: 37.56648, longitude: 126.97795,
            speedMetersPerSecond: 5, altitudeMeters: 21, horizontalAccuracy: 4, courseDegrees: 90,
            distanceMeters: 20, gradePercent: 0, elapsedSeconds: 1)
        state.headingDegrees = 270

        let moving = RideHUDMapSnapshotProvider.snapshotOptions(state: state,
            size: CGSize(width: 320, height: 200), styleURL: styleURL, orientation: .courseUp)
        XCTAssertEqual(moving.camera.heading, 90, accuracy: 1e-10)

        state = RideTelemetryState(timestamp: state.timestamp, latitude: state.latitude, longitude: state.longitude,
            speedMetersPerSecond: 0.35, altitudeMeters: 21, horizontalAccuracy: 4, courseDegrees: 90,
            distanceMeters: 20, gradePercent: 0, elapsedSeconds: 1, headingDegrees: 270)
        let stationary = RideHUDMapSnapshotProvider.snapshotOptions(state: state,
            size: CGSize(width: 320, height: 200), styleURL: styleURL, orientation: .courseUp)
        XCTAssertEqual(stationary.camera.heading, 270, accuracy: 1e-10)

        state.mapOrientation = .northUp
        let persistedNorthUp = RideHUDMapSnapshotProvider.snapshotOptions(state: state,
            size: CGSize(width: 320, height: 200), styleURL: styleURL, orientation: .courseUp)
        XCTAssertEqual(persistedNorthUp.camera.heading, 0, accuracy: 1e-10,
            "A sample's stored orientation takes precedence over the export fallback")
    }

    #endif

    func testMAPDIR1005CacheSignatureIncludesFallbackOrientation() throws {
        var timeline = RideTelemetryTimeline()
        let size = CGSize(width: 320, height: 200)
        let northUp = try RideHUDMapSnapshotProvider.cacheInputSignature(timeline: timeline,
            commonStartSeconds: 10, duration: 0, size: size)
        let explicitNorthUp = try RideHUDMapSnapshotProvider.cacheInputSignature(timeline: timeline,
            commonStartSeconds: 10, duration: 0, size: size, orientation: .northUp)
        let courseUp = try RideHUDMapSnapshotProvider.cacheInputSignature(timeline: timeline,
            commonStartSeconds: 10, duration: 0, size: size, orientation: .courseUp)
        XCTAssertEqual(northUp, explicitNorthUp)
        XCTAssertNotEqual(northUp, courseUp)

        var sample = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0),
            latitude: 37.5, longitude: 127, speedMetersPerSecond: 4,
            altitudeMeters: 1, horizontalAccuracy: 3, courseDegrees: 90,
            distanceMeters: 10, gradePercent: 0, elapsedSeconds: 1)
        timeline.append(.init(hostTimeSeconds: 10, state: sample))
        let defaultStateSignature = try RideHUDMapSnapshotProvider.cacheInputSignature(
            timeline: timeline, commonStartSeconds: 10, duration: 0, size: size)
        sample.mapOrientation = .courseUp
        var courseUpTimeline = RideTelemetryTimeline()
        courseUpTimeline.append(.init(hostTimeSeconds: 10, state: sample))
        let storedOrientationSignature = try RideHUDMapSnapshotProvider.cacheInputSignature(
            timeline: courseUpTimeline, commonStartSeconds: 10, duration: 0, size: size)
        XCTAssertNotEqual(defaultStateSignature, storedOrientationSignature,
            "Per-sample optional orientation is already part of the encoded timeline")
    }

    func testMAPDIR1005SnapshotTimesIncludeOnlyEffectiveOrientationTransitions() {
        let origin = 100.0
        func state(_ orientation: RideHUDMapOrientation?) -> RideTelemetryState {
            RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0), latitude: 37.5, longitude: 127,
                speedMetersPerSecond: 4, altitudeMeters: 1, horizontalAccuracy: 3, courseDegrees: 90,
                distanceMeters: 10, gradePercent: 0, elapsedSeconds: 1,
                mapOrientation: orientation)
        }
        var timeline = RideTelemetryTimeline()
        timeline.append(.init(hostTimeSeconds: origin, state: state(nil)))
        timeline.append(.init(hostTimeSeconds: origin + 0.25, state: state(.northUp)))
        timeline.append(.init(hostTimeSeconds: origin + 0.5, state: state(.courseUp)))
        timeline.append(.init(hostTimeSeconds: origin + 0.75, state: state(.courseUp)))
        timeline.append(.init(hostTimeSeconds: origin + 2, state: state(.northUp)))
        timeline.append(.init(hostTimeSeconds: origin + 4, state: state(nil)))

        XCTAssertEqual(RideHUDMapSnapshotProvider.snapshotTimes(timeline: timeline,
            commonStartSeconds: origin, duration: 4), [0, 0.5, 1, 2, 3, 4])
        XCTAssertEqual(RideHUDMapSnapshotProvider.snapshotTimes(timeline: timeline,
            commonStartSeconds: origin, duration: 4, fallbackOrientation: .courseUp),
            [0, 0.25, 0.5, 1, 2, 3, 4], "Nil and explicit course-up have the same effective mode")
    }

    func testMAPDIR1005LongSnapshotGridStaysBoundedAndKeepsEveryModeChange() {
        func state(_ orientation: RideHUDMapOrientation) -> RideTelemetryState {
            RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0), latitude: 37.5, longitude: 127,
                speedMetersPerSecond: 4, altitudeMeters: 1, horizontalAccuracy: 3, courseDegrees: 90,
                distanceMeters: 10, gradePercent: 0, elapsedSeconds: 1, mapOrientation: orientation)
        }
        var timeline = RideTelemetryTimeline()
        for (time, orientation) in [(0.0, RideHUDMapOrientation.northUp),
                                    (0.5, .courseUp), (40.25, .northUp),
                                    (40.75, .courseUp), (900.5, .northUp)] {
            timeline.append(.init(hostTimeSeconds: time, state: state(orientation)))
        }

        let times = RideHUDMapSnapshotProvider.snapshotTimes(
            timeline: timeline, commonStartSeconds: 0, duration: 1_200)
        XCTAssertLessThanOrEqual(times.filter { $0.rounded() == $0 }.count, 600)
        XCTAssertTrue(times.contains(0.5))
        XCTAssertTrue(times.contains(40.25))
        XCTAssertTrue(times.contains(40.75))
        XCTAssertTrue(times.contains(900.5))
        XCTAssertEqual(times, times.sorted())
        XCTAssertEqual(Set(times).count, times.count)
        XCTAssertEqual(times.first, 0)
        XCTAssertEqual(times.last, 1_200)
    }

    func testMAPDIR1005StoppedSavedHeadingIgnoresStaleCourseText() throws {
        let size = CGSize(width: 320, height: 200)
        let renderSize = HUDMapFadeLayout.renderSize(for: size)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        let source = try XCTUnwrap(UIGraphicsImageRenderer(size: HUDMapFadeLayout.featureRenderSize(for: size), format: format).image { _ in }.cgImage)
        func render(course: Double) throws -> [UInt8] {
            var state = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0),
                latitude: 37.5, longitude: 127, speedMetersPerSecond: 0.1,
                altitudeMeters: 1, horizontalAccuracy: 3, courseDegrees: course,
                distanceMeters: 10, gradePercent: 0, elapsedSeconds: 1)
            state.headingDegrees = 270
            let image = try RideHUDMapSnapshotProvider.decorate(source, state: state,
                size: size, orientation: .courseUp)
            var rgba = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let context = try XCTUnwrap(CGContext(data: &rgba, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(origin: .zero, size: renderSize))
            return rgba
        }

        XCTAssertEqual(try render(course: 90), try render(course: 180),
            "With the same stopped device heading, marker and displayed direction must not follow stale GPS course")
    }

    func testMAPDIR1005CourseUpDecorationRotatesMarkerAndNorthIndicatorTogether() throws {
        let size = CGSize(width: 320, height: 200)
        let renderSize = HUDMapFadeLayout.renderSize(for: size)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        let sourceImage = UIGraphicsImageRenderer(size: HUDMapFadeLayout.featureRenderSize(for: size), format: format).image { _ in }
        let source = try XCTUnwrap(sourceImage.cgImage)
        var state = RideTelemetryState(timestamp: Date(), latitude: 37.56648, longitude: 126.97795,
            speedMetersPerSecond: 5, altitudeMeters: 21, horizontalAccuracy: 4, courseDegrees: 90,
            distanceMeters: 20, gradePercent: 0, elapsedSeconds: 1)
        state.headingDegrees = 180

        func decorate(_ orientation: RideHUDMapOrientation) throws -> CGImage {
            try RideHUDMapSnapshotProvider.decorate(source, state: state, size: size, orientation: orientation)
        }
        let northUp = try decorate(.northUp)
        let courseUp = try decorate(.courseUp)
        func pixels(_ image: CGImage) throws -> [UInt8] {
            var rgba = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let context = try XCTUnwrap(CGContext(data: &rgba, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(origin: .zero, size: renderSize))
            return rgba
        }
        let northPixels = try pixels(northUp), coursePixels = try pixels(courseUp)
        let cardBounds = HUDMapFadeLayout.cardFrame(in: size)
        let compassIndicatorRows = Int(cardBounds.minY + size.height - 25)..<Int(cardBounds.minY + size.height - 4)
        var markerDifferences = 0, compassDifferences = 0
        for y in 0..<northUp.height {
            for x in 0..<northUp.width {
                let offset = (y * northUp.width + x) * 4
                guard northPixels[offset..<(offset + 4)] != coursePixels[offset..<(offset + 4)] else { continue }
                if abs(CGFloat(x) - cardBounds.midX) < 25 && abs(CGFloat(y) - cardBounds.midY) < 35 { markerDifferences += 1 }
                if CGFloat(x) >= cardBounds.minX && CGFloat(x) < cardBounds.minX + 40 && compassIndicatorRows.contains(y) {
                    compassDifferences += 1
                }
            }
        }
        XCTAssertGreaterThan(markerDifferences, 40)
        XCTAssertGreaterThan(compassDifferences, 5,
            "The north indicator must rotate opposite the course-up map bearing")
    }

    func testHUDSPD1003SavedCompassStaysNorthWhilePositionArrowTurns() throws {
        let size = CGSize(width: 320, height: 200)
        let renderSize = HUDMapFadeLayout.renderSize(for: size)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        let source = try XCTUnwrap(UIGraphicsImageRenderer(size: HUDMapFadeLayout.featureRenderSize(for: size), format: format).image { _ in }.cgImage)
        func render(_ course: Double) throws -> (CGImage, [UInt8]) {
            let state = RideTelemetryState(timestamp: Date(), latitude: 37.56648, longitude: 126.97795,
                speedMetersPerSecond: 5, altitudeMeters: 21, horizontalAccuracy: 4, courseDegrees: course,
                distanceMeters: 20, gradePercent: 0, elapsedSeconds: 1)
            let image = try RideHUDMapSnapshotProvider.decorate(source, state: state, size: size)
            var rgba = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let context = try XCTUnwrap(CGContext(data: &rgba, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(origin: .zero, size: renderSize))
            return (image, rgba)
        }
        let north = try render(0), east = try render(90)
        let cardBounds = HUDMapFadeLayout.cardFrame(in: size)
        // Footer compass pixels are unchanged; center course glyph pixels differ.
        var compassDifferences = 0, markerDifferences = 0
        for y in 0..<north.0.height {
            for x in 0..<north.0.width {
                let offset = (y * north.0.width + x) * 4
                let changed = north.1[offset..<(offset + 4)] != east.1[offset..<(offset + 4)]
                if CGFloat(x) >= cardBounds.minX && CGFloat(x) < cardBounds.minX + 40 && changed { compassDifferences += 1 }
                if abs(CGFloat(x) - cardBounds.midX) < 25 && abs(CGFloat(y) - cardBounds.midY) < 35 && changed { markerDifferences += 1 }
            }
        }
        XCTAssertEqual(compassDifferences, 0)
        XCTAssertGreaterThan(markerDifferences, 40)
        for (name, image) in [("north", north.0), ("east", east.0)] {
            let attachment = XCTAttachment(image: UIImage(cgImage: image))
            attachment.name = "HUDSPD1003-saved-marker-\(name)"; attachment.lifetime = .keepAlways; add(attachment)
        }
    }
    @MainActor
    func testHUDFADE03ARealMapSnapshotHasTransparentOverhangAndValidCache() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cardSize = CGSize(width: 320, height: 200)
        let state = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0),
            latitude: 37.56648, longitude: 126.97795, speedMetersPerSecond: 2.58,
            altitudeMeters: 21, horizontalAccuracy: 4, courseDegrees: 180,
            distanceMeters: 1620, gradePercent: 0, elapsedSeconds: 10)
        var timeline = RideTelemetryTimeline()
        timeline.append(.init(hostTimeSeconds: 10, state: state))
        let snapshots = try await RideHUDMapSnapshotProvider.build(timeline: timeline,
            commonStartSeconds: 10, duration: 0, size: cardSize, cacheDirectory: directory)
        let cached = try XCTUnwrap(try RideHUDMapSnapshotProvider.loadValidated(cacheDirectory: directory,
            timeline: timeline, commonStartSeconds: 10, duration: 0, size: cardSize))
        XCTAssertNil(try RideHUDMapSnapshotProvider.loadValidated(cacheDirectory: directory,
            timeline: timeline, commonStartSeconds: 10, duration: 0, size: cardSize,
            orientation: .courseUp), "Course-up and north-up exports cannot share cached map pixels")
        let output = try XCTUnwrap(cached.value(atMediaSeconds: 0))
        XCTAssertNotNil(snapshots.value(atMediaSeconds: 0))
        let renderSize = HUDMapFadeLayout.renderSize(for: cardSize)
        XCTAssertEqual(output.width, Int(renderSize.width)); XCTAssertEqual(output.height, Int(renderSize.height))
        var rgba = [UInt8](repeating: 0, count: output.width * output.height * 4)
        let context = try XCTUnwrap(CGContext(data: &rgba, width: output.width, height: output.height,
            bitsPerComponent: 8, bytesPerRow: output.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(output, in: CGRect(x: 0, y: 0, width: output.width, height: output.height))
        var clear = 0; var features = 0
        let cardBounds = HUDMapFadeLayout.cardFrame(in: cardSize)
        for y in Int(cardBounds.maxY + 10)..<output.height {
            for x in 0..<output.width {
                let offset = (y * output.width + x) * 4
                if rgba[offset + 3] == 0 { clear += 1 }
                if rgba[offset + 3] > 40 { features += 1 }
            }
        }
        print("HUDFADE03A real snapshot overhang: clear=\(clear), features=\(features)")
        XCTAssertGreaterThan(clear, 50, "Unused dock-side overhang must stay transparent")
        features = 0
        for y in 20..<Int(cardBounds.minY) {
            for x in 0..<output.width {
                let i = (y * output.width + x) * 4
                if rgba[i + 3] > 40, Int(rgba[i + 2]) > Int(rgba[i + 1]) + 25,
                   Int(rgba[i + 1]) > Int(rgba[i]) + 25 { features += 1 }
            }
        }
        XCTAssertGreaterThan(features, 20, "Real map features must extend beyond the dim card")
        let attachment = XCTAttachment(image: UIImage(cgImage: output))
        attachment.name = "HUDFADE03A-real-map-snapshot"; attachment.lifetime = .keepAlways; add(attachment)
        // HUDSPD1003: an older course-up/stepped-zoom cache must be rebuilt.
        let manifestURL = directory.appendingPathComponent("manifest.json")
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        manifest["version"] = 3
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL, options: .atomic)
        XCTAssertNil(try RideHUDMapSnapshotProvider.loadValidated(cacheDirectory: directory,
            timeline: timeline, commonStartSeconds: 10, duration: 0, size: cardSize))
    }

    func testHUDFADE03AFeaturesExtendBeyondDimWithoutMovingMarker() throws {
        let cardSize = CGSize(width: 320, height: 200)
        let renderSize = HUDMapFadeLayout.renderSize(for: cardSize)
        let card = HUDMapFadeLayout.cardFrame(in: cardSize)
        let sourceSize = HUDMapFadeLayout.featureRenderSize(for: cardSize)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        let source = UIGraphicsImageRenderer(size: HUDMapFadeLayout.featureRenderSize(for: cardSize), format: format).image {
            UIColor.cyan.setFill()
            $0.fill(CGRect(x: (sourceSize.width - cardSize.width) / 2 + 10, y: 0, width: 3, height: sourceSize.height))
        }
        let state = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0), latitude: 0, longitude: 0,
            speedMetersPerSecond: 3, altitudeMeters: 1, horizontalAccuracy: 1, courseDegrees: 0,
            distanceMeters: 10, gradePercent: 0, elapsedSeconds: 1)
        let output = try RideHUDMapSnapshotProvider.decorate(try XCTUnwrap(source.cgImage), state: state, size: cardSize)
        XCTAssertEqual(output.width, Int(renderSize.width))
        XCTAssertEqual(output.height, Int(renderSize.height))
        var rgba = [UInt8](repeating: 0, count: output.width * output.height * 4)
        let context = try XCTUnwrap(CGContext(data: &rgba, width: output.width, height: output.height,
            bitsPerComponent: 8, bytesPerRow: output.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(output, in: CGRect(origin: .zero, size: renderSize))
        func alpha(_ x: Int, _ y: Int) -> Int { Int(rgba[(y * output.width + x) * 4 + 3]) }
        let roadX = Int(card.minX + 11), backgroundX = Int(card.minX + 40)
        // HUDDIM1009: roads retain their own stronger fade above the wider dim.
        let roadOverhangY = Int(card.minY - cardSize.height * 0.375)
        XCTAssertGreaterThan(alpha(roadX, roadOverhangY), alpha(backgroundX, roadOverhangY) + 50)
        XCTAssertTrue((110...145).contains(alpha(backgroundX, Int(card.minY - cardSize.height * 0.25))),
            "Mid-transition dim must be half opacity")
        XCTAssertGreaterThanOrEqual(alpha(backgroundX, Int(card.maxY - 20)), 250)
        XCTAssertEqual(alpha(backgroundX, Int(card.maxY + 20)), 0, "Unused dock-side overhang must stay clear")
        let attachment = XCTAttachment(image: UIImage(cgImage: output))
        attachment.name = "HUDFADE03A-saved-map-layers"; attachment.lifetime = .keepAlways; add(attachment)

        // Check the actual dashboard composition too, so a second flip cannot regress the export.
        let canvas = CGSize(width: 320, height: 1000)
        let layout = RideHUDLayoutSnapshot.dashboardDefault.exportLayout(style: .dashboard, opacity: 1)
        let cardFrame = RideHUDDashboardLayoutMetrics.frame(for: .map, layout: layout, in: canvas)
        let dashboard = UIGraphicsImageRenderer(size: canvas, format: format).image {
            RideHUDDashboardRenderer.draw(in: $0.cgContext, canvasSize: canvas, state: state,
                measurementSystem: .metric, layout: layout, mapImage: output)
        }
        let composed = try XCTUnwrap(dashboard.cgImage)
        var dashboardRGBA = [UInt8](repeating: 0, count: 320 * 1000 * 4)
        let dashboardContext = try XCTUnwrap(CGContext(data: &dashboardRGBA, width: 320, height: 1000,
            bitsPerComponent: 8, bytesPerRow: 320 * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        dashboardContext.draw(composed, in: CGRect(origin: .zero, size: canvas))
        func composedAlpha(_ x: Int, _ y: Int) -> Int { Int(dashboardRGBA[(y * 320 + x) * 4 + 3]) }
        XCTAssertGreaterThan(composedAlpha(11, Int(cardFrame.minY - cardFrame.height * 0.2)), 90)
        XCTAssertGreaterThan(composedAlpha(40, Int(cardFrame.minY - cardFrame.height * 0.2)), 0)
        XCTAssertGreaterThanOrEqual(composedAlpha(40, Int(cardFrame.minY + cardFrame.height * 0.8)), 250)
        // HUDEDG1008 removed this margin; probe the last actual video row.
        XCTAssertEqual(cardFrame.maxY, canvas.height, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(composedAlpha(40, Int(canvas.height) - 1), 250)
        let dashboardAttachment = XCTAttachment(image: dashboard)
        dashboardAttachment.name = "HUDFADE03A-saved-dashboard-map"
        dashboardAttachment.lifetime = .keepAlways; add(dashboardAttachment)
    }

    func testHUDPOS1004SavedMapFadesOnlyAtUndockedEdgeOrShowsRoadsAlone() throws {
        let size = CGSize(width: 320, height: 200)
        let renderSize = HUDMapFadeLayout.renderSize(for: size)
        let card = HUDMapFadeLayout.cardFrame(in: size)
        let sourceSize = HUDMapFadeLayout.featureRenderSize(for: size)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        let source = UIGraphicsImageRenderer(size: HUDMapFadeLayout.featureRenderSize(for: size), format: format).image {
            UIColor.cyan.setFill(); $0.fill(CGRect(x: (sourceSize.width - size.width) / 2 + 10, y: 0, width: 3, height: sourceSize.height))
        }
        let state = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0), latitude: 0, longitude: 0,
            speedMetersPerSecond: 3, altitudeMeters: 1, horizontalAccuracy: 1, courseDegrees: 0,
            distanceMeters: 10, gradePercent: 0, elapsedSeconds: 1)
        for placement in [HUDMapFadeLayout.Placement.bottom, .top, .floating] {
            let output = try RideHUDMapSnapshotProvider.decorate(try XCTUnwrap(source.cgImage),
                state: state, size: size, placement: placement)
            var rgba = [UInt8](repeating: 0, count: output.width * output.height * 4)
            let context = try XCTUnwrap(CGContext(data: &rgba, width: output.width, height: output.height,
                bitsPerComponent: 8, bytesPerRow: output.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(output, in: CGRect(origin: .zero, size: renderSize))
            func alpha(_ x: Int, _ y: Int) -> Int { Int(rgba[(y * output.width + x) * 4 + 3]) }
            let roadX = Int(card.minX + 11), backgroundX = Int(card.minX + 60)
            switch placement {
            case .bottom:
                XCTAssertLessThan(alpha(backgroundX, 20), 10)
                XCTAssertGreaterThan(alpha(backgroundX, Int(card.maxY - 20)), 250)
                XCTAssertGreaterThan(alpha(roadX, Int(card.maxY - 20)), 250, "Docked road edge stays opaque")
                XCTAssertEqual(alpha(backgroundX, Int(card.maxY + 20)), 0)
            case .top:
                XCTAssertGreaterThan(alpha(backgroundX, Int(card.minY + 20)), 250)
                XCTAssertLessThan(alpha(backgroundX, output.height - 20), 10)
                XCTAssertGreaterThan(alpha(roadX, Int(card.minY + 20)), 250, "Docked road edge stays opaque")
                XCTAssertEqual(alpha(backgroundX, Int(card.minY - 20)), 0)
            case .floating:
                for y in [Int(card.minY + 10), Int(card.midY), Int(card.maxY - 30)] {
                    XCTAssertEqual(alpha(backgroundX, y), 0, "Floating map cannot cover camera with a dim panel")
                    XCTAssertGreaterThan(alpha(roadX, y), 250, "Core road pixels remain opaque")
                }
                for y in [Int(card.minY - size.height * 0.375), Int(card.maxY + size.height * 0.375)] {
                    XCTAssertEqual(alpha(backgroundX, y), 0)
                    XCTAssertTrue((110...145).contains(alpha(roadX, y)), "Floating roads fade beyond both vertical sides")
                }
            }
            let attachment = XCTAttachment(image: UIImage(cgImage: output))
            attachment.name = "HUDPOS1004-saved-" + placement.rawValue
            attachment.lifetime = .keepAlways; add(attachment)
        }
    }

    @MainActor
    func testHUDPOS1004NativeFloatingSnapshotHasTransparentSpaceAndDockSpecificCache() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let size = CGSize(width: 320, height: 200)
        let state = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0),
            latitude: 37.56648, longitude: 126.97795, speedMetersPerSecond: 2.58,
            altitudeMeters: 21, horizontalAccuracy: 4, courseDegrees: 90,
            distanceMeters: 10, gradePercent: 0, elapsedSeconds: 1)
        var timeline = RideTelemetryTimeline(); timeline.append(.init(hostTimeSeconds: 10, state: state))
        let snapshots = try await RideHUDMapSnapshotProvider.build(timeline: timeline,
            commonStartSeconds: 10, duration: 0, size: size, cacheDirectory: directory, placement: .floating)
        let image = try XCTUnwrap(snapshots.value(atMediaSeconds: 0))
        XCTAssertNotNil(try RideHUDMapSnapshotProvider.loadValidated(cacheDirectory: directory,
            timeline: timeline, commonStartSeconds: 10, duration: 0, size: size, placement: .floating))
        XCTAssertNil(try RideHUDMapSnapshotProvider.loadValidated(cacheDirectory: directory,
            timeline: timeline, commonStartSeconds: 10, duration: 0, size: size, placement: .bottom))
        var rgba = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try XCTUnwrap(CGContext(data: &rgba, width: image.width, height: image.height,
            bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let transparent = stride(from: 3, to: rgba.count, by: 4).filter { rgba[$0] == 0 }.count
        let blueRoads = stride(from: 0, to: rgba.count, by: 4).filter {
            rgba[$0 + 3] > 100 && rgba[$0 + 2] > 100 && Int(rgba[$0 + 2]) > Int(rgba[$0]) + 30
        }.count
        XCTAssertGreaterThan(transparent, image.width * image.height / 2, "Roads-only snapshot must preserve camera space")
        XCTAssertGreaterThan(blueRoads, 100, "Actual vector roads must remain visible")
        print("HUDPOS1004 saved floating real map: transparent=\(transparent) blueRoads=\(blueRoads), cache mismatch rejected")
        let attachment = XCTAttachment(image: UIImage(cgImage: image))
        attachment.name = "HUDPOS1004-native-floating-snapshot"; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testHUDPOS1004CacheSignatureSeparatesTopBottomAndFloating() throws {
        let timeline = RideTelemetryTimeline()
        let size = CGSize(width: 320, height: 200)
        let signatures = try [HUDMapFadeLayout.Placement.bottom, .top, .floating].map {
            try RideHUDMapSnapshotProvider.cacheInputSignature(timeline: timeline,
                commonStartSeconds: 10, duration: 0, size: size, placement: $0)
        }
        XCTAssertEqual(Set(signatures).count, 3)
    }

    func testMAPHUD1001MapMaskFadesGraduallyIntoOpaqueBody() throws {
        let mask = try XCTUnwrap(RideHUDMapSnapshotProvider.makeMapMask(size: CGSize(width: 8, height: 200)))
        let data = try XCTUnwrap(mask.dataProvider?.data)
        let bytes = try XCTUnwrap(CFDataGetBytePtr(data))
        let levels = [0, 20, 40, 70, 100, 110].map { Int(bytes[$0 * mask.bytesPerRow + 4]) }
        print("HUDTAL1009 alpha rows 0/20/40/70/100/110: \(levels)")
        XCTAssertLessThan(levels[0], 3)
        XCTAssertTrue((1...6).contains(levels[1]))
        XCTAssertTrue((10...21).contains(levels[2]), "The long tail must remain faint but visible")
        XCTAssertTrue((95...120).contains(levels[3]))
        XCTAssertTrue((235...249).contains(levels[4]))
        XCTAssertGreaterThanOrEqual(levels[5], 250)
        XCTAssertEqual(levels.sorted(), levels)
    }

    func testLoadValidatedReturnsNilForAbsentOrMismatchedCache() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let timeline = RideTelemetryTimeline()
        let size = CGSize(width: 8, height: 8)

        XCTAssertNil(try RideHUDMapSnapshotProvider.loadValidated(
            cacheDirectory: directory,
            timeline: timeline,
            commonStartSeconds: 10,
            duration: 0,
            size: size
        ))

        try writeManifest(
            in: directory,
            signature: "mismatched",
            commonStartSeconds: 10,
            duration: 0,
            size: size,
            samples: [["mediaSeconds": 0.0, "fileName": NSNull()]]
        )
        XCTAssertNil(try RideHUDMapSnapshotProvider.loadValidated(
            cacheDirectory: directory,
            timeline: timeline,
            commonStartSeconds: 10,
            duration: 0,
            size: size
        ))
    }

    func testLoadValidatedAcceptsCompleteNoGPSSnapshot() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let timeline = RideTelemetryTimeline()
        let size = CGSize(width: 8, height: 8)
        let signature = try RideHUDMapSnapshotProvider.cacheInputSignature(
            timeline: timeline,
            commonStartSeconds: 10,
            duration: 0,
            size: size
        )
        try writeManifest(
            in: directory,
            signature: signature,
            commonStartSeconds: 10,
            duration: 0,
            size: size,
            samples: [["mediaSeconds": 0.0, "fileName": NSNull()]]
        )

        let snapshots = try XCTUnwrap(try RideHUDMapSnapshotProvider.loadValidated(
            cacheDirectory: directory,
            timeline: timeline,
            commonStartSeconds: 10,
            duration: 0,
            size: size
        ))
        XCTAssertNil(snapshots.value(atMediaSeconds: 0))
        XCTAssertFalse(snapshots.hasReadbackFailure)
    }

    func testLoadValidatedReadsPNGAndReportsLaterReadbackFailure() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let timeline = RideTelemetryTimeline()
        let size = CGSize(width: 8, height: 8)
        let signature = try RideHUDMapSnapshotProvider.cacheInputSignature(
            timeline: timeline,
            commonStartSeconds: 10,
            duration: 0,
            size: size
        )
        let fileName = "map-\(signature)-test.png"
        let fileURL = directory.appendingPathComponent(fileName)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: HUDMapFadeLayout.renderSize(for: size), format: format).image { context in
            UIColor.systemCyan.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        try XCTUnwrap(image.pngData()).write(to: fileURL)
        try writeManifest(
            in: directory,
            signature: signature,
            commonStartSeconds: 10,
            duration: 0,
            size: size,
            samples: [["mediaSeconds": 0.0, "fileName": fileName]]
        )

        let snapshots = try XCTUnwrap(try RideHUDMapSnapshotProvider.loadValidated(
            cacheDirectory: directory,
            timeline: timeline,
            commonStartSeconds: 10,
            duration: 0,
            size: size
        ))
        XCTAssertEqual(snapshots.commonStartSeconds, 10)
        XCTAssertEqual(snapshots.duration, 0)
        XCTAssertNil(snapshots.value(atHostSeconds: 9.99))
        XCTAssertNotNil(snapshots.value(atHostSeconds: 10))
        XCTAssertNil(snapshots.value(atHostSeconds: 10.01))
        XCTAssertNotNil(snapshots.value(atMediaSeconds: 0))
        XCTAssertFalse(snapshots.hasReadbackFailure)

        let secondSnapshots = try XCTUnwrap(try RideHUDMapSnapshotProvider.loadValidated(
            cacheDirectory: directory,
            timeline: timeline,
            commonStartSeconds: 10,
            duration: 0,
            size: size
        ))
        try FileManager.default.removeItem(at: fileURL)
        XCTAssertNil(secondSnapshots.value(atMediaSeconds: 0))
        XCTAssertEqual(
            secondSnapshots.readbackFailure,
            .missingFile(fileName)
        )
    }

    func testCorruptedManifestThrowsInsteadOfReturningNil() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("not-json".utf8).write(
            to: directory.appendingPathComponent("manifest.json")
        )
        XCTAssertThrowsError(try RideHUDMapSnapshotProvider.loadValidated(
            cacheDirectory: directory,
            timeline: RideTelemetryTimeline(),
            commonStartSeconds: 10,
            duration: 0,
            size: CGSize(width: 8, height: 8)
        )) { error in
            guard case RideHUDMapSnapshotProvider.ProviderError.corruptedCache = error else {
                return XCTFail("Expected corrupted cache error, got \(error)")
            }
        }
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RideHUDMapTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func writeManifest(
        in directory: URL,
        signature: String,
        commonStartSeconds: Double,
        duration: Double,
        size: CGSize,
        samples: [[String: Any]]
    ) throws {
        let object: [String: Any] = [
            "version": 11,
            "inputSignature": signature,
            "commonStartSeconds": commonStartSeconds,
            "duration": duration,
            "width": Double(size.width),
            "height": Double(size.height),
            "samples": samples
        ]
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        try data.write(to: directory.appendingPathComponent("manifest.json"))
    }
}
