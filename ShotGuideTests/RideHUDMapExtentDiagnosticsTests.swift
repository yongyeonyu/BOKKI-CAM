// MACCAT1206: MapLibre has no Mac Catalyst slice, so these map tests run on iPhone and iPad only.
#if canImport(MapLibre)
import CoreLocation
import CameraUI
import enum CameraCore.RideHUDMapCameraPolicy
import MapLibre
import UIKit
import SwiftUI
import XCTest
@testable import ShotGuide

final class RideHUDMapExtentDiagnosticsTests: XCTestCase {
    @MainActor
    func testHUDINT1004PreCorrectionControlReportsRawZoomPointSizeMismatch() async throws {
        // Public, fixed San Francisco fixture. Never use a recorded/user GPS fix here.
        let center = CLLocationCoordinate2D(latitude: 37.7749, longitude: -122.4194)
        let speedMetersPerSecond = 0.0
        // Geometry conversion does not require remote tiles or the user's tile DB.
        let styleURL = try await Self.projectionStyleURL()
        defer { try? FileManager.default.removeItem(at: styleURL) }

        func mapCardSize(for canvas: CGSize) -> CGSize {
            RideHUDDashboardLayoutMetrics.baseSize(for: .map, in: canvas)
        }

        let screenSize = UIScreen.main.bounds.size
        let currentPortrait = CGSize(width: min(screenSize.width, screenSize.height),
                                     height: max(screenSize.width, screenSize.height))
        let currentLandscape = CGSize(width: currentPortrait.height, height: currentPortrait.width)
        // This iPhone 11-class logical screen size is an explicit representative assumption.
        // Runtime screen values below are actual only for the device running this test.
        let assumedIPhone11Portrait = CGSize(width: 414, height: 896)
        let assumedIPhone11Landscape = CGSize(width: 896, height: 414)
        let canvases: [(String, CGSize, String)] = [
            ("iPhone11-class-portrait-assumption", assumedIPhone11Portrait, "assumed 414x896pt"),
            ("iPhone11-class-landscape-assumption", assumedIPhone11Landscape, "assumed 896x414pt"),
            ("runtime-screen-derived-portrait", currentPortrait, "UIScreen.main.bounds normalized; proxy-size assumption"),
            ("runtime-screen-derived-landscape", currentLandscape, "UIScreen.main.bounds normalized; proxy-size assumption")
        ]

        // Production export uses a portrait 540pt canvas and the default map-card ratio.
        let exportCanvas = CGSize(width: 540, height: 960)
        let exportMapCard = mapCardSize(for: exportCanvas)
        let exportMapViewport = HUDMapFadeLayout.featureRenderSize(for: exportMapCard)

        let mapView = MLNMapView(frame: .zero, styleURL: styleURL)
        mapView.automaticallyAdjustsContentInset = false
        mapView.allowsScrolling = false
        mapView.allowsZooming = false
        mapView.allowsRotating = false
        mapView.allowsTilting = false
        mapView.showsCompassView = false
        mapView.showsLogoView = false
        mapView.showsAttributionButton = false
        mapView.prefetchesTiles = false
        mapView.minimumZoomLevel = RideHUDMapCameraPolicy.minimumZoomLevel
        mapView.maximumZoomLevel = RideHUDMapCameraPolicy.stationaryZoomLevel

        let rootView = UIView(frame: CGRect(origin: .zero, size: currentPortrait))
        let controller = UIViewController()
        controller.view = rootView
        let window = UIWindow(frame: rootView.bounds)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        rootView.addSubview(mapView)
        defer {
            mapView.delegate = nil
            window.isHidden = true
        }

        // Wait for the actual native map style before measuring projected corners.
        var styleLoaded = false
        for _ in 0..<80 {
            if mapView.style != nil { styleLoaded = true; break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertTrue(styleLoaded, "MapLibre style must load before camera extent sampling")
        guard styleLoaded else { return }

        var report = [
            "HUDINT1004 pre-correction raw-zoom control (not the production camera)",
            "fixture=public San Francisco; speed=0km/h; north-up; user GPS unused",
            "sizes are logical points; runtime device sizes come from UIScreen.main.bounds",
            "name | canvas/source | live map bounds | applied zoom | live projected span (m) | same-size snapshot max-corner delta (m) | same-aspect 540-wide span (m) | span ratio vs live"
        ]

        for (name, canvas, source) in canvases {
            let cardSize = mapCardSize(for: canvas)
            let expectedViewport = HUDMapFadeLayout.featureRenderSize(for: cardSize)
            rootView.frame = CGRect(origin: .zero, size: canvas)
            window.frame = rootView.bounds
            mapView.frame = CGRect(origin: .zero, size: expectedViewport)
            rootView.setNeedsLayout()
            rootView.layoutIfNeeded()
            mapView.setNeedsLayout()
            mapView.layoutIfNeeded()

            let liveBounds = mapView.bounds.size
            XCTAssertEqual(liveBounds.width, expectedViewport.width, accuracy: 0.1)
            XCTAssertEqual(liveBounds.height, expectedViewport.height, accuracy: 0.1)
            let zoom = RideHUDMapCameraPolicy.zoomLevel(
                speedMetersPerSecond: speedMetersPerSecond,
                viewportSize: liveBounds
            )
            mapView.setCenter(center, zoomLevel: zoom,
                              direction: RideHUDMapCameraPolicy.mapBearingDegrees,
                              animated: false, completionHandler: nil)
            try await Task.sleep(nanoseconds: 250_000_000)

            print("HUDINT1004 extent case=\(name);bounds=\(liveBounds);zoom=\(mapView.zoomLevel)")
            let liveCorners = liveCornerCoordinates(mapView: mapView)
            let liveSpan = projectedSpan(of: liveCorners)
            let sameSizeSnapshot = try await snapshotCorners(
                styleURL: styleURL, center: center, zoom: zoom, size: liveBounds
            )
            let parityDelta = maximumProjectedCornerDelta(liveCorners, sameSizeSnapshot)
            XCTAssertLessThanOrEqual(parityDelta, 2.0,
                "Equal logical size, center, zoom, and bearing should have matching projected corners")

            // Isolate absolute point-count impact: preserve the live viewport aspect and zoom,
            // but widen the snapshot to the production 540pt canvas width.
            let sameAspect540Size = CGSize(
                width: 540,
                height: 540 * liveBounds.height / max(liveBounds.width, 1)
            )
            let sameAspect540Corners = try await snapshotCorners(
                styleURL: styleURL, center: center, zoom: zoom, size: sameAspect540Size
            )
            let sameAspect540Span = projectedSpan(of: sameAspect540Corners)
            let spanRatio = sameAspect540Span.widthMeters / max(liveSpan.widthMeters, 1)

            report.append(String(format:
                "%@ | %@ | %.2fx%.2f | %.3f | %.2fx%.2f | %.3f | %.2fx%.2f | %.3f",
                name, source, liveBounds.width, liveBounds.height, zoom,
                liveSpan.widthMeters, liveSpan.heightMeters, parityDelta,
                sameAspect540Span.widthMeters, sameAspect540Span.heightMeters, spanRatio))
        }

        // One actual default portrait media map viewport from the export layout.
        let exportZoom = RideHUDMapCameraPolicy.zoomLevel(
            speedMetersPerSecond: speedMetersPerSecond,
            viewportSize: exportMapViewport
        )
        let exportCorners = try await snapshotCorners(
            styleURL: styleURL, center: center, zoom: exportZoom, size: exportMapViewport
        )
        let exportSpan = projectedSpan(of: exportCorners)
        report.append(String(format:
            "snapshot540 default portrait export | canvas540x960pt | size=%.2fx%.2f | zoom=%.3f | projected span=%.2fx%.2fm",
            exportMapViewport.width, exportMapViewport.height, exportZoom,
            exportSpan.widthMeters, exportSpan.heightMeters))

        report.append(String(format:
            "export code dimensions: canvas=%.0fx%.0fpt, map card=%.2fx%.2fpt, overhang viewport=%.2fx%.2fpt; map aspect is the existing 0.18 card ratio plus 0.4 overhang on each vertical side",
            exportCanvas.width, exportCanvas.height, exportMapCard.width, exportMapCard.height,
            exportMapViewport.width, exportMapViewport.height))
        let text = report.joined(separator: "\n")
        print(text)
        let attachment = XCTAttachment(string: text)
        attachment.name = "HUDINT1004-pre-correction-raw-zoom-control"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testHUDINT1004ProductionCameraSnapshotAndRadarShareProjectedExtentAcrossPointSizes() async throws {
        let styleURL = try await Self.projectionStyleURL()
        defer { try? FileManager.default.removeItem(at: styleURL) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        var measuredCardSize = CGSize.zero
        func surface(_ location: RideLocationSnapshot, cardSize: CGSize) -> AnyView {
            AnyView(RacingHUDMapSurface(location: location, track: [], forceRadar: false,
                layoutAccessibilityValue: nil)
                .background {
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { measuredCardSize = proxy.size }
                            .onChange(of: proxy.size) { _, size in measuredCardSize = size }
                    }
                }
                .frame(width: cardSize.width, height: cardSize.height).ignoresSafeArea())
        }
        let initial = RideLocationSnapshot(latitude: 37.7749, longitude: -122.4194,
            speedMetersPerSecond: 0, altitude: 10, horizontalAccuracy: 4, verticalAccuracy: 4,
            courseDegrees: 90, isFullAccuracy: true, timestamp: Date())
        let host = UIHostingController(rootView: surface(initial, cardSize: CGSize(width: 320, height: 160)))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previousKeyWindow?.makeKeyAndVisible() }
        func findMap(_ view: UIView) -> MLNMapView? {
            if let map = view as? MLNMapView { return map }
            return view.subviews.lazy.compactMap { findMap($0) }.first
        }
        var report = ["HUDINT1004 corrected native geometry; public fixture; source-free projection style",
                      "speed km/h | actual bounds pt | renderer zoom | span meters | snapshot corner delta meters | radar delta points"]
        // Include a larger viewport followed by a smaller one to detect SDK zoom-bound clamping.
        let widths: [CGFloat] = [320, 440, 540, 880, 320]
        for kmh in [0.0, 25, 100] {
            var referenceSpan: ProjectedSpan?
            for width in widths {
                let cardSize = CGSize(width: width, height: width / 2)
                let size = HUDMapFadeLayout.featureRenderSize(for: cardSize)
                let center = CLLocationCoordinate2D(latitude: 37.7749, longitude: -122.4194)
                let location = RideLocationSnapshot(latitude: center.latitude, longitude: center.longitude,
                    speedMetersPerSecond: kmh / 3.6, altitude: 10, horizontalAccuracy: 4,
                    verticalAccuracy: 4, courseDegrees: 90, isFullAccuracy: true, timestamp: Date())
                window.frame = CGRect(origin: .zero, size: cardSize)
                host.rootView = surface(location, cardSize: cardSize)
                host.view.frame = window.bounds
                window.layoutIfNeeded(); host.view.layoutIfNeeded()
                var currentMap: MLNMapView?
                for _ in 0..<60 {
                    try await Task.sleep(nanoseconds: 100_000_000)
                    currentMap = findMap(host.view)
                    if let map = currentMap, map.style != nil,
                       abs(map.bounds.width - size.width) < 0.1,
                       abs(map.bounds.height - size.height) < 0.1,
                       abs(map.zoomLevel - RacingHUDMapStyle.zoomLevel(
                           speedMetersPerSecond: location.speedMetersPerSecond, viewportSize: size)) < 0.0001,
                       abs(map.centerCoordinate.latitude - center.latitude) < 0.000001 { break }
                }
                let map = try XCTUnwrap(currentMap)
                XCTAssertEqual(measuredCardSize.width, cardSize.width, accuracy: 0.001,
                               "The actual surface must respect the requested card width")
                XCTAssertEqual(measuredCardSize.height, cardSize.height, accuracy: 0.001)
                // IP11V1013A: UIKit/MapLibre geometry is quantized at native pixels.
                let pixelTolerance = 1 / UIScreen.main.scale + 0.001
                let requestedRenderSize = HUDMapFadeLayout.featureRenderSize(for: measuredCardSize)
                XCTAssertEqual(map.bounds.width, requestedRenderSize.width, accuracy: pixelTolerance)
                XCTAssertEqual(map.bounds.height, requestedRenderSize.height, accuracy: pixelTolerance)
                XCTAssertEqual(map.minimumZoomLevel,
                    RideHUDMapCameraPolicy.rendererZoomLevel(logicalZoomLevel:
                        RideHUDMapCameraPolicy.minimumZoomLevel, viewportSize: map.bounds.size), accuracy: 0.0001)
                XCTAssertEqual(map.maximumZoomLevel,
                    RideHUDMapCameraPolicy.rendererZoomLevel(logicalZoomLevel:
                        RideHUDMapCameraPolicy.stationaryZoomLevel, viewportSize: map.bounds.size), accuracy: 0.0001)
                let state = RideTelemetryState(timestamp: location.timestamp,
                    latitude: location.latitude, longitude: location.longitude,
                    speedMetersPerSecond: location.speedMetersPerSecond, altitudeMeters: 10,
                    horizontalAccuracy: 4, courseDegrees: 90, distanceMeters: 0,
                    gradePercent: 0, elapsedSeconds: 0)
                let options = RideHUDMapSnapshotProvider.snapshotOptions(state: state,
                    size: measuredCardSize, styleURL: styleURL)
                // IP11V1013A: MLNMapView rounds to the device's pixel grid;
                // snapshot options have logical points and a separate raster scale.
                XCTAssertEqual(options.size.width, map.bounds.width, accuracy: pixelTolerance)
                XCTAssertEqual(options.size.height, map.bounds.height, accuracy: pixelTolerance)
                XCTAssertEqual(options.scale, 1)
                XCTAssertEqual(map.zoomLevel, options.zoomLevel, accuracy: 0.0001)
                XCTAssertEqual(map.direction, 0, accuracy: 0.0001)
                XCTAssertEqual(map.centerCoordinate.latitude, center.latitude, accuracy: 0.000001)
                XCTAssertEqual(map.centerCoordinate.longitude, center.longitude, accuracy: 0.000001)
                let liveCorners = liveCornerCoordinates(mapView: map)
                let span = projectedSpan(of: liveCorners)
                let snapshot = try await snapshotCorners(options: options)
                let cornerDelta = maximumProjectedCornerDelta(liveCorners, snapshot)
                // IP11V1013A: express native pixel quantization in map meters;
                // a fixed 10cm limit becomes subpixel at higher map speeds.
                let metersPerPoint = max(span.widthMeters / map.bounds.width,
                                         span.heightMeters / map.bounds.height)
                let projectedPixelTolerance = max(0.1, pixelTolerance * metersPerPoint + 0.001)
                XCTAssertLessThan(cornerDelta, projectedPixelTolerance)
                if let referenceSpan {
                    XCTAssertEqual(span.widthMeters, referenceSpan.widthMeters, accuracy: projectedPixelTolerance)
                    XCTAssertEqual(span.heightMeters, referenceSpan.heightMeters, accuracy: projectedPixelTolerance)
                } else { referenceSpan = span }

                let probe = CLLocationCoordinate2D(latitude: center.latitude + 0.00002,
                                                   longitude: center.longitude + 0.00002)
                let point = map.convert(probe, toPointTo: map)
                let logicalZoom = RideHUDMapCameraPolicy.zoomLevel(
                    speedMetersPerSecond: location.speedMetersPerSecond, viewportSize: map.bounds.size)
                let radar = try XCTUnwrap(RideHUDMapCameraPolicy.routeOffset(
                    latitude: probe.latitude, longitude: probe.longitude,
                    centerLatitude: center.latitude, centerLongitude: center.longitude,
                    zoomLevel: logicalZoom, viewportSize: map.bounds.size))
                let radarDelta = hypot(point.x - map.bounds.midX - radar.x,
                                       point.y - map.bounds.midY - radar.y)
                XCTAssertLessThan(radarDelta, pixelTolerance)
                report.append(String(format: "%.0f | %.0fx%.0f | %.4f | %.3fx%.3f | %.6f | %.6f",
                    kmh, map.bounds.width, map.bounds.height, map.zoomLevel,
                    span.widthMeters, span.heightMeters, cornerDelta, radarDelta))
            }
        }
        let text = report.joined(separator: "\n")
        print(text)
        let attachment = XCTAttachment(string: text)
        attachment.name = "HUDINT1004-corrected-production-native-geometry"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testHUDGAP1004CrossAspectCameraAndSnapshotMatchTheirOwnViewport() async throws {
        let styleURL = try await Self.projectionStyleURL()
        defer { try? FileManager.default.removeItem(at: styleURL) }

        let screenSize = UIScreen.main.bounds.size
        let portraitCanvas = CGSize(width: min(screenSize.width, screenSize.height),
                                    height: max(screenSize.width, screenSize.height))
        let previewCardSize = RideHUDDashboardLayoutMetrics.baseSize(for: .map, in: portraitCanvas)
        let mediaCanvasSize = CGSize(width: 1920, height: 1080)
        let mediaCardSize = RideHUDDashboardLayoutMetrics.baseSize(for: .map, in: mediaCanvasSize)
        let center = CLLocationCoordinate2D(latitude: 37.7749, longitude: -122.4194)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        var measuredPreviewCardSize = CGSize.zero
        func surface(_ location: RideLocationSnapshot, cardSize: CGSize) -> AnyView {
            AnyView(RacingHUDMapSurface(location: location, track: [], forceRadar: false,
                layoutAccessibilityValue: nil)
                .background {
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { measuredPreviewCardSize = proxy.size }
                            .onChange(of: proxy.size) { _, size in measuredPreviewCardSize = size }
                    }
                }
                .frame(width: cardSize.width, height: cardSize.height).ignoresSafeArea())
        }
        func location(speedKmh: Double) -> RideLocationSnapshot {
            RideLocationSnapshot(latitude: center.latitude, longitude: center.longitude,
                speedMetersPerSecond: speedKmh / 3.6, altitude: 10, horizontalAccuracy: 4,
                verticalAccuracy: 4, courseDegrees: 90, isFullAccuracy: true, timestamp: Date())
        }
        let host = UIHostingController(rootView: surface(location(speedKmh: 0), cardSize: previewCardSize))
        // HUDGAP1004: keep both native views under a regular parent rather
        // than inserting a UIKit subview into SwiftUI's managed hierarchy.
        let container = UIViewController()
        container.addChild(host)
        container.view.addSubview(host.view)
        host.didMove(toParent: container)
        window.rootViewController = container
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previousKeyWindow?.makeKeyAndVisible() }

        func findMap(_ view: UIView) -> MLNMapView? {
            if let map = view as? MLNMapView { return map }
            return view.subviews.lazy.compactMap { findMap($0) }.first
        }
        host.view.frame = window.bounds
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()
        var liveMap: MLNMapView?
        for _ in 0..<60 {
            try await Task.sleep(nanoseconds: 100_000_000)
            liveMap = findMap(host.view)
            if liveMap != nil, measuredPreviewCardSize.width > 0 { break }
        }
        let previewMap = try XCTUnwrap(liveMap)
        // Swap the production surface's bundled remote style for this test's local,
        // source-free projection style before collecting native geometry.
        previewMap.styleURL = styleURL
        var projectionStyleReady = false
        for _ in 0..<60 {
            try await Task.sleep(nanoseconds: 100_000_000)
            if previewMap.styleURL == styleURL, previewMap.style != nil {
                projectionStyleReady = true
                break
            }
        }
        XCTAssertTrue(projectionStyleReady, "Hosted production map must load the local source-free test style")
        guard projectionStyleReady else { return }

        let mediaViewportForLayout = HUDMapFadeLayout.featureRenderSize(for: mediaCardSize)
        let mediaMap = MLNMapView(frame: CGRect(origin: .zero, size: mediaViewportForLayout),
                                  styleURL: styleURL)
        mediaMap.automaticallyAdjustsContentInset = false
        mediaMap.allowsScrolling = false
        mediaMap.allowsZooming = false
        mediaMap.allowsRotating = false
        mediaMap.allowsTilting = false
        mediaMap.showsCompassView = false
        mediaMap.showsLogoView = false
        mediaMap.showsAttributionButton = false
        mediaMap.prefetchesTiles = false
        container.view.addSubview(mediaMap)
        container.view.setNeedsLayout()
        container.view.layoutIfNeeded()
        mediaMap.layoutIfNeeded()
        var mediaStyleReady = false
        for _ in 0..<60 {
            try await Task.sleep(nanoseconds: 100_000_000)
            if mediaMap.styleURL == styleURL, mediaMap.style != nil {
                mediaStyleReady = true
                break
            }
        }
        XCTAssertTrue(mediaStyleReady, "Media-shape native map must load the local source-free test style")
        guard mediaStyleReady else { return }

        var report = [
            "HUDGAP1004 cross-aspect; public San Francisco fixture center=37.7749,-122.4194; north=0; user GPS unused; source-free MapLibre style",
            String(format: "preview shape: runtime-screen-derived portrait canvas %.2fx%.2fpt (representative only; not an actual Dashboard proxy)",
                   portraitCanvas.width, portraitCanvas.height),
            String(format: "hosted production preview card request %.2fx%.2fpt; measured card/bounds recorded per speed", 
                   previewCardSize.width, previewCardSize.height),
            String(format: "media shape: assumed landscape FHD %.0fx%.0fpt canvas; production map card %.2fx%.2fpt; render viewport %.2fx%.2fpt",
                   mediaCanvasSize.width, mediaCanvasSize.height, mediaCardSize.width, mediaCardSize.height,
                   mediaViewportForLayout.width, mediaViewportForLayout.height),
            "speed km/h | preview bounds/zoom | media options/native bounds/zoom | preview W×H m | media W×H m | measured W/H ratio | predicted W/H ratio | preview/media snapshot corner delta m"
        ]

        for speedKmh in [0.0, 10, 25, 50, 100] {
            let currentLocation = location(speedKmh: speedKmh)
            host.rootView = surface(currentLocation, cardSize: previewCardSize)
            host.view.frame = window.bounds
            window.layoutIfNeeded()
            host.view.layoutIfNeeded()

            var previewReady = false
            for _ in 0..<60 {
                try await Task.sleep(nanoseconds: 100_000_000)
                if measuredPreviewCardSize.width > 0,
                   previewMap.style != nil,
                   abs(previewMap.bounds.width - HUDMapFadeLayout.featureRenderSize(for: measuredPreviewCardSize).width) < 0.1,
                   abs(previewMap.bounds.height - HUDMapFadeLayout.featureRenderSize(for: measuredPreviewCardSize).height) < 0.1,
                   previewMap.styleURL == styleURL,
                   abs(previewMap.zoomLevel - RacingHUDMapStyle.zoomLevel(
                    speedMetersPerSecond: currentLocation.speedMetersPerSecond,
                    viewportSize: previewMap.bounds.size)) < 0.0001,
                   abs(previewMap.centerCoordinate.latitude - center.latitude) < 0.000001,
                   abs(previewMap.centerCoordinate.longitude - center.longitude) < 0.000001 {
                    previewReady = true
                    break
                }
            }
            XCTAssertTrue(previewReady, "Hosted preview native map should settle for speed \(speedKmh) km/h")
            XCTAssertEqual(measuredPreviewCardSize.width, previewCardSize.width, accuracy: 0.01)
            XCTAssertEqual(measuredPreviewCardSize.height, previewCardSize.height, accuracy: 0.01)
            let previewBounds = previewMap.bounds.size

            let state = RideTelemetryState(timestamp: currentLocation.timestamp,
                latitude: center.latitude, longitude: center.longitude,
                speedMetersPerSecond: currentLocation.speedMetersPerSecond, altitudeMeters: 10,
                horizontalAccuracy: 4, courseDegrees: 90, distanceMeters: 0,
                gradePercent: 0, elapsedSeconds: 0)
            let previewOptions = RideHUDMapSnapshotProvider.snapshotOptions(
                state: state, size: measuredPreviewCardSize, styleURL: styleURL)
            let mediaOptions = RideHUDMapSnapshotProvider.snapshotOptions(
                state: state, size: mediaCardSize, styleURL: styleURL)
            XCTAssertEqual(previewOptions.size, previewBounds)
            XCTAssertEqual(mediaOptions.size, mediaViewportForLayout)
            XCTAssertEqual(previewOptions.zoomLevel, previewMap.zoomLevel, accuracy: 0.0001)
            XCTAssertEqual(previewMap.direction, RideHUDMapCameraPolicy.mapBearingDegrees, accuracy: 0.0001)

            let previewLiveCorners = liveCornerCoordinates(mapView: previewMap)
            let previewSnapshot = try await snapshotCorners(options: previewOptions)
            let previewCornerDelta = maximumProjectedCornerDelta(previewLiveCorners, previewSnapshot)
            XCTAssertLessThan(previewCornerDelta, 0.1,
                "Preview snapshot must match its own measured production surface viewport")
            let previewSpan = projectedSpan(of: previewLiveCorners)

            XCTAssertEqual(mediaMap.bounds.size, mediaOptions.size)
            if mediaMap.styleURL != styleURL { mediaMap.styleURL = styleURL }
            mediaMap.setCenter(center, zoomLevel: mediaOptions.zoomLevel,
                               direction: RideHUDMapCameraPolicy.mapBearingDegrees,
                               animated: false, completionHandler: nil)
            var mediaReady = false
            for _ in 0..<60 {
                try await Task.sleep(nanoseconds: 100_000_000)
                if mediaMap.styleURL == styleURL, mediaMap.style != nil,
                   abs(mediaMap.zoomLevel - mediaOptions.zoomLevel) < 0.0001,
                   abs(mediaMap.centerCoordinate.latitude - center.latitude) < 0.000001,
                   abs(mediaMap.centerCoordinate.longitude - center.longitude) < 0.000001 {
                    mediaReady = true
                    break
                }
            }
            XCTAssertTrue(mediaReady, "Media-shape native map should settle for speed \(speedKmh) km/h")
            XCTAssertEqual(mediaMap.direction, RideHUDMapCameraPolicy.mapBearingDegrees, accuracy: 0.0001)
            let mediaLiveCorners = liveCornerCoordinates(mapView: mediaMap)
            let mediaSnapshot = try await snapshotCorners(options: mediaOptions)
            let mediaCornerDelta = maximumProjectedCornerDelta(mediaLiveCorners, mediaSnapshot)
            XCTAssertLessThan(mediaCornerDelta, 0.1,
                "Landscape media snapshot must match its own native viewport")
            let mediaSpan = projectedSpan(of: mediaLiveCorners)

            let measuredWidthRatio = mediaSpan.widthMeters / max(previewSpan.widthMeters, 1)
            let measuredHeightRatio = mediaSpan.heightMeters / max(previewSpan.heightMeters, 1)
            let predictedWidthRatio = Double(mediaOptions.size.width / previewBounds.width)
                * pow(2, previewMap.zoomLevel - mediaMap.zoomLevel)
            let predictedHeightRatio = Double(mediaOptions.size.height / previewBounds.height)
                * pow(2, previewMap.zoomLevel - mediaMap.zoomLevel)
            XCTAssertEqual(measuredWidthRatio, predictedWidthRatio,
                           accuracy: max(0.02, abs(predictedWidthRatio) * 0.01))
            XCTAssertEqual(measuredHeightRatio, predictedHeightRatio,
                           accuracy: max(0.02, abs(predictedHeightRatio) * 0.01))

            report.append(String(format:
                "%.0f | %.2fx%.2f / %.5f | %.2fx%.2f / %.2fx%.2f / %.5f | %.2fx%.2f | %.2fx%.2f | %.4f/%.4f | %.4f/%.4f | %.5f/%.5f",
                speedKmh, previewBounds.width, previewBounds.height, previewMap.zoomLevel,
                mediaOptions.size.width, mediaOptions.size.height,
                mediaMap.bounds.width, mediaMap.bounds.height, mediaMap.zoomLevel,
                previewSpan.widthMeters, previewSpan.heightMeters,
                mediaSpan.widthMeters, mediaSpan.heightMeters,
                measuredWidthRatio, measuredHeightRatio,
                predictedWidthRatio, predictedHeightRatio,
                previewCornerDelta, mediaCornerDelta))
        }

        let text = report.joined(separator: "\n")
        print(text)
        let attachment = XCTAttachment(string: text)
        attachment.name = "HUDGAP1004-cross-aspect-preview-vs-landscape-media"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private static func projectionStyleURL() async throws -> URL {
        try await Task.detached {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("HUDINT1004-" + UUID().uuidString + ".json")
            let json = #"{"version":8,"sources":{},"layers":[{"id":"background","type":"background","paint":{"background-color":"black"}}]}"#
            try Data(json.utf8).write(to: url, options: .atomic)
            return url
        }.value
    }

    @MainActor
    private func snapshotCorners(
        styleURL: URL,
        center: CLLocationCoordinate2D,
        zoom: Double,
        size: CGSize
    ) async throws -> [CLLocationCoordinate2D] {
        let camera = MLNMapCamera(lookingAtCenter: center, altitude: 100, pitch: 0, heading: 0)
        let options = MLNMapSnapshotOptions(styleURL: styleURL, camera: camera, size: size)
        options.zoomLevel = zoom
        options.scale = 1
        options.showsLogo = false
        options.showsAttribution = false
        return try await snapshotCorners(options: options)
    }

    @MainActor
    private func snapshotCorners(options: MLNMapSnapshotOptions) async throws -> [CLLocationCoordinate2D] {
        let size = options.size
        let snapshotter = MLNMapSnapshotter(options: options)
        return try await withCheckedThrowingContinuation { continuation in
            snapshotter.start(overlayHandler: { _ in }, completionHandler: { [snapshotter] snapshot, error in
                _ = snapshotter
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let snapshot else {
                    continuation.resume(throwing: NSError(domain: "HUDINT1004", code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Snapshot returned no image or error"]))
                    return
                }
                continuation.resume(returning: Self.cornerCoordinates(
                    coordinateAtPoint: { snapshot.coordinate(for: $0) },
                    size: size
                ))
            })
        }
    }

    private func liveCornerCoordinates(mapView: MLNMapView) -> [CLLocationCoordinate2D] {
        Self.cornerCoordinates(
            coordinateAtPoint: { mapView.convert($0, toCoordinateFrom: mapView) },
            size: mapView.bounds.size
        )
    }

    private static func cornerCoordinates(
        coordinateAtPoint: (CGPoint) -> CLLocationCoordinate2D,
        size: CGSize
    ) -> [CLLocationCoordinate2D] {
        [
            CGPoint(x: 0, y: 0),
            CGPoint(x: size.width, y: 0),
            CGPoint(x: 0, y: size.height),
            CGPoint(x: size.width, y: size.height)
        ].map(coordinateAtPoint)
    }

    private struct ProjectedSpan {
        let widthMeters: Double
        let heightMeters: Double
    }

    private func projectedSpan(of coordinates: [CLLocationCoordinate2D]) -> ProjectedSpan {
        let projected = coordinates.map(projectToWebMercatorMeters)
        return ProjectedSpan(
            widthMeters: hypot(projected[1].x - projected[0].x, projected[1].y - projected[0].y),
            heightMeters: hypot(projected[2].x - projected[0].x, projected[2].y - projected[0].y)
        )
    }

    private func maximumProjectedCornerDelta(
        _ lhs: [CLLocationCoordinate2D],
        _ rhs: [CLLocationCoordinate2D]
    ) -> Double {
        zip(lhs, rhs).map { left, right in
            let a = projectToWebMercatorMeters(left)
            let b = projectToWebMercatorMeters(right)
            return hypot(a.x - b.x, a.y - b.y)
        }.max() ?? .infinity
    }

    private func projectToWebMercatorMeters(_ coordinate: CLLocationCoordinate2D) -> (x: Double, y: Double) {
        let latitude = min(max(coordinate.latitude, -85.05112878), 85.05112878) * .pi / 180
        let x = 6_378_137.0 * coordinate.longitude * .pi / 180
        let y = 6_378_137.0 * log(tan(.pi / 4 + latitude / 2))
        return (x, y)
    }
}

#endif
