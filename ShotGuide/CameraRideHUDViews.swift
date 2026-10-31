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
    let videoBounds: CGRect
    var landscapePresentation: Bool = false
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
            let displayedLayout = layout.resolvingCollisions(in: proxy.size, landscapePresentation: landscapePresentation)
            ZStack {
                editableWidget(
                    .date,
                    in: proxy.size,
                    displayedLayout: displayedLayout,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .date, in: proxy.size, landscapePresentation: landscapePresentation)
                ) {
                    // HUDFADE03A: align the full-width date text to its canvas-center side.
                    let dateEdge = HUDMetricAlignment(
                        normalizedCenterX: landscapePresentation ? 0 : displayedLayout.layout(for: .date).normalizedX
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
                    displayedLayout: displayedLayout,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .altitude, in: proxy.size, landscapePresentation: landscapePresentation)
                ) {
                    dashboardMetric("Altitude", value: altitudeValue, unit: measurementSystem.altitudeUnit, widget: .altitude, canvasSize: proxy.size, displayedLayout: displayedLayout)
                }
                editableWidget(
                    .speed,
                    in: proxy.size,
                    displayedLayout: displayedLayout,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .speed, in: proxy.size, landscapePresentation: landscapePresentation)
                ) {
                    dashboardMetric(String(localized: "Speed"), value: speedValue,
                        unit: measurementSystem.speedUnit, widget: .speed, canvasSize: proxy.size, displayedLayout: displayedLayout)
                }
                editableWidget(
                    .grade,
                    in: proxy.size,
                    displayedLayout: displayedLayout,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .grade, in: proxy.size, landscapePresentation: landscapePresentation)
                ) {
                    dashboardMetric(String(localized: "Grade"), value: gradeValue,
                        unit: "%", widget: .grade, canvasSize: proxy.size, displayedLayout: displayedLayout)
                }
                editableWidget(
                    .acceleration,
                    in: proxy.size,
                    displayedLayout: displayedLayout,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .acceleration, in: proxy.size, landscapePresentation: landscapePresentation)
                ) {
                    dashboardMetric(
                        "Acceleration",
                        value: String(format: "%.2f", levelMonitor.userAccelerationG),
                        unit: "G",
                        widget: .acceleration,
                        canvasSize: proxy.size,
                        displayedLayout: displayedLayout
                    )
                }
                editableWidget(
                    .distance,
                    in: proxy.size,
                    displayedLayout: displayedLayout,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .distance, in: proxy.size, landscapePresentation: landscapePresentation)
                ) {
                    dashboardMetric("Total Distance", value: distanceValue, unit: measurementSystem.distanceUnit, widget: .distance, canvasSize: proxy.size, displayedLayout: displayedLayout)
                }
                editableWidget(
                    .pace,
                    in: proxy.size,
                    displayedLayout: displayedLayout,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .pace, in: proxy.size, landscapePresentation: landscapePresentation)
                ) {
                    dashboardMetric("Pace", value: paceValue, unit: "/\(measurementSystem.distanceUnit)", widget: .pace, canvasSize: proxy.size, displayedLayout: displayedLayout)
                }
                editableWidget(
                    .map,
                    in: proxy.size,
                    displayedLayout: displayedLayout,
                    baseSize: mapBaseSize(in: proxy.size)
                ) {
                    RideMapCard(
                        location: RacingHUDMapStyle.mapLocation(location, telemetry: telemetry),
                        track: track,
                        forceRadar: forceMapRadar,
                        placement: HUDMapFadeLayout.placement(
                            normalizedCenterY: layout.layout(for: .map).normalizedY,
                            verticalLimits: normalizedLimits(for: .map, in: proxy.size,
                                baseSize: mapBaseSize(in: proxy.size)).y),
                        layoutAccessibilityValue: isEditing ? dashboardMapPositionAccessibilityValue : nil,
                        orientation: layout.mapOrientation,
                        backgroundEnabled: layout.mapBackgroundEnabled
                    )
                }
                .clipShape(Path(videoBounds))
                RideHUDMapCompassButton(orientation: layout.mapOrientation) {
                    layout.mapOrientation = layout.mapOrientation == .northUp ? .courseUp : .northUp
                    onLayoutChanged()
                }
                .position(mapCompassCenter(in: proxy.size))
                .clipShape(Path(videoBounds))
                .zIndex(2)
                if LaunchArguments.contains(ProcessInfo.processInfo.arguments, .uiTestRideHUDPreview) {
                    Color.clear
                        .frame(width: videoBounds.width, height: videoBounds.height)
                        .position(x: videoBounds.midX, y: videoBounds.midY)
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("HUD video region")
                        .accessibilityIdentifier("shotguide.ride.hud.videoBounds")
                }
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
        displayedLayout: RideHUDLayoutSnapshot,
        baseSize: CGSize,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let widgetLayout = displayedLayout.layout(for: widget)
        let scale = widgetLayout.displayScale(for: widget)
        let sizeStep = HUDWidgetSizeSteps.step(for: scale, isMap: widget == .map)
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
                .simultaneousGesture(widgetMagnificationGesture(for: widget, in: size))
                .accessibilityHidden(true)
            if isEditing && selectedWidget == widget {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(.yellow, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    .allowsHitTesting(false)
                sizeStepBadge(for: widget, step: sizeStep, scale: CGFloat(scale))
                Circle()
                    .fill(.yellow)
                    // HUDSIZ1009: shrinking a card must not shrink its resize target.
                    .frame(width: 24 / scale, height: 24 / scale)
                    .overlay(Circle().stroke(.black.opacity(0.65), lineWidth: 1))
                    .frame(width: 44 / scale, height: 44 / scale)
                    .contentShape(Circle())
                    .gesture(widgetResizeHandleGesture(for: widget, in: size, baseSize: baseSize))
                    .accessibilityIdentifier("shotguide.ride.hud.widget.\(widget.rawValue).resizeHandle")
                    .accessibilityLabel("Resize \(widget.title)")
                    .accessibilityHint("Drag to resize")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(4 / scale)
            }
        }
        .frame(width: baseSize.width, height: baseSize.height)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.ride.hud.widget.\(widget.rawValue)")
        .accessibilityLabel(widget.title)
        .accessibilityValue(widgetAccessibilityValue(for: widget, displayedLayout: displayedLayout))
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
        .position(widgetCenter(for: widget, in: size, baseSize: baseSize, displayedLayout: displayedLayout))
    }

    private func sizeStepBadge(for widget: RideHUDWidgetID, step: Int, scale: CGFloat) -> some View {
        // HUDSIZ1009: keep the editing readout legible even at step 0.
        HStack(spacing: 4 / scale) {
            Text("Size")
            Text(verbatim: String(step)).monospacedDigit()
        }
        .font(.system(size: 12 / scale, weight: .semibold))
        .foregroundStyle(.yellow)
        .padding(.horizontal, 6 / scale)
        .padding(.vertical, 3 / scale)
        .background(.black.opacity(0.85), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Size"))
        .accessibilityValue(String(step))
        .accessibilityIdentifier("shotguide.ride.hud.widget.\(widget.rawValue).sizeStep")
        .allowsHitTesting(false)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(4 / scale)
    }

    private func mapCompassCenter(in size: CGSize) -> CGPoint {
        let baseSize = mapBaseSize(in: size)
        let map = layout.layout(for: .map)
        let center = widgetCenter(for: .map, in: size, baseSize: baseSize)
        let width = baseSize.width * CGFloat(map.displayScale(for: .map))
        let height = baseSize.height * CGFloat(map.displayScale(for: .map))
        // The edit resize handle keeps its own upper corner.
        let inset: CGFloat = isEditing && selectedWidget == .map ? 60 : 28
        return CGPoint(x: center.x + width / 2 - min(inset, width / 2),
                       y: center.y - height / 2 + min(28, height / 2))
    }

    private func widgetAccessibilityValue(for widget: RideHUDWidgetID, displayedLayout: RideHUDLayoutSnapshot) -> String {
        let value = displayedLayout.layout(for: widget)
        let scale = value.displayScale(for: widget)
        return "Position \(value.normalizedX.formatted(.number.precision(.fractionLength(3)))), \(value.normalizedY.formatted(.number.precision(.fractionLength(3)))); Scale \(scale.formatted(.number.precision(.fractionLength(2)))); Size \(HUDWidgetSizeSteps.step(for: scale, isMap: widget == .map))"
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
        var updated = layout.resolvingCollisions(in: size, landscapePresentation: landscapePresentation).layout(for: widget)
        updated.normalizedX = min(
            max(updated.normalizedX + deltaX, limits.x.lowerBound),
            limits.x.upperBound
        )
        updated.normalizedY = min(
            max((widget == .map
                ? min(max(updated.normalizedY, limits.y.lowerBound), limits.y.upperBound)
                : updated.normalizedY) + deltaY,
                limits.y.lowerBound),
            limits.y.upperBound
        )
        if widget == .map { preserveMapDock(&updated, limits: limits.y) }
        updateWidget(updated, for: widget, in: size)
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
        let delta: Int
        switch direction {
        case .increment: delta = 1
        case .decrement: delta = -1
        @unknown default: return
        }
        onSelectionChanged(widget)
        let step = HUDWidgetSizeSteps.step(for: layout.layout(for: widget).scale, isMap: widget == .map)
        var updated = resizedWidget(widget,
            scale: HUDWidgetSizeSteps.scale(for: step + delta, isMap: widget == .map), in: size)
        updateWidget(updated, for: widget, in: size)
        let limits = normalizedLimits(for: widget, in: size, baseSize: baseSize)
        updated.normalizedX = min(
            max(updated.normalizedX, limits.x.lowerBound),
            limits.x.upperBound
        )
        updated.normalizedY = min(
            max(updated.normalizedY, limits.y.lowerBound),
            limits.y.upperBound
        )
        if widget == .map { preserveMapDock(&updated, limits: limits.y) }
        updateWidget(updated, for: widget, in: size)
        recordCommittedInteraction(for: widget, action: "accessibility_resize")
        onLayoutChanged()
    }

    private func widgetCenter(
        for widget: RideHUDWidgetID,
        in size: CGSize,
        baseSize: CGSize,
        displayedLayout: RideHUDLayoutSnapshot? = nil
    ) -> CGPoint {
        let value = (displayedLayout ?? (widget == .map ? layout : layout.resolvingCollisions(in: size, landscapePresentation: landscapePresentation))).layout(for: widget)
        let scale = value.displayScale(for: widget)
        let halfWidth = baseSize.width * CGFloat(scale) / 2
        let halfHeight = baseSize.height * CGFloat(scale) / 2
        if landscapePresentation {
            let displayed = displayedLayout ?? layout.resolvingCollisions(in: size, landscapePresentation: true)
            let frame = RideHUDDashboardLayoutMetrics.placedFrame(for: widget,
                layout: displayed.exportLayout(style: .dashboard, opacity: 1, landscapePresentation: true), in: size)
            return CGPoint(x: frame.midX, y: frame.midY)
        }
        return CGPoint(
            x: widget == .map
                ? min(max(CGFloat(value.normalizedX) * size.width,
                          videoBounds.minX + min(halfWidth, videoBounds.width / 2)),
                      videoBounds.maxX - min(halfWidth, videoBounds.width / 2))
                : CGFloat(value.normalizedX) * size.width,
            y: widget == .map
                ? HUDMapFadeLayout.previewCenterY(normalizedCenterY: value.normalizedY,
                    cardHeight: halfHeight * 2, canvasSize: size, videoBounds: videoBounds,
                    layoutCardHeight: size.height * 0.18 * CGFloat(scale))
                : CGFloat(value.normalizedY) * size.height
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
                    let current = layout.resolvingCollisions(in: size, landscapePresentation: landscapePresentation).layout(for: widget)
                    let limits = normalizedLimits(for: widget, in: size, baseSize: baseSize)
                    dragOrigins[widget] = CGPoint(
                        x: widget == .map
                            ? min(max(current.normalizedX, limits.x.lowerBound), limits.x.upperBound)
                            : current.normalizedX,
                        y: widget == .map
                            ? min(max(current.normalizedY, limits.y.lowerBound), limits.y.upperBound)
                            : current.normalizedY)
                }
                guard let origin = dragOrigins[widget] else { return }
                let limits = normalizedLimits(for: widget, in: size, baseSize: baseSize)
                var updated = layout.resolvingCollisions(in: size, landscapePresentation: landscapePresentation).layout(for: widget)
                updated.normalizedX = min(
                    max(origin.x + value.translation.width / dragWidth(for: widget, in: size), limits.x.lowerBound),
                    limits.x.upperBound
                )
                updated.normalizedY = min(
                    max(origin.y + (widget == .map && !landscapePresentation
                        ? HUDMapFadeLayout.previewDragDeltaY(translation: value.translation.height,
                            cardHeight: baseSize.height * CGFloat(updated.displayScale(for: widget)),
                            canvasSize: size, videoBounds: videoBounds,
                            layoutCardHeight: size.height * 0.18 * CGFloat(updated.displayScale(for: widget)))
                        : Double(value.translation.height / size.height)), limits.y.lowerBound),
                    limits.y.upperBound
                )
                if widget != .map, !landscapePresentation {
                    // WGSNAP1031: weak magnet onto the layout grid.
                    let scale = CGFloat(updated.displayScale(for: widget))
                    let width = baseSize.width * scale
                    let height = baseSize.height * scale
                    let frame = FloatingWidgetSnap.snapped(
                        CGRect(x: CGFloat(updated.normalizedX) * size.width - width / 2,
                               y: CGFloat(updated.normalizedY) * size.height - height / 2,
                               width: width, height: height),
                        in: CGRect(origin: .zero, size: size))
                    updated.normalizedX = min(max(Double(frame.midX / size.width), limits.x.lowerBound), limits.x.upperBound)
                    updated.normalizedY = min(max(Double(frame.midY / size.height), limits.y.lowerBound), limits.y.upperBound)
                }
                if widget == .map { preserveMapDock(&updated, limits: limits.y) }
                updateWidget(updated, for: widget, in: size)
            }
            .onEnded { value in
                guard dragOrigins.removeValue(forKey: widget) != nil else { return }
                // HUDMAPDOCK1101: in landscape, dropping the map in the right column or along the bottom docks
                // it there; the saved video uses the same dock.
                if widget == .map, landscapePresentation,
                   let dock = HUDLandscapeLayout.dock(forDropAt: value.location, in: size),
                   dock != layout.landscapeMapDock {
                    layout.landscapeMapDock = dock
                    var placed = layout.layout(for: .map)
                    placed.normalizedX = 0.5
                    placed.normalizedY = dock == .right ? 1 : 0.5
                    layout.set(placed, for: .map)
                }
                recordCommittedInteraction(for: widget, action: "drag")
                onLayoutChanged()
            }
    }

    private func widgetMagnificationGesture(for widget: RideHUDWidgetID, in size: CGSize) -> some Gesture {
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
                    scaleOrigins[widget] = layout.layout(for: widget).displayScale(for: widget)
                }
                guard let origin = scaleOrigins[widget] else { return }
                let updated = resizedWidget(widget, scale: origin * Double(value), in: size)
                updateWidget(updated, for: widget, in: size)
            }
            .onEnded { _ in
                guard scaleOrigins.removeValue(forKey: widget) != nil else { return }
                recordCommittedInteraction(for: widget, action: "pinch")
                onLayoutChanged()
            }
    }

    private func widgetResizeHandleGesture(
        for widget: RideHUDWidgetID,
        in size: CGSize,
        baseSize: CGSize
    ) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.canvasCoordinateSpace))
            .onChanged { value in
                guard isEditing, selectedWidget == widget else { return }
                activeResizeHandleWidget = widget
                if scaleOrigins[widget] == nil {
                    scaleOrigins[widget] = layout.layout(for: widget).displayScale(for: widget)
                }
                guard let origin = scaleOrigins[widget] else { return }
                let outwardDrag = max(value.translation.width, -value.translation.height)
                let denominator = max(baseSize.width, baseSize.height)
                let updated = resizedWidget(widget,
                    scale: origin + Double(outwardDrag / max(denominator, 1)), in: size)
                updateWidget(updated, for: widget, in: size)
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
        let scale = CGFloat(value.displayScale(for: widget))
        let center = widgetCenter(for: widget, in: size, baseSize: baseSize)
        let handleCenter = CGPoint(
            x: center.x + baseSize.width * scale / 2 - 26,
            y: center.y - baseSize.height * scale / 2 + 26
        )
        let hitSize: CGFloat = 44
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
            "scale": value.scale.formatted(.number.precision(.fractionLength(4))),
            "size_step": String(HUDWidgetSizeSteps.step(for: value.scale, isMap: widget == .map))
        ])
    }

    private func normalizedLimits(
        for widget: RideHUDWidgetID,
        in size: CGSize,
        baseSize: CGSize
    ) -> (x: ClosedRange<Double>, y: ClosedRange<Double>) {
        let value = layout.layout(for: widget)
        let scale = value.displayScale(for: widget)
        let halfWidth = baseSize.width * CGFloat(scale) / 2
        let halfHeight = baseSize.height * CGFloat(scale) / 2
        if landscapePresentation {
            let width = dragWidth(for: widget, in: size)
            let inset = min(0.5, Double(halfWidth / max(width, 1)))
            let yInset = min(0.5, Double(halfHeight / max(size.height, 1)))
            return (inset...(1 - inset), yInset...(1 - yInset))
        }
        let horizontalInset = widget == .map ? min(halfWidth, size.width / 2) : halfWidth + size.width * 0.01
        let xLower = min(0.5, max(0, Double(horizontalInset / max(size.width, 1))))
        let xUpper = max(xLower, min(1, Double(size.width - horizontalInset) / Double(max(size.width, 1))))
        let yLower = min(0.5, max(0, Double((halfHeight + size.height * 0.006) / max(size.height, 1))))
        let yUpper = max(yLower, min(1, Double((size.height - halfHeight - size.height * 0.006) / max(size.height, 1))))
        let mapInset = min(halfWidth, videoBounds.width / 2)
        let mapXLower = Double((videoBounds.minX + mapInset) / max(size.width, 1))
        let mapXUpper = max(mapXLower, Double((videoBounds.maxX - mapInset) / max(size.width, 1)))
        return (widget == .map ? mapXLower...mapXUpper : xLower...xUpper, widget == .map
            ? HUDMapFadeLayout.verticalCenterLimits(cardHeight: size.height * 0.18 * CGFloat(scale), canvasSize: size)
            : yLower...yUpper)
    }

    private func dragWidth(for widget: RideHUDWidgetID, in size: CGSize) -> CGFloat {
        guard landscapePresentation else { return size.width }
        return widget == .map ? HUDLandscapeLayout.mapRegion(in: size, dock: layout.landscapeMapDock).width
            : HUDLandscapeLayout.sidebar(in: size).width
    }

    private func mapBaseSize(in size: CGSize) -> CGSize {
        // HUDVPT1009: only the map changes canvas; telemetry preferences stay intact.
        landscapePresentation ? HUDLandscapeLayout.mapRegion(in: size, dock: layout.landscapeMapDock).size
            : CGSize(width: videoBounds.width, height: videoBounds.height * 0.18)
    }

    private func resizedWidget(_ widget: RideHUDWidgetID, scale: Double, in size: CGSize) -> RideHUDWidgetLayout {
        var value = layout.resolvingCollisions(in: size, landscapePresentation: landscapePresentation).layout(for: widget)
        if widget == .map {
            let limits = HUDMapFadeLayout.verticalCenterLimits(
                cardHeight: mapBaseSize(in: size).height * CGFloat(value.displayScale(for: .map)), canvasSize: size,
                canvas: landscapePresentation ? .media : .preview)
            preserveMapDock(&value, limits: limits)
        }
        value.scale = HUDWidgetSizeSteps.resizedScale(scale, isMap: widget == .map)
        return value
    }

    // HUDOVL1009: constrain the edited card without moving any other displayed card.
    private func updateWidget(_ candidate: RideHUDWidgetLayout, for widget: RideHUDWidgetID, in size: CGSize) {
        if widget == .map {
            layout.set(candidate, for: widget)
            return
        }
        var displayed = layout.resolvingCollisions(in: size, landscapePresentation: landscapePresentation)
        var candidateLayout = displayed
        candidateLayout.set(candidate, for: widget)
        let frame = RideHUDDashboardLayoutMetrics.placedFrame(for: widget,
            layout: candidateLayout.exportLayout(style: .dashboard, opacity: 1,
                landscapePresentation: landscapePresentation), in: size)
        let exported = displayed.exportLayout(style: .dashboard, opacity: 1,
            landscapePresentation: landscapePresentation)
        let obstacles = RideHUDWidgetID.allCases.filter { $0 != widget && $0 != .map }.map {
            RideHUDDashboardLayoutMetrics.placedFrame(for: $0, layout: exported, in: size)
        }
        let bounds = landscapePresentation ? HUDLandscapeLayout.sidebar(in: size)
            : RideHUDDashboardLayoutMetrics.textBounds(in: size)
        guard let placed = HUDWidgetCollisionLayout.nearest(frame, avoiding: obstacles,
            in: bounds, spacing: size.height * (landscapePresentation ? 0.004 : 0.006)) else { return }
        let x = landscapePresentation ? (placed.midX - bounds.minX) / bounds.width : placed.midX / size.width
        displayed.set(.init(normalizedX: x, normalizedY: placed.midY / size.height,
                            scale: candidate.scale), for: widget)
        if landscapePresentation {
            layout.set(displayed.layout(for: widget), for: widget)
        } else {
            layout = displayed
        }
    }

    private func preserveMapDock(_ value: inout RideHUDWidgetLayout, limits: ClosedRange<Double>) {
        switch HUDMapFadeLayout.placement(normalizedCenterY: value.normalizedY, verticalLimits: limits) {
        case .top: value.normalizedY = 0
        case .bottom: value.normalizedY = 1
        case .floating: break
        }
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
        canvasSize: CGSize,
        displayedLayout: RideHUDLayoutSnapshot
    ) -> some View {
        let edge = HUDMetricAlignment(normalizedCenterX: landscapePresentation ? 0 : displayedLayout.layout(for: widget).normalizedX)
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
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .accessibilityIdentifier("shotguide.ride.hud.\(widget.rawValue).title")
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(
                        size: RideHUDDashboardLayoutMetrics.fontSize(for: .value, in: canvasSize),
                        weight: .bold,
                        design: .rounded
                    ).italic())
                    .monospacedDigit()
                    .minimumScaleFactor(0.1)
                    .lineLimit(1)
                    .accessibilityIdentifier("shotguide.ride.hud.\(widget.rawValue).value")
                Text(unit.uppercased())
                    .font(.system(
                        size: RideHUDDashboardLayoutMetrics.fontSize(for: .unit, in: canvasSize),
                        weight: .bold
                    ))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityIdentifier("shotguide.ride.hud.\(widget.rawValue).unit")
            }
        }
        .frame(maxWidth: .infinity, alignment: edge == .leading ? .leading : .trailing)
    }

    private var altitudeValue: String {
        telemetry?.altitudeMeters
            .map(measurementSystem.altitude(fromMeters:))
            .map { String(format: "%.0f", $0) } ?? "--"
    }

    private var speedValue: String {
        HUDSpeedText.format(telemetry?.speedMetersPerSecond.map(measurementSystem.speed(fromMetersPerSecond:)))
    }

    private var gradeValue: String {
        telemetry?.gradePercent.map { String(format: "%.0f", $0) } ?? "--"
    }

    private var distanceValue: String {
        String(format: "%.2f", measurementSystem.distance(fromMeters: telemetry?.distanceMeters ?? 0))
    }

    private var paceValue: String {
        guard let pace = telemetry.flatMap(measurementSystem.paceSecondsPerUnit(for:)),
              pace >= 0, pace < Double(Int.max) else { return "--" }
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
    let backgroundEnabled: Bool

    var body: some View {
        RacingHUDMapSurface(
            location: location,
            track: track,
            forceRadar: forceRadar,
            layoutAccessibilityValue: layoutAccessibilityValue,
            placement: placement,
            orientation: orientation,
            backgroundEnabled: backgroundEnabled
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
