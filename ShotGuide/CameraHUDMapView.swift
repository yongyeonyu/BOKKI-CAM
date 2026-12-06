import CoreLocation
import enum CameraCore.RideHUDMapCameraPolicy
import enum CameraCore.RideHUDMapDirectionPolicy
import enum CameraCore.RideHUDMapOrientation
import CameraUI
#if canImport(MapLibre)
@preconcurrency import MapLibre
#endif
import SwiftUI
import UIKit

enum RacingHUDMapStyle {
    static let resourceName = "RacingHUDMapStyle"
    static let attribution = "© OpenFreeMap · © OpenMapTiles · © OpenStreetMap"
    static let dimColor = UIColor(red: 3 / 255, green: 11 / 255, blue: 25 / 255, alpha: 1)

    static func data(bundle: Bundle = .main) -> Data? {
        guard let url = bundle.url(forResource: resourceName, withExtension: "json") else {
            return nil
        }
        return try? Data(contentsOf: url)
    }

    static func json(bundle: Bundle = .main) -> String? {
        data(bundle: bundle).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func isValid(_ data: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["version"] as? Int == 8,
              let sources = object["sources"] as? [String: Any],
              let source = sources["openmaptiles"] as? [String: Any],
              source["url"] as? String == "https://tiles.openfreemap.org/planet",
              let sourceAttribution = source["attribution"] as? String,
              sourceAttribution.contains("OpenFreeMap"),
              sourceAttribution.contains("OpenMapTiles"),
              sourceAttribution.contains("OpenStreetMap"),
              let layers = object["layers"] as? [[String: Any]] else { return false }
        let identifiers = Set(layers.compactMap { $0["id"] as? String })
        return identifiers.isSuperset(of: [
            "background", "water", "building", "road-casing", "road", "road-label"
        ])
    }

    // HUDPOS1004: keep the existing map instance/tiles while dragging between docks.
#if canImport(MapLibre)
    static func apply(placement: HUDMapFadeLayout.Placement, backgroundEnabled: Bool = true, to style: MLNStyle) {
        for identifier in ["background", "water", "landuse", "building", "road-label"] {
            style.layer(withIdentifier: identifier)?.isVisible = backgroundEnabled && placement.hasBackground
        }
    }
#endif

    static func zoomLevel(speedMetersPerSecond: Double?) -> Double {
        RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: speedMetersPerSecond)
    }

    static func zoomLevel(speedMetersPerSecond: Double?, viewportSize: CGSize) -> Double {
        // HUDINT1004: logical coverage is independent of live/export point counts.
        RideHUDMapCameraPolicy.rendererZoomLevel(
            logicalZoomLevel: RideHUDMapCameraPolicy.zoomLevel(
                speedMetersPerSecond: speedMetersPerSecond, viewportSize: viewportSize),
            viewportSize: viewportSize
        )
    }

    // HUDSPD1003: use the same filtered GPS speed as the recorded HUD, while
    // keeping the current geographic fix directly beneath the position marker.
    static func mapLocation(_ location: RideLocationSnapshot?, telemetry: RideTelemetryState?) -> RideLocationSnapshot? {
        guard let location else { return nil }
        guard let telemetry, telemetry.timestamp == location.timestamp else { return location }
        return RideLocationSnapshot(latitude: location.latitude, longitude: location.longitude,
            speedMetersPerSecond: telemetry.speedMetersPerSecond, altitude: location.altitude,
            horizontalAccuracy: location.horizontalAccuracy, verticalAccuracy: location.verticalAccuracy,
            courseDegrees: location.courseDegrees, isFullAccuracy: location.isFullAccuracy,
            timestamp: location.timestamp, headingDegrees: telemetry.headingDegrees ?? location.headingDegrees)
    }
}

struct RacingHUDMapSurface: View {
    let location: RideLocationSnapshot?
    let track: [RideCoordinate]
    let forceRadar: Bool
    let layoutAccessibilityValue: String?
    var placement: HUDMapFadeLayout.Placement = .bottom
    var orientation: RideHUDMapOrientation = .northUp
    var backgroundEnabled: Bool = true

    @State private var mapAvailable = true

    var body: some View {
        ZStack {
            if location != nil {
                GeometryReader { proxy in
                    let renderSize = HUDMapFadeLayout.renderSize(for: proxy.size)
                    let featureSize = HUDMapFadeLayout.featureRenderSize(for: proxy.size)
                    ZStack {
                        // HUDDIM1009: dimming shares the map's expanded surround.
                        if backgroundEnabled && placement.hasBackground {
                            Color(uiColor: RacingHUDMapStyle.dimColor)
                                .mask(fade(HUDMapFadeLayout.backgroundStops(for: placement)))
                                .mask(horizontalFade(HUDMapFadeLayout.horizontalBackgroundStops))
                        }
                        Group {
                            if forceRadar || !mapAvailable {
                                RacingHUDRadar(location: location, track: track, bearingDegrees: bearingDegrees)
                            } else {
                                #if canImport(MapLibre)
                                RacingHUDVectorMap(
                                    location: location,
                                    track: track,
                                    placement: placement,
                                    backgroundEnabled: backgroundEnabled,
                                    orientation: orientation,
                                    bearingDegrees: bearingDegrees,
                                    onAvailabilityChange: { mapAvailable = $0 }
                                )
                                #else
                                RacingHUDRadar(location: location, track: track, bearingDegrees: bearingDegrees)
                                #endif
                            }
                        }
                        .frame(width: featureSize.width, height: featureSize.height)
                        .mask(fade(HUDMapFadeLayout.featureStops(for: placement)))
                        .mask(horizontalFade(HUDMapFadeLayout.horizontalStops))
                    }
                    .frame(width: renderSize.width, height: renderSize.height)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    .allowsHitTesting(false)
                }
            }

            if location != nil {
                Image(systemName: "location.north.fill")
                    .font(.system(size: 31, weight: .bold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, BokkiColors.accent.color)
                    .shadow(color: .black.opacity(0.92), radius: 3)
                    .rotationEffect(.degrees(RideHUDMapDirectionPolicy.markerRotationDegrees(
                        courseDegrees: location?.courseDegrees, headingDegrees: location?.headingDegrees,
                        speedMetersPerSecond: location?.speedMetersPerSecond, bearingDegrees: bearingDegrees
                    )))
                    .offset(y: 7)
                    .accessibilityHidden(true)
            }

            if location == nil {
                Text("Waiting for GPS")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.52), in: Capsule())
            }
        }
        // HUDINT1004: decoration must not widen the map's measured viewport.
        // A footer inside the ZStack imposed its intrinsic width on small cards.
        .overlay(alignment: .bottom) {
            HStack(alignment: .bottom, spacing: 8) {
                VStack(spacing: 1) {
                    Text("N")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                    Image(systemName: "location.north.fill")
                        .font(.system(size: 11, weight: .bold))
                        .rotationEffect(.degrees(RideHUDMapDirectionPolicy.northRotationDegrees(
                            bearingDegrees: bearingDegrees)))
                }
                .frame(width: 26)

                if !forceRadar, mapAvailable {
                    Text(RacingHUDMapStyle.attribution)
                        .font(.system(size: 7.5, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                } else {
                    Text("GPS radar")
                        .font(.system(size: 8, weight: .semibold))
                }

                Spacer(minLength: 4)
                Text(headingText)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
            }
            .foregroundStyle(.white)
            .shadow(color: .black, radius: 2)
            .padding(.horizontal, 7)
            .padding(.bottom, 5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("shotguide.ride.hud.map")
        .accessibilityLabel(forceRadar || !mapAvailable ? "GPS radar map" : "OpenFreeMap driving map")
        .accessibilityValue((layoutAccessibilityValue ?? (location == nil ? "Waiting for GPS" : headingText)) + "; map placement: " + placement.rawValue + "; map orientation: " + orientation.rawValue + "; map background: " + (backgroundEnabled ? "On" : "Off"))
    }

    private func fade(_ stops: [HUDMapFadeLayout.Stop]) -> LinearGradient {
        LinearGradient(stops: stops.map {
            .init(color: .black.opacity(Double($0.alpha)), location: $0.location)
        }, startPoint: .top, endPoint: .bottom)
    }

    private func horizontalFade(_ stops: [HUDMapFadeLayout.Stop]) -> LinearGradient {
        LinearGradient(stops: stops.map {
            .init(color: .black.opacity(Double($0.alpha)), location: $0.location)
        }, startPoint: .leading, endPoint: .trailing)
    }

    private var headingText: String {
        RideHUDMapCameraPolicy.headingText(courseDegrees: location == nil ? nil :
            RideHUDMapDirectionPolicy.bearingDegrees(orientation: .courseUp,
                courseDegrees: location?.courseDegrees, headingDegrees: location?.headingDegrees,
                speedMetersPerSecond: location?.speedMetersPerSecond))
    }

    private var bearingDegrees: Double {
        RideHUDMapDirectionPolicy.bearingDegrees(orientation: orientation,
            courseDegrees: location?.courseDegrees, headingDegrees: location?.headingDegrees,
            speedMetersPerSecond: location?.speedMetersPerSecond)
    }
}

// MAPDIR1005: this control sits above the HUD's edit gesture layer, outside its
// scale transform, so even a small map retains a 44-point touch target.
struct RideHUDMapCompassButton: View {
    let orientation: RideHUDMapOrientation
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            Image(systemName: "safari")
                .font(.system(size: 24, weight: .semibold))
                .overlay(alignment: .topTrailing) {
                    Text(orientation == .northUp ? "N" : "↑")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .offset(x: 5, y: -3)
                }
                .foregroundStyle(orientation == .northUp ? .white : .yellow)
                .frame(width: 44, height: 44)
                .background(.black.opacity(0.68), in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shotguide.ride.hud.map.compass")
        .accessibilityLabel("Map direction")
        .accessibilityValue(orientation == .northUp ? Text("North Up") : Text("Direction Up"))
        .accessibilityHint("Switch between north up and direction up")
    }
}

#if canImport(MapLibre)
private struct RacingHUDVectorMap: UIViewRepresentable {
    let location: RideLocationSnapshot?
    let track: [RideCoordinate]
    let placement: HUDMapFadeLayout.Placement
    let backgroundEnabled: Bool
    let orientation: RideHUDMapOrientation
    let bearingDegrees: Double
    let onAvailabilityChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class MapView: MLNMapView {
        var onViewportChange: (() -> Void)?
        private var lastViewportSize: CGSize = .zero

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.size != lastViewportSize else { return }
            lastViewportSize = bounds.size
            onViewportChange?()
        }
    }

    func makeUIView(context: Context) -> MLNMapView {
        let mapView = MapView(
            frame: .zero,
            styleJSON: RacingHUDMapStyle.json() ?? Self.fallbackStyleJSON
        )
        mapView.delegate = context.coordinator
        mapView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        mapView.allowsScrolling = false
        mapView.allowsZooming = false
        mapView.allowsRotating = false
        mapView.allowsTilting = false
        mapView.showsCompassView = false
        mapView.showsLogoView = false
        mapView.showsAttributionButton = false
        mapView.prefetchesTiles = false
        mapView.isOpaque = false
        mapView.backgroundColor = .clear
        mapView.preferredFramesPerSecond = MLNMapViewPreferredFramesPerSecond(rawValue: 10)
        // HUDSPD1003: use the HUD's symmetric canvas, never navigation-bar padding.
        mapView.automaticallyAdjustsContentInset = false
        mapView.minimumZoomLevel = RideHUDMapCameraPolicy.minimumZoomLevel
        mapView.maximumZoomLevel = RideHUDMapCameraPolicy.stationaryZoomLevel
        mapView.tintColor = UIColor(cgColor: BokkiColors.accent.dark.cgColor)
        mapView.onViewportChange = { [weak coordinator = context.coordinator, weak mapView] in
            guard let mapView else { return }
            coordinator?.updateContent(in: mapView)
        }
        context.coordinator.attach(to: mapView)
        if RacingHUDMapStyle.json() == nil {
            context.coordinator.publishAvailability(false)
        }
        return mapView
    }

    func updateUIView(_ mapView: MLNMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.updateContent(in: mapView)
    }

    static func dismantleUIView(_ mapView: MLNMapView, coordinator: Coordinator) {
        (mapView as? MapView)?.onViewportChange = nil
        coordinator.detach()
        mapView.delegate = nil
    }

    final class Coordinator: NSObject, MLNMapViewDelegate {
        var parent: RacingHUDVectorMap
        private weak var mapView: MLNMapView?
        private var lastRouteSignature = ""
        private var lastRouteUpdateUptime: TimeInterval = 0
        private var lastCameraUpdateUptime: TimeInterval = 0
        private var lastCameraLocation: RideLocationSnapshot?
        private var lastCameraOrientation: RideHUDMapOrientation?
        private var lastCameraViewportSize: CGSize = .zero
        private var pendingCameraUpdate: DispatchWorkItem?
        private var lastPublishedAvailability: Bool?
        private weak var lastStyledMap: MLNStyle?
        private var lastStyledPlacement: HUDMapFadeLayout.Placement?
        private var lastStyledBackgroundEnabled: Bool?

        init(parent: RacingHUDVectorMap) {
            self.parent = parent
        }

        func attach(to mapView: MLNMapView) {
            self.mapView = mapView
            updateContent(in: mapView)
        }

        func detach() {
            pendingCameraUpdate?.cancel()
            pendingCameraUpdate = nil
            mapView = nil
        }

        func updateContent(in mapView: MLNMapView) {
            // MAPNEO1002: inline JSON can finish loading before the delegate is
            // attached. GPS camera updates must never depend on that callback.
            if let style = mapView.style {
                installRouteLayers(in: style)
                if lastStyledMap !== style || lastStyledPlacement != parent.placement
                    || lastStyledBackgroundEnabled != parent.backgroundEnabled {
                    RacingHUDMapStyle.apply(placement: parent.placement,
                                            backgroundEnabled: parent.backgroundEnabled, to: style)
                    lastStyledMap = style
                    lastStyledPlacement = parent.placement
                    lastStyledBackgroundEnabled = parent.backgroundEnabled
                }
            }
            let uptime = ProcessInfo.processInfo.systemUptime
            let signature = routeSignature(parent.track)
            if mapView.style?.source(withIdentifier: "shotguide-route-source") != nil,
               signature != lastRouteSignature,
               uptime - lastRouteUpdateUptime >= 1 {
                lastRouteSignature = signature
                lastRouteUpdateUptime = uptime
                updateRoute(parent.track, in: mapView)
            }
            let viewportChanged = mapView.bounds.size != lastCameraViewportSize
            let orientationChanged = parent.orientation != lastCameraOrientation
            guard let location = parent.location,
                  location != lastCameraLocation || viewportChanged || orientationChanged else { return }
            let elapsed = uptime - lastCameraUpdateUptime
            guard elapsed >= 0.2 || viewportChanged || orientationChanged else {
                // HUDSPD1003: coalesce rapid fixes without dropping the final fix
                // when GPS pauses before another SwiftUI update can arrive.
                if pendingCameraUpdate == nil {
                    let work = DispatchWorkItem { [weak self] in
                        guard let self, let mapView = self.mapView else { return }
                        self.pendingCameraUpdate = nil
                        self.updateContent(in: mapView)
                    }
                    pendingCameraUpdate = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + (0.2 - elapsed), execute: work)
                }
                return
            }
            pendingCameraUpdate?.cancel()
            pendingCameraUpdate = nil
            let animate = !viewportChanged && !orientationChanged && lastCameraLocation != nil && mapView.style != nil
            lastCameraUpdateUptime = uptime
            lastCameraLocation = location
            lastCameraOrientation = parent.orientation
            lastCameraViewportSize = mapView.bounds.size
            // HUDINT1004: SDK bounds must use the same renderer scale as the camera.
            let minimum = RideHUDMapCameraPolicy.rendererZoomLevel(
                logicalZoomLevel: RideHUDMapCameraPolicy.minimumZoomLevel,
                viewportSize: mapView.bounds.size)
            let maximum = RideHUDMapCameraPolicy.rendererZoomLevel(
                logicalZoomLevel: RideHUDMapCameraPolicy.stationaryZoomLevel,
                viewportSize: mapView.bounds.size)
            if minimum > mapView.maximumZoomLevel { mapView.maximumZoomLevel = maximum }
            mapView.minimumZoomLevel = minimum
            mapView.maximumZoomLevel = maximum
            mapView.setCenter(
                location.coordinate,
                zoomLevel: RacingHUDMapStyle.zoomLevel(
                    speedMetersPerSecond: location.speedMetersPerSecond,
                    viewportSize: mapView.bounds.size
                ),
                direction: parent.bearingDegrees,
                animated: animate
            )
        }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            installRouteLayers(in: style)
            lastStyledMap = nil
            lastRouteSignature = ""
            lastRouteUpdateUptime = 0
            updateContent(in: mapView)
            publishAvailability(true)
        }

        func mapViewDidFailLoadingMap(_ mapView: MLNMapView, withError error: Error) {
            publishAvailability(false)
            CameraDiagnostics.shared.record("ride_hud_map_fallback", fields: [
                "provider": "openfreemap",
                "category": String(describing: type(of: error))
            ])
        }

        func publishAvailability(_ available: Bool) {
            guard lastPublishedAvailability != available else { return }
            lastPublishedAvailability = available
            DispatchQueue.main.async { [weak self] in
                self?.parent.onAvailabilityChange(available)
            }
        }

        private func installRouteLayers(in style: MLNStyle) {
            // Idempotent for an already-loaded inline style and later callbacks.
            guard style.source(withIdentifier: "shotguide-route-source") == nil else { return }
            let source = MLNShapeSource(
                identifier: "shotguide-route-source",
                features: [],
                options: [.lineDistanceMetrics: true]
            )
            style.addSource(source)

            let casing = lineLayer(
                identifier: "shotguide-route-casing",
                source: source,
                color: UIColor(cgColor: BokkiPalette.ink950.cgColor),
                width: 15,
                opacity: 0.94
            )
            style.addLayer(casing)

            let glow = lineLayer(
                identifier: "shotguide-route-glow",
                source: source,
                color: UIColor(cgColor: BokkiColors.accent.dark.cgColor),
                width: 8,
                opacity: 0.26
            )
            glow.lineBlur = NSExpression(forConstantValue: 5)
            style.addLayer(glow)

            let route = lineLayer(
                identifier: "shotguide-route-line",
                source: source,
                color: UIColor(cgColor: BokkiColors.accent.dark.cgColor),
                width: 4,
                opacity: 0.98
            )
            style.addLayer(route)
        }

        private func lineLayer(
            identifier: String,
            source: MLNShapeSource,
            color: UIColor,
            width: Double,
            opacity: Double
        ) -> MLNLineStyleLayer {
            let layer = MLNLineStyleLayer(identifier: identifier, source: source)
            layer.lineJoin = NSExpression(forConstantValue: "round")
            layer.lineCap = NSExpression(forConstantValue: "round")
            layer.lineColor = NSExpression(forConstantValue: color)
            layer.lineWidth = NSExpression(forConstantValue: width)
            layer.lineOpacity = NSExpression(forConstantValue: opacity)
            return layer
        }

        private func updateRoute(_ track: [RideCoordinate], in mapView: MLNMapView) {
            guard let source = mapView.style?.source(withIdentifier: "shotguide-route-source")
                    as? MLNShapeSource else { return }
            guard track.count >= 2 else {
                source.shape = nil
                return
            }
            var coordinates = track.suffix(600).map(\.coordinate)
            source.shape = MLNPolylineFeature(
                coordinates: &coordinates,
                count: UInt(coordinates.count)
            )
        }

        private func routeSignature(_ track: [RideCoordinate]) -> String {
            guard let last = track.last else { return "0" }
            return "\(track.count):\(last.latitude):\(last.longitude)"
        }
    }

    private static let fallbackStyleJSON = """
    {
      "version": 8,
      "name": "ShotGuide Radar Fallback",
      "sources": {},
      "layers": [
        {"id":"background","type":"background","paint":{"background-color":"#061015","background-opacity":0}}
      ]
    }
    """
}

#endif

private struct RacingHUDRadar: View {
    let location: RideLocationSnapshot?
    let track: [RideCoordinate]
    let bearingDegrees: Double

    var body: some View {
        Canvas { context, size in
            let points = projectedPoints(in: size)
            guard points.count >= 2 else { return }
            var path = Path()
            path.move(to: points[0])
            for point in points.dropFirst() { path.addLine(to: point) }
            context.stroke(
                path,
                with: .color(.black.opacity(0.95)),
                style: StrokeStyle(lineWidth: 14, lineCap: .round, lineJoin: .round)
            )
            context.stroke(
                path,
                with: .color(BokkiColors.accent.color(opacity: 0.28)),
                style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round)
            )
            context.stroke(
                path,
                with: .color(BokkiColors.accent.color),
                style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
            )
        }
    }

    private func projectedPoints(in size: CGSize) -> [CGPoint] {
        guard let location else { return [] }
        let zoom = RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: location.speedMetersPerSecond,
            viewportSize: size)
        return track.suffix(600).compactMap { coordinate in
            guard let offset = RideHUDMapCameraPolicy.routeOffset(
                latitude: coordinate.latitude, longitude: coordinate.longitude,
                centerLatitude: location.latitude, centerLongitude: location.longitude,
                zoomLevel: zoom, viewportSize: size
            ) else { return nil }
            let rotated = RideHUDMapDirectionPolicy.rotatedOffset(offset, bearingDegrees: bearingDegrees)
            return CGPoint(x: size.width / 2 + rotated.x, y: size.height / 2 + rotated.y)
        }
    }
}
