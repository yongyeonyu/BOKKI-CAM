import Foundation
import enum CameraCore.RideHUDMapCameraPolicy
import CameraUI
import UIKit
import XCTest
@testable import ShotGuide

final class RideHUDMapSnapshotProviderTests: XCTestCase {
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
                RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: state.speedMetersPerSecond), accuracy: 1e-10)
            XCTAssertEqual(options.camera.heading, 0)
            XCTAssertEqual(options.camera.centerCoordinate.latitude, state.latitude)
            XCTAssertEqual(options.camera.centerCoordinate.longitude, state.longitude)
            XCTAssertEqual(options.size, CGSize(width: 320, height: 360))
            print("HUDSPD1003 saved speed_kmh=\(kmh) zoom=\(options.zoomLevel) north=\(options.camera.heading)")
        }
    }

    func testHUDSPD1003SavedCompassStaysNorthWhilePositionArrowTurns() throws {
        let size = CGSize(width: 320, height: 200)
        let renderSize = HUDMapFadeLayout.renderSize(for: size)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        let source = try XCTUnwrap(UIGraphicsImageRenderer(size: renderSize, format: format).image { _ in }.cgImage)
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
        // Footer compass pixels are unchanged; center course glyph pixels differ.
        var compassDifferences = 0, markerDifferences = 0
        for y in 0..<north.0.height {
            for x in 0..<north.0.width {
                let offset = (y * north.0.width + x) * 4
                let changed = north.1[offset..<(offset + 4)] != east.1[offset..<(offset + 4)]
                if x < 40 && changed { compassDifferences += 1 }
                if (135..<185).contains(x) && (150..<220).contains(y) && changed { markerDifferences += 1 }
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
        let output = try XCTUnwrap(cached.value(atMediaSeconds: 0))
        XCTAssertNotNil(snapshots.value(atMediaSeconds: 0))
        XCTAssertEqual(output.width, 320); XCTAssertEqual(output.height, 360)
        var rgba = [UInt8](repeating: 0, count: output.width * output.height * 4)
        let context = try XCTUnwrap(CGContext(data: &rgba, width: output.width, height: output.height,
            bitsPerComponent: 8, bytesPerRow: output.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(output, in: CGRect(x: 0, y: 0, width: output.width, height: output.height))
        var clear = 0; var features = 0
        for y in 20..<70 {
            for x in 0..<output.width {
                let offset = (y * output.width + x) * 4
                if rgba[offset + 3] == 0 { clear += 1 }
                if rgba[offset + 3] > 40 { features += 1 }
            }
        }
        print("HUDFADE03A real snapshot overhang: clear=\(clear), features=\(features)")
        XCTAssertGreaterThan(clear, 50, "Native snapshot must preserve transparent space above the dim")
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
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        let source = UIGraphicsImageRenderer(size: renderSize, format: format).image {
            UIColor.cyan.setFill()
            $0.fill(CGRect(x: 10, y: 0, width: 3, height: renderSize.height))
        }
        let state = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0), latitude: 0, longitude: 0,
            speedMetersPerSecond: 3, altitudeMeters: 1, horizontalAccuracy: 1, courseDegrees: 0,
            distanceMeters: 10, gradePercent: 0, elapsedSeconds: 1)
        let output = try RideHUDMapSnapshotProvider.decorate(try XCTUnwrap(source.cgImage), state: state, size: cardSize)
        XCTAssertEqual(output.width, 320)
        XCTAssertEqual(output.height, 360)
        var rgba = [UInt8](repeating: 0, count: output.width * output.height * 4)
        let context = try XCTUnwrap(CGContext(data: &rgba, width: output.width, height: output.height,
            bitsPerComponent: 8, bytesPerRow: output.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(output, in: CGRect(origin: .zero, size: renderSize))
        func alpha(_ x: Int, _ y: Int) -> Int { Int(rgba[(y * output.width + x) * 4 + 3]) }
        // The cyan road is visible above the logical card, while its dark background is clear.
        XCTAssertGreaterThan(alpha(11, 40), 90)
        XCTAssertEqual(alpha(40, 40), 0)
        XCTAssertTrue((110...145).contains(alpha(40, 160)), "Dim at 40% must be half opacity")
        XCTAssertGreaterThanOrEqual(alpha(40, 240), 250, "Dim reaches full opacity at 80%")
        XCTAssertEqual(alpha(40, 310), 0, "Bottom overscan must not extend the background")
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
        XCTAssertEqual(composedAlpha(40, Int(cardFrame.minY - cardFrame.height * 0.2)), 0)
        XCTAssertGreaterThanOrEqual(composedAlpha(40, Int(cardFrame.minY + cardFrame.height * 0.8)), 250)
        XCTAssertEqual(composedAlpha(11, Int(cardFrame.maxY + 10)), 0)
        let dashboardAttachment = XCTAttachment(image: dashboard)
        dashboardAttachment.name = "HUDFADE03A-saved-dashboard-map"
        dashboardAttachment.lifetime = .keepAlways; add(dashboardAttachment)
    }

    func testMAPHUD1001MapMaskFadesGraduallyIntoOpaqueBody() throws {
        let mask = try XCTUnwrap(RideHUDMapSnapshotProvider.makeMapMask(size: CGSize(width: 8, height: 200)))
        let data = try XCTUnwrap(mask.dataProvider?.data)
        let bytes = try XCTUnwrap(CFDataGetBytePtr(data))
        let levels = [0, 40, 80, 120, 160].map { Int(bytes[$0 * mask.bytesPerRow + 4]) }
        print("HUDFADE03A alpha rows 0/40/80/120/160: \(levels)")
        XCTAssertLessThan(levels[0], 10)
        XCTAssertTrue((25...65).contains(levels[1]))
        XCTAssertTrue((110...145).contains(levels[2]))
        XCTAssertTrue((200...240).contains(levels[3]))
        XCTAssertGreaterThanOrEqual(levels[4], 250)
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
            "version": 4,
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
