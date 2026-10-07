import CameraCore
import CameraUI
import CoreLocation
import SwiftUI

struct RideSpeedometerHUD: View {
    let telemetry: RideTelemetryState?
    let location: RideLocationSnapshot?
    let authorization: CLAuthorizationStatus
    let measurementSystem: RideMeasurementSystem
    let width: CGFloat
    let opacity: Double

    var body: some View {
        ZStack {
            Circle()
                .fill(.black.opacity(0.58))
            Circle()
                .trim(from: 0.14, to: 0.86)
                .stroke(.white, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(90))
                .padding(13)
            ForEach(0..<17, id: \.self) { index in
                Capsule()
                    .fill(.white.opacity(index.isMultiple(of: 4) ? 0.98 : 0.76))
                    .frame(width: index.isMultiple(of: 4) ? 3 : 2, height: index.isMultiple(of: 4) ? 15 : 9)
                    .offset(y: -width * 0.32)
                    .rotationEffect(.degrees(-130 + Double(index) * 260 / 16))
            }
            VStack(spacing: 0) {
                Text(speedValue)
                    .font(.system(size: width * 0.23, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Color(red: 0.04, green: 0.93, blue: 0.94))
                    .minimumScaleFactor(0.55)
                    .lineLimit(1)
                Text(measurementSystem.speedUnit.uppercased())
                    .font(.system(size: max(11, width * 0.055), weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .offset(y: 8)
        }
        .frame(width: width, height: width)
        .shadow(color: .black.opacity(0.75), radius: 5)
        .opacity(opacity)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("shotguide.ride.hud")
        .accessibilityLabel("Speed HUD")
        .accessibilityValue("\(speedValue) \(measurementSystem.speedUnit), \(locationStatus)")
    }

    private var speedValue: String {
        guard let speed = telemetry?.speedMetersPerSecond.map(
            measurementSystem.speed(fromMetersPerSecond:)
        ) else { return "--" }
        return String(format: speed >= 100 ? "%.0f" : "%.1f", speed)
    }

    private var locationStatus: String {
        RideHUDLocationStatus.text(
            authorization: authorization,
            horizontalAccuracy: telemetry?.horizontalAccuracy,
            isFullAccuracy: location?.isFullAccuracy
        )
    }
}

struct RideDashboardHUD: View {
    private static let canvasCoordinateSpace = "shotguide.ride.hud.canvas"

    let telemetry: RideTelemetryState?
    let location: RideLocationSnapshot?
    let track: [RideCoordinate]
    let authorization: CLAuthorizationStatus
    let measurementSystem: RideMeasurementSystem
    @ObservedObject var levelMonitor: CameraLevelMonitor
    let forceMapRadar: Bool
    let opacity: Double
    let isEditing: Bool
    @Binding var layout: RideHUDLayoutSnapshot
    @Binding var selectedWidget: RideHUDWidgetID?
    let onBeginEditing: (RideHUDWidgetID) -> Void
    let onSelectionChanged: (RideHUDWidgetID?) -> Void
    let onLayoutChanged: () -> Void

    @State private var dragOrigins: [RideHUDWidgetID: CGPoint] = [:]
    @State private var scaleOrigins: [RideHUDWidgetID: Double] = [:]
    @State private var activeResizeHandleWidget: RideHUDWidgetID?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                editableWidget(
                    .date,
                    in: proxy.size,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .date, in: proxy.size)
                ) {
                    // HUDFADE03A: align the full-width date text to its canvas-center side.
                    let dateEdge = HUDMetricAlignment(
                        normalizedCenterX: layout.layout(for: .date).normalizedX
                    )
                    let dateAlignment: Alignment = dateEdge == .leading ? .leading : .trailing
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(Self.dateFormatter.string(from: context.date))
                            .font(.system(
                                size: RideHUDDashboardLayoutMetrics.fontSize(for: .date, in: proxy.size),
                                weight: .bold,
                                design: .rounded
                            ).italic())
                            .monospacedDigit()
                            .multilineTextAlignment(dateEdge == .leading ? .leading : .trailing)
                            .accessibilityIdentifier("shotguide.ride.hud.date.text")
                            .frame(maxWidth: .infinity, alignment: dateAlignment)
                    }
                }
                editableWidget(
                    .altitude,
                    in: proxy.size,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .altitude, in: proxy.size)
                ) {
                    dashboardMetric("Altitude", value: altitudeValue, unit: measurementSystem.altitudeUnit, widget: .altitude, canvasSize: proxy.size)
                }
                editableWidget(
                    .grade,
                    in: proxy.size,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .grade, in: proxy.size)
                ) {
                    dashboardMetric("Grade", value: gradeValue, unit: "%", widget: .grade, canvasSize: proxy.size)
                }
                editableWidget(
                    .acceleration,
                    in: proxy.size,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .acceleration, in: proxy.size)
                ) {
                    dashboardMetric(
                        "Acceleration",
                        value: String(format: "%.2f", levelMonitor.userAccelerationG),
                        unit: "G",
                        widget: .acceleration,
                        canvasSize: proxy.size
                    )
                }
                editableWidget(
                    .distance,
                    in: proxy.size,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .distance, in: proxy.size)
                ) {
                    dashboardMetric("Total Distance", value: distanceValue, unit: measurementSystem.distanceUnit, widget: .distance, canvasSize: proxy.size)
                }
                editableWidget(
                    .pace,
                    in: proxy.size,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .pace, in: proxy.size)
                ) {
                    dashboardMetric("Pace", value: paceValue, unit: "/\(measurementSystem.distanceUnit)", widget: .pace, canvasSize: proxy.size)
                }
                editableWidget(
                    .map,
                    in: proxy.size,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .map, in: proxy.size)
                ) {
                    RideMapCard(
                        location: RacingHUDMapStyle.mapLocation(location, telemetry: telemetry),
                        track: track,
                        forceRadar: forceMapRadar,
                        placement: RideHUDDashboardLayoutMetrics.mapPlacement(
                            layout: layout.exportLayout(style: .dashboard, opacity: opacity), in: proxy.size),
                        layoutAccessibilityValue: isEditing ? dashboardMapPositionAccessibilityValue : nil,
                        orientation: layout.mapOrientation
                    )
                }
                RideHUDMapCompassButton(orientation: layout.mapOrientation) {
                    layout.mapOrientation = layout.mapOrientation == .northUp ? .courseUp : .northUp
                    onLayoutChanged()
                }
                .position(mapCompassCenter(in: proxy.size))
                .zIndex(2)
            }
            .coordinateSpace(name: Self.canvasCoordinateSpace)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.85), radius: 4)
        .opacity(opacity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.ride.hud")
        .accessibilityLabel("Dashboard HUD")
        .accessibilityValue(locationStatus)
    }

    @ViewBuilder
    private func editableWidget<Content: View>(
        _ widget: RideHUDWidgetID,
        in size: CGSize,
        baseSize: CGSize,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let widgetLayout = layout.layout(for: widget)
        let scale = widgetLayout.scale
        ZStack {
            content()
                .frame(width: baseSize.width, height: baseSize.height)
                .allowsHitTesting(false)
            Color.clear
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: 0.45) {
                    onBeginEditing(widget)
                }
                .onTapGesture {
                    if isEditing { onSelectionChanged(widget) }
                }
                .simultaneousGesture(widgetDragGesture(for: widget, in: size, baseSize: baseSize))
                .simultaneousGesture(widgetMagnificationGesture(for: widget))
                .accessibilityHidden(true)
            if isEditing && selectedWidget == widget {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(.yellow, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    .allowsHitTesting(false)
                Circle()
                    .fill(.yellow)
                    .frame(width: 24, height: 24)
                    .overlay(Circle().stroke(.black.opacity(0.65), lineWidth: 1))
                    .contentShape(Circle())
                    .gesture(widgetResizeHandleGesture(for: widget, baseSize: baseSize))
                    .accessibilityIdentifier("shotguide.ride.hud.widget.\(widget.rawValue).resizeHandle")
                    .accessibilityLabel("Resize \(widget.title)")
                    .accessibilityHint("Drag to resize")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(4)
            }
        }
        .frame(width: baseSize.width, height: baseSize.height)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.ride.hud.widget.\(widget.rawValue)")
        .accessibilityLabel(widget.title)
        .accessibilityValue(widgetAccessibilityValue(for: widget))
        .accessibilityHint(isEditing
            ? Text("Drag to move. Pinch to resize.")
            : Text("Touch and hold to edit the HUD."))
        .accessibilityAction(named: Text("Edit Widget")) {
            onBeginEditing(widget)
        }
        .accessibilityAction(named: Text("Move Left")) {
            moveWidget(widget, byX: -0.04, y: 0, in: size, baseSize: baseSize)
        }
        .accessibilityAction(named: Text("Move Right")) {
            moveWidget(widget, byX: 0.04, y: 0, in: size, baseSize: baseSize)
        }
        .accessibilityAction(named: Text("Move Up")) {
            moveWidget(widget, byX: 0, y: -0.04, in: size, baseSize: baseSize)
        }
        .accessibilityAction(named: Text("Move Down")) {
            moveWidget(widget, byX: 0, y: 0.04, in: size, baseSize: baseSize)
        }
        .accessibilityAdjustableAction { direction in
            resizeWidget(widget, direction: direction, in: size, baseSize: baseSize)
        }
        .scaleEffect(scale)
        // MAPHUD1001: the wider map must not cover telemetry text.
        .zIndex(isEditing && selectedWidget == widget ? 1 : (widget == .map ? -1 : 0))
        .position(widgetCenter(for: widget, in: size, baseSize: baseSize))
    }

    private func mapCompassCenter(in size: CGSize) -> CGPoint {
        let baseSize = RideHUDDashboardLayoutMetrics.baseSize(for: .map, in: size)
        let map = layout.layout(for: .map)
        let center = widgetCenter(for: .map, in: size, baseSize: baseSize)
        let width = baseSize.width * CGFloat(map.scale)
        let height = baseSize.height * CGFloat(map.scale)
        // The edit resize handle keeps its own upper corner.
        let inset: CGFloat = isEditing && selectedWidget == .map ? 60 : 28
        return CGPoint(x: center.x + width / 2 - min(inset, width / 2),
                       y: center.y - height / 2 + min(28, height / 2))
    }

    private func widgetAccessibilityValue(for widget: RideHUDWidgetID) -> String {
        let value = layout.layout(for: widget)
        return "Position \(value.normalizedX.formatted(.number.precision(.fractionLength(3)))), \(value.normalizedY.formatted(.number.precision(.fractionLength(3)))); Scale \(value.scale.formatted(.number.precision(.fractionLength(2))))"
    }

    private func moveWidget(
        _ widget: RideHUDWidgetID,
        byX deltaX: Double,
        y deltaY: Double,
        in size: CGSize,
        baseSize: CGSize
    ) {
        guard isEditing else { return }
        onSelectionChanged(widget)
        let limits = normalizedLimits(for: widget, in: size, baseSize: baseSize)
        var updated = layout.layout(for: widget)
        updated.normalizedX = min(
            max(updated.normalizedX + deltaX, limits.x.lowerBound),
            limits.x.upperBound
        )
        updated.normalizedY = min(
            max(updated.normalizedY + deltaY, limits.y.lowerBound),
            limits.y.upperBound
        )
        layout.set(updated, for: widget)
        recordCommittedInteraction(for: widget, action: "accessibility_move")
        onLayoutChanged()
    }

    private func resizeWidget(
        _ widget: RideHUDWidgetID,
        direction: AccessibilityAdjustmentDirection,
        in size: CGSize,
        baseSize: CGSize
    ) {
        guard isEditing else { return }
        let delta: Double
        switch direction {
        case .increment: delta = 0.1
        case .decrement: delta = -0.1
        @unknown default: return
        }
        onSelectionChanged(widget)
        var updated = layout.layout(for: widget)
        updated.scale = min(max(updated.scale + delta, 0.55), 1.6)
        layout.set(updated, for: widget)
        let limits = normalizedLimits(for: widget, in: size, baseSize: baseSize)
        updated.normalizedX = min(
            max(updated.normalizedX, limits.x.lowerBound),
            limits.x.upperBound
        )
        updated.normalizedY = min(
            max(updated.normalizedY, limits.y.lowerBound),
            limits.y.upperBound
        )
        layout.set(updated, for: widget)
        recordCommittedInteraction(for: widget, action: "accessibility_resize")
        onLayoutChanged()
    }

    private func widgetCenter(
        for widget: RideHUDWidgetID,
        in size: CGSize,
        baseSize: CGSize
    ) -> CGPoint {
        let value = layout.layout(for: widget)
        let halfWidth = baseSize.width * CGFloat(value.scale) / 2
        let halfHeight = baseSize.height * CGFloat(value.scale) / 2
        let textCenter = HUDWidgetBounds.center(
            normalizedCenter: CGPoint(x: value.normalizedX, y: value.normalizedY),
            widgetSize: CGSize(width: halfWidth * 2, height: halfHeight * 2), canvasSize: size)
        return CGPoint(
            x: widget == .map
                ? RideHUDDashboardLayoutMetrics.mapCenterX(
                    normalizedX: value.normalizedX,
                    mapWidth: halfWidth * 2, canvasWidth: size.width
                )
                : textCenter.x,
            y: widget == .map
                ? RideHUDDashboardLayoutMetrics.mapCenterY(normalizedY: value.normalizedY,
                    mapHeight: halfHeight * 2, canvasSize: size)
                : textCenter.y
        )
    }

    private func widgetDragGesture(
        for widget: RideHUDWidgetID,
        in size: CGSize,
        baseSize: CGSize
    ) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.canvasCoordinateSpace))
            .onChanged { value in
                guard isEditing,
                      activeResizeHandleWidget == nil,
                      size.width > 0,
                      size.height > 0 else { return }
                // MAPNEO1002: classify the initial grab once. A moving resize
                // handle can cross the start point without owning this drag.
                if dragOrigins[widget] == nil,
                   isResizeHandleStart(value.startLocation, for: widget, in: size, baseSize: baseSize) {
                    return
                }
                // A drag cancels the tap that would otherwise select this
                // widget, so requiring a prior selection made the natural
                // grab-and-move gesture do nothing. Claim the selection on
                // the first move instead; whichever gesture moves first owns
                // it, which keeps only one widget dragging at a time.
                if selectedWidget != widget {
                    onSelectionChanged(widget)
                }
                if dragOrigins[widget] == nil {
                    let current = layout.layout(for: widget)
                    dragOrigins[widget] = CGPoint(x: current.normalizedX, y: current.normalizedY)
                }
                guard let origin = dragOrigins[widget] else { return }
                let limits = normalizedLimits(for: widget, in: size, baseSize: baseSize)
                var updated = layout.layout(for: widget)
                updated.normalizedX = min(
                    max(origin.x + value.translation.width / size.width, limits.x.lowerBound),
                    limits.x.upperBound
                )
                updated.normalizedY = min(
                    max(origin.y + value.translation.height / size.height, limits.y.lowerBound),
                    limits.y.upperBound
                )
                layout.set(updated, for: widget)
            }
            .onEnded { _ in
                guard dragOrigins.removeValue(forKey: widget) != nil else { return }
                recordCommittedInteraction(for: widget, action: "drag")
                onLayoutChanged()
            }
    }

    private func widgetMagnificationGesture(for widget: RideHUDWidgetID) -> some Gesture {
        MagnificationGesture()
            .onChanged { value in
                guard isEditing,
                      activeResizeHandleWidget == nil else { return }
                // Same as the drag: a pinch never fires the tap that would
                // select the widget, so select it here instead of bailing.
                if selectedWidget != widget {
                    onSelectionChanged(widget)
                }
                if scaleOrigins[widget] == nil {
                    scaleOrigins[widget] = layout.layout(for: widget).scale
                }
                guard let origin = scaleOrigins[widget] else { return }
                var updated = layout.layout(for: widget)
                updated.scale = min(max(origin * Double(value), 0.55), 1.6)
                layout.set(updated, for: widget)
            }
            .onEnded { _ in
                guard scaleOrigins.removeValue(forKey: widget) != nil else { return }
                recordCommittedInteraction(for: widget, action: "pinch")
                onLayoutChanged()
            }
    }

    private func widgetResizeHandleGesture(
        for widget: RideHUDWidgetID,
        baseSize: CGSize
    ) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.canvasCoordinateSpace))
            .onChanged { value in
                guard isEditing, selectedWidget == widget else { return }
                activeResizeHandleWidget = widget
                if scaleOrigins[widget] == nil {
                    scaleOrigins[widget] = layout.layout(for: widget).scale
                }
                guard let origin = scaleOrigins[widget] else { return }
                let outwardDrag = max(value.translation.width, -value.translation.height)
                let denominator = max(baseSize.width, baseSize.height)
                var updated = layout.layout(for: widget)
                updated.scale = min(
                    max(origin + Double(outwardDrag / max(denominator, 1)), 0.55),
                    1.6
                )
                layout.set(updated, for: widget)
            }
            .onEnded { _ in
                guard scaleOrigins.removeValue(forKey: widget) != nil else {
                    activeResizeHandleWidget = nil
                    return
                }
                recordCommittedInteraction(for: widget, action: "resize_handle")
                activeResizeHandleWidget = nil
                onLayoutChanged()
            }
    }

    private func isResizeHandleStart(
        _ location: CGPoint,
        for widget: RideHUDWidgetID,
        in size: CGSize,
        baseSize: CGSize
    ) -> Bool {
        let value = layout.layout(for: widget)
        let scale = CGFloat(value.scale)
        let center = widgetCenter(for: widget, in: size, baseSize: baseSize)
        let handleCenter = CGPoint(
            x: center.x + (baseSize.width / 2 - 16) * scale,
            y: center.y - (baseSize.height / 2 - 16) * scale
        )
        let hitSize = max(44, 32 * scale)
        return CGRect(
            x: handleCenter.x - hitSize / 2,
            y: handleCenter.y - hitSize / 2,
            width: hitSize,
            height: hitSize
        ).contains(location)
    }

    private func recordCommittedInteraction(
        for widget: RideHUDWidgetID,
        action: String
    ) {
        let value = layout.layout(for: widget)
        CameraDiagnostics.shared.record("ride_hud_widget_changed", fields: [
            "action": action,
            "widget_id": widget.rawValue,
            "normalized_x": value.normalizedX.formatted(.number.precision(.fractionLength(4))),
            "normalized_y": value.normalizedY.formatted(.number.precision(.fractionLength(4))),
            "scale": value.scale.formatted(.number.precision(.fractionLength(4)))
        ])
    }

    private func normalizedLimits(
        for widget: RideHUDWidgetID,
        in size: CGSize,
        baseSize: CGSize
    ) -> (x: ClosedRange<Double>, y: ClosedRange<Double>) {
        let value = layout.layout(for: widget)
        let halfWidth = baseSize.width * CGFloat(value.scale) / 2
        let halfHeight = baseSize.height * CGFloat(value.scale) / 2
        let horizontalInset = widget == .map ? min(halfWidth, size.width / 2) : max(18, halfWidth + 6)
        let xLower = min(0.5, max(0, Double(horizontalInset / max(size.width, 1))))
        let xUpper = max(xLower, min(1, Double(size.width - horizontalInset) / Double(max(size.width, 1))))
        let yLower = min(0.5, max(0, Double(max(72, halfHeight + 6) / max(size.height, 1))))
        let yUpper = max(yLower, min(1, Double((size.height - max(170, halfHeight + 6)) / max(size.height, 1))))
        return (xLower...xUpper, widget == .map
            ? HUDMapFadeLayout.verticalCenterLimits(cardHeight: halfHeight * 2, canvasSize: size)
            : yLower...yUpper)
    }

    private var dashboardMapPositionAccessibilityValue: String {
        let map = layout.layout(for: .map)
        return "Position \(map.normalizedX.formatted(.number.precision(.fractionLength(3)))), \(map.normalizedY.formatted(.number.precision(.fractionLength(3))))"
    }

    @ViewBuilder
    private func dashboardMetric(
        _ title: String,
        value: String,
        unit: String,
        widget: RideHUDWidgetID,
        canvasSize: CGSize
    ) -> some View {
        let edge = HUDMetricAlignment(normalizedCenterX: layout.layout(for: widget).normalizedX)
        let alignment: HorizontalAlignment = edge == .leading ? .leading : .trailing
        VStack(alignment: alignment, spacing: 2) {
            Rectangle()
                .fill(Color(red: 0.04, green: 0.90, blue: 0.92))
                .frame(
                    width: canvasSize.width * 0.0923,
                    height: canvasSize.height * 0.00237
                )
                .accessibilityIdentifier("shotguide.ride.hud.\(widget.rawValue).accent")
                .accessibilityLabel("\(title) accent")
            Text(title)
                .font(.system(
                    size: RideHUDDashboardLayoutMetrics.fontSize(for: .title, in: canvasSize),
                    weight: .medium
                ))
                .foregroundStyle(.white.opacity(0.82))
                .accessibilityIdentifier("shotguide.ride.hud.\(widget.rawValue).title")
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(
                        size: RideHUDDashboardLayoutMetrics.fontSize(for: .value, in: canvasSize),
                        weight: .bold,
                        design: .rounded
                    ).italic())
                    .monospacedDigit()
                    .minimumScaleFactor(0.55)
                    .lineLimit(1)
                Text(unit.uppercased())
                    .font(.system(
                        size: RideHUDDashboardLayoutMetrics.fontSize(for: .unit, in: canvasSize),
                        weight: .bold
                    ))
            }
        }
        .frame(maxWidth: .infinity, alignment: edge == .leading ? .leading : .trailing)
    }

    private var altitudeValue: String {
        telemetry?.altitudeMeters
            .map(measurementSystem.altitude(fromMeters:))
            .map { String(format: "%.0f", $0) } ?? "--"
    }

    private var gradeValue: String {
        telemetry?.gradePercent.map { String(format: "%.0f", $0) } ?? "--"
    }

    private var distanceValue: String {
        String(format: "%.2f", measurementSystem.distance(fromMeters: telemetry?.distanceMeters ?? 0))
    }

    private var paceValue: String {
        guard let speed = telemetry?.speedMetersPerSecond,
              let pace = measurementSystem.paceSecondsPerUnit(fromMetersPerSecond: speed) else { return "--" }
        let seconds = Int(pace.rounded())
        return String(format: "%d'%02d\"", seconds / 60, seconds % 60)
    }

    private var locationStatus: String {
        RideHUDLocationStatus.text(
            authorization: authorization,
            horizontalAccuracy: telemetry?.horizontalAccuracy,
            isFullAccuracy: location?.isFullAccuracy
        )
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy/MM/dd\nHH:mm:ss"
        return formatter
    }()
}

private enum RideHUDLocationStatus {
    static func text(
        authorization: CLAuthorizationStatus,
        horizontalAccuracy: Double?,
        isFullAccuracy: Bool?
    ) -> String {
        switch authorization {
        case .notDetermined:
            return "Waiting for Location Permission"
        case .denied, .restricted:
            return "Location Permission Required"
        case .authorizedAlways, .authorizedWhenInUse:
            guard let horizontalAccuracy else { return "Waiting for GPS" }
            let accuracy = String(format: "%.0f", max(0, horizontalAccuracy))
            return isFullAccuracy == true ? "GPS ±\(accuracy)m" : "Approximate GPS ±\(accuracy)m"
        @unknown default:
            return "GPS Status Unavailable"
        }
    }
}

private struct RideMapCard: View {
    let location: RideLocationSnapshot?
    let track: [RideCoordinate]
    let forceRadar: Bool
    let placement: HUDMapFadeLayout.Placement
    let layoutAccessibilityValue: String?
    let orientation: RideHUDMapOrientation

    var body: some View {
        RacingHUDMapSurface(
            location: location,
            track: track,
            forceRadar: forceRadar,
            layoutAccessibilityValue: layoutAccessibilityValue,
            placement: placement,
            orientation: orientation
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
