import Foundation
import CameraUI
import enum CameraCore.RideHUDMapOrientation

/// Stable identifiers for the independently editable Dashboard HUD elements.
enum RideHUDWidgetID: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case date
    case altitude
    case grade
    case acceleration
    case distance
    case pace
    case map

    var id: String { rawValue }

    var title: String {
        switch self {
        case .date: "Date"
        case .altitude: "Altitude"
        case .grade: "Grade"
        case .acceleration: "Acceleration"
        case .distance: "Total Distance"
        case .pace: "Pace"
        case .map: "Map"
        }
    }
}

struct RideHUDWidgetLayout: Codable, Equatable, Sendable {
    var normalizedX: Double
    var normalizedY: Double
    var scale: Double

    init(normalizedX: Double, normalizedY: Double, scale: Double = 1) {
        self.normalizedX = Self.clampUnit(normalizedX)
        self.normalizedY = Self.clampUnit(normalizedY)
        self.scale = Self.clampScale(scale)
    }

    private static func clampUnit(_ value: Double) -> Double {
        min(max(value.isFinite ? value : 0.5, 0), 1)
    }

    private static func clampScale(_ value: Double) -> Double {
        min(max(value.isFinite ? value : 1, 0.55), 1.6)
    }
}

struct RideHUDExportWidget: Codable, Equatable, Sendable {
    let id: String
    let normalizedX: Double
    let normalizedY: Double
    let scale: Double
}

struct RideHUDExportLayout: Codable, Equatable, Sendable {
    let style: RideHUDStyle
    let opacity: Double
    let widgets: [RideHUDExportWidget]
    let mapOrientation: RideHUDMapOrientation

    // MAPDIR1005: old capture journals retain north-up without resetting layout.
    init(style: RideHUDStyle, opacity: Double, widgets: [RideHUDExportWidget],
         mapOrientation: RideHUDMapOrientation = .northUp) {
        self.style = style
        self.opacity = opacity
        self.widgets = widgets
        self.mapOrientation = mapOrientation
    }

    private enum CodingKeys: String, CodingKey { case style, opacity, widgets, mapOrientation }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        style = try values.decode(RideHUDStyle.self, forKey: .style)
        opacity = try values.decode(Double.self, forKey: .opacity)
        widgets = try values.decode([RideHUDExportWidget].self, forKey: .widgets)
        mapOrientation = (try values.decodeIfPresent(String.self, forKey: .mapOrientation))
            .flatMap(RideHUDMapOrientation.init(rawValue:)) ?? .northUp
    }

    // Snapshot size includes widget scale; undo it to recover the HUD canvas.
    func mapPlacement(snapshotSize: CGSize) -> HUDMapFadeLayout.Placement {
        let scale = CGFloat(widgets.first { $0.id == RideHUDWidgetID.map.rawValue }?.scale ?? 1)
        let canvasSize = CGSize(width: snapshotSize.width / max(scale, 0.001),
                                height: snapshotSize.height / max(scale * 0.18, 0.001))
        return RideHUDDashboardLayoutMetrics.mapPlacement(layout: self, in: canvasSize)
    }
}

/// The UI and the video renderer share this normalized layout contract.
/// CameraProcessing.swift remains the consumer-owned integration point.
protocol RideHUDLayoutExportProviding {
    var rideHUDExportLayout: RideHUDExportLayout { get }
}

struct RideHUDLayoutSnapshot: Codable, Equatable, Sendable {
    static let persistenceKey = "camera.rideHUD.dashboard.layout"

    private(set) var widgets: [RideHUDWidgetID: RideHUDWidgetLayout]
    var mapOrientation: RideHUDMapOrientation

    static let dashboardDefault = RideHUDLayoutSnapshot(widgets: [
        .date: .init(normalizedX: 0.16, normalizedY: 0.27),
        .altitude: .init(normalizedX: 0.16, normalizedY: 0.40),
        .grade: .init(normalizedX: 0.16, normalizedY: 0.50),
        .acceleration: .init(normalizedX: 0.16, normalizedY: 0.60),
        .distance: .init(normalizedX: 0.16, normalizedY: 0.70),
        .pace: .init(normalizedX: 0.84, normalizedY: 0.30),
        .map: .init(normalizedX: 0.50, normalizedY: 1) // HUDPOS1004: dock at the lowest legal position.
    ])

    init(widgets: [RideHUDWidgetID: RideHUDWidgetLayout], mapOrientation: RideHUDMapOrientation = .northUp) {
        self.widgets = widgets
        self.mapOrientation = mapOrientation
    }

    private enum CodingKeys: String, CodingKey { case widgets, mapOrientation }

    // HKDEL1002A: ignore retired widget IDs without resetting the remaining saved layout.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var entries = try container.nestedUnkeyedContainer(forKey: .widgets)
        var restored: [RideHUDWidgetID: RideHUDWidgetLayout] = [:]
        while !entries.isAtEnd {
            let rawID = try entries.decode(String.self)
            let layout = try entries.decode(RideHUDWidgetLayout.self)
            if let widget = RideHUDWidgetID(rawValue: rawID) {
                restored[widget] = layout
            }
        }
        widgets = restored
        mapOrientation = (try container.decodeIfPresent(String.self, forKey: .mapOrientation))
            .flatMap(RideHUDMapOrientation.init(rawValue:)) ?? .northUp
    }

    func layout(for widget: RideHUDWidgetID) -> RideHUDWidgetLayout {
        widgets[widget] ?? Self.dashboardDefault.widgets[widget]!
    }

    mutating func set(_ value: RideHUDWidgetLayout, for widget: RideHUDWidgetID) {
        widgets[widget] = value
    }

    func exportLayout(style: RideHUDStyle, opacity: Double) -> RideHUDExportLayout {
        RideHUDExportLayout(
            style: style,
            opacity: min(max(opacity.isFinite ? opacity : 1, 0.35), 1),
            widgets: RideHUDWidgetID.allCases.map { widget in
                let value = layout(for: widget)
                return RideHUDExportWidget(
                    id: widget.rawValue,
                    normalizedX: value.normalizedX,
                    normalizedY: value.normalizedY,
                    scale: value.scale
                )
            },
            mapOrientation: mapOrientation
        )
    }

    var diagnosticValue: String {
        RideHUDWidgetID.allCases.map { widget in
            let value = layout(for: widget)
            return "\(widget.rawValue)=\(value.normalizedX.formatted(.number.precision(.fractionLength(3)))),\(value.normalizedY.formatted(.number.precision(.fractionLength(3)))),\(value.scale.formatted(.number.precision(.fractionLength(2))))"
        }.joined(separator: ";") + ";mapOrientation=\(mapOrientation.rawValue)"
    }

    static func load(defaults: UserDefaults = .standard) -> RideHUDLayoutSnapshot {
        if let data = defaults.data(forKey: persistenceKey),
           let stored = try? JSONDecoder().decode(Self.self, from: data) {
            return stored
        }

        var fallback = dashboardDefault
        let x = (defaults.object(forKey: "camera.rideHUD.map.normalizedX") as? NSNumber)?.doubleValue
        let y = (defaults.object(forKey: "camera.rideHUD.map.normalizedY") as? NSNumber)?.doubleValue
        let scale = (defaults.object(forKey: "camera.rideHUD.map.scale") as? NSNumber)?.doubleValue
        if x != nil || y != nil || scale != nil {
            fallback.set(
                RideHUDWidgetLayout(
                    normalizedX: x ?? fallback.layout(for: .map).normalizedX,
                    normalizedY: y ?? fallback.layout(for: .map).normalizedY,
                    scale: scale ?? fallback.layout(for: .map).scale
                ),
                for: .map
            )
        }
        return fallback
    }

    func save(defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.persistenceKey)
    }
}
