import CoreLocation
@preconcurrency import MapLibre
import SwiftUI
import UIKit

enum RacingHUDMapStyle {
    static let resourceName = "RacingHUDMapStyle"
    static let attribution = "© OpenFreeMap · © OpenMapTiles · © OpenStreetMap"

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

    static func zoomLevel(speedMetersPerSecond: Double?) -> Double {
        guard let speedMetersPerSecond, speedMetersPerSecond.isFinite else { return 16.2 }
        switch speedMetersPerSecond {
        case ..<3: return 16.6
        case ..<8: return 16.0
        case ..<15: return 15.3
        default: return 14.7
        }
    }
}

// MAPHUD1001: both live map and export use the same gradual edge opacity.
enum RacingHUDMapFade {
    static let stops: [(location: CGFloat, alpha: CGFloat)] = [
        (0, 0), (0.05, 0.043), (0.10, 0.156), (0.15, 0.316),
        (0.20, 0.5), (0.25, 0.684), (0.30, 0.844), (0.35, 0.957),
        (0.40, 1), (0.88, 1), (0.94, 0.5), (1, 0)
    ]
}

struct RacingHUDMapSurface: View {
    let location: RideLocationSnapshot?
    let track: [RideCoordinate]
    let forceRadar: Bool
    let layoutAccessibilityValue: String?

    @State private var mapAvailable = true

    var body: some View {
        ZStack {
            Group {
                if location != nil {
                    if forceRadar || !mapAvailable {
                        RacingHUDRadar(track: track)
                    } else {
                        RacingHUDVectorMap(
                            location: location,
                            track: track,
                            onAvailabilityChange: { mapAvailable = $0 }
                        )
                    }
                }
            }
            .mask {
                LinearGradient(
                    stops: RacingHUDMapFade.stops.map {
                        .init(color: .black.opacity(Double($0.alpha)), location: $0.location)
                    },
                    startPoint: .top,
                    endPoint: .bottom
                )
            }

            if location != nil {
                Image(systemName: "location.north.fill")
                    .font(.system(size: 31, weight: .bold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color(red: 0.02, green: 0.78, blue: 0.96))
                    .shadow(color: .black.opacity(0.92), radius: 3)
                    .offset(y: 7)
                    .accessibilityHidden(true)
            }

            VStack {
                Spacer()
                HStack(alignment: .bottom, spacing: 8) {
                    VStack(spacing: 1) {
                        Text("N")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                        Image(systemName: "location.north.fill")
                            .font(.system(size: 11, weight: .bold))
                            .rotationEffect(.degrees(-(location?.courseDegrees ?? 0)))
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

            if location == nil {
                Text("Waiting for GPS")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.52), in: Capsule())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("shotguide.ride.hud.map")
        .accessibilityLabel(forceRadar || !mapAvailable ? "GPS radar map" : "OpenFreeMap driving map")
        .accessibilityValue(layoutAccessibilityValue ?? (location == nil ? "Waiting for GPS" : headingText))
    }

    private var headingText: String {
        guard let course = location?.courseDegrees, course.isFinite else { return "N" }
        return "\(Int(course.rounded()))°"
    }
}

private struct RacingHUDVectorMap: UIViewRepresentable {
    let location: RideLocationSnapshot?
    let track: [RideCoordinate]
    let onAvailabilityChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> MLNMapView {
        let mapView = MLNMapView(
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
        mapView.preferredFramesPerSecond = MLNMapViewPreferredFramesPerSecond(rawValue: 10)
        mapView.minimumZoomLevel = 12
        mapView.maximumZoomLevel = 18
        mapView.tintColor = UIColor(red: 0.02, green: 0.78, blue: 0.96, alpha: 1)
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
        coordinator.detach()
        mapView.delegate = nil
    }

    final class Coordinator: NSObject, MLNMapViewDelegate {
        var parent: RacingHUDVectorMap
        private weak var mapView: MLNMapView?
        private var lastRouteSignature = ""
        private var lastRouteUpdateUptime: TimeInterval = 0
        private var lastCameraUpdateUptime: TimeInterval = 0
        private var lastPublishedAvailability: Bool?

        init(parent: RacingHUDVectorMap) {
            self.parent = parent
        }

        func attach(to mapView: MLNMapView) {
            self.mapView = mapView
            updateContent(in: mapView)
        }

        func detach() {
            mapView = nil
        }

        func updateContent(in mapView: MLNMapView) {
            // MAPNEO1002: inline JSON can finish loading before the delegate is
            // attached. GPS camera updates must never depend on that callback.
            if let style = mapView.style {
                installRouteLayers(in: style)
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
            guard uptime - lastCameraUpdateUptime >= 0.2,
                  let location = parent.location else { return }
            lastCameraUpdateUptime = uptime
            mapView.setCenter(
                location.coordinate,
                zoomLevel: RacingHUDMapStyle.zoomLevel(
                    speedMetersPerSecond: location.speedMetersPerSecond
                ),
                animated: false
            )
            let course = location.courseDegrees.flatMap {
                $0.isFinite && (0..<360).contains($0) ? $0 : nil
            } ?? 0
            mapView.setDirection(course, animated: false)
        }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            installRouteLayers(in: style)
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
                color: UIColor(red: 0.01, green: 0.07, blue: 0.09, alpha: 1),
                width: 11,
                opacity: 0.94
            )
            style.addLayer(casing)

            let glow = lineLayer(
                identifier: "shotguide-route-glow",
                source: source,
                color: UIColor(red: 0.00, green: 0.88, blue: 0.95, alpha: 1),
                width: 8,
                opacity: 0.26
            )
            glow.lineBlur = NSExpression(forConstantValue: 5)
            style.addLayer(glow)

            let route = lineLayer(
                identifier: "shotguide-route-line",
                source: source,
                color: UIColor(red: 0.00, green: 0.86, blue: 0.92, alpha: 1),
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
        {"id":"background","type":"background","paint":{"background-color":"#061015"}}
      ]
    }
    """
}

private struct RacingHUDRadar: View {
    let track: [RideCoordinate]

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
                style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round)
            )
            context.stroke(
                path,
                with: .color(Color(red: 0.00, green: 0.88, blue: 0.94).opacity(0.28)),
                style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round)
            )
            context.stroke(
                path,
                with: .color(Color(red: 0.00, green: 0.88, blue: 0.94)),
                style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
            )
        }
    }

    private func projectedPoints(in size: CGSize) -> [CGPoint] {
        let coordinates = Array(track.suffix(600))
        guard let minimumLatitude = coordinates.map(\.latitude).min(),
              let maximumLatitude = coordinates.map(\.latitude).max(),
              let minimumLongitude = coordinates.map(\.longitude).min(),
              let maximumLongitude = coordinates.map(\.longitude).max() else { return [] }
        let latitudeRange = max(maximumLatitude - minimumLatitude, 0.000_01)
        let longitudeRange = max(maximumLongitude - minimumLongitude, 0.000_01)
        let inset: CGFloat = 22
        return coordinates.map { coordinate in
            CGPoint(
                x: inset + CGFloat((coordinate.longitude - minimumLongitude) / longitudeRange)
                    * max(1, size.width - inset * 2),
                y: inset + CGFloat((maximumLatitude - coordinate.latitude) / latitudeRange)
                    * max(1, size.height - inset * 2)
            )
        }
    }
}
