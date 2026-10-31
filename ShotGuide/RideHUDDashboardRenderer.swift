import CameraUI
import CameraCore
import CoreGraphics
import Foundation
import UIKit

/// Geometry shared by the live Dashboard HUD and its video derivative.
enum RideHUDDashboardLayoutMetrics {
    static func baseSize(for widget: RideHUDWidgetID, in canvasSize: CGSize, landscapePresentation: Bool = false,
                         mapDock: HUDLandscapeMapDock = .right) -> CGSize {
        if landscapePresentation {
            if widget == .map { return HUDLandscapeLayout.mapRegion(in: canvasSize, dock: mapDock).size }
            let height = canvasSize.height * (widget == .date ? 0.069 : 0.083)
            return CGSize(width: HUDLandscapeLayout.sidebar(in: canvasSize).width / 1.6, height: height)
        }
        switch widget {
        case .date:
            return CGSize(width: canvasSize.width * 0.385, height: canvasSize.height * 0.069)
        case .altitude, .speed, .grade, .pace:
            return CGSize(width: canvasSize.width * 0.385, height: canvasSize.height * 0.083)
        case .acceleration:
            return CGSize(width: canvasSize.width * 0.423, height: canvasSize.height * 0.083)
        case .distance:
            return CGSize(width: canvasSize.width * 0.436, height: canvasSize.height * 0.083)
        case .map:
            return CGSize(
                // MAPHUD1001: the default map spans the camera/HUD canvas.
                width: canvasSize.width,
                height: canvasSize.height * 0.18
            )
        }
    }

    enum TextElement {
        case date
        case title
        case value
        case unit
    }

    static func fontSize(
        for element: TextElement,
        in canvasSize: CGSize,
        scale: Double = 1
    ) -> CGFloat {
        let widthFactor: CGFloat
        switch element {
        case .date: widthFactor = 0.0385
        case .title: widthFactor = 0.031
        case .value: widthFactor = 0.074
        case .unit: widthFactor = 0.028
        }
        // GPSHUD1004: typography must fit both axes of portrait/landscape HUD
        // cards, including the date's two lines and narrow title/unit rows.
        let referenceWidth = min(canvasSize.width, canvasSize.height * 540 / 960)
        return max(1, referenceWidth * widthFactor * CGFloat(scale))
    }

    static func frame(
        for widget: RideHUDWidgetID,
        layout: RideHUDExportLayout,
        in canvasSize: CGSize
    ) -> CGRect {
        let layout = widget == .map ? layout : resolvingCollisions(layout, in: canvasSize)
        return placedFrame(for: widget, layout: layout, in: canvasSize)
    }

    static func textBounds(in size: CGSize) -> CGRect {
        CGRect(origin: .zero, size: size).insetBy(dx: size.width * 0.01, dy: size.height * 0.006)
    }

    // HUDOVL1009: the map is a background layer, not an obstacle for text cards.
    static func resolvingCollisions(_ layout: RideHUDExportLayout, in size: CGSize) -> RideHUDExportLayout {
        let ids = RideHUDWidgetID.allCases.filter {
            $0 != .map && ($0 != .grade || layout.widgets.contains { $0.id == RideHUDWidgetID.grade.rawValue })
        }
        let requested = ids.map { placedFrame(for: $0, layout: layout, in: size) }
        let bounds = layout.landscapePresentation ? HUDLandscapeLayout.sidebar(in: size) : textBounds(in: size)
        guard let frames = HUDWidgetCollisionLayout.resolve(requested, in: bounds,
            spacing: size.height * (layout.landscapePresentation ? 0.004 : 0.006)) else { return layout }
        let placements = Dictionary(uniqueKeysWithValues: zip(ids, frames))
        let widgets = layout.widgets.map { widget in
            guard let id = RideHUDWidgetID(rawValue: widget.id), let frame = placements[id] else { return widget }
            let x = layout.landscapePresentation ? (frame.midX - bounds.minX) / bounds.width : frame.midX / size.width
            let y = frame.midY / size.height
            guard abs(x - widget.normalizedX) > 1e-9 || abs(y - widget.normalizedY) > 1e-9 else { return widget }
            return RideHUDExportWidget(id: widget.id, normalizedX: x, normalizedY: y, scale: widget.scale)
        }
        return RideHUDExportLayout(style: layout.style, opacity: layout.opacity, widgets: widgets,
            mapOrientation: layout.mapOrientation, mapBackgroundEnabled: layout.mapBackgroundEnabled,
            landscapePresentation: layout.landscapePresentation)
    }

    // The caller has already resolved the normalized placement for this canvas.
    static func placedFrame(for widget: RideHUDWidgetID, layout: RideHUDExportLayout,
                            in canvasSize: CGSize) -> CGRect {
        let value = layout.widgets.first { $0.id == widget.rawValue }
        let baseSize = baseSize(for: widget, in: canvasSize, landscapePresentation: layout.landscapePresentation,
                                mapDock: layout.landscapeMapDock)
        let scale = CGFloat(HUDWidgetSizeSteps.displayScale(value?.scale ?? 1, isMap: widget == .map))
        let size = CGSize(width: baseSize.width * scale, height: baseSize.height * scale)
        if layout.landscapePresentation {
            if widget == .map {
                return HUDLandscapeLayout.mapFrame(in: canvasSize, normalizedX: value?.normalizedX ?? 0.5,
                    normalizedY: value?.normalizedY ?? 1, scale: Double(scale), dock: layout.landscapeMapDock)
            }
            let sidebar = HUDLandscapeLayout.sidebar(in: canvasSize)
            return CGRect(x: sidebar.minX + CGFloat(value?.normalizedX ?? 0.5) * sidebar.width - size.width / 2,
                y: CGFloat(value?.normalizedY ?? 0.5) * canvasSize.height - size.height / 2, width: size.width, height: size.height)
        }
        let center = widget == .map
            ? CGPoint(x: mapCenterX(normalizedX: value?.normalizedX ?? 0.5,
                                   mapWidth: size.width, canvasWidth: canvasSize.width),
                      y: mapCenterY(normalizedY: value?.normalizedY ?? 1,
                                   mapHeight: size.height, canvasSize: canvasSize, canvas: .media))
            : CGPoint(x: CGFloat(value?.normalizedX ?? 0.5) * canvasSize.width,
                      y: CGFloat(value?.normalizedY ?? 0.5) * canvasSize.height)
        return CGRect(
            x: center.x - size.width / 2,
            y: center.y - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    static func mapCenterY(normalizedY: Double, mapHeight: CGFloat, canvasSize: CGSize,
                          canvas: HUDMapFadeLayout.Canvas = .preview) -> CGFloat {
        if canvas == .media {
            return CGFloat(HUDMapFadeLayout.mediaCenterY(normalizedCenterY: normalizedY,
                cardHeight: mapHeight, canvasSize: canvasSize)) * canvasSize.height
        }
        let limits = HUDMapFadeLayout.verticalCenterLimits(cardHeight: mapHeight, canvasSize: canvasSize)
        let y = normalizedY.isFinite ? normalizedY : 0.5
        return CGFloat(min(max(y, limits.lowerBound), limits.upperBound)) * canvasSize.height
    }

    static func mapPlacement(layout: RideHUDExportLayout, in canvasSize: CGSize) -> HUDMapFadeLayout.Placement {
        let map = layout.widgets.first { $0.id == RideHUDWidgetID.map.rawValue }
        if layout.landscapePresentation {
            let scale = HUDWidgetSizeSteps.displayScale(map?.scale ?? 1, isMap: true)
            return HUDMapFadeLayout.placement(normalizedCenterY: map?.normalizedY ?? 1,
                verticalLimits: (scale / 2)...(1 - scale / 2))
        }
        let height = baseSize(for: .map, in: canvasSize).height
            * CGFloat(HUDWidgetSizeSteps.displayScale(map?.scale ?? 1, isMap: true))
        return HUDMapFadeLayout.placement(normalizedCenterY: map?.normalizedY ?? 1,
            verticalLimits: HUDMapFadeLayout.verticalCenterLimits(cardHeight: height, canvasSize: canvasSize))
    }

    // MAPHUD1001: no side inset for a full-width map; oversized maps stay centered.
    static func mapCenterX(normalizedX: Double, mapWidth: CGFloat, canvasWidth: CGFloat) -> CGFloat {
        let inset = min(mapWidth / 2, canvasWidth / 2)
        return min(max(CGFloat(normalizedX) * canvasWidth, inset), canvasWidth - inset)
    }
}

/// Core Graphics counterpart of the live Dashboard HUD. The optional map image
/// lets the processing owner provide the same map snapshot used by export.
enum RideHUDDashboardRenderer {
    private static let timestampFormatter = RideHUDTimestampFormatter()
    static func draw(
        in context: CGContext,
        canvasSize: CGSize,
        state: RideTelemetryState?,
        measurementSystem: RideMeasurementSystem,
        layout: RideHUDExportLayout,
        accelerationG: Double? = nil,
        mapImage: CGImage? = nil,
        timestamp: Date? = nil
    ) {
        guard let timestamp = timestamp ?? state?.timestamp else { return }
        let layout = RideHUDDashboardLayoutMetrics.resolvingCollisions(layout, in: canvasSize)
        let opacity = layout.opacity
        // MAPHUD1001: match the live HUD's map-behind-metrics ordering.
        if state != nil, let mapImage {
            context.saveGState()
            context.setAlpha(CGFloat(opacity))
            // HUDFADE03A: use the same UIKit orientation as the text renderer.
            let mapFrame = RideHUDDashboardLayoutMetrics.placedFrame(for: .map, layout: layout, in: canvasSize)
            UIImage(cgImage: mapImage).draw(in: HUDMapFadeLayout.renderFrame(for: mapFrame))
            let placement = RideHUDDashboardLayoutMetrics.mapPlacement(layout: layout, in: canvasSize)
            if layout.mapBackgroundEnabled && placement.hasBackground {
                // HUDEDG1008: rounded snapshot overscan can interpolate transparent
                // pixels into a flush dock. Paint its opaque edge at raster size.
                let edgeHeight = min(2, mapFrame.height)
                let edgeY = placement == .top ? mapFrame.minY : mapFrame.maxY - edgeHeight
                // Copy keeps the requested HUD opacity when replacing the edge.
                context.setBlendMode(.copy)
                context.setAlpha(1)
                context.setFillColor(RacingHUDMapStyle.dimColor.withAlphaComponent(CGFloat(opacity)).cgColor)
                context.fill(CGRect(x: mapFrame.minX, y: edgeY,
                                    width: mapFrame.width, height: edgeHeight))
            }
            context.restoreGState()
        }
        drawText(
            timestampFormatter.string(from: timestamp),
            in: RideHUDDashboardLayoutMetrics.placedFrame(for: .date, layout: layout, in: canvasSize),
            fontSize: RideHUDDashboardLayoutMetrics.fontSize(
                for: .date,
                in: canvasSize,
                scale: scale(for: .date, layout: layout)
            ),
            weight: .bold,
            color: UIColor.white.withAlphaComponent(CGFloat(opacity)),
            alignment: HUDMetricAlignment(normalizedCenterX:
                layout.landscapePresentation ? 0 : layout.widgets.first { $0.id == RideHUDWidgetID.date.rawValue }?.normalizedX ?? 0.5) == .leading ? .left : .right,
            context: context
        )

        let altitude = state?.altitudeMeters.map(measurementSystem.altitude(fromMeters:))
        let distance = state.map { measurementSystem.distance(fromMeters: $0.distanceMeters) }
        let pace = state.flatMap(measurementSystem.paceSecondsPerUnit(for:))
        drawMetric(
            "Altitude",
            value: altitude.map { String(format: "%.0f", $0) } ?? "--",
            unit: measurementSystem.altitudeUnit,
            widget: .altitude,
            layout: layout,
            canvasSize: canvasSize,
            opacity: opacity,
            context: context
        )
        drawMetric(
            String(localized: "Speed"),
            value: HUDSpeedText.format(state?.speedMetersPerSecond.map(measurementSystem.speed(fromMetersPerSecond:))),
            unit: measurementSystem.speedUnit,
            widget: .speed,
            layout: layout,
            canvasSize: canvasSize,
            opacity: opacity,
            context: context
        )
        // HUDGRD1009: keep recorded layouts without this widget unchanged.
        if layout.widgets.contains(where: { $0.id == RideHUDWidgetID.grade.rawValue }) {
            drawMetric(
                String(localized: "Grade"),
                value: state?.gradePercent.map { String(format: "%.0f", $0) } ?? "--",
                unit: "%",
                widget: .grade,
                layout: layout,
                canvasSize: canvasSize,
                opacity: opacity,
                context: context
            )
        }
        drawMetric(
            "Acceleration",
            value: accelerationG.map { String(format: "%.2f", $0) } ?? "--",
            unit: "G",
            widget: .acceleration,
            layout: layout,
            canvasSize: canvasSize,
            opacity: opacity,
            context: context
        )
        drawMetric(
            "Total Distance",
            value: distance.map { String(format: "%.2f", $0) } ?? "--",
            unit: measurementSystem.distanceUnit,
            widget: .distance,
            layout: layout,
            canvasSize: canvasSize,
            opacity: opacity,
            context: context
        )
        drawMetric(
            "Pace",
            value: pace.map(formatPace) ?? "--",
            unit: "/\(measurementSystem.distanceUnit)",
            widget: .pace,
            layout: layout,
            canvasSize: canvasSize,
            opacity: opacity,
            context: context
        )
    }

    private static func drawMetric(
        _ title: String,
        value: String,
        unit: String,
        widget: RideHUDWidgetID,
        layout: RideHUDExportLayout,
        canvasSize: CGSize,
        opacity: Double,
        context: CGContext
    ) {
        let widgetFrame = RideHUDDashboardLayoutMetrics.placedFrame(for: widget, layout: layout, in: canvasSize)
        let centerX = layout.widgets.first { $0.id == widget.rawValue }?.normalizedX ?? 0.5
        let edge = HUDMetricAlignment(normalizedCenterX: layout.landscapePresentation ? 0 : centerX)
        let alignment: NSTextAlignment = edge == .leading ? .left : .right
        let widgetScale = scale(for: widget, layout: layout)
        let parts = HUDMetricRowLayout.frames(in: widgetFrame)
        var accentFrame = parts.accent
        if edge == .trailing { accentFrame.origin.x = widgetFrame.maxX - accentFrame.width }
        context.setFillColor(UIColor(red: 0.04, green: 0.90, blue: 0.92, alpha: CGFloat(opacity)).cgColor)
        context.fill(accentFrame)
        drawText(
            title,
            in: parts.title,
            fontSize: fittedFontSize(title, in: parts.title,
                requestedSize: RideHUDDashboardLayoutMetrics.fontSize(for: .title,
                    in: canvasSize, scale: widgetScale), weight: .medium),
            weight: .medium,
            color: UIColor.white.withAlphaComponent(CGFloat(0.82 * opacity)),
            alignment: alignment,
            context: context
        )
        // HUDGAP1004: match the preview's value/unit HStack instead of drawing
        // the unit beneath the value, where it could meet the next card's accent.
        let unitText = unit.uppercased()
        let unitFontSize = fittedFontSize(unitText, in: parts.valueRow,
            requestedSize: RideHUDDashboardLayoutMetrics.fontSize(for: .unit,
                in: canvasSize, scale: widgetScale), weight: .bold)
        let unitFont = UIFont.systemFont(ofSize: unitFontSize, weight: .bold)
        let unitSize = (unitText as NSString).size(withAttributes: [.font: unitFont])
        let unitWidth = unitSize.width
        let gap = max(1, unitFontSize * 0.32)
        let availableValueFrame = CGRect(origin: parts.valueRow.origin,
            size: CGSize(width: max(1, parts.valueRow.width - unitWidth - gap), height: parts.valueRow.height))
        let valueFontSize = fittedFontSize(value, in: availableValueFrame,
            requestedSize: RideHUDDashboardLayoutMetrics.fontSize(for: .value,
                in: canvasSize, scale: widgetScale), weight: .bold)
        let valueFont = UIFont.systemFont(ofSize: valueFontSize, weight: .bold)
        let valueSize = (value as NSString).size(withAttributes: [.font: valueFont])
        let textFrames = HUDMetricRowLayout.textFrames(in: parts.valueRow,
            valueSize: CGSize(width: valueSize.width, height: max(valueSize.height, valueFont.lineHeight)),
            valueAscender: valueFont.ascender,
            unitSize: CGSize(width: unitWidth, height: max(unitSize.height, unitFont.lineHeight)),
            unitAscender: unitFont.ascender,
            alignment: edge, gap: gap)
        drawText(
            value,
            in: textFrames.value,
            fontSize: valueFontSize,
            weight: .bold,
            color: UIColor.white.withAlphaComponent(CGFloat(opacity)),
            alignment: alignment,
            context: context
        )
        drawText(
            unitText,
            in: textFrames.unit,
            fontSize: unitFontSize,
            weight: .bold,
            color: UIColor.white.withAlphaComponent(CGFloat(0.9 * opacity)),
            alignment: alignment,
            context: context
        )
    }

    private static func fittedFontSize(
        _ value: String,
        in frame: CGRect,
        requestedSize: CGFloat,
        weight: UIFont.Weight
    ) -> CGFloat {
        let baseFont = UIFont.systemFont(ofSize: max(1, requestedSize), weight: weight)
        guard frame.width.isFinite, frame.height.isFinite,
              frame.width > 0, frame.height > 0,
              baseFont.lineHeight > 0 else {
            return baseFont.pointSize
        }

        let measured = (value as NSString).size(withAttributes: [.font: baseFont])
        guard measured.width.isFinite, measured.width > 0, measured.height.isFinite else {
            return baseFont.pointSize
        }
        let fitRatio = min(1, min(frame.height / max(baseFont.lineHeight, measured.height), frame.width / measured.width))
        var fittedFont = UIFont.systemFont(
            ofSize: max(1, baseFont.pointSize * fitRatio),
            weight: weight
        )
        while fittedFont.pointSize > 1 {
            let fitted = (value as NSString).size(withAttributes: [.font: fittedFont])
            if max(fittedFont.lineHeight, fitted.height) <= frame.height, fitted.width <= frame.width {
                break
            }
            fittedFont = UIFont.systemFont(ofSize: max(1, fittedFont.pointSize - 0.25), weight: weight)
        }
        return fittedFont.pointSize
    }

    private static func scale(
        for widget: RideHUDWidgetID,
        layout: RideHUDExportLayout
    ) -> Double {
        layout.widgets.first { $0.id == widget.rawValue }?.scale ?? 1
    }

    private static func drawText(
        _ text: String,
        in frame: CGRect,
        fontSize: CGFloat,
        weight: UIFont.Weight,
        color: UIColor,
        alignment: NSTextAlignment,
        context: CGContext
    ) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byClipping
        // HUDTXT1004: match the live HUD's dark shadow over bright camera/PIP frames.
        let shadow = NSShadow()
        shadow.shadowOffset = .zero
        shadow.shadowBlurRadius = max(1, fontSize * 0.18)
        // The text's glyph alpha already attenuates the shadow.
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.85)
        (text as NSString).draw(
            in: frame,
            withAttributes: [
                .font: UIFont.systemFont(ofSize: max(1, fontSize), weight: weight),
                .foregroundColor: color,
                .shadow: shadow,
                .paragraphStyle: paragraph
            ]
        )
    }

    private static func formatPace(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < Double(Int.max) else { return "--" }
        guard seconds.isFinite, seconds > 0 else { return "--" }
        let rounded = Int(seconds.rounded())
        return String(format: "%d'%02d\"", rounded / 60, rounded % 60)
    }
}
