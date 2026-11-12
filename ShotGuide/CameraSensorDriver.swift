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

// REFSPLIT1112: the frame driver every single-lens preview reads, moved out of CameraPreview.swift unchanged.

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

extension CameraSensorDriver: DualAspectPreviewFrameSink {
    func receive(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        captureOutput(output, didOutput: sampleBuffer, from: connection)
    }
}
