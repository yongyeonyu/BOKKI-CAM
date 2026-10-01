import CoreGraphics
import Foundation
import UIKit

/// Geometry shared by the live Dashboard HUD and its video derivative.
enum RideHUDDashboardLayoutMetrics {
    static func baseSize(for widget: RideHUDWidgetID, in canvasSize: CGSize) -> CGSize {
        switch widget {
        case .date:
            return CGSize(width: canvasSize.width * 0.385, height: canvasSize.height * 0.069)
        case .altitude, .grade, .pace:
            return CGSize(width: canvasSize.width * 0.385, height: canvasSize.height * 0.083)
        case .acceleration:
            return CGSize(width: canvasSize.width * 0.423, height: canvasSize.height * 0.083)
        case .distance:
            return CGSize(width: canvasSize.width * 0.436, height: canvasSize.height * 0.083)
        case .heartRate:
            return CGSize(width: canvasSize.width * 0.436, height: canvasSize.height * 0.133)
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
        return max(1, canvasSize.width * widthFactor * CGFloat(scale))
    }

    static func frame(
        for widget: RideHUDWidgetID,
        layout: RideHUDExportLayout,
        in canvasSize: CGSize
    ) -> CGRect {
        let value = layout.widgets.first { $0.id == widget.rawValue }
        let baseSize = baseSize(for: widget, in: canvasSize)
        let scale = CGFloat(value?.scale ?? 1)
        let size = CGSize(width: baseSize.width * scale, height: baseSize.height * scale)
        let center = CGPoint(
            x: widget == .map
                ? mapCenterX(normalizedX: value?.normalizedX ?? 0.5,
                             mapWidth: size.width, canvasWidth: canvasSize.width)
                : CGFloat(value?.normalizedX ?? 0.5) * canvasSize.width,
            y: CGFloat(value?.normalizedY ?? 0.5) * canvasSize.height
        )
        return CGRect(
            x: center.x - size.width / 2,
            y: center.y - size.height / 2,
            width: size.width,
            height: size.height
        )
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
    static func draw(
        in context: CGContext,
        canvasSize: CGSize,
        state: RideTelemetryState,
        measurementSystem: RideMeasurementSystem,
        layout: RideHUDExportLayout,
        accelerationG: Double? = nil,
        mapImage: CGImage? = nil
    ) {
        let opacity = layout.opacity
        // MAPHUD1001: match the live HUD's map-behind-metrics ordering.
        if let mapImage {
            context.draw(
                mapImage,
                in: RideHUDDashboardLayoutMetrics.frame(for: .map, layout: layout, in: canvasSize)
            )
        }
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.timeZone = .autoupdatingCurrent
        dateFormatter.dateFormat = "yyyy/MM/dd\nHH:mm:ss"

        drawText(
            dateFormatter.string(from: state.timestamp),
            in: RideHUDDashboardLayoutMetrics.frame(for: .date, layout: layout, in: canvasSize),
            fontSize: RideHUDDashboardLayoutMetrics.fontSize(
                for: .date,
                in: canvasSize,
                scale: scale(for: .date, layout: layout)
            ),
            color: UIColor.white.withAlphaComponent(CGFloat(opacity)),
            alignment: .left,
            context: context
        )

        let altitude = state.altitudeMeters.map(measurementSystem.altitude(fromMeters:))
        let distance = measurementSystem.distance(fromMeters: state.distanceMeters)
        let pace = state.speedMetersPerSecond.flatMap(
            measurementSystem.paceSecondsPerUnit(fromMetersPerSecond:)
        )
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
            "Grade",
            value: state.gradePercent.map { String(format: "%.0f", $0) } ?? "--",
            unit: "%",
            widget: .grade,
            layout: layout,
            canvasSize: canvasSize,
            opacity: opacity,
            context: context
        )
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
            value: String(format: "%.2f", distance),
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
            alignment: .right,
            context: context
        )
        if let heartRate = state.heartRateBPM {
            drawMetric(
                "Heart Rate",
                value: String(format: "%.0f", heartRate),
                unit: "BPM",
                widget: .heartRate,
                layout: layout,
                canvasSize: canvasSize,
                opacity: opacity,
                alignment: .right,
                context: context
            )
        }

    }

    private static func drawMetric(
        _ title: String,
        value: String,
        unit: String,
        widget: RideHUDWidgetID,
        layout: RideHUDExportLayout,
        canvasSize: CGSize,
        opacity: Double,
        alignment: NSTextAlignment = .left,
        context: CGContext
    ) {
        let widgetFrame = RideHUDDashboardLayoutMetrics.frame(for: widget, layout: layout, in: canvasSize)
        let widgetScale = scale(for: widget, layout: layout)
        let lineWidth = widgetFrame.width * 0.24
        let lineHeight = widgetFrame.height * 0.03
        let lineX = alignment == .left ? widgetFrame.minX : widgetFrame.maxX - lineWidth
        context.setFillColor(UIColor(red: 0.04, green: 0.90, blue: 0.92, alpha: CGFloat(opacity)).cgColor)
        context.fill(CGRect(x: lineX, y: widgetFrame.minY, width: lineWidth, height: lineHeight))
        drawText(
            title,
            in: CGRect(
                x: widgetFrame.minX,
                y: widgetFrame.minY + widgetFrame.height * 0.08,
                width: widgetFrame.width,
                height: widgetFrame.height * 0.28
            ),
            fontSize: RideHUDDashboardLayoutMetrics.fontSize(
                for: .title,
                in: canvasSize,
                scale: widgetScale
            ),
            color: UIColor.white.withAlphaComponent(CGFloat(0.82 * opacity)),
            alignment: alignment,
            context: context
        )
        drawText(
            value,
            in: CGRect(
                x: widgetFrame.minX,
                y: widgetFrame.minY + widgetFrame.height * 0.34,
                width: widgetFrame.width,
                height: widgetFrame.height * 0.34
            ),
            fontSize: RideHUDDashboardLayoutMetrics.fontSize(
                for: .value,
                in: canvasSize,
                scale: widgetScale
            ),
            color: UIColor.white.withAlphaComponent(CGFloat(opacity)),
            alignment: alignment,
            context: context
        )
        drawText(
            unit.uppercased(),
            in: CGRect(
                x: widgetFrame.minX,
                y: widgetFrame.minY + widgetFrame.height * 0.72,
                width: widgetFrame.width,
                height: widgetFrame.height * 0.25
            ),
            fontSize: RideHUDDashboardLayoutMetrics.fontSize(
                for: .unit,
                in: canvasSize,
                scale: widgetScale
            ),
            color: UIColor.white.withAlphaComponent(CGFloat(0.9 * opacity)),
            alignment: alignment,
            context: context
        )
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
        color: UIColor,
        alignment: NSTextAlignment,
        context: CGContext
    ) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byClipping
        (text as NSString).draw(
            in: frame,
            withAttributes: [
                .font: UIFont.systemFont(ofSize: max(1, fontSize), weight: .regular),
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]
        )
    }

    private static func formatPace(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "--" }
        let rounded = Int(seconds.rounded())
        return String(format: "%d'%02d\"", rounded / 60, rounded % 60)
    }
}
