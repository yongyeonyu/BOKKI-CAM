@preconcurrency import AVFoundation
import CameraUI
import CoreImage
import CoreText
import CameraMediaProcessing
import Foundation
import CameraQualityRender
@preconcurrency import UIKit

// RFTOP1013A: rendering responsibility extracted without changing the pipeline.
struct RideHUDVideoLayout: Codable, Equatable, Sendable {
    let normalizedX: Double
    let normalizedY: Double
    let scale: Double
    let opacity: Double
    var dashboardLayout: RideHUDExportLayout? = nil

    static func current(defaults: UserDefaults = .standard) -> RideHUDVideoLayout {
        RideHUDVideoLayout(
            normalizedX: (defaults.object(forKey: "camera.rideHUD.normalizedX") as? NSNumber)?.doubleValue ?? 0.70,
            normalizedY: (defaults.object(forKey: "camera.rideHUD.normalizedY") as? NSNumber)?.doubleValue ?? 0.40,
            scale: min(
                max((defaults.object(forKey: "camera.rideHUD.scale") as? NSNumber)?.doubleValue ?? 1, 0.75),
                1.45
            ),
            opacity: min(
                max((defaults.object(forKey: "camera.rideHUD.opacity") as? NSNumber)?.doubleValue ?? 1, 0.35),
                1
            ),
            dashboardLayout: RideHUDLayoutSnapshot.load(defaults: defaults).exportLayout(
                style: .dashboard,
                opacity: (defaults.object(forKey: "camera.rideHUD.opacity") as? NSNumber)?.doubleValue ?? 1
            )
        )
    }
}

struct RideHUDVideoResult: Equatable, Sendable {
    let sourceURL: URL
    let fileURL: URL
    let style: RideHUDStyle
    let telemetrySampleCount: Int
}

private final class RideHUDOverlayCache: @unchecked Sendable {
    private let images = NSCache<NSString, CIImage>()

    init(countLimit: Int) {
        images.countLimit = countLimit
    }

    func image(for key: NSString, make: () -> CIImage) -> CIImage {
        if let image = images.object(forKey: key) { return image }
        let image = make()
        images.setObject(image, forKey: key)
        return image
    }
}

/// PIPBG1003A: Immutable HUD inputs shared with the fused PiP video compositor.
/// It evaluates telemetry and uses the same 5 Hz overlay cache as the standalone
/// HUD export, so the fused path keeps the existing HUD drawing and map contract.
/// LITE1103 (user): the HUD is drawn again only when something it shows changes. Each value is kept a little finer
/// than it is printed, in every unit, so a change on screen always changes this.
struct RideHUDOverlaySignature: Hashable {
    let second: Int
    let hasLocation: Bool
    let speed: Int?
    let altitude: Int?
    let distance: Int?
    let grade: Int?
    let acceleration: Int?
    let pace: Int?
    let map: ObjectIdentifier?

    init(state: RideTelemetryState?, timestamp: Date, mapImage: CGImage?) {
        func kept(_ value: Double?, per unit: Double) -> Int? {
            guard let value, value.isFinite else { return nil }
            return Int((value * unit).rounded())
        }
        second = Int(timestamp.timeIntervalSince1970.rounded(.down))
        hasLocation = state != nil
        speed = kept(state?.speedMetersPerSecond, per: 100)
        altitude = kept(state?.altitudeMeters, per: 10)
        distance = kept(state?.distanceMeters, per: 1)
        grade = kept(state?.gradePercent, per: 10)
        acceleration = kept(state?.accelerationG, per: 200)
        pace = kept(state?.paceSecondsPerKilometer, per: 2)
        map = mapImage.map { ObjectIdentifier($0) }
    }
}

struct RideHUDVideoCompositingContext: Sendable {
    let style: RideHUDStyle
    let measurementSystem: RideMeasurementSystem
    let timeline: RideTelemetryTimeline
    let commonStartSeconds: Double
    let layout: RideHUDVideoLayout
    let mapSnapshots: RideHUDMapSnapshotProvider.Snapshots?
    private let overlayCache: RideHUDOverlayCache

    init(
        style: RideHUDStyle,
        measurementSystem: RideMeasurementSystem,
        timeline: RideTelemetryTimeline,
        commonStartSeconds: Double,
        layout: RideHUDVideoLayout,
        mapSnapshots: RideHUDMapSnapshotProvider.Snapshots? = nil
    ) {
        self.style = style
        self.measurementSystem = measurementSystem
        self.timeline = timeline
        self.commonStartSeconds = commonStartSeconds
        self.layout = layout
        self.mapSnapshots = mapSnapshots
        overlayCache = RideHUDOverlayCache(countLimit: 24)
    }

    func overlay(atMediaSeconds mediaSeconds: Double, sourceExtent: CGRect) -> CIImage? {
        guard let timestamp = timeline.presentationTimestamp(
            atMediaSeconds: mediaSeconds,
            commonStartSeconds: commonStartSeconds
        ) else { return nil }
        let state = timeline.state(atMediaSeconds: mediaSeconds, commonStartSeconds: commonStartSeconds)
        let mapImage = state == nil ? nil : mapSnapshots?.value(atHostSeconds: commonStartSeconds + mediaSeconds)
        // GPSHUD1004: invalidate immediately at GPS loss/recovery; never show a cached map during an outage.
        let signature = RideHUDOverlaySignature(state: state, timestamp: timestamp, mapImage: mapImage)
        let cacheKey = "\(style.rawValue)-\(signature.hashValue)-\(state != nil)" as NSString
        return overlayCache.image(for: cacheKey) {
            RideHUDVideoProcessor.makeOverlayFrame(
                style: style,
                state: state,
                timestamp: timestamp,
                measurementSystem: measurementSystem,
                sourceExtent: sourceExtent,
                layout: layout,
                mapImage: mapImage
            )
        }
    }

    func rebased(by seconds: Double) -> Self {
        Self(
            style: style,
            measurementSystem: measurementSystem,
            timeline: timeline,
            commonStartSeconds: commonStartSeconds + seconds,
            layout: layout,
            mapSnapshots: mapSnapshots
        )
    }
}

actor RideHUDVideoProcessor {
    private let context: CIContext

    static func mapSnapshotSize(sourceURL: URL, layout: RideHUDVideoLayout) async throws -> CGSize? {
        guard let dashboard = layout.dashboardLayout else { return nil }
        guard let track = try await AVURLAsset(url: sourceURL).loadTracks(withMediaType: .video).first else {
            throw CaptureError.captureFailed("The HUD source video track could not be found.")
        }
        let naturalSize = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let bounds = CGRect(origin: .zero, size: naturalSize).applying(transform)
        // GPSHUD1004: higher text raster density must not enlarge the durable
        // map PNGs or consume the existing map-cache budget sooner.
        let canvasSize = CGSize(width: 540, height: 540 * abs(bounds.height) / max(abs(bounds.width), 1))
        return RideHUDDashboardLayoutMetrics.frame(for: .map, layout: dashboard, in: canvasSize).size
    }

    private let usesSoftwareRenderer: Bool

    init(usesSoftwareRenderer: Bool = false) {
        // HWPATH-H3: shared low-priority (or CPU) context instead of one per export.
        self.usesSoftwareRenderer = usesSoftwareRenderer
        context = CameraGPUResources.context(usesSoftwareRenderer ? .software : .background)
    }

    nonisolated static func makeOverlayFrame(
        style: RideHUDStyle,
        state: RideTelemetryState?,
        timestamp: Date? = nil,
        measurementSystem: RideMeasurementSystem,
        sourceExtent: CGRect,
        layout: RideHUDVideoLayout,
        mapImage: CGImage?
    ) -> CIImage {
        guard let timestamp = timestamp ?? state?.timestamp else { return .empty() }
        return makeOverlay(
            style: style,
            state: state,
            timestamp: timestamp,
            measurementSystem: measurementSystem,
            sourceExtent: sourceExtent,
            layout: layout,
            mapImage: mapImage
        )
    }

    func process(
        sourceURL: URL,
        style: RideHUDStyle,
        measurementSystem: RideMeasurementSystem,
        timeline: RideTelemetryTimeline,
        commonStartSeconds: Double,
        layout: RideHUDVideoLayout,
        mapSnapshots: RideHUDMapSnapshotProvider.Snapshots? = nil,
        metadataSnapshot: CaptureMetadataSnapshot? = nil
    ) async throws -> RideHUDVideoResult {
        guard timeline.hasPresentation else {
            throw CaptureError.captureFailed("There are no HUD telemetry samples.")
        }
        let asset = AVURLAsset(url: sourceURL)
        guard try await asset.loadTracks(withMediaType: .video).first != nil else {
            throw CaptureError.captureFailed("The HUD source video track could not be found.")
        }
        let duration = try await asset.load(.duration)
        guard duration.isNumeric, duration.seconds > 0 else {
            throw CaptureError.captureFailed("The HUD source video duration is not valid.")
        }
        if style == .dashboard, layout.dashboardLayout != nil,
           !timeline.samples.isEmpty, mapSnapshots == nil {
            throw CaptureError.captureFailed("HUD maps need to be prepared. Open the app to resume processing.")
        }
        let sourceAudio = try await asset.loadTracks(withMediaType: .audio).first
        let renderContext = context
        let hudContext = RideHUDVideoCompositingContext(style: style, measurementSystem: measurementSystem,
            timeline: timeline, commonStartSeconds: commonStartSeconds, layout: layout, mapSnapshots: mapSnapshots)
        // REVTOP1027: nothing is changed after creation, so the immutable composition suffices.
        let videoComposition = try await AVVideoComposition(applyingFiltersTo: asset) { request in
            let source = request.sourceImage.clampedToExtent()
            let mediaSeconds = max(0, request.compositionTime.seconds)
            guard let overlay = hudContext.overlay(atMediaSeconds: mediaSeconds,
                                                   sourceExtent: request.sourceImage.extent) else {
                return AVCIImageFilteringResult(
                    resultImage: source.cropped(to: request.sourceImage.extent),
                    ciContext: renderContext
                )
            }
            let result = overlay.composited(over: source).cropped(to: request.sourceImage.extent)
            return AVCIImageFilteringResult(resultImage: result, ciContext: renderContext)
        }

        let outputURL = try outputDirectory().appendingPathComponent(
            "RideHUD-\(style.rawValue)-\(UUID().uuidString).mov"
        )
        let outputMetadata = metadataSnapshot?.addingMediaFields([
            "rideHUDStyle": style.rawValue,
            "rideHUDTelemetrySampleCount": String(timeline.samples.count),
            "rideHUDCommonStartSeconds": String(commonStartSeconds),
            "rideHUDUnits": measurementSystem.rawValue,
            "guideComposited": "false"
        ]).quickTimeMetadataItems ?? []
        do {
            // SAVEHW1101 (CRITFL1005): keeps the source's rate, raster and bit depth when it can.
            let wroteAtSourceQuality = usesSoftwareRenderer ? false : try await CompositedVideoWriter.exportKeepingSourceQuality(
                asset: asset, videoComposition: videoComposition, outputURL: outputURL, metadata: outputMetadata,
                diagnostics: { CameraDiagnostics.shared.record("hud_\($0)", fields: $1) })
            if !wroteAtSourceQuality {
                guard let exporter = AVAssetExportSession(
                    asset: asset,
                    presetName: AVAssetExportPresetHEVCHighestQuality
                ) else {
                    throw CaptureError.captureFailed("The HUD composite video encoder could not be created.")
                }
                exporter.videoComposition = videoComposition
                exporter.metadata = outputMetadata
                try await withTaskCancellationHandler {
                    try Task.checkCancellation()
                    try await exporter.export(to: outputURL, as: .mov)
                    try Task.checkCancellation()
                } onCancel: {
                    exporter.cancelExport()
                }
            }
            if mapSnapshots?.hasReadbackFailure == true {
                throw CaptureError.captureFailed(mapSnapshots?.readbackFailure?.localizedDescription ?? "Ride HUD map cache readback failed")
            }
            try await Self.validate(
                outputURL,
                expectedDuration: duration.seconds,
                expectsAudio: sourceAudio != nil
            )
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
        return RideHUDVideoResult(
            sourceURL: sourceURL,
            fileURL: outputURL,
            style: style,
            telemetrySampleCount: timeline.samples.count
        )
    }

    private func outputDirectory() throws -> URL {
        let directory = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("ShotGuide/RideHUD", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func makeOverlay(
        style: RideHUDStyle,
        state: RideTelemetryState?,
        timestamp: Date,
        measurementSystem: RideMeasurementSystem,
        sourceExtent: CGRect,
        layout: RideHUDVideoLayout,
        mapImage: CGImage?
    ) -> CIImage {
        var baseSize = style == .speedometer
            ? CGSize(width: 320, height: 240)
            : CGSize(width: 540, height: 960)
        if style == .dashboard, layout.dashboardLayout != nil {
            baseSize = HUDRasterSize.dashboard(for: sourceExtent.size)
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: baseSize, format: format).image { renderer in
            switch style {
            case .speedometer:
                drawSpeedometer(
                    in: renderer.cgContext,
                    size: baseSize,
                    state: state,
                    measurementSystem: measurementSystem,
                    opacity: layout.opacity
                )
            case .dashboard:
                if let dashboard = layout.dashboardLayout {
                    RideHUDDashboardRenderer.draw(
                        in: renderer.cgContext, canvasSize: baseSize,
                        state: state, measurementSystem: measurementSystem,
                        layout: dashboard, accelerationG: state?.accelerationG,
                        mapImage: state == nil ? nil : mapImage, timestamp: timestamp
                    )
                } else {
                    drawDashboard(
                        in: renderer.cgContext, size: baseSize,
                        state: state, timestamp: timestamp, measurementSystem: measurementSystem,
                        opacity: layout.opacity
                    )
                }
            }
        }
        guard let cgImage = image.cgImage else { return .empty() }
        var overlay = CIImage(cgImage: cgImage)
        let baseWidthRatio = style == .speedometer ? 0.34 : 1
        let targetWidth = sourceExtent.width * baseWidthRatio
            * (style == .dashboard && layout.dashboardLayout != nil ? 1 : layout.scale)
        let scale = targetWidth / max(baseSize.width, 1)
        overlay = overlay.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let renderedSize = CGSize(width: baseSize.width * scale, height: baseSize.height * scale)
        if style == .dashboard {
            let originX = sourceExtent.midX - renderedSize.width / 2
            let originY = sourceExtent.midY - renderedSize.height / 2
            return overlay.transformed(
                by: CGAffineTransform(translationX: originX, y: originY)
            )
        }
        let centerX = sourceExtent.minX + sourceExtent.width * layout.normalizedX
        let centerYFromTop = sourceExtent.height * layout.normalizedY
        let originX = min(
            max(centerX - renderedSize.width / 2, sourceExtent.minX),
            sourceExtent.maxX - renderedSize.width
        )
        let originY = min(
            max(sourceExtent.maxY - centerYFromTop - renderedSize.height / 2, sourceExtent.minY),
            sourceExtent.maxY - renderedSize.height
        )
        return overlay.transformed(by: CGAffineTransform(translationX: originX, y: originY))
    }

    private static func drawSpeedometer(
        in context: CGContext,
        size: CGSize,
        state: RideTelemetryState?,
        measurementSystem: RideMeasurementSystem,
        opacity: Double
    ) {
        let center = CGPoint(x: size.width * 0.46, y: size.height * 0.48)
        let radius = min(size.width, size.height) * 0.36
        context.setFillColor(UIColor.black.withAlphaComponent(0.58 * opacity).cgColor)
        context.fillEllipse(in: CGRect(
            x: center.x - radius - 20,
            y: center.y - radius - 20,
            width: radius * 2 + 40,
            height: radius * 2 + 40
        ))
        context.setLineCap(.round)
        context.setStrokeColor(UIColor.white.withAlphaComponent(0.96 * opacity).cgColor)
        context.setLineWidth(8)
        context.addArc(
            center: center,
            radius: radius,
            startAngle: 0.72 * .pi,
            endAngle: 2.28 * .pi,
            clockwise: false
        )
        context.strokePath()
        for index in 0...16 {
            let angle = 0.72 * Double.pi + (1.56 * Double.pi * Double(index) / 16)
            let inner = radius - (index.isMultiple(of: 4) ? 18 : 11)
            context.move(to: CGPoint(
                x: center.x + cos(angle) * inner,
                y: center.y + sin(angle) * inner
            ))
            context.addLine(to: CGPoint(
                x: center.x + cos(angle) * radius,
                y: center.y + sin(angle) * radius
            ))
        }
        context.setLineWidth(3)
        context.strokePath()

        let speed = state?.speedMetersPerSecond.map(measurementSystem.speed(fromMetersPerSecond:))
        let value = speed.map { String(format: $0 >= 100 ? "%.0f" : "%.1f", $0) } ?? "--"
        drawText(
            value,
            in: CGRect(x: 48, y: 76, width: 210, height: 74),
            font: .monospacedDigitSystemFont(ofSize: 58, weight: .bold),
            color: UIColor(cgColor: BokkiColors.accent.dark.cgColor(opacity: opacity)),
            alignment: .center
        )
        drawText(
            measurementSystem.speedUnit.uppercased(),
            in: CGRect(x: 100, y: 145, width: 106, height: 28),
            font: .monospacedSystemFont(ofSize: 17, weight: .semibold),
            color: UIColor.white.withAlphaComponent(0.9 * opacity),
            alignment: .center
        )
    }

    private static func drawDashboard(
        in context: CGContext,
        size: CGSize,
        state: RideTelemetryState?,
        timestamp: Date,
        measurementSystem: RideMeasurementSystem,
        opacity: Double
    ) {
        let speed = state?.speedMetersPerSecond.map(measurementSystem.speed(fromMetersPerSecond:))
        let altitude = state?.altitudeMeters.map(measurementSystem.altitude(fromMeters:))
        let distance = state.map { measurementSystem.distance(fromMeters: $0.distanceMeters) }
        let pace = state.flatMap(measurementSystem.paceSecondsPerUnit(for:))
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy/MM/dd\nHH:mm:ss"
        drawText(
            dateFormatter.string(from: timestamp),
            in: CGRect(x: 24, y: 70, width: 210, height: 74),
            font: .italicSystemFont(ofSize: 24),
            color: UIColor.white.withAlphaComponent(opacity),
            alignment: .left
        )
        drawMetric("Elevation", value: altitude.map { String(format: "%.0f", $0) } ?? "--", unit: measurementSystem.altitudeUnit, frame: CGRect(x: 24, y: 195, width: 190, height: 100), opacity: opacity)
        drawMetric("Grade", value: state?.gradePercent.map { String(format: "%.0f", $0) } ?? "--", unit: "%", frame: CGRect(x: 24, y: 330, width: 190, height: 100), opacity: opacity)
        drawMetric("Total distance", value: distance.map { String(format: "%.2f", $0) } ?? "--", unit: measurementSystem.distanceUnit, frame: CGRect(x: 24, y: 465, width: 220, height: 100), opacity: opacity)
        drawMetric("Speed", value: speed.map { String(format: "%.1f", $0) } ?? "--", unit: measurementSystem.speedUnit, frame: CGRect(x: 320, y: 160, width: 196, height: 100), opacity: opacity, alignment: .right)
        drawMetric("Pace", value: pace.map(formatPace) ?? "--", unit: "/\(measurementSystem.distanceUnit)", frame: CGRect(x: 310, y: 305, width: 206, height: 100), opacity: opacity, alignment: .right)
    }

    private static func drawMetric(
        _ title: String,
        value: String,
        unit: String,
        frame: CGRect,
        opacity: Double,
        alignment: NSTextAlignment = .left
    ) {
        let accent = UIColor(cgColor: BokkiColors.accent.dark.cgColor(opacity: opacity))
        let lineY = alignment == .left ? frame.minY : frame.minY
        let lineX = alignment == .left ? frame.minX : frame.maxX - 58
        let context = UIGraphicsGetCurrentContext()
        context?.setFillColor(accent.cgColor)
        context?.fill(CGRect(x: lineX, y: lineY, width: 58, height: 2))
        drawText(title, in: frame.offsetBy(dx: 0, dy: 10), font: .systemFont(ofSize: 19, weight: .medium), color: UIColor.white.withAlphaComponent(0.82 * opacity), alignment: alignment)
        drawText(value, in: frame.offsetBy(dx: 0, dy: 35), font: .italicSystemFont(ofSize: 40), color: UIColor.white.withAlphaComponent(opacity), alignment: alignment)
        drawText(unit.uppercased(), in: frame.offsetBy(dx: 0, dy: 75), font: .systemFont(ofSize: 14, weight: .semibold), color: UIColor.white.withAlphaComponent(0.9 * opacity), alignment: alignment)
    }

    private static func drawText(
        _ text: String,
        in frame: CGRect,
        font: UIFont,
        color: UIColor,
        alignment: NSTextAlignment
    ) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byClipping
        (text as NSString).draw(
            in: frame,
            withAttributes: [
                .font: font,
                .foregroundColor: color,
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

    private static func validate(
        _ url: URL,
        expectedDuration: Double,
        expectsAudio: Bool
    ) async throws {
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let duration = try await asset.load(.duration)
        guard videoTracks.count == 1,
              duration.isNumeric,
              abs(duration.seconds - expectedDuration) <= 0.35,
              !expectsAudio || audioTracks.count == 1 else {
            throw CaptureError.captureFailed("The HUD composite video readback does not match the source track.")
        }
    }
}

