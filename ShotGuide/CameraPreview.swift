@preconcurrency import AVFoundation
import AudioToolbox
import CameraContracts
import CameraPreviewKit
import CameraSessionRuntime
import DualAspectModeRuntime
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CameraOrientationResolution
import enum CameraCore.MultiPhotoFocusPointMapper
import struct CameraCore.OverlayVectorDocument
import enum CameraCore.HorizonLockMode
import enum CameraCore.HorizonLeveling
import enum CameraCore.PhotoHorizonPreviewPolicy
import Combine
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
import CameraQualityRender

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
    /// DPTMON1018A: Portrait depth readback for the on-screen monitor.
    let depthMonitor = DepthMonitorStore.shared
    private var depthMonitorLastPublishUptime: TimeInterval = 0
    private var depthMonitorFrameTimes: [TimeInterval] = []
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
    private var copyFrameRateCap: Double?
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
        // HWPATH-H4: the camera's drivers are built at launch; compile the photo kernels
        // now on a utility queue (once per process) instead of on the first photo.
        CameraGPUResources.shared?.warmUpKernelsInBackground { result in
            CameraDiagnostics.shared.record("gpu_kernel_warmup", fields: [
                "outcome": (try? result.get()).map { "ready_\($0)" } ?? "failed"
            ])
        }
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

    /// CPUOPT1030: Portrait processes at most this many frames per second, so copying more is wasted.
    func setFrameCopyRateCap(_ cap: Double?) {
        lock.lock()
        if copyFrameRateCap != cap {
            copyFrameRateCap = cap
            copyCadenceResolvedUptime = 0
            activeCopyCadence = nil
            nextEligibleCopyUptime = nil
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
        // HWPATH-H1: the copy stays for camera-owned frames because latestBuffer/recentBuffers and the
        // LUT (5), scope/zebra (2) and multicam display handlers keep the frame past this callback;
        // holding AVFoundation's few delivery buffers would starve its pool. Copy is one memcpy/plane.
        let pixelBuffer: CVPixelBuffer
        if appOwnedBuffer {
            pixelBuffer = sourceBuffer
        } else {
            let copyStart = CameraPerformanceProbe.enabled ? ProcessInfo.processInfo.systemUptime : nil
            let copied = LiteSignposts.frame("PreviewFrameCopy") { makeOwnedPixelBuffer(from: sourceBuffer) }
            if let copyStart {
                CameraPerformanceProbe.shared.recordLatency(.previewFrameCopy,
                    milliseconds: (ProcessInfo.processInfo.systemUptime - copyStart) * 1_000)
            }
            switch copied {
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
        ingestDepth(depthData, timestamp: timestamp)
    }

    /// FIX26-1028 (#13): the multi-photo session feeds the same monitor through this entry.
    func ingestDepth(_ depthData: AVDepthData, timestamp: CMTime) {
        let now = ProcessInfo.processInfo.systemUptime
        let interval = Self.depthNormalizationInterval(
            thermalState: ProcessInfo.processInfo.thermalState,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
        // DPTMON1018A: the monitor observes every delivery, even while video frame
        // delivery is off (native-only preview); the mask frame path keeps its gate.
        lock.lock()
        if depthMonitorFrameTimes.isEmpty {
            CameraDiagnostics.shared.record("depth_frame_first", fields: [
                "quality": depthData.depthDataQuality == .high ? "high" : "low",
                "type": String(depthData.depthDataType)
            ])
        }
        depthMonitorFrameTimes.append(now)
        depthMonitorFrameTimes.removeAll { now - $0 > 2 }
        let monitorRate = Double(depthMonitorFrameTimes.count) / 2
        let publishesMonitor = now - depthMonitorLastPublishUptime >= 0.25
        if publishesMonitor { depthMonitorLastPublishUptime = now }
        let deliversMaskFrame = frameDeliveryEnabled && now - lastDepthNormalizationUptime >= interval
        if deliversMaskFrame { lastDepthNormalizationUptime = now }
        let deliveryGeneration = frameDeliveryGeneration
        lock.unlock()
        guard publishesMonitor || deliversMaskFrame else { return }
        guard depthData.depthDataQuality == .high else {
            lock.lock()
            if deliversMaskFrame, frameDeliveryGeneration == deliveryGeneration {
                latestDepthFrame = nil
            }
            lock.unlock()
            if publishesMonitor {
                let map = depthData.depthDataMap
                depthMonitor.publish(DepthMonitorSnapshot(
                    image: nil, width: CVPixelBufferGetWidth(map), height: CVPixelBufferGetHeight(map),
                    quality: "low", minimumMeters: 0, medianMeters: 0, maximumMeters: 0,
                    framesPerSecond: monitorRate, updatedUptime: now))
            }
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
        if publishesMonitor {
            let range = DepthMonitorRenderer.metricRange(metricDepth.depthDataMap)
            depthMonitor.publish(DepthMonitorSnapshot(
                image: DepthMonitorRenderer.thumbnail(from: normalized),
                width: CVPixelBufferGetWidth(normalized), height: CVPixelBufferGetHeight(normalized),
                quality: "high", minimumMeters: range?.min ?? 0, medianMeters: range?.median ?? 0,
                maximumMeters: range?.max ?? 0, framesPerSecond: monitorRate, updatedUptime: now))
        }

        lock.lock()
        guard deliversMaskFrame, frameDeliveryEnabled, frameDeliveryGeneration == deliveryGeneration else {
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
        var resolved = CameraPreviewProcessingCadence.resolve(
            thermalState: processInfo.thermalState,
            lowPowerMode: processInfo.isLowPowerModeEnabled
        )
        if let copyFrameRateCap { resolved = resolved.limitingFramesPerSecond(copyFrameRateCap) }
        lastResolvedCopyCadence = resolved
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
                copyPlane(
                    from: sourceBase,
                    sourceBytesPerRow: CVPixelBufferGetBytesPerRowOfPlane(source, plane),
                    sourceHeight: CVPixelBufferGetHeightOfPlane(source, plane),
                    to: destinationBase,
                    destinationBytesPerRow: CVPixelBufferGetBytesPerRowOfPlane(destination, plane),
                    destinationHeight: CVPixelBufferGetHeightOfPlane(destination, plane)
                )
            }
        } else {
            guard let sourceBase = CVPixelBufferGetBaseAddress(source),
                  let destinationBase = CVPixelBufferGetBaseAddress(destination) else {
                return false
            }
            copyPlane(
                from: sourceBase,
                sourceBytesPerRow: CVPixelBufferGetBytesPerRow(source),
                sourceHeight: CVPixelBufferGetHeight(source),
                to: destinationBase,
                destinationBytesPerRow: CVPixelBufferGetBytesPerRow(destination),
                destinationHeight: CVPixelBufferGetHeight(destination)
            )
        }
        CVBufferPropagateAttachments(source, destination)
        return true
    }

    /// HWPATH-H1: one memcpy per plane when the strides match (same-format IOSurface pool);
    /// otherwise the previous row loop. Strides are read once, not per row.
    private static func copyPlane(
        from sourceBase: UnsafeMutableRawPointer,
        sourceBytesPerRow: Int,
        sourceHeight: Int,
        to destinationBase: UnsafeMutableRawPointer,
        destinationBytesPerRow: Int,
        destinationHeight: Int
    ) {
        let rowBytes = min(sourceBytesPerRow, destinationBytesPerRow)
        let height = min(sourceHeight, destinationHeight)
        guard height > 0, rowBytes > 0 else { return }
        if sourceBytesPerRow == destinationBytesPerRow {
            destinationBase.copyMemory(from: sourceBase, byteCount: height * rowBytes)
            return
        }
        for row in 0..<height {
            destinationBase.advanced(by: row * destinationBytesPerRow)
                .copyMemory(from: sourceBase.advanced(by: row * sourceBytesPerRow), byteCount: rowBytes)
        }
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
        maximumDeltaSeconds: Double? = nil
    ) -> DepthFrame? {
        lock.lock()
        let frame = latestDepthFrame
        lock.unlock()
        // DEPTHFRESH1030: depth is refreshed every 0.15 s nominal but 0.3–0.8 s when warm, so a
        // fixed 0.25 s window dropped every frame on a warm phone ("no depth"). The window now
        // follows the same thermal interval that paces depth delivery.
        let window = maximumDeltaSeconds ?? max(0.25, 2.5 * Self.depthNormalizationInterval(
            thermalState: ProcessInfo.processInfo.thermalState,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        ))
        guard let frame,
              Self.depthTimestampIsFresh(
                videoTimestamp: videoTimestamp,
                depthTimestamp: frame.timestamp,
                maximumDeltaSeconds: window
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
    /// DAPANE1107: the phone is held sideways on the fixed portrait canvas.
    let landscapeCanvas: Bool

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
        onFocusRequested: ((DualAspectPreviewPane, CGPoint) -> Void)? = nil,
        landscapeCanvas: Bool = false
    ) {
        self.landscapeCanvas = landscapeCanvas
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
        apply(to: view)
        return view
    }

    func updateUIView(_ uiView: DualAspectPreviewView, context: Context) {
        apply(to: uiView)
        uiView.setNeedsLayout()
    }

    /// REVTOP1027: make and update push the same state, so they share one body.
    private func apply(to view: DualAspectPreviewView) {
        view.customization = customization
        view.onConfigurationChanged = onConfigurationChanged
        view.onLayoutChanged = onLayoutChanged
        view.onFocusRequested = onFocusRequested
        view.landscapeCanvas = landscapeCanvas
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
    }

    static func dismantleUIView(_ uiView: DualAspectPreviewView, coordinator: ()) {
        uiView.disconnect()
    }
}

final class DualAspectPreviewView: UIView {
    var customization: CameraPreviewCustomization?
    /// DAPANE1107 (user: held sideways, the Vertical box looked wide while the saved file is 9:16): the
    /// screen keeps a portrait canvas and only the controls turn, so with the phone sideways each box takes
    /// the other canvas shape. The Vertical box then looks tall and the Horizontal box wide, like the files.
    var landscapeCanvas = false {
        didSet { if oldValue != landscapeCanvas { setNeedsLayout() } }
    }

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
        verticalPane.ratio = landscapeCanvas ? 16.0 / 9.0 : 9.0 / 16.0
        horizontalPane.ratio = landscapeCanvas ? 9.0 / 16.0 : 16.0 / 9.0
        let resolved = DualAspectPreviewLayout.resolve(
            in: bounds, sharedSensor: usesSharedSensor && !usesRecordingFixedAspect,
            verticalPaneFirst: landscapeCanvas ? !configuration.verticalPaneFirst : configuration.verticalPaneFirst,
            sourceSize: sharedSourceSize,
            verticalCenter: CGPoint(x: configuration.verticalCenter.x, y: configuration.verticalCenter.y),
            horizontalCenter: configuration.appliedHorizontalCenter.point
        )
        // Sideways, the Vertical box takes the short slot the resolver sizes for a wide image.
        let layout = landscapeCanvas
            ? DualAspectPreviewLayout(verticalFrame: resolved.horizontalFrame,
                                      horizontalFrame: resolved.verticalFrame,
                                      sourceFrame: resolved.sourceFrame)
            : resolved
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
            // HWPATH-H3: shared device and realtime context; the command queue stays per renderer.
            let device = CameraGPUResources.shared?.device
            self.device = device
            context = device.map { _ in CameraGPUResources.context(.realtime) }
            commandQueue = CameraGPUResources.shared?.makeCommandQueue(label: "MultiCamPanePreview")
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
            let renderStart = CameraPerformanceProbe.enabled ? ProcessInfo.processInfo.systemUptime : nil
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
            if let renderStart {
                CameraPerformanceProbe.shared.observePresentation(of: drawable, inputUptime: renderStart,
                    stage: .dualPreviewRenderToPresentation)
                commandBuffer.addCompletedHandler { completed in
                    guard completed.status == .completed, completed.gpuEndTime > completed.gpuStartTime else { return }
                    CameraPerformanceProbe.shared.recordLatency(.dualPreviewGPU,
                        milliseconds: (completed.gpuEndTime - completed.gpuStartTime) * 1_000)
                }
            }
            let destination = CGRect(origin: .zero, size: view.drawableSize)
            let filtered: CIImage
            if let lutItem {
                // LITE1103: the look renders at the size on screen, as in `LUTCameraPreviewView`.
                let shrink = max(destination.width / max(source.extent.width, 1), destination.height / max(source.extent.height, 1))
                let sized = shrink < 0.98 && CameraLUTFinish.finish(forIdentifier: lutItem.id)?.stylize == nil
                    ? source.transformed(by: CGAffineTransform(scaleX: shrink, y: shrink)) : source
                guard let image = CameraLUTRenderer.filteredImage(
                    sized,
                    item: lutItem,
                    intensity: lutIntensity,
                    colorContract: colorPlan.colorContract,
                    preparedCubeData: preparedLUTCube,
                    recipeTable: .whenReady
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
        var ratio: CGFloat {
            didSet { if oldValue != ratio { setNeedsLayout() } }
        }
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

        /// Where the rendered picture sits in `contentView`: the whole of it, or fitted inside it (black bars) when the
        /// full view is shown or the frame is turned for presentation.
        private func pictureFrame(renderRect: CGRect, presentationRotationDegrees: CGFloat?) -> CGRect {
            guard sourceFraming == .fullView || presentationRotationDegrees != nil else { return contentView.bounds }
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
            return CGRect(
                x: (contentView.bounds.width - fittedSize.width) / 2,
                y: (contentView.bounds.height - fittedSize.height) / 2,
                width: fittedSize.width,
                height: fittedSize.height
            )
        }

        /// GRIDNIGHT1112 (user: the grid left the picture in Landscape on Top held upright): the picture as last drawn,
        /// so the grid, overlay and overlay photo sit on it rather than on the whole pane with its black bars.
        private var visiblePictureFrame: CGRect {
            stateLock.lock()
            let image = latestImage
            let rotation = latestPresentationRotationDegrees
            stateLock.unlock()
            guard let image, contentView.bounds.width > 0, contentView.bounds.height > 0 else { return contentView.bounds }
            let source = image.extent.integral.standardized
            guard source.width > 0, source.height > 0 else { return contentView.bounds }
            let renderRect = DualAspectVideoProcessor.framedCropRect(
                source: source, targetRatio: ratio, center: cropCenter.point, framing: sourceFraming)
            let frame = pictureFrame(renderRect: renderRect, presentationRotationDegrees: rotation)
            return frame.width > 1 && frame.height > 1 ? frame : contentView.bounds
        }
        private var laidOutPictureFrame = CGRect.null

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
            let picture = visiblePictureFrame
            laidOutPictureFrame = picture
            photoLayer.frame = picture
            gridLayer.frame = picture
            gridLayer.path = cameraGridBezierPath(
                gridLayers,
                in: picture.size
            ).cgPath
            // A pane with no picture yet (a lens not chosen, the first frame not in) shows no grid on its black.
            stateLock.lock()
            let hasPicture = latestImage != nil
            stateLock.unlock()
            gridLayer.isHidden = gridLayers.isEmpty || !hasPicture
            overlayLayer.opacity = hasPicture ? 1 : 0
            if let gridStyle = gridLayers.first?.displayStrokeStyle {
                applyGridStrokeStyle(gridLayer, style: gridStyle)
            }
            overlayLayer.frame = picture
            overlayLayer.masksToBounds = true
            let local = CGRect(origin: .zero, size: picture.size)
            // OVLPROP1112: a pane keeps the overlay's own proportions.
            applyOverlayDocument(
                overlayDocument,
                to: overlayLayer,
                in: overlayDocument.map {
                    CameraFramingOverlay.proportionalOverlayRect(for: $0, in: local)
                } ?? local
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
            // GRIDNIGHT1112: the picture's place follows the frame size and turn; move the grid with it.
            if visiblePictureFrame != laidOutPictureFrame || gridLayer.isHidden != gridLayers.isEmpty { setNeedsLayout() }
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
            let imageFrame = pictureFrame(renderRect: renderRect, presentationRotationDegrees: presentationRotationDegrees)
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


/// Preview-only compositor for a configured AVCaptureMultiCamSession. The
/// service owns all capture graph mutations; this view lays out the two previews.
struct MultiCamPreview: UIViewRepresentable {
    @EnvironmentObject private var customization: CameraPreviewCustomization
    /// HZPREV1031: with Horizon on the panes show the whole sensor frame; this rotates each one to level.
    var horizonLevelMonitor: HorizonPreviewRoll?
    /// nil = Auto fit (the crop follows the tilt).
    var horizonLevelFixedCropRadians: Double?

    var horizonLevelCropped = false

    func levelingPreview(monitor: HorizonPreviewRoll, fixedCropRadians: Double?, cropped: Bool) -> MultiCamPreview {
        var copy = self
        copy.horizonLevelMonitor = monitor
        copy.horizonLevelFixedCropRadians = fixedCropRadians
        copy.horizonLevelCropped = cropped
        return copy
    }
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
    let fixedCanvasPreviewRotation: CGFloat?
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
    let onVideoFramesChanged: (([MultiCamPreviewPane: CGRect]) -> Void)?
    let freePiPLayout: MultiCamFreePiPLayout?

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
        fixedCanvasPreviewRotation: CGFloat? = nil,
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
        onPaneFramesChanged: (([MultiCamPreviewPane: CGRect]) -> Void)? = nil,
        onVideoFramesChanged: (([MultiCamPreviewPane: CGRect]) -> Void)? = nil,
        freePiPLayout: MultiCamFreePiPLayout? = nil
    ) {
        self.freePiPLayout = freePiPLayout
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
        self.fixedCanvasPreviewRotation = fixedCanvasPreviewRotation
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
        self.onVideoFramesChanged = onVideoFramesChanged
    }

    func makeUIView(context: Context) -> MultiCamPreviewView {
        let view = MultiCamPreviewView(frame: .zero, previewService: previewService)
        apply(to: view)
        return view
    }

    func updateUIView(_ uiView: MultiCamPreviewView, context: Context) {
        apply(to: uiView)
        uiView.setNeedsLayout()
    }

    /// REVTOP1027: make and update push the same state, so they share one body.
    private func apply(to view: MultiCamPreviewView) {
        view.onActivePaneChanged = onActivePaneChanged
        view.customization = allowsCustomization ? customization : nil
        view.onConfigurationChanged = onConfigurationChanged
        view.onFocusRequested = onFocusRequested
        view.onPaneFramesChanged = onPaneFramesChanged
        view.onVideoFramesChanged = onVideoFramesChanged
        view.freePiPScreenLayout = freePiPLayout
        view.horizonLevelFixedCropRadians = horizonLevelFixedCropRadians
        view.horizonLevelCropped = horizonLevelCropped
        view.horizonLevelMonitor = horizonLevelMonitor
        view.configure(
            session: session,
            captureSessionCoordinator: captureSessionCoordinator,
            captureGeneration: captureGeneration,
            graphGeneration: graphGeneration,
            attachesPreviewConnections: attachesPreviewConnections,
            rotationAngle: rotationAngle,
            fixedCanvasPreviewRotation: fixedCanvasPreviewRotation,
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

    /// HZPREV1031: the level monitor drives the pane rotation without re-rendering the SwiftUI screen.
    var horizonLevelMonitor: HorizonPreviewRoll? {
        didSet {
            guard horizonLevelMonitor !== oldValue else { return }
            levelObservation = horizonLevelMonitor?.objectWillChange.sink { [weak self] _ in
                DispatchQueue.main.async { self?.applyHorizonLevel() }
            }
            applyHorizonLevel()
        }
    }
    var horizonLevelFixedCropRadians: Double? {
        didSet { if horizonLevelFixedCropRadians != oldValue { applyHorizonLevel() } }
    }
    /// LEVVIEW1031: magnify each pane to its saved crop instead of showing the whole tilted frame.
    var horizonLevelCropped = false {
        didSet { if horizonLevelCropped != oldValue { applyHorizonLevel() } }
    }
    private var levelObservation: AnyCancellable?

    private func applyHorizonLevel() {
        let roll: Double
        if horizonLockMode.isEnabled, let monitor = horizonLevelMonitor {
            roll = HorizonLeveling.clampedRoll(
                PhotoHorizonPreviewPolicy.correctionRadians(residual: monitor.radians ?? 0),
                fixedCropRadians: horizonLevelFixedCropRadians
            )
        } else {
            roll = 0
        }
        let angle = CGFloat(roll.isFinite ? -roll : 0)
        frontLayerView.levelRotation = angle
        backLayerView.levelRotation = angle
        func zoom(for raster: CGSize?, bounds: CGSize) -> CGFloat {
            guard horizonLockMode.isEnabled, horizonLevelCropped, roll.isFinite,
                  horizonLevelFixedCropRadians != nil || abs(roll) > 0.5 * .pi / 180 else { return 1 }
            // The pane's own aspect stands in for the raster before the format is known.
            let size = raster.flatMap { $0.width > 1 && $0.height > 1 ? $0 : nil }
                ?? CGSize(width: max(bounds.width, 1) * 4, height: max(bounds.height, 1) * 4)
            let crop = HorizonLeveling.outputCropRect(
                width: Int(size.width), height: Int(size.height), rollRadians: roll,
                fixedCropRadians: horizonLevelFixedCropRadians
            )
            guard crop.width > 0, crop.height > 0 else { return 1 }
            return max(1, min(size.width / crop.width, size.height / crop.height))
        }
        frontLayerView.levelZoom = zoom(for: frontOutputSize, bounds: frontLayerView.bounds.size)
        backLayerView.levelZoom = zoom(for: backOutputSize, bounds: backLayerView.bounds.size)
    }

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
    private var fixedCanvasPreviewRotation: CGFloat?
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
    var onVideoFramesChanged: (([MultiCamPreviewPane: CGRect]) -> Void)?
    private var focusPoints: [MultiCamPreviewPane: CGPoint] = [:]
    private var pipPanStartRect: MultiCamPreviewNormalizedRect?
    /// CRTPIP1028: Creator's PiP moves over the whole screen band, not only the camera box.
    /// Given in window coordinates so it does not depend on how SwiftUI placed this view.
    var freePiPScreenLayout: MultiCamFreePiPLayout? {
        didSet {
            guard freePiPScreenLayout != oldValue else { return }
            backgroundColor = freePiPScreenLayout == nil ? .black : .clear
            setNeedsLayout()
        }
    }

    private var freePiPLayout: MultiCamFreePiPLayout? {
        guard let screen = freePiPScreenLayout, window != nil else { return nil }
        return MultiCamFreePiPLayout(main: convert(screen.main, from: nil), canvas: convert(screen.canvas, from: nil))
    }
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
        fixedCanvasPreviewRotation: CGFloat? = nil,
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
        self.fixedCanvasPreviewRotation = fixedCanvasPreviewRotation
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

    /// FIX26-1028 (#8): the canvas the PiP rectangle is normalized against.
    private var pipCanvas: CGRect {
        if let freePiPLayout { return freePiPLayout.canvas }
        let inset = bounds.inset(by: safeAreaInsets)
        return inset.isEmpty ? bounds : inset
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if freePiPScreenLayout != nil { setNeedsLayout() }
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
                rectInScreenPoints: convert(freePiPLayout?.main ?? bounds, to: window),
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
        // HWPATH-REL: test-only flag; not compiled into Release.
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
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
        #endif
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
        // HUDVPT1009: native conversion includes the source mounting, applied
        // rotation and video gravity; controls/pane bounds include letterboxing.
        if let onVideoFramesChanged {
            let imageFrames = Dictionary(uniqueKeysWithValues: MultiCamPreviewPane.allCases.compactMap { pane -> (MultiCamPreviewPane, CGRect)? in
                let preview = pane == .front ? frontLayer : backLayer
                let paneBounds = frames[pane] ?? .zero
                if horizonLockMode.isEnabled { return (pane, paneBounds) }
                guard preview.connection != nil else { return nil }
                let image = preview.layerRectConverted(fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1))
                let visible = preview.convert(image, to: layer).intersection(paneBounds)
                return visible.isNull || visible.isEmpty ? nil : (pane, visible)
            })
            onVideoFramesChanged(imageFrames)
        }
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
            if let freePiPLayout {
                return [
                    configuration.mainPane: freePiPLayout.main,
                    configuration.mainPane.opposite: freePiPLayout.pipFrame(
                        configuration.pipRect, mask: configuration.pipMask ?? .roundedRectangle,
                        outputAspectRatio: outputAspectRatio(for: configuration.mainPane.opposite))
                ]
            }
            let mainFrame = bounds
            // FIX26-1028 (#8): the view runs full-bleed, so a PiP near the top sat under the
            // Dynamic Island and the display corners and looked cut. The PiP lives in the
            // safe-area canvas; the main pane still fills the whole view.
            let pipFrame = configuration.pipRect.resolvedPiP(
                in: pipCanvas,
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
        // MCROTA1009: logical dimensions use the preview canvas orientation,
        // independently of the saved raster and the sensor's mounting angle.
        let outputRotation = pane == .front ? frontOutputRotation : backOutputRotation
        return MultiCamPreviewNormalizedRect.rotatedOutputAspectRatio(
            sourceSize: size,
            rotationAngle: CGFloat(MultiCamPreviewRotationPolicy.deviceAngle(
                captureAngle: Double(rotationAngle),
                paneOverride: outputRotation.map { Double($0) },
                fixedCanvasAngle: fixedCanvasPreviewRotation.map { Double($0) }
            ))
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
        case .began where freePiPLayout != nil:
            pipPanStartRect = configuration.pipRect
        case .changed where freePiPLayout != nil:
            guard let start = pipPanStartRect, let free = freePiPLayout else { return }
            var updated = configuration
            let mask = configuration.pipMask ?? .roundedRectangle
            // WGSNAP1031: weak magnet onto the layout grid.
            let translation = recognizer.translation(in: self)
            let snapped = FloatingWidgetSnap.snappedTranslation(
                CGSize(width: translation.x, height: translation.y),
                frame: free.pipFrame(start, mask: mask, outputAspectRatio: outputAspectRatio(for: pipPane)),
                in: free.canvas)
            updated.pipRect = free.moved(start, by: CGPoint(x: snapped.width, y: snapped.height),
                mask: mask, outputAspectRatio: outputAspectRatio(for: pipPane))
            configuration = updated
            setNeedsLayout()
            onConfigurationChanged?(updated)
        case .began:
            guard pipCanvas.width > 0, pipCanvas.height > 0 else { return }
            pipPanStartRect = configuration.pipRect.resizedPiP(
                in: pipCanvas, scale: 1, mask: configuration.pipMask ?? .roundedRectangle,
                outputAspectRatio: outputAspectRatio(for: pipPane),
                referenceCanvasAspectRatio: configuration.pipReferenceCanvasAspectRatio)
            if let start = pipPanStartRect { configuration.pipRect = start }
            configuration.pipReferenceCanvasAspectRatio = pipCanvas.width / pipCanvas.height
        case .changed:
            guard let start = pipPanStartRect, pipCanvas.width > 0, pipCanvas.height > 0 else { return }
            let translation = recognizer.translation(in: self)
            var updated = configuration
            // PIPMAX1003: simultaneous pan must not overwrite the pinch's current size.
            let width = configuration.pipRect.width
            let height = configuration.pipRect.height
            updated.pipRect = MultiCamPreviewNormalizedRect(
                x: start.x + start.width / 2 + translation.x / pipCanvas.width - width / 2,
                y: start.y + start.height / 2 + translation.y / pipCanvas.height - height / 2,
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
            guard pipCanvas.width > 0, pipCanvas.height > 0 else { return }
            pipPinchStartRect = freePiPLayout != nil ? configuration.pipRect : configuration.pipRect.resizedPiP(
                in: pipCanvas, scale: 1, mask: configuration.pipMask ?? .roundedRectangle,
                outputAspectRatio: outputAspectRatio(for: configuration.mainPane.opposite),
                referenceCanvasAspectRatio: configuration.pipReferenceCanvasAspectRatio)
        case .changed:
            guard let start = pipPinchStartRect else { return }
            var updated = configuration
            if let free = freePiPLayout {
                updated.pipRect = free.resized(configuration.pipRect, scale: recognizer.scale,
                    mask: configuration.pipMask ?? .roundedRectangle,
                    outputAspectRatio: outputAspectRatio(for: configuration.mainPane.opposite),
                    startSize: CGSize(width: start.width, height: start.height))
                configuration = updated
                setNeedsLayout()
                onConfigurationChanged?(updated)
                return
            }
            // PIPMAX1003: the visible mask reaches the first canvas edge without changing aspect.
            updated.pipRect = start.resizedPiP(
                in: pipCanvas, scale: recognizer.scale,
                mask: configuration.pipMask ?? .roundedRectangle,
                outputAspectRatio: outputAspectRatio(for: configuration.mainPane.opposite)
            )
            updated.pipReferenceCanvasAspectRatio = pipCanvas.width / pipCanvas.height
            configuration = updated
            setNeedsLayout()
            onConfigurationChanged?(updated)
        case .ended, .cancelled, .failed:
            pipPinchStartRect = nil
        default:
            break
        }
    }

    // CRTPIP1028: the free-PiP view spans the screen; outside its two panes it lets touches
    // reach the prompter and controls underneath.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard let freePiPLayout else { return super.point(inside: point, with: event) }
        return freePiPLayout.main.contains(point) || pipContains(point)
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
        // HANG1026B: `isRunning`, `inputs` and `connections` all take the session
        // lock, which the capture actor holds for the whole of `startRunning()`.
        // This runs on the main thread from a connection/layout update, so the
        // session is read off it and the row is recorded from that queue.
        DispatchQueue.global(qos: .utility).async { [weak session] in
            var payload = fields
            payload["session_running"] = String(session?.isRunning ?? false)
            payload["input_count"] = String(session?.inputs.count ?? 0)
            payload["connection_count"] = String(session?.connections.count ?? 0)
            CameraDiagnostics.shared.record(event, fields: payload)
        }
    }

    private func updateConnection(
        _ layer: AVCaptureVideoPreviewLayer,
        position: AVCaptureDevice.Position
    ) {
        guard let connection = layer.connection else { return }
        // GRIDNIGHT1112: the picture's place in the pane follows the rotation, and the grid follows the picture.
        defer { (position == .front ? frontLayerView : backLayerView).setNeedsLayout() }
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
        /// Rotation of the displayed sensor frame about the pane centre (radians, clockwise positive).
        var levelRotation: CGFloat = 0 { didSet { if levelRotation != oldValue { applyLevelTransform() } } }
        /// Magnification of the rotated frame ("Cropped view").
        var levelZoom: CGFloat = 1 { didSet { if levelZoom != oldValue { applyLevelTransform() } } }

        private func applyLevelTransform() {
            guard let contentOverlay else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            contentOverlay.transform = CGAffineTransform(rotationAngle: levelRotation).scaledBy(x: levelZoom, y: levelZoom)
            CATransaction.commit()
        }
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

        private weak var videoLayer: AVCaptureVideoPreviewLayer?

        /// GRIDNIGHT1112: where the camera picture is inside the pane. A pane that fits its picture (Equal Split,
        /// Speaker, a phone held sideways) shows black bars; the grid and overlay belong on the picture, not the bars.
        private var visibleVideoRect: CGRect {
            guard contentOverlay == nil, let videoLayer, videoLayer.connection != nil else { return bounds }
            let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
            let rect = layer.convert(videoLayer.layerRectConverted(fromMetadataOutputRect: unit), from: videoLayer)
            guard rect.width.isFinite, rect.height.isFinite, rect.width > 1, rect.height > 1 else { return bounds }
            let visible = rect.intersection(bounds)
            return visible.isNull || visible.width < 1 || visible.height < 1 ? bounds : visible
        }

        init(layer: AVCaptureVideoPreviewLayer) {
            super.init(frame: .zero)
            videoLayer = layer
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
            if let contentOverlay {
                contentOverlay.transform = .identity
                contentOverlay.frame = bounds
                contentOverlay.transform = CGAffineTransform(rotationAngle: levelRotation).scaledBy(x: levelZoom, y: levelZoom)
            }
            let picture = visibleVideoRect
            let local = CGRect(origin: .zero, size: picture.size)
            photoLayer.frame = picture
            gridLayer.frame = picture
            let drawnLayers = gridLayers.isEmpty
                ? (gridPreset.isVisible ? [CameraGridLayer(id: "legacy-grid", preset: gridPreset)] : [])
                : gridLayers
            gridLayer.path = cameraGridBezierPath(drawnLayers, in: picture.size).cgPath
            gridLayer.isHidden = gridLayer.path == nil || (gridLayers.isEmpty && !gridPreset.isVisible)
            applyGridStrokeStyle(gridLayer, style: drawnLayers.first?.displayStrokeStyle ?? .defaultGrid)
            overlayLayer.frame = picture
            // OVLPROP1112: a pane keeps the overlay's own proportions.
            applyOverlayDocument(overlayDocument, to: overlayLayer, in: overlayDocument.map {
                CameraFramingOverlay.proportionalOverlayRect(for: $0, in: local)
            } ?? local)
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
