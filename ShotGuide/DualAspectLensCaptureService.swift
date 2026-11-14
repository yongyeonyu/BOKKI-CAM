// RFC0081006: the existing Dual Aspect actor and runtime keep their lifecycle ownership.
@preconcurrency import AVFoundation
import CameraCore
import CameraHardwareKit
import DualAspectModeRuntime
import Foundation
import MultiCameraModes

/// Owns the independent physical-camera pair used by Dual Aspect. Distinct
/// front/rear or rear/rear lenses use the MultiCam graph; shared source crops
/// stay in the single-sensor graph owned by the controller.
actor DualAspectLensCaptureService {
    nonisolated let verticalSensorDriver: CameraSensorDriver
    nonisolated let horizontalSensorDriver: CameraSensorDriver

    private let runtime: DualAspectCaptureRuntime
    private let videoProcessor = DualAspectVideoProcessor()
    private var audioWaveformMeter: AudioWaveformMeter?
    private var recordingMetadataSnapshot: CaptureMetadataSnapshot?
    private var verticalResolution = CaptureVideoResolution.hd1080
    private var horizontalResolution = CaptureVideoResolution.hd1080
    private var verticalFrameRate = 30.0
    private var horizontalFrameRate = 30.0
    private var verticalCropCenter = CGPoint(x: 0.5, y: 0.5)
    private var horizontalCropCenter = CGPoint(x: 0.5, y: 0.5)
    private var sourcePolicy: DualAspectSourcePolicy = .independentSensors
    private var usesHorizonLevelRotation = true
    private var sensorRotationOverrides: [MultiCameraRole: Double] = [:]

    init() {
        let vertical = CameraSensorDriver(bufferLimit: 1, diagnosticLabel: "dual_aspect_vertical")
        let horizontal = CameraSensorDriver(bufferLimit: 1, diagnosticLabel: "dual_aspect_horizontal")
        verticalSensorDriver = vertical
        horizontalSensorDriver = horizontal
        runtime = DualAspectCaptureRuntime(
            verticalFrameSink: vertical,
            horizontalFrameSink: horizontal,
            recordDiagnostic: { event, fields in
                CameraDiagnostics.shared.record(event, fields: fields)
            }
        )
    }

    /// GRIDNIGHT1112: the Dual Aspect session, recognised without waiting on the actor.
    nonisolated func owns(_ object: AnyObject) -> Bool { runtime.owns(object) }

    func setAudioWaveformMeter(_ meter: AudioWaveformMeter) async {
        audioWaveformMeter = meter
        await runtime.setWaveformSampleHandler(
            Self.waveformHandler(for: meter),
            generation: meter.currentGeneration(),
            generationProvider: { meter.currentGeneration() }
        )
    }

    func setRotationAngle(
        _ angle: CGFloat,
        physicalOrientation: CameraPhysicalOrientation = .portrait,
        usesHorizonLevelRotation: Bool = true,
        sensorRotationOverrides: [MultiCameraRole: Double] = [:],
        fixedCanvasPreviewRotation: Double? = nil
    ) async {
        self.usesHorizonLevelRotation = usesHorizonLevelRotation
        self.sensorRotationOverrides = sensorRotationOverrides
        await runtime.setRotationAngle(
            angle,
            physicalOrientation: physicalOrientation,
            usesHorizonLevelRotation: usesHorizonLevelRotation,
            sensorRotationOverrides: sensorRotationOverrides,
            fixedCanvasPreviewRotation: fixedCanvasPreviewRotation
        )
    }

    func setPanePresentation(
        verticalMirror: Bool,
        horizontalMirror: Bool,
        verticalOrientation: CameraPhysicalOrientation,
        horizontalOrientation: CameraPhysicalOrientation
    ) async {
        await runtime.setPanePresentation(
            verticalMirror: verticalMirror,
            horizontalMirror: horizontalMirror,
            verticalOrientation: verticalOrientation,
            horizontalOrientation: horizontalOrientation
        )
    }

    func apertureReading() async -> CameraDeviceApertureReading? {
        await runtime.primaryApertureReading()
    }

    func configureAutomaticMacro() async throws -> Bool {
        try await runtime.configureAutomaticMacro()
    }

    func focusAndExpose(at devicePoint: CGPoint, pane: DualAspectPreviewPane) async throws {
        do {
            try await runtime.focusAndExpose(
                at: devicePoint,
                pane: pane == .vertical ? .vertical : .horizontal
            )
        } catch {
            throw Self.mapRuntimeError(error)
        }
    }

    func supportReport(
        verticalLensID: String?,
        horizontalLensID: String?,
        sourcePolicy: DualAspectSourcePolicy? = nil
    ) async -> DualAspectLensSupportReport {
        let report = await runtime.supportReport(
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            sourcePolicy: sourcePolicy
        )
        return Self.appReport(from: report)
    }

    func start(
        verticalLensID: String?,
        horizontalLensID: String?,
        verticalResolution: CaptureVideoResolution,
        horizontalResolution: CaptureVideoResolution,
        verticalFrameRate: Double,
        horizontalFrameRate: Double,
        verticalCropCenter: CGPoint,
        horizontalCropCenter: CGPoint,
        rotationAngle: CGFloat,
        physicalOrientation: CameraPhysicalOrientation,
        sourcePolicy: DualAspectSourcePolicy = .independentSensors,
        verticalMirror: Bool = false,
        horizontalMirror: Bool = false,
        verticalOrientation: CameraPhysicalOrientation = .landscapeRight,
        horizontalOrientation: CameraPhysicalOrientation = .portraitUpsideDown,
        checkpoint: MultiCamOperationCheckpoint = { try Task.checkCancellation() }
    ) async throws -> DualAspectLensSupportReport {
        self.verticalResolution = verticalResolution
        self.horizontalResolution = horizontalResolution
        self.verticalFrameRate = verticalFrameRate
        self.horizontalFrameRate = horizontalFrameRate
        self.verticalCropCenter = verticalCropCenter
        self.horizontalCropCenter = horizontalCropCenter
        self.sourcePolicy = sourcePolicy
        let request = DualAspectCaptureRequest(
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            verticalResolution: Self.runtimeResolution(verticalResolution),
            horizontalResolution: Self.runtimeResolution(horizontalResolution),
            verticalFrameRate: verticalFrameRate,
            horizontalFrameRate: horizontalFrameRate,
            verticalCropCenter: verticalCropCenter,
            horizontalCropCenter: horizontalCropCenter,
            rotationAngle: rotationAngle,
            physicalOrientation: physicalOrientation,
            sourcePolicy: sourcePolicy,
            verticalMirror: verticalMirror,
            horizontalMirror: horizontalMirror,
            verticalOrientation: verticalOrientation,
            horizontalOrientation: horizontalOrientation,
            usesHorizonLevelRotation: usesHorizonLevelRotation,
            sensorRotationOverrides: sensorRotationOverrides
        )
        do {
            return Self.appReport(from: try await runtime.start(request: request, checkpoint: checkpoint))
        } catch {
            throw Self.mapRuntimeError(error)
        }
    }

    func startRecording(
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        commonEpoch: UInt64? = nil,
        storagePolicy: CaptureOutputStoragePolicy = .processedOnly,
        savePerRouteWAV: Bool = false
    ) async throws {
        let directory = try makeTakeDirectory()
        let meter = audioWaveformMeter
        let request = DualAspectRecordingRequest(
            verticalURL: directory.appendingPathComponent("vertical-9x16.mov"),
            horizontalURL: directory.appendingPathComponent("horizontal-16x9.mov"),
            savePerRouteWAV: savePerRouteWAV,
            storagePolicy: storagePolicy,
            commonEpoch: commonEpoch
        )
        let adapters = DualAspectRecordingAdapters(
            metadataItems: { device, role in
                dualCaptureMetadataItems(
                    snapshot: metadataSnapshot,
                    cameraFields: publicCameraMetadataFields(for: device),
                    role: role
                )
            },
            recordDiagnostic: { event, fields in
                CameraDiagnostics.shared.record(event, fields: fields)
            },
            recordDiagnosticError: { error, event, fields in
                CameraDiagnostics.shared.record(error: error, event: event, fields: fields)
            },
            captureError: { CaptureError.captureFailed($0) },
            waveformSample: meter.map(Self.waveformHandler(for:)),
            waveformGeneration: meter?.currentGeneration() ?? 0
        )
        do {
            try await runtime.startRecording(request: request, adapters: adapters)
            recordingMetadataSnapshot = metadataSnapshot
        } catch {
            throw Self.mapRuntimeError(error)
        }
    }

    func setExternalAudioSessionManaged(_ managed: Bool) async {
        await runtime.setExternalAudioSessionManaged(managed)
    }

    func recordingAudioHostOrigin() async -> Double? {
        await runtime.recordingAudioHostOrigin()
    }

    func stopRecording(deferPostProcessing: Bool = false) async throws -> DualCaptureTake {
        do {
            let raw = try await runtime.stopRecording()
            let recording = raw.recording
            // AUDIT1113 (A4): one output ended early while the other kept recording; both are saved.
            MultiCamCaptureService.noticePartialSides(
                recording.partialSideReasons, alignmentSkipped: recording.alignmentSkippedReasons)
            if deferPostProcessing {
                let appliedConfiguration = raw.appliedConfiguration.map(Self.appReadback(from:))
                let manifest = DualCaptureSyncManifest(
                    commonStartSeconds: recording.commonStartSeconds,
                    frontFirstSampleSeconds: recording.frontFirstSampleSeconds,
                    backFirstSampleSeconds: recording.backFirstSampleSeconds,
                    audioFirstSampleSeconds: recording.audioFirstSampleSeconds,
                    frontFrameCount: recording.frontFrameCount,
                    backFrameCount: recording.backFrameCount,
                    audioSampleCount: recording.audioSampleCount,
                    frontVideoURL: recording.frontVideoURL,
                    backVideoURL: recording.backVideoURL,
                    audioURL: recording.audioURL,
                    audioStems: recording.audioStems,
                    recordingConfiguration: recording.recordingConfiguration,
                    audioRoutingPlan: raw.audioRoutingPlan,
                    commonEpoch: raw.commonEpoch,
                    sourcePolicy: raw.sourcePolicy,
                    resultRoles: ["vertical", "horizontal"],
                    appliedConfiguration: appliedConfiguration
                )
                manifest.writeSidecar(in: recording.frontVideoURL.deletingLastPathComponent())
                recordingMetadataSnapshot = nil
                return DualCaptureTake(
                    frontVideoURL: recording.frontVideoURL,
                    backVideoURL: recording.backVideoURL,
                    audioURL: recording.audioURL,
                    audioStemURLs: recording.audioStems.compactMap(\.fileURL),
                    stagingAudioFilesByRouteID: raw.stagingAudioFilesByRouteID,
                    manifest: manifest,
                    readback: nil
                )
            }
            let derivatives = try await videoProcessor.process(
                verticalSourceURL: recording.frontVideoURL,
                horizontalSourceURL: recording.backVideoURL,
                verticalResolution: verticalResolution,
                horizontalResolution: horizontalResolution,
                verticalCenter: verticalCropCenter,
                horizontalCenter: horizontalCropCenter,
                metadataSnapshot: recordingMetadataSnapshot
            )
            recordingMetadataSnapshot = nil
            let appliedConfiguration = raw.appliedConfiguration.map(Self.appReadback(from:))
            let manifest = DualCaptureSyncManifest(
                commonStartSeconds: recording.commonStartSeconds,
                frontFirstSampleSeconds: recording.frontFirstSampleSeconds,
                backFirstSampleSeconds: recording.backFirstSampleSeconds,
                audioFirstSampleSeconds: recording.audioFirstSampleSeconds,
                frontFrameCount: recording.frontFrameCount,
                backFrameCount: recording.backFrameCount,
                audioSampleCount: recording.audioSampleCount,
                frontVideoURL: derivatives.vertical.fileURL,
                backVideoURL: derivatives.horizontal.fileURL,
                audioURL: recording.audioURL,
                audioStems: recording.audioStems,
                recordingConfiguration: recording.recordingConfiguration,
                audioRoutingPlan: raw.audioRoutingPlan,
                commonEpoch: raw.commonEpoch,
                sourcePolicy: raw.sourcePolicy,
                resultRoles: ["vertical", "horizontal"],
                appliedConfiguration: appliedConfiguration
            )
            manifest.writeSidecar(in: derivatives.vertical.fileURL.deletingLastPathComponent())
            return DualCaptureTake(
                frontVideoURL: derivatives.vertical.fileURL,
                backVideoURL: derivatives.horizontal.fileURL,
                audioURL: recording.audioURL,
                audioStemURLs: recording.audioStems.compactMap(\.fileURL),
                stagingAudioFilesByRouteID: raw.stagingAudioFilesByRouteID,
                manifest: manifest,
                readback: nil
            )
        } catch {
            throw Self.mapRuntimeError(error)
        }
    }

    func stop() async throws {
        do {
            try await runtime.stop()
        } catch {
            throw Self.mapRuntimeError(error)
        }
    }

    private static func waveformHandler(for meter: AudioWaveformMeter) -> DualAspectWaveformSampleHandler {
        { sampleBuffer, routeID, label, isShared, generation in
            meter.consume(
                sampleBuffer,
                routeID: routeID,
                label: label,
                isShared: isShared,
                generation: generation
            )
        }
    }

    private static func runtimeResolution(
        _ resolution: CaptureVideoResolution
    ) -> DualAspectCaptureResolution {
        DualAspectCaptureResolution(width: resolution.width, height: resolution.height)
    }

    private static func appResolution(
        _ resolution: DualAspectCaptureResolution
    ) -> CaptureVideoResolution {
        CaptureVideoResolution(width: resolution.width, height: resolution.height)
    }

    private static func appResolution(
        _ resolution: DualAspectCaptureResolution?
    ) -> CaptureVideoResolution? {
        resolution.map { appResolution($0) }
    }

    private static func appReadback(
        from readback: DualAspectRuntimeReadback
    ) -> DualAspectCaptureReadback {
        DualAspectCaptureReadback(
            sourcePolicy: readback.sourcePolicy,
            verticalLensID: readback.verticalLensID,
            horizontalLensID: readback.horizontalLensID,
            requestedVerticalResolution: Self.appResolution(readback.requestedVerticalResolution),
            requestedHorizontalResolution: Self.appResolution(readback.requestedHorizontalResolution),
            appliedVerticalResolution: Self.appResolution(readback.appliedVerticalResolution),
            appliedHorizontalResolution: Self.appResolution(readback.appliedHorizontalResolution),
            requestedVerticalFrameRate: readback.requestedVerticalFrameRate,
            requestedHorizontalFrameRate: readback.requestedHorizontalFrameRate,
            appliedVerticalFrameRate: readback.appliedVerticalFrameRate,
            appliedHorizontalFrameRate: readback.appliedHorizontalFrameRate,
            verticalFormatID: readback.verticalFormatID,
            horizontalFormatID: readback.horizontalFormatID,
            verticalMirror: readback.verticalMirror,
            horizontalMirror: readback.horizontalMirror,
            verticalOrientation: readback.verticalOrientation,
            horizontalOrientation: readback.horizontalOrientation,
            commonEpoch: readback.commonEpoch,
            fallbackReasons: readback.fallbackReasons
        )
    }

    private static func appReport(
        from report: DualAspectRuntimeSupportReport
    ) -> DualAspectLensSupportReport {
        DualAspectLensSupportReport(
            isSupported: report.isSupported,
            verticalLensID: report.verticalLensID,
            horizontalLensID: report.horizontalLensID,
            hardwareCost: report.hardwareCost,
            systemPressureCost: report.systemPressureCost,
            reason: report.issue.map(reason(for:)),
            sourcePolicy: report.sourcePolicy,
            appliedConfiguration: report.appliedConfiguration.map(appReadback(from:))
        )
    }

    private static func reason(for issue: DualAspectRuntimeSupportIssue) -> String {
        switch issue {
        case .lensesRequired: "Both the portrait and landscape lenses must be selected."
        case .deviceNotFound: "The selected physical lens could not be found on this device."
        case .sharedSourceMismatch: "Shared sensor crop mode must use one and the same source."
        case .duplicateIndependentSource:
            "Independent sensor mode cannot use the same physical device for both panes. Switch to shared sensor crop."
        case .multiCamUnavailable: "This device does not support independent sensor multi-camera."
        case .noMultiCamFormats: "The selected lens does not offer a video format for independent sensors."
        case .unsupportedDeviceSet:
            "The selected front/back or back/back lens combination cannot be used at the same time on this device."
        case .costExceeded: "The hardware cost of the selected independent sensor lenses exceeds the limit."
        }
    }

    private static func mapRuntimeError(_ error: Error) -> Error {
        guard let error = error as? DualAspectRuntimeError else { return error }
        switch error {
        case .unsupported(let reason):
            if let issue = DualAspectRuntimeSupportIssue(rawValue: reason) {
                return CaptureError.unsupported(Self.reason(for: issue))
            }
            return CaptureError.unsupported(reason)
        case .configurationFailed(let message): return CaptureError.configurationFailed(message)
        case .notConfigured: return CaptureError.notConfigured
        case .alreadyRecording: return CaptureError.alreadyRecording
        case .notRecording: return CaptureError.notRecording
        case .recordingMustStopFirst:
            return CaptureError.captureFailed("Stop the recording before changing the Dual Aspect lens graph.")
        case .captureFailed(let message): return CaptureError.captureFailed(message)
        }
    }

    private func makeTakeDirectory() throws -> URL {
        try DualCaptureTakeStorage.makeTakeDirectory()
    }
}
