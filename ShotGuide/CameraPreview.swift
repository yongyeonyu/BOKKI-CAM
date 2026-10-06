@preconcurrency import AVFoundation
import AudioToolbox
import CameraContracts
import CameraModesKit
import CameraPreviewKit
import CameraSessionRuntime
import SingleCameraModeRuntime
import DualAspectModeRuntime
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CameraOrientationResolution
import enum CameraCore.MultiPhotoFocusPointMapper
import struct CameraCore.OverlayVectorDocument
import enum CameraCore.HorizonLockMode
import enum CameraCore.HorizonLockGeometry
import enum CameraCore.VideoFramingGeometry
import CameraOverlayKit
import CameraMediaProcessing
import CameraUI
import MultiCameraModes
import MultiCameraModeRuntime
import CoreImage
import CoreVideo
import LUTKit
import MetalKit
import SwiftUI
import UIKit
import Vision

enum AudioWaveformInputReadiness: Equatable {
    case preparing
    case routePrepared
    case live
}


private func overlayVectorBezierPaths(
    _ document: OverlayVectorDocument,
    in rect: CGRect
) -> [(path: UIBezierPath, style: CameraOverlayStrokeStyle)] {
    let projectionRect = OverlayProjectionRect(
        x: rect.minX,
        y: rect.minY,
        width: rect.width,
        height: rect.height
    )
    return document.paths.compactMap { sourcePath in
        guard sourcePath.isRenderable,
              let projected = OverlayVectorProjector().project(
                OverlayVectorDocument(paths: [sourcePath], version: document.version),
                in: projectionRect
              ).first else { return nil }
        let result = UIBezierPath()
        guard let first = projected.points.first else { return nil }
        result.move(to: CGPoint(x: first.x, y: first.y))
        if projected.kind == .cubicBezier, projected.points.count >= 4 {
            result.addCurve(
                to: CGPoint(x: projected.points[3].x, y: projected.points[3].y),
                controlPoint1: CGPoint(x: projected.points[1].x, y: projected.points[1].y),
                controlPoint2: CGPoint(x: projected.points[2].x, y: projected.points[2].y)
            )
        } else {
            for point in projected.points.dropFirst() {
                result.addLine(to: CGPoint(x: point.x, y: point.y))
            }
        }
        if projected.closed { result.close() }
        return (result, CameraOverlayStrokeStyle(vectorPath: sourcePath))
    }
}

private func applyOverlayDocument(
    _ document: OverlayVectorDocument?,
    to container: CALayer,
    in rect: CGRect
) {
    let rendered = document.map { overlayVectorBezierPaths($0, in: rect) } ?? []
    var pathLayers = (container.sublayers ?? []).compactMap { $0 as? CAShapeLayer }
    while pathLayers.count < rendered.count {
        let pathLayer = CAShapeLayer()
        pathLayer.fillColor = UIColor.clear.cgColor
        container.addSublayer(pathLayer)
        pathLayers.append(pathLayer)
    }
    for (index, pathLayer) in pathLayers.enumerated() {
        guard rendered.indices.contains(index) else {
            pathLayer.path = nil
            pathLayer.isHidden = true
            continue
        }
        let item = rendered[index]
        pathLayer.path = item.path.cgPath
        applyGridStrokeStyle(pathLayer, style: item.style)
        pathLayer.isHidden = false
    }
    container.isHidden = rendered.isEmpty
}

private func cameraGridBezierPath(
    _ gridLayers: [CameraGridLayer],
    in size: CGSize
) -> UIBezierPath {
    let result = UIBezierPath()
    for layer in gridLayers where layer.isRenderable {
        for (start, end) in layer.segments(in: size) {
            result.move(to: start)
            result.addLine(to: end)
        }
    }
    return result
}

private func applyGridStrokeStyle(
    _ layer: CAShapeLayer,
    style: CameraOverlayStrokeStyle = .defaultGrid
) {
    layer.strokeColor = UIColor(
        red: CGFloat(style.color.red),
        green: CGFloat(style.color.green),
        blue: CGFloat(style.color.blue),
        alpha: CGFloat(style.color.alpha)
    ).cgColor
    layer.lineWidth = CGFloat(max(0.75, style.lineWidth ?? 1))
    layer.lineDashPattern = style.dash.map { NSNumber(value: $0) }
    layer.lineCap = .round
    layer.lineJoin = .round
}

struct AudioWaveformSnapshot: Identifiable, Equatable, Sendable {
    let routeID: String
    let label: String
    let samples: [Float]
    let rmsDecibels: Float
    let peakDecibels: Float
    let peakHoldDecibels: Float
    let isClipping: Bool
    let isShared: Bool
    let presentationTime: Double
    let updateSequence: UInt64
    var availabilityLabel: String? = nil

    var id: String { routeID }
}

enum EnhancedMicrophonePresentation {
    static let requiredBuiltInRouteIDs: Set<String> = [
        "enhanced.front", "enhanced.back", "enhanced.omni"
    ]

    static func hasAllBuiltInRoutes<S: Sequence>(_ routeIDs: S) -> Bool where S.Element == String {
        requiredBuiltInRouteIDs.isSubset(of: Set(routeIDs))
    }

    /// `directionalRoutes`: Front/Rear microphone ports exist only on an
    /// AVCaptureMultiCamSession (AVCaptureInput.h). A single-camera session
    /// delivers one Omni port, so MICWGT2901 hides the Front/Rear cards there
    /// instead of showing permanent "N/A" placeholders.
    static func snapshots(
        _ received: [AudioWaveformSnapshot],
        directionalRoutes: Bool = true
    ) -> [AudioWaveformSnapshot] {
        let newest = received.map(\.presentationTime).max() ?? 0
        let live = received.filter { $0.routeID.hasPrefix("enhanced.") && newest - $0.presentationTime < 1 }
        let external = live.first { $0.routeID == "enhanced.external" }
        let routes = directionalRoutes
            ? [("front", "Front"), ("back", "Rear"), ("omni", "Omni")]
            : [("omni", "Omni")]
        return routes.map { id, label in
            if external == nil, let actual = live.first(where: { $0.routeID == "enhanced.\(id)" }) { return actual }
            if id == "omni", let external {
                return AudioWaveformSnapshot(
                    routeID: "enhanced.omni", label: "Omni · External", samples: external.samples,
                    rmsDecibels: external.rmsDecibels, peakDecibels: external.peakDecibels,
                    peakHoldDecibels: external.peakHoldDecibels, isClipping: external.isClipping,
                    isShared: true, presentationTime: external.presentationTime,
                    updateSequence: external.updateSequence, availabilityLabel: "External"
                )
            }
            return AudioWaveformSnapshot(
                routeID: "enhanced.\(id)", label: label, samples: [], rmsDecibels: -80,
                peakDecibels: -80, peakHoldDecibels: -80, isClipping: false, isShared: false,
                presentationTime: 0, updateSequence: 0, availabilityLabel: "N/A"
            )
        }
    }
}

final class AudioWaveformMeter: @unchecked Sendable {
    typealias Generation = UInt64

    private struct RouteState {
        var label: String
        var points: [Float] = []
        var nextPointIndex = 0
        var rmsDecibels: Float = -80
        var peakDecibels: Float = -80
        var peakHoldDecibels: Float = -80
        var peakHoldUntilUptime = 0.0
        var displayAmplitude: Float = 0
        var isClipping = false
        var isShared = false
        var presentationTime = 0.0
        var updateSequence: UInt64 = 0
    }

    private let lock = NSLock()
    private var routes: [String: RouteState] = [:]
    private var observer: (([AudioWaveformSnapshot]) -> Void)?
    private var lastPublishedUptime = 0.0
    private var lastValidSampleUptime = 0.0
    private var generation: Generation = 0
    private let pointLimit = 48
    private let routeLimit = 8
    private let publishInterval = 1.0 / 24.0
    private let peakHoldDuration = 1.0
    private static let maximumSampleBytes = 1_048_576

    func setObserver(_ observer: @escaping ([AudioWaveformSnapshot]) -> Void) {
        lock.lock()
        self.observer = observer
        lock.unlock()
    }

    func currentGeneration() -> Generation {
        lock.lock()
        defer { lock.unlock() }
        return generation
    }

    func consume(
        _ sampleBuffer: CMSampleBuffer,
        routeID: String,
        label: String,
        isShared: Bool = false,
        generation expectedGeneration: Generation? = nil
    ) {
        lock.lock()
        let isExpectedGeneration = expectedGeneration == nil || expectedGeneration == generation
        lock.unlock()
        guard isExpectedGeneration else { return }
        guard let measurement = Self.measure(sampleBuffer) else { return }
        let uptime = ProcessInfo.processInfo.systemUptime
        let timestamp = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        var callback: (([AudioWaveformSnapshot]) -> Void)?
        var snapshots: [AudioWaveformSnapshot] = []
        var publicationGeneration: Generation = 0
        lock.lock()
        guard expectedGeneration == nil || expectedGeneration == generation else {
            lock.unlock()
            return
        }
        guard routes[routeID] != nil || routes.count < routeLimit else {
            lock.unlock()
            return
        }
        var state = routes[routeID] ?? RouteState(label: label)
        state.label = label
        state.rmsDecibels = Self.decibels(measurement.rms)
        state.peakDecibels = Self.decibels(measurement.peak)
        state.displayAmplitude = max(measurement.rms, state.displayAmplitude * 0.92)
        if state.peakDecibels >= state.peakHoldDecibels || uptime >= state.peakHoldUntilUptime {
            state.peakHoldDecibels = state.peakDecibels
            state.peakHoldUntilUptime = uptime + peakHoldDuration
        }
        state.isClipping = measurement.peak >= 0.98
        state.isShared = isShared
        state.presentationTime = timestamp.isFinite ? timestamp : 0
        state.updateSequence &+= 1
        routes[routeID] = state
        lastValidSampleUptime = uptime
        let shouldPublish = uptime - lastPublishedUptime >= publishInterval
        if shouldPublish {
            lastPublishedUptime = uptime
            for key in Array(routes.keys) {
                guard var route = routes[key] else { continue }
                if route.points.count < pointLimit {
                    route.points.append(route.displayAmplitude)
                } else {
                    route.points[route.nextPointIndex] = route.displayAmplitude
                    route.nextPointIndex = (route.nextPointIndex + 1) % pointLimit
                }
                routes[key] = route
            }
            callback = observer
            publicationGeneration = generation
            snapshots = routes.map { Self.snapshot(routeID: $0.key, state: $0.value, limit: pointLimit) }
                .sorted { $0.routeID < $1.routeID }
        }
        lock.unlock()
        guard let callback else { return }
        DispatchQueue.main.async { [weak self] in
            guard self?.isCurrent(publicationGeneration) == true else { return }
            callback(snapshots)
        }
    }

    func hasRecentValidSample(
        within interval: TimeInterval,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> Bool {
        guard interval.isFinite, interval >= 0, now.isFinite else { return false }
        lock.lock()
        defer { lock.unlock() }
        let age = now - lastValidSampleUptime
        return lastValidSampleUptime > 0 && age >= 0 && age <= interval
    }

    func reset() {
        lock.lock()
        generation &+= 1
        routes.removeAll()
        lastPublishedUptime = 0
        lastValidSampleUptime = 0
        let callback = observer
        let resetGeneration = generation
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            guard self?.isCurrent(resetGeneration) == true else { return }
            callback?([])
        }
    }

    private func isCurrent(_ expectedGeneration: Generation) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return generation == expectedGeneration
    }

    private static func snapshot(
        routeID: String,
        state: RouteState,
        limit: Int
    ) -> AudioWaveformSnapshot {
        let ordered: [Float]
        if state.points.count < limit || state.nextPointIndex == 0 {
            ordered = Array(repeating: 0, count: max(0, limit - state.points.count)) + state.points
        } else {
            ordered = Array(state.points[state.nextPointIndex...])
                + Array(state.points[..<state.nextPointIndex])
        }
        return AudioWaveformSnapshot(
            routeID: routeID,
            label: state.label,
            samples: ordered,
            rmsDecibels: state.rmsDecibels,
            peakDecibels: state.peakDecibels,
            peakHoldDecibels: state.peakHoldDecibels,
            isClipping: state.isClipping,
            isShared: state.isShared,
            presentationTime: state.presentationTime,
            updateSequence: state.updateSequence
        )
    }

    private static func measure(_ sampleBuffer: CMSampleBuffer) -> (rms: Float, peak: Float)? {
        guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer),
              let description = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription)?.pointee,
              description.mFormatID == kAudioFormatLinearPCM,
              let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return nil }
        let length = CMBlockBufferGetDataLength(blockBuffer)
        guard length > 0, length <= maximumSampleBytes else { return nil }
        var lengthAtOffset = 0
        var totalLength = 0
        var bytes: UnsafeMutablePointer<Int8>?
        let status = CMBlockBufferGetDataPointer(
            blockBuffer,
            atOffset: 0,
            lengthAtOffsetOut: &lengthAtOffset,
            totalLengthOut: &totalLength,
            dataPointerOut: &bytes
        )
        if status == kCMBlockBufferNoErr, let bytes, totalLength >= length {
            return measureBytes(
                UnsafeRawPointer(bytes),
                byteCount: length,
                description: description
            )
        }
        var copied = Data(count: length)
        let copyStatus = copied.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return OSStatus(-1) }
            return CMBlockBufferCopyDataBytes(
                blockBuffer,
                atOffset: 0,
                dataLength: length,
                destination: baseAddress
            )
        }
        guard copyStatus == kCMBlockBufferNoErr else { return nil }
        return copied.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return nil }
            return measureBytes(baseAddress, byteCount: length, description: description)
        }
    }

    private static func measureBytes(
        _ bytes: UnsafeRawPointer,
        byteCount: Int,
        description: AudioStreamBasicDescription
    ) -> (rms: Float, peak: Float)? {
        let flags = description.mFormatFlags
        let isFloat = flags & kAudioFormatFlagIsFloat != 0
        let isSigned = flags & kAudioFormatFlagIsSignedInteger != 0
        let bits = Int(description.mBitsPerChannel)
        var sumSquares = 0.0
        var peak = 0.0
        var count = 0

        func append(_ value: Double) {
            let amplitude = min(max(abs(value), 0), 1)
            sumSquares += amplitude * amplitude
            peak = max(peak, amplitude)
            count += 1
        }

        if isFloat, bits == 32 {
            let values = bytes.bindMemory(to: Float.self, capacity: byteCount / 4)
            for index in 0..<(byteCount / 4) { append(Double(values[index])) }
        } else if isFloat, bits == 64 {
            let values = bytes.bindMemory(to: Double.self, capacity: byteCount / 8)
            for index in 0..<(byteCount / 8) { append(values[index]) }
        } else if isSigned, bits == 16 {
            let values = bytes.bindMemory(to: Int16.self, capacity: byteCount / 2)
            for index in 0..<(byteCount / 2) { append(Double(values[index]) / 32_768) }
        } else if isSigned, bits == 32 {
            let values = bytes.bindMemory(to: Int32.self, capacity: byteCount / 4)
            for index in 0..<(byteCount / 4) { append(Double(values[index]) / 2_147_483_648) }
        } else if isSigned, bits == 24 {
            let values = bytes.assumingMemoryBound(to: UInt8.self)
            for index in stride(from: 0, to: byteCount - 2, by: 3) {
                var value = Int32(values[index])
                    | Int32(values[index + 1]) << 8
                    | Int32(values[index + 2]) << 16
                if value & 0x0080_0000 != 0 { value |= ~0x00FF_FFFF }
                append(Double(value) / 8_388_608)
            }
        }
        guard count > 0 else { return nil }
        return (Float(sqrt(sumSquares / Double(count))), Float(peak))
    }

    private static func decibels(_ amplitude: Float) -> Float {
        max(-80, min(0, 20 * log10(max(amplitude, 0.0001))))
    }
}

struct CameraAudioWaveformOverlay: View {
    let snapshots: [AudioWaveformSnapshot]
    let readiness: AudioWaveformInputReadiness
    let orientation: CameraInterfaceOrientation

    init(
        snapshots: [AudioWaveformSnapshot],
        readiness: AudioWaveformInputReadiness,
        orientation: CameraInterfaceOrientation = .portrait
    ) {
        self.snapshots = snapshots
        self.readiness = readiness
        self.orientation = orientation
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Audio waveform")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white.opacity(0.82))
                .padding(.horizontal, 2)

            if snapshots.isEmpty {
                HStack(spacing: 7) {
                    if readiness == .routePrepared {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        ProgressView()
                            .tint(.white)
                    }
                    Text(readiness == .routePrepared ? "Microphone ready · waiting for signal" : "Preparing microphone")
                        .font(.caption.weight(.semibold))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(minHeight: 42)
                .background(
                    .black.opacity(0.68),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .accessibilityIdentifier(
                    readiness == .routePrepared
                        ? "shotguide.audio.waveform.sample-pending"
                        : "shotguide.audio.waveform.waiting"
                )
            } else {
                ForEach(snapshots.prefix(3)) { snapshot in
                    AudioWaveformCard(snapshot: snapshot, orientation: orientation)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.audio.waveform")
    }
}

struct MultiCamAudioWaveformOverlay: View {
    let snapshots: [AudioWaveformSnapshot]
    let configuration: MultiCamPreviewConfiguration
    let orientation: CameraInterfaceOrientation

    init(
        snapshots: [AudioWaveformSnapshot],
        configuration: MultiCamPreviewConfiguration,
        orientation: CameraInterfaceOrientation = .portrait
    ) {
        self.snapshots = snapshots
        self.configuration = configuration
        self.orientation = orientation
    }

    var body: some View {
        GeometryReader { proxy in
            let frames = paneFrames(in: CGRect(origin: .zero, size: proxy.size))
            let unused = Array(
                snapshots
                    .filter { $0.routeID.localizedCaseInsensitiveContains("unused") }
                    .prefix(3)
            )

            if let snapshot = snapshot(for: .front), let frame = frames[.front] {
                paneCard(snapshot, pane: .front, frame: frame, size: proxy.size, unusedCount: unused.count)
            }
            if let snapshot = snapshot(for: .back), let frame = frames[.back] {
                paneCard(snapshot, pane: .back, frame: frame, size: proxy.size, unusedCount: unused.count)
            }
            if !unused.isEmpty {
                let controlClearance: CGFloat = proxy.size.height >= proxy.size.width ? 270 : 150
                VStack(spacing: 4) {
                    ForEach(Array(unused.enumerated()), id: \.element.id) { index, snapshot in
                        ZStack {
                            AudioWaveformCard(
                                snapshot: snapshot,
                                compact: true,
                                orientation: orientation
                            )
                        }
                            .frame(height: 48)
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("shotguide.audio.waveform.unused.\(index)")
                    }
                }
                    .frame(width: min(proxy.size.width - 36, 280))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.horizontal, 18)
                    .padding(.bottom, controlClearance)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("shotguide.audio.waveform.unused")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.audio.waveform")
    }

    private func snapshot(for pane: MultiCamPreviewPane) -> AudioWaveformSnapshot? {
        let token = pane == .front ? "front" : "back"
        return snapshots.first { $0.routeID.localizedCaseInsensitiveContains(token) }
            ?? snapshots.first(where: \.isShared)
    }

    private func paneCard(
        _ snapshot: AudioWaveformSnapshot,
        pane: MultiCamPreviewPane,
        frame: CGRect,
        size: CGSize,
        unusedCount: Int
    ) -> some View {
        let width = max(96, min(frame.width - 12, 260))
        let touchesControlEdge = frame.maxY >= size.height - 8
        let controlClearance: CGFloat = size.height >= size.width ? 270 : 150
        let bottomClearance: CGFloat = touchesControlEdge
            ? controlClearance + CGFloat(unusedCount) * 52
            : 6
        let halfHeight: CGFloat = 24
        let y = max(frame.minY + halfHeight + 8, frame.maxY - bottomClearance - halfHeight)
        return ZStack {
            AudioWaveformCard(
                snapshot: snapshot,
                compact: true,
                orientation: orientation
            )
        }
            .frame(width: width, height: halfHeight * 2)
            .position(x: frame.midX, y: y)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("shotguide.audio.waveform.\(pane.rawValue)")
    }

    private func paneFrames(in bounds: CGRect) -> [MultiCamPreviewPane: CGRect] {
        guard !bounds.isEmpty else { return [.front: .zero, .back: .zero] }
        switch configuration.mode {
        case .pictureInPicture:
            let pipFrame = configuration.pipRect.resolvedPiP(
                in: bounds,
                mask: configuration.pipMask ?? .roundedRectangle,
                referenceCanvasAspectRatio: configuration.pipReferenceCanvasAspectRatio
            )
            return [configuration.mainPane: bounds, configuration.mainPane.opposite: pipFrame]
        case .speaker:
            return splitFrames(in: bounds, mainFraction: 0.70)
        case .equalSplit:
            return splitFrames(in: bounds, mainFraction: 0.50)
        }
    }

    private func splitFrames(
        in bounds: CGRect,
        mainFraction: CGFloat
    ) -> [MultiCamPreviewPane: CGRect] {
        let spacing = min(configuration.paneSpacing, min(bounds.width, bounds.height) / 8)
        let main = configuration.mainPane
        if bounds.width >= bounds.height {
            let mainWidth = max(0, (bounds.width - spacing) * mainFraction)
            let mainFrame = CGRect(x: 0, y: 0, width: mainWidth, height: bounds.height)
            let secondaryFrame = CGRect(
                x: mainFrame.maxX + spacing,
                y: 0,
                width: max(0, bounds.width - mainFrame.maxX - spacing),
                height: bounds.height
            )
            return [main: mainFrame, main.opposite: secondaryFrame]
        }
        let mainHeight = max(0, (bounds.height - spacing) * mainFraction)
        let mainFrame = CGRect(x: 0, y: 0, width: bounds.width, height: mainHeight)
        let secondaryFrame = CGRect(
            x: 0,
            y: mainFrame.maxY + spacing,
            width: bounds.width,
            height: max(0, bounds.height - mainFrame.maxY - spacing)
        )
        return [main: mainFrame, main.opposite: secondaryFrame]
    }
}

struct DualAspectAudioWaveformOverlay: View {
    let snapshots: [AudioWaveformSnapshot]
    let orientation: CameraInterfaceOrientation

    init(
        snapshots: [AudioWaveformSnapshot],
        orientation: CameraInterfaceOrientation = .portrait
    ) {
        self.snapshots = snapshots
        self.orientation = orientation
    }

    var body: some View {
        GeometryReader { proxy in
            if let snapshot = snapshots.first(where: \.isShared) ?? snapshots.first {
                let frames = paneFrames(in: CGRect(origin: .zero, size: proxy.size))
                paneCard(snapshot, pane: .vertical, frame: frames.vertical, size: proxy.size)
                paneCard(snapshot, pane: .horizontal, frame: frames.horizontal, size: proxy.size)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.audio.waveform")
    }

    private func paneCard(
        _ snapshot: AudioWaveformSnapshot,
        pane: DualAspectPreviewPane,
        frame: CGRect,
        size: CGSize
    ) -> some View {
        let width = max(96, min(frame.width - 12, 260))
        let controlClearance: CGFloat = size.height >= size.width ? 270 : 150
        let bottomClearance: CGFloat = frame.maxY >= size.height - 8 ? controlClearance : 8
        let halfHeight: CGFloat = 24
        let y = max(frame.minY + halfHeight + 8, frame.maxY - bottomClearance - halfHeight)
        return ZStack {
            AudioWaveformCard(
                snapshot: snapshot,
                compact: true,
                orientation: orientation
            )
        }
            .frame(width: width, height: halfHeight * 2)
            .position(x: frame.midX, y: y)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("shotguide.audio.waveform.\(pane.rawValue)")
    }

    private func paneFrames(in bounds: CGRect) -> (vertical: CGRect, horizontal: CGRect) {
        let spacing: CGFloat = 2
        if bounds.width >= bounds.height {
            let width = (bounds.width - spacing) / 2
            return (
                CGRect(x: 0, y: 0, width: width, height: bounds.height),
                CGRect(x: width + spacing, y: 0, width: width, height: bounds.height)
            )
        }
        let height = (bounds.height - spacing) / 2
        return (
            CGRect(x: 0, y: 0, width: bounds.width, height: height),
            CGRect(x: 0, y: height + spacing, width: bounds.width, height: height)
        )
    }
}

struct AdjustableAudioWaveformOverlay: View {
    let snapshots: [AudioWaveformSnapshot]
    let readiness: AudioWaveformInputReadiness
    let isGlobalEditing: Bool
    let minimumTop: CGFloat
    let safeTop: CGFloat
    let safeLeading: CGFloat
    let orientation: CameraInterfaceOrientation

    init(
        snapshots: [AudioWaveformSnapshot],
        readiness: AudioWaveformInputReadiness,
        isGlobalEditing: Bool,
        minimumTop: CGFloat,
        safeTop: CGFloat = 0,
        safeLeading: CGFloat = 0,
        orientation: CameraInterfaceOrientation = .portrait
    ) {
        self.snapshots = snapshots
        self.readiness = readiness
        self.isGlobalEditing = isGlobalEditing
        self.minimumTop = minimumTop
        self.safeTop = safeTop
        self.safeLeading = safeLeading
        self.orientation = orientation
    }

    var body: some View {
        GeometryReader { proxy in
            if snapshots.isEmpty {
                CameraAudioWaveformOverlay(
                    snapshots: [],
                    readiness: readiness,
                    orientation: orientation
                )
                    .frame(width: min(max(240, proxy.size.width - CameraUIControlMetrics.audioWidgetVisualMargin * 2), 360))
                    .position(x: proxy.size.width / 2, y: proxy.size.height * 0.72)
            } else {
                ForEach(Array(visibleSnapshots.enumerated()), id: \.element.id) { index, snapshot in
                    AdjustableAudioWaveformCard(
                        snapshot: snapshot,
                        index: index,
                        slotCount: visibleSnapshots.count,
                        containerSize: proxy.size,
                        isGlobalEditing: isGlobalEditing,
                        minimumTop: minimumTop,
                        safeTop: safeTop,
                        safeLeading: safeLeading,
                        orientation: orientation
                    )
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(isGlobalEditing)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.audio.waveform")
    }

    private var visibleSnapshots: [AudioWaveformSnapshot] {
        // AIRWGT2801/MICWGT2901: take-input cards (iPhone track, AirPods) are
        // appended after the capped camera routes.
        let takeInputs = snapshots.filter { $0.routeID.hasPrefix("airpods") }
        let routes = snapshots.filter { !$0.routeID.hasPrefix("airpods") }
        return Array(routes.prefix(3)).sorted { routeRank($0.routeID) < routeRank($1.routeID) } + takeInputs
    }

    private func routeRank(_ routeID: String) -> Int {
        if routeID.localizedCaseInsensitiveContains("front") { return 0 }
        if routeID.localizedCaseInsensitiveContains("back") { return 1 }
        if routeID.localizedCaseInsensitiveContains("unused") { return 2 }
        return 3
    }
}

private struct AdjustableAudioWaveformCard: View {
    let snapshot: AudioWaveformSnapshot
    let index: Int
    let containerSize: CGSize
    let isGlobalEditing: Bool
    let minimumTop: CGFloat
    let safeTop: CGFloat
    let safeLeading: CGFloat
    let orientation: CameraInterfaceOrientation

    @AppStorage private var normalizedX: Double
    @AppStorage private var normalizedY: Double
    @AppStorage private var scale: Double
    @State private var dragOrigin: CGPoint?
    @State private var scaleOrigin: Double?
    @State private var lastOrientation: CameraInterfaceOrientation?

    init(
        snapshot: AudioWaveformSnapshot,
        index: Int,
        slotCount: Int,
        containerSize: CGSize,
        isGlobalEditing: Bool,
        minimumTop: CGFloat,
        safeTop: CGFloat,
        safeLeading: CGFloat,
        orientation: CameraInterfaceOrientation
    ) {
        self.snapshot = snapshot
        self.index = index
        self.containerSize = containerSize
        self.isGlobalEditing = isGlobalEditing
        self.minimumTop = minimumTop
        self.safeTop = safeTop
        self.safeLeading = safeLeading
        self.orientation = orientation
        let key = Self.storageKey(for: snapshot.routeID)
        _normalizedX = AppStorage(
            wrappedValue: Self.defaultX(index: index, slotCount: slotCount),
            "camera.waveform.route.\(key).vertical.v1.x"
        )
        _normalizedY = AppStorage(
            wrappedValue: 0.60,
            "camera.waveform.route.\(key).vertical.v1.y"
        )
        _scale = AppStorage(
            wrappedValue: 1,
            "camera.waveform.route.\(key).vertical.v1.scale"
        )
    }

    private var isEditing: Bool { isGlobalEditing }

    var body: some View {
        let baseWidth = orientation.isLandscape ? min(180, containerSize.width * 0.40)
            : CameraUIControlMetrics.dockedPortraitAudioWidgetWidth
        let baseHeight = orientation.isLandscape ? 32 : min(96, containerSize.height * 0.14)
        let displayedScale = isEditing ? scale : 1
        let width = baseWidth * displayedScale
        let height = baseHeight * displayedScale
        let edgeMargin = CameraUIControlMetrics.audioWidgetVisualMargin
        let dockedX = safeLeading + edgeMargin + baseWidth / 2
        let dockedY = safeTop
            + CameraUIControlMetrics.secondaryMenuTopPadding
            + baseHeight / 2
            + CGFloat(index) * (baseHeight + 4)
        let x = isEditing
            ? min(max(normalizedX * containerSize.width, width / 2 + edgeMargin), containerSize.width - width / 2 - edgeMargin)
            : dockedX
        let maximumY = containerSize.height - height / 2 - edgeMargin
        let minimumY = min(maximumY, max(height / 2 + edgeMargin, minimumTop + height / 2))
        let y = isEditing
            ? min(max(normalizedY * containerSize.height, minimumY), maximumY)
            : min(dockedY, maximumY)

        AudioWaveformCard(
            snapshot: snapshot,
            compact: true,
            orientation: orientation
        )
            .frame(width: baseWidth, height: baseHeight)
            .scaleEffect(displayedScale)
            .overlay {
                if isEditing {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(.yellow, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .simultaneousGesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        guard isEditing, containerSize.width > 0, containerSize.height > 0 else { return }
                        if dragOrigin == nil {
                            dragOrigin = CGPoint(x: normalizedX, y: normalizedY)
                        }
                        guard let origin = dragOrigin else { return }
                        normalizedX = min(max(origin.x + value.translation.width / containerSize.width, 0.05), 0.95)
                        normalizedY = min(max(origin.y + value.translation.height / containerSize.height, 0.05), 0.95)
                    }
                    .onEnded { _ in
                        guard isEditing else { return }
                        dragOrigin = nil
                        recordLayout()
                    }
            )
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { value in
                        guard isEditing else { return }
                        if scaleOrigin == nil { scaleOrigin = scale }
                        guard let origin = scaleOrigin else { return }
                        scale = min(max(origin * Double(value), 0.65), 1.8)
                    }
                    .onEnded { _ in
                        guard isEditing else { return }
                        scaleOrigin = nil
                        recordLayout()
                    }
            )
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(routeAccessibilityIdentifier)
            .accessibilityHint("In edit mode, drag to move and use two fingers to resize.")
            .allowsHitTesting(isEditing)
            .onAppear { lastOrientation = orientation }
            .onChange(of: orientation) { oldOrientation, newOrientation in
                let sourceOrientation = lastOrientation ?? oldOrientation
                let point = Self.reproject(
                    CGPoint(x: normalizedX, y: normalizedY),
                    from: sourceOrientation,
                    to: newOrientation
                )
                normalizedX = point.x
                normalizedY = point.y
                lastOrientation = newOrientation
                recordLayout()
            }
            .position(x: x, y: y)
    }

    private func recordLayout() {
        CameraDiagnostics.shared.record("audio_waveform_layout_changed", fields: [
            "route_id": snapshot.routeID,
            "orientation": UIDevice.current.orientation.rawValue.description,
            "normalized_x": normalizedX.formatted(.number.precision(.fractionLength(3))),
            "normalized_y": normalizedY.formatted(.number.precision(.fractionLength(3))),
            "scale": scale.formatted(.number.precision(.fractionLength(2))),
            "layout": orientation.isLandscape ? "horizontal_level_meter" : "vertical_level_meter"
        ])
    }

    private static func storageKey(for routeID: String) -> String {
        routeID.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: "-")
    }

    private static func reproject(
        _ point: CGPoint,
        from source: CameraInterfaceOrientation,
        to destination: CameraInterfaceOrientation
    ) -> CGPoint {
        let turns = (quarterTurns(destination) - quarterTurns(source) + 4) % 4
        switch turns {
        case 1: return CGPoint(x: 1 - point.y, y: point.x)
        case 2: return CGPoint(x: 1 - point.x, y: 1 - point.y)
        case 3: return CGPoint(x: point.y, y: 1 - point.x)
        default: return point
        }
    }

    private static func quarterTurns(_ orientation: CameraInterfaceOrientation) -> Int {
        switch orientation {
        case .portrait: 0
        case .landscapeRight: 1
        case .portraitUpsideDown: 2
        case .landscapeLeft: 3
        }
    }

    private var routeAccessibilityIdentifier: String {
        if snapshot.routeID.localizedCaseInsensitiveContains("front") {
            return "shotguide.audio.waveform.front"
        }
        if snapshot.routeID.localizedCaseInsensitiveContains("back") {
            return "shotguide.audio.waveform.back"
        }
        if snapshot.routeID.localizedCaseInsensitiveContains("unused") {
            return "shotguide.audio.waveform.unused"
        }
        if snapshot.routeID.localizedCaseInsensitiveContains("omni") {
            return "shotguide.audio.waveform.omni"
        }
        return "shotguide.audio.waveform.shared"
    }

    private static func defaultX(index: Int, slotCount: Int) -> Double {
        switch slotCount {
        case ...1:
            return 0.50
        case 2:
            return index == 0 ? 0.39 : 0.61
        default:
            return [0.30, 0.50, 0.70][min(index, 2)]
        }
    }
}

struct AudioWaveformCard: View {
    let snapshot: AudioWaveformSnapshot
    var compact = false
    var orientation: CameraInterfaceOrientation = .portrait

    var body: some View {
        Group {
            if orientation.isLandscape {
                HStack(spacing: 6) { content }
            } else {
                VStack(spacing: 4) { content }
            }
        }
        .foregroundStyle(.white)
        .dynamicTypeSize(.xSmall ... .large)
        .padding(.horizontal, compact ? 6 : 8)
        .padding(.vertical, compact ? 5 : 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.52), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(.white.opacity(0.12), lineWidth: 0.5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(snapshot.label), current \(Int(snapshot.rmsDecibels.rounded())) dB, peak \(Int(snapshot.peakDecibels.rounded())) dB"
        )
        .accessibilityValue(
            "\(snapshot.availabilityLabel ?? (snapshot.isClipping ? "clipping" : "live")) samples=\(snapshot.samples.count) update \(snapshot.updateSequence)"
        )
        .accessibilityIdentifier("shotguide.audio.waveform.live")
    }

    @ViewBuilder
    private var content: some View {
            Text(snapshot.label)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .frame(minWidth: orientation.isLandscape ? 38 : 0, alignment: orientation.isLandscape ? .leading : .center)
                .minimumScaleFactor(0.65)

            if orientation.isLandscape {
                HorizontalAudioLevelMeter(
                    rmsDecibels: snapshot.rmsDecibels,
                    peakDecibels: snapshot.peakDecibels,
                    peakHoldDecibels: snapshot.peakHoldDecibels,
                    isClipping: snapshot.isClipping,
                    color: waveformColor,
                    updateSequence: snapshot.updateSequence
                )
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 5, maxHeight: 5)
            } else {
                VerticalAudioLevelMeter(
                    samples: snapshot.samples,
                    rmsDecibels: snapshot.rmsDecibels,
                    peakDecibels: snapshot.peakDecibels,
                    peakHoldDecibels: snapshot.peakHoldDecibels,
                    isClipping: snapshot.isClipping,
                    color: waveformColor,
                    updateSequence: snapshot.updateSequence
                )
                .frame(width: 5)
                .frame(minHeight: 42, maxHeight: .infinity)
            }

            Text(levelText)
                .foregroundStyle(snapshot.isClipping ? .red : .white.opacity(0.84))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .frame(minWidth: orientation.isLandscape ? 34 : 0, alignment: orientation.isLandscape ? .trailing : .center)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.65)
    }

    private var waveformColor: Color {
        if snapshot.isClipping { return .red }
        if snapshot.routeID.localizedCaseInsensitiveContains("front") { return .green }
        if snapshot.routeID.localizedCaseInsensitiveContains("back") { return .cyan }
        if snapshot.routeID.localizedCaseInsensitiveContains("unused") { return .yellow }
        if snapshot.routeID == "airpods" { return .orange }
        return .mint
    }

    private var levelText: String {
        if snapshot.updateSequence == 0, let availability = snapshot.availabilityLabel { return availability }
        if snapshot.isClipping { return "CLIP" }
        if snapshot.rmsDecibels <= -75 { return "Silence" }
        return "\(Int(snapshot.rmsDecibels.rounded())) dB"
    }

}

private struct HorizontalAudioLevelMeter: View {
    let rmsDecibels: Float
    let peakDecibels: Float
    let peakHoldDecibels: Float
    let isClipping: Bool
    let color: Color
    let updateSequence: UInt64

    var body: some View {
        GeometryReader { proxy in
            let rmsWidth = max(2, proxy.size.width * normalized(rmsDecibels))
            let peakX = proxy.size.width * normalized(peakDecibels)
            let holdX = proxy.size.width * normalized(peakHoldDecibels)

            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12))
                Capsule()
                    .fill(isClipping ? Color.red : color)
                    .frame(width: rmsWidth)
                    .animation(.linear(duration: 0.06), value: updateSequence)
                marker(at: peakX, height: proxy.size.height, opacity: 0.92)
                marker(at: holdX, height: proxy.size.height, opacity: 0.56)
            }
        }
        .accessibilityHidden(true)
    }

    private func marker(at x: CGFloat, height: CGFloat, opacity: Double) -> some View {
        Path { path in
            path.move(to: CGPoint(x: x, y: -4))
            path.addLine(to: CGPoint(x: x, y: height + 4))
        }
        .stroke(.white.opacity(opacity), lineWidth: opacity > 0.8 ? 1.4 : 0.8)
    }

    private func normalized(_ decibels: Float) -> CGFloat {
        min(1, max(0, (CGFloat(decibels) + 60) / 60))
    }
}

private struct VerticalAudioLevelMeter: View {
    let samples: [Float]
    let rmsDecibels: Float
    let peakDecibels: Float
    let peakHoldDecibels: Float
    let isClipping: Bool
    let color: Color
    let updateSequence: UInt64

    var body: some View {
        GeometryReader { proxy in
            let rmsHeight = max(2, proxy.size.height * normalized(rmsDecibels))
            let peakY = proxy.size.height * (1 - normalized(peakDecibels))
            let holdY = proxy.size.height * (1 - normalized(peakHoldDecibels))

            ZStack(alignment: .bottom) {
                Capsule()
                    .fill(.white.opacity(0.12))

                VStack(spacing: 0) {
                    Rectangle()
                        .fill(.red.opacity(0.22))
                        .frame(height: proxy.size.height * 0.10)
                    Spacer(minLength: 0)
                }
                .clipShape(Capsule())

                Capsule()
                    .fill(isClipping ? Color.red : color)
                    .frame(height: rmsHeight)
                    .animation(.linear(duration: 0.06), value: updateSequence)

                Path { path in
                    guard samples.count > 1 else { return }
                    let centerX = proxy.size.width / 2
                    let step = proxy.size.height / CGFloat(samples.count - 1)
                    for (index, sample) in samples.enumerated() {
                        let y = CGFloat(index) * step
                        let halfWidth = max(0.75, proxy.size.width * normalizedSample(sample) / 2)
                        path.move(to: CGPoint(x: centerX - halfWidth, y: y))
                        path.addLine(to: CGPoint(x: centerX + halfWidth, y: y))
                    }
                }
                .stroke(color, lineWidth: 1.2)
                .animation(.linear(duration: 0.06), value: updateSequence)

                Path { path in
                    path.move(to: CGPoint(x: -4, y: peakY))
                    path.addLine(to: CGPoint(x: proxy.size.width + 4, y: peakY))
                }
                .stroke(.white.opacity(0.92), lineWidth: 1.4)

                Path { path in
                    path.move(to: CGPoint(x: -4, y: holdY))
                    path.addLine(to: CGPoint(x: proxy.size.width + 4, y: holdY))
                }
                .stroke(.white.opacity(0.56), style: StrokeStyle(lineWidth: 0.8, dash: [3, 2]))
            }
        }
        .accessibilityHidden(true)
    }

    private func normalized(_ decibels: Float) -> CGFloat {
        min(1, max(0, (CGFloat(decibels) + 60) / 60))
    }

    private func normalizedSample(_ amplitude: Float) -> CGFloat {
        let decibels = 20 * log10(max(CGFloat(amplitude), 0.001))
        return min(1, max(0, (decibels + 60) / 60))
    }
}

/// Receives the camera's native pixel buffers and exposes only the newest frame.
final class CameraSensorDriver: NSObject,
    AVCaptureVideoDataOutputSampleBufferDelegate,
    AVCaptureDepthDataOutputDelegate,
    @unchecked Sendable {
    struct FrameProgress: Sendable {
        let sequence: UInt64
        let presentationTimestamp: CMTime?
        let deliveryUptime: TimeInterval?
        let generation: UInt64
    }

    struct FrameSnapshot: @unchecked Sendable {
        let pixelBuffer: CVPixelBuffer
        let sequence: UInt64
        let presentationTimestamp: CMTime?
    }

    struct DepthFrame: @unchecked Sendable {
        let pixelBuffer: CVPixelBuffer
        let timestamp: CMTime
    }

    private enum OwnedBufferCopyFailure: String, Equatable {
        case poolAllocation = "pool_allocation"
        case directAllocation = "direct_allocation"
        case poolUnavailable = "pool_unavailable"
        case pixelCopy = "pixel_copy"
    }

    private enum OwnedBufferCopyResult {
        case success(CVPixelBuffer)
        case failure(OwnedBufferCopyFailure, allocationStatus: CVReturn? = nil)
    }

    private let lock = NSLock()
    private var latestBuffer: CVPixelBuffer?
    private var latestPresentationTimestamp: CMTime?
    private var latestDepthFrame: DepthFrame?
    private var lastDepthNormalizationUptime: TimeInterval = 0
    private var orientationResolution: CameraOrientationResolution?
    private var previewOrientationTarget: CameraOrientationResolution?
    private var previewOrientationObservers: [UUID: () -> Void] = [:]
    private var recentBuffers: [CVPixelBuffer] = []
    private var recentFrameProgress: [FrameProgress] = []
    private let frameProgressHistoryLimit = 256
    private var liveFrameHandlers: [UUID: (CVPixelBuffer, CMTime) -> Void] = [:]
    private var liveFrameBufferAllowances: [UUID: Int] = [:]
    private var frameSequence: UInt64 = 0
    private var frameDeliveryEnabled = true
    private var frameDeliveryGeneration: UInt64 = 0
    private var frameCopyPolicy: CameraPreviewFrameCopyPolicy = .fullRate
    private var lastResolvedCopyCadence = CameraPreviewProcessingCadence.resolve(
        thermalState: .nominal,
        lowPowerMode: false
    )
    private var copyCadenceResolvedUptime: TimeInterval = 0
    private var activeCopyCadence: CameraPreviewProcessingCadence?
    private var nextEligibleCopyUptime: TimeInterval?
    private var inputFrameCount: UInt64 = 0
    private var cadenceSkippedFrameCount: UInt64 = 0
    private var bufferAllocationFailureCount: UInt64 = 0
    private var pixelCopyFailureCount: UInt64 = 0
    private var staleFrameDropCount: UInt64 = 0
    private var lastCopyFailureDiagnosticUptime: TimeInterval = 0
    private var lastCopyCadenceDiagnosticUptime: TimeInterval = 0
    private let diagnosticLabel: String
    var frameDiagnosticLabel: String { diagnosticLabel }
    private var lastReportedFrameSignature: String?
    private let recentBufferLimit: Int
    private var pixelBufferPool: CVPixelBufferPool?
    private var preallocatedPoolBuffers: [CVPixelBuffer] = []
    private var preparedPoolSignature: String?
    private var preparedPixelFormatType: OSType?
    private var preparedPoolMaximumBufferCount: Int?
    private var preparedPoolMinimumBufferCount: Int?
    private var requestedPoolMaximumBufferCount: Int?

    init(bufferLimit: Int = 6, diagnosticLabel: String = "single_camera") {
        recentBufferLimit = max(1, min(bufferLimit, 12))
        self.diagnosticLabel = diagnosticLabel
        super.init()
        recentBuffers.reserveCapacity(recentBufferLimit)
    }

    static func boundedPoolMaximumBufferCount(
        minimumBufferCount: Int,
        requestedMaximumBufferCount: Int,
        retainedBufferCount: Int,
        retainedConsumerBufferCount: Int = 0
    ) -> Int {
        CameraPreviewBufferPoolPolicy.maximumBufferCount(
            minimumBufferCount: minimumBufferCount,
            requestedMaximumBufferCount: requestedMaximumBufferCount,
            retainedHistoryBufferCount: retainedBufferCount,
            retainedConsumerBufferCount: retainedConsumerBufferCount
        )
    }

    func setOrientationResolution(_ resolution: CameraOrientationResolution?) {
        lock.lock()
        orientationResolution = resolution
        if resolution == nil { previewOrientationTarget = nil }
        lock.unlock()
    }

    static func resolvePreviewOrientation(
        _ target: CameraOrientationResolution,
        appliedRotation: Double,
        appliedMirroring: Bool
    ) -> CameraOrientationResolution {
        CameraOrientationResolution(
            sensor: target.sensor, canvas: target.canvas,
            mirror: target.mirror != appliedMirroring,
            physicalOrientation: target.physicalOrientation,
            previewRotationDegrees: (target.previewRotationDegrees - appliedRotation)
                * (appliedMirroring ? -1 : 1),
            captureRotationDegrees: target.captureRotationDegrees,
            orientationEpoch: target.orientationEpoch
        )
    }

    /// Maps a rendered preview point to the capture device coordinate system.
    /// The rendered orientation describes the remaining transform applied to
    /// the delivered buffer; the target orientation is the full sensor-to-
    /// display transform and is therefore the one used for focus mapping.
    static func deviceFocusPoint(
        fromDisplayPoint point: CGPoint,
        renderedOrientation: CameraOrientationResolution?,
        targetOrientation: CameraOrientationResolution?,
        fallbackRotation: CGFloat,
        fallbackMirrored: Bool
    ) -> CGPoint {
        let orientation = targetOrientation ?? renderedOrientation
        return MultiPhotoFocusPointMapper.devicePoint(
            fromDisplayPoint: point,
            videoRotationDegrees: orientation?.previewRotationDegrees
                ?? Double(fallbackRotation),
            isMirrored: orientation?.mirror ?? fallbackMirrored
        )
    }

    func setPreviewOrientationTarget(_ resolution: CameraOrientationResolution) {
        lock.lock()
        previewOrientationTarget = resolution
        let observers = Array(previewOrientationObservers.values)
        lock.unlock()
        observers.forEach { $0() }
    }

    func addPreviewOrientationObserver(_ id: UUID, callback: @escaping () -> Void) {
        lock.lock()
        previewOrientationObservers[id] = callback
        lock.unlock()
    }

    func removePreviewOrientationObserver(_ id: UUID) {
        lock.lock()
        previewOrientationObservers.removeValue(forKey: id)
        lock.unlock()
    }

    var orientationResolutionSnapshot: CameraOrientationResolution? {
        lock.lock()
        let resolution = orientationResolution
        lock.unlock()
        return resolution
    }

    var previewOrientationTargetSnapshot: CameraOrientationResolution? {
        lock.lock()
        let resolution = previewOrientationTarget
        lock.unlock()
        return resolution
    }

    func setFrameDeliveryEnabled(_ enabled: Bool) {
        lock.lock()
        let changed = frameDeliveryEnabled != enabled
        frameDeliveryEnabled = enabled
        if changed { frameDeliveryGeneration &+= 1 }
        if changed, !enabled {
            latestBuffer = nil
            latestPresentationTimestamp = nil
            latestDepthFrame = nil
            lastDepthNormalizationUptime = 0
            frameSequence = 0
            recentFrameProgress.removeAll(keepingCapacity: true)
            activeCopyCadence = nil
            nextEligibleCopyUptime = nil
            inputFrameCount = 0
            cadenceSkippedFrameCount = 0
            bufferAllocationFailureCount = 0
            pixelCopyFailureCount = 0
            staleFrameDropCount = 0
            lastCopyFailureDiagnosticUptime = 0
            recentBuffers.removeAll(keepingCapacity: false)
            pixelBufferPool = nil
            preallocatedPoolBuffers.removeAll(keepingCapacity: false)
            preparedPoolSignature = nil
            preparedPixelFormatType = nil
            preparedPoolMaximumBufferCount = nil
            preparedPoolMinimumBufferCount = nil
            requestedPoolMaximumBufferCount = nil
            lastReportedFrameSignature = nil
        }
        lock.unlock()
    }

    func setFrameCopyPolicy(_ policy: CameraPreviewFrameCopyPolicy) {
        lock.lock()
        if frameCopyPolicy != policy {
            frameCopyPolicy = policy
            activeCopyCadence = nil
            nextEligibleCopyUptime = nil
        }
        lock.unlock()
    }

    func copyMetricsSnapshot() -> (
        inputFrames: UInt64,
        deliveredFrames: UInt64,
        cadenceSkippedFrames: UInt64,
        allocationFailures: UInt64,
        pixelCopyFailures: UInt64,
        staleFrames: UInt64
    ) {
        lock.lock()
        defer { lock.unlock() }
        return (
            inputFrameCount,
            frameSequence,
            cadenceSkippedFrameCount,
            bufferAllocationFailureCount,
            pixelCopyFailureCount,
            staleFrameDropCount
        )
    }

    /// Reserves the app-owned preview/capture buffers once per sensor format.
    /// AVFoundation remains responsible for its own delivery buffers; this
    /// pool is bounded and is discarded only when the driver is discarded.
    func prepareBufferPool(
        width: Int,
        height: Int,
        pixelFormatType: OSType,
        minimumBufferCount: Int = 1,
        maximumBufferCount: Int = 6
    ) {
        guard width > 0, height > 0 else { return }
        let minimum = max(1, min(minimumBufferCount, 4))
        lock.lock()
        // LOG11O1005: a portrait renderer also retains segmentation, pending,
        // displayed and GPU frames outside recentBuffers. Reserve those leases.
        let maximum = Self.boundedPoolMaximumBufferCount(
            minimumBufferCount: minimum,
            requestedMaximumBufferCount: maximumBufferCount,
            retainedBufferCount: recentBufferLimit,
            retainedConsumerBufferCount: liveFrameBufferAllowances.values.reduce(0, +)
        )
        let signature = "\(width)x\(height):\(pixelFormatType):\(minimum):\(maximum)"
        if preparedPoolSignature == signature {
            lock.unlock()
            return
        }
        pixelBufferPool = nil
        preallocatedPoolBuffers.removeAll(keepingCapacity: false)
        preparedPoolSignature = nil
        preparedPoolMaximumBufferCount = nil
        preparedPoolMinimumBufferCount = nil
        requestedPoolMaximumBufferCount = nil
        var pool: CVPixelBufferPool?
        let poolAttributes: [String: Any] = [
            kCVPixelBufferPoolMinimumBufferCountKey as String: minimum,
            kCVPixelBufferPoolMaximumBufferAgeKey as String: 1
        ]
        let pixelBufferAttributes: [String: Any] = [
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormatType,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        let status = CVPixelBufferPoolCreate(
            kCFAllocatorDefault,
            poolAttributes as CFDictionary,
            pixelBufferAttributes as CFDictionary,
            &pool
        )
        guard status == kCVReturnSuccess, let pool else {
            lock.unlock()
            return
        }
        for _ in 0..<minimum {
            var buffer: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess,
                  let buffer else { break }
            preallocatedPoolBuffers.append(buffer)
        }
        pixelBufferPool = pool
        preparedPoolSignature = signature
        preparedPixelFormatType = pixelFormatType
        preparedPoolMaximumBufferCount = maximum
        preparedPoolMinimumBufferCount = minimum
        requestedPoolMaximumBufferCount = maximumBufferCount
        lock.unlock()
    }

    var bufferPoolReadbackValue: String {
        lock.lock()
        let value = preparedPoolSignature.map {
            "state=ready;signature=\($0);maximum=\(preparedPoolMaximumBufferCount ?? 0);preallocated=\(preallocatedPoolBuffers.count)"
        } ?? "state=unprepared"
        lock.unlock()
        return value
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        guard let sourceBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let appOwnedBuffer = Self.isAppOwnedBuffer(sampleBuffer)
        lock.lock()
        guard frameDeliveryEnabled else {
            lock.unlock()
            return
        }
        inputFrameCount &+= 1
        if frameCopyPolicy == .thermalLimitedPreview {
            let cadence = appOwnedBuffer ? lastResolvedCopyCadence : resolvedCopyCadence(at: now)
            guard frameCopyPolicy.shouldCopyBuffer(
                isAppOwnedBuffer: appOwnedBuffer,
                cadence: cadence,
                at: now,
                activeCadence: &activeCopyCadence,
                nextEligibleUptime: &nextEligibleCopyUptime
            ) else {
                cadenceSkippedFrameCount &+= 1
                let cadenceDiagnostic: [String: String]?
                if now - lastCopyCadenceDiagnosticUptime >= 5 {
                    lastCopyCadenceDiagnosticUptime = now
                    cadenceDiagnostic = [
                        "driver": diagnosticLabel,
                        "cadence_maximum_fps": String(cadence.maximumFramesPerSecond),
                        "input_frames": String(inputFrameCount),
                        "delivered_frames": String(frameSequence),
                        "cadence_skipped_frames": String(cadenceSkippedFrameCount),
                        "allocation_failures": String(bufferAllocationFailureCount),
                        "pixel_copy_failures": String(pixelCopyFailureCount),
                        "stale_frames": String(staleFrameDropCount)
                    ]
                } else {
                    cadenceDiagnostic = nil
                }
                lock.unlock()
                if let cadenceDiagnostic {
                    CameraDiagnostics.shared.record("camera_preview_copy_cadence", fields: cadenceDiagnostic)
                }
                return
            }
        }
        let deliveryGeneration = frameDeliveryGeneration
        let target = previewOrientationTarget
        lock.unlock()
        let appliedRotation = Double(connection.videoRotationAngle)
        let sourceWidth = CVPixelBufferGetWidth(sourceBuffer)
        let sourceHeight = CVPixelBufferGetHeight(sourceBuffer)
        let sourcePixelFormat = CVPixelBufferGetPixelFormatType(sourceBuffer)
        let sourceSignature = "\(sourceWidth)x\(sourceHeight):\(sourcePixelFormat)"
        if CameraDiagnostics.shared.shouldSample("frame_color_" + diagnosticLabel, interval: 1) {
            var fields = CameraDiagnostics.frameColorFields(sourceBuffer)
            fields["driver"] = diagnosticLabel
            fields["connection_rotation"] = String(appliedRotation)
            fields["connection_mirrored"] = String(connection.isVideoMirrored)
            fields["stabilization_active"] = String(connection.activeVideoStabilizationMode.rawValue)
            fields["delivery_generation"] = String(deliveryGeneration)
            fields["target_preview_angle"] = target.map { String($0.previewRotationDegrees) } ?? "none"
            CameraDiagnostics.shared.record("preview_frame_color_readback", fields: fields)
        }

        lock.lock()
        let shouldReportDimensions = lastReportedFrameSignature != sourceSignature
        if shouldReportDimensions { lastReportedFrameSignature = sourceSignature }
        lock.unlock()
        if shouldReportDimensions {
            CameraDiagnostics.shared.record("camera_preview_buffer_dimensions", fields: [
                "driver": diagnosticLabel,
                "width": String(sourceWidth),
                "height": String(sourceHeight),
                "pixel_format": String(sourcePixelFormat),
                "delivery_generation": String(deliveryGeneration)
            ])
        }
        // AVFoundation recycles its delivery buffers, so a frame that outlives
        // the callback has to be copied. Frames produced by the Horizon Lock
        // renderer are different: they come from this app's own pool and are
        // never handed back to AVFoundation, so retaining them is safe and
        // avoids a full-resolution memcpy on the capture queue for every frame.
        let pixelBuffer: CVPixelBuffer
        if appOwnedBuffer {
            pixelBuffer = sourceBuffer
        } else {
            switch makeOwnedPixelBuffer(from: sourceBuffer) {
            case let .success(owned):
                pixelBuffer = owned
            case let .failure(failure, allocationStatus):
                recordBufferCopyFailure(
                    failure,
                    allocationStatus: allocationStatus,
                    width: sourceWidth,
                    height: sourceHeight,
                    pixelFormat: sourcePixelFormat,
                    generation: deliveryGeneration,
                    at: now
                )
                return
            }
        }
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        lock.lock()
        guard frameDeliveryEnabled, frameDeliveryGeneration == deliveryGeneration else {
            staleFrameDropCount &+= 1
            lock.unlock()
            return
        }
        guard target?.orientationEpoch == previewOrientationTarget?.orientationEpoch else {
            staleFrameDropCount &+= 1
            lock.unlock()
            return
        }
        if let target {
            let resolution = Self.resolvePreviewOrientation(
                target, appliedRotation: appliedRotation, appliedMirroring: connection.isVideoMirrored
            )
            if orientationResolution != resolution {
                CameraDiagnostics.shared.record("preview_orientation_resolved", fields: [
                    "target": String(target.previewRotationDegrees),
                    "buffer_applied": String(appliedRotation),
                    "renderer_remaining": String(resolution.previewRotationDegrees),
                    "target_mirrored": String(target.mirror),
                    "buffer_mirrored": String(connection.isVideoMirrored),
                    "renderer_mirror_remaining": String(resolution.mirror),
                    "epoch": String(resolution.orientationEpoch)
                ])
            }
            orientationResolution = resolution
        }
        latestBuffer = pixelBuffer
        latestPresentationTimestamp = timestamp
        frameSequence &+= 1
        if CameraPerformanceProbe.enabled {
            recentFrameProgress.append(FrameProgress(
                sequence: frameSequence,
                presentationTimestamp: timestamp,
                deliveryUptime: now,
                generation: frameDeliveryGeneration
            ))
            if recentFrameProgress.count > frameProgressHistoryLimit {
                recentFrameProgress.removeFirst(recentFrameProgress.count - frameProgressHistoryLimit)
            }
        }
        recentBuffers.append(pixelBuffer)
        if recentBuffers.count > recentBufferLimit {
            recentBuffers.removeFirst(recentBuffers.count - recentBufferLimit)
        }
        let handlers = Array(liveFrameHandlers.values)
        lock.unlock()
        handlers.forEach { $0(pixelBuffer, timestamp) }
    }

    func depthDataOutput(
        _ output: AVCaptureDepthDataOutput,
        didOutput depthData: AVDepthData,
        timestamp: CMTime,
        connection: AVCaptureConnection
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        let interval = Self.depthNormalizationInterval(
            thermalState: ProcessInfo.processInfo.thermalState,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
        lock.lock()
        guard frameDeliveryEnabled,
              now - lastDepthNormalizationUptime >= interval else {
            lock.unlock()
            return
        }
        let deliveryGeneration = frameDeliveryGeneration
        lastDepthNormalizationUptime = now
        lock.unlock()

        guard depthData.depthDataQuality == .high else {
            lock.lock()
            if frameDeliveryGeneration == deliveryGeneration {
                latestDepthFrame = nil
            }
            lock.unlock()
            return
        }

        let metricDepth: AVDepthData
        if depthData.depthDataType == kCVPixelFormatType_DepthFloat32 {
            metricDepth = depthData
        } else {
            guard depthData.availableDepthDataTypes.contains(kCVPixelFormatType_DepthFloat32) else {
                return
            }
            metricDepth = depthData.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        }
        guard let normalized = PhotoDepthMapNormalizer.normalizedPixelBuffer(
            metricDepth.depthDataMap
        ) else { return }

        lock.lock()
        guard frameDeliveryEnabled, frameDeliveryGeneration == deliveryGeneration else {
            lock.unlock()
            return
        }
        latestDepthFrame = DepthFrame(pixelBuffer: normalized, timestamp: timestamp)
        lock.unlock()
    }

    /// True when the delivered sample buffer carries a pixel buffer that this
    /// app allocated itself, so it can be retained instead of copied.
    static func isAppOwnedBuffer(_ sampleBuffer: CMSampleBuffer) -> Bool {
        (CMGetAttachment(
            sampleBuffer,
            key: HorizonLockFrameProcessor.appOwnedBufferAttachmentKey as CFString,
            attachmentModeOut: nil
        ) as? Bool) == true || (CMGetAttachment(
            sampleBuffer, key: MultiCameraRecordingFrameQueue.ownedBufferAttachmentKey as CFString,
            attachmentModeOut: nil
        ) as? Bool) == true
    }

    private static func depthNormalizationInterval(
        thermalState: ProcessInfo.ThermalState,
        lowPowerMode: Bool
    ) -> TimeInterval {
        switch thermalState {
        case .critical: 0.8
        case .serious: 0.5
        case .fair: 0.3
        case .nominal: lowPowerMode ? 0.3 : 0.15
        @unknown default: 0.5
        }
    }

    private func resolvedCopyCadence(at uptime: TimeInterval) -> CameraPreviewProcessingCadence {
        guard uptime - copyCadenceResolvedUptime >= 0.5 else { return lastResolvedCopyCadence }
        let processInfo = ProcessInfo.processInfo
        lastResolvedCopyCadence = CameraPreviewProcessingCadence.resolve(
            thermalState: processInfo.thermalState,
            lowPowerMode: processInfo.isLowPowerModeEnabled
        )
        copyCadenceResolvedUptime = uptime
        return lastResolvedCopyCadence
    }

    private func recordBufferCopyFailure(
        _ failure: OwnedBufferCopyFailure,
        allocationStatus: CVReturn?,
        width: Int,
        height: Int,
        pixelFormat: OSType,
        generation: UInt64,
        at uptime: TimeInterval
    ) {
        lock.lock()
        guard frameDeliveryEnabled, frameDeliveryGeneration == generation else {
            lock.unlock()
            return
        }
        if failure == .pixelCopy {
            pixelCopyFailureCount &+= 1
        } else {
            bufferAllocationFailureCount &+= 1
        }
        let failureCount = bufferAllocationFailureCount + pixelCopyFailureCount
        let shouldReport = uptime - lastCopyFailureDiagnosticUptime >= 1
        if shouldReport { lastCopyFailureDiagnosticUptime = uptime }
        let cadenceSkippedFrames = cadenceSkippedFrameCount
        let poolMaximum = preparedPoolMaximumBufferCount
        let consumerAllowance = liveFrameBufferAllowances.values.reduce(0, +)
        lock.unlock()

        guard shouldReport else { return }
        CameraDiagnostics.shared.record("camera_preview_buffer_copy_failed", fields: [
            "driver": diagnosticLabel,
            "width": String(width),
            "height": String(height),
            "pixel_format": String(pixelFormat),
            "failure_reason": failure.rawValue,
            "allocation_status": allocationStatus.map { String($0) } ?? "none",
            "allocation_threshold_exceeded": String(allocationStatus == kCVReturnWouldExceedAllocationThreshold),
            "pool_maximum_buffers": poolMaximum.map { String($0) } ?? "none",
            "consumer_retained_buffer_allowance": String(consumerAllowance),
            "failure_count": String(failureCount),
            "cadence_skipped_frames": String(cadenceSkippedFrames)
        ])
    }

    private func makeOwnedPixelBuffer(from source: CVPixelBuffer) -> OwnedBufferCopyResult {
        let width = CVPixelBufferGetWidth(source)
        let height = CVPixelBufferGetHeight(source)
        let pixelFormatType = CVPixelBufferGetPixelFormatType(source)
        lock.lock()
        var pool = pixelBufferPool
        var preparedFormat = self.preparedPixelFormatType
        var preparedSignature = self.preparedPoolSignature
        var preparedMaximum = self.preparedPoolMaximumBufferCount
        lock.unlock()

        let expectedPrefix = "\(width)x\(height):\(pixelFormatType):"
        let poolMatchesSource = preparedFormat == pixelFormatType
            && preparedSignature?.hasPrefix(expectedPrefix) == true
        if !poolMatchesSource {
            prepareBufferPool(
                width: width,
                height: height,
                pixelFormatType: pixelFormatType
            )
            lock.lock()
            pool = pixelBufferPool
            preparedFormat = self.preparedPixelFormatType
            preparedSignature = self.preparedPoolSignature
            preparedMaximum = self.preparedPoolMaximumBufferCount
            lock.unlock()
        }

        var destination: CVPixelBuffer?
        let hasMatchingPool = pool != nil
            && preparedFormat == pixelFormatType
            && preparedSignature?.hasPrefix(expectedPrefix) == true
            && preparedMaximum != nil
        if hasMatchingPool, let pool, let preparedMaximum {
            let allocationAttributes: [String: Any] = [
                kCVPixelBufferPoolAllocationThresholdKey as String: preparedMaximum
            ]
            let status = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(
                kCFAllocatorDefault,
                pool,
                allocationAttributes as CFDictionary,
                &destination
            )
            // A valid pool is the ownership boundary. In particular, do not
            // bypass its threshold with an unbounded direct allocation.
            guard status == kCVReturnSuccess, destination != nil else {
                return .failure(.poolAllocation, allocationStatus: status)
            }
        } else if pool == nil {
            let status = CVPixelBufferCreate(
                kCFAllocatorDefault,
                width,
                height,
                pixelFormatType,
                [
                    kCVPixelBufferIOSurfacePropertiesKey: [:],
                    kCVPixelBufferMetalCompatibilityKey: true
                ] as CFDictionary,
                &destination
            )
            guard status == kCVReturnSuccess, destination != nil else {
                return .failure(.directAllocation, allocationStatus: status)
            }
        } else {
            return .failure(.poolUnavailable)
        }
        guard let destination else { return .failure(.directAllocation) }
        guard Self.copyPixelBuffer(source, to: destination) else { return .failure(.pixelCopy) }
        return .success(destination)
    }

    static func copyPixelBuffer(_ source: CVPixelBuffer, to destination: CVPixelBuffer) -> Bool {
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(destination, [])
        defer {
            CVPixelBufferUnlockBaseAddress(destination, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }

        let sourcePlaneCount = CVPixelBufferGetPlaneCount(source)
        let destinationPlaneCount = CVPixelBufferGetPlaneCount(destination)
        guard sourcePlaneCount == destinationPlaneCount else { return false }
        if sourcePlaneCount > 0 {
            for plane in 0..<sourcePlaneCount {
                guard let sourceBase = CVPixelBufferGetBaseAddressOfPlane(source, plane),
                      let destinationBase = CVPixelBufferGetBaseAddressOfPlane(destination, plane) else {
                    return false
                }
                let rowBytes = min(
                    CVPixelBufferGetBytesPerRowOfPlane(source, plane),
                    CVPixelBufferGetBytesPerRowOfPlane(destination, plane)
                )
                let height = min(
                    CVPixelBufferGetHeightOfPlane(source, plane),
                    CVPixelBufferGetHeightOfPlane(destination, plane)
                )
                for row in 0..<height {
                    destinationBase.advanced(by: row * CVPixelBufferGetBytesPerRowOfPlane(destination, plane))
                        .copyMemory(
                            from: sourceBase.advanced(by: row * CVPixelBufferGetBytesPerRowOfPlane(source, plane)),
                            byteCount: rowBytes
                        )
                }
            }
        } else {
            guard let sourceBase = CVPixelBufferGetBaseAddress(source),
                  let destinationBase = CVPixelBufferGetBaseAddress(destination) else {
                return false
            }
            let rowBytes = min(
                CVPixelBufferGetBytesPerRow(source),
                CVPixelBufferGetBytesPerRow(destination)
            )
            let height = min(CVPixelBufferGetHeight(source), CVPixelBufferGetHeight(destination))
            for row in 0..<height {
                destinationBase.advanced(by: row * CVPixelBufferGetBytesPerRow(destination))
                    .copyMemory(
                        from: sourceBase.advanced(by: row * CVPixelBufferGetBytesPerRow(source)),
                        byteCount: rowBytes
                    )
            }
        }
        CVBufferPropagateAttachments(source, destination)
        return true
    }

    func currentPixelBuffer() -> CVPixelBuffer? {
        lock.lock()
        let pixelBuffer = latestBuffer
        lock.unlock()
        return pixelBuffer
    }

    func currentFrameSnapshot() -> FrameSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        guard let latestBuffer else { return nil }
        return FrameSnapshot(
            pixelBuffer: latestBuffer,
            sequence: frameSequence,
            presentationTimestamp: latestPresentationTimestamp
        )
    }

    func recentPixelBuffers(limit: Int = 6) -> [CVPixelBuffer] {
        lock.lock()
        let buffers = Array(recentBuffers.suffix(max(1, min(limit, recentBufferLimit))))
        lock.unlock()
        return buffers
    }

    func currentPresentationTimestamp() -> CMTime? {
        lock.lock()
        let timestamp = latestPresentationTimestamp
        lock.unlock()
        return timestamp
    }

    func currentDepthFrame(
        matching videoTimestamp: CMTime,
        maximumDeltaSeconds: Double = 0.25
    ) -> DepthFrame? {
        lock.lock()
        let frame = latestDepthFrame
        lock.unlock()
        guard let frame,
              Self.depthTimestampIsFresh(
                videoTimestamp: videoTimestamp,
                depthTimestamp: frame.timestamp,
                maximumDeltaSeconds: maximumDeltaSeconds
              ) else { return nil }
        return frame
    }

    nonisolated static func depthTimestampIsFresh(
        videoTimestamp: CMTime,
        depthTimestamp: CMTime,
        maximumDeltaSeconds: Double
    ) -> Bool {
        guard videoTimestamp.isValid,
              depthTimestamp.isValid,
              maximumDeltaSeconds.isFinite,
              maximumDeltaSeconds >= 0 else { return false }
        let delta = abs(CMTimeGetSeconds(CMTimeSubtract(videoTimestamp, depthTimestamp)))
        return delta.isFinite && delta <= maximumDeltaSeconds
    }

    func frameProgress() -> FrameProgress {
        lock.lock()
        let progress = FrameProgress(
            sequence: frameSequence,
            presentationTimestamp: latestPresentationTimestamp,
            deliveryUptime: recentFrameProgress.last?.deliveryUptime,
            generation: frameDeliveryGeneration
        )
        lock.unlock()
        return progress
    }

    /// Returns only frames delivered after the probe's pre-transition
    /// snapshot. This observes an existing sensor-frame route and never
    /// attaches a new AVCaptureVideoDataOutput consumer.
    func frameProgressWindow(after baseline: FrameProgress, limit: Int = 256) -> [FrameProgress] {
        lock.lock()
        defer { lock.unlock() }
        let later = recentFrameProgress.filter {
            $0.generation > baseline.generation
                || ($0.generation == baseline.generation && $0.sequence > baseline.sequence)
        }
        return Array(later.suffix(max(1, min(limit, frameProgressHistoryLimit))))
    }

    @discardableResult
    func addLiveFrameHandler(
        retainedBufferAllowance: Int = 0,
        _ handler: @escaping (CVPixelBuffer, CMTime) -> Void
    ) -> UUID {
        let id = UUID()
        lock.lock()
        liveFrameHandlers[id] = handler
        liveFrameBufferAllowances[id] = max(0, min(retainedBufferAllowance, 16))
        updatePoolConsumerBudgetLocked()
        lock.unlock()
        return id
    }

    func removeLiveFrameHandler(_ id: UUID) {
        lock.lock()
        liveFrameHandlers.removeValue(forKey: id)
        liveFrameBufferAllowances.removeValue(forKey: id)
        updatePoolConsumerBudgetLocked()
        lock.unlock()
    }

    /// Changes only the allocation threshold; the existing pool and live frames
    /// remain valid when a renderer connects or disconnects.
    private func updatePoolConsumerBudgetLocked() {
        guard let minimum = preparedPoolMinimumBufferCount,
              let requestedMaximum = requestedPoolMaximumBufferCount,
              let signature = preparedPoolSignature else { return }
        let maximum = Self.boundedPoolMaximumBufferCount(
            minimumBufferCount: minimum,
            requestedMaximumBufferCount: requestedMaximum,
            retainedBufferCount: recentBufferLimit,
            retainedConsumerBufferCount: liveFrameBufferAllowances.values.reduce(0, +)
        )
        preparedPoolMaximumBufferCount = maximum
        preparedPoolSignature = signature.split(separator: ":").dropLast()
            .joined(separator: ":") + ":\(maximum)"
    }

    func discardBufferedFrames() {
        lock.lock()
        latestBuffer = nil
        latestPresentationTimestamp = nil
        latestDepthFrame = nil
        lastDepthNormalizationUptime = 0
        frameSequence = 0
        if CameraPerformanceProbe.enabled {
            frameDeliveryGeneration &+= 1
            recentFrameProgress.removeAll(keepingCapacity: false)
        }
        recentBuffers.removeAll(keepingCapacity: false)
        lock.unlock()
    }

    func discardBufferPool() {
        lock.lock()
        pixelBufferPool = nil
        preallocatedPoolBuffers.removeAll(keepingCapacity: false)
        preparedPoolSignature = nil
        preparedPixelFormatType = nil
        preparedPoolMaximumBufferCount = nil
        lock.unlock()
    }
}

/// Displays the live capture session with AVFoundation's hardware-backed preview.
///
/// The user-facing preview stays on the session's native preview layer. The
/// sensor driver is enabled only for paths that actually consume copied frames,
/// such as panorama, quality processing, LUT, or analysis overlays.
/// Session attachment and removal are serialized by the capture-service actor.
struct CameraNativePreviewLayerReference: @unchecked Sendable {
    let binding: SingleCameraNativePreviewBinding
    let request: SingleCameraNativePreviewBinding.Request

    var layer: AVCaptureVideoPreviewLayer { binding.layer }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let sensorDriver: CameraSensorDriver?
    let connectionGeneration: Int
    let allowsSessionBinding: Bool
    let onBindingRequest: (CameraNativePreviewLayerReference) async -> SingleCameraNativePreviewBinding.Outcome
    let fillsBounds: Bool
    let mirrored: Bool
    let rotationAngle: CGFloat
    let usesHorizonLevelRotation: Bool
    let coordinateConverter: CameraPreviewCoordinateConverter?

    init(
        session: AVCaptureSession,
        sensorDriver: CameraSensorDriver? = nil,
        connectionGeneration: Int = 0,
        allowsSessionBinding: Bool = true,
        onBindingRequest: @escaping (CameraNativePreviewLayerReference) async -> SingleCameraNativePreviewBinding.Outcome,
        fillsBounds: Bool = true,
        mirrored: Bool = false,
        rotationAngle: CGFloat = 90,
        usesHorizonLevelRotation: Bool = true,
        coordinateConverter: CameraPreviewCoordinateConverter? = nil
    ) {
        self.session = session
        self.sensorDriver = sensorDriver
        self.connectionGeneration = connectionGeneration
        self.allowsSessionBinding = allowsSessionBinding
        self.onBindingRequest = onBindingRequest
        self.fillsBounds = fillsBounds
        self.mirrored = mirrored
        self.rotationAngle = rotationAngle
        self.usesHorizonLevelRotation = usesHorizonLevelRotation
        self.coordinateConverter = coordinateConverter
    }

    func makeUIView(context: Context) -> CameraPreviewView {
        let view = CameraPreviewView(frame: .zero)
        view.onBindingRequest = onBindingRequest
        view.setFillsBounds(fillsBounds)
        view.configure(
            session: session,
            sensorDriver: sensorDriver,
            connectionGeneration: connectionGeneration,
            allowsSessionBinding: allowsSessionBinding,
            mirrored: mirrored,
            rotationAngle: rotationAngle,
            usesHorizonLevelRotation: usesHorizonLevelRotation
        )
        view.setCoordinateConverter(coordinateConverter)
        coordinateConverter?.attach(view)
        return view
    }

    func updateUIView(_ uiView: CameraPreviewView, context: Context) {
        uiView.onBindingRequest = onBindingRequest
        uiView.setFillsBounds(fillsBounds)
        uiView.configure(
            session: session,
            sensorDriver: sensorDriver,
            connectionGeneration: connectionGeneration,
            allowsSessionBinding: allowsSessionBinding,
            mirrored: mirrored,
            rotationAngle: rotationAngle,
            usesHorizonLevelRotation: usesHorizonLevelRotation
        )
        uiView.setCoordinateConverter(coordinateConverter)
        coordinateConverter?.attach(uiView)
    }

    static func dismantleUIView(_ uiView: CameraPreviewView, coordinator: ()) {
        uiView.disconnect()
    }
}

@MainActor
final class CameraPreviewCoordinateConverter {
    private weak var view: CameraPreviewView?
    private weak var lutView: LUTCameraPreviewView?

    func attach(_ view: CameraPreviewView) {
        self.view = view
        lutView = nil
    }

    func attach(_ view: LUTCameraPreviewView) {
        lutView = view
        self.view = nil
    }

    func detach(_ view: CameraPreviewView) {
        if self.view === view { self.view = nil }
    }

    func detach(_ view: LUTCameraPreviewView) {
        if lutView === view { lutView = nil }
    }

    func layerRect(fromMetadataRect rect: CGRect, fallbackSize: CGSize) -> CGRect {
        view?.layerRect(fromMetadataRect: rect) ?? CGRect(
            x: rect.minX * fallbackSize.width,
            y: rect.minY * fallbackSize.height,
            width: rect.width * fallbackSize.width,
            height: rect.height * fallbackSize.height
        )
    }

    func captureDevicePoint(fromLayerPoint point: CGPoint) -> CGPoint? {
        if let lutView {
            return lutView.captureDevicePoint(fromLayerPoint: point)
        }
        return view?.captureDevicePoint(fromLayerPoint: point)
    }
}

final class CameraPreviewView: UIView {
    var onBindingRequest: ((CameraNativePreviewLayerReference) async -> SingleCameraNativePreviewBinding.Outcome)?
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    private var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }

    private var isMirrored = false
    private var rotationAngle: CGFloat = 90
    private var usesHorizonLevelRotation = true
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var performancePreviewObservation: NSKeyValueObservation?
    private var rotationObservation: NSKeyValueObservation?
    private var rotationDeviceID: String?
    private var connectionGeneration = -1
    private lazy var nativeBinding = SingleCameraNativePreviewBinding(layer: previewLayer)
    private var bindingTask: Task<Void, Never>?
    private var pendingBindingSession: AVCaptureSession?
    private weak var sensorDriver: CameraSensorDriver?
    private var sensorOrientationObserverID: UUID?
    private weak var coordinateConverter: CameraPreviewCoordinateConverter?

    func setFillsBounds(_ fillsBounds: Bool) {
        previewLayer.videoGravity = fillsBounds ? .resizeAspectFill : .resizeAspect
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        previewLayer.videoGravity = .resizeAspectFill
        if CameraPerformanceProbe.enabled {
            performancePreviewObservation = previewLayer.observe(\.isPreviewing, options: [.initial, .new]) { layer, _ in
                CameraPerformanceProbe.shared.setPreviewing(layer.isPreviewing)
            }
        }
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .black
        previewLayer.videoGravity = .resizeAspectFill
    }

    func configure(
        session: AVCaptureSession,
        sensorDriver: CameraSensorDriver?,
        connectionGeneration: Int,
        allowsSessionBinding: Bool = true,
        mirrored: Bool,
        rotationAngle: CGFloat,
        usesHorizonLevelRotation: Bool
    ) {
        // PRVCRS1003: a stale representable snapshot cannot roll back the
        // committed generation, orientation, or a newer pending bind.
        guard connectionGeneration >= self.connectionGeneration else { return }
        isMirrored = mirrored
        bindSensorDriver(sensorDriver)
        self.rotationAngle = rotationAngle
        self.usesHorizonLevelRotation = usesHorizonLevelRotation
        // PRVCRS1003: invalidate a pending attachment immediately, while
        // retaining an existing same-session preview during warm transitions.
        guard allowsSessionBinding else {
            cancelPendingBinding()
            return
        }
        let needsSessionRebind = previewLayer.session !== session
            || self.connectionGeneration != connectionGeneration
        if needsSessionRebind {
            let sessionChanged = previewLayer.session !== session
            let previousGeneration = self.connectionGeneration
            invalidateRotationCoordinator()
            self.connectionGeneration = connectionGeneration
            // setSession is a capture-graph mutation, even though the layer is
            // hosted by UIKit. Main-thread binding caused PRVCRS1003 SIGABRT.
            if sessionChanged {
                requestBinding(to: session, previousGeneration: previousGeneration)
                return
            }
            recordBinding(to: session, previousGeneration: previousGeneration, reason: "generation_only")
        }
        configureRotationCoordinator(for: session)
        updateConnection()
    }

    private func requestBinding(to session: AVCaptureSession, previousGeneration: Int) {
        guard pendingBindingSession !== session, let onBindingRequest else { return }
        cancelPendingBinding()
        let binding = nativeBinding
        let request = binding.request(session: session)
        let reference = CameraNativePreviewLayerReference(binding: binding, request: request)
        pendingBindingSession = session
        bindingTask = Task { [weak self] in
            let outcome = await onBindingRequest(reference)
            guard let self, binding.isCurrent(request), !Task.isCancelled else { return }
            self.pendingBindingSession = nil
            self.bindingTask = nil
            guard outcome.isBound, self.previewLayer.session === session else { return }
            self.configureRotationCoordinator(for: session)
            self.updateConnection()
            self.recordBinding(to: session, previousGeneration: previousGeneration, reason: "session_changed")
        }
    }

    private func cancelPendingBinding() {
        guard bindingTask != nil else { return }
        let reference = CameraNativePreviewLayerReference(
            binding: nativeBinding,
            request: nativeBinding.request(session: nil)
        )
        bindingTask?.cancel()
        bindingTask = nil
        pendingBindingSession = nil
        // PRVCRS1003: invalidating the token alone cannot drain an attachment
        // whose actor operation already finished but UI completion is pending.
        // A later ready request supersedes this nil command, preserving its bind.
        if let onBindingRequest {
            Task { _ = await onBindingRequest(reference) }
        }
    }

    private func recordBinding(to session: AVCaptureSession, previousGeneration: Int, reason: String) {
        var fields = diagnosticVisibilityFields()
        fields["generation"] = String(connectionGeneration)
        fields["previous_generation"] = String(previousGeneration)
        fields["rebind_reason"] = reason
        fields["session_bound"] = String(previewLayer.session === session)
        fields["session_running"] = String(session.isRunning)
        fields["session_interrupted"] = String(session.isInterrupted)
        CameraDiagnostics.shared.record("single_preview_layer_bound", fields: fields)
        scheduleReadbacks(for: session, generation: connectionGeneration)
    }

    func setCoordinateConverter(_ converter: CameraPreviewCoordinateConverter?) {
        coordinateConverter = converter
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer.frame = bounds
        updateConnection()
    }

    func layerRect(fromMetadataRect rect: CGRect) -> CGRect {
        previewLayer.layerRectConverted(fromMetadataOutputRect: rect)
    }

    func captureDevicePoint(fromLayerPoint point: CGPoint) -> CGPoint {
        previewLayer.captureDevicePointConverted(fromLayerPoint: point)
    }

    func disconnect() {
        coordinateConverter?.detach(self)
        coordinateConverter = nil
        bindSensorDriver(nil)
        invalidateRotationCoordinator()
        cancelPendingBinding()
        let binding = nativeBinding
        let request = binding.request(session: nil)
        let reference = CameraNativePreviewLayerReference(binding: binding, request: request)
        if let onBindingRequest {
            // A retained reference keeps the layer alive until actor teardown.
            Task { _ = await onBindingRequest(reference) }
        }
    }

    private func bindSensorDriver(_ driver: CameraSensorDriver?) {
        guard sensorDriver !== driver else { return }
        if let sensorOrientationObserverID {
            sensorDriver?.removePreviewOrientationObserver(sensorOrientationObserverID)
        }
        sensorDriver = driver
        sensorOrientationObserverID = nil
        guard let driver else { return }
        let id = UUID()
        sensorOrientationObserverID = id
        driver.addPreviewOrientationObserver(id) { [weak self] in
            DispatchQueue.main.async { [weak self] in
                self?.updateConnection()
            }
        }
    }

    private func updateConnection() {
        guard let connection = previewLayer.connection else { return }
        let sensorAngle = sensorDriver?.previewOrientationTargetSnapshot.map {
            CGFloat($0.previewRotationDegrees)
        }
        let resolvedAngle = usesHorizonLevelRotation
            ? sensorAngle
                ?? rotationCoordinator?.videoRotationAngleForHorizonLevelCapture
                ?? rotationAngle
            : (sensorAngle ?? rotationAngle)
        if connection.isVideoRotationAngleSupported(resolvedAngle) {
            connection.videoRotationAngle = resolvedAngle
        }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = isMirrored
        }
        if CameraDiagnostics.shared.shouldSample("native_preview_connection", interval: 0.1) {
            var fields = diagnosticVisibilityFields()
            fields["requested_rotation"] = String(describing: resolvedAngle)
            fields["actual_rotation"] = String(describing: connection.videoRotationAngle)
            fields["rotation_supported"] = String(connection.isVideoRotationAngleSupported(resolvedAngle))
            fields["actual_mirror"] = String(connection.isVideoMirrored)
            fields["uses_horizon_level_rotation"] = String(usesHorizonLevelRotation)
            if CameraDiagnostics.shared.shouldSample("native_device_state", interval: 1),
               let device = previewLayer.session?.inputs.compactMap({ $0 as? AVCaptureDeviceInput }).first(where: { $0.device.hasMediaType(.video) })?.device {
                fields.merge(CameraDiagnostics.deviceFields(device)) { _, new in new }
            }
            CameraDiagnostics.shared.record("native_preview_connection_readback", fields: fields)
        }

    }

    private func diagnosticVisibilityFields() -> [String: String] {
        var effectiveAlpha = CGFloat(1)
        var hiddenAncestor = false
        var ancestor: UIView? = self
        while let view = ancestor {
            effectiveAlpha *= view.alpha
            hiddenAncestor = hiddenAncestor || view.isHidden
            ancestor = view.superview
        }
        let visibleBounds: String
        if let window {
            let windowRect = convert(bounds, to: window).intersection(window.bounds)
            visibleBounds = "\(Int(windowRect.width.rounded()))x\(Int(windowRect.height.rounded()))"
        } else {
            visibleBounds = "unattached"
        }
        return [
            "layer_bounds": "\(Int(bounds.width.rounded()))x\(Int(bounds.height.rounded()))",
            "window_attached": String(window != nil),
            "view_hidden": String(isHidden),
            "hidden_ancestor": String(hiddenAncestor),
            "view_alpha": String(format: "%.3f", alpha),
            "effective_alpha": String(format: "%.3f", effectiveAlpha),
            "visible_bounds": visibleBounds
        ]
    }

    private func scheduleReadbacks(for session: AVCaptureSession, generation: Int) {
        for delayMilliseconds in SingleCameraPreviewReadbackPolicy.delayMilliseconds {
            DispatchQueue.main.asyncAfter(
                deadline: .now() + .milliseconds(delayMilliseconds)
            ) { [weak self, weak session] in
                guard let self else {
                    CameraDiagnostics.shared.record("single_preview_layer_readback_skipped", fields: [
                        "delay_ms": String(delayMilliseconds),
                        "generation": String(generation),
                        "reason": "view_deallocated"
                    ])
                    return
                }
                guard let session else {
                    CameraDiagnostics.shared.record("single_preview_layer_readback_skipped", fields: [
                        "delay_ms": String(delayMilliseconds),
                        "generation": String(generation),
                        "reason": "session_deallocated"
                    ])
                    return
                }
                guard self.previewLayer.session === session else {
                    CameraDiagnostics.shared.record("single_preview_layer_readback_skipped", fields: [
                        "delay_ms": String(delayMilliseconds),
                        "generation": String(generation),
                        "reason": "session_rebound"
                    ])
                    return
                }
                guard self.connectionGeneration == generation else {
                    CameraDiagnostics.shared.record("single_preview_layer_readback_skipped", fields: [
                        "delay_ms": String(delayMilliseconds),
                        "generation": String(generation),
                        "current_generation": String(self.connectionGeneration),
                        "reason": "generation_changed"
                    ])
                    return
                }
                let connection = self.previewLayer.connection
                let state = SingleCameraPreviewReadbackPolicy.classify(
                    sessionRunning: session.isRunning,
                    sessionInterrupted: session.isInterrupted,
                    isPreviewing: self.previewLayer.isPreviewing,
                    connectionAvailable: connection != nil,
                    connectionEnabled: connection?.isEnabled ?? false
                )
                var fields = self.diagnosticVisibilityFields()
                fields["delay_ms"] = String(delayMilliseconds)
                fields["generation"] = String(generation)
                fields["session_running"] = String(session.isRunning)
                fields["session_interrupted"] = String(session.isInterrupted)
                fields["is_previewing"] = String(self.previewLayer.isPreviewing)
                fields["connection_available"] = String(connection != nil)
                fields["connection_enabled"] = String(connection?.isEnabled ?? false)
                fields["connection_rotation_angle"] = connection.map {
                    String(describing: $0.videoRotationAngle)
                } ?? "none"
                fields["coordinator_preview_angle"] = self.rotationCoordinator.map {
                    String(describing: $0.videoRotationAngleForHorizonLevelPreview)
                } ?? "none"
                fields["coordinator_capture_angle"] = self.rotationCoordinator.map {
                    String(describing: $0.videoRotationAngleForHorizonLevelCapture)
                } ?? "none"
                fields["sensor_target_angle"] = self.sensorDriver?.previewOrientationTargetSnapshot.map {
                    String(describing: $0.previewRotationDegrees)
                } ?? "none"
                if let device = session.inputs.compactMap({ $0 as? AVCaptureDeviceInput }).first(where: { $0.device.hasMediaType(.video) })?.device {
                    fields.merge(CameraDiagnostics.deviceFields(device)) { _, new in new }
                }
                fields["state"] = state.rawValue
                CameraDiagnostics.shared.record("single_preview_layer_readback", fields: fields)
            }
        }
    }

    private func configureRotationCoordinator(for session: AVCaptureSession) {
        guard let device = session.inputs
            .compactMap({ $0 as? AVCaptureDeviceInput })
            .first(where: { $0.device.hasMediaType(.video) })?.device else { return }
        guard rotationDeviceID != device.uniqueID else {
            return
        }
        invalidateRotationCoordinator()
        // The capture service publishes its registered sensor angle through
        // sensorDriver. This local coordinator is only a fallback.
        let coordinator = AVCaptureDevice.RotationCoordinator(
            device: device,
            previewLayer: nil
        )
        rotationCoordinator = coordinator
        rotationDeviceID = device.uniqueID
        rotationObservation = coordinator.observe(
            \.videoRotationAngleForHorizonLevelCapture,
            options: [.initial, .new]
        ) { [weak self] _, _ in
            self?.updateConnection()
        }
    }

    private func invalidateRotationCoordinator() {
        rotationObservation?.invalidate()
        rotationObservation = nil
        rotationCoordinator = nil
        rotationDeviceID = nil
    }
}

/// Single-camera LUT preview. The custom renderer applies the controller's
/// source-to-display rotation before the LUT; the video-data connection owns
/// front-camera mirroring.
struct LUTCameraPreview: UIViewRepresentable {
    let sensorDriver: CameraSensorDriver
    let item: CameraLUTItem?
    let portraitLighting: PortraitLightingEffect
    let portraitLightingIntensity: Double
    let portraitMode: Bool
    let intensity: Double
    let usesVideoColorProfile: Bool
    let rotationAngle: CGFloat
    let usesHorizonLevelRotation: Bool
    let mirrored: Bool
    let backgroundOnly: Bool
    let regionalLUT: RegionLUTSnapshot?
    /// APRALL2801: non-nil enables software depth-of-field blur in the preview
    /// using the person/background mask; the value is the requested f-number.
    let softwareApertureFNumber: Double?
    let fillsBounds: Bool
    let coordinateConverter: CameraPreviewCoordinateConverter?
    let onRendererFailure: (() -> Void)?

    init(
        sensorDriver: CameraSensorDriver,
        item: CameraLUTItem?,
        portraitLighting: PortraitLightingEffect = .natural,
        portraitLightingIntensity: Double = 1,
        portraitMode: Bool = false,
        intensity: Double,
        usesVideoColorProfile: Bool = true,
        rotationAngle: CGFloat,
        usesHorizonLevelRotation: Bool = true,
        mirrored: Bool,
        backgroundOnly: Bool = false,
        regionalLUT: RegionLUTSnapshot? = nil,
        softwareApertureFNumber: Double? = nil,
        fillsBounds: Bool = true,
        coordinateConverter: CameraPreviewCoordinateConverter? = nil,
        onRendererFailure: (() -> Void)? = nil
    ) {
        self.sensorDriver = sensorDriver
        self.portraitLighting = portraitLighting
        self.portraitLightingIntensity = portraitLightingIntensity
        self.portraitMode = portraitMode
        self.item = item
        self.intensity = intensity
        self.usesVideoColorProfile = usesVideoColorProfile
        self.rotationAngle = rotationAngle
        self.usesHorizonLevelRotation = usesHorizonLevelRotation
        self.mirrored = mirrored
        self.backgroundOnly = backgroundOnly
        self.regionalLUT = regionalLUT
        self.softwareApertureFNumber = softwareApertureFNumber
        self.fillsBounds = fillsBounds
        self.coordinateConverter = coordinateConverter
        self.onRendererFailure = onRendererFailure
    }

    func makeUIView(context: Context) -> LUTCameraPreviewView {
        let view = LUTCameraPreviewView(frame: .zero)
        view.configure(
            sensorDriver: sensorDriver,
            item: item,
            portraitLighting: portraitLighting,
            portraitLightingIntensity: portraitLightingIntensity,
            portraitMode: portraitMode,
            intensity: intensity,
            usesVideoColorProfile: usesVideoColorProfile,
            rotationAngle: rotationAngle,
            usesHorizonLevelRotation: usesHorizonLevelRotation,
            mirrored: mirrored,
            backgroundOnly: backgroundOnly,
            regionalLUT: regionalLUT,
            softwareApertureFNumber: softwareApertureFNumber,
            fillsBounds: fillsBounds,
            onRendererFailure: onRendererFailure
        )
        view.setCoordinateConverter(coordinateConverter)
        coordinateConverter?.attach(view)
        return view
    }

    func updateUIView(_ uiView: LUTCameraPreviewView, context: Context) {
        uiView.configure(
            sensorDriver: sensorDriver,
            item: item,
            portraitLighting: portraitLighting,
            portraitLightingIntensity: portraitLightingIntensity,
            portraitMode: portraitMode,
            intensity: intensity,
            usesVideoColorProfile: usesVideoColorProfile,
            rotationAngle: rotationAngle,
            usesHorizonLevelRotation: usesHorizonLevelRotation,
            mirrored: mirrored,
            backgroundOnly: backgroundOnly,
            regionalLUT: regionalLUT,
            softwareApertureFNumber: softwareApertureFNumber,
            fillsBounds: fillsBounds,
            onRendererFailure: onRendererFailure
        )
        uiView.setCoordinateConverter(coordinateConverter)
        coordinateConverter?.attach(uiView)
    }

    static func dismantleUIView(_ uiView: LUTCameraPreviewView, coordinator: ()) {
        uiView.disconnect()
    }
}

final class LUTCameraPreviewView: UIView, MTKViewDelegate {
    private struct SegmentationFrame {
        let source: CIImage
        let timestamp: CMTime
        let sequence: UInt64
        let rotationAngle: CGFloat
        let mirrored: Bool
        let colorPlan: CameraPreviewDisplayColorPlan
        let inputUptime: TimeInterval
        let maximumAnalysisDimension: CGFloat
        let requiresPerson: Bool
    }

    private struct SegmentationSample {
        let frame: SegmentationFrame
        let backgroundMask: CIImage
        let source: String
    }

    private var portraitLighting: PortraitLightingEffect = .natural
    private var portraitLightingIntensity: Double = 1
    private var portraitMode = false
    private var lastPortraitPreviewState: String?
    private let lightingStatusLabel = UILabel()
    /// The delivered colour profile and its resolved source colour space only
    /// change with the buffer format, so both are resolved once per format.
    /// Reading them costs three `CVBufferCopyAttachment` calls per frame.
    private struct CachedColorSetup {
        let width: Int
        let height: Int
        let pixelFormat: OSType
        let profile: CameraVideoColorProfile
        let sourceColorSpace: CGColorSpace?

        func matches(width: Int, height: Int, pixelFormat: OSType) -> Bool {
            self.width == width && self.height == height && self.pixelFormat == pixelFormat
        }
    }

    private var usesVideoColorProfile = true
    private var latestColorProfile = CameraVideoColorProfile.resolve(
        colorPrimaries: nil, transferFunction: nil, yCbCrMatrix: nil
    )
    private var cachedColorSetup: CachedColorSetup?
    private var latestDisplayColorPlan = CameraPreviewDisplayColorPlan(
        colorContract: .displayP3SDR,
        toneMapHDRInput: false,
        usesExtendedDynamicRangeContent: false
    )
    private var displaySupportsExtendedDynamicRangeContent = false
    private var displaysHDR = false
    private let hdrColorSpace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
    private let renderLock = NSLock()
    private let segmentationQueue = DispatchQueue(
        label: "com.taption.shotguide.cinematic-segmentation",
        qos: .userInitiated
    )
    private let metalView: MTKView
    private let context: CIContext?
    private let commandQueue: MTLCommandQueue?
    private weak var sensorDriver: CameraSensorDriver?
    private var liveFrameHandlerID: UUID?
    private var latestImage: CIImage?
    private var latestOrientation: CameraOrientationResolution?
    private var item: CameraLUTItem?
    private var preparedCubeData: CameraPreparedLUTCube?
    private var intensity: Double = 1
    private var rotationAngle: CGFloat = 0
    private var usesHorizonLevelRotation = true
    private var mirrored = false
    private var backgroundOnly = false
    private var regionalLUT: RegionLUTSnapshot?
    /// APRALL2801: requested f-number for the software depth-of-field preview,
    /// and whether it currently produces a visible blur.
    private var softwareApertureFNumber: Double?
    private var softwareApertureActive = false
    private var preparedPersonCubeData: CameraPreparedLUTCube?
    private var preparedBackgroundCubeData: CameraPreparedLUTCube?
    private var latestSegmentationSample: SegmentationSample?
    private var pendingSegmentationFrame: SegmentationFrame?
    private var latestBackgroundMaskSource = "unavailable"
    private var latestValidDisplayImage: CIImage?
    private var segmentationInFlight = false
    private var segmentationGeneration: UInt64 = 0
    private var liveFrameGeneration: UInt64 = 0
    private var fillsBounds = false
    private var displayRequestPending = false
    private var renderInFlight = false
    private var redrawAfterFlight = false
    private var reportedFirstFrame = false
    private var onRendererFailure: (() -> Void)?
    private weak var coordinateConverter: CameraPreviewCoordinateConverter?
    private var rendererFailureReported = false
    private var receivedFrameCount = 0
    private var acceptedFrameCount = 0
    private var submittedFrameCount = 0
    private var completedFrameCount = 0
    private var droppedFrameCount = 0
    private var drawableNilCount = 0
    private var commandBufferErrorCount = 0
    private var consecutiveRenderFailures = 0
    private var firstRenderFailureUptime: TimeInterval?
    private var lastInputTimestamp: CMTime?
    private var lastInputUptime = ProcessInfo.processInfo.systemUptime
    private var nextEligibleInputUptime: TimeInterval?
    private var lastRenderCompletionUptime = ProcessInfo.processInfo.systemUptime
    private var latestImageUptime = ProcessInfo.processInfo.systemUptime
    private var inFlightInputUptime: TimeInterval?
    private var inFlightEncodeDurationMs: Double?
    private var lastInputToCompletionDurationMs: Double?
    private var lastGPUExecutionDurationMs: Double?
    private var lastEncodeDurationMs: Double?
    private var maximumInputToCompletionDurationMs = 0.0
    private var processingCadence = CameraPreviewProcessingCadence.resolve(
        thermalState: .nominal,
        lowPowerMode: false
    )
    /// Thermal state and low-power mode are polled at most twice a second
    /// instead of on every delivered frame and every draw. Reading them is a
    /// Darwin notification round trip, and the resolved cadence cannot change
    /// faster than the policy refresh anyway.
    private let cadenceLock = NSLock()
    private var cadenceResolvedUptime: TimeInterval = 0
    private static let cadenceRefreshInterval: TimeInterval = 0.5
    private var watchdogTimer: Timer?
    private var lastHeartbeatUptime = ProcessInfo.processInfo.systemUptime
    private let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)
        ?? CGColorSpaceCreateDeviceRGB()

    override init(frame: CGRect) {
        let device = MTLCreateSystemDefaultDevice()
        metalView = MTKView(frame: frame, device: device)
        context = device.map { CIContext(mtlDevice: $0, options: [.cacheIntermediates: false]) }
        commandQueue = device?.makeCommandQueue()
        super.init(frame: frame)
        backgroundColor = .black
        metalView.backgroundColor = .black
        metalView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        metalView.framebufferOnly = false
        // Core Image already encodes Display P3; an sRGB target would encode it again.
        metalView.colorPixelFormat = .bgra8Unorm
        (metalView.layer as? CAMetalLayer)?.colorspace = colorSpace
        metalView.enableSetNeedsDisplay = true
        metalView.isPaused = true
        metalView.autoResizeDrawable = false
        metalView.delegate = self
        addSubview(metalView)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let supportsEDR = (window?.windowScene?.screen.potentialEDRHeadroom ?? 1) > 1
        renderLock.lock()
        let changed = displaySupportsExtendedDynamicRangeContent != supportsEDR
        displaySupportsExtendedDynamicRangeContent = supportsEDR
        if changed { latestImage = nil }
        renderLock.unlock()
        if changed { metalView.setNeedsDisplay() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setCoordinateConverter(_ converter: CameraPreviewCoordinateConverter?) {
        coordinateConverter = converter
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        metalView.frame = bounds
        metalView.setNeedsDisplay()
    }

    func configure(
        sensorDriver: CameraSensorDriver,
        item: CameraLUTItem?,
        portraitLighting: PortraitLightingEffect = .natural,
        portraitLightingIntensity: Double = 1,
        portraitMode: Bool = false,
        intensity: Double,
        usesVideoColorProfile: Bool = true,
        rotationAngle: CGFloat = 0,
        usesHorizonLevelRotation: Bool = true,
        mirrored: Bool = false,
        backgroundOnly: Bool = false,
        regionalLUT: RegionLUTSnapshot? = nil,
        softwareApertureFNumber: Double? = nil,
        fillsBounds: Bool = false,
        onRendererFailure: (() -> Void)? = nil
    ) {
        if lightingStatusLabel.superview == nil {
            lightingStatusLabel.textColor = .white
            lightingStatusLabel.font = .preferredFont(forTextStyle: .caption1)
            lightingStatusLabel.backgroundColor = UIColor.black.withAlphaComponent(0.6)
            lightingStatusLabel.translatesAutoresizingMaskIntoConstraints = false
            lightingStatusLabel.accessibilityIdentifier = "shotguide.portrait.lighting.status"
            addSubview(lightingStatusLabel)
            NSLayoutConstraint.activate([lightingStatusLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
                lightingStatusLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)])
        }
        renderLock.lock()
        let driverChanged = self.sensorDriver !== sensorDriver
        let itemChanged = self.item?.id != item?.id || (item != nil && preparedCubeData == nil)
        let transformChanged = self.rotationAngle != rotationAngle
            || self.usesHorizonLevelRotation != usesHorizonLevelRotation
            || self.mirrored != mirrored
        let regionalChanged = self.regionalLUT != regionalLUT
        let lightingChanged = self.portraitLighting != portraitLighting
            || self.portraitLightingIntensity != portraitLightingIntensity
            || self.portraitMode != portraitMode
        let scopeChanged = self.backgroundOnly != backgroundOnly
        // APRALL2801: the software blur reuses the person/background mask, so it
        // must trigger segmentation just like the regional/background LUT paths.
        let newSoftwareApertureActive = softwareApertureFNumber
            .map { portraitMode ? $0.isFinite && $0 >= 1.4 && $0 < 16
                : SoftwareApertureRenderer.hasEffect(fNumber: $0) } ?? false
        let softwareApertureChanged = self.softwareApertureActive != newSoftwareApertureActive
            || self.softwareApertureFNumber != softwareApertureFNumber
        let maskRequirementChanged = scopeChanged
            || (self.regionalLUT?.hasEffect == true) != (regionalLUT?.hasEffect == true)
            || self.softwareApertureActive != newSoftwareApertureActive
            || (self.portraitLighting != .natural && self.portraitLightingIntensity > 0)
                != (portraitLighting != .natural && portraitLightingIntensity > 0)
            || self.portraitMode != portraitMode
        let clampedIntensity = min(max(intensity, 0), 1)
        let intensityChanged = self.intensity != clampedIntensity
        let fillChanged = self.fillsBounds != fillsBounds
        let colorProfileChanged = self.usesVideoColorProfile != usesVideoColorProfile
        self.usesVideoColorProfile = usesVideoColorProfile
        let visualConfigurationChanged = itemChanged
            || transformChanged
            || scopeChanged
            || regionalChanged
            || intensityChanged
            || fillChanged
            || colorProfileChanged
            || softwareApertureChanged
            || lightingChanged

        self.portraitLighting = portraitLighting
        self.portraitLightingIntensity = portraitLightingIntensity
        self.portraitMode = portraitMode
        self.item = item
        if itemChanged {
            preparedCubeData = item.flatMap { CameraLUTRenderer.prepareCubeData(for: $0) }
        }
        let cubeByteCount = preparedCubeData?.rgbaFloatData.count ?? 0
        self.intensity = clampedIntensity
        self.rotationAngle = rotationAngle
        self.usesHorizonLevelRotation = usesHorizonLevelRotation
        self.mirrored = mirrored
        self.backgroundOnly = backgroundOnly
        self.regionalLUT = regionalLUT
        self.softwareApertureFNumber = softwareApertureFNumber
        self.softwareApertureActive = newSoftwareApertureActive
        if regionalChanged {
            preparedPersonCubeData = regionalLUT?.person.flatMap {
                CameraLUTRenderer.prepareCubeData(for: CameraLUTItem(cube: $0))
            }
            preparedBackgroundCubeData = regionalLUT?.background.flatMap {
                CameraLUTRenderer.prepareCubeData(for: CameraLUTItem(cube: $0))
            }
        }
        if maskRequirementChanged || transformChanged || driverChanged || colorProfileChanged {
            segmentationGeneration &+= 1
            latestSegmentationSample = nil
            pendingSegmentationFrame = nil
            latestBackgroundMaskSource = "unavailable"
            segmentationInFlight = false
            if transformChanged { latestValidDisplayImage = nil }
        }
        if colorProfileChanged {
            latestImage = nil
            latestValidDisplayImage = nil
            cachedColorSetup = nil
        }
        if driverChanged {
            liveFrameGeneration &+= 1
            latestImage = nil
            latestValidDisplayImage = nil
            cachedColorSetup = nil
            acceptedFrameCount = 0
            latestImageUptime = ProcessInfo.processInfo.systemUptime
            nextEligibleInputUptime = nil
        }
        self.fillsBounds = fillsBounds
        self.onRendererFailure = onRendererFailure
        if itemChanged {
            rendererFailureReported = false
            consecutiveRenderFailures = 0
            firstRenderFailureUptime = nil
            lastInputUptime = ProcessInfo.processInfo.systemUptime
            lastRenderCompletionUptime = ProcessInfo.processInfo.systemUptime
            lastInputToCompletionDurationMs = nil
            lastGPUExecutionDurationMs = nil
            lastEncodeDurationMs = nil
            maximumInputToCompletionDurationMs = 0
        }
        renderLock.unlock()
        if visualConfigurationChanged {
            CameraDiagnostics.shared.record("lut_preview_configuration_changed", fields: [
                "lut": item?.id ?? "none",
                "cube_bytes": String(cubeByteCount),
                "intensity": String(format: "%.3f", clampedIntensity),
                "renderer_rotation_angle": String(describing: rotationAngle),
                "renderer_mirrored": String(mirrored),
                "lut_scope": backgroundOnly ? "depth_background" : "full_frame",
                "fills_bounds": String(fillsBounds)
            ])
        }
        if driverChanged {
            removeLiveFrameHandler()
            renderLock.lock()
            self.sensorDriver = sensorDriver
            let generation = liveFrameGeneration
            reportedFirstFrame = false
            renderLock.unlock()
            let sourceDriver = sensorDriver
            // Latest source, pending segmentation, completed segmentation,
            // last valid display and the active GPU request can outlive history.
            let handlerID = sourceDriver.addLiveFrameHandler(retainedBufferAllowance: 5) { [weak self, weak sourceDriver] pixelBuffer, timestamp in
                guard let sourceDriver else { return }
                self?.receive(
                    pixelBuffer,
                    timestamp: timestamp,
                    from: sourceDriver,
                    generation: generation
                )
            }
            renderLock.lock()
            let registrationAccepted = liveFrameGeneration == generation && self.sensorDriver === sourceDriver
            if registrationAccepted { liveFrameHandlerID = handlerID }
            renderLock.unlock()
            if !registrationAccepted { sourceDriver.removeLiveFrameHandler(handlerID) }
        }
        startWatchdogIfNeeded()
        if visualConfigurationChanged || driverChanged {
            metalView.setNeedsDisplay()
        }
    }

    func disconnect() {
        coordinateConverter?.detach(self)
        coordinateConverter = nil
        watchdogTimer?.invalidate()
        watchdogTimer = nil
        renderLock.lock()
        liveFrameGeneration &+= 1
        renderLock.unlock()
        removeLiveFrameHandler()
        renderLock.lock()
        sensorDriver = nil
        segmentationGeneration &+= 1
        cachedColorSetup = nil
        latestImage = nil
        latestSegmentationSample = nil
        pendingSegmentationFrame = nil
        latestBackgroundMaskSource = "unavailable"
        segmentationInFlight = false
        acceptedFrameCount = 0
        nextEligibleInputUptime = nil
        preparedCubeData = nil
        displayRequestPending = false
        redrawAfterFlight = false
        onRendererFailure = nil
        renderLock.unlock()
    }

    deinit {
        watchdogTimer?.invalidate()
        removeLiveFrameHandler()
    }

    private func removeLiveFrameHandler() {
        renderLock.lock()
        let handlerID = liveFrameHandlerID
        let driver = sensorDriver
        liveFrameHandlerID = nil
        renderLock.unlock()
        guard let handlerID else { return }
        driver?.removeLiveFrameHandler(handlerID)
    }

    func captureDevicePoint(fromLayerPoint point: CGPoint) -> CGPoint? {
        renderLock.lock()
        let source = latestImage
        let orientation = latestOrientation
        let driver = sensorDriver
        let fallbackRotation = rotationAngle
        let fallbackMirrored = mirrored
        let fillsBounds = fillsBounds
        let viewBounds = metalView.bounds
        let drawableSize = metalView.drawableSize
        renderLock.unlock()

        guard let source,
              viewBounds.width > 0,
              viewBounds.height > 0 else { return nil }
        let localPoint = metalView.convert(point, from: self)
        guard viewBounds.contains(localPoint) else { return nil }

        // Keep this inverse in lockstep with draw(in:): the LUT is applied
        // after orientation, then the oriented image is scaled and centered
        // into the drawable using aspect fill or aspect fit.
        let rotation = orientation.map { CGFloat($0.previewRotationDegrees) } ?? fallbackRotation
        let mirrored = orientation?.mirror ?? fallbackMirrored
        let oriented = Self.orientedImage(
            source,
            rotationAngle: rotation,
            mirrored: mirrored
        )
        let destinationSize = CGSize(
            width: drawableSize.width > 0 ? drawableSize.width : viewBounds.width,
            height: drawableSize.height > 0 ? drawableSize.height : viewBounds.height
        )
        let sourceExtent = oriented.extent
        let scaleX = destinationSize.width / max(sourceExtent.width, 1)
        let scaleY = destinationSize.height / max(sourceExtent.height, 1)
        let scale = fillsBounds ? max(scaleX, scaleY) : min(scaleX, scaleY)
        let scaledSize = CGSize(
            width: sourceExtent.width * scale,
            height: sourceExtent.height * scale
        )
        let imageRect = CGRect(
            x: (destinationSize.width - scaledSize.width) / 2,
            y: (destinationSize.height - scaledSize.height) / 2,
            width: scaledSize.width,
            height: scaledSize.height
        )
        let drawablePoint = CGPoint(
            x: localPoint.x / viewBounds.width * destinationSize.width,
            y: localPoint.y / viewBounds.height * destinationSize.height
        )
        guard fillsBounds || imageRect.contains(drawablePoint) else { return nil }
        let displayPoint = CGPoint(
            x: (drawablePoint.x - imageRect.minX) / max(imageRect.width, 1),
            y: (drawablePoint.y - imageRect.minY) / max(imageRect.height, 1)
        )
        return CameraSensorDriver.deviceFocusPoint(
            fromDisplayPoint: displayPoint,
            renderedOrientation: orientation,
            targetOrientation: driver?.previewOrientationTargetSnapshot,
            fallbackRotation: fallbackRotation,
            fallbackMirrored: fallbackMirrored
        )
    }

    private func receive(
        _ pixelBuffer: CVPixelBuffer,
        timestamp: CMTime,
        from sourceDriver: CameraSensorDriver,
        generation: UInt64
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        let cadence = resolvedCadence(at: now)
        renderLock.lock()
        guard liveFrameGeneration == generation, sensorDriver === sourceDriver else {
            renderLock.unlock()
            return
        }
        receivedFrameCount += 1
        lastInputTimestamp = timestamp
        lastInputUptime = now
        if processingCadence != cadence {
            processingCadence = cadence
            nextEligibleInputUptime = nil
        }
        guard cadence.acceptsFrame(
            at: now,
            nextEligibleUptime: &nextEligibleInputUptime
        ) else {
            droppedFrameCount += 1
            renderLock.unlock()
            recordHeartbeatIfNeeded()
            return
        }
        acceptedFrameCount += 1
        let frameOrientation = sourceDriver.orientationResolutionSnapshot
        if latestOrientation?.orientationEpoch != frameOrientation?.orientationEpoch {
            segmentationGeneration &+= 1
            latestSegmentationSample = nil
            pendingSegmentationFrame = nil
            segmentationInFlight = false
        }
        latestOrientation = frameOrientation
        let colorSetup = resolvedColorSetup(for: pixelBuffer)
        latestColorProfile = colorSetup.profile
        let colorPlan = CameraPreviewDisplayColorPlan.resolve(
            profile: colorSetup.profile,
            usesVideoColorProfile: usesVideoColorProfile,
            supportsExtendedDynamicRangeContent: displaySupportsExtendedDynamicRangeContent
        )
        latestDisplayColorPlan = colorPlan
        let previewImage = CameraPreviewDisplayColorPlan.previewImage(
            from: pixelBuffer,
            sourceColorSpace: colorSetup.sourceColorSpace,
            toneMapHDRInput: colorPlan.toneMapHDRInput
        )
        latestImage = previewImage
        latestImageUptime = now
        let requiresRegionalMask = regionalLUT?.hasEffect == true
        let requiresMask = backgroundOnly || requiresRegionalMask || softwareApertureActive
            || (portraitLighting != .natural && portraitLightingIntensity > 0)
        let segmentationFrame = SegmentationFrame(
            source: previewImage,
            timestamp: timestamp,
            sequence: UInt64(acceptedFrameCount),
            rotationAngle: frameOrientation.map { CGFloat($0.previewRotationDegrees) } ?? rotationAngle,
            mirrored: frameOrientation?.mirror ?? mirrored,
            colorPlan: colorPlan,
            inputUptime: now,
            maximumAnalysisDimension: cadence.maximumSegmentationDimension,
            requiresPerson: portraitMode
        )
        let segmentationGeneration = self.segmentationGeneration
        var segmentationFrameToSchedule: SegmentationFrame?
        var changedMaskSource: String?
        if requiresMask {
            // PORMAT1003: a normalized depth plane (including invalid zero
            // samples) is not a person silhouette. Portrait uses semantic Vision
            // masks; generic LUT/aperture previews keep their existing depth path.
            let depth = segmentationFrame.requiresPerson ? nil
                : sourceDriver.currentDepthFrame(matching: timestamp)?.pixelBuffer
            if let depth,
               let sample = Self.depthSegmentationSample(
                   frame: segmentationFrame,
                   normalizedDepth: depth
               ) {
                if (latestSegmentationSample?.frame.sequence ?? 0) <= sample.frame.sequence {
                    if latestBackgroundMaskSource != sample.source {
                        changedMaskSource = sample.source
                    }
                    latestSegmentationSample = sample
                    latestBackgroundMaskSource = sample.source
                    pendingSegmentationFrame = nil
                }
            } else if cadence.samplesSegmentation(frameIndex: acceptedFrameCount) {
                if segmentationInFlight {
                    pendingSegmentationFrame = segmentationFrame
                } else {
                    segmentationInFlight = true
                    segmentationFrameToSchedule = segmentationFrame
                }
            }
        }
        let requestsDisplay: Bool
        if renderInFlight {
            droppedFrameCount += 1
            redrawAfterFlight = true
            requestsDisplay = false
        } else if displayRequestPending {
            droppedFrameCount += 1
            requestsDisplay = false
        } else {
            displayRequestPending = true
            requestsDisplay = true
        }
        renderLock.unlock()
        if let changedMaskSource {
            CameraDiagnostics.shared.record("lut_preview_background_mask_source", fields: [
                "source": changedMaskSource
            ])
        }
        scheduleSegmentation(frame: segmentationFrameToSchedule, generation: segmentationGeneration)
        recordHeartbeatIfNeeded()
        guard requestsDisplay else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.renderLock.lock()
            self.displayRequestPending = false
            self.renderLock.unlock()
            self.metalView.setNeedsDisplay()
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        view.setNeedsDisplay()
    }

    func draw(in view: MTKView) {
        renderLock.lock()
        guard !renderInFlight else {
            redrawAfterFlight = true
            renderLock.unlock()
            return
        }
        renderInFlight = true
        let item = item
        let preparedCubeData = preparedCubeData
        let regionalLUT = regionalLUT
        let preparedPersonCubeData = preparedPersonCubeData
        let preparedBackgroundCubeData = preparedBackgroundCubeData
        let intensity = intensity
        let fillsBounds = fillsBounds
        let backgroundOnly = backgroundOnly
        let softwareApertureActive = softwareApertureActive
        let softwareApertureFNumber = softwareApertureFNumber
        let portraitMode = portraitMode
        let portraitLighting = portraitLighting
        let portraitLightingIntensity = portraitLightingIntensity
        let requiresMask = backgroundOnly || regionalLUT?.hasEffect == true || softwareApertureActive
            || (portraitLighting != .natural && portraitLightingIntensity > 0)
        let segmentationSample = requiresMask ? latestSegmentationSample.flatMap {
            ProcessInfo.processInfo.systemUptime - $0.frame.inputUptime <= 0.75 ? $0 : nil
        } : nil
        let source = segmentationSample?.frame.source ?? latestImage
        let rotationAngle = segmentationSample?.frame.rotationAngle
            ?? latestOrientation.map { CGFloat($0.previewRotationDegrees) }
            ?? self.rotationAngle
        let mirrored = segmentationSample?.frame.mirrored ?? latestOrientation?.mirror ?? self.mirrored
        let backgroundMask = segmentationSample?.backgroundMask
        let previousValidDisplayImage = latestValidDisplayImage
        let sourceInputUptime = segmentationSample?.frame.inputUptime ?? latestImageUptime
        let colorPlan = segmentationSample?.frame.colorPlan ?? latestDisplayColorPlan
        let colorContract = colorPlan.colorContract
        inFlightInputUptime = sourceInputUptime
        renderLock.unlock()
        // ICLOG27001: session/orientation transitions can request a draw before
        // the first source arrives. Do not acquire a drawable or GPU command
        // buffer for an empty frame; retain the existing stall recovery budget.
        guard let source else {
            noteRenderFailure(reason: "source_pending", missingResources: "source")
            finishRender(commandBuffer: nil)
            return
        }
        let isHDR = colorPlan.usesExtendedDynamicRangeContent
        let renderColorSpace = CameraPreviewDisplayColorPlan.renderColorSpace(
            for: colorPlan,
            displayColorSpace: colorSpace,
            hdrColorSpace: hdrColorSpace
        )
        let metalLayer = view.layer as? CAMetalLayer
        if displaysHDR != isHDR || metalLayer?.colorspace?.name != renderColorSpace.name {
            displaysHDR = isHDR
            view.colorPixelFormat = isHDR ? .rgba16Float : .bgra8Unorm
            metalLayer?.colorspace = renderColorSpace
            metalLayer?.wantsExtendedDynamicRangeContent = isHDR
        }
        let cadence = resolvedCadence(at: ProcessInfo.processInfo.systemUptime)
        let drawableSize = cadence.drawableSize(bounds: view.bounds.size, scale: view.contentScaleFactor)
        if view.drawableSize != drawableSize { view.drawableSize = drawableSize }
        let drawable = view.currentDrawable
        let commandBuffer = commandQueue?.makeCommandBuffer()
        guard let context,
              let commandBuffer,
              let drawable,
              view.drawableSize.width > 0,
              view.drawableSize.height > 0 else {
            let missing = [
                context == nil ? "ci_context" : nil,
                commandBuffer == nil ? "command_buffer" : nil,
                drawable == nil ? "drawable" : nil,
                view.drawableSize.width <= 0 || view.drawableSize.height <= 0 ? "drawable_size" : nil
            ].compactMap { $0 }.joined(separator: ",")
            noteRenderFailure(
                reason: drawable == nil ? "drawable_nil" : "render_resources_unavailable",
                missingResources: missing
            )
            finishRender(commandBuffer: nil)
            return
        }
        var oriented = Self.orientedImage(source, rotationAngle: rotationAngle, mirrored: mirrored)
        if !portraitMode, portraitLighting != .natural, portraitLightingIntensity > 0 {
            if let backgroundMask {
                let result = PortraitLightingRenderer.render(image: oriented, effect: portraitLighting,
                    intensity: portraitLightingIntensity, personMask: backgroundMask.applyingFilter("CIColorInvert"))
                oriented = result.image
                lightingStatusLabel.text = result.status.unavailableReason == nil ? nil : "Portrait lighting unavailable"
            } else { lightingStatusLabel.text = "Portrait lighting: person not detected" }
        } else { lightingStatusLabel.text = nil }

        let preparingDisplayImage = Self.displayImageWhilePreparing(
            previousValidDisplayImage: previousValidDisplayImage,
            extent: oriented.extent
        )
        var preparingLUT = false
        var filtered: CIImage
        if let regionalLUT {
            if regionalLUT.hasEffect {
                if let backgroundMask,
                   let regionalImage = CameraRegionalLUTRenderer.render(
                        source: oriented,
                        snapshot: regionalLUT,
                        personMask: CameraMaskCompositor.normalizedMask(
                            backgroundMask,
                            to: oriented.extent
                        ).applyingFilter("CIColorInvert"),
                        colorContract: colorContract,
                        preparedPersonCubeData: preparedPersonCubeData,
                        preparedBackgroundCubeData: preparedBackgroundCubeData
                   ) {
                    filtered = regionalImage
                } else {
                    preparingLUT = true
                    filtered = preparingDisplayImage
                }
            } else {
                filtered = oriented
            }
        } else if let item {
            if let lutImage = CameraLUTRenderer.filteredImage(
                oriented,
                item: item,
                intensity: intensity,
                colorContract: colorContract,
                preparedCubeData: preparedCubeData
            ) {
                if backgroundOnly {
                    if let backgroundMask,
                       let blended = CameraMaskCompositor.blendedImage(
                            source: oriented,
                            filtered: lutImage,
                            backgroundMask: backgroundMask
                       ) {
                        filtered = blended
                    } else {
                        preparingLUT = true
                        filtered = preparingDisplayImage
                    }
                } else {
                    filtered = lutImage
                }
            } else {
                preparingLUT = true
                filtered = preparingDisplayImage
            }
        } else {
            filtered = oriented
        }
        // APRALL2801: software depth-of-field. Blur the background region of the
        // already-graded image using the same segmentation mask the LUT paths
        // use. Skipped while the LUT mask is still preparing so the blur never
        // runs against a placeholder frame.
        if portraitMode {
            let state: String
            if !preparingLUT, let backgroundMask, requiresMask {
                let effects = PortraitEffectsRenderer.render(
                    image: filtered, backgroundMask: backgroundMask,
                    apertureFNumber: softwareApertureFNumber,
                    lighting: portraitLighting, lightingIntensity: portraitLightingIntensity,
                    maskSource: segmentationSample?.source == "avdepthdata_preview" ? .depth : .personSegmentation
                )
                filtered = effects.image
                if effects.lightingStatus.unavailableReason != nil {
                    // PORMAT1003: a failed blur/kernel must not announce success.
                    state = "effects_unavailable"
                    lightingStatusLabel.text = String(localized: "Portrait · effects unavailable")
                } else if effects.backgroundBlurApplied || effects.lightingStatus.applied {
                    state = "person_mask_ready"
                    lightingStatusLabel.text = String(localized: "Portrait · effects ready")
                } else {
                    state = "effects_off"
                    lightingStatusLabel.text = nil
                }
            } else if requiresMask {
                state = "subject_pending"
                lightingStatusLabel.text = String(localized: "Portrait · finding subject")
            } else {
                state = "effects_off"
                lightingStatusLabel.text = nil
            }
            if lastPortraitPreviewState != state {
                lastPortraitPreviewState = state
                CameraDiagnostics.shared.record("portrait_preview_effects_state", fields: [
                    "state": state, "mask": segmentationSample?.source ?? "unavailable",
                    "aperture": softwareApertureFNumber.map { String(format: "f/%.1f", $0) } ?? "off",
                    "lighting": portraitLighting.rawValue
                ])
            }
        } else if !preparingLUT, softwareApertureActive, let fNumber = softwareApertureFNumber,
                  let backgroundMask,
                  let blurred = SoftwareApertureRenderer.blurredBackground(
                      source: filtered, backgroundMask: backgroundMask, fNumber: fNumber
                  ) {
            filtered = blurred
        }
        if preparingLUT {
            lightingStatusLabel.text = "LUT mask: preparing"
        } else {
            renderLock.lock()
            latestValidDisplayImage = filtered
            renderLock.unlock()
        }
        let destination = CGRect(origin: .zero, size: view.drawableSize)
        let scaleX = destination.width / max(filtered.extent.width, 1)
        let scaleY = destination.height / max(filtered.extent.height, 1)
        let scale = fillsBounds ? max(scaleX, scaleY) : min(scaleX, scaleY)
        let scaled = filtered.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let translated = scaled.transformed(by: CGAffineTransform(
            translationX: destination.midX - scaled.extent.midX,
            y: destination.midY - scaled.extent.midY
        ))
        // Aspect fill already covers the whole drawable, so compositing over a
        // full-screen black image only added a second full-resolution pass.
        // Aspect fit still needs the letterbox.
        let letterboxed = translated.extent.insetBy(dx: -0.5, dy: -0.5).contains(destination)
            ? translated
            : translated.composited(over: CIImage(color: .black).cropped(to: destination))
        let encodeStartUptime = ProcessInfo.processInfo.systemUptime
        context.render(
            letterboxed,
            to: drawable.texture,
            commandBuffer: commandBuffer,
            bounds: destination,
            colorSpace: renderColorSpace
        )
        let encodeDurationMs = (ProcessInfo.processInfo.systemUptime - encodeStartUptime) * 1_000
        renderLock.lock()
        inFlightEncodeDurationMs = encodeDurationMs
        renderLock.unlock()
        commandBuffer.present(drawable)
        renderLock.lock()
        submittedFrameCount += 1
        renderLock.unlock()
        commandBuffer.addCompletedHandler { [weak self] commandBuffer in
            self?.finishRender(commandBuffer: commandBuffer)
        }
        commandBuffer.commit()
        recordHeartbeatIfNeeded()
    }

    /// Must be called with `renderLock` held: the cache is written from the
    /// capture queue and cleared from the main thread when the driver or the
    /// colour basis changes.
    private func resolvedColorSetup(for pixelBuffer: CVPixelBuffer) -> CachedColorSetup {
        // Compared as three integers: building a signature string here allocated
        // on every delivered frame just to answer "same format as last time?".
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let pixelFormat = CVPixelBufferGetPixelFormatType(pixelBuffer)
        if let cachedColorSetup, cachedColorSetup.matches(
            width: width,
            height: height,
            pixelFormat: pixelFormat
        ) {
            return cachedColorSetup
        }
        let profile = CameraVideoColorProfile.read(from: pixelBuffer)
        let setup = CachedColorSetup(
            width: width,
            height: height,
            pixelFormat: pixelFormat,
            profile: profile,
            sourceColorSpace: CameraVideoColorProfile.sourceColorSpace(
                for: pixelBuffer,
                profile: profile
            )
        )
        cachedColorSetup = setup
        return setup
    }

    private func resolvedCadence(at uptime: TimeInterval) -> CameraPreviewProcessingCadence {
        cadenceLock.lock()
        if uptime - cadenceResolvedUptime < Self.cadenceRefreshInterval {
            let cached = processingCadence
            cadenceLock.unlock()
            return cached
        }
        cadenceResolvedUptime = uptime
        cadenceLock.unlock()
        let processInfo = ProcessInfo.processInfo
        return CameraPreviewProcessingCadence.resolve(
            thermalState: processInfo.thermalState,
            lowPowerMode: processInfo.isLowPowerModeEnabled
        )
    }

    private func scheduleSegmentation(
        frame: SegmentationFrame?,
        generation: UInt64
    ) {
        guard let frame else { return }
        segmentationQueue.async { [weak self] in
            guard let self else { return }
            let oriented = Self.orientedImage(
                frame.source,
                rotationAngle: frame.rotationAngle,
                mirrored: frame.mirrored
            )
            let analysisImage = CameraPersonMaskRenderer.analysisImage(
                oriented,
                maximumDimension: frame.maximumAnalysisDimension
            )
            let mask = (try? CameraPersonMaskRenderer.backgroundMask(
                for: analysisImage,
                quality: CameraPersonMaskQualityPolicy.quality(for: frame.requiresPerson ? .portraitPreview : .livePreview),
                requiresPerson: frame.requiresPerson,
                feathersEdges: !frame.requiresPerson
            )).map {
                CameraMaskCompositor.normalizedMask($0, to: oriented.extent)
            }
            var nextFrame: SegmentationFrame?
            var didPublish = false
            var sourceChanged = false
            self.renderLock.lock()
            guard self.segmentationGeneration == generation,
                  self.backgroundOnly || self.regionalLUT?.hasEffect == true
                    || self.softwareApertureActive
                    || (self.portraitLighting != .natural && self.portraitLightingIntensity > 0) else {
                self.renderLock.unlock()
                return
            }
            if let mask,
               (self.latestSegmentationSample?.frame.sequence ?? 0) <= frame.sequence {
                let sample = SegmentationSample(
                    frame: frame,
                    backgroundMask: mask,
                    source: "vision_person_segmentation"
                )
                sourceChanged = self.latestBackgroundMaskSource != sample.source
                self.latestSegmentationSample = sample
                self.latestBackgroundMaskSource = sample.source
                didPublish = true
            }
            if mask == nil, frame.requiresPerson,
               (self.latestSegmentationSample?.frame.sequence ?? 0) <= frame.sequence {
                self.latestSegmentationSample = nil
                self.latestBackgroundMaskSource = "unavailable"
                didPublish = true
            }
            if let pending = self.pendingSegmentationFrame,
               pending.sequence > frame.sequence,
               pending.sequence > (self.latestSegmentationSample?.frame.sequence ?? 0) {
                nextFrame = pending
            }
            self.pendingSegmentationFrame = nil
            self.segmentationInFlight = nextFrame != nil
            self.renderLock.unlock()
            if sourceChanged {
                CameraDiagnostics.shared.record("lut_preview_background_mask_source", fields: [
                    "source": "vision_person_segmentation"
                ])
            }
            if didPublish {
                DispatchQueue.main.async { [weak self] in
                    self?.metalView.setNeedsDisplay()
                }
            }
            self.scheduleSegmentation(frame: nextFrame, generation: generation)
        }
    }

    private static func depthSegmentationSample(
        frame: SegmentationFrame,
        normalizedDepth: CVPixelBuffer
    ) -> SegmentationSample? {
        let oriented = orientedImage(
            frame.source,
            rotationAngle: frame.rotationAngle,
            mirrored: frame.mirrored
        )
        let orientedDepth = orientedImage(
            CIImage(cvPixelBuffer: normalizedDepth),
            rotationAngle: frame.rotationAngle,
            mirrored: frame.mirrored
        )
        guard let mask = CameraMaskCompositor.depthBackgroundMask(
            orientedDepth,
            threshold: 0.5,
            isDisparity: false,
            to: oriented.extent
        ) else { return nil }
        return SegmentationSample(
            frame: frame,
            backgroundMask: mask,
            source: "avdepthdata_preview"
        )
    }

    static func orientedImage(
        _ image: CIImage,
        rotationAngle: CGFloat,
        mirrored: Bool
    ) -> CIImage {
        var output = image
        let normalizedDegrees = rotationAngle.truncatingRemainder(dividingBy: 360)
        if normalizedDegrees != 0 {
            // AVCapture angles are clockwise; Core Image uses a Y-up coordinate system.
            output = output.transformed(by: CGAffineTransform(
                rotationAngle: -normalizedDegrees * .pi / 180
            ))
        }
        output = output.transformed(by: CGAffineTransform(
            translationX: -output.extent.minX,
            y: -output.extent.minY
        ))
        if mirrored {
            output = output.transformed(by: CGAffineTransform(
                a: -1,
                b: 0,
                c: 0,
                d: 1,
                tx: output.extent.width,
                ty: 0
            ))
        }
        return output
    }

    static func displayImageWhilePreparing(
        previousValidDisplayImage: CIImage?,
        extent: CGRect
    ) -> CIImage {
        previousValidDisplayImage ?? CIImage(color: .black).cropped(to: extent)
    }

    private func finishRender(commandBuffer: MTLCommandBuffer?) {
        renderLock.lock()
        let completionUptime = ProcessInfo.processInfo.systemUptime
        renderInFlight = false
        if let commandBuffer, commandBuffer.status == .completed {
            completedFrameCount += 1
            lastRenderCompletionUptime = completionUptime
            if let inputUptime = inFlightInputUptime {
                let durationMs = max(0, completionUptime - inputUptime) * 1_000
                lastInputToCompletionDurationMs = durationMs
                maximumInputToCompletionDurationMs = max(
                    maximumInputToCompletionDurationMs,
                    durationMs
                )
            }
            if commandBuffer.gpuEndTime > commandBuffer.gpuStartTime {
                lastGPUExecutionDurationMs = (
                    commandBuffer.gpuEndTime - commandBuffer.gpuStartTime
                ) * 1_000
            }
            lastEncodeDurationMs = inFlightEncodeDurationMs
            consecutiveRenderFailures = 0
            firstRenderFailureUptime = nil
        } else if commandBuffer != nil {
            commandBufferErrorCount += 1
        }
        inFlightInputUptime = nil
        inFlightEncodeDurationMs = nil
        let shouldReportFirstFrame = !reportedFirstFrame && commandBuffer?.status == .completed
        if shouldReportFirstFrame { reportedFirstFrame = true }
        let shouldRedraw = redrawAfterFlight && latestImage != nil
        redrawAfterFlight = false
        let firstFrameFields = shouldReportFirstFrame
            ? [
                "lut": item?.id ?? "none",
                "intensity": String(intensity),
                "width": String(Int(metalView.drawableSize.width)),
                "height": String(Int(metalView.drawableSize.height))
            ]
            : nil
        renderLock.unlock()
        if commandBuffer?.status == .completed, CameraPerformanceProbe.enabled {
            CameraPerformanceProbe.shared.processedPreviewCompleted()
        }
        if let firstFrameFields {
            CameraDiagnostics.shared.record("lut_preview_first_frame", fields: firstFrameFields)
        }
        if commandBuffer != nil, commandBuffer?.status != .completed {
            noteRenderFailure(reason: "command_buffer_failed")
        }
        recordHeartbeatIfNeeded()
        guard shouldRedraw else { return }
        DispatchQueue.main.async { [weak self] in
            self?.metalView.setNeedsDisplay()
        }
    }

    private func startWatchdogIfNeeded() {
        guard watchdogTimer == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.checkRendererLiveness()
        }
        watchdogTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func checkRendererLiveness() {
        renderLock.lock()
        let now = ProcessInfo.processInfo.systemUptime
        let hasReceivedFrame = receivedFrameCount > 0
        let inputAge = now - lastInputUptime
        let renderAge = now - lastRenderCompletionUptime
        let inFlight = renderInFlight
        renderLock.unlock()

        guard hasReceivedFrame else { return }
        if inputAge >= 1 {
            noteRenderFailure(reason: "sensor_frame_stalled")
        } else if inFlight && renderAge >= 0.75 {
            noteRenderFailure(reason: "gpu_completion_timeout")
        }
        recordHeartbeatIfNeeded()
    }

    private func noteRenderFailure(reason: String, missingResources: String? = nil) {
        renderLock.lock()
        let now = ProcessInfo.processInfo.systemUptime
        consecutiveRenderFailures += 1
        if firstRenderFailureUptime == nil { firstRenderFailureUptime = now }
        let shouldFallback = !rendererFailureReported
            && consecutiveRenderFailures >= 3
            && now - (firstRenderFailureUptime ?? now) >= 0.5
        if reason == "drawable_nil" { drawableNilCount += 1 }
        let failureCount = consecutiveRenderFailures
        let currentDrawableNilCount = drawableNilCount
        let currentCommandBufferErrorCount = commandBufferErrorCount
        let fallback = shouldFallback ? onRendererFailure : nil
        if shouldFallback { rendererFailureReported = true }
        renderLock.unlock()
        if failureCount == 1 || failureCount == 3 || shouldFallback || failureCount.isMultiple(of: 30) {
            let event = reason == "source_pending" && !shouldFallback
                ? "lut_preview_waiting_for_source" : "lut_preview_render_failure"
            CameraDiagnostics.shared.record(event, fields: [
                "reason": reason,
                "missing_resources": missingResources ?? "none",
                "consecutive_failures": String(failureCount),
                "drawable_nil_count": String(currentDrawableNilCount),
                "command_buffer_error_count": String(currentCommandBufferErrorCount)
            ])
        }
        if let fallback {
            CameraDiagnostics.shared.record("lut_preview_native_fallback_requested", fields: [
                "reason": reason,
                "failure_count": String(failureCount)
            ])
            DispatchQueue.main.async { fallback() }
        }
    }

    private func recordHeartbeatIfNeeded() {
        renderLock.lock()
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastHeartbeatUptime >= 1 else {
            renderLock.unlock()
            return
        }
        lastHeartbeatUptime = now
        let copyMetrics = sensorDriver?.copyMetricsSnapshot()
        let fields: [String: String] = [
            "driver": sensorDriver?.frameDiagnosticLabel ?? "disconnected",
            "lut_color_basis": usesVideoColorProfile ? "recorded_video" : "display_p3_photo",
            "source_color_primaries": latestColorProfile.colorPrimaries,
            "source_transfer_function": latestColorProfile.transferFunction,
            "source_color_range": latestColorProfile.colorContract.input.range.rawValue,
            "received_frames": String(receivedFrameCount),
            "driver_input_frames": String(copyMetrics?.inputFrames ?? 0),
            "driver_delivered_frames": String(copyMetrics?.deliveredFrames ?? 0),
            "copy_cadence_skipped_frames": String(copyMetrics?.cadenceSkippedFrames ?? 0),
            "copy_allocation_failures": String(copyMetrics?.allocationFailures ?? 0),
            "copy_plane_failures": String(copyMetrics?.pixelCopyFailures ?? 0),
            "stale_driver_frames": String(copyMetrics?.staleFrames ?? 0),
            "accepted_frames": String(acceptedFrameCount),
            "submitted_frames": String(submittedFrameCount),
            "completed_frames": String(completedFrameCount),
            "dropped_frames": String(droppedFrameCount),
            "in_flight": String(renderInFlight),
            "drawable_nil_count": String(drawableNilCount),
            "command_buffer_error_count": String(commandBufferErrorCount),
            "consecutive_render_failures": String(consecutiveRenderFailures),
            "input_age_ms": String(format: "%.1f", max(0, now - lastInputUptime) * 1_000),
            "render_completion_age_ms": String(format: "%.1f", max(0, now - lastRenderCompletionUptime) * 1_000),
            "last_pts_seconds": lastInputTimestamp.map { String(CMTimeGetSeconds($0)) } ?? "unknown",
            "processing_fps_cap": String(format: "%.0f", processingCadence.maximumFramesPerSecond),
            "analysis_stride": String(processingCadence.analysisSampleStride),
            "segmentation_stride": String(processingCadence.segmentationSampleStride),
            "renderer_fallback_reported": String(rendererFailureReported),
            "thermal_state": String(describing: ProcessInfo.processInfo.thermalState),
            "last_input_to_completion_ms": lastInputToCompletionDurationMs.map {
                String(format: "%.2f", $0)
            } ?? "unknown",
            "max_input_to_completion_ms": String(
                format: "%.2f",
                maximumInputToCompletionDurationMs
            ),
            "last_gpu_execution_ms": lastGPUExecutionDurationMs.map {
                String(format: "%.2f", $0)
            } ?? "unknown",
            "last_encode_ms": lastEncodeDurationMs.map {
                String(format: "%.2f", $0)
            } ?? "unknown",
            // HZDIAG: what the preview is actually drawing — the applied cardinal
            // rotation and the delivered image size — so we can tell whether the
            // baked-in Horizon Lock roll is being shown or overwritten.
            "applied_preview_rotation": latestOrientation.map {
                String(format: "%.1f", $0.previewRotationDegrees)
            } ?? String(format: "%.1f", Double(rotationAngle)),
            "orientation_epoch": latestOrientation.map { String($0.orientationEpoch) } ?? "none",
            "image_extent": latestImage.map {
                "\(Int($0.extent.width))x\(Int($0.extent.height))"
            } ?? "none"
        ]
        renderLock.unlock()
        CameraDiagnostics.shared.record("lut_preview_heartbeat", fields: fields)
    }
}

struct CameraAnalysisOverlay: UIViewRepresentable {
    let sensorDriver: CameraSensorDriver
    let visibleAspectRatio: CGFloat
    let rotationAngle: CGFloat
    let histogramEnabled: Bool
    let zebraEnabled: Bool
    let focusPeakingEnabled: Bool
    let waveformEnabled: Bool
    let rgbParadeEnabled: Bool
    let vectorscopeEnabled: Bool

    func makeUIView(context: Context) -> CameraAnalysisOverlayView {
        let view = CameraAnalysisOverlayView(frame: .zero)
        view.configure(
            sensorDriver: sensorDriver,
            visibleAspectRatio: visibleAspectRatio,
            rotationAngle: rotationAngle,
            histogramEnabled: histogramEnabled,
            zebraEnabled: zebraEnabled,
            focusPeakingEnabled: focusPeakingEnabled,
            waveformEnabled: waveformEnabled,
            rgbParadeEnabled: rgbParadeEnabled,
            vectorscopeEnabled: vectorscopeEnabled
        )
        return view
    }

    func updateUIView(_ uiView: CameraAnalysisOverlayView, context: Context) {
        uiView.configure(
            sensorDriver: sensorDriver,
            visibleAspectRatio: visibleAspectRatio,
            rotationAngle: rotationAngle,
            histogramEnabled: histogramEnabled,
            zebraEnabled: zebraEnabled,
            focusPeakingEnabled: focusPeakingEnabled,
            waveformEnabled: waveformEnabled,
            rgbParadeEnabled: rgbParadeEnabled,
            vectorscopeEnabled: vectorscopeEnabled
        )
    }

    static func dismantleUIView(_ uiView: CameraAnalysisOverlayView, coordinator: ()) {
        uiView.disconnect()
    }
}

final class CameraAnalysisOverlayView: UIView, MTKViewDelegate {
    private let stateLock = NSLock()
    private var visibleAspectRatio: CGFloat = 0.75
    private var rotationAngle: CGFloat = 90
    private var latestOrientation: CameraOrientationResolution?
    private let metalView: MTKView
    private let context: CIContext?
    private let commandQueue: MTLCommandQueue?
    private let histogramBackdrop = CAShapeLayer()
    private let histogramLayer = CAShapeLayer()
    private let waveformBackdrop = CAShapeLayer()
    private let waveformLayer = CAShapeLayer()
    private let paradeBackdrop = CAShapeLayer()
    private let redParadeLayer = CAShapeLayer()
    private let greenParadeLayer = CAShapeLayer()
    private let blueParadeLayer = CAShapeLayer()
    private let vectorscopeBackdrop = CAShapeLayer()
    private let vectorscopeLayer = CAShapeLayer()
    private weak var sensorDriver: CameraSensorDriver?
    private var liveFrameHandlerID: UUID?
    private var liveFrameGeneration: UInt64 = 0
    private var latestImage: CIImage?
    private var histogramEnabled = false
    private var zebraEnabled = false
    private var focusPeakingEnabled = false
    private var waveformEnabled = false
    private var rgbParadeEnabled = false
    private var vectorscopeEnabled = false
    private var acceptedFrameIndex = 0
    private var nextEligibleFrameUptime: TimeInterval?
    private var processingCadence = CameraPreviewProcessingCadence.resolve(
        thermalState: .nominal,
        lowPowerMode: false
    )
    private var displayRequestPending = false
    private var renderInFlight = false
    private var redrawAfterFlight = false
    private let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)
        ?? CGColorSpaceCreateDeviceRGB()

    override init(frame: CGRect) {
        let device = MTLCreateSystemDefaultDevice()
        metalView = MTKView(frame: frame, device: device)
        context = device.map { CIContext(mtlDevice: $0, options: [.cacheIntermediates: false]) }
        commandQueue = device?.makeCommandQueue()
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isOpaque = false
        backgroundColor = .clear
        metalView.isOpaque = false
        metalView.backgroundColor = .clear
        metalView.clearColor = MTLClearColorMake(0, 0, 0, 0)
        metalView.framebufferOnly = false
        metalView.colorPixelFormat = .bgra8Unorm_srgb
        metalView.enableSetNeedsDisplay = true
        metalView.isPaused = true
        metalView.autoResizeDrawable = false
        metalView.delegate = self
        addSubview(metalView)

        histogramBackdrop.fillColor = UIColor.black.withAlphaComponent(0.48).cgColor
        histogramBackdrop.strokeColor = UIColor.white.withAlphaComponent(0.24).cgColor
        histogramBackdrop.lineWidth = 1
        layer.addSublayer(histogramBackdrop)
        histogramLayer.fillColor = UIColor.clear.cgColor
        histogramLayer.strokeColor = UIColor.white.cgColor
        histogramLayer.lineWidth = 1.5
        histogramLayer.lineJoin = .round
        layer.addSublayer(histogramLayer)

        for backdrop in [waveformBackdrop, paradeBackdrop, vectorscopeBackdrop] {
            backdrop.fillColor = UIColor.black.withAlphaComponent(0.48).cgColor
            backdrop.strokeColor = UIColor.white.withAlphaComponent(0.24).cgColor
            backdrop.lineWidth = 1
            layer.addSublayer(backdrop)
        }
        waveformLayer.fillColor = UIColor.clear.cgColor
        waveformLayer.strokeColor = UIColor.cyan.cgColor
        waveformLayer.lineWidth = 1.2
        layer.addSublayer(waveformLayer)
        for (scopeLayer, color) in [
            (redParadeLayer, UIColor.systemRed),
            (greenParadeLayer, UIColor.systemGreen),
            (blueParadeLayer, UIColor.systemBlue)
        ] {
            scopeLayer.fillColor = UIColor.clear.cgColor
            scopeLayer.strokeColor = color.cgColor
            scopeLayer.lineWidth = 1
            layer.addSublayer(scopeLayer)
        }
        vectorscopeLayer.fillColor = UIColor.cyan.withAlphaComponent(0.75).cgColor
        vectorscopeLayer.strokeColor = UIColor.clear.cgColor
        layer.addSublayer(vectorscopeLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        metalView.frame = AVMakeRect(aspectRatio: CGSize(width: visibleAspectRatio, height: 1), insideRect: bounds)
        metalView.setNeedsDisplay()
        metalView.clipsToBounds = true
        let histogramFrame = CGRect(x: 18, y: 106, width: 144, height: 64)
        histogramBackdrop.frame = histogramFrame
        histogramBackdrop.path = UIBezierPath(
            roundedRect: histogramBackdrop.bounds,
            cornerRadius: 8
        ).cgPath
        histogramLayer.frame = histogramFrame.insetBy(dx: 6, dy: 6)
        var nextY = histogramEnabled ? histogramFrame.maxY + 8 : histogramFrame.minY
        nextY = layoutScope(
            backdrop: waveformBackdrop,
            contentLayers: [waveformLayer],
            enabled: waveformEnabled,
            y: nextY
        )
        nextY = layoutScope(
            backdrop: paradeBackdrop,
            contentLayers: [redParadeLayer, greenParadeLayer, blueParadeLayer],
            enabled: rgbParadeEnabled,
            y: nextY
        )
        _ = layoutScope(
            backdrop: vectorscopeBackdrop,
            contentLayers: [vectorscopeLayer],
            enabled: vectorscopeEnabled,
            y: nextY
        )
    }

    private func layoutScope(
        backdrop: CAShapeLayer,
        contentLayers: [CAShapeLayer],
        enabled: Bool,
        y: CGFloat
    ) -> CGFloat {
        backdrop.isHidden = !enabled
        contentLayers.forEach { $0.isHidden = !enabled }
        guard enabled else { return y }
        let frame = CGRect(x: 18, y: y, width: 144, height: 64)
        backdrop.frame = frame
        backdrop.path = UIBezierPath(roundedRect: backdrop.bounds, cornerRadius: 8).cgPath
        contentLayers.forEach { $0.frame = frame.insetBy(dx: 6, dy: 6) }
        return frame.maxY + 8
    }

    func configure(
        sensorDriver: CameraSensorDriver,
        visibleAspectRatio: CGFloat,
        rotationAngle: CGFloat,
        histogramEnabled: Bool,
        zebraEnabled: Bool,
        focusPeakingEnabled: Bool,
        waveformEnabled: Bool,
        rgbParadeEnabled: Bool,
        vectorscopeEnabled: Bool
    ) {
        stateLock.lock()
        let driverChanged = self.sensorDriver !== sensorDriver
        let geometryChanged = self.visibleAspectRatio != visibleAspectRatio || self.rotationAngle != rotationAngle
        self.visibleAspectRatio = visibleAspectRatio
        self.rotationAngle = rotationAngle
        let configurationChanged = geometryChanged || self.histogramEnabled != histogramEnabled
            || self.zebraEnabled != zebraEnabled
            || self.focusPeakingEnabled != focusPeakingEnabled
            || self.waveformEnabled != waveformEnabled
            || self.rgbParadeEnabled != rgbParadeEnabled
            || self.vectorscopeEnabled != vectorscopeEnabled
        self.histogramEnabled = histogramEnabled
        self.zebraEnabled = zebraEnabled
        self.focusPeakingEnabled = focusPeakingEnabled
        self.waveformEnabled = waveformEnabled
        self.rgbParadeEnabled = rgbParadeEnabled
        self.vectorscopeEnabled = vectorscopeEnabled
        if driverChanged || geometryChanged {
            latestOrientation = nil
            latestImage = nil
            acceptedFrameIndex = 0
            nextEligibleFrameUptime = nil
            displayRequestPending = false
        }
        if driverChanged {
            liveFrameGeneration &+= 1
        }
        stateLock.unlock()
        histogramBackdrop.isHidden = !histogramEnabled
        histogramLayer.isHidden = !histogramEnabled
        metalView.isHidden = !zebraEnabled && !focusPeakingEnabled
        setNeedsLayout()
        if driverChanged {
            removeLiveFrameHandler()
            stateLock.lock()
            self.sensorDriver = sensorDriver
            let generation = liveFrameGeneration
            stateLock.unlock()
            let sourceDriver = sensorDriver
            let handlerID = sourceDriver.addLiveFrameHandler(retainedBufferAllowance: 2) { [weak self, weak sourceDriver] pixelBuffer, timestamp in
                guard let sourceDriver else { return }
                self?.receive(
                    pixelBuffer,
                    timestamp: timestamp,
                    from: sourceDriver,
                    generation: generation
                )
            }
            stateLock.lock()
            let registrationAccepted = liveFrameGeneration == generation && self.sensorDriver === sourceDriver
            if registrationAccepted { liveFrameHandlerID = handlerID }
            stateLock.unlock()
            if !registrationAccepted { sourceDriver.removeLiveFrameHandler(handlerID) }
        }
        if configurationChanged || driverChanged {
            metalView.setNeedsDisplay()
        }
    }

    func disconnect() {
        stateLock.lock()
        liveFrameGeneration &+= 1
        stateLock.unlock()
        removeLiveFrameHandler()
        stateLock.lock()
        sensorDriver = nil
        latestImage = nil
        acceptedFrameIndex = 0
        nextEligibleFrameUptime = nil
        displayRequestPending = false
        redrawAfterFlight = false
        stateLock.unlock()
    }

    deinit {
        removeLiveFrameHandler()
    }

    private func removeLiveFrameHandler() {
        stateLock.lock()
        let handlerID = liveFrameHandlerID
        let driver = sensorDriver
        liveFrameHandlerID = nil
        stateLock.unlock()
        guard let handlerID else { return }
        driver?.removeLiveFrameHandler(handlerID)
    }

    private func receive(
        _ pixelBuffer: CVPixelBuffer,
        timestamp: CMTime,
        from sourceDriver: CameraSensorDriver,
        generation: UInt64
    ) {
        let processInfo = ProcessInfo.processInfo
        let cadence = CameraPreviewProcessingCadence.resolve(
            thermalState: processInfo.thermalState,
            lowPowerMode: processInfo.isLowPowerModeEnabled
        )
        let now = processInfo.systemUptime
        stateLock.lock()
        guard liveFrameGeneration == generation, sensorDriver === sourceDriver else {
            stateLock.unlock()
            return
        }
        if processingCadence != cadence {
            processingCadence = cadence
            nextEligibleFrameUptime = nil
        }
        guard cadence.acceptsFrame(
            at: now,
            nextEligibleUptime: &nextEligibleFrameUptime
        ) else {
            stateLock.unlock()
            return
        }
        acceptedFrameIndex += 1
        let shouldMeasureHistogram = histogramEnabled
            && acceptedFrameIndex.isMultiple(of: cadence.analysisSampleStride)
        let shouldMeasureScopes = (waveformEnabled || rgbParadeEnabled || vectorscopeEnabled)
            && acceptedFrameIndex.isMultiple(of: cadence.analysisSampleStride)
        let shouldDraw = zebraEnabled || focusPeakingEnabled
        if shouldDraw {
            latestOrientation = sourceDriver.orientationResolutionSnapshot
            latestImage = CIImage(cvPixelBuffer: pixelBuffer)
        }
        let shouldScheduleDisplay: Bool
        if shouldDraw, renderInFlight {
            redrawAfterFlight = true
            shouldScheduleDisplay = false
        } else {
            shouldScheduleDisplay = shouldDraw && !displayRequestPending
            if shouldScheduleDisplay { displayRequestPending = true }
        }
        stateLock.unlock()
        let histogram = shouldMeasureHistogram ? Self.luminanceHistogram(pixelBuffer) : nil
        let scopes = shouldMeasureScopes ? Self.scopeMeasurements(pixelBuffer) : nil
        guard histogram != nil || scopes != nil || shouldScheduleDisplay else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            stateLock.lock()
            let isCurrentDriver = liveFrameGeneration == generation && sensorDriver === sourceDriver
            if isCurrentDriver, shouldScheduleDisplay {
                displayRequestPending = false
            }
            stateLock.unlock()
            guard isCurrentDriver else { return }
            if let histogram { updateHistogram(histogram) }
            if let scopes { updateScopes(scopes) }
            if shouldScheduleDisplay {
                metalView.setNeedsDisplay()
            }
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        view.setNeedsDisplay()
    }

    func draw(in view: MTKView) {
        stateLock.lock()
        guard !renderInFlight else {
            redrawAfterFlight = true
            stateLock.unlock()
            return
        }
        let frameOrientation = latestOrientation
        let rawSource = frameOrientation?.orientationEpoch == sensorDriver?.orientationResolutionSnapshot?.orientationEpoch ? latestImage : nil
        let angle = frameOrientation.map { CGFloat($0.previewRotationDegrees) } ?? rotationAngle
        let mirror = frameOrientation?.mirror ?? false
        let zebraEnabled = zebraEnabled
        let focusPeakingEnabled = focusPeakingEnabled
        guard zebraEnabled || focusPeakingEnabled else {
            stateLock.unlock()
            return
        }
        renderInFlight = true
        stateLock.unlock()
        let cadence = CameraPreviewProcessingCadence.resolve(
            thermalState: ProcessInfo.processInfo.thermalState,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
        let drawableSize = cadence.drawableSize(bounds: view.bounds.size, scale: view.contentScaleFactor)
        if view.drawableSize != drawableSize { view.drawableSize = drawableSize }
        guard zebraEnabled || focusPeakingEnabled,
              let context,
              let commandQueue,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let drawable = view.currentDrawable else {
            finishRender()
            return
        }
        guard let rawSource else {
            let destination = CGRect(origin: .zero, size: view.drawableSize)
            context.render(CIImage(color: .clear).cropped(to: destination), to: drawable.texture,
                           commandBuffer: commandBuffer, bounds: destination, colorSpace: colorSpace)
            commandBuffer.present(drawable)
            commandBuffer.addCompletedHandler { [weak self] _ in
                self?.finishRender()
            }
            commandBuffer.commit()
            return
        }
        let source = LUTCameraPreviewView.orientedImage(rawSource, rotationAngle: angle, mirrored: mirror)
        var overlay = CIImage(color: .clear).cropped(to: source.extent)
        if zebraEnabled, let zebra = zebraImage(source) {
            overlay = zebra.composited(over: overlay)
        }
        if focusPeakingEnabled, let peaking = focusPeakingImage(source) {
            overlay = peaking.composited(over: overlay)
        }
        let destination = CGRect(origin: .zero, size: view.drawableSize)
        let scale = max(
            destination.width / max(overlay.extent.width, 1),
            destination.height / max(overlay.extent.height, 1)
        )
        let scaled = overlay.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let positioned = scaled.transformed(by: CGAffineTransform(
            translationX: destination.midX - scaled.extent.midX,
            y: destination.midY - scaled.extent.midY
        ))
        context.render(
            positioned,
            to: drawable.texture,
            commandBuffer: commandBuffer,
            bounds: destination,
            colorSpace: colorSpace
        )
        commandBuffer.present(drawable)
        commandBuffer.addCompletedHandler { [weak self] _ in
            self?.finishRender()
        }
        commandBuffer.commit()
    }

    private func finishRender() {
        stateLock.lock()
        renderInFlight = false
        let shouldRedraw = redrawAfterFlight && latestImage != nil && !displayRequestPending
        if shouldRedraw { displayRequestPending = true }
        redrawAfterFlight = false
        stateLock.unlock()
        guard shouldRedraw else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            self.displayRequestPending = false
            self.stateLock.unlock()
            self.metalView.setNeedsDisplay()
        }
    }

    private func zebraImage(_ source: CIImage) -> CIImage? {
        guard let threshold = CIFilter(name: "CIColorThreshold"),
              let stripes = CIFilter(name: "CIStripesGenerator"),
              let blend = CIFilter(name: "CIBlendWithMask") else { return nil }
        threshold.setValue(source, forKey: kCIInputImageKey)
        threshold.setValue(0.92, forKey: "inputThreshold")
        guard let thresholdImage = threshold.outputImage?.cropped(to: source.extent) else { return nil }
        let mask = thresholdImage.applyingFilter("CIMaskToAlpha")
        stripes.setValue(CIVector(x: source.extent.midX, y: source.extent.midY), forKey: "inputCenter")
        stripes.setValue(CIColor(red: 1, green: 0.88, blue: 0, alpha: 0.76), forKey: "inputColor0")
        stripes.setValue(CIColor.clear, forKey: "inputColor1")
        stripes.setValue(5, forKey: "inputWidth")
        stripes.setValue(1, forKey: "inputSharpness")
        guard let stripeImage = stripes.outputImage?.cropped(to: source.extent) else { return nil }
        blend.setValue(stripeImage, forKey: kCIInputImageKey)
        blend.setValue(CIImage(color: .clear).cropped(to: source.extent), forKey: kCIInputBackgroundImageKey)
        blend.setValue(mask, forKey: kCIInputMaskImageKey)
        return blend.outputImage?.cropped(to: source.extent)
    }

    private func focusPeakingImage(_ source: CIImage) -> CIImage? {
        guard let edges = CIFilter(name: "CIEdges"),
              let threshold = CIFilter(name: "CIColorThreshold"),
              let matrix = CIFilter(name: "CIColorMatrix") else { return nil }
        let denoised = source.applyingFilter("CINoiseReduction", parameters: [
            "inputNoiseLevel": 0.02,
            "inputSharpness": 0.35
        ])
        edges.setValue(denoised, forKey: kCIInputImageKey)
        edges.setValue(1.6, forKey: kCIInputIntensityKey)
        guard let edgeImage = edges.outputImage?.cropped(to: source.extent) else { return nil }
        threshold.setValue(edgeImage, forKey: kCIInputImageKey)
        threshold.setValue(0.28, forKey: "inputThreshold")
        guard let focusedEdges = threshold.outputImage?
            .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: 0.5])
            .cropped(to: source.extent) else { return nil }
        matrix.setValue(focusedEdges, forKey: kCIInputImageKey)
        matrix.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputRVector")
        matrix.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputGVector")
        matrix.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputBVector")
        matrix.setValue(CIVector(x: 1, y: 1, z: 1, w: 0), forKey: "inputAVector")
        matrix.setValue(CIVector(x: 1, y: 0.82, z: 0.08, w: 0), forKey: "inputBiasVector")
        return matrix.outputImage?.cropped(to: source.extent)
    }

    private func updateHistogram(_ histogram: [CGFloat]) {
        guard !histogram.isEmpty else { return }
        let path = UIBezierPath()
        for (index, value) in histogram.enumerated() {
            let x = histogramLayer.bounds.width * CGFloat(index) / CGFloat(max(histogram.count - 1, 1))
            let y = histogramLayer.bounds.height * (1 - min(max(value, 0), 1))
            if index == 0 { path.move(to: CGPoint(x: x, y: y)) }
            else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        histogramLayer.path = path.cgPath
    }

    private struct ScopeMeasurements {
        let waveform: [CGFloat]
        let red: [CGFloat]
        let green: [CGFloat]
        let blue: [CGFloat]
        let chromaPoints: [CGPoint]
    }

    private func updateScopes(_ scopes: ScopeMeasurements) {
        waveformLayer.path = Self.scopePath(
            values: scopes.waveform,
            bounds: waveformLayer.bounds,
            horizontalRange: 0...1
        ).cgPath
        redParadeLayer.path = Self.scopePath(
            values: scopes.red,
            bounds: redParadeLayer.bounds,
            horizontalRange: 0...(1.0 / 3.0)
        ).cgPath
        greenParadeLayer.path = Self.scopePath(
            values: scopes.green,
            bounds: greenParadeLayer.bounds,
            horizontalRange: (1.0 / 3.0)...(2.0 / 3.0)
        ).cgPath
        blueParadeLayer.path = Self.scopePath(
            values: scopes.blue,
            bounds: blueParadeLayer.bounds,
            horizontalRange: (2.0 / 3.0)...1
        ).cgPath
        let vectorPath = UIBezierPath()
        for point in scopes.chromaPoints {
            let center = CGPoint(
                x: point.x * vectorscopeLayer.bounds.width,
                y: point.y * vectorscopeLayer.bounds.height
            )
            vectorPath.append(UIBezierPath(
                ovalIn: CGRect(x: center.x - 0.75, y: center.y - 0.75, width: 1.5, height: 1.5)
            ))
        }
        vectorscopeLayer.path = vectorPath.cgPath
    }

    private static func scopePath(
        values: [CGFloat],
        bounds: CGRect,
        horizontalRange: ClosedRange<CGFloat>
    ) -> UIBezierPath {
        let path = UIBezierPath()
        guard !values.isEmpty else { return path }
        for (index, value) in values.enumerated() {
            let fraction = CGFloat(index) / CGFloat(max(values.count - 1, 1))
            let normalizedX = horizontalRange.lowerBound
                + fraction * (horizontalRange.upperBound - horizontalRange.lowerBound)
            let point = CGPoint(
                x: normalizedX * bounds.width,
                y: (1 - min(max(value, 0), 1)) * bounds.height
            )
            if index == 0 { path.move(to: point) }
            else { path.addLine(to: point) }
        }
        return path
    }

    private static func scopeMeasurements(_ pixelBuffer: CVPixelBuffer) -> ScopeMeasurements {
        let bins = 48
        var luma = [Double](repeating: 0, count: bins)
        var red = [Double](repeating: 0, count: bins)
        var green = [Double](repeating: 0, count: bins)
        var blue = [Double](repeating: 0, count: bins)
        var counts = [Int](repeating: 0, count: bins)
        var chromaPoints: [CGPoint] = []
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let isBiPlanar = CVPixelBufferIsPlanar(pixelBuffer)
            && CVPixelBufferGetPlaneCount(pixelBuffer) >= 2
        let width = isBiPlanar
            ? CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
            : CVPixelBufferGetWidth(pixelBuffer)
        let height = isBiPlanar
            ? CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
            : CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0 else {
            return ScopeMeasurements(waveform: [], red: [], green: [], blue: [], chromaPoints: [])
        }
        let stepX = max(1, width / 96)
        let stepY = max(1, height / 72)
        var sampleIndex = 0

        if isBiPlanar,
           let yBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0),
           let cbcrBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1) {
            let yBytes = yBase.assumingMemoryBound(to: UInt8.self)
            let cbcrBytes = cbcrBase.assumingMemoryBound(to: UInt8.self)
            let yRowBytes = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
            let cbcrRowBytes = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1)
            for y in stride(from: 0, to: height, by: stepY) {
                let yRow = yBytes.advanced(by: y * yRowBytes)
                let cbcrRow = cbcrBytes.advanced(by: min(y / 2, max(height / 2 - 1, 0)) * cbcrRowBytes)
                for x in stride(from: 0, to: width, by: stepX) {
                    let luminance = Double(yRow[x]) / 255
                    let chromaOffset = min((x / 2) * 2, max(cbcrRowBytes - 2, 0))
                    let cbValue = Double(cbcrRow[chromaOffset]) / 255
                    let crValue = Double(cbcrRow[chromaOffset + 1]) / 255
                    let cb = cbValue - 0.5
                    let cr = crValue - 0.5
                    let r = min(max(luminance + 1.5748 * cr, 0), 1)
                    let g = min(max(luminance - 0.1873 * cb - 0.4681 * cr, 0), 1)
                    let b = min(max(luminance + 1.8556 * cb, 0), 1)
                    accumulateScopeSample(
                        x: x,
                        width: width,
                        luminance: luminance,
                        redValue: r,
                        greenValue: g,
                        blueValue: b,
                        cb: cbValue,
                        cr: crValue,
                        sampleIndex: sampleIndex,
                        luma: &luma,
                        red: &red,
                        green: &green,
                        blue: &blue,
                        counts: &counts,
                        chromaPoints: &chromaPoints
                    )
                    sampleIndex += 1
                }
            }
        } else if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
            let bytes = base.assumingMemoryBound(to: UInt8.self)
            let rowBytes = CVPixelBufferGetBytesPerRow(pixelBuffer)
            for y in stride(from: 0, to: height, by: stepY) {
                let row = bytes.advanced(by: y * rowBytes)
                for x in stride(from: 0, to: width, by: stepX) {
                    let pixel = row.advanced(by: x * 4)
                    let b = Double(pixel[0]) / 255
                    let g = Double(pixel[1]) / 255
                    let r = Double(pixel[2]) / 255
                    let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    let cb = min(max(0.5 - 0.1146 * r - 0.3854 * g + 0.5 * b, 0), 1)
                    let cr = min(max(0.5 + 0.5 * r - 0.4542 * g - 0.0458 * b, 0), 1)
                    accumulateScopeSample(
                        x: x,
                        width: width,
                        luminance: luminance,
                        redValue: r,
                        greenValue: g,
                        blueValue: b,
                        cb: cb,
                        cr: cr,
                        sampleIndex: sampleIndex,
                        luma: &luma,
                        red: &red,
                        green: &green,
                        blue: &blue,
                        counts: &counts,
                        chromaPoints: &chromaPoints
                    )
                    sampleIndex += 1
                }
            }
        }

        func normalized(_ values: [Double]) -> [CGFloat] {
            values.enumerated().map { index, value in
                CGFloat(value / Double(max(counts[index], 1)))
            }
        }
        return ScopeMeasurements(
            waveform: normalized(luma),
            red: normalized(red),
            green: normalized(green),
            blue: normalized(blue),
            chromaPoints: chromaPoints
        )
    }

    private static func accumulateScopeSample(
        x: Int,
        width: Int,
        luminance: Double,
        redValue: Double,
        greenValue: Double,
        blueValue: Double,
        cb: Double,
        cr: Double,
        sampleIndex: Int,
        luma: inout [Double],
        red: inout [Double],
        green: inout [Double],
        blue: inout [Double],
        counts: inout [Int],
        chromaPoints: inout [CGPoint]
    ) {
        let bin = min(x * luma.count / max(width, 1), luma.count - 1)
        luma[bin] += luminance
        red[bin] += redValue
        green[bin] += greenValue
        blue[bin] += blueValue
        counts[bin] += 1
        if chromaPoints.count < 128, sampleIndex.isMultiple(of: 11) {
            chromaPoints.append(CGPoint(x: cb, y: 1 - cr))
        }
    }

    private static func luminanceHistogram(_ pixelBuffer: CVPixelBuffer) -> [CGFloat] {
        let bins = 64
        var histogram = [Int](repeating: 0, count: bins)
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let plane = CVPixelBufferIsPlanar(pixelBuffer) ? 0 : -1
        let width = plane == 0 ? CVPixelBufferGetWidthOfPlane(pixelBuffer, 0) : CVPixelBufferGetWidth(pixelBuffer)
        let height = plane == 0 ? CVPixelBufferGetHeightOfPlane(pixelBuffer, 0) : CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = plane == 0
            ? CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
            : CVPixelBufferGetBytesPerRow(pixelBuffer)
        let baseAddress = plane == 0
            ? CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0)
            : CVPixelBufferGetBaseAddress(pixelBuffer)
        guard let baseAddress, width > 0, height > 0 else { return [] }
        let stepX = max(1, width / 96)
        let stepY = max(1, height / 96)
        let bytes = baseAddress.assumingMemoryBound(to: UInt8.self)
        for y in stride(from: 0, to: height, by: stepY) {
            let row = bytes.advanced(by: y * bytesPerRow)
            for x in stride(from: 0, to: width, by: stepX) {
                let luminance: UInt8
                if plane == 0 {
                    luminance = row[x]
                } else {
                    let pixel = row.advanced(by: x * 4)
                    luminance = UInt8((Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2])) / 3)
                }
                histogram[min(Int(luminance) * bins / 256, bins - 1)] += 1
            }
        }
        let maximum = max(histogram.max() ?? 1, 1)
        return histogram.map { CGFloat($0) / CGFloat(maximum) }
    }
}

/// Two preview-only crops driven by one capture session. The saved derivatives
/// are produced from the same master frames after recording, so these panes do
/// not add a second sensor or encoder to the live graph.
struct DualAspectCropCenter: Equatable, Codable, Sendable {
    var x: CGFloat
    var y: CGFloat

    static let center = Self(x: 0.5, y: 0.5)

    var point: CGPoint { CGPoint(x: x, y: y) }

    func clamped() -> Self {
        Self(x: min(max(x, 0), 1), y: min(max(y, 0), 1))
    }
}

extension DualAspectSourcePolicy {
    private var localizationKey: String {
        switch self {
        case .sharedSensorCrop: "camera.dualAspect.source.sharedSensorCrop"
        case .independentSensors: "camera.dualAspect.source.independentSensors"
        }
    }

    private var fallbackLabel: String {
        switch self {
        case .sharedSensorCrop: "Shared sensor crop"
        case .independentSensors: "Independent sensors"
        }
    }

    var displayLabel: String {
        let localized = cameraUIString(localizationKey)
        return localized == localizationKey ? fallbackLabel : localized
    }
}

struct DualAspectLensConfiguration: Equatable, Codable, Sendable {
    var verticalLensID: String?
    var horizontalLensID: String?
    var sourcePolicy: DualAspectSourcePolicy

    init(
        verticalLensID: String? = nil,
        horizontalLensID: String? = nil,
        sourcePolicy: DualAspectSourcePolicy? = nil
    ) {
        self.verticalLensID = verticalLensID
        self.horizontalLensID = horizontalLensID
        self.sourcePolicy = sourcePolicy ?? Self.inferredSourcePolicy(
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID
        )
    }

    private enum CodingKeys: String, CodingKey {
        case verticalLensID
        case horizontalLensID
        case sourcePolicy
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let verticalLensID = try container.decodeIfPresent(String.self, forKey: .verticalLensID)
        let horizontalLensID = try container.decodeIfPresent(String.self, forKey: .horizontalLensID)
        self.init(
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            sourcePolicy: try container.decodeIfPresent(
                DualAspectSourcePolicy.self,
                forKey: .sourcePolicy
            )
        )
    }

    private static func inferredSourcePolicy(
        verticalLensID: String?,
        horizontalLensID: String?
    ) -> DualAspectSourcePolicy {
        guard let verticalLensID,
              let horizontalLensID,
              verticalLensID != horizontalLensID else {
            return .sharedSensorCrop
        }
        return .independentSensors
    }

    /// A single physical lens is valid for both panes. In that case the
    /// capture service fans out one full-resolution master frame. The portrait
    /// crop spans the preview height and the landscape crop sits above controls.
    var hasLensSelection: Bool {
        verticalLensID != nil && horizontalLensID != nil
    }

    var usesIndependentLenses: Bool {
        sourcePolicy == .independentSensors
    }
}

enum DualAspectPreviewPane: String, Codable, Sendable {
    case vertical
    case horizontal
}

struct DualAspectLensSupportReport: Equatable, Sendable {
    let isSupported: Bool
    let verticalLensID: String?
    let horizontalLensID: String?
    let hardwareCost: Float?
    let systemPressureCost: Float?
    let reason: String?
    let sourcePolicy: DualAspectSourcePolicy
    let appliedConfiguration: DualAspectCaptureReadback?

    init(
        isSupported: Bool,
        verticalLensID: String?,
        horizontalLensID: String?,
        hardwareCost: Float?,
        systemPressureCost: Float?,
        reason: String?,
        sourcePolicy: DualAspectSourcePolicy? = nil,
        appliedConfiguration: DualAspectCaptureReadback? = nil
    ) {
        self.isSupported = isSupported
        self.verticalLensID = verticalLensID
        self.horizontalLensID = horizontalLensID
        self.hardwareCost = hardwareCost
        self.systemPressureCost = systemPressureCost
        self.reason = reason
        self.sourcePolicy = sourcePolicy ?? (
            verticalLensID != nil
                && horizontalLensID != nil
                && verticalLensID != horizontalLensID
                ? .independentSensors
                : .sharedSensorCrop
        )
        self.appliedConfiguration = appliedConfiguration
    }

    static func unavailable(
        _ reason: String,
        sourcePolicy: DualAspectSourcePolicy = .sharedSensorCrop
    ) -> Self {
        Self(
            isSupported: false,
            verticalLensID: nil,
            horizontalLensID: nil,
            hardwareCost: nil,
            systemPressureCost: nil,
            reason: reason,
            sourcePolicy: sourcePolicy,
            appliedConfiguration: nil
        )
    }
}

struct DualAspectCaptureReadback: Codable, Equatable, Sendable {
    let sourcePolicy: DualAspectSourcePolicy
    let verticalLensID: String?
    let horizontalLensID: String?
    let requestedVerticalResolution: CaptureVideoResolution
    let requestedHorizontalResolution: CaptureVideoResolution
    let appliedVerticalResolution: CaptureVideoResolution?
    let appliedHorizontalResolution: CaptureVideoResolution?
    let requestedVerticalFrameRate: Double
    let requestedHorizontalFrameRate: Double
    let appliedVerticalFrameRate: Double?
    let appliedHorizontalFrameRate: Double?
    let verticalFormatID: String?
    let horizontalFormatID: String?
    let verticalMirror: Bool
    let horizontalMirror: Bool
    let verticalOrientation: CameraPhysicalOrientation
    let horizontalOrientation: CameraPhysicalOrientation
    let commonEpoch: UInt64?
    let fallbackReasons: [String]

    var didFallback: Bool { !fallbackReasons.isEmpty }

    var readbackValue: String {
        let verticalResolution = appliedVerticalResolution.map { "\($0.width)x\($0.height)" } ?? "none"
        let horizontalResolution = appliedHorizontalResolution.map { "\($0.width)x\($0.height)" } ?? "none"
        let verticalFPS = appliedVerticalFrameRate.map { String(Int($0.rounded())) } ?? "none"
        let horizontalFPS = appliedHorizontalFrameRate.map { String(Int($0.rounded())) } ?? "none"
        let epoch = commonEpoch.map(String.init) ?? "none"
        return "policy=\(sourcePolicy.rawValue);vertical=\(verticalResolution)@\(verticalFPS);horizontal=\(horizontalResolution)@\(horizontalFPS);epoch=\(epoch);fallback=\(didFallback)"
    }

    func applyingPresentation(
        verticalMirror: Bool,
        horizontalMirror: Bool,
        verticalOrientation: CameraPhysicalOrientation,
        horizontalOrientation: CameraPhysicalOrientation,
        commonEpoch: UInt64?
    ) -> Self {
        Self(
            sourcePolicy: sourcePolicy,
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            requestedVerticalResolution: requestedVerticalResolution,
            requestedHorizontalResolution: requestedHorizontalResolution,
            appliedVerticalResolution: appliedVerticalResolution,
            appliedHorizontalResolution: appliedHorizontalResolution,
            requestedVerticalFrameRate: requestedVerticalFrameRate,
            requestedHorizontalFrameRate: requestedHorizontalFrameRate,
            appliedVerticalFrameRate: appliedVerticalFrameRate,
            appliedHorizontalFrameRate: appliedHorizontalFrameRate,
            verticalFormatID: verticalFormatID,
            horizontalFormatID: horizontalFormatID,
            verticalMirror: verticalMirror,
            horizontalMirror: horizontalMirror,
            verticalOrientation: verticalOrientation,
            horizontalOrientation: horizontalOrientation,
            commonEpoch: commonEpoch,
            fallbackReasons: fallbackReasons
        )
    }

    func applyingCommonEpoch(_ commonEpoch: UInt64?) -> Self {
        Self(
            sourcePolicy: sourcePolicy,
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            requestedVerticalResolution: requestedVerticalResolution,
            requestedHorizontalResolution: requestedHorizontalResolution,
            appliedVerticalResolution: appliedVerticalResolution,
            appliedHorizontalResolution: appliedHorizontalResolution,
            requestedVerticalFrameRate: requestedVerticalFrameRate,
            requestedHorizontalFrameRate: requestedHorizontalFrameRate,
            appliedVerticalFrameRate: appliedVerticalFrameRate,
            appliedHorizontalFrameRate: appliedHorizontalFrameRate,
            verticalFormatID: verticalFormatID,
            horizontalFormatID: horizontalFormatID,
            verticalMirror: verticalMirror,
            horizontalMirror: horizontalMirror,
            verticalOrientation: verticalOrientation,
            horizontalOrientation: horizontalOrientation,
            commonEpoch: commonEpoch,
            fallbackReasons: fallbackReasons
        )
    }
}

struct DualAspectManifestResult: Codable, Equatable, Sendable {
    let role: String
    let url: URL
}

struct DualAspectCommonEpochManifest: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let commonEpoch: UInt64
    let commonStartSeconds: Double?
    let verticalFirstSampleSeconds: Double?
    let horizontalFirstSampleSeconds: Double?
    let verticalFrameCount: Int?
    let horizontalFrameCount: Int?
    let audioFirstSampleSeconds: Double?
    let audioSampleCount: Int?
    let sourcePolicy: DualAspectSourcePolicy
    let verticalLensID: String?
    let horizontalLensID: String?
    let appliedConfiguration: DualAspectCaptureReadback?
    let results: [DualAspectManifestResult]

    init(
        commonEpoch: UInt64,
        sourcePolicy: DualAspectSourcePolicy,
        verticalLensID: String?,
        horizontalLensID: String?,
        verticalURL: URL,
        horizontalURL: URL,
        commonStartSeconds: Double? = nil,
        verticalFirstSampleSeconds: Double? = nil,
        horizontalFirstSampleSeconds: Double? = nil,
        verticalFrameCount: Int? = nil,
        horizontalFrameCount: Int? = nil,
        audioFirstSampleSeconds: Double? = nil,
        audioSampleCount: Int? = nil,
        appliedConfiguration: DualAspectCaptureReadback? = nil
    ) {
        schemaVersion = 1
        self.commonEpoch = commonEpoch
        self.commonStartSeconds = commonStartSeconds
        self.verticalFirstSampleSeconds = verticalFirstSampleSeconds
        self.horizontalFirstSampleSeconds = horizontalFirstSampleSeconds
        self.verticalFrameCount = verticalFrameCount
        self.horizontalFrameCount = horizontalFrameCount
        self.audioFirstSampleSeconds = audioFirstSampleSeconds
        self.audioSampleCount = audioSampleCount
        self.sourcePolicy = sourcePolicy
        self.verticalLensID = verticalLensID
        self.horizontalLensID = horizontalLensID
        self.appliedConfiguration = appliedConfiguration
        results = [
            DualAspectManifestResult(role: "vertical", url: verticalURL),
            DualAspectManifestResult(role: "horizontal", url: horizontalURL)
        ]
    }
}

enum DualAspectSourceFraming: String, Codable, CaseIterable, Sendable {
    case fullView
    case landscapeSource

    var title: String { self == .fullView ? "Full View" : "Landscape Source" }
}

struct DualAspectPreviewConfiguration: Equatable, Codable, Sendable {
    var sourceFraming: DualAspectSourceFraming = .fullView
    var verticalPaneFirst = true
    var verticalCenter: DualAspectCropCenter = .center
    var horizontalCenter: DualAspectCropCenter = .center
    var lensConfiguration = DualAspectLensConfiguration()
    var verticalResolution: CaptureVideoResolution = .hd1080
    var horizontalResolution: CaptureVideoResolution = .hd1080
    var verticalFrameRate: Double = 30
    var horizontalFrameRate: Double = 30
    var verticalMirror = false
    var horizontalMirror = false
    var verticalOrientation = CameraPhysicalOrientation.portrait
    var horizontalOrientation = CameraPhysicalOrientation.landscapeRight

    var appliedHorizontalCenter: DualAspectCropCenter {
        horizontalCenter.clamped()
    }

    private enum CodingKeys: String, CodingKey {
        case sourceFraming
        case verticalPaneFirst
        case verticalCenter
        case horizontalCenter
        case lensConfiguration
        case verticalResolution
        case horizontalResolution
        case verticalFrameRate
        case horizontalFrameRate
        case verticalMirror
        case horizontalMirror
        case verticalOrientation
        case horizontalOrientation
    }

    init(
        sourceFraming: DualAspectSourceFraming = .fullView,
        verticalPaneFirst: Bool = true,
        verticalCenter: DualAspectCropCenter = .center,
        horizontalCenter: DualAspectCropCenter = .center,
        lensConfiguration: DualAspectLensConfiguration = .init(),
        verticalResolution: CaptureVideoResolution = .hd1080,
        horizontalResolution: CaptureVideoResolution = .hd1080,
        verticalFrameRate: Double = 30,
        horizontalFrameRate: Double = 30,
        verticalMirror: Bool = false,
        horizontalMirror: Bool = false,
        verticalOrientation: CameraPhysicalOrientation = .portrait,
        horizontalOrientation: CameraPhysicalOrientation = .landscapeRight
    ) {
        self.sourceFraming = sourceFraming
        self.verticalPaneFirst = verticalPaneFirst
        self.verticalCenter = verticalCenter
        self.horizontalCenter = horizontalCenter
        self.lensConfiguration = lensConfiguration
        self.verticalResolution = verticalResolution
        self.horizontalResolution = horizontalResolution
        self.verticalFrameRate = verticalFrameRate
        self.horizontalFrameRate = horizontalFrameRate
        self.verticalMirror = verticalMirror
        self.horizontalMirror = horizontalMirror
        self.verticalOrientation = verticalOrientation
        self.horizontalOrientation = horizontalOrientation
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sourceFraming = try container.decodeIfPresent(DualAspectSourceFraming.self, forKey: .sourceFraming) ?? .fullView
        verticalPaneFirst = try container.decodeIfPresent(Bool.self, forKey: .verticalPaneFirst) ?? true
        verticalCenter = try container.decodeIfPresent(DualAspectCropCenter.self, forKey: .verticalCenter) ?? .center
        horizontalCenter = try container.decodeIfPresent(DualAspectCropCenter.self, forKey: .horizontalCenter) ?? .center
        lensConfiguration = try container.decodeIfPresent(DualAspectLensConfiguration.self, forKey: .lensConfiguration) ?? .init()
        verticalResolution = try container.decodeIfPresent(
            CaptureVideoResolution.self,
            forKey: .verticalResolution
        ) ?? .hd1080
        horizontalResolution = try container.decodeIfPresent(
            CaptureVideoResolution.self,
            forKey: .horizontalResolution
        ) ?? .hd1080
        verticalFrameRate = try container.decodeIfPresent(Double.self, forKey: .verticalFrameRate) ?? 30
        horizontalFrameRate = try container.decodeIfPresent(Double.self, forKey: .horizontalFrameRate) ?? 30
        verticalMirror = try container.decodeIfPresent(Bool.self, forKey: .verticalMirror) ?? false
        horizontalMirror = try container.decodeIfPresent(Bool.self, forKey: .horizontalMirror) ?? false
        verticalOrientation = try container.decodeIfPresent(
            CameraPhysicalOrientation.self,
            forKey: .verticalOrientation
        ) ?? .portrait
        horizontalOrientation = try container.decodeIfPresent(
            CameraPhysicalOrientation.self,
            forKey: .horizontalOrientation
        ) ?? .landscapeRight
    }

    func resolution(for pane: DualAspectPreviewPane) -> CaptureVideoResolution {
        pane == .vertical ? verticalResolution : horizontalResolution
    }

    func frameRate(for pane: DualAspectPreviewPane) -> Double {
        pane == .vertical ? verticalFrameRate : horizontalFrameRate
    }

    func mirror(for pane: DualAspectPreviewPane) -> Bool {
        pane == .vertical ? verticalMirror : horizontalMirror
    }

    func orientation(for pane: DualAspectPreviewPane) -> CameraPhysicalOrientation {
        pane == .vertical ? verticalOrientation : horizontalOrientation
    }
}

struct DualAspectPreviewLayout: Equatable {
    enum ContentVerticalAlignment {
        case top
        case center
        case bottom
    }

    let verticalFrame: CGRect
    let horizontalFrame: CGRect
    var sourceFrame: CGRect? = nil

    static func resolve(
        in bounds: CGRect,
        sharedSensor: Bool,
        verticalPaneFirst: Bool = true,
        sourceSize: CGSize? = nil,
        verticalCenter: CGPoint = CGPoint(x: 0.5, y: 0.5),
        horizontalCenter: CGPoint = CGPoint(x: 0.5, y: 0.5)
    ) -> Self {
        let spacing: CGFloat = 2
        guard bounds.width > spacing * 2, bounds.height > spacing * 2 else {
            return Self(verticalFrame: bounds, horizontalFrame: bounds)
        }
        guard sharedSensor else {
            // Reserve only the height the landscape image can use. Give the
            // remaining space to the portrait image without changing its crop.
            let horizontalHeight = min(bounds.width * 9 / 16 + 4, (bounds.height - spacing) / 2)
            let verticalHeight = bounds.height - spacing - horizontalHeight
            return Self(
                verticalFrame: CGRect(
                    x: bounds.minX,
                    y: verticalPaneFirst ? bounds.minY : bounds.minY + horizontalHeight + spacing,
                    width: bounds.width,
                    height: verticalHeight
                ),
                horizontalFrame: CGRect(
                    x: bounds.minX,
                    y: verticalPaneFirst ? bounds.minY + verticalHeight + spacing : bounds.minY,
                    width: bounds.width,
                    height: horizontalHeight
                )
            )
        }

        let available = bounds.insetBy(dx: spacing, dy: spacing)
        if let sourceSize, sourceSize.width > 0, sourceSize.height > 0 {
            let scale = min(available.width / sourceSize.width, available.height / sourceSize.height)
            let size = CGSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
            let source = CGRect(x: available.midX - size.width / 2,
                                y: available.midY - size.height / 2,
                                width: size.width, height: size.height)
            func guide(ratio: CGFloat, center: CGPoint) -> CGRect {
                let crop = aspectFitSize(ratio: ratio, in: source.size)
                return CGRect(
                    x: source.minX + (source.width - crop.width) * min(max(center.x, 0), 1),
                    y: source.minY + (source.height - crop.height) * (1 - min(max(center.y, 0), 1)),
                    width: crop.width, height: crop.height
                )
            }
            return Self(verticalFrame: guide(ratio: 9.0 / 16.0, center: verticalCenter),
                        horizontalFrame: guide(ratio: 16.0 / 9.0,
                                               center: horizontalCenter),
                        sourceFrame: source)
        }
        let verticalSize = aspectFitSize(ratio: 9.0 / 16.0, in: available.size)
        let horizontalSize = aspectFitSize(ratio: 16.0 / 9.0, in: available.size)
        return Self(
            verticalFrame: CGRect(
                x: available.midX - verticalSize.width / 2,
                y: available.minY,
                width: verticalSize.width,
                height: verticalSize.height
            ),
            horizontalFrame: CGRect(
                x: available.midX - horizontalSize.width / 2,
                y: available.maxY - horizontalSize.height,
                width: horizontalSize.width,
                height: horizontalSize.height
            )
        )
    }

    private static func aspectFitSize(ratio: CGFloat, in bounds: CGSize) -> CGSize {
        var size = CGSize(width: bounds.width, height: bounds.width / ratio)
        if size.height > bounds.height {
            size = CGSize(width: bounds.height * ratio, height: bounds.height)
        }
        return size
    }

    static func contentFrame(
        in bounds: CGRect,
        aspectRatio: CGFloat,
        verticalAlignment: ContentVerticalAlignment
    ) -> CGRect {
        let available = bounds.insetBy(dx: 2, dy: 2)
        let size = aspectFitSize(ratio: aspectRatio, in: available.size)
        let y: CGFloat = switch verticalAlignment {
        case .top: available.minY
        case .center: available.midY - size.height / 2
        case .bottom: available.maxY - size.height
        }
        return CGRect(
            x: available.midX - size.width / 2,
            y: y,
            width: size.width,
            height: size.height
        ).integral
    }
}

struct DualAspectPreview: UIViewRepresentable {
    @EnvironmentObject private var customization: CameraPreviewCustomization
    let sensorDriver: CameraSensorDriver
    let secondarySensorDriver: CameraSensorDriver?
    let gridLayers: [CameraGridLayer]
    let overlayDocument: OverlayVectorDocument?
    let overlayPhoto: CGImage?
    let lutItem: CameraLUTItem?
    let lutIntensity: Double
    let rotationAngle: CGFloat
    let recordingRotationDegrees: CGFloat?
    let configuration: DualAspectPreviewConfiguration
    let isInteractionEnabled: Bool
    let onConfigurationChanged: (DualAspectPreviewConfiguration) -> Void
    let onLayoutChanged: ((DualAspectPreviewLayout) -> Void)?
    let onFocusRequested: ((DualAspectPreviewPane, CGPoint) -> Void)?

    init(
        sensorDriver: CameraSensorDriver,
        secondarySensorDriver: CameraSensorDriver? = nil,
        gridPreset: CameraGridPreset = .off,
        gridLayers: [CameraGridLayer]? = nil,
        overlayDocument: OverlayVectorDocument? = nil,
        overlayPhoto: CGImage? = nil,
        lutItem: CameraLUTItem? = nil,
        lutIntensity: Double = 1,
        rotationAngle: CGFloat = 90,
        recordingRotationDegrees: CGFloat? = nil,
        configuration: DualAspectPreviewConfiguration,
        isInteractionEnabled: Bool = true,
        onConfigurationChanged: @escaping (DualAspectPreviewConfiguration) -> Void,
        onLayoutChanged: ((DualAspectPreviewLayout) -> Void)? = nil,
        onFocusRequested: ((DualAspectPreviewPane, CGPoint) -> Void)? = nil
    ) {
        self.sensorDriver = sensorDriver
        self.secondarySensorDriver = secondarySensorDriver
        self.gridLayers = gridLayers ?? (gridPreset.isVisible
            ? [CameraGridLayer(id: "legacy-grid", preset: gridPreset)]
            : [])
        self.overlayDocument = overlayDocument
        self.overlayPhoto = overlayPhoto
        self.lutItem = lutItem
        self.lutIntensity = lutIntensity
        self.rotationAngle = rotationAngle
        self.recordingRotationDegrees = recordingRotationDegrees
        self.configuration = configuration
        self.isInteractionEnabled = isInteractionEnabled
        self.onConfigurationChanged = onConfigurationChanged
        self.onLayoutChanged = onLayoutChanged
        self.onFocusRequested = onFocusRequested
    }

    init(
        sensorDriver: CameraSensorDriver,
        secondarySensorDriver: CameraSensorDriver? = nil,
        gridEnabled: Bool,
        rotationAngle: CGFloat = 90,
        recordingRotationDegrees: CGFloat? = nil,
        configuration: DualAspectPreviewConfiguration,
        onConfigurationChanged: @escaping (DualAspectPreviewConfiguration) -> Void
    ) {
        self.init(
            sensorDriver: sensorDriver,
            secondarySensorDriver: secondarySensorDriver,
            gridPreset: gridEnabled ? .thirds : .off,
            gridLayers: nil,
            overlayDocument: nil,
            overlayPhoto: nil,
            rotationAngle: rotationAngle,
            recordingRotationDegrees: recordingRotationDegrees,
            configuration: configuration,
            onConfigurationChanged: onConfigurationChanged
        )
    }

    func makeUIView(context: Context) -> DualAspectPreviewView {
        let view = DualAspectPreviewView(frame: .zero)
        view.customization = customization
        view.onConfigurationChanged = onConfigurationChanged
        view.onLayoutChanged = onLayoutChanged
        view.onFocusRequested = onFocusRequested
        view.configure(
            sensorDriver: sensorDriver,
            secondarySensorDriver: secondarySensorDriver,
            gridLayers: gridLayers,
            overlayDocument: overlayDocument,
            overlayPhoto: overlayPhoto,
            lutItem: lutItem,
            lutIntensity: lutIntensity,
            rotationAngle: rotationAngle,
            recordingRotationDegrees: recordingRotationDegrees,
            configuration: configuration,
            isInteractionEnabled: isInteractionEnabled
        )
        return view
    }

    func updateUIView(_ uiView: DualAspectPreviewView, context: Context) {
        uiView.customization = customization
        uiView.setNeedsLayout()
        uiView.onConfigurationChanged = onConfigurationChanged
        uiView.onLayoutChanged = onLayoutChanged
        uiView.onFocusRequested = onFocusRequested
        uiView.configure(
            sensorDriver: sensorDriver,
            secondarySensorDriver: secondarySensorDriver,
            gridLayers: gridLayers,
            overlayDocument: overlayDocument,
            overlayPhoto: overlayPhoto,
            lutItem: lutItem,
            lutIntensity: lutIntensity,
            rotationAngle: rotationAngle,
            recordingRotationDegrees: recordingRotationDegrees,
            configuration: configuration,
            isInteractionEnabled: isInteractionEnabled
        )
    }

    static func dismantleUIView(_ uiView: DualAspectPreviewView, coordinator: ()) {
        uiView.disconnect()
    }
}

final class DualAspectPreviewView: UIView {
    var customization: CameraPreviewCustomization?

    private let renderer: DualAspectMetalRenderer
    private let driverLock = NSLock()
    private var displaySupportsEDR = false
    private let verticalPane: AspectPreviewPane
    private let horizontalPane: AspectPreviewPane
    private let sharedDimmingView = CropDimmingView()
    private let verticalFrameGuide = CropFrameGuideView()
    private let horizontalFrameGuide = CropFrameGuideView()
    private weak var verticalSensorDriver: CameraSensorDriver?
    private weak var horizontalSensorDriver: CameraSensorDriver?
    private var verticalFrameHandlerID: UUID?
    private var horizontalFrameHandlerID: UUID?
    private var frameDriverGeneration: UInt64 = 0
    private var reportedFirstFrame = false
    private var rotationAngle: CGFloat = 90
    private var sourceFramesNeedOrientation = false
    private var usesSharedSensor = true
    private var sharedSourceSize: CGSize?
    private var recordingRotationDegrees: CGFloat?
    private var isInteractionEnabled = true
    private var configuration = DualAspectPreviewConfiguration()
    var onConfigurationChanged: ((DualAspectPreviewConfiguration) -> Void)?
    var onLayoutChanged: ((DualAspectPreviewLayout) -> Void)?
    var onFocusRequested: ((DualAspectPreviewPane, CGPoint) -> Void)?

    override init(frame: CGRect) {
        let renderer = DualAspectMetalRenderer()
        self.renderer = renderer
        verticalPane = AspectPreviewPane(title: "9:16", ratio: 9.0 / 16.0, renderer: renderer)
        horizontalPane = AspectPreviewPane(title: "16:9", ratio: 16.0 / 9.0, renderer: renderer)
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
        verticalPane.accessibilityIdentifier = "shotguide.dualAspect.preview.vertical"
        horizontalPane.accessibilityIdentifier = "shotguide.dualAspect.preview.horizontal"
        addSubview(verticalPane)
        addSubview(sharedDimmingView)
        addSubview(horizontalPane)
        addSubview(verticalFrameGuide)
        addSubview(horizontalFrameGuide)
        verticalPane.onSourceSizeChanged = { [weak self] size in
            guard let self, usesSharedSensor, sharedSourceSize != size else { return }
            sharedSourceSize = size
            setNeedsLayout()
        }
        configureCropCallbacks()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        sensorDriver: CameraSensorDriver,
        secondarySensorDriver: CameraSensorDriver?,
        gridLayers: [CameraGridLayer],
        overlayDocument: OverlayVectorDocument?,
        overlayPhoto: CGImage?,
        lutItem: CameraLUTItem?,
        lutIntensity: Double,
        rotationAngle: CGFloat,
        recordingRotationDegrees: CGFloat?,
        configuration: DualAspectPreviewConfiguration,
        isInteractionEnabled: Bool
    ) {
        let horizontalDriver = secondarySensorDriver ?? sensorDriver
        let newUsesSharedSensor = configuration.lensConfiguration.sourcePolicy == .sharedSensorCrop
        let newSourceFramesNeedOrientation = secondarySensorDriver != nil
        driverLock.lock()
        let driverChanged = verticalSensorDriver !== sensorDriver
            || horizontalSensorDriver !== horizontalDriver
            || usesSharedSensor != newUsesSharedSensor
            || sourceFramesNeedOrientation != newSourceFramesNeedOrientation
        var generation: UInt64 = 0
        if driverChanged {
            frameDriverGeneration &+= 1
            generation = frameDriverGeneration
        }
        driverLock.unlock()
        if driverChanged {
            removeLiveFrameHandlers()
            driverLock.lock()
            verticalSensorDriver = sensorDriver
            horizontalSensorDriver = horizontalDriver
            usesSharedSensor = newUsesSharedSensor
            sharedSourceSize = nil
            driverLock.unlock()
        }
        verticalPane.gridLayers = gridLayers
        horizontalPane.gridLayers = gridLayers
        verticalPane.overlayDocument = overlayDocument
        horizontalPane.overlayDocument = overlayDocument
        verticalPane.overlayPhoto = overlayPhoto
        horizontalPane.overlayPhoto = overlayPhoto
        verticalPane.configureLUT(item: lutItem, intensity: lutIntensity)
        horizontalPane.configureLUT(item: lutItem, intensity: lutIntensity)
        driverLock.lock()
        self.rotationAngle = rotationAngle
        self.recordingRotationDegrees = recordingRotationDegrees
        self.isInteractionEnabled = isInteractionEnabled
        sourceFramesNeedOrientation = newSourceFramesNeedOrientation
        self.configuration = configuration
        if driverChanged { reportedFirstFrame = false }
        driverLock.unlock()
        if driverChanged {
            let sourceDriver = sensorDriver
            let verticalHandlerID = sourceDriver.addLiveFrameHandler { [weak self, weak sourceDriver] pixelBuffer, timestamp in
                guard let sourceDriver else { return }
                self?.display(
                    pixelBuffer,
                    timestamp: timestamp,
                    from: sourceDriver,
                    generation: generation,
                    in: .vertical
                )
            }
            driverLock.lock()
            let verticalAccepted = frameDriverGeneration == generation && verticalSensorDriver === sourceDriver
            if verticalAccepted { verticalFrameHandlerID = verticalHandlerID }
            driverLock.unlock()
            if !verticalAccepted { sourceDriver.removeLiveFrameHandler(verticalHandlerID) }

            if let secondarySensorDriver {
                let secondarySourceDriver = secondarySensorDriver
                let horizontalHandlerID = secondarySourceDriver.addLiveFrameHandler { [weak self, weak secondarySourceDriver] pixelBuffer, timestamp in
                    guard let secondarySourceDriver else { return }
                    self?.display(
                        pixelBuffer,
                        timestamp: timestamp,
                        from: secondarySourceDriver,
                        generation: generation,
                        in: .horizontal
                    )
                }
                driverLock.lock()
                let horizontalAccepted = frameDriverGeneration == generation
                    && horizontalSensorDriver === secondarySourceDriver
                if horizontalAccepted { horizontalFrameHandlerID = horizontalHandlerID }
                driverLock.unlock()
                if !horizontalAccepted { secondarySourceDriver.removeLiveFrameHandler(horizontalHandlerID) }
            }
        }
        verticalPane.isInteractionEnabled = isInteractionEnabled && configuration.sourceFraming != .fullView
        horizontalPane.isInteractionEnabled = isInteractionEnabled && configuration.sourceFraming != .fullView
        verticalPane.isFocusInteractionEnabled = isInteractionEnabled
        horizontalPane.isFocusInteractionEnabled = isInteractionEnabled
        verticalPane.showsTitle = !usesSharedSensor
        horizontalPane.showsTitle = !usesSharedSensor
        verticalPane.fillsAvailableBounds = false
        horizontalPane.showsContent = true
        verticalPane.sourceFraming = usesSharedSensor ? configuration.sourceFraming : nil
        horizontalPane.sourceFraming = usesSharedSensor ? configuration.sourceFraming : nil
        verticalPane.cropCenter = configuration.verticalCenter
        horizontalPane.cropCenter = configuration.appliedHorizontalCenter
        setNeedsLayout()
    }

    private func configureCropCallbacks() {
        verticalPane.onCropCenterChanged = { [weak self] center in
            guard let self else { return }
            configuration.verticalCenter = center.clamped()
            setNeedsLayout()
            onConfigurationChanged?(configuration)
        }
        horizontalPane.onCropCenterChanged = { [weak self] center in
            guard let self else { return }
            configuration.horizontalCenter = center.clamped()
            setNeedsLayout()
            onConfigurationChanged?(configuration)
        }
        verticalPane.onFocusRequested = { [weak self] point in
            self?.handleFocusTap(point, in: .vertical)
        }
        horizontalPane.onFocusRequested = { [weak self] point in
            self?.handleFocusTap(point, in: .horizontal)
        }
    }

    private func handleFocusTap(_ point: CGPoint, in pane: PreviewPane) {
        guard isInteractionEnabled, customization?.editing != true else { return }
        let focusPoint: CGPoint?
        let publicPane: DualAspectPreviewPane
        switch pane {
        case .vertical:
            focusPoint = verticalPane.focusDevicePoint(from: point)
            publicPane = .vertical
        case .horizontal:
            focusPoint = horizontalPane.focusDevicePoint(from: point)
            publicPane = .horizontal
        }
        guard let focusPoint else { return }
        onFocusRequested?(publicPane, focusPoint)
    }

    func disconnect() {
        driverLock.lock()
        frameDriverGeneration &+= 1
        driverLock.unlock()
        removeLiveFrameHandlers()
        driverLock.lock()
        verticalSensorDriver = nil
        horizontalSensorDriver = nil
        driverLock.unlock()
        verticalPane.flush()
        horizontalPane.flush()
    }

    deinit {
        removeLiveFrameHandlers()
    }

    private func removeLiveFrameHandlers() {
        driverLock.lock()
        let verticalDriver = verticalSensorDriver
        let horizontalDriver = horizontalSensorDriver
        let verticalHandlerID = verticalFrameHandlerID
        let horizontalHandlerID = horizontalFrameHandlerID
        verticalFrameHandlerID = nil
        horizontalFrameHandlerID = nil
        driverLock.unlock()
        if let verticalHandlerID {
            verticalDriver?.removeLiveFrameHandler(verticalHandlerID)
        }
        if let horizontalHandlerID,
           horizontalHandlerID != verticalHandlerID {
            horizontalDriver?.removeLiveFrameHandler(horizontalHandlerID)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let supportsEDR = (window?.windowScene?.screen.potentialEDRHeadroom ?? 1) > 1
        driverLock.lock()
        displaySupportsEDR = supportsEDR
        driverLock.unlock()
        verticalPane.flush()
        horizontalPane.flush()
    }

    private enum PreviewPane: Equatable { case vertical, horizontal }

    private func display(
        _ pixelBuffer: CVPixelBuffer,
        timestamp: CMTime,
        from sourceDriver: CameraSensorDriver,
        generation: UInt64,
        in pane: PreviewPane
    ) {
        driverLock.lock()
        let driverMatchesPane: Bool
        switch pane {
        case .vertical:
            driverMatchesPane = verticalSensorDriver === sourceDriver
        case .horizontal:
            driverMatchesPane = horizontalSensorDriver === sourceDriver
        }
        let isCurrentDriver = frameDriverGeneration == generation && driverMatchesPane
        guard isCurrentDriver else {
            driverLock.unlock()
            return
        }
        let currentSourceFramesNeedOrientation = sourceFramesNeedOrientation
        let currentRotationAngle = rotationAngle
        let currentUsesSharedSensor = usesSharedSensor
        let currentRecordingRotationDegrees = recordingRotationDegrees
        let currentConfiguration = configuration
        let supportsEDR = displaySupportsEDR
        driverLock.unlock()

        let colorProfile = CameraVideoColorProfile.read(from: pixelBuffer)
        let colorPlan = CameraPreviewDisplayColorPlan.resolve(
            profile: colorProfile, usesVideoColorProfile: true,
            supportsExtendedDynamicRangeContent: supportsEDR
        )
        let image = CameraPreviewDisplayColorPlan.previewImage(
            from: pixelBuffer, profile: colorProfile, toneMapHDRInput: colorPlan.toneMapHDRInput
        )
        let sensorRotationAngle = currentSourceFramesNeedOrientation
            ? CGFloat(
                sourceDriver.orientationResolutionSnapshot?.previewRotationDegrees
                    ?? Double(currentRotationAngle)
            )
            : currentRotationAngle
        var displayedImage = currentSourceFramesNeedOrientation
            ? Self.orientedImage(image, rotationAngle: sensorRotationAngle)
            : image
        let configurationPane: DualAspectPreviewPane = pane == .vertical ? .vertical : .horizontal
        let defaultOrientation: CameraPhysicalOrientation = pane == .vertical
            ? .portrait
            : .landscapeRight
        let orientationOffset = DualAspectFrameRotation.offset(
            orientation: currentConfiguration.orientation(for: configurationPane),
            defaultOrientation: defaultOrientation
        )
        let recordingRotationDegrees = currentUsesSharedSensor
            ? currentRecordingRotationDegrees.map {
                CGFloat($0) + CGFloat(orientationOffset)
            }
            : nil
        if recordingRotationDegrees == nil, orientationOffset != 0 {
            displayedImage = Self.orientedImage(
                displayedImage,
                rotationAngle: CGFloat(orientationOffset)
            )
        }
        if currentConfiguration.mirror(for: configurationPane) {
            displayedImage = Self.mirroredImage(displayedImage)
        }
        let focusRotationDegrees = (currentSourceFramesNeedOrientation ? sensorRotationAngle : 0)
            + (recordingRotationDegrees == nil ? CGFloat(orientationOffset) : 0)
        let focusMirrored = currentConfiguration.mirror(for: configurationPane)
        driverLock.lock()
        let stillMatchesPane: Bool
        switch pane {
        case .vertical:
            stillMatchesPane = verticalSensorDriver === sourceDriver
        case .horizontal:
            stillMatchesPane = horizontalSensorDriver === sourceDriver
        }
        let stillCurrentDriver = frameDriverGeneration == generation
            && stillMatchesPane
            && displaySupportsEDR == supportsEDR
        guard stillCurrentDriver else {
            driverLock.unlock()
            return
        }
        switch pane {
        case .vertical:
            verticalPane.display(
                displayedImage,
                timestamp: timestamp,
                colorProfile: colorProfile,
                colorPlan: colorPlan,
                presentationRotationDegrees: recordingRotationDegrees,
                focusRotationDegrees: focusRotationDegrees,
                focusMirrored: focusMirrored
            )
        case .horizontal:
            horizontalPane.display(
                displayedImage,
                timestamp: timestamp,
                colorProfile: colorProfile,
                colorPlan: colorPlan,
                presentationRotationDegrees: recordingRotationDegrees,
                focusRotationDegrees: focusRotationDegrees,
                focusMirrored: focusMirrored
            )
        }
        guard !reportedFirstFrame else {
            driverLock.unlock()
            return
        }
        reportedFirstFrame = true
        driverLock.unlock()
        CameraDiagnostics.shared.record("dual_aspect_preview_first_frame", fields: [
            "pts_seconds": String(CMTimeGetSeconds(timestamp)),
            "width": String(CVPixelBufferGetWidth(pixelBuffer)),
            "height": String(CVPixelBufferGetHeight(pixelBuffer)),
            "renderer": "metal_latest_frame"
        ])
    }

    private static func orientedImage(_ image: CIImage, rotationAngle: CGFloat) -> CIImage {
        let degrees = rotationAngle.truncatingRemainder(dividingBy: 360)
        guard degrees != 0 else { return image }
        let rotated = image.transformed(by: CGAffineTransform(
            rotationAngle: degrees * .pi / 180
        ))
        return rotated.transformed(by: CGAffineTransform(
            translationX: -rotated.extent.minX,
            y: -rotated.extent.minY
        ))
    }

    private static func mirroredImage(_ image: CIImage) -> CIImage {
        let extent = image.extent
        let mirrored = image.transformed(by: CGAffineTransform(
            translationX: extent.minX + extent.maxX,
            y: 0
        ).scaledBy(x: -1, y: 1))
        return mirrored.transformed(by: CGAffineTransform(
            translationX: -mirrored.extent.minX,
            y: -mirrored.extent.minY
        ))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let customization, customization.enabled.contains("aspect") {
            let base = DualAspectPreviewLayout.resolve(in: bounds, sharedSensor: false,
                                                       verticalPaneFirst: configuration.verticalPaneFirst)
            verticalPane.frame = customization.frame("vertical", key: "aspect", fallback: base.verticalFrame,
                bounds: bounds, aspect: 9.0 / 16.0)
            horizontalPane.frame = customization.frame("horizontal", key: "aspect", fallback: base.horizontalFrame,
                bounds: bounds, aspect: 16.0 / 9.0)
            verticalPane.contentVerticalAlignment = .center
            horizontalPane.contentVerticalAlignment = .center
            sharedDimmingView.isHidden = true
            verticalFrameGuide.isHidden = true
            horizontalFrameGuide.isHidden = true
            verticalPane.setNeedsLayout(); horizontalPane.setNeedsLayout()
            verticalPane.layoutIfNeeded(); horizontalPane.layoutIfNeeded()
            if customization.zIndex("vertical", key: "aspect") > customization.zIndex("horizontal", key: "aspect") {
                bringSubviewToFront(verticalPane)
            } else { bringSubviewToFront(horizontalPane) }
            onLayoutChanged?(DualAspectPreviewLayout(verticalFrame: verticalPane.frame, horizontalFrame: horizontalPane.frame))
            return
        }
        let usesRecordingFixedAspect = usesSharedSensor
        let layout = DualAspectPreviewLayout.resolve(
            in: bounds, sharedSensor: usesSharedSensor && !usesRecordingFixedAspect,
            verticalPaneFirst: configuration.verticalPaneFirst, sourceSize: sharedSourceSize,
            verticalCenter: CGPoint(x: configuration.verticalCenter.x, y: configuration.verticalCenter.y),
            horizontalCenter: configuration.appliedHorizontalCenter.point
        )
        verticalPane.contentVerticalAlignment = usesSharedSensor && !usesRecordingFixedAspect
            ? .center
            : (configuration.verticalPaneFirst ? .bottom : .top)
        horizontalPane.contentVerticalAlignment = usesSharedSensor && !usesRecordingFixedAspect
            ? .center
            : (configuration.verticalPaneFirst ? .top : .bottom)
        verticalPane.frame = usesSharedSensor && !usesRecordingFixedAspect
            ? (layout.sourceFrame ?? bounds)
            : layout.verticalFrame
        horizontalPane.frame = layout.horizontalFrame
        verticalPane.cropGuideTravel = layout.sourceFrame.map {
            CGSize(width: max(0, $0.width - layout.verticalFrame.width),
                   height: max(0, $0.height - layout.verticalFrame.height))
        }
        horizontalPane.cropGuideTravel = layout.sourceFrame.map {
            CGSize(width: max(0, $0.width - layout.horizontalFrame.width),
                   height: max(0, $0.height - layout.horizontalFrame.height))
        }
        sharedDimmingView.frame = bounds
        sharedDimmingView.highlightedFrame = layout.horizontalFrame
        sharedDimmingView.isHidden = !usesSharedSensor || usesRecordingFixedAspect
        verticalFrameGuide.frame = layout.verticalFrame
        verticalFrameGuide.isHidden = !usesSharedSensor || usesRecordingFixedAspect
        horizontalFrameGuide.frame = layout.horizontalFrame
        horizontalFrameGuide.isHidden = !usesSharedSensor || usesRecordingFixedAspect
        verticalPane.setNeedsLayout()
        horizontalPane.setNeedsLayout()
        verticalPane.layoutIfNeeded()
        horizontalPane.layoutIfNeeded()
        onLayoutChanged?(DualAspectPreviewLayout(
            verticalFrame: usesSharedSensor && !usesRecordingFixedAspect
                ? layout.verticalFrame
                : verticalPane.convert(verticalPane.contentFrame, to: self),
            horizontalFrame: usesSharedSensor && !usesRecordingFixedAspect
                ? layout.horizontalFrame
                : horizontalPane.convert(horizontalPane.contentFrame, to: self),
            sourceFrame: layout.sourceFrame
        ))
    }

    private final class CropDimmingView: UIView {
        private let dimLayer = CAShapeLayer()
        var highlightedFrame = CGRect.zero {
            didSet { setNeedsLayout() }
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            dimLayer.fillColor = UIColor.black.withAlphaComponent(0.58).cgColor
            dimLayer.fillRule = .evenOdd
            layer.addSublayer(dimLayer)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            dimLayer.frame = bounds
            let path = UIBezierPath(rect: bounds)
            path.append(UIBezierPath(rect: highlightedFrame.intersection(bounds)))
            dimLayer.path = path.cgPath
        }
    }

    private final class CropFrameGuideView: UIView {
        private let borderLayer = CAShapeLayer()
        private let cornerLayer = CAShapeLayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            borderLayer.fillColor = UIColor.clear.cgColor
            borderLayer.strokeColor = UIColor.white.withAlphaComponent(0.44).cgColor
            borderLayer.lineWidth = 1
            cornerLayer.fillColor = UIColor.clear.cgColor
            cornerLayer.strokeColor = UIColor.white.cgColor
            cornerLayer.lineWidth = 3
            cornerLayer.lineCap = .square
            layer.addSublayer(borderLayer)
            layer.addSublayer(cornerLayer)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            let rect = bounds.insetBy(dx: 1.5, dy: 1.5)
            borderLayer.frame = bounds
            borderLayer.path = UIBezierPath(rect: rect).cgPath
            cornerLayer.frame = bounds
            let length = min(22, min(rect.width, rect.height) * 0.12)
            let path = UIBezierPath()
            for (corner, dx, dy) in [
                (CGPoint(x: rect.minX, y: rect.minY), length, length),
                (CGPoint(x: rect.maxX, y: rect.minY), -length, length),
                (CGPoint(x: rect.minX, y: rect.maxY), length, -length),
                (CGPoint(x: rect.maxX, y: rect.maxY), -length, -length)
            ] {
                path.move(to: CGPoint(x: corner.x + dx, y: corner.y))
                path.addLine(to: corner)
                path.addLine(to: CGPoint(x: corner.x, y: corner.y + dy))
            }
            cornerLayer.path = path.cgPath
        }
    }

    private final class DualAspectMetalRenderer {
        let device: MTLDevice?
        let context: CIContext?
        let commandQueue: MTLCommandQueue?
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)
            ?? CGColorSpaceCreateDeviceRGB()

        init() {
            let device = MTLCreateSystemDefaultDevice()
            self.device = device
            context = device.map { CIContext(mtlDevice: $0, options: [.cacheIntermediates: false]) }
            commandQueue = device?.makeCommandQueue()
        }

        func render(
            _ source: CIImage,
            colorPlan: CameraPreviewDisplayColorPlan,
            lutItem: CameraLUTItem?,
            lutIntensity: Double,
            preparedLUTCube: CameraPreparedLUTCube?,
            cropCenter: DualAspectCropCenter,
            sourceFraming: DualAspectSourceFraming?,
            presentationRotationDegrees: CGFloat?,
            in view: MTKView,
            onCompleted: @escaping () -> Void
        ) -> Bool {
            let isHDR = colorPlan.usesExtendedDynamicRangeContent
            let outputSpace = CameraPreviewDisplayColorPlan.renderColorSpace(
                for: colorPlan, displayColorSpace: colorSpace,
                hdrColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3) ?? colorSpace
            )
            let pixelFormat: MTLPixelFormat = isHDR ? .rgba16Float : .bgra8Unorm
            if view.colorPixelFormat != pixelFormat {
                view.colorPixelFormat = pixelFormat
            }
            (view.layer as? CAMetalLayer)?.colorspace = outputSpace
            (view.layer as? CAMetalLayer)?.wantsExtendedDynamicRangeContent = isHDR
            guard let context,
                  let commandQueue,
                  let commandBuffer = commandQueue.makeCommandBuffer(),
                  let drawable = view.currentDrawable,
                  view.drawableSize.width > 0,
                  view.drawableSize.height > 0 else { return false }
            let destination = CGRect(origin: .zero, size: view.drawableSize)
            let filtered: CIImage
            if let lutItem {
                guard let image = CameraLUTRenderer.filteredImage(
                    source,
                    item: lutItem,
                    intensity: lutIntensity,
                    colorContract: colorPlan.colorContract,
                    preparedCubeData: preparedLUTCube
                ) else { return false }
                filtered = image
            } else {
                filtered = source
            }
            let sourceExtent = filtered.extent.integral
            let targetRatio = destination.width / destination.height
            let sourceRatio = sourceExtent.width / max(sourceExtent.height, 1)
            let cropSize: CGSize
            if sourceRatio > targetRatio {
                cropSize = CGSize(width: sourceExtent.height * targetRatio, height: sourceExtent.height)
            } else {
                cropSize = CGSize(width: sourceExtent.width, height: sourceExtent.width / targetRatio)
            }
            let overflowX = max(0, sourceExtent.width - cropSize.width)
            let overflowY = max(0, sourceExtent.height - cropSize.height)
            let cropRect = CGRect(
                x: sourceExtent.minX + overflowX * cropCenter.x,
                y: sourceExtent.minY + overflowY * cropCenter.y,
                width: cropSize.width,
                height: cropSize.height
            ).integral
            let preservesFullView = sourceFraming == .fullView
            let renderRect = sourceFraming.map { framing in
                DualAspectVideoProcessor.framedCropRect(source: sourceExtent, targetRatio: targetRatio, center: cropCenter.point, framing: framing)
            } ?? cropRect
            let cropped = filtered.cropped(to: renderRect)
            let normalized = cropped.transformed(by: CGAffineTransform(
                translationX: -renderRect.minX,
                y: -renderRect.minY
            ))
            if preservesFullView || presentationRotationDegrees != nil {
                let fitted = DualAspectVideoProcessor.aspectFitFrame(
                    normalized,
                    sourceSize: renderRect.size,
                    canvasSize: destination.size,
                    rotationDegrees: Double(presentationRotationDegrees ?? 0),
                    mirrored: false
                )
                context.render(
                    fitted,
                    to: drawable.texture,
                    commandBuffer: commandBuffer,
                    bounds: destination,
                    colorSpace: outputSpace
                )
                commandBuffer.present(drawable)
                commandBuffer.addCompletedHandler { _ in
                    onCompleted()
                }
                commandBuffer.commit()
                return true
            }
            let scaled = normalized.transformed(by: CGAffineTransform(
                scaleX: destination.width / max(renderRect.width, 1),
                y: destination.height / max(renderRect.height, 1)
            ))
            context.render(
                scaled,
                to: drawable.texture,
                commandBuffer: commandBuffer,
                bounds: destination,
                colorSpace: outputSpace
            )
            commandBuffer.present(drawable)
            commandBuffer.addCompletedHandler { _ in
                onCompleted()
            }
            commandBuffer.commit()
            return true
        }
    }

    private final class AspectPreviewPane: UIView, MTKViewDelegate {
        var onSourceSizeChanged: ((CGSize) -> Void)?
        var cropGuideTravel: CGSize?
        private let stateLock = NSLock()
        private let metalView: MTKView
        private let renderer: DualAspectMetalRenderer
        private let contentView = UIView()
        private let photoLayer = CALayer()
        private let gridLayer = CAShapeLayer()
        private let overlayLayer = CAShapeLayer()
        private let titleLayer = CATextLayer()
        private let ratio: CGFloat
        private var latestImage: CIImage?
        private var latestColorPlan: CameraPreviewDisplayColorPlan?
        private var latestColorProfile = CameraVideoColorProfile.resolve(
            colorPrimaries: nil, transferFunction: nil, yCbCrMatrix: nil
        )
        private var latestTimestamp = CMTime.invalid
        private var latestPresentationRotationDegrees: CGFloat?
        private var latestFocusRotationDegrees: CGFloat = 0
        private var latestFocusMirrored = false
        private var drawRequestPending = false
        private var renderInFlight = false
        private var redrawAfterFlight = false
        private var didReportFirstRenderedFrame = false
        private var inputFrameCount = 0
        private var renderedFrameCount = 0
        private var lastMetricsDate = Date()
        private var lutItem: CameraLUTItem?
        private var lutIntensity = 1.0
        private var preparedLUTCube: CameraPreparedLUTCube?
        private var panStartCenter: DualAspectCropCenter?
        private var panGestureRecognizer: UIPanGestureRecognizer!
        private var focusTapGestureRecognizer: UITapGestureRecognizer!
        var showsTitle = true {
            didSet { titleLayer.isHidden = !showsTitle }
        }
        var fillsAvailableBounds = false {
            didSet { setNeedsLayout() }
        }
        var contentVerticalAlignment = DualAspectPreviewLayout.ContentVerticalAlignment.center {
            didSet {
                if oldValue != contentVerticalAlignment { setNeedsLayout() }
            }
        }
        var showsContent = true {
            didSet {
                contentView.isHidden = !showsContent
                backgroundColor = showsContent ? .black : .clear
            }
        }
        var onCropCenterChanged: ((DualAspectCropCenter) -> Void)?
        var onFocusRequested: ((CGPoint) -> Void)?
        var isInteractionEnabled = true {
            didSet { panGestureRecognizer?.isEnabled = isInteractionEnabled }
        }
        var isFocusInteractionEnabled = true {
            didSet { focusTapGestureRecognizer?.isEnabled = isFocusInteractionEnabled }
        }
        var sourceFraming: DualAspectSourceFraming?
        var cropCenter = DualAspectCropCenter.center {
            didSet {
                accessibilityValue = "Center horizontal \(Int(cropCenter.x * 100))%, vertical \(Int(cropCenter.y * 100))%"
                metalView.setNeedsDisplay()
            }
        }
        var gridLayers: [CameraGridLayer] = [] {
            didSet {
                gridLayer.isHidden = gridLayers.isEmpty
                if gridLayer.isHidden { gridLayer.path = nil }
                setNeedsLayout()
                layoutIfNeeded()
            }
        }
        var overlayDocument: OverlayVectorDocument? {
            didSet {
                overlayLayer.isHidden = overlayDocument?.isEmpty != false
                if overlayLayer.isHidden { overlayLayer.path = nil }
                setNeedsLayout()
                layoutIfNeeded()
            }
        }
        var overlayPhoto: CGImage? {
            didSet {
                photoLayer.contents = overlayPhoto
                photoLayer.isHidden = overlayPhoto == nil
                setNeedsLayout()
            }
        }

        var contentFrame: CGRect { contentView.frame }

        init(title: String, ratio: CGFloat, renderer: DualAspectMetalRenderer) {
            self.ratio = ratio
            self.renderer = renderer
            metalView = MTKView(frame: .zero, device: renderer.device)
            super.init(frame: .zero)
            backgroundColor = .black
            contentView.clipsToBounds = true
            addSubview(contentView)
            metalView.backgroundColor = .black
            metalView.framebufferOnly = false
            metalView.colorPixelFormat = .bgra8Unorm
            metalView.enableSetNeedsDisplay = true
            metalView.isPaused = true
            metalView.autoResizeDrawable = true
            metalView.delegate = self
            contentView.addSubview(metalView)
            photoLayer.contentsGravity = .resizeAspect
            photoLayer.opacity = Float(CameraFramingOverlay.overlayPhotoOpacity)
            photoLayer.isHidden = true
            contentView.layer.addSublayer(photoLayer)
            gridLayer.fillColor = UIColor.clear.cgColor
            applyGridStrokeStyle(gridLayer)
            contentView.layer.addSublayer(gridLayer)
            overlayLayer.fillColor = UIColor.clear.cgColor
            overlayLayer.isHidden = true
            contentView.layer.addSublayer(overlayLayer)
            titleLayer.string = title
            titleLayer.fontSize = 13
            titleLayer.alignmentMode = .center
            titleLayer.foregroundColor = UIColor.white.cgColor
            titleLayer.backgroundColor = UIColor.black.withAlphaComponent(0.55).cgColor
            titleLayer.contentsScale = traitCollection.displayScale
            layer.addSublayer(titleLayer)
            isAccessibilityElement = true
            accessibilityLabel = "\(title) capture result preview"
            panGestureRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            addGestureRecognizer(panGestureRecognizer)
            focusTapGestureRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleFocusTap(_:)))
            addGestureRecognizer(focusTapGestureRecognizer)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            if fillsAvailableBounds {
                contentView.frame = bounds
            } else {
                contentView.frame = DualAspectPreviewLayout.contentFrame(
                    in: bounds,
                    aspectRatio: ratio,
                    verticalAlignment: contentVerticalAlignment
                )
            }
            metalView.frame = contentView.bounds
            photoLayer.frame = contentView.bounds
            gridLayer.frame = contentView.bounds
            gridLayer.path = cameraGridBezierPath(
                gridLayers,
                in: contentView.bounds.size
            ).cgPath
            gridLayer.isHidden = gridLayers.isEmpty
            if let gridStyle = gridLayers.first?.strokeStyle {
                applyGridStrokeStyle(gridLayer, style: gridStyle)
            }
            overlayLayer.frame = contentView.bounds
            applyOverlayDocument(
                overlayDocument,
                to: overlayLayer,
                in: contentView.bounds
            )
            titleLayer.frame = CGRect(x: 8, y: 8, width: 54, height: 22)
            titleLayer.cornerRadius = 11
        }

        func display(
            _ image: CIImage,
            timestamp: CMTime,
            colorProfile: CameraVideoColorProfile,
            colorPlan: CameraPreviewDisplayColorPlan,
            presentationRotationDegrees: CGFloat? = nil,
            focusRotationDegrees: CGFloat = 0,
            focusMirrored: Bool = false
        ) {
            stateLock.lock()
            latestImage = image
            latestColorProfile = colorProfile
            latestColorPlan = colorPlan
            latestTimestamp = timestamp
            latestPresentationRotationDegrees = presentationRotationDegrees
            latestFocusRotationDegrees = focusRotationDegrees
            latestFocusMirrored = focusMirrored
            inputFrameCount += 1
            let shouldRequestDraw: Bool
            if renderInFlight {
                redrawAfterFlight = true
                shouldRequestDraw = false
            } else {
                shouldRequestDraw = !drawRequestPending
                drawRequestPending = true
            }
            stateLock.unlock()
            if shouldRequestDraw {
                DispatchQueue.main.async { [weak self] in
                    self?.metalView.setNeedsDisplay()
                }
            }
        }

        func configureLUT(item: CameraLUTItem?, intensity: Double) {
            let clampedIntensity = min(max(intensity, 0), 1)
            let itemChanged = lutItem?.id != item?.id
                || (item != nil && preparedLUTCube == nil)
            let intensityChanged = lutIntensity != clampedIntensity
            lutItem = item
            lutIntensity = clampedIntensity
            if itemChanged {
                preparedLUTCube = item.flatMap { CameraLUTRenderer.prepareCubeData(for: $0) }
            }
            if itemChanged || intensityChanged {
                metalView.setNeedsDisplay()
                CameraDiagnostics.shared.record("dual_aspect_lut_preview_configuration_changed", fields: [
                    "lut": item?.id ?? "none",
                    "intensity": String(format: "%.3f", clampedIntensity)
                ])
            }
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            view.setNeedsDisplay()
        }

        func draw(in view: MTKView) {
            stateLock.lock()
            guard !renderInFlight else {
                drawRequestPending = false
                redrawAfterFlight = true
                stateLock.unlock()
                return
            }
            let image = latestImage
            let colorProfile = latestColorProfile
            let colorPlan = latestColorPlan
            let timestamp = latestTimestamp
            let presentationRotationDegrees = latestPresentationRotationDegrees
            let inputFrames = inputFrameCount
            drawRequestPending = false
            renderInFlight = true
            stateLock.unlock()
            guard let image, let colorPlan else {
                finishRender()
                return
            }
            onSourceSizeChanged?(image.extent.size)
            guard renderer.render(
                      image,
                      colorPlan: colorPlan,
                      lutItem: lutItem,
                      lutIntensity: lutIntensity,
                      preparedLUTCube: preparedLUTCube,
                      cropCenter: cropCenter,
                      sourceFraming: sourceFraming,
                      presentationRotationDegrees: presentationRotationDegrees,
                      in: view,
                      onCompleted: { [weak self] in
                          self?.finishRender()
                      }
                  ) else {
                finishRender()
                return
            }
            renderedFrameCount += 1
            if !didReportFirstRenderedFrame {
                didReportFirstRenderedFrame = true
                CameraDiagnostics.shared.record("dual_aspect_pane_first_frame", fields: [
                    "ratio": ratio < 1 ? "9:16" : "16:9",
                    "pts_seconds": String(CMTimeGetSeconds(timestamp)),
                    "width": String(Int(view.drawableSize.width)),
                    "height": String(Int(view.drawableSize.height))
                ])
            }
            let now = Date()
            guard now.timeIntervalSince(lastMetricsDate) >= 5 else { return }
            CameraDiagnostics.shared.record("dual_aspect_preview_metrics", fields: [
                "ratio": ratio < 1 ? "9:16" : "16:9",
                "input_frames": String(inputFrames),
                "rendered_frames": String(renderedFrameCount),
                "last_pts_seconds": String(CMTimeGetSeconds(timestamp)),
                "source_color_primaries": colorProfile.colorPrimaries,
                "source_transfer_function": colorProfile.transferFunction,
                "source_ycbcr_matrix": colorProfile.yCbCrMatrix,
                "output_dynamic_range": colorPlan.colorContract.output.dynamicRange.rawValue,
                "lut": lutItem?.id ?? "none"
            ])
            stateLock.lock()
            inputFrameCount = 0
            stateLock.unlock()
            renderedFrameCount = 0
            lastMetricsDate = now
        }

        private func finishRender() {
            stateLock.lock()
            renderInFlight = false
            let shouldRedraw = redrawAfterFlight && latestImage != nil && !drawRequestPending
            if shouldRedraw { drawRequestPending = true }
            redrawAfterFlight = false
            stateLock.unlock()
            guard shouldRedraw else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.stateLock.lock()
                self.drawRequestPending = false
                self.stateLock.unlock()
                self.metalView.setNeedsDisplay()
            }
        }

        func focusDevicePoint(from point: CGPoint) -> CGPoint? {
            stateLock.lock()
            let image = latestImage
            let presentationRotationDegrees = latestPresentationRotationDegrees
            let focusRotationDegrees = latestFocusRotationDegrees
            let focusMirrored = latestFocusMirrored
            stateLock.unlock()
            guard let image, contentView.bounds.width > 0, contentView.bounds.height > 0 else {
                return nil
            }
            let contentPoint = convert(point, to: contentView)
            let sourceExtent = image.extent.integral.standardized
            guard sourceExtent.width > 0, sourceExtent.height > 0 else { return nil }
            let renderRect = DualAspectVideoProcessor.framedCropRect(
                source: sourceExtent,
                targetRatio: ratio,
                center: cropCenter.point,
                framing: sourceFraming
            )
            let imageFrame: CGRect
            if sourceFraming == .fullView || presentationRotationDegrees != nil {
                let radians = CGFloat((presentationRotationDegrees ?? 0) * .pi / 180)
                let rotatedSize = CGSize(
                    width: abs(cos(radians)) * renderRect.width + abs(sin(radians)) * renderRect.height,
                    height: abs(sin(radians)) * renderRect.width + abs(cos(radians)) * renderRect.height
                )
                let scale = min(
                    contentView.bounds.width / max(rotatedSize.width, 1),
                    contentView.bounds.height / max(rotatedSize.height, 1)
                )
                let fittedSize = CGSize(width: rotatedSize.width * scale, height: rotatedSize.height * scale)
                imageFrame = CGRect(
                    x: (contentView.bounds.width - fittedSize.width) / 2,
                    y: (contentView.bounds.height - fittedSize.height) / 2,
                    width: fittedSize.width,
                    height: fittedSize.height
                )
            } else {
                imageFrame = contentView.bounds
            }
            guard imageFrame.contains(contentPoint), imageFrame.width > 0, imageFrame.height > 0 else {
                return nil
            }
            let displayPoint = CGPoint(
                x: (contentPoint.x - imageFrame.minX) / imageFrame.width,
                y: (contentPoint.y - imageFrame.minY) / imageFrame.height
            )
            let sourcePoint = CGPoint(
                x: (renderRect.minX + displayPoint.x * renderRect.width - sourceExtent.minX)
                    / sourceExtent.width,
                y: 1 - (renderRect.maxY - displayPoint.y * renderRect.height - sourceExtent.minY)
                    / sourceExtent.height
            )
            return MultiPhotoFocusPointMapper.devicePoint(
                fromDisplayPoint: sourcePoint,
                videoRotationDegrees: Double(focusRotationDegrees),
                isMirrored: focusMirrored
            )
        }

        @objc private func handleFocusTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, isFocusInteractionEnabled else { return }
            onFocusRequested?(recognizer.location(in: self))
        }

        @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
            switch recognizer.state {
            case .began:
                panStartCenter = cropCenter
            case .changed:
                guard let start = panStartCenter,
                      contentView.bounds.width > 0,
                      contentView.bounds.height > 0 else { return }
                let translation = recognizer.translation(in: contentView)
                if let travel = cropGuideTravel {
                    cropCenter = DualAspectCropCenter(
                        x: travel.width > 0 ? start.x + translation.x / travel.width : start.x,
                        y: travel.height > 0 ? start.y - translation.y / travel.height : start.y
                    ).clamped()
                } else {
                    cropCenter = DualAspectCropCenter(
                        x: start.x - translation.x / contentView.bounds.width,
                        y: start.y - translation.y / contentView.bounds.height
                    ).clamped()
                }
                onCropCenterChanged?(cropCenter)
            case .ended, .cancelled, .failed:
                panStartCenter = nil
            default:
                break
            }
        }

        func flush() {
            stateLock.lock()
            latestImage = nil
            latestTimestamp = .invalid
            inputFrameCount = 0
            drawRequestPending = false
            redrawAfterFlight = false
            stateLock.unlock()
            renderedFrameCount = 0
            metalView.setNeedsDisplay()
        }
    }
}

/// The pane that currently owns the primary (large) preview area.
enum MultiCamPreviewPane: String, CaseIterable, Codable, Hashable, Sendable {
    case front
    case back

    var opposite: MultiCamPreviewPane {
        self == .front ? .back : .front
    }
}

/// The three presentation modes are deliberately independent from the
/// capture graph. A running AVCaptureMultiCamSession can therefore switch
/// between them without rebuilding or touching its inputs and outputs.
enum MultiCamPreviewLayoutMode: String, CaseIterable, Codable, Hashable, Sendable {
    case pictureInPicture
    case speaker
    case equalSplit
}

enum MultiCamPreviewMask: String, CaseIterable, Codable, Hashable, Sendable {
    case roundedRectangle
    case circle
}

extension CameraSensorRotation {
    /// Maps a user-facing upright rotation to Dual Aspect's existing pane
    /// orientation contract. The two panes have different upright baselines,
    /// so the same user rotation maps to a different physical orientation for
    /// each pane. Auto leaves the sensor-coordinator choice intact.
    func dualAspectPhysicalOrientation(
        for pane: DualAspectPreviewPane
    ) -> CameraPhysicalOrientation? {
        switch (self, pane) {
        case (.automatic, _): nil
        case (.zero, .vertical): .portrait
        case (.zero, .horizontal): .landscapeRight
        case (.ninety, .vertical): .landscapeLeft
        case (.ninety, .horizontal): .portrait
        case (.oneEighty, .vertical): .portraitUpsideDown
        case (.oneEighty, .horizontal): .landscapeLeft
        case (.twoSeventy, .vertical): .landscapeRight
        case (.twoSeventy, .horizontal): .portraitUpsideDown
        }
    }
}

/// A normalized rectangle keeps a PiP position stable when the device rotates
/// or the preview is embedded in a different-sized view.
struct MultiCamPreviewNormalizedRect: Equatable, Codable, Sendable {
    var x: CGFloat
    var y: CGFloat
    var width: CGFloat
    var height: CGFloat

    static let defaultPiP = MultiCamPreviewNormalizedRect(
        x: 0.66,
        y: 0.04,
        width: 0.30,
        height: 0.24
    )

    func clamped(minimumSize: CGSize = CGSize(width: 0.16, height: 0.12)) -> Self {
        let minimumWidth = minimumSize.width.isFinite ? max(minimumSize.width, 0) : 0
        let minimumHeight = minimumSize.height.isFinite ? max(minimumSize.height, 0) : 0
        let width = min(max(width.isFinite ? width : minimumWidth, minimumWidth), 1)
        let height = min(max(height.isFinite ? height : minimumHeight, minimumHeight), 1)
        let x = x.isFinite ? x : 0
        let y = y.isFinite ? y : 0
        return Self(
            x: min(max(x, 0), 1 - width),
            y: min(max(y, 0), 1 - height),
            width: width,
            height: height
        )
    }

    func resolved(in bounds: CGRect) -> CGRect {
        let normalized = clamped()
        return CGRect(
            x: bounds.minX + bounds.width * normalized.x,
            y: bounds.minY + bounds.height * normalized.y,
            width: bounds.width * normalized.width,
            height: bounds.height * normalized.height
        )
    }

    func resolvedPiP(
        in bounds: CGRect,
        mask: MultiCamPreviewMask,
        presentationScale: CGFloat = 1,
        edgeInset: CGFloat = 0,
        outputAspectRatio: CGFloat? = nil,
        referenceCanvasAspectRatio: CGFloat? = nil
    ) -> CGRect {
        let value = clamped(minimumSize: .zero)
        return PiPLayoutGeometry.resolvedFrame(
            normalizedRect: CGRect(x: value.x, y: value.y, width: value.width, height: value.height),
            in: bounds, isCircle: mask == .circle, outputAspectRatio: outputAspectRatio,
            referenceCanvasAspectRatio: referenceCanvasAspectRatio,
            edgeInset: edgeInset, presentationScale: presentationScale
        )
    }

    func resizedPiP(in bounds: CGRect, scale: CGFloat, mask: MultiCamPreviewMask,
                    outputAspectRatio: CGFloat? = nil, referenceCanvasAspectRatio: CGFloat? = nil) -> Self {
        let value = clamped(minimumSize: .zero)
        let rect = PiPLayoutGeometry.resizedNormalizedRect(
            CGRect(x: value.x, y: value.y, width: value.width, height: value.height),
            in: bounds, scale: scale, isCircle: mask == .circle, outputAspectRatio: outputAspectRatio,
            referenceCanvasAspectRatio: referenceCanvasAspectRatio
        )
        return Self(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
            .clamped(minimumSize: .zero)
    }

    static func rotatedOutputAspectRatio(
        sourceSize: CGSize?,
        rotationAngle: CGFloat?
    ) -> CGFloat? {
        guard let sourceSize,
              sourceSize.width.isFinite,
              sourceSize.height.isFinite,
              sourceSize.width > 0,
              sourceSize.height > 0 else { return nil }
        let rawAngle = rotationAngle.flatMap { $0.isFinite ? $0 : nil } ?? 0
        let angle = abs(rawAngle.truncatingRemainder(dividingBy: 180))
            * .pi / 180
        let sine = abs(sin(angle))
        let cosine = abs(cos(angle))
        // Format dimensions can already be stored in portrait order. Treat
        // them as a sensor raster before applying the display rotation once.
        let nativeWidth = max(sourceSize.width, sourceSize.height)
        let nativeHeight = min(sourceSize.width, sourceSize.height)
        let width = nativeWidth * cosine + nativeHeight * sine
        let height = nativeWidth * sine + nativeHeight * cosine
        guard width.isFinite, height.isFinite, height > 0 else { return nil }
        return width / height
    }

    func normalized(for mask: MultiCamPreviewMask) -> Self {
        let value = clamped()
        guard mask == .circle else { return value }
        let side = min(max(min(value.width, value.height), 0.16), 1)
        return Self(
            x: value.x + (value.width - side) / 2,
            y: value.y + (value.height - side) / 2,
            width: side,
            height: side
        ).clamped()
    }

    init(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// Pure preview configuration. It is safe to retain this value in SwiftUI
/// state and pass a new value to `MultiCamPreview` without changing the
/// underlying AVCaptureMultiCamSession.
struct MultiCamPreviewConfiguration: Equatable, Codable, Sendable {
    var mode: MultiCamPreviewLayoutMode
    var mainPane: MultiCamPreviewPane
    var pipRect: MultiCamPreviewNormalizedRect
    // PIPMAX1003: preserve resized physical proportions across preview/movie canvas aspect ratios.
    var pipReferenceCanvasAspectRatio: CGFloat?
    var frontGridEnabled: Bool
    var backGridEnabled: Bool
    var frontGridPreset: CameraGridPreset?
    var backGridPreset: CameraGridPreset?
    var pipCornerRadius: CGFloat
    var paneSpacing: CGFloat
    var pipMask: MultiCamPreviewMask?

    static let backMain = Self(
        mode: .pictureInPicture,
        mainPane: .back,
        pipRect: .defaultPiP,
        frontGridEnabled: true,
        backGridEnabled: true
    )

    static let frontMain = Self(
        mode: .pictureInPicture,
        mainPane: .front,
        pipRect: .defaultPiP,
        frontGridEnabled: true,
        backGridEnabled: true
    )

    init(
        mode: MultiCamPreviewLayoutMode = .pictureInPicture,
        mainPane: MultiCamPreviewPane = .back,
        pipRect: MultiCamPreviewNormalizedRect = .defaultPiP,
        pipReferenceCanvasAspectRatio: CGFloat? = nil,
        frontGridEnabled: Bool = true,
        backGridEnabled: Bool = true,
        frontGridPreset: CameraGridPreset? = nil,
        backGridPreset: CameraGridPreset? = nil,
        pipCornerRadius: CGFloat = 18,
        paneSpacing: CGFloat = 1,
        pipMask: MultiCamPreviewMask = .roundedRectangle
    ) {
        self.mode = mode
        self.mainPane = mainPane
        self.pipRect = pipRect.clamped()
        self.pipReferenceCanvasAspectRatio = pipReferenceCanvasAspectRatio
        self.frontGridEnabled = frontGridEnabled
        self.backGridEnabled = backGridEnabled
        self.frontGridPreset = frontGridPreset ?? (frontGridEnabled ? .thirds : .off)
        self.backGridPreset = backGridPreset ?? (backGridEnabled ? .thirds : .off)
        self.pipCornerRadius = max(0, pipCornerRadius)
        self.paneSpacing = max(0, paneSpacing)
        self.pipMask = pipMask
    }

    init(legacy layout: DualCapturePreviewLayout, gridEnabled: Bool) {
        self.init(
            mode: .pictureInPicture,
            mainPane: layout == .frontMain ? .front : .back,
            frontGridEnabled: gridEnabled,
            backGridEnabled: gridEnabled
        )
    }

    var resolvedFrontGridPreset: CameraGridPreset {
        frontGridPreset ?? (frontGridEnabled ? .thirds : .off)
    }

    var resolvedBackGridPreset: CameraGridPreset {
        backGridPreset ?? (backGridEnabled ? .thirds : .off)
    }

    func applyingGridPreset(_ preset: CameraGridPreset) -> Self {
        var copy = self
        copy.frontGridEnabled = preset.isVisible
        copy.backGridEnabled = preset.isVisible
        copy.frontGridPreset = preset
        copy.backGridPreset = preset
        return copy
    }
}

/// Preview-only compositor for a configured AVCaptureMultiCamSession. The
/// service owns all capture graph mutations; this view lays out the two previews.
struct MultiCamPreview: UIViewRepresentable {
    @EnvironmentObject private var customization: CameraPreviewCustomization
    let allowsCustomization: Bool
    let fillsPreviewBounds: Bool
    let automaticallyTilesPanes: Bool
    let session: AVCaptureMultiCamSession
    let captureSessionCoordinator: CaptureSessionCoordinator
    let captureGeneration: CaptureGeneration?
    let previewService: MultiCamCaptureService
    let graphGeneration: Int
    let attachesPreviewConnections: Bool
    let rotationAngle: CGFloat
    let usesHorizonLevelRotation: Bool
    let horizonLockMode: HorizonLockMode
    let processingMode: MultiCamProcessingMode
    let configuration: MultiCamPreviewConfiguration
    let gridLayers: [CameraGridLayer]
    let overlayDocument: OverlayVectorDocument?
    let overlayPhoto: CGImage?
    let frontSensorDriver: CameraSensorDriver?
    let backSensorDriver: CameraSensorDriver?
    let frontOutputSize: CGSize?
    let backOutputSize: CGSize?
    let frontOutputRotation: CGFloat?
    let backOutputRotation: CGFloat?
    let lutItem: CameraLUTItem?
    let lutIntensity: Double
    let onActivePaneChanged: ((MultiCamPreviewPane) -> Void)?
    let onConfigurationChanged: ((MultiCamPreviewConfiguration) -> Void)?
    let onFocusRequested: ((MultiCamPreviewPane, CGPoint) -> Void)?
    let onPaneFramesChanged: (([MultiCamPreviewPane: CGRect]) -> Void)?

    init(
        session: AVCaptureMultiCamSession,
        captureSessionCoordinator: CaptureSessionCoordinator,
        captureGeneration: CaptureGeneration?,
        allowsCustomization: Bool = true,
        fillsPreviewBounds: Bool = false,
        automaticallyTilesPanes: Bool = false,
        graphGeneration: Int = 0,
        attachesPreviewConnections: Bool = true,
        rotationAngle: CGFloat = 90,
        usesHorizonLevelRotation: Bool = true,
        horizonLockMode: HorizonLockMode = .off,
        processingMode: MultiCamProcessingMode = .hardwareOnly,
        previewService: MultiCamCaptureService,
        configuration: MultiCamPreviewConfiguration,
        gridLayers: [CameraGridLayer] = [],
        overlayDocument: OverlayVectorDocument? = nil,
        overlayPhoto: CGImage? = nil,
        frontSensorDriver: CameraSensorDriver? = nil,
        backSensorDriver: CameraSensorDriver? = nil,
        frontOutputSize: CGSize? = nil,
        backOutputSize: CGSize? = nil,
        frontOutputRotation: CGFloat? = nil,
        backOutputRotation: CGFloat? = nil,
        lutItem: CameraLUTItem? = nil,
        lutIntensity: Double = 1,
        onActivePaneChanged: ((MultiCamPreviewPane) -> Void)? = nil,
        onConfigurationChanged: ((MultiCamPreviewConfiguration) -> Void)? = nil,
        onFocusRequested: ((MultiCamPreviewPane, CGPoint) -> Void)? = nil,
        onPaneFramesChanged: (([MultiCamPreviewPane: CGRect]) -> Void)? = nil
    ) {
        self.allowsCustomization = allowsCustomization
        self.fillsPreviewBounds = fillsPreviewBounds
        self.automaticallyTilesPanes = automaticallyTilesPanes
        self.session = session
        self.captureSessionCoordinator = captureSessionCoordinator
        self.captureGeneration = captureGeneration
        self.previewService = previewService
        self.graphGeneration = graphGeneration
        self.attachesPreviewConnections = attachesPreviewConnections
        self.rotationAngle = rotationAngle
        self.usesHorizonLevelRotation = usesHorizonLevelRotation
        self.horizonLockMode = horizonLockMode
        self.processingMode = processingMode
        self.configuration = configuration
        self.gridLayers = gridLayers
        self.overlayDocument = overlayDocument
        self.overlayPhoto = overlayPhoto
        self.frontSensorDriver = frontSensorDriver
        self.backSensorDriver = backSensorDriver
        self.frontOutputSize = frontOutputSize
        self.backOutputSize = backOutputSize
        self.frontOutputRotation = frontOutputRotation
        self.backOutputRotation = backOutputRotation
        self.lutItem = lutItem
        self.lutIntensity = lutIntensity
        self.onActivePaneChanged = onActivePaneChanged
        self.onConfigurationChanged = onConfigurationChanged
        self.onFocusRequested = onFocusRequested
        self.onPaneFramesChanged = onPaneFramesChanged
    }

    func makeUIView(context: Context) -> MultiCamPreviewView {
        let view = MultiCamPreviewView(frame: .zero, previewService: previewService)
        view.onActivePaneChanged = onActivePaneChanged
        view.customization = allowsCustomization ? customization : nil
        view.onConfigurationChanged = onConfigurationChanged
        view.onFocusRequested = onFocusRequested
        view.onPaneFramesChanged = onPaneFramesChanged
        view.configure(
            session: session,
            captureSessionCoordinator: captureSessionCoordinator,
            captureGeneration: captureGeneration,
            graphGeneration: graphGeneration,
            attachesPreviewConnections: attachesPreviewConnections,
            rotationAngle: rotationAngle,
            usesHorizonLevelRotation: usesHorizonLevelRotation,
            horizonLockMode: horizonLockMode,
            processingMode: processingMode,
            fillsPreviewBounds: fillsPreviewBounds,
            automaticallyTilesPanes: automaticallyTilesPanes,
            configuration: configuration,
            gridLayers: gridLayers,
            overlayDocument: overlayDocument,
            overlayPhoto: overlayPhoto,
            frontSensorDriver: frontSensorDriver,
            backSensorDriver: backSensorDriver,
            frontOutputSize: frontOutputSize,
            backOutputSize: backOutputSize,
            frontOutputRotation: frontOutputRotation,
            backOutputRotation: backOutputRotation,
            lutItem: lutItem,
            lutIntensity: lutIntensity
        )
        return view
    }

    func updateUIView(_ uiView: MultiCamPreviewView, context: Context) {
        uiView.onActivePaneChanged = onActivePaneChanged
        uiView.customization = allowsCustomization ? customization : nil
        uiView.setNeedsLayout()
        uiView.onConfigurationChanged = onConfigurationChanged
        uiView.onFocusRequested = onFocusRequested
        uiView.onPaneFramesChanged = onPaneFramesChanged
        uiView.configure(
            session: session,
            captureSessionCoordinator: captureSessionCoordinator,
            captureGeneration: captureGeneration,
            graphGeneration: graphGeneration,
            attachesPreviewConnections: attachesPreviewConnections,
            rotationAngle: rotationAngle,
            usesHorizonLevelRotation: usesHorizonLevelRotation,
            horizonLockMode: horizonLockMode,
            processingMode: processingMode,
            fillsPreviewBounds: fillsPreviewBounds,
            automaticallyTilesPanes: automaticallyTilesPanes,
            configuration: configuration,
            gridLayers: gridLayers,
            overlayDocument: overlayDocument,
            overlayPhoto: overlayPhoto,
            frontSensorDriver: frontSensorDriver,
            backSensorDriver: backSensorDriver,
            frontOutputSize: frontOutputSize,
            backOutputSize: backOutputSize,
            frontOutputRotation: frontOutputRotation,
            backOutputRotation: backOutputRotation,
            lutItem: lutItem,
            lutIntensity: lutIntensity
        )
    }

    static func dismantleUIView(_ uiView: MultiCamPreviewView, coordinator: ()) {
        uiView.disconnect()
    }
}

final class MultiCamPreviewView: UIView {
    var customization: CameraPreviewCustomization?

    private enum PreviewConnectionState: Equatable {
        case cannotAdd
        case connected
    }

    private let frontLayer: AVCaptureVideoPreviewLayer
    private let backLayer: AVCaptureVideoPreviewLayer
    private var frontPerformancePreviewObservation: NSKeyValueObservation?
    private var backPerformancePreviewObservation: NSKeyValueObservation?
    private weak var session: AVCaptureMultiCamSession?
    private let previewService: MultiCamCaptureService
    private var captureSessionCoordinator: CaptureSessionCoordinator?
    private var previewConnectionTask: Task<Void, Never>?
    private var previewConnectionGeneration: Int?
    private var previewConnectionCaptureGeneration: CaptureGeneration?
    private var previewConnectionAttachmentID: UUID?
    private var rotationAngle: CGFloat = 90
    private var usesHorizonLevelRotation = true
    private var horizonLockMode: HorizonLockMode = .off
    private var processingMode: MultiCamProcessingMode = .hardwareOnly
    private var fillsPreviewBounds = false
    private var automaticallyTilesPanes = false
    // CRTDUA1005: Creator tiles PIP inputs for preview only. Keep the user's
    // PIP mask, location and saved movie layout intact when leaving Creator.
    private var presentationLayoutMode: MultiCamPreviewLayoutMode {
        automaticallyTilesPanes && configuration.mode == .pictureInPicture
            ? .equalSplit : configuration.mode
    }
    private var configuration = MultiCamPreviewConfiguration.backMain
    private var lastConfiguredConfiguration: MultiCamPreviewConfiguration?
    private(set) var activePane: MultiCamPreviewPane = .back
    var onActivePaneChanged: ((MultiCamPreviewPane) -> Void)?
    var onConfigurationChanged: ((MultiCamPreviewConfiguration) -> Void)?
    var onFocusRequested: ((MultiCamPreviewPane, CGPoint) -> Void)?
    var onPaneFramesChanged: (([MultiCamPreviewPane: CGRect]) -> Void)?
    private var focusPoints: [MultiCamPreviewPane: CGPoint] = [:]
    private var pipPanStartRect: MultiCamPreviewNormalizedRect?
    private var pipPinchStartRect: MultiCamPreviewNormalizedRect?
    private var previewConnectionStates: [AVCaptureDevice.Position: PreviewConnectionState] = [:]
    private var rotationCoordinators: [AVCaptureDevice.Position: AVCaptureDevice.RotationCoordinator] = [:]
    private var rotationObservations: [AVCaptureDevice.Position: NSKeyValueObservation] = [:]
    private weak var frontSensorDriver: CameraSensorDriver?
    private weak var backSensorDriver: CameraSensorDriver?
    private var frontOrientationObserverID: UUID?
    private var backOrientationObserverID: UUID?
    private var frontOutputSize: CGSize?
    private var backOutputSize: CGSize?
    private var frontOutputRotation: CGFloat?
    private var backOutputRotation: CGFloat?
    private var frontLUTView: LUTCameraPreviewView?
    private var backLUTView: LUTCameraPreviewView?
    private var lastEffectiveRendererState: String?
    private var lastOrientationReadback: String?
    private var lastLayoutReadback: String?
    private var configuredGridLayers: [CameraGridLayer] = []
    private lazy var paneTapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handlePaneTap(_:)))
    private lazy var pipPanRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePiPPan(_:)))
    private lazy var pipPinchRecognizer = UIPinchGestureRecognizer(target: self, action: #selector(handlePiPPinch(_:)))

    init(frame: CGRect, previewService: MultiCamCaptureService) {
        self.previewService = previewService
        frontLayer = AVCaptureVideoPreviewLayer()
        backLayer = AVCaptureVideoPreviewLayer()
        super.init(frame: frame)
        setupLayers()
        if CameraPerformanceProbe.enabled {
            frontPerformancePreviewObservation = frontLayer.observe(
                \.isPreviewing,
                options: [.initial, .new]
            ) { layer, _ in
                CameraPerformanceProbe.shared.setPreviewing(
                    layer.isPreviewing,
                    route: "multicam.front"
                )
            }
            backPerformancePreviewObservation = backLayer.observe(
                \.isPreviewing,
                options: [.initial, .new]
            ) { layer, _ in
                CameraPerformanceProbe.shared.setPreviewing(
                    layer.isPreviewing,
                    route: "multicam.back"
                )
            }
        }
        setupGestures()
    }

    required init?(coder: NSCoder) {
        return nil
    }

    func configure(
        session: AVCaptureMultiCamSession,
        captureSessionCoordinator: CaptureSessionCoordinator,
        captureGeneration: CaptureGeneration?,
        graphGeneration: Int = 0,
        attachesPreviewConnections: Bool = true,
        rotationAngle: CGFloat = 90,
        usesHorizonLevelRotation: Bool = true,
        horizonLockMode: HorizonLockMode = .off,
        processingMode: MultiCamProcessingMode = .hardwareOnly,
        fillsPreviewBounds: Bool = false,
        automaticallyTilesPanes: Bool = false,
        configuration: MultiCamPreviewConfiguration,
        gridLayers: [CameraGridLayer] = [],
        overlayDocument: OverlayVectorDocument? = nil,
        overlayPhoto: CGImage? = nil,
        frontSensorDriver: CameraSensorDriver? = nil,
        backSensorDriver: CameraSensorDriver? = nil,
        frontOutputSize: CGSize? = nil,
        backOutputSize: CGSize? = nil,
        frontOutputRotation: CGFloat? = nil,
        backOutputRotation: CGFloat? = nil,
        lutItem: CameraLUTItem? = nil,
        lutIntensity: Double = 1
    ) {
        if self.processingMode != processingMode {
            CameraDiagnostics.shared.record("multicam_preview_processing_mode_changed", fields: [
                "from": self.processingMode.rawValue,
                "to": processingMode.rawValue,
                "graph_generation": String(graphGeneration)
            ])
        }
        self.rotationAngle = rotationAngle
        self.usesHorizonLevelRotation = usesHorizonLevelRotation
        self.horizonLockMode = horizonLockMode
        self.processingMode = processingMode
        self.fillsPreviewBounds = fillsPreviewBounds
        self.automaticallyTilesPanes = automaticallyTilesPanes
        bindSensorDrivers(front: frontSensorDriver, back: backSensorDriver)
        self.frontOutputSize = frontOutputSize
        self.backOutputSize = backOutputSize
        self.frontOutputRotation = frontOutputRotation
        self.backOutputRotation = backOutputRotation
        configuredGridLayers = gridLayers
        let sessionChanged = self.session !== session
        if sessionChanged {
            previewConnectionTask?.cancel()
            invalidateRotationCoordinators()
            self.session = session
            previewConnectionStates.removeAll()
        }
        self.captureSessionCoordinator = captureSessionCoordinator
        // MODSPD2901: a switch headed away from MultiCam must not re-attach
        // preview connections to a graph that is about to be torn down.
        if attachesPreviewConnections, sessionChanged
            || previewConnectionGeneration != graphGeneration
            || previewConnectionCaptureGeneration != captureGeneration {
            previewConnectionGeneration = graphGeneration
            previewConnectionCaptureGeneration = captureGeneration
            previewConnectionStates.removeAll()
            let previousTask = previewConnectionTask
            let previousAttachmentID = previewConnectionAttachmentID
            previewConnectionAttachmentID = nil
            previousTask?.cancel()
            previewConnectionTask = Task { @MainActor [weak self, frontLayer, backLayer, previewService, captureSessionCoordinator] in
                await previousTask?.value
                if let previousAttachmentID {
                    await Self.detachPreviewAttachment(
                        previousAttachmentID,
                        service: previewService,
                        coordinator: captureSessionCoordinator
                    )
                }
                guard !Task.isCancelled, let captureGeneration else { return }
                let startedUptime = ProcessInfo.processInfo.systemUptime
                let attachmentID: UUID?
                do {
                    attachmentID = try await captureSessionCoordinator.performGraphOperation(
                        expectedFamily: .multiCam,
                        generation: captureGeneration
                    ) { lease in
                        try await lease.checkpoint()
                        return await previewService.attachPreviewConnections(
                            frontLayer: frontLayer,
                            backLayer: backLayer
                        )
                    }
                } catch {
                    return
                }
                guard !Task.isCancelled, let self,
                      self.session === session,
                      self.previewConnectionGeneration == graphGeneration,
                      self.previewConnectionCaptureGeneration == captureGeneration else {
                    if let attachmentID {
                        await Self.detachPreviewAttachment(
                            attachmentID,
                            service: previewService,
                            coordinator: captureSessionCoordinator
                        )
                    }
                    return
                }
                self.previewConnectionAttachmentID = attachmentID
                let elapsed = (ProcessInfo.processInfo.systemUptime - startedUptime) * 1_000
                for (layer, position) in [(frontLayer, AVCaptureDevice.Position.front), (backLayer, .back)] {
                    let input = layer.connection?.inputPorts
                        .compactMap { $0.input as? AVCaptureDeviceInput }
                        .first
                    self.configureRotationCoordinator(device: input?.device, layer: layer, position: position)
                    self.updateConnection(layer, position: position)
                    self.reportPreviewConnection(
                        layer.connection == nil ? .cannotAdd : .connected,
                        position: position, session: session,
                        graphGeneration: graphGeneration, elapsedMilliseconds: elapsed
                    )
                }
            }
        }
        updateConnection(frontLayer, position: .front)
        updateConnection(backLayer, position: .back)
        if lastConfiguredConfiguration != configuration {
            self.configuration = configuration
            activePane = configuration.mainPane
            lastConfiguredConfiguration = configuration
        }
        frontLayerView.gridLayers = gridLayers
        backLayerView.gridLayers = gridLayers
        frontLayerView.gridPreset = self.configuration.resolvedFrontGridPreset
        backLayerView.gridPreset = self.configuration.resolvedBackGridPreset
        frontLayerView.overlayDocument = overlayDocument
        backLayerView.overlayDocument = overlayDocument
        frontLayerView.overlayPhoto = overlayPhoto
        backLayerView.overlayPhoto = overlayPhoto
        configureSoftwarePreview(
            frontSensorDriver: frontSensorDriver,
            backSensorDriver: backSensorDriver,
            item: lutItem,
            intensity: lutIntensity,
            processingMode: processingMode
        )
        setNeedsLayout()
    }

    private func configureSoftwarePreview(
        frontSensorDriver: CameraSensorDriver?,
        backSensorDriver: CameraSensorDriver?,
        item: CameraLUTItem?,
        intensity: Double,
        processingMode: MultiCamProcessingMode
    ) {
        let usesSoftwarePreview = Self.softwarePreviewRequired(
            processingMode: processingMode,
            hasLUT: item != nil,
            horizonLockEnabled: horizonLockMode.isEnabled
        )
        guard usesSoftwarePreview,
              let frontSensorDriver,
              let backSensorDriver else {
            frontLUTView?.disconnect()
            backLUTView?.disconnect()
            frontLUTView?.removeFromSuperview()
            backLUTView?.removeFromSuperview()
            frontLUTView = nil
            backLUTView = nil
            lastEffectiveRendererState = nil
            return
        }
        let state = "\(processingMode.rawValue)|\(item?.id ?? "none")|\(min(max(intensity, 0), 1))"
        if lastEffectiveRendererState != state {
            lastEffectiveRendererState = state
            CameraDiagnostics.shared.record("multicam_preview_effective_renderer", fields: [
                "requested_processing_mode": processingMode.rawValue,
                "effective_renderer": item == nil ? "software_passthrough" : "software_lut",
                "lut": item?.id ?? "none",
                "intensity": String(format: "%.3f", min(max(intensity, 0), 1))
            ])
        }
        if frontLUTView == nil {
            let view = LUTCameraPreviewView(frame: .zero)
            frontLayerView.installContentOverlay(view)
            frontLUTView = view
        }
        if backLUTView == nil {
            let view = LUTCameraPreviewView(frame: .zero)
            backLayerView.installContentOverlay(view)
            backLUTView = view
        }
        frontLUTView?.configure(
            sensorDriver: frontSensorDriver,
            item: item,
            intensity: intensity,
            usesVideoColorProfile: true,
            rotationAngle: resolvedPreviewRotation(for: .front),
            mirrored: frontSensorDriver.previewOrientationTargetSnapshot?.mirror ?? true,
            fillsBounds: Self.fillsPreviewBounds(
                for: .front,
                configuration: configuration,
                fillsAllPanes: fillsPreviewBounds
            )
        )
        backLUTView?.configure(
            sensorDriver: backSensorDriver,
            item: item,
            intensity: intensity,
            usesVideoColorProfile: true,
            rotationAngle: resolvedPreviewRotation(for: .back),
            fillsBounds: Self.fillsPreviewBounds(
                for: .back,
                configuration: configuration,
                fillsAllPanes: fillsPreviewBounds
            )
        )
    }

    static func softwarePreviewRequired(
        processingMode: MultiCamProcessingMode,
        hasLUT: Bool,
        horizonLockEnabled: Bool = false
    ) -> Bool {
        horizonLockEnabled || processingMode == .softwareAndHardware || hasLUT
    }

    static func fillsPreviewBounds(
        for pane: MultiCamPreviewPane,
        configuration: MultiCamPreviewConfiguration,
        fillsAllPanes: Bool
    ) -> Bool {
        fillsAllPanes
            || (configuration.mode == .pictureInPicture
                && configuration.mainPane.opposite == pane)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let frames = paneFrames(in: bounds)
        frontLayerView.frame = frames[.front] ?? .zero
        backLayerView.frame = frames[.back] ?? .zero
        // Horizon frames already contain the final crop. Creator fills its
        // tiled viewports; other modes fit the main image and fill the PiP mask.
        frontLayer.isHidden = horizonLockMode.isEnabled
        backLayer.isHidden = horizonLockMode.isEnabled
        frontLayer.frame = frontLayerView.bounds
        backLayer.frame = backLayerView.bounds
        let pipPane = presentationLayoutMode == .pictureInPicture ? configuration.mainPane.opposite : nil
        if pipPane != nil, let window {
            PiPScreenCaptureSurfaceStore.shared.update(.init(
                rectInScreenPoints: convert(bounds, to: window),
                screenSizeInPoints: window.bounds.size, nativeScale: window.screen.nativeScale))
        } else { PiPScreenCaptureSurfaceStore.shared.update(nil) }
        frontLayerView.gridLayers = effectiveGridLayers(for: .front, pipPane: pipPane)
        backLayerView.gridLayers = effectiveGridLayers(for: .back, pipPane: pipPane)
        frontLayerView.gridPreset = effectiveGridPreset(for: .front, pipPane: pipPane)
        backLayerView.gridPreset = effectiveGridPreset(for: .back, pipPane: pipPane)
        frontLayer.videoGravity = Self.fillsPreviewBounds(
            for: .front,
            configuration: configuration,
            fillsAllPanes: fillsPreviewBounds
        ) ? .resizeAspectFill : .resizeAspect
        backLayer.videoGravity = Self.fillsPreviewBounds(
            for: .back,
            configuration: configuration,
            fillsAllPanes: fillsPreviewBounds
        ) ? .resizeAspectFill : .resizeAspect
        let circleScale: CGFloat = configuration.pipMask == .circle ? 1.12 : 1
        frontLayer.setAffineTransform(CGAffineTransform(
            scaleX: pipPane == .front ? circleScale : 1,
            y: pipPane == .front ? circleScale : 1
        ))
        backLayer.setAffineTransform(CGAffineTransform(
            scaleX: pipPane == .back ? circleScale : 1,
            y: pipPane == .back ? circleScale : 1
        ))
        frontLUTView?.transform = CGAffineTransform(
            scaleX: pipPane == .front && !horizonLockMode.isEnabled ? circleScale : 1,
            y: pipPane == .front && !horizonLockMode.isEnabled ? circleScale : 1
        )
        backLUTView?.transform = CGAffineTransform(
            scaleX: pipPane == .back && !horizonLockMode.isEnabled ? circleScale : 1,
            y: pipPane == .back && !horizonLockMode.isEnabled ? circleScale : 1
        )
        frontLayerView.layer.cornerRadius = presentationLayoutMode == .pictureInPicture
            && configuration.mainPane == .back ? pipCornerRadius(for: frontLayerView.bounds) : 0
        backLayerView.layer.cornerRadius = presentationLayoutMode == .pictureInPicture
            && configuration.mainPane == .front ? pipCornerRadius(for: backLayerView.bounds) : 0
        if presentationLayoutMode == .pictureInPicture {
            bringSubviewToFront(container(for: configuration.mainPane.opposite))
        }
        updateConnection(frontLayer, position: .front)
        updateConnection(backLayer, position: .back)
        if let pipPane {
            let pipFrame = frames[pipPane] ?? .zero
            let frontAngle = frontLayer.connection?.videoRotationAngle
            let backAngle = backLayer.connection?.videoRotationAngle
            let readback = "\(Int(rotationAngle)):\(Int(pipFrame.width))x\(Int(pipFrame.height)):\(frontAngle.map { Int($0) } ?? -1):\(backAngle.map { Int($0) } ?? -1)"
            if lastOrientationReadback != readback {
                lastOrientationReadback = readback
                CameraDiagnostics.shared.record("multicam_preview_orientation_readback", fields: [
                    "requested_angle": String(describing: rotationAngle),
                    "front_applied_angle": frontAngle.map { String(describing: $0) } ?? "none",
                    "back_applied_angle": backAngle.map { String(describing: $0) } ?? "none",
                    "front_coordinator_angle": rotationCoordinators[.front].map {
                        String(describing: $0.videoRotationAngleForHorizonLevelPreview)
                    } ?? "none",
                    "back_coordinator_angle": rotationCoordinators[.back].map {
                        String(describing: $0.videoRotationAngleForHorizonLevelPreview)
                    } ?? "none",
                    "front_coordinator_capture_angle": rotationCoordinators[.front].map {
                        String(describing: $0.videoRotationAngleForHorizonLevelCapture)
                    } ?? "none",
                    "back_coordinator_capture_angle": rotationCoordinators[.back].map {
                        String(describing: $0.videoRotationAngleForHorizonLevelCapture)
                    } ?? "none",
                    "front_sensor_target_angle": frontSensorDriver?.previewOrientationTargetSnapshot.map {
                        String(describing: $0.previewRotationDegrees)
                    } ?? "none",
                    "back_sensor_target_angle": backSensorDriver?.previewOrientationTargetSnapshot.map {
                        String(describing: $0.previewRotationDegrees)
                    } ?? "none",
                    "pip_pane": pipPane.rawValue,
                    "pip_frame": "\(Int(pipFrame.width))x\(Int(pipFrame.height))",
                    "pip_output_aspect": outputAspectRatio(for: pipPane).map { String(describing: $0) } ?? "none"
                ])
            }
        }
        frontLayerView.setFocusPoint(focusPoints[.front])
        backLayerView.setFocusPoint(focusPoints[.back])
        frontLayerView.isAccessibilityElement = true
        backLayerView.isAccessibilityElement = true
        frontLayerView.accessibilityLabel = "Front camera preview"
        backLayerView.accessibilityLabel = "Back camera preview"
        // FLTCRN1001: expose actual native pane bounds for corner validation.
        frontLayerView.accessibilityIdentifier = "shotguide.multicam.preview.front"
        backLayerView.accessibilityIdentifier = "shotguide.multicam.preview.back"
        frontLayerView.accessibilityValue = activePane == .front ? "Main" : "Secondary"
        backLayerView.accessibilityValue = activePane == .back ? "Main" : "Secondary"
        // PIPTST1004: XCTest's bounding-corner pinch can hit the overlaid
        // sensor menu. Expose the actual pane interior only in this UI test;
        // touches still go through the native pinch recognizer.
        if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestPiPGestures") {
            for pane in MultiCamPreviewPane.allCases {
                let frame = frames[pane] ?? .zero
                let target = pane == .front ? frontGestureTarget : backGestureTarget
                target.accessibilityIdentifier = "shotguide.multicam.preview.\(pane.rawValue).gesture"
                target.accessibilityLabel = "\(pane.rawValue) preview gesture area"
                target.accessibilityFrameInContainerSpace = frame.insetBy(
                    dx: frame.width * 0.2, dy: frame.height * 0.28
                )
            }
            accessibilityElements = [frontLayerView, backLayerView, frontGestureTarget, backGestureTarget]
        }
        if let customization, customization.enabled.contains("multi") {
            let frontFirst = customization.zIndex("front", key: "multi") > customization.zIndex("back", key: "multi")
            bringSubviewToFront(container(for: frontFirst ? .front : .back))
        }
        if automaticallyTilesPanes {
            let front = frames[.front] ?? .zero
            let back = frames[.back] ?? .zero
            let readback = "\(presentationLayoutMode.rawValue)|\(configuration.mode.rawValue)|\(bounds)|\(front)|\(back)|\(horizonLockMode.rawValue)|\(fillsPreviewBounds)"
            if lastLayoutReadback != readback {
                lastLayoutReadback = readback
                CameraDiagnostics.shared.record("multicam_preview_layout_readback", fields: [
                    "automatically_tiles": "true",
                    "capture_layout": configuration.mode.rawValue,
                    "presentation_layout": presentationLayoutMode.rawValue,
                    "canvas": String(describing: bounds),
                    "front_frame": String(describing: front),
                    "back_frame": String(describing: back),
                    "fills_all_panes": String(fillsPreviewBounds),
                    "horizon_lock": horizonLockMode.rawValue
                ])
            }
        } else {
            lastLayoutReadback = nil
        }
        onPaneFramesChanged?(frames)
    }

    private lazy var frontLayerView = PreviewLayerContainer(layer: frontLayer)
    private lazy var backLayerView = PreviewLayerContainer(layer: backLayer)
    private lazy var frontGestureTarget = UIAccessibilityElement(accessibilityContainer: self)
    private lazy var backGestureTarget = UIAccessibilityElement(accessibilityContainer: self)

    private func container(for pane: MultiCamPreviewPane) -> PreviewLayerContainer {
        pane == .front ? frontLayerView : backLayerView
    }

    private func effectiveGridPreset(
        for pane: MultiCamPreviewPane,
        pipPane: MultiCamPreviewPane?
    ) -> CameraGridPreset {
        let preset = pane == .front
            ? configuration.resolvedFrontGridPreset
            : configuration.resolvedBackGridPreset
        guard preset.isVisible,
              pane == pipPane,
              configuration.pipMask == .circle else { return preset }
        return .centerCross
    }

    private func effectiveGridLayers(
        for pane: MultiCamPreviewPane,
        pipPane: MultiCamPreviewPane?
    ) -> [CameraGridLayer] {
        guard pane == pipPane,
              configuration.pipMask == .circle,
              let layer = configuredGridLayers.first else { return configuredGridLayers }
        return [CameraGridLayer(
            id: layer.id,
            preset: .centerCross,
            strokeStyle: layer.strokeStyle,
            isVisible: layer.isVisible
        )]
    }

    private func setupGestures() {
        isUserInteractionEnabled = true
        addGestureRecognizer(paneTapRecognizer)
        addGestureRecognizer(pipPanRecognizer)
        addGestureRecognizer(pipPinchRecognizer)
        pipPanRecognizer.delegate = self
        pipPinchRecognizer.delegate = self
    }

    private func paneFrames(in bounds: CGRect) -> [MultiCamPreviewPane: CGRect] {
        guard !bounds.isEmpty else { return [.front: .zero, .back: .zero] }
        if let customization, customization.enabled.contains("multi") {
            return Dictionary(uniqueKeysWithValues: [MultiCamPreviewPane.front, .back].enumerated().map { index, pane in
                let fallback = CGRect(x: bounds.width * CGFloat(index) * 0.35, y: bounds.height * CGFloat(index) * 0.25,
                                      width: bounds.width * 0.65, height: bounds.height * 0.65)
                return (pane, customization.frame(pane.rawValue, key: "multi", fallback: fallback,
                    bounds: bounds, aspect: outputAspectRatio(for: pane) ?? 9.0 / 16.0))
            })
        }
        switch presentationLayoutMode {
        case .pictureInPicture:
            let mainFrame = bounds
            let pipFrame = configuration.pipRect.resolvedPiP(
                in: bounds,
                mask: configuration.pipMask ?? .roundedRectangle,
                outputAspectRatio: outputAspectRatio(for: configuration.mainPane.opposite),
                referenceCanvasAspectRatio: configuration.pipReferenceCanvasAspectRatio
            )
            return [
                configuration.mainPane: mainFrame,
                configuration.mainPane.opposite: pipFrame
            ]
        case .speaker:
            return splitFrames(in: bounds, mainFraction: 0.70)
        case .equalSplit:
            return splitFrames(in: bounds, mainFraction: 0.50)
        }
    }

    private func outputAspectRatio(for pane: MultiCamPreviewPane) -> CGFloat? {
        let size: CGSize?
        switch pane {
        case .front:
            size = frontOutputSize
        case .back:
            size = backOutputSize
        }
        // ROTAUT1005: these are logical output-format dimensions. A sensor's
        // mounting angle (for example iPhone 18 front portrait = native 0°)
        // must not flip the PIP aspect relative to the saved upright output.
        let outputRotation = pane == .front ? frontOutputRotation : backOutputRotation
        return MultiCamPreviewNormalizedRect.rotatedOutputAspectRatio(
            sourceSize: size,
            rotationAngle: outputRotation ?? rotationAngle
        )
    }

    private func resolvedPreviewRotation(for position: AVCaptureDevice.Position) -> CGFloat {
        let driver = position == .front ? frontSensorDriver : backSensorDriver
        let explicitOutputRotation = position == .front ? frontOutputRotation : backOutputRotation
        let sensorAngle = driver?.previewOrientationTargetSnapshot.map {
            CGFloat($0.previewRotationDegrees)
        }
        let coordinatorAngle = rotationCoordinators[position]?.videoRotationAngleForHorizonLevelCapture
        // ROTAUT1005: the service already resolved Auto/manual for this
        // physical sensor. Raw menu angles must not override its mounting map.
        return sensorAngle
            ?? explicitOutputRotation
            ?? (usesHorizonLevelRotation ? coordinatorAngle : nil)
            ?? rotationAngle
    }

    private func splitFrames(in bounds: CGRect, mainFraction: CGFloat) -> [MultiCamPreviewPane: CGRect] {
        let frames = DualPreviewTilingGeometry.frames(
            in: bounds, mainFraction: mainFraction, spacing: configuration.paneSpacing
        )
        return [configuration.mainPane: frames.main, configuration.mainPane.opposite: frames.secondary]
    }

    private func pipCornerRadius(for bounds: CGRect) -> CGFloat {
        configuration.pipMask == .circle
            ? min(bounds.width, bounds.height) / 2
            : configuration.pipCornerRadius
    }

    func setFocusPoint(_ point: CGPoint?, for pane: MultiCamPreviewPane) {
        if let point {
            focusPoints[pane] = CGPoint(
                x: min(max(point.x, 0), 1),
                y: min(max(point.y, 0), 1)
            )
        } else {
            focusPoints.removeValue(forKey: pane)
        }
        setNeedsLayout()
    }

    func focusPoint(for pane: MultiCamPreviewPane) -> CGPoint? {
        focusPoints[pane]
    }

    func setActivePane(_ pane: MultiCamPreviewPane) {
        guard activePane != pane else { return }
        activePane = pane
        setNeedsLayout()
        onActivePaneChanged?(pane)
    }

    func swapPanes() {
        var updated = configuration
        updated.mainPane = updated.mainPane.opposite
        configuration = updated
        setActivePane(updated.mainPane)
        onConfigurationChanged?(updated)
        setNeedsLayout()
    }

    @objc private func handlePaneTap(_ recognizer: UITapGestureRecognizer) {
        let location = recognizer.location(in: self)
        let frames = paneFrames(in: bounds)
        let pane: MultiCamPreviewPane?
        if let customization, customization.enabled.contains("multi") {
            guard !customization.editing else { return }
            pane = [MultiCamPreviewPane.front, .back].sorted {
                customization.zIndex($0.rawValue, key: "multi") > customization.zIndex($1.rawValue, key: "multi")
            }.first { frames[$0]?.contains(location) == true }
        } else if presentationLayoutMode == .pictureInPicture,
           frames[configuration.mainPane.opposite]?.contains(location) == true {
            pane = pipContains(location) ? configuration.mainPane.opposite : configuration.mainPane
        } else if frames[configuration.mainPane]?.contains(location) == true {
            pane = configuration.mainPane
        } else {
            pane = frames.first(where: { $0.value.contains(location) })?.key
        }
        guard let pane else { return }
        setActivePane(pane)
        let paneView = container(for: pane)
        let localPoint = convert(location, to: paneView)
        let layer = pane == .front ? frontLayer : backLayer
        let videoRect = layer.layerRectConverted(
            fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1)
        )
        guard paneView.bounds.width > 0,
              paneView.bounds.height > 0,
              videoRect.contains(localPoint) else { return }
        setFocusPoint(
            CGPoint(
                x: localPoint.x / paneView.bounds.width,
                y: localPoint.y / paneView.bounds.height
            ),
            for: pane
        )
        onFocusRequested?(pane, layer.captureDevicePointConverted(fromLayerPoint: localPoint))
    }

    @objc private func handlePiPPan(_ recognizer: UIPanGestureRecognizer) {
        guard presentationLayoutMode == .pictureInPicture else { return }
        let pipPane = configuration.mainPane.opposite
        switch recognizer.state {
        case .began:
            guard bounds.width > 0, bounds.height > 0 else { return }
            pipPanStartRect = configuration.pipRect.resizedPiP(
                in: bounds, scale: 1, mask: configuration.pipMask ?? .roundedRectangle,
                outputAspectRatio: outputAspectRatio(for: pipPane),
                referenceCanvasAspectRatio: configuration.pipReferenceCanvasAspectRatio)
            if let start = pipPanStartRect { configuration.pipRect = start }
            configuration.pipReferenceCanvasAspectRatio = bounds.width / bounds.height
        case .changed:
            guard let start = pipPanStartRect, bounds.width > 0, bounds.height > 0 else { return }
            let translation = recognizer.translation(in: self)
            var updated = configuration
            // PIPMAX1003: simultaneous pan must not overwrite the pinch's current size.
            let width = configuration.pipRect.width
            let height = configuration.pipRect.height
            updated.pipRect = MultiCamPreviewNormalizedRect(
                x: start.x + start.width / 2 + translation.x / bounds.width - width / 2,
                y: start.y + start.height / 2 + translation.y / bounds.height - height / 2,
                width: width,
                height: height
            ).clamped(minimumSize: .zero)
            configuration = updated
            setNeedsLayout()
            onConfigurationChanged?(updated)
        case .ended, .cancelled, .failed:
            pipPanStartRect = nil
        default:
            break
        }
        if recognizer.state == .began || recognizer.state == .changed {
            setActivePane(pipPane)
        }
    }

    @objc private func handlePiPPinch(_ recognizer: UIPinchGestureRecognizer) {
        guard presentationLayoutMode == .pictureInPicture else { return }
        switch recognizer.state {
        case .began:
            guard bounds.width > 0, bounds.height > 0 else { return }
            pipPinchStartRect = configuration.pipRect.resizedPiP(
                in: bounds, scale: 1, mask: configuration.pipMask ?? .roundedRectangle,
                outputAspectRatio: outputAspectRatio(for: configuration.mainPane.opposite),
                referenceCanvasAspectRatio: configuration.pipReferenceCanvasAspectRatio)
        case .changed:
            guard let start = pipPinchStartRect else { return }
            var updated = configuration
            // PIPMAX1003: the visible mask reaches the first canvas edge without changing aspect.
            updated.pipRect = start.resizedPiP(
                in: bounds, scale: recognizer.scale,
                mask: configuration.pipMask ?? .roundedRectangle,
                outputAspectRatio: outputAspectRatio(for: configuration.mainPane.opposite)
            )
            updated.pipReferenceCanvasAspectRatio = bounds.width / bounds.height
            configuration = updated
            setNeedsLayout()
            onConfigurationChanged?(updated)
        case .ended, .cancelled, .failed:
            pipPinchStartRect = nil
        default:
            break
        }
    }

    private func pipContains(_ point: CGPoint) -> Bool {
        guard let frame = paneFrames(in: bounds)[configuration.mainPane.opposite],
              frame.contains(point) else { return false }
        guard configuration.pipMask == .circle else { return true }
        let radius = min(frame.width, frame.height) / 2
        guard radius > 0 else { return false }
        let dx = point.x - frame.midX
        let dy = point.y - frame.midY
        return (dx * dx) + (dy * dy) <= radius * radius
    }

    private func setupLayers() {
        backgroundColor = .black
        addSubview(backLayerView)
        addSubview(frontLayerView)
        frontLayerView.backgroundColor = .black
        backLayerView.backgroundColor = .black
    }

    private func disconnectPreviewLayers() {
        previewConnectionGeneration = nil
        previewConnectionCaptureGeneration = nil
        let previousTask = previewConnectionTask
        previewConnectionTask = nil
        let previousAttachmentID = previewConnectionAttachmentID
        previewConnectionAttachmentID = nil
        previousTask?.cancel()
        guard let captureSessionCoordinator,
              previousTask != nil || previousAttachmentID != nil else { return }
        Task { @MainActor [previewService, captureSessionCoordinator] in
            await previousTask?.value
            guard let previousAttachmentID else { return }
            await Self.detachPreviewAttachment(
                previousAttachmentID,
                service: previewService,
                coordinator: captureSessionCoordinator
            )
        }
    }

    private static func detachPreviewAttachment(
        _ attachmentID: UUID,
        service: MultiCamCaptureService,
        coordinator: CaptureSessionCoordinator
    ) async {
        let snapshot = await coordinator.snapshot()
        guard let plan = snapshot.plan,
              plan.signature.family == .multiCam else { return }
        _ = try? await coordinator.performGraphOperation(
            expectedFamily: .multiCam,
            generation: plan.generation
        ) { lease in
            try await lease.checkpoint()
            await service.detachPreviewConnections(attachmentID: attachmentID)
        }
    }

    func disconnect() {
        disconnectPreviewLayers()
        frontPerformancePreviewObservation = nil
        backPerformancePreviewObservation = nil
        CameraPerformanceProbe.shared.setPreviewing(false, route: "multicam.front")
        CameraPerformanceProbe.shared.setPreviewing(false, route: "multicam.back")
        invalidateRotationCoordinators()
        bindSensorDrivers(front: nil, back: nil)
        frontLUTView?.disconnect()
        backLUTView?.disconnect()
        frontLUTView?.removeFromSuperview()
        backLUTView?.removeFromSuperview()
        frontLUTView = nil
        backLUTView = nil
        session = nil
        previewConnectionStates.removeAll()
    }

    private func bindSensorDrivers(
        front: CameraSensorDriver?,
        back: CameraSensorDriver?
    ) {
        if frontSensorDriver !== front {
            if let frontOrientationObserverID {
                frontSensorDriver?.removePreviewOrientationObserver(frontOrientationObserverID)
            }
            frontSensorDriver = front
            frontOrientationObserverID = nil
            if let front {
                let id = UUID()
                frontOrientationObserverID = id
                front.addPreviewOrientationObserver(id) { [weak self] in
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.updateConnection(self.frontLayer, position: .front)
                        self.setNeedsLayout()
                    }
                }
            }
        }
        if backSensorDriver !== back {
            if let backOrientationObserverID {
                backSensorDriver?.removePreviewOrientationObserver(backOrientationObserverID)
            }
            backSensorDriver = back
            backOrientationObserverID = nil
            if let back {
                let id = UUID()
                backOrientationObserverID = id
                back.addPreviewOrientationObserver(id) { [weak self] in
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.updateConnection(self.backLayer, position: .back)
                        self.setNeedsLayout()
                    }
                }
            }
        }
    }

    private func reportPreviewConnection(
        _ state: PreviewConnectionState,
        position: AVCaptureDevice.Position,
        session: AVCaptureMultiCamSession,
        graphGeneration: Int,
        elapsedMilliseconds: Double? = nil
    ) {
        guard previewConnectionStates[position] != state else { return }
        previewConnectionStates[position] = state
        let event = switch state {
        case .cannotAdd: "multicam_preview_connection_failed"
        case .connected: "multicam_preview_connection_added"
        }
        let previewLayer = position == .front ? frontLayer : backLayer
        var fields: [String: String] = [
            "position": position == .front ? "front" : "back",
            "graph_generation": String(graphGeneration),
            "session_running": String(session.isRunning),
            "input_count": String(session.inputs.count),
            "connection_count": String(session.connections.count),
            "layer_has_session": String(previewLayer.session === session),
            "layer_is_previewing": String(previewLayer.isPreviewing),
            "connection_available": String(previewLayer.connection != nil),
            "connection_enabled": String(previewLayer.connection?.isEnabled ?? false),
            "layer_bounds": "\(Int(previewLayer.bounds.width.rounded()))x"
                + "\(Int(previewLayer.bounds.height.rounded()))"
        ]
        if let elapsedMilliseconds {
            fields["elapsed_milliseconds"] = String(format: "%.3f", elapsedMilliseconds)
        }
        CameraDiagnostics.shared.record(event, fields: fields)
    }

    private func updateConnection(
        _ layer: AVCaptureVideoPreviewLayer,
        position: AVCaptureDevice.Position
    ) {
        guard let connection = layer.connection else { return }
        let driver = position == .front ? frontSensorDriver : backSensorDriver
        let resolvedAngle = resolvedPreviewRotation(for: position)
        let resolvedMirroring = driver?.previewOrientationTargetSnapshot?.mirror
            ?? driver?.orientationResolutionSnapshot?.mirror
            ?? (position == .front)
        if connection.isVideoRotationAngleSupported(resolvedAngle) {
            connection.videoRotationAngle = resolvedAngle
        }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = resolvedMirroring
        }
        guard !connection.isVideoRotationAngleSupported(resolvedAngle) else { return }
        let fallbackAngle: CGFloat = bounds.height > bounds.width ? 90 : 0
        guard connection.isVideoRotationAngleSupported(fallbackAngle) else {
            CameraDiagnostics.shared.record("multicam_preview_rotation_unsupported", fields: [
                "requested_angle": String(describing: resolvedAngle),
                "fallback_angle": String(describing: fallbackAngle),
                "preview_width": String(describing: bounds.width),
                "preview_height": String(describing: bounds.height)
            ])
            return
        }
        connection.videoRotationAngle = fallbackAngle
        CameraDiagnostics.shared.record("multicam_preview_rotation_fallback", fields: [
            "requested_angle": String(describing: resolvedAngle),
            "applied_angle": String(describing: fallbackAngle),
            "preview_width": String(describing: bounds.width),
            "preview_height": String(describing: bounds.height)
        ])
    }

    private func configureRotationCoordinator(
        device: AVCaptureDevice?,
        layer: AVCaptureVideoPreviewLayer,
        position: AVCaptureDevice.Position
    ) {
        guard let device else { return }
        if let current = rotationCoordinators[position],
           current.device === device {
            return
        }
        rotationObservations[position]?.invalidate()
        // The service's per-sensor target remains the source of truth. This
        // coordinator is only a fallback before that target is available.
        let coordinator = AVCaptureDevice.RotationCoordinator(
            device: device,
            previewLayer: nil
        )
        rotationCoordinators[position] = coordinator
        rotationObservations[position] = coordinator.observe(
            \.videoRotationAngleForHorizonLevelCapture,
            options: [.initial, .new]
        ) { [weak self, weak layer] _, _ in
            guard let self, let layer else { return }
            self.updateConnection(layer, position: position)
            self.setNeedsLayout()
        }
    }

    private func invalidateRotationCoordinators() {
        rotationObservations.values.forEach { $0.invalidate() }
        rotationObservations.removeAll(keepingCapacity: false)
        rotationCoordinators.removeAll(keepingCapacity: false)
    }

    private final class PreviewLayerContainer: UIView {
        private let photoLayer = CALayer()
        private let gridLayer = CAShapeLayer()
        private let overlayLayer = CAShapeLayer()
        private let focusLayer = CAShapeLayer()
        private weak var contentOverlay: UIView?
        var gridPreset = CameraGridPreset.off {
            didSet {
                gridLayer.isHidden = gridLayers.isEmpty && !gridPreset.isVisible
                if gridLayer.isHidden { gridLayer.path = nil }
                setNeedsLayout()
                layoutIfNeeded()
            }
        }
        var gridLayers: [CameraGridLayer] = [] {
            didSet {
                gridLayer.isHidden = gridLayers.isEmpty && !gridPreset.isVisible
                if gridLayer.isHidden { gridLayer.path = nil }
                setNeedsLayout()
                layoutIfNeeded()
            }
        }
        var overlayDocument: OverlayVectorDocument? {
            didSet {
                overlayLayer.isHidden = overlayDocument?.isEmpty != false
                if overlayLayer.isHidden { overlayLayer.path = nil }
                setNeedsLayout()
                layoutIfNeeded()
            }
        }
        var overlayPhoto: CGImage? {
            didSet {
                photoLayer.contents = overlayPhoto
                photoLayer.isHidden = overlayPhoto == nil
                setNeedsLayout()
            }
        }

        init(layer: AVCaptureVideoPreviewLayer) {
            super.init(frame: .zero)
            self.layer.addSublayer(layer)
            photoLayer.contentsGravity = .resizeAspect
            photoLayer.opacity = Float(CameraFramingOverlay.overlayPhotoOpacity)
            photoLayer.isHidden = true
            self.layer.addSublayer(photoLayer)
            gridLayer.fillColor = UIColor.clear.cgColor
            applyGridStrokeStyle(gridLayer)
            gridLayer.isHidden = true
            self.layer.addSublayer(gridLayer)
            overlayLayer.fillColor = UIColor.clear.cgColor
            overlayLayer.isHidden = true
            self.layer.addSublayer(overlayLayer)
            focusLayer.fillColor = UIColor.clear.cgColor
            focusLayer.strokeColor = UIColor.systemYellow.cgColor
            focusLayer.lineWidth = 1.5
            focusLayer.isHidden = true
            self.layer.addSublayer(focusLayer)
            clipsToBounds = true
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            layer.sublayers?.first?.frame = bounds
            contentOverlay?.frame = bounds
            photoLayer.frame = bounds
            gridLayer.frame = bounds
            gridLayer.path = gridLayers.isEmpty
                ? cameraGridBezierPath(
                    gridPreset.isVisible
                        ? [CameraGridLayer(id: "legacy-grid", preset: gridPreset)]
                        : [],
                    in: bounds.size
                ).cgPath
                : cameraGridBezierPath(gridLayers, in: bounds.size).cgPath
            gridLayer.isHidden = gridLayer.path == nil || (gridLayers.isEmpty && !gridPreset.isVisible)
            if let gridStyle = gridLayers.first?.strokeStyle {
                applyGridStrokeStyle(gridLayer, style: gridStyle)
            } else {
                applyGridStrokeStyle(gridLayer)
            }
            overlayLayer.frame = bounds
            applyOverlayDocument(overlayDocument, to: overlayLayer, in: bounds)
        }

        func installContentOverlay(_ overlay: UIView) {
            contentOverlay?.removeFromSuperview()
            contentOverlay = overlay
            addSubview(overlay)
            layer.addSublayer(photoLayer)
            layer.addSublayer(gridLayer)
            layer.addSublayer(overlayLayer)
            layer.addSublayer(focusLayer)
            setNeedsLayout()
        }

        func setFocusPoint(_ normalizedPoint: CGPoint?) {
            guard let normalizedPoint, !bounds.isEmpty else {
                focusLayer.isHidden = true
                return
            }
            focusLayer.isHidden = false
            let point = CGPoint(
                x: bounds.width * min(max(normalizedPoint.x, 0), 1),
                y: bounds.height * min(max(normalizedPoint.y, 0), 1)
            )
            let size: CGFloat = min(42, max(24, min(bounds.width, bounds.height) * 0.12))
            focusLayer.frame = CGRect(
                x: point.x - size / 2,
                y: point.y - size / 2,
                width: size,
                height: size
            )
            focusLayer.path = UIBezierPath(roundedRect: focusLayer.bounds, cornerRadius: 3).cgPath
        }
    }
}

extension MultiCamPreviewView: UIGestureRecognizerDelegate {
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer === pipPanRecognizer && otherGestureRecognizer === pipPinchRecognizer
            || gestureRecognizer === pipPinchRecognizer && otherGestureRecognizer === pipPanRecognizer
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldReceive touch: UITouch
    ) -> Bool {
        guard presentationLayoutMode == .pictureInPicture else {
            return gestureRecognizer === paneTapRecognizer
        }
        if gestureRecognizer === pipPanRecognizer || gestureRecognizer === pipPinchRecognizer {
            if customization?.enabled.contains("multi") == true { return false }
            // PIPMAX1003: pinch can start at the mask's bounding corners, including a circle's clear corners.
            if gestureRecognizer === pipPinchRecognizer {
                return paneFrames(in: bounds)[configuration.mainPane.opposite]?
                    .contains(touch.location(in: self)) == true
            }
            return pipContains(touch.location(in: self))
        }
        return true
    }
}

extension CameraSensorDriver: DualAspectPreviewFrameSink {
    func receive(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        captureOutput(output, didOutput: sampleBuffer, from: connection)
    }
}
