@preconcurrency import AVFoundation
import CameraCore
import CameraMediaProcessing
import CameraModesKit
import CameraPreviewKit
import CameraQualityRender
import CameraHardwareKit
import CoreMedia
import CoreImage
import DeviceHealthKit
import DualCameraEngine
import MultiCameraModes
import MultiCameraRuntime
import MultiCameraModeRuntime
import MultiCameraRecordingPolicy
import Foundation
import Metal
import SensorEngine
import VideoModes
import VideoModeRuntime
import VideoToolbox

extension CameraSensorDriver: MultiCameraPreviewFrameSink {}

typealias ConfiguredDualCaptureAudioRoute = MultiCameraConfiguredAudioRoute

final class MultiCamHorizonOutputState: @unchecked Sendable {
    private let lock = NSLock()
    private var storedFailure: String?

    var failure: String? {
        lock.lock()
        defer { lock.unlock() }
        return storedFailure
    }

    @discardableResult
    func fail(_ reason: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard storedFailure == nil else { return false }
        storedFailure = reason
        return true
    }
}

/// Public-API front/rear capture service. It is intentionally separate from
/// CameraCaptureService so single-camera mode keeps its existing graph and
/// lifecycle. The UI can opt into this service only after checking the report.
typealias MultiCamOperationCheckpoint = @Sendable () async throws -> Void

actor MultiCamCaptureService {
    nonisolated let session: AVCaptureMultiCamSession
    /// RELFIX1123: true once `startRunning()` did not return within the start bound. A thread is
    /// still inside that session, so nothing may stop, reconfigure or read it again; Multi Camera
    /// stays off until the app is relaunched instead of freezing the capture actor.
    private(set) var sessionWedged = false
    nonisolated let frontSensorDriver = CameraSensorDriver(bufferLimit: 1, diagnosticLabel: "multicam_front")
    nonisolated let backSensorDriver = CameraSensorDriver(bufferLimit: 1, diagnosticLabel: "multicam_back")

    let graph: MultiCameraCaptureGraphRuntime
    var frontOutput: AVCaptureVideoDataOutput { graph.frontOutput }
    var backOutput: AVCaptureVideoDataOutput { graph.backOutput }
    var frontQueue: DispatchQueue { graph.frontQueue }
    var backQueue: DispatchQueue { graph.backQueue }
    var frontInput: AVCaptureDeviceInput? { graph.frontInput }
    var backInput: AVCaptureDeviceInput? { graph.backInput }
    private var audioInput: AVCaptureDeviceInput? { graph.audioInput }
    var audioRoutes: [ConfiguredDualCaptureAudioRoute] { graph.audioRoutes }
    var frontAudioRouteID: String? { graph.frontAudioRouteID }
    var backAudioRouteID: String? { graph.backAudioRouteID }
    var usesExternalAudioInput: Bool { graph.prefersExternalAudioInput }
    var audioWaveformMeter: AudioWaveformMeter?
    var delegates: [NSObject] = []
    var lastAirPodsVideoOrigin: Double?
    var frontVideoDelegate: MultiCameraSampleBufferDelegate?
    var backVideoDelegate: MultiCameraSampleBufferDelegate?
    var recorder: DualCaptureRecordingCoordinator?
    /// PAIDQA1120: the running take's folder, so a failed Stop can mark what it left there as unsaved.
    var activeTakeDirectory: URL?
    var isFinishingRecording = false
    var recordingFinalizationWaiters: [CheckedContinuation<Void, Never>] = []
    // ACTPER1005: a resumed stop/reset still owns teardown after the recording
    // finalizer returns. Keep new graph starts behind the whole teardown.
    var pendingGraphTeardownCount = 0
    private var graphTeardownWaiters: [CheckedContinuation<Void, Never>] = []
    var realtimePiPRecorder: (any RealtimePiPRecordingSink)?
    var realtimePiPStartFailure: String?
    var compositionVideoBitRate: Int?
    var horizonProcessors: [DualCaptureCameraSide: HorizonLockFrameProcessor] = [:]
    /// LUTLIVE1101: the next take's full-frame LUT, graded inside each side's Horizon render.
    var horizonLiveLUT: (item: CameraLUTItem, intensity: Double)?

    func setHorizonLiveLUT(_ item: CameraLUTItem?, intensity: Double) {
        horizonLiveLUT = item.map { ($0, intensity) }
    }
    /// MULTILUT1103: the next take's look, graded on the GPU on each side's way to its writers.
    var liveFrameLUT: (item: CameraLUTItem, intensity: Double)?
    var liveFrameGraders: [DualCaptureCameraSide: LiveLUTFrameGrader] = [:]

    func setLiveFrameLUT(_ item: CameraLUTItem?, intensity: Double) {
        liveFrameLUT = item.map { ($0, intensity) }
    }
    var horizonRecorders: [DualCaptureCameraSide: HorizonLockRecorder] = [:]
    var horizonOutputStates: [DualCaptureCameraSide: MultiCamHorizonOutputState] = [:]
    var horizonGeneration: UInt64 = 0
    var horizonMode: HorizonLockMode = .off
    var horizonMirroredBySide: [DualCaptureCameraSide: Bool] = [:]
    var horizonCaptureRotationDegrees: Double?
    var finishedHorizonURLs: [DualCaptureCameraSide: URL] = [:]
    var horizonOutputErrors: [String: String] = [:]
    var configured: Bool { graph.isConfigured }
    var isRecording = false
    /// NIGHTAUTO1027: night state and the pre-night exposure ceiling, per constituent device.
    private var nightSceneStates: [String: NightScenePolicy.State] = [:]
    private var nightExposureBaselines: [String: (format: AVCaptureDevice.Format, duration: CMTime)] = [:]
    private var nightSceneTask: Task<Void, Never>?
    private var requestedVideoConfiguration = DualCaptureVideoConfiguration.default1080p30
    var appliedVideoConfiguration: DualCaptureAppliedVideoConfiguration?
    var formatPlanCache = MultiCamFormatPlanCache()
    var lastFormatPlanCacheHit = false
    private var requestedFrontDeviceID: String?
    private var requestedBackDeviceID: String?
    var requestedStabilization: VideoConnectionStabilizationPreference = .off
    var recordingRotationAngle: CGFloat = 90
    var physicalOrientation = CameraPhysicalOrientation.portrait
    var fixedCanvasPreviewRotation: CGFloat?
    var frontRotationOverride: Double?
    var backRotationOverride: Double?
    var orientationEpoch: UInt64 = 0
    let sensorOrientationRegistry = SensorOrientationRegistry()
    private var receivedMemoryWarning = false
    var cancelledOperationRestart: Task<Void, Never>?
    private let resourceGovernor = DeviceHealthPolicy()
    private let formatRecoveryPolicy = DualCaptureFormatRecoveryPolicy()
    let frameTelemetry = MultiCameraFrameTelemetry()
    private var previewConnectionAttachments: [UUID: [AVCaptureConnection]] = [:]

    init() {
        let graph = MultiCameraCaptureGraphRuntime { event, fields in
            CameraDiagnostics.shared.record(event, fields: fields)
        }
        self.graph = graph
        session = graph.session
    }

    /// Starts or stops one software Horizon Lock processor per live sensor.
    /// Hardware-only remains the capture default; callers invoke this only for
    /// an explicit software-plus-hardware request.
    @discardableResult
    func configureHorizonLock(
        settings: ShotGuideCaptureSettings,
        activationHostSeconds: Double? = nil
    ) throws -> [DualCaptureCameraSide: HorizonLockMotionReadiness] {
        guard !isRecording, !isFinishingRecording, pendingGraphTeardownCount == 0 else {
            throw CaptureError.alreadyRecording
        }
        // MACAUT1008: keep every configured sensor in automatic macro mode.
        var configuredMacroDevices = Set<String>()
        for device in [frontInput?.device, backInput?.device].compactMap({ $0 }) {
            guard configuredMacroDevices.insert(device.uniqueID).inserted else { continue }
            try device.lockForConfiguration()
            CameraMacroFocusControl.applyToLockedDevice(device)
            device.unlockForConfiguration()
        }
        horizonGeneration &+= 1
        stopHorizonProcessors()
        horizonMode = settings.horizonLockMode
        // FRONTHZ1031: a front-camera frame turns the opposite way to a back-camera frame for the same roll,
        // unless the connection already mirrored it (a mirrored selfie frame behaves like the back camera).
        // The flag means "flip the correction", so it follows the actual buffer, not the mirror setting.
        horizonMirroredBySide = [
            .front: frontInput?.device.position == .front
                && !(frontOutput.connection(with: .video)?.isVideoMirrored ?? false),
            .back: backInput?.device.position == .front
                && !(backOutput.connection(with: .video)?.isVideoMirrored ?? false)
        ]
        horizonCaptureRotationDegrees = settings.horizonLockCaptureOrientation.map {
            Double($0.videoRotationAngle)
        }
        guard settings.horizonLockMode.isEnabled else {
            installHorizonPreviewDelegatesIfNeeded()
            return [:]
        }
        guard configured else {
            horizonMode = .off
            horizonCaptureRotationDegrees = nil
            throw CaptureError.notConfigured
        }

        let timestamp = activationHostSeconds
            ?? CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock()))
        let front = HorizonLockFrameProcessor(
            mode: settings.horizonLockMode,
            fixedCropMaximumDegrees: settings.videoFixedCropDegrees,
            responsiveness: settings.horizonLockResponsiveness,
            // HZSEIS1024: hardware EIS stays off for Horizon; gyro translation
            // provides the shake reduction instead.
            translationEnabled: settings.effectiveVideoStabilizationIntent.isEnabled,
            rollEnabled: true
        )
        let back = HorizonLockFrameProcessor(
            mode: settings.horizonLockMode,
            fixedCropMaximumDegrees: settings.videoFixedCropDegrees,
            responsiveness: settings.horizonLockResponsiveness,
            translationEnabled: settings.effectiveVideoStabilizationIntent.isEnabled,
            rollEnabled: true
        )
        for (processor, device) in [(front, frontInput?.device), (back, backInput?.device)] {
            if let device {
                processor.setStabilizationProjection(fieldOfView: Double(device.activeFormat.videoFieldOfView),
                                                     zoom: Double(device.videoZoomFactor))
            }
        }
        do {
            // lock360 latches its reference at start. Seed both sensor bases
            // first; a later setOrientation intentionally cannot rebase it.
            let frontRotation = resolvedHorizonCaptureRotationDegrees(for: .front)
            let backRotation = resolvedHorizonCaptureRotationDegrees(for: .back)
            front.setOrientation(
                baseRotationDegrees: portraitSensorRotationDegrees(for: .front) - frontRotation,
                mirrored: horizonMirroredBySide[.front] ?? false,
                effectiveHostTimestamp: timestamp
            )
            back.setOrientation(
                baseRotationDegrees: portraitSensorRotationDegrees(for: .back) - backRotation,
                mirrored: horizonMirroredBySide[.back] ?? false,
                effectiveHostTimestamp: timestamp
            )
            try front.start()
            try back.start()
            horizonProcessors = [.front: front, .back: back]
            installHorizonPreviewDelegatesIfNeeded()
        } catch {
            front.stop()
            back.stop()
            horizonMode = .off
            installHorizonPreviewDelegatesIfNeeded()
            throw error
        }
        CameraDiagnostics.shared.record("multicam_horizon_processors_started", fields: [
            "mode": settings.horizonLockMode.rawValue,
            "front_rotation": String(frontSensorDriver.orientationResolutionSnapshot?.captureRotationDegrees ?? 90),
            "back_rotation": String(backSensorDriver.orientationResolutionSnapshot?.captureRotationDegrees ?? 90),
            "front_mirrored": String(horizonMirroredBySide[.front] ?? false),
            "back_mirrored": String(horizonMirroredBySide[.back] ?? false),
            "front_readiness": front.readiness.rawValue,
            "back_readiness": back.readiness.rawValue,
            "generation": String(horizonGeneration)
        ])
        return [.front: front.readiness, .back: back.readiness]
    }

    func horizonLockReadiness() -> [DualCaptureCameraSide: HorizonLockMotionReadiness] {
        Dictionary(uniqueKeysWithValues: horizonProcessors.map { ($0.key, $0.value.readiness) })
    }

    private func stopHorizonProcessors() {
        horizonProcessors.values.forEach { $0.stop() }
        horizonProcessors.removeAll(keepingCapacity: false)
    }

    func installHorizonPreviewDelegatesIfNeeded() {
        guard configured, !isRecording else { return }
        frontVideoDelegate?.stopAcceptingVideoCallbacks()
        backVideoDelegate?.stopAcceptingVideoCallbacks()
        let processors = horizonProcessors
        let generation = horizonGeneration
        if horizonMode.isEnabled,
           let frontProcessor = processors[.front],
           let backProcessor = processors[.back] {
            let processorForSide: (DualCaptureCameraSide) -> MultiCameraHorizonFrameProcessor = { side in
                let processor = side == .front ? frontProcessor : backProcessor
                return { sampleBuffer, callbackSide, callbackGeneration in
                    guard callbackSide == side, callbackGeneration == generation else {
                        return .failed("stale_horizon_generation")
                    }
                    let previousRenderedCount = processor.renderedFrameCount
                    guard let frame = processor.process(sampleBuffer),
                          processor.renderedFrameCount > previousRenderedCount else {
                        return .failed("frame_not_leveled_\(processor.readiness.rawValue)")
                    }
                    return .corrected(frame.sampleBuffer)
                }
            }
            let statusHandler: MultiCameraHorizonFrameStatusHandler = { side, callbackGeneration, corrected, reason in
                guard callbackGeneration == generation else { return }
                CameraDiagnostics.shared.record("multicam_horizon_preview_frame", fields: [
                    "side": side.rawValue,
                    "generation": String(callbackGeneration),
                    "corrected": String(corrected),
                    "reason": reason ?? "rendered"
                ])
            }
            let frontDelegate = MultiCameraSampleBufferDelegate(
                side: .front,
                frameTelemetry: frameTelemetry,
                previewFrameSink: frontSensorDriver,
                horizonFrameProcessor: processorForSide(.front),
                horizonFrameStatusHandler: statusHandler,
                horizonGeneration: generation,
                recordDiagnostic: { event, fields in
                    CameraDiagnostics.shared.record(event, fields: fields)
                }
            )
            let backDelegate = MultiCameraSampleBufferDelegate(
                side: .back,
                frameTelemetry: frameTelemetry,
                previewFrameSink: backSensorDriver,
                horizonFrameProcessor: processorForSide(.back),
                horizonFrameStatusHandler: statusHandler,
                horizonGeneration: generation,
                recordDiagnostic: { event, fields in
                    CameraDiagnostics.shared.record(event, fields: fields)
                }
            )
            frontVideoDelegate = frontDelegate
            backVideoDelegate = backDelegate
            frontOutput.setSampleBufferDelegate(frontDelegate, queue: frontQueue)
            backOutput.setSampleBufferDelegate(backDelegate, queue: backQueue)
        } else {
            frontVideoDelegate = nil
            backVideoDelegate = nil
            frontOutput.setSampleBufferDelegate(frontSensorDriver, queue: frontQueue)
            backOutput.setSampleBufferDelegate(backSensorDriver, queue: backQueue)
        }
        frontQueue.sync {}
        backQueue.sync {}
        installAudioWaveformDelegates()
    }

    func attachPreviewConnections(
        frontLayer: AVCaptureVideoPreviewLayer,
        backLayer: AVCaptureVideoPreviewLayer
    ) -> UUID? {
        guard !Task.isCancelled, configured, session.isRunning else { return nil }
        let connections = graph.attachPreviewConnections(frontLayer: frontLayer, backLayer: backLayer)
        let replacedIDs = previewConnectionAttachments.compactMap { id, existingConnections in
            existingConnections.contains { connection in
                guard let layer = connection.videoPreviewLayer else { return false }
                return layer === frontLayer || layer === backLayer
            } ? id : nil
        }
        for id in replacedIDs {
            previewConnectionAttachments[id] = nil
        }
        guard !connections.isEmpty else { return nil }
        let id = UUID()
        previewConnectionAttachments[id] = connections
        for connection in connections {
            applyNativePreviewStabilization(to: connection)
        }
        return id
    }

    /// Logical slots are independent from AVCaptureDevice.Position. This
    /// keeps preview attachment correct for rear/rear and shared-input pairs.
    func supportsMacroControl() -> Bool {
        [frontInput?.device, backInput?.device].compactMap { $0 }.contains {
            CameraMacroFocusControl.supportsControl(for: $0)
        }
    }

    func configuredDeviceIDs() -> (front: String?, back: String?) {
        graph.configuredDeviceIDs
    }

    func detachPreviewConnections(attachmentID: UUID) {
        guard let connections = previewConnectionAttachments.removeValue(forKey: attachmentID) else { return }
        graph.detachPreviewConnections(connections)
    }

    func setAudioWaveformMeter(_ meter: AudioWaveformMeter) {
        audioWaveformMeter = meter
        if configured, !isRecording {
            installAudioWaveformDelegates()
        }
    }

    func capabilityReport(
        frontDeviceID: String? = nil,
        backDeviceID: String? = nil
    ) -> DualCaptureCapabilityReport {
        let explicitDeviceSelection = frontDeviceID != nil || backDeviceID != nil
        let discovery = discoverCameraPair(
            preferredFrontDeviceID: frontDeviceID ?? requestedFrontDeviceID,
            preferredBackDeviceID: backDeviceID ?? requestedBackDeviceID
        )
        let front = explicitDeviceSelection ? discovery.front : frontInput?.device ?? discovery.front
        let back = explicitDeviceSelection ? discovery.back : backInput?.device ?? discovery.back
        let frontVideoCapability = front.map { device in
            Self.streamCapability(
                for: device,
                inventory: Self.MultiCamFormatInventory(device: device)
            )
        }
        let backVideoCapability = back.map { device in
            Self.streamCapability(
                for: device,
                inventory: Self.MultiCamFormatInventory(device: device)
            )
        }
        let canAddOutputs = (front != nil && back != nil)
            && (configured || (session.canAddOutput(frontOutput) && session.canAddOutput(backOutput)))
        let resourceCosts = graph.resourceCostSnapshot()
        let base: DualCaptureCapabilityReport
        if !discovery.isSupportedPair {
            base = .unavailable("The selected MultiCam sensor combination cannot be used at the same time.")
        } else {
            let decision = DualCaptureSupportPolicy.evaluate(
                isMultiCamSupported: AVCaptureMultiCamSession.isMultiCamSupported,
                hasFrontCamera: front != nil,
                hasBackCamera: back != nil,
                canAddIndependentOutputs: canAddOutputs,
                supportsAudio: CameraHardwareDiscovery.defaultAudioDevice() != nil,
                hardwareCost: configured ? resourceCosts.hardwareCost : nil,
                systemPressureCost: configured ? resourceCosts.systemPressureCost : nil
            )
            let reason: String?
            switch decision.issue {
            case .multiCameraUnavailable:
                reason = "This device does not support multi-camera."
            case .camerasMissing:
                reason = "Both the front and back cameras are required."
            case .independentOutputsUnavailable:
                reason = "The simultaneous video outputs could not be configured."
            case .hardwareCostExceeded:
                reason = "The camera hardware cost exceeds the limit."
            case .systemPressureExceeded:
                reason = "Multi-camera cannot start under the current system pressure."
            case .audioUnavailable:
                reason = "Only video can be used without a microphone."
            case nil:
                reason = nil
            }
            base = decision.isSupported ? DualCaptureCapabilityReport(
                isSupported: true,
                frontCameraID: nil,
                backCameraID: nil,
                frontCameraName: nil,
                backCameraName: nil,
                supportsAudio: decision.supportsAudio,
                supportsIndependentVideoOutputs: decision.supportsIndependentVideoOutputs,
                hardwareCost: decision.hardwareCost,
                systemPressureCost: decision.systemPressureCost,
                reason: reason
            ) : .unavailable(reason ?? "Multi-camera could not be started.")
        }
        let report = base.isSupported ? DualCaptureCapabilityReport(
            isSupported: true,
            frontCameraID: front?.uniqueID,
            backCameraID: back?.uniqueID,
            frontCameraName: front?.localizedName,
            backCameraName: back?.localizedName,
            supportsAudio: base.supportsAudio,
            supportsIndependentVideoOutputs: true,
            hardwareCost: resourceCosts.hardwareCost,
            systemPressureCost: resourceCosts.systemPressureCost,
            reason: base.reason,
            frontVideoCapability: frontVideoCapability,
            backVideoCapability: backVideoCapability,
            appliedVideoConfiguration: appliedVideoConfiguration,
            fallbackReasons: appliedVideoConfiguration?.fallbackReasons ?? []
        ) : base
        CameraDiagnostics.shared.record("multicam_capability_report", fields: [
            "is_multicam_supported": String(AVCaptureMultiCamSession.isMultiCamSupported),
            "is_supported": String(report.isSupported),
            "reason": report.reason ?? "none",
            "discovered_devices": discovery.deviceSummary,
            "supported_device_sets": discovery.supportedSetSummary,
            "selected_front": front.map(Self.deviceSummary) ?? "none",
            "selected_back": back.map(Self.deviceSummary) ?? "none",
            "front_format_count": String(frontVideoCapability?.formats.count ?? 0),
            "back_format_count": String(backVideoCapability?.formats.count ?? 0),
            "front_active_format": frontVideoCapability?.activeFormatID ?? "none",
            "back_active_format": backVideoCapability?.activeFormatID ?? "none",
            "front_active_fps": frontVideoCapability?.activeMaximumFrameRate.map { String($0) } ?? "none",
            "back_active_fps": backVideoCapability?.activeMaximumFrameRate.map { String($0) } ?? "none",
            "fallback_reasons": (appliedVideoConfiguration?.fallbackReasons ?? []).joined(separator: ","),
            "hardware_cost": configured ? String(resourceCosts.hardwareCost) : "not_configured",
            "system_pressure_cost": configured ? String(resourceCosts.systemPressureCost) : "not_configured"
        ])
        return report
    }

    func start() async throws -> DualCaptureCapabilityReport {
        try await start(configuration: requestedVideoConfiguration)
    }

    func start(
        configuration: DualCaptureVideoConfiguration,
        frontDeviceID: String? = nil,
        backDeviceID: String? = nil,
        stabilization: VideoConnectionStabilizationPreference? = nil,
        checkpoint: MultiCamOperationCheckpoint = { try Task.checkCancellation() }
    ) async throws -> DualCaptureCapabilityReport {
        cancelledOperationRestart?.cancel()
        cancelledOperationRestart = nil
        guard !sessionWedged else { throw Self.wedgedSessionError }
        try await checkpoint()
        let startupBeganAt = ProcessInfo.processInfo.systemUptime
        lastFormatPlanCacheHit = false
        CameraDiagnostics.shared.record("multicam_start_requested", fields: [
            "is_multicam_supported": String(AVCaptureMultiCamSession.isMultiCamSupported),
            "requested_resolution": configuration.resolution.rawValue,
            "requested_fps": String(configuration.frameRate),
            "requested_codec": configuration.codec.rawValue,
            "requested_front_camera": frontDeviceID ?? "default",
            "requested_back_camera": backDeviceID ?? "default",
            "performance_policy": configuration.performancePolicy.rawValue,
            "encoding_quality": configuration.encodingQuality.rawValue,
            "encoder_topology": configuration.encoderTopology.rawValue,
            "processing_mode": configuration.processingMode.rawValue
        ])
        guard AVCaptureMultiCamSession.isMultiCamSupported else {
            throw CaptureError.unsupported("This device does not support multi-camera.")
        }
        guard configuration.processingMode == .hardwareOnly
            || CameraGPUResources.shared != nil else {
            let error = CaptureError.unsupported(
                "SW + HW multi-camera display is not available on this device. Choose HW only."
            )
            CameraDiagnostics.shared.record(error: error, event: "multicam_processing_mode_unavailable", fields: [
                "processing_mode": configuration.processingMode.rawValue,
                "reason": "metal_device_unavailable"
            ])
            throw error
        }
        guard configuration.encoderTopology != .hardwareSoftware,
              configuration.encoderTopology != .softwareHardware else {
            throw CaptureError.unsupported(
                "The public iOS AVAssetWriter API cannot force a hardware or software encoder per stream. Use the automatic encoder."
            )
        }
        try await requestAuthorization()
        try await checkpoint()
        guard !isRecording, !isFinishingRecording else { throw CaptureError.alreadyRecording }
        if pendingGraphTeardownCount > 0 {
            await waitForGraphTeardown()
            try Task.checkCancellation()
        }
        guard !isRecording, !isFinishingRecording, pendingGraphTeardownCount == 0 else {
            throw CaptureError.alreadyRecording
        }
        let previousStabilization = requestedStabilization
        let nextStabilization = stabilization ?? previousStabilization
        var stabilizationCommitted = false
        var stabilizationApplied = false
        let previousRequestedConfiguration = requestedVideoConfiguration
        let previousAppliedConfiguration = appliedVideoConfiguration
        defer {
            if !stabilizationCommitted {
                requestedStabilization = previousStabilization
                if stabilizationApplied {
                    // Warm reuse was rejected after the retained configuration was recorded.
                    requestedVideoConfiguration = previousRequestedConfiguration
                    appliedVideoConfiguration = previousAppliedConfiguration
                    applyStabilizationToConnections()
                }
            }
        }
        let reuseResourceDecision = resourceDecision()
        // MODBEN1002: retain identical concrete sensor streams when only the
        // presentation/main pane changes. Recheck live formats, FPS and costs.
        if configured, session.isRunning,
           frontDeviceID == nil || frontDeviceID == frontInput?.device.uniqueID,
           backDeviceID == nil || backDeviceID == backInput?.device.uniqueID,
           let applied = appliedVideoConfiguration,
           !applied.didFallback,
           !requiresStabilizationFormatUpdate(for: nextStabilization, hdrEnabled: configuration.hdrEnabled),
           MultiCameraSessionConfigurationPolicy.canRetain(
               applied: applied.applied.multiCameraRuntimeValue,
               requested: configuration.multiCameraRuntimeValue,
               constrained: constrainedConfiguration(configuration, decision: reuseResourceDecision).multiCameraRuntimeValue,
               previousRequested: applied.requested.multiCameraRuntimeValue,
               allowAutomaticReuse: !reuseResourceDecision.shouldReduceFrameRate
                   && !reuseResourceDecision.shouldReduceResolution
                   && !reuseResourceDecision.shouldSafelyFinishRecording
           ) {
            let report = capabilityReport()
            if report.isSupported,
               let frontFormat = applied.frontFormatID,
               let backFormat = applied.backFormatID,
               report.frontVideoCapability?.activeFormatID == frontFormat,
               report.backVideoCapability?.activeFormatID == backFormat,
               let frontFPS = report.frontVideoCapability?.activeMinimumFrameRate,
               let backFPS = report.backVideoCapability?.activeMinimumFrameRate,
               abs(frontFPS - applied.applied.frameRate(for: .front)) < 0.1,
               abs(backFPS - applied.applied.frameRate(for: .back)) < 0.1,
               let frontMaximumFPS = report.frontVideoCapability?.activeMaximumFrameRate,
               let backMaximumFPS = report.backVideoCapability?.activeMaximumFrameRate,
               abs(frontMaximumFPS - frontFPS) < 0.1,
               abs(backMaximumFPS - backFPS) < 0.1 {
                try await checkpoint()
                requestedVideoConfiguration = configuration
                let retained = DualCaptureVideoConfiguration(
                    resolution: applied.applied.resolution, frameRate: applied.applied.frameRate,
                    frontResolution: applied.applied.frontResolution, frontFrameRate: applied.applied.frontFrameRate,
                    backResolution: applied.applied.backResolution, backFrameRate: applied.applied.backFrameRate,
                    codec: applied.applied.codec, hdrEnabled: applied.applied.hdrEnabled,
                    performancePolicy: applied.applied.performancePolicy, encodingQuality: applied.applied.encodingQuality,
                    encoderTopology: applied.applied.encoderTopology, processingMode: applied.applied.processingMode,
                    mainPane: configuration.mainPane
                )
                appliedVideoConfiguration = DualCaptureAppliedVideoConfiguration(
                    requested: configuration, applied: retained,
                    frontWidth: applied.frontWidth, frontHeight: applied.frontHeight,
                    backWidth: applied.backWidth, backHeight: applied.backHeight,
                    didFallback: false, frontFormatID: frontFormat, backFormatID: backFormat,
                    frontFrameRate: frontFPS, backFrameRate: backFPS, fallbackReasons: []
                )
                requestedStabilization = nextStabilization
                applyStabilizationToConnections()
                stabilizationApplied = true
                let stabilizedReport = capabilityReport()
                guard stabilizedReport.isSupported else {
                    throw CaptureError.unsupported(stabilizedReport.reason ?? "The multi-camera cost limit was exceeded.")
                }
                CameraDiagnostics.shared.record("multicam_configuration_retained", fields: [
                    "processing_mode": configuration.processingMode.rawValue,
                    "startup_milliseconds": String(format: "%.3f",
                        (ProcessInfo.processInfo.systemUptime - startupBeganAt) * 1_000)
                ])
                stabilizationCommitted = true
                startNightSceneMonitorIfNeeded()
                return stabilizedReport
            }
        }
        let resumesExistingPreview = session.isRunning
        defer {
            // A failed/cancelled warm update must not strand the existing graph.
            // stop() clears configured when the lifecycle actually ends.
            // MODSPD2901/REVCOD2901: a cancelled start usually belongs to a
            // superseded switch that tears the graph down next, so defer the
            // restart instead of paying for it; if no stop()/reset() claims the
            // graph within the grace period, resume it so the preview is not stranded.
            if resumesExistingPreview, !sessionWedged, configured, !session.isRunning {
                if Task.isCancelled { scheduleRestartAfterCancelledOperation() } else { startSessionBounded(phase: "warm_update_resume") }
            }
        }
        let previousRequestedVideoConfiguration = requestedVideoConfiguration
        do {
            if configured,
               (frontDeviceID != nil && frontInput?.device.uniqueID != frontDeviceID
                || backDeviceID != nil && backInput?.device.uniqueID != backDeviceID) {
                throw CaptureError.configurationFailed("The MultiCam graph must be stopped before changing cameras.")
            }
            try await checkpoint()
            // Keep candidate formats out of both native and software previews.
            // Resume only after the final resource-constrained plan is applied.
            if session.isRunning {
                session.stopRunning()
                frontQueue.sync { }
                backQueue.sync { }
            }
            requestedFrontDeviceID = frontDeviceID
            requestedBackDeviceID = backDeviceID
            if !configured { prepareExternalAudioInput() }
            try configureIfNeeded(
                frontDeviceID: frontDeviceID,
                backDeviceID: backDeviceID
            )
            try await checkpoint()
            requestedVideoConfiguration = configuration
            requestedStabilization = nextStabilization
            stabilizationApplied = true
            var decision = resourceDecision()
            var constrained = constrainedConfiguration(configuration, decision: decision)
            var applied = try await applyVideoConfiguration(
                constrained,
                checkpoint: checkpoint
            )
            decision = resourceDecision()
            let postflight = constrainedConfiguration(configuration, decision: decision)
            if postflight != constrained {
                constrained = postflight
                applied = try await applyVideoConfiguration(
                    constrained,
                    checkpoint: checkpoint
                )
            }
            try await checkpoint()
            var fallbackReasons = applied.fallbackReasons
            if constrained != configuration {
                for reason in decision.reasons.map({ "resource_\($0)" })
                    where !fallbackReasons.contains(reason) {
                    fallbackReasons.append(reason)
                }
            }
            appliedVideoConfiguration = DualCaptureAppliedVideoConfiguration(
                requested: configuration,
                applied: applied.applied,
                frontWidth: applied.frontWidth,
                frontHeight: applied.frontHeight,
                backWidth: applied.backWidth,
                backHeight: applied.backHeight,
                didFallback: applied.didFallback || constrained != configuration,
                frontFormatID: applied.frontFormatID,
                backFormatID: applied.backFormatID,
                frontFrameRate: applied.frontFrameRate,
                backFrameRate: applied.backFrameRate,
                fallbackReasons: fallbackReasons
            )
            recordResourceDecision(decision)
        } catch {
            requestedVideoConfiguration = previousRequestedVideoConfiguration
            requestedStabilization = previousStabilization
            CameraDiagnostics.shared.record(error: error, event: "multicam_configuration_failed")
            throw error
        }
        // IP11MD1010: include stabilization in the final hardware preflight.
        applyStabilizationToConnections()
        stabilizationApplied = true
        let report = capabilityReport()
        guard report.isSupported else {
            throw CaptureError.unsupported(report.reason ?? "The multi-camera cost limit was exceeded.")
        }
        try await checkpoint()
        if !session.isRunning {
            guard startSessionBounded(phase: "start") else { throw Self.wedgedSessionError }
        }
        try await checkpoint()
        guard session.isRunning else {
            let resourceCosts = graph.resourceCostSnapshot()
            let error = CaptureError.configurationFailed(
                "The MultiCam session did not start. Hardware cost \(resourceCosts.hardwareCost), system pressure \(resourceCosts.systemPressureCost)."
            )
            CameraDiagnostics.shared.record(error: error, event: "multicam_session_start_failed", fields: [
                "hardware_cost": String(resourceCosts.hardwareCost),
                "system_pressure_cost": String(resourceCosts.systemPressureCost)
            ])
            throw error
        }
        let resourceCosts = graph.resourceCostSnapshot()
        CameraDiagnostics.shared.record("multicam_session_started", fields: [
            "front_camera": frontInput.map { Self.deviceSummary($0.device) } ?? "none",
            "back_camera": backInput.map { Self.deviceSummary($0.device) } ?? "none",
            "audio_enabled": String(!audioRoutes.isEmpty),
            "audio_routes": audioRoutes.map { "\($0.descriptor.routeID):\($0.descriptor.role.rawValue)" }
                .joined(separator: ","),
            "processing_mode": requestedVideoConfiguration.processingMode.rawValue,
            "hardware_cost": String(resourceCosts.hardwareCost),
            "system_pressure_cost": String(resourceCosts.systemPressureCost),
            "format_plan_cache_hit": String(lastFormatPlanCacheHit),
            "startup_milliseconds": String(
                format: "%.3f",
                max(0, ProcessInfo.processInfo.systemUptime - startupBeganAt) * 1_000
            )
        ])
        try await checkpoint()
        stabilizationCommitted = true
        startNightSceneMonitorIfNeeded()
        return report
    }

    func supportedVideoOptionsSnapshot() -> DualCaptureVideoOptionsSnapshot {
        let discovery = discoverCameraPair(
            preferredFrontDeviceID: requestedFrontDeviceID,
            preferredBackDeviceID: requestedBackDeviceID
        )
        guard let front = frontInput?.device ?? discovery.front,
              let back = backInput?.device ?? discovery.back else {
            return DualCaptureVideoOptionsSnapshot(common: [], front: [], back: [])
        }
        let snapshot = MultiCameraVideoFormatPolicy.videoOptionsSnapshot(
            frontFormats: MultiCamFormatInventory(device: front).sensorFormats,
            backFormats: MultiCamFormatInventory(device: back).sensorFormats
        )
        let options = DualCaptureVideoOptionsSnapshot(
            common: snapshot.common.map(\.dualCaptureValue),
            front: snapshot.front.map(\.dualCaptureValue),
            back: snapshot.back.map(\.dualCaptureValue)
        )
        CameraDiagnostics.shared.record("multicam_video_options_enumerated", fields: [
            "option_count": String(options.common.count),
            "front_option_count": String(options.front.count),
            "back_option_count": String(options.back.count),
            "device_discovery_count": "1",
            "format_inventory_count": "2"
        ])
        return options
    }

    func supportedBackCameraIDs() -> [String] {
        discoverCameraPair().supportedBackCameraIDs
    }

    func currentVideoConfiguration() -> DualCaptureAppliedVideoConfiguration? {
        appliedVideoConfiguration
    }

    private func requiresStabilizationFormatUpdate(
        for preference: VideoConnectionStabilizationPreference, hdrEnabled: Bool
    ) -> Bool {
        guard preference != .off, preference != .automatic,
              let mode = VideoStabilizationConnectionRuntime.nativeMode(for: preference) else {
            return false
        }
        for device in [frontInput?.device, backInput?.device].compactMap({ $0 }) {
            guard !device.activeFormat.isVideoStabilizationModeSupported(mode) else { continue }
            let dimensions = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            let fps = MultiCameraVideoFormatPolicy.frameRate(from: device.activeVideoMinFrameDuration) ?? 30
            let matching = Self.MultiCamFormatInventory(device: device).matchingFormats(
                width: Int(dimensions.width), height: Int(dimensions.height), frameRate: fps)
            if !VideoStabilizationConnectionRuntime.compatibleFormats(
                for: preference, among: matching, requiresHDR: hdrEnabled).isEmpty {
                return true
            }
        }
        // Keep an unsupported sensor's preview available and report the exact
        // missing mode. Never replace the user's lens or lower its output.
        return false
    }

    /// Read capture connections separately; front and back can support different
    /// modes even when they share a resolution and frame rate.
    func stabilizationReadback() -> [String: VideoStabilizationStatus] {
        [
            "front": VideoStabilizationConnectionRuntime.status(
                for: requestedStabilization, connection: frontOutput.connection(with: .video),
                format: frontInput?.device.activeFormat
            ),
            "back": VideoStabilizationConnectionRuntime.status(
                for: requestedStabilization, connection: backOutput.connection(with: .video),
                format: backInput?.device.activeFormat
            )
        ]
    }

    func applyStabilizationToConnections(recordReadback: Bool = true) {
        for output in [frontOutput, backOutput] {
            guard let connection = output.connection(with: .video) else { continue }
            VideoStabilizationConnectionRuntime.apply(requestedStabilization, to: connection)
        }
        for connection in session.connections where connection.videoPreviewLayer != nil {
            applyNativePreviewStabilization(to: connection, recordReadback: recordReadback)
        }
        let captures: [(AVCaptureConnection, AVCaptureDevice.Format)] = [
            (frontOutput.connection(with: .video), frontInput?.device.activeFormat),
            (backOutput.connection(with: .video), backInput?.device.activeFormat)
        ].compactMap { connection, format in
            guard let connection, let format else { return nil }
            return (connection, format)
        }
        if captures.count == 2 {
            let resolved = MultiCameraAutomaticStabilizationPolicy.resolve(
                requested: requestedStabilization,
                maximumHardwareCost: MultiCameraResourceCostPolicy.maximumHardwareCost,
                hardwareCost: { graph.resourceCostSnapshot().hardwareCost },
                supports: { preference in
                    guard let mode = VideoStabilizationConnectionRuntime.nativeMode(for: preference) else { return false }
                    return captures.allSatisfy { connection, format in
                        connection.isVideoStabilizationSupported && format.isVideoStabilizationModeSupported(mode)
                    }
                },
                apply: { preference in
                    for (connection, _) in captures {
                        VideoStabilizationConnectionRuntime.apply(preference, to: connection)
                    }
                }
            )
            if recordReadback, resolved != requestedStabilization {
                CameraDiagnostics.shared.record("multicam_automatic_stabilization_resolved", fields: [
                    "requested": requestedStabilization.rawValue,
                    "resolved": resolved.rawValue,
                    "reason": "hardware_cost_exceeded",
                    "hardware_cost": String(graph.resourceCostSnapshot().hardwareCost)
                ])
            }
        }
        guard recordReadback else { return }
        for (side, status) in stabilizationReadback() {
            CameraDiagnostics.shared.record("multicam_stabilization_applied", fields: [
                "side": side, "requested": requestedStabilization.rawValue,
                "connection_supported": String(status.connectionSupported),
                "format_supported": String(status.formatSupported),
                "preferred_mode": status.preferredModeRawValue.map(String.init) ?? "unavailable",
                "active_mode": status.activeModeRawValue.map(String.init) ?? "unavailable"
            ])
        }
    }

    private func applyNativePreviewStabilization(to connection: AVCaptureConnection, recordReadback: Bool = true) {
        let preference = VideoModeStabilizationPolicy.nativePreviewPreference(for: requestedStabilization)
        let result = VideoStabilizationConnectionRuntime.apply(preference, to: connection)
        guard recordReadback else { return }
        CameraDiagnostics.shared.record("multicam_native_preview_stabilization", fields: [
            "capture_requested": requestedStabilization.rawValue,
            "preview_requested": preference.rawValue,
            "supported": String(connection.isVideoStabilizationSupported),
            "preferred_mode": result.map { String($0.preferredModeRawValue) } ?? "unavailable",
            "active_mode": result.map { String($0.activeModeRawValue) } ?? "unavailable"
        ])
    }

    func currentInputDeviceIDs() -> [String: String] {
        [
            "front": frontInput?.device.uniqueID ?? "unavailable",
            "back": backInput?.device.uniqueID ?? "unavailable"
        ]
    }

    /// PAIDQA1120: nil while there is no take; read by the controller's 2 s recording monitor.
    func recorderHealth() -> DualCaptureRecorderHealth? { recorder?.health }

    func handleResourcePressure(memoryWarning: Bool = false) -> ResourceDecision {
        if memoryWarning { receivedMemoryWarning = true }
        let decision = resourceDecision()
        recordResourceDecision(decision)
        let wasResourceLimited = appliedVideoConfiguration?.fallbackReasons.contains {
            $0.hasPrefix("resource_")
        } ?? false
        let shouldAttemptRestore = formatRecoveryPolicy.shouldRestoreRequestedFormat(
            performancePolicy: requestedVideoConfiguration.performancePolicy,
            wasResourceLimited: wasResourceLimited,
            tier: decision.tier,
            isRecording: isRecording,
            memoryWarning: decision.reasons.contains("memory_critical")
        )
        if shouldAttemptRestore {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                await self?.attemptRequestedConfigurationRestore()
            }
        }
        return decision
    }

    private func attemptRequestedConfigurationRestore() async {
        guard !isRecording, !isFinishingRecording, pendingGraphTeardownCount == 0 else { return }
        let recoveredDecision = resourceDecision()
        let stillResourceLimited = appliedVideoConfiguration?.fallbackReasons.contains {
            $0.hasPrefix("resource_")
        } ?? false
        guard formatRecoveryPolicy.shouldRestoreRequestedFormat(
            performancePolicy: requestedVideoConfiguration.performancePolicy,
            wasResourceLimited: stillResourceLimited,
            tier: recoveredDecision.tier,
            isRecording: false,
            memoryWarning: recoveredDecision.reasons.contains("memory_critical")
        ) else { return }
        await restoreRequestedVideoConfiguration()
    }

    private func restoreRequestedVideoConfiguration() async {
        guard configured, !isRecording else { return }
        do {
            let restored = try await applyVideoConfiguration(
                requestedVideoConfiguration,
                checkpoint: { try Task.checkCancellation() }
            )
            appliedVideoConfiguration = DualCaptureAppliedVideoConfiguration(
                requested: requestedVideoConfiguration,
                applied: restored.applied,
                frontWidth: restored.frontWidth,
                frontHeight: restored.frontHeight,
                backWidth: restored.backWidth,
                backHeight: restored.backHeight,
                didFallback: restored.didFallback,
                frontFormatID: restored.frontFormatID,
                backFormatID: restored.backFormatID,
                frontFrameRate: restored.frontFrameRate,
                backFrameRate: restored.backFrameRate,
                fallbackReasons: restored.fallbackReasons
            )
            let requestedResolution = requestedVideoConfiguration.resolution.rawValue
            let requestedFPS = String(requestedVideoConfiguration.frameRate)
            let frontAppliedResolution = restored.applied.resolution(for: .front).rawValue
            let backAppliedResolution = restored.applied.resolution(for: .back).rawValue
            let frontAppliedFPS = restored.frontFrameRate.map { String($0) } ?? "unknown"
            let backAppliedFPS = restored.backFrameRate.map { String($0) } ?? "unknown"
            CameraDiagnostics.shared.record("multicam_video_configuration_restored", fields: [
                "requested_resolution": requestedResolution,
                "requested_fps": requestedFPS,
                "front_applied_resolution": frontAppliedResolution,
                "back_applied_resolution": backAppliedResolution,
                "front_applied_fps": frontAppliedFPS,
                "back_applied_fps": backAppliedFPS,
                "fallback_reasons": restored.fallbackReasons.joined(separator: ",")
            ])
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "multicam_video_configuration_restore_failed")
        }
    }

    func setRecordingRotationAngle(
        _ angle: CGFloat,
        physicalOrientation: CameraPhysicalOrientation = .portrait,
        fixedCanvasPreviewRotation: CGFloat? = nil,
        frontRotationOverride: Double? = nil,
        backRotationOverride: Double? = nil
    ) {
        guard !isRecording, !isFinishingRecording, pendingGraphTeardownCount == 0,
              [0, 90, 180, 270].contains(angle) else { return }
        recordingRotationAngle = angle
        self.physicalOrientation = physicalOrientation
        self.fixedCanvasPreviewRotation = fixedCanvasPreviewRotation
        self.frontRotationOverride = frontRotationOverride
        self.backRotationOverride = backRotationOverride
        refreshSensorOrientationResolutions()
        CameraDiagnostics.shared.record("multicam_recording_rotation_changed", fields: [
            "angle": String(describing: angle),
            "physical_orientation": physicalOrientation.rawValue,
            "orientation_epoch": String(orientationEpoch)
        ])
    }

    func setZoomFactor(_ displayFactor: Double, side: DualCaptureCameraSide) throws {
        let device = side == .front ? frontInput?.device : backInput?.device
        guard let device else { throw CaptureError.notConfigured }
        // RELFIX1123: NaN passes min/max and AVFoundation raises on a NaN zoom factor.
        guard displayFactor.isFinite else { throw CaptureError.unsupported("Zoom factor") }
        let multiplier = max(Double(device.displayVideoZoomFactorMultiplier), 0.01)
        let requestedHardwareFactor = displayFactor / multiplier
        let appliedHardwareFactor = min(
            max(requestedHardwareFactor, device.minAvailableVideoZoomFactor),
            device.maxAvailableVideoZoomFactor
        )
        try device.lockForConfiguration()
        device.videoZoomFactor = appliedHardwareFactor
        device.unlockForConfiguration()
        horizonProcessors[side]?.setStabilizationProjection(
            fieldOfView: Double(device.activeFormat.videoFieldOfView), zoom: Double(appliedHardwareFactor))
        CameraDiagnostics.shared.record("multicam_zoom_applied", fields: [
            "side": side.rawValue,
            "device": device.uniqueID,
            "requested_display_factor": String(displayFactor),
            "applied_display_factor": String(Double(appliedHardwareFactor) * multiplier)
        ])
    }

    /// REVCOD2901: resume a graph left stopped by a cancelled operation unless
    /// the superseding operation stops or reconfigures it first.
    func scheduleRestartAfterCancelledOperation() {
        cancelledOperationRestart?.cancel()
        cancelledOperationRestart = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await self?.restartCancelledOperationGraphIfIdle()
        }
    }

    private func restartCancelledOperationGraphIfIdle() {
        cancelledOperationRestart = nil
        guard !sessionWedged, configured, !session.isRunning, !isRecording, !isFinishingRecording,
              pendingGraphTeardownCount == 0 else { return }
        CameraDiagnostics.shared.record("multicam_cancelled_operation_graph_resumed")
        startSessionBounded(phase: "cancelled_operation_resume")
    }

    static let wedgedSessionError = CaptureError.configurationFailed(
        "Multi Camera stopped responding. Close and reopen the app to use it again.")

    /// RELFIX1123: `AVCaptureMultiCamSession.startRunning()` has no timeout and the single-camera
    /// path already bounds it (FSTALL1026A, `SingleCameraSessionRuntime.startRunning(timeout:)`).
    /// Each attempt gets its own queue: a wedged attempt parks its thread for good.
    @discardableResult
    func startSessionBounded(phase: String) -> Bool {
        guard !sessionWedged else { return false }
        if session.isRunning { return true }
        let session = self.session
        let semaphore = DispatchSemaphore(value: 0)
        let attempt = MultiCamStartAttempt()
        DispatchQueue(label: "com.taption.shotguide.multicam-start-\(UUID().uuidString)", qos: .userInitiated).async {
            [weak self] in
            if !session.isRunning { session.startRunning() }
            // RELREVIEW1123: a start that comes back after the watchdog gave up is stopped (the app already
            // reported it), and Multi Camera may be opened again instead of staying off until a relaunch.
            if attempt.finish() {
                session.stopRunning()
                Task { await self?.clearWedge(phase: phase) }
            }
            semaphore.signal()
        }
        // Same bound as `SingleCameraSessionRuntime.startTimeout` (normal start 0.6 s on iPhone 18).
        let seconds = 4.0
        guard semaphore.wait(timeout: .now() + seconds) == .success else {
            guard attempt.timeOut() else { return true }   // it came back just now
            sessionWedged = true
            CameraDiagnostics.shared.record("multicam_session_start_watchdog_fired", fields: [
                "phase": phase, "timeout_ms": String(Int(seconds * 1000)), "session_running": "wedged"
            ])
            return false
        }
        return true
    }

    private func clearWedge(phase: String) async {
        guard sessionWedged else { return }
        sessionWedged = false
        CameraDiagnostics.shared.record("multicam_session_start_recovered", fields: ["phase": phase])
        // RELREVIEW1123: stop()/reset() skipped their teardown while wedged; run it now so the next open
        // configures a fresh graph instead of reusing stale preview attachments and delegates.
        // A start in the meantime waits for this teardown (`waitForGraphTeardown`).
        try? await reset()
    }

    func stop() async throws {
        pendingGraphTeardownCount += 1
        defer { completeGraphTeardown() }
        cancelNightSceneMonitor()
        cancelledOperationRestart?.cancel()
        cancelledOperationRestart = nil
        // RELFIX1123: stopRunning() on a wedged session waits on the same stuck media service.
        guard !sessionWedged else { return }
        if isFinishingRecording {
            await withCheckedContinuation { recordingFinalizationWaiters.append($0) }
        }
        var recordingError: Error?
        if isRecording {
            do {
                _ = try await stopRecording()
            } catch {
                recordingError = error
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "multicam_recording_stop_failed_during_teardown"
                )
            }
        }
        frontVideoDelegate?.stopAcceptingVideoCallbacks()
        backVideoDelegate?.stopAcceptingVideoCallbacks()
        graph.stopRunning()
        frontQueue.sync {}
        backQueue.sync {}
        stopHorizonProcessors()
        horizonMode = .off
        horizonCaptureRotationDegrees = nil
        receivedMemoryWarning = false
        CameraDiagnostics.shared.record("multicam_session_stopped")
        if let recordingError { throw recordingError }
    }

    func reset() async throws {
        // Hold the outer lease across stop() and the subsequent graph reset.
        pendingGraphTeardownCount += 1
        defer { completeGraphTeardown() }
        var stopError: Error?
        do {
            try await stop()
        } catch {
            stopError = error
        }
        // RELFIX1123: resetting the graph begins a configuration on the wedged session.
        guard !sessionWedged else { return }
        for connections in previewConnectionAttachments.values {
            graph.detachPreviewConnections(connections)
        }
        previewConnectionAttachments.removeAll(keepingCapacity: false)
        graph.resetGraph()
        delegates.removeAll(keepingCapacity: false)
        recorder = nil
        appliedVideoConfiguration = nil
        requestedFrontDeviceID = nil
        requestedBackDeviceID = nil
        frontRotationOverride = nil
        backRotationOverride = nil
        frontSensorDriver.setOrientationResolution(nil)
        backSensorDriver.setOrientationResolution(nil)
        frontSensorDriver.discardBufferedFrames()
        backSensorDriver.discardBufferedFrames()
        CameraDiagnostics.shared.record("multicam_graph_reset")
        if let stopError { throw stopError }
    }

    private func waitForGraphTeardown() async {
        while pendingGraphTeardownCount > 0 {
            await withCheckedContinuation { graphTeardownWaiters.append($0) }
        }
    }

    private func completeGraphTeardown() {
        pendingGraphTeardownCount -= 1
        guard pendingGraphTeardownCount == 0 else { return }
        let waiters = graphTeardownWaiters
        graphTeardownWaiters.removeAll(keepingCapacity: false)
        waiters.forEach { $0.resume() }
    }

    private func resourceDecision() -> ResourceDecision {
        let resourceCosts = configured ? graph.resourceCostSnapshot() : nil
        return resourceGovernor.decide(snapshot: ResourceSnapshot(
            activeProcessorCount: ProcessInfo.processInfo.activeProcessorCount,
            thermalState: Self.resourceThermalState(ProcessInfo.processInfo.thermalState),
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            hardwareCost: resourceCosts?.hardwareCost,
            systemPressureCost: resourceCosts?.systemPressureCost,
            droppedFrameRate: frameTelemetry.intervalDroppedFrameRateAndReset(),
            encoderBackPressure: recorder?.backPressureRate() ?? 0,
            memoryWarning: receivedMemoryWarning,
            memoryPressure: CameraDiagnostics.currentMemoryPressure
        ))
    }

    func currentStorageBudget() -> DualCaptureStorageBudget {
        var reservedBitsPerSecond = DualCaptureStorageBudget.defaultContainerOverheadBitsPerSecond
        if frontAudioRouteID != nil {
            reservedBitsPerSecond += 192_000
        }
        if backAudioRouteID != nil {
            reservedBitsPerSecond += 192_000
        }
        for route in audioRoutes where route.descriptor.role == .unused {
            reservedBitsPerSecond += 1_536_000
        }
        return DualCaptureStorageBudget(
            measuredWriteBytesPerSecond: CameraDiagnostics.shared
                .runtimeResourceSnapshot?
                .measuredStorageWriteBytesPerSecond,
            reservedNonVideoBitsPerSecond: reservedBitsPerSecond
        )
    }

    private func constrainedConfiguration(
        _ configuration: DualCaptureVideoConfiguration,
        decision: ResourceDecision
    ) -> DualCaptureVideoConfiguration {
        MultiCameraResourceTierPolicy.constrainedConfiguration(
            configuration.multiCameraRuntimeValue,
            decision: decision
        ).dualCaptureValue
    }

    private func recordResourceDecision(_ decision: ResourceDecision) {
        CameraDiagnostics.shared.record("multicam_resource_decision", fields: [
            "tier": decision.tier.rawValue,
            "workers": String(decision.maxConcurrentWorkers),
            "high_cost_preview": String(decision.usesHighCostPreview),
            "machine_learning": String(decision.usesMachineLearning),
            "reduce_fps": String(decision.shouldReduceFrameRate),
            "reduce_resolution": String(decision.shouldReduceResolution),
            "safe_finish": String(decision.shouldSafelyFinishRecording),
            "reasons": decision.reasons.joined(separator: ",")
        ])
    }

    private static func resourceThermalState(
        _ state: ProcessInfo.ThermalState
    ) -> DeviceThermalState {
        switch state {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: .serious
        }
    }

    func focusAndExpose(at devicePoint: CGPoint, side: DualCaptureCameraSide) throws {
        let device = switch side {
        case .front: frontInput?.device
        case .back: backInput?.device
        }
        guard let device else { throw CaptureError.notConfigured }
        // RELFIX1123: NaN passes min/max; a NaN point of interest raises in AVFoundation.
        guard devicePoint.x.isFinite, devicePoint.y.isFinite else { throw CaptureError.unsupported("Focus point") }
        let point = CGPoint(
            x: min(max(devicePoint.x, 0), 1),
            y: min(max(devicePoint.y, 0), 1)
        )
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if device.isFocusPointOfInterestSupported {
            device.focusPointOfInterest = point
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            } else if device.isFocusModeSupported(.autoFocus) {
                device.focusMode = .autoFocus
            }
        }
        if device.isExposurePointOfInterestSupported {
            device.exposurePointOfInterest = point
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            } else if device.isExposureModeSupported(.autoExpose) {
                device.exposureMode = .autoExpose
            }
        }
        CameraDiagnostics.shared.record("multicam_focus_exposure_requested", fields: [
            "side": side == .front ? "front" : "back",
            "x": String(describing: point.x),
            "y": String(describing: point.y)
        ])
    }

    func setTorchLevel(_ level: Float, side: DualCaptureCameraSide) throws {
        let device = switch side {
        case .front: frontInput?.device
        case .back: backInput?.device
        }
        guard let device else { throw CaptureError.notConfigured }
        guard device.hasTorch else { throw CaptureError.unsupported("Selected camera torch") }
        // RELFIX1123: NaN passes min/max and reaches setTorchModeOn(level:).
        let clamped = level.isFinite ? min(max(level, 0), 1) : 0
        CameraDiagnostics.shared.record("torch_call", fields: [
            "source": "multicam_setTorchLevel", "level": String(clamped), "before_active": String(device.isTorchActive)
        ])
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if clamped == 0 {
            device.torchMode = .off
        } else {
            try device.setTorchModeOn(level: clamped)
        }
        CameraDiagnostics.shared.record("multicam_torch_changed", fields: [
            "side": side == .front ? "front" : "back",
            "level": String(clamped)
        ])
    }

    /// APRALL2801: drive the physical variable aperture on one MultiCam device
    /// (iPhone 18 Pro Max class). Aperture-priority custom exposure with the
    /// duration/ISO left on Auto so MultiCam keeps balanced brightness. When the
    /// effect is off, or the hardware is fixed-aperture, the device is returned
    /// to continuous auto exposure (which unlocks the aperture). On every current
    /// shipping MultiCam device the capability guard fails and this is a no-op.
    // APRAUT1007: the top control represents the primary rear input in a pair.
    func apertureReading(for request: CameraApertureReadbackRequest) -> CameraDeviceApertureReading? {
        guard !Task.isCancelled, configured, session.isRunning,
              // APRREV1007: warm reuse retains the original request IDs; validate
              // explicit selection against the inputs that actually own this graph.
              (request.backLensID == nil || backInput?.device.uniqueID == request.backLensID),
              (request.frontLensID == nil || frontInput?.device.uniqueID == request.frontLensID),
              let device = backInput?.device else { return nil }
        return CameraDeviceApertureReading(device: device)
    }

    func setHardwareAperture(fNumber: Float, enabled: Bool, side: DualCaptureCameraSide) throws {
        let device = side == .front ? frontInput?.device : backInput?.device
        guard let device else { throw CaptureError.notConfigured }
        guard #available(iOS 27, *) else { return }
        let format = device.activeFormat
        let minAperture = format.minLensAperture
        let maxAperture = format.maxLensAperture
        guard maxAperture > minAperture + 0.01 else { return }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if enabled, device.isExposureModeSupported(.custom) {
            let target = min(max(fNumber, minAperture), maxAperture)
            guard format.supportsExposureModeCustom(
                lensAperture: target,
                duration: AVCaptureDevice.autoExposureDuration,
                iso: AVCaptureDevice.autoISO
            ) else { return }
            device.setExposureModeCustom(
                lensAperture: target,
                duration: AVCaptureDevice.autoExposureDuration,
                iso: AVCaptureDevice.autoISO
            ) { syncTime in
                CameraDiagnostics.shared.record("multicam_hardware_aperture_applied", fields: [
                    "side": side == .front ? "front" : "back",
                    "requested": String(fNumber),
                    "target": String(target),
                    "applied": String(device.lensAperture),
                    "sync_seconds": String(CMTimeGetSeconds(syncTime))
                ])
            }
        } else if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
    }

    private func requestAuthorization() async throws {
        let videoStatus = await CameraHardwareDiscovery.requestAuthorization(for: .video)
        CameraDiagnostics.shared.record("multicam_video_authorization", fields: [
            "status": videoStatus.rawValue
        ])
        switch videoStatus {
        case .authorized:
            break
        case .restricted:
            throw CaptureError.cameraRestricted
        case .denied, .notDetermined:
            throw CaptureError.cameraDenied
        case .unavailable:
            throw CaptureError.cameraDenied
        }

        guard CameraHardwareDiscovery.defaultAudioDevice() != nil else {
            CameraDiagnostics.shared.record("multicam_audio_authorization", fields: [
                "status": "no_audio_device"
            ])
            return
        }
        let audioStatus = await CameraHardwareDiscovery.requestAuthorization(for: .audio)
        CameraDiagnostics.shared.record("multicam_audio_authorization", fields: [
            "status": audioStatus.rawValue
        ])
    }

    /// EXTMIC1104: capture's own audio configuration stays on the built-in array, so a connected
    /// wired microphone needs the app to own the session and select it. Without one nothing here
    /// changes. An input plugged in while the graph is live is picked up on the next graph build.
    private func prepareExternalAudioInput() {
        let audio = AVAudioSession.sharedInstance()
        // availableInputs only lists recording inputs under an active recording category.
        let previousCategory = audio.category
        let previousMode = audio.mode
        let previousOptions = audio.categoryOptions
        if !AirPodsTrackRecorder.shared.isActive {
            try? audio.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try? audio.setActive(true)
        }
        guard !AirPodsTrackRecorder.shared.isActive,
              let external = audio.availableInputs?.first(where: CaptureMicrophoneConfiguration.isExternalWired)
                ?? audio.currentRoute.inputs.first(where: CaptureMicrophoneConfiguration.isExternalWired) else {
            if !AirPodsTrackRecorder.shared.isActive {
                try? audio.setActive(false, options: .notifyOthersOnDeactivation)
                try? audio.setCategory(previousCategory, mode: previousMode, options: previousOptions)
            }
            if graph.prefersExternalAudioInput {
                session.automaticallyConfiguresApplicationAudioSession = true
            }
            graph.prefersExternalAudioInput = false
            return
        }
        do {
            session.usesApplicationAudioSession = true
            session.automaticallyConfiguresApplicationAudioSession = false
            try audio.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try audio.setActive(true)
            try audio.setPreferredInput(external)
            graph.prefersExternalAudioInput = true
            CaptureMicrophoneConfiguration.requestStereoFromExternalInput(audioSession: audio)
            CameraDiagnostics.shared.record(
                "multicam_external_mic_selected",
                fields: CaptureMicrophoneConfiguration.routeReadback(audio)
            )
        } catch {
            session.automaticallyConfiguresApplicationAudioSession = true
            graph.prefersExternalAudioInput = false
            CameraDiagnostics.shared.record(error: error, event: "multicam_external_mic_failed")
        }
    }

    private func configureIfNeeded(
        frontDeviceID: String?,
        backDeviceID: String?
    ) throws {
        guard !configured else { return }
        let discovery = discoverCameraPair(
            preferredFrontDeviceID: frontDeviceID,
            preferredBackDeviceID: backDeviceID
        )
        guard let front = discovery.front, let back = discovery.back else {
            throw CaptureError.unsupported("The selected MultiCam sensor combination could not be found.")
        }
        guard discovery.isSupportedPair else {
            throw CaptureError.unsupported("The selected MultiCam sensor combination cannot be used at the same time.")
        }
        do {
            try graph.configureIfNeeded(
                front: front,
                back: back,
                frontVideoDelegate: frontSensorDriver,
                backVideoDelegate: backSensorDriver
            )
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "multicam_graph_configuration_failed")
            throw Self.mapRuntimeError(error)
        }
        refreshSensorOrientationResolutions()
        installAudioWaveformDelegates()
        // NGHTHZ2801: enable automatic low-light (night) boost on both MultiCam
        // constituent devices so night mode applies to multi capture as well.
        for device in [front, back] where device.isLowLightBoostSupported {
            if (try? device.lockForConfiguration()) != nil {
                device.automaticallyEnablesLowLightBoostWhenAvailable = true
                device.unlockForConfiguration()
            }
        }
        recordLowLightVideoNoiseReductionReadback()
        startNightSceneMonitorIfNeeded()
    }

    // MARK: Night scene (NIGHTAUTO1027)

    private func recordLowLightVideoNoiseReductionReadback() {
        guard #available(iOS 27.0, *) else { return }
        var fields: [String: String] = [:]
        for (side, output) in [("front", frontOutput), ("back", backOutput)] {
            let connection = output.connection(with: .video)
            fields["\(side)_supported"] = connection.map { String($0.isLowLightVideoNoiseReductionSupported) } ?? "none"
            fields["\(side)_enabled"] = connection.map { String($0.isLowLightVideoNoiseReductionEnabled) } ?? "none"
        }
        CameraDiagnostics.shared.record("multicam_low_light_video_noise_reduction", fields: fields)
    }

    private func startNightSceneMonitorIfNeeded() {
        guard nightSceneTask == nil else { return }
        nightSceneTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: NightScenePolicy.sampleInterval)
                await self?.evaluateNightScenes()
            }
        }
    }

    /// Stops the monitor and puts back what night changed, so a later session on the same
    /// device starts from its own defaults.
    private func cancelNightSceneMonitor() {
        nightSceneTask?.cancel()
        nightSceneTask = nil
        for device in [frontInput?.device, backInput?.device].compactMap({ $0 })
            where nightSceneStates[device.uniqueID]?.isNight == true {
            applyNight(false, to: device, ev100: nil, side: nil)
        }
        nightSceneStates.removeAll()
        nightExposureBaselines.removeAll()
    }

    private func evaluateNightScenes() {
        // A brightness step in the middle of a take is worse than a late switch.
        guard configured, !isRecording else { return }
        for (side, device) in [("front", frontInput?.device), ("back", backInput?.device)] {
            guard let device, device.exposureMode == .continuousAutoExposure else { continue }
            let id = device.uniqueID
            let state = nightSceneStates[id] ?? NightScenePolicy.State()
            let ev100 = NightScenePolicy.sceneEV100(NightSceneMeasurement(
                iso: Double(device.iso),
                exposureDurationSeconds: CMTimeGetSeconds(device.exposureDuration),
                lensAperture: Double(device.lensAperture),
                appliedExposureBias: Double(device.exposureTargetBias)
            ))
            let next = NightScenePolicy.update(state, ev100: ev100)
            nightSceneStates[id] = next
            guard next.isNight != state.isNight else { continue }
            applyNight(next.isNight, to: device, ev100: ev100, side: side)
        }
    }

    /// MultiCam never sets a user exposure bias, so the night lift is applied over zero, and
    /// the auto-exposure ceiling may use the whole frame interval (the frame rate is kept).
    private func applyNight(_ isNight: Bool, to device: AVCaptureDevice, ev100: Double?, side: String?) {
        guard (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        let id = device.uniqueID
        if device.exposureMode == .continuousAutoExposure {
            device.setExposureTargetBias(Float(NightScenePolicy.exposureBias(
                userBias: 0,
                isNight: isNight,
                minimum: Double(device.minExposureTargetBias),
                maximum: Double(device.maxExposureTargetBias)
            )), completionHandler: nil)
        }
        if let baseline = nightExposureBaselines[id], baseline.format !== device.activeFormat {
            nightExposureBaselines.removeValue(forKey: id)
        }
        if isNight {
            let baselineSeconds = CMTimeGetSeconds(nightExposureBaselines[id]?.duration ?? device.activeMaxExposureDuration)
            if let ceiling = NightScenePolicy.maximumExposureDuration(
                isNight: true,
                frameDurationSeconds: CMTimeGetSeconds(device.activeVideoMinFrameDuration),
                baselineSeconds: baselineSeconds,
                formatMinimumSeconds: CMTimeGetSeconds(device.activeFormat.minExposureDuration),
                formatMaximumSeconds: CMTimeGetSeconds(device.activeFormat.maxExposureDuration)
            ) {
                if nightExposureBaselines[id] == nil {
                    nightExposureBaselines[id] = (device.activeFormat, device.activeMaxExposureDuration)
                }
                // RELREVIEW1122: clamped on the CMTime (EXPCLAMP1121); the rounded seconds could pass the format's maximum.
                device.activeMaxExposureDuration = CameraCaptureService.exposureDuration(seconds: ceiling, in: device.activeFormat)
            }
        } else if let baseline = nightExposureBaselines.removeValue(forKey: id) {
            device.activeMaxExposureDuration = baseline.duration
        }
        CameraDiagnostics.shared.record("multicam_night_scene_mode_changed", fields: [
            "is_night": String(isNight),
            "side": side ?? "teardown",
            "scene_ev100": ev100.map { String(format: "%.2f", $0) } ?? "none",
            "approx_lux": ev100.map { String(format: "%.1f", NightScenePolicy.approximateLux(ev100: $0)) } ?? "none",
            "iso": String(device.iso),
            "exposure_seconds": String(CMTimeGetSeconds(device.exposureDuration)),
            "target_bias": String(device.exposureTargetBias),
            "max_exposure_seconds": String(CMTimeGetSeconds(device.activeMaxExposureDuration)),
            "device": id
        ])
    }

    static func descriptor(_ device: AVCaptureDevice) -> DualCaptureDeviceDescriptor {
        let position: DualCaptureDeviceDescriptor.Position = switch device.position {
        case .front: .front
        case .back: .back
        default: .unspecified
        }
        let deviceType: DualCaptureDeviceDescriptor.DeviceType = switch device.deviceType {
        case .builtInWideAngleCamera: .wide
        case .builtInUltraWideCamera: .ultraWide
        case .builtInTrueDepthCamera: .trueDepth
        case .builtInTelephotoCamera: .telephoto
        default: .other
        }
        return DualCaptureDeviceDescriptor(
            id: device.uniqueID,
            position: position,
            deviceType: deviceType,
            isVirtual: device.isVirtualDevice
        )
    }

    static func deviceSummary(_ device: AVCaptureDevice) -> String {
        MultiCameraCaptureGraphRuntime.deviceSummary(device)
    }

    private static func mapRuntimeError(_ error: Error) -> Error {
        guard let error = error as? MultiCameraModeRuntimeError else { return error }
        switch error {
        case .unsupported(let reason):
            let message: String
            switch reason {
            case "graph_input_output_unavailable":
                message = "The front and back multi-camera graph could not be configured."
            case "video_input_port_missing":
                message = "The video input port could not be found."
            case "video_connection_unavailable":
                message = "The multi-camera video connection could not be configured."
            case "no_multicam_format":
                message = "The selected sensor has no MultiCam-supported format."
            default:
                message = reason
            }
            return CaptureError.unsupported(message)
        case .configurationFailed(let message): return CaptureError.configurationFailed(message)
        case .alreadyRecording: return CaptureError.alreadyRecording
        case .cameraDenied: return CaptureError.cameraDenied
        case .cameraRestricted: return CaptureError.cameraRestricted
        case .captureFailed(let message): return CaptureError.captureFailed(message)
        case .notConfigured: return CaptureError.notConfigured
        case .notRecording: return CaptureError.notRecording
        }
    }

    func makeTakeDirectory() throws -> URL {
        try DualCaptureTakeStorage.makeTakeDirectory()
    }
}

/// RELREVIEW1123: who ended a bounded Multi Camera start first, the start itself or the watchdog.
final class MultiCamStartAttempt: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private var timedOut = false

    /// The start returned. True when the watchdog had already given up on it.
    func finish() -> Bool {
        lock.lock(); defer { lock.unlock() }
        finished = true
        return timedOut
    }

    /// The watchdog fired. False when the start returned in the meantime.
    func timeOut() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !finished else { return false }
        timedOut = true
        return true
    }
}
