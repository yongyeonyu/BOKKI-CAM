@preconcurrency import AVFoundation
import CameraCore
import CameraHardwareKit
import CameraPreviewKit
import CameraContracts
import CoreGraphics
import CoreMedia
import Foundation
import MultiCameraModes
import MultiCameraRuntime

#if os(iOS)
/// SPEED11130 (K1): who ended a bounded Dual Aspect start first, the start itself or the watchdog.
final class DualAspectStartAttempt: @unchecked Sendable {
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

public actor DualAspectCaptureRuntime {
    private let session: AVCaptureMultiCamSession
    /// GRIDNIGHT1112: lets the controller recognise this session without crossing the actor (see `owns`).
    private nonisolated let sessionIdentity: ObjectIdentifier
    private let verticalFrameSink: any DualAspectPreviewFrameSink
    private let horizontalFrameSink: any DualAspectPreviewFrameSink
    private let recordDiagnostic: @Sendable (String, [String: String]) -> Void
    private var waveformSampleHandler: DualAspectWaveformSampleHandler?
    private var waveformGeneration: UInt64 = 0
    private var waveformGenerationProvider: (@Sendable () -> UInt64)?
    private var verticalPreviewDelegate: DualAspectPreviewSampleBufferDelegate?
    private var horizontalPreviewDelegate: DualAspectPreviewSampleBufferDelegate?

    private let verticalOutput = AVCaptureVideoDataOutput()
    private let horizontalOutput = AVCaptureVideoDataOutput()
    private let verticalQueue = DispatchQueue(label: "com.taption.shotguide.dualaspect.vertical")
    private let horizontalQueue = DispatchQueue(label: "com.taption.shotguide.dualaspect.horizontal")
    private var verticalInput: AVCaptureDeviceInput?
    private var horizontalInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var audioRoutes: [ConfiguredDualCaptureAudioRoute] = []
    private var audioRoutingPlan = DualAspectAudioRoutingPlan(routes: [])
    private var verticalConnection: AVCaptureConnection?
    private var horizontalConnection: AVCaptureConnection?
    private var delegates: [NSObject] = []
    private var recorder: DualCaptureRecordingCoordinator?
    private var configured = false
    private var isRecording = false
    private var nextStartID: UInt64 = 0
    private var activeStartID: UInt64?
    private var verticalResolution = DualAspectCaptureResolution.hd1080
    private var horizontalResolution = DualAspectCaptureResolution.hd1080
    private var verticalFrameRate = 30.0
    private var horizontalFrameRate = 30.0
    private var verticalCropCenter = CGPoint(x: 0.5, y: 0.5)
    private var horizontalCropCenter = CGPoint(x: 0.5, y: 0.5)
    private var sourcePolicy: DualAspectSourcePolicy = .independentSensors
    private var verticalMirror = false
    private var horizontalMirror = false
    private var verticalOrientation = CameraPhysicalOrientation.landscapeRight
    private var horizontalOrientation = CameraPhysicalOrientation.portraitUpsideDown
    private var rotationAngle: CGFloat = 90
    private var physicalOrientation = CameraPhysicalOrientation.portrait
    private var usesHorizonLevelRotation = true
    /// DALAND1107: the device angle the preview is drawn for while the screen keeps a fixed portrait canvas.
    /// Starts on the portrait canvas: a launch held upright sends no rotation change, and the default
    /// controller state (automatic orientation, Horizon off) draws on that canvas.
    private var fixedCanvasPreviewRotation: Double? = 90
    private var sensorRotationOverrides: [MultiCameraRole: Double] = [:]
    private var orientationEpoch: UInt64 = 0
    private var recordingCommonEpoch: UInt64?
    private var recordingAppliedConfiguration: DualAspectRuntimeReadback?
    private var appliedConfiguration: DualAspectRuntimeReadback?
    private let sensorOrientationRegistry = SensorOrientationRegistry()
    /// SPEED11130 (K1): a `startRunning()` that never returned still holds the session. While set, nothing
    /// reads, stops or reconfigures the session: those calls wait on the same stuck media service.
    private var sessionWedged = false
    /// Same bound as `SingleCameraSessionRuntime.startTimeout` and the Multi Camera start (FSTALL1026A,
    /// RELFIX1123): far above a normal start, short enough to fail instead of freezing.
    static let sessionStartTimeoutSeconds = 4.0

    /// GRIDNIGHT1112: whether `object` is this runtime's capture session. The controller's stray-session guard
    /// stopped the Dual Aspect session when it started running before the graph was marked active (black preview).
    public nonisolated func owns(_ object: AnyObject) -> Bool {
        ObjectIdentifier(object) == sessionIdentity
    }

    public init(
        verticalFrameSink: any DualAspectPreviewFrameSink,
        horizontalFrameSink: any DualAspectPreviewFrameSink,
        recordDiagnostic: @escaping @Sendable (String, [String: String]) -> Void = { _, _ in }
    ) {
        let session = AVCaptureMultiCamSession()
        self.session = session
        sessionIdentity = ObjectIdentifier(session)
        self.verticalFrameSink = verticalFrameSink
        self.horizontalFrameSink = horizontalFrameSink
        self.recordDiagnostic = recordDiagnostic
    }

    public func setWaveformSampleHandler(
        _ handler: DualAspectWaveformSampleHandler?,
        generation: UInt64 = 0,
        generationProvider: (@Sendable () -> UInt64)? = nil
    ) {
        waveformSampleHandler = handler
        waveformGeneration = generation
        waveformGenerationProvider = generationProvider
        // REVIEW1130: a wedged session's outputs wait on the stuck media service; keep the handler only.
        if configured, !isRecording, !sessionWedged {
            installAudioWaveformDelegate()
        }
    }

    public func setRotationAngle(
        _ angle: CGFloat,
        physicalOrientation: CameraPhysicalOrientation = .portrait,
        usesHorizonLevelRotation: Bool = true,
        sensorRotationOverrides: [MultiCameraRole: Double] = [:],
        fixedCanvasPreviewRotation: Double? = nil
    ) {
        rotationAngle = angle
        self.physicalOrientation = physicalOrientation
        self.usesHorizonLevelRotation = usesHorizonLevelRotation
        self.fixedCanvasPreviewRotation = fixedCanvasPreviewRotation
        self.sensorRotationOverrides = sensorRotationOverrides
        refreshSensorOrientationResolutions()
        recordDiagnostic("dual_aspect_rotation_changed", [
            "angle": String(describing: angle),
            "connections_remain_sensor_native": "true",
            "physical_orientation": physicalOrientation.rawValue,
            "orientation_epoch": String(orientationEpoch)
        ])
    }

    public func setPanePresentation(
        verticalMirror: Bool,
        horizontalMirror: Bool,
        verticalOrientation: CameraPhysicalOrientation,
        horizontalOrientation: CameraPhysicalOrientation
    ) {
        guard !isRecording else { return }
        guard self.verticalMirror != verticalMirror
            || self.horizontalMirror != horizontalMirror
            || self.verticalOrientation != verticalOrientation
            || self.horizontalOrientation != horizontalOrientation else { return }
        self.verticalMirror = verticalMirror
        self.horizontalMirror = horizontalMirror
        self.verticalOrientation = verticalOrientation
        self.horizontalOrientation = horizontalOrientation
        refreshSensorOrientationResolutions()
        appliedConfiguration = appliedConfiguration?.applyingPresentation(
            verticalMirror: verticalMirror,
            horizontalMirror: horizontalMirror,
            verticalOrientation: verticalOrientation,
            horizontalOrientation: horizontalOrientation,
            commonEpoch: orientationEpoch
        )
    }

    // APRAUT1007: keep the native read on the same actor as graph changes.
    public func primaryApertureReading() -> CameraDeviceApertureReading? {
        guard !Task.isCancelled, !sessionWedged, session.isRunning, let device = verticalInput?.device else { return nil }
        return CameraDeviceApertureReading(device: device)
    }

    // MACROF1007: independent Dual Aspect sensors use the shared SDK control.
    public func configureAutomaticMacro() throws -> Bool {
        guard !sessionWedged else { throw Self.wedgedSessionError }   // REVIEW1130: no lock on a wedged device
        var supported = false
        var seen = Set<String>()
        for device in [verticalInput?.device, horizontalInput?.device].compactMap({ $0 }) {
            guard seen.insert(device.uniqueID).inserted else { continue }
            supported = supported || CameraMacroFocusControl.supportsControl(for: device)
            try device.lockForConfiguration()
            CameraMacroFocusControl.applyToLockedDevice(device)
            device.unlockForConfiguration()
        }
        return supported
    }

    public func focusAndExpose(at devicePoint: CGPoint, pane: DualAspectCapturePane) throws {
        guard !sessionWedged else { throw Self.wedgedSessionError }   // REVIEW1130: no lock on a wedged device
        let device = pane == .vertical ? verticalInput?.device : horizontalInput?.device
        guard let device else { throw DualAspectRuntimeError.notConfigured }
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
        recordDiagnostic("dual_aspect_focus_exposure_requested", [
            "pane": pane.rawValue,
            "lens_id": device.uniqueID,
            "x": String(describing: point.x),
            "y": String(describing: point.y)
        ])
        // TORCHDA1109 follow-up: read back what the device accepted, so a focus that was asked for but
        // not applied (unsupported point, mode fell back) is visible in the log.
        recordDiagnostic("dual_aspect_focus_exposure_applied", [
            "pane": pane.rawValue,
            "lens_id": device.uniqueID,
            "focus_supported": String(device.isFocusPointOfInterestSupported),
            "focus_point_x": String(describing: device.focusPointOfInterest.x),
            "focus_point_y": String(describing: device.focusPointOfInterest.y),
            "focus_mode": String(describing: device.focusMode.rawValue),
            "exposure_supported": String(device.isExposurePointOfInterestSupported),
            "exposure_mode": String(describing: device.exposureMode.rawValue),
            "adjusting_focus": String(device.isAdjustingFocus)
        ])
    }

    public func supportReport(
        verticalLensID: String?,
        horizontalLensID: String?,
        sourcePolicy requestedSourcePolicy: DualAspectSourcePolicy? = nil
    ) -> DualAspectRuntimeSupportReport {
        supportReport(
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            sourcePolicy: requestedSourcePolicy,
            discoverySession: nil
        )
    }

    private func supportReport(
        verticalLensID: String?,
        horizontalLensID: String?,
        sourcePolicy requestedSourcePolicy: DualAspectSourcePolicy?,
        discoverySession: AVCaptureDevice.DiscoverySession?
    ) -> DualAspectRuntimeSupportReport {
        let sourcePolicy = requestedSourcePolicy
            ?? (verticalLensID == horizontalLensID ? .sharedSensorCrop : .independentSensors)
        guard let verticalLensID, let horizontalLensID else {
            return DualAspectRuntimeSupportReport(
                isSupported: false,
                issue: .lensesRequired,
                sourcePolicy: sourcePolicy
            )
        }
        let discoverySession = discoverySession ?? Self.makeHardwareDiscoverySession()
        let devices = Self.physicalVideoDevices(in: discoverySession.devices)
        guard let vertical = devices.first(where: { $0.uniqueID == verticalLensID }),
              let horizontal = devices.first(where: { $0.uniqueID == horizontalLensID }) else {
            return DualAspectRuntimeSupportReport(
                isSupported: false,
                verticalLensID: verticalLensID,
                horizontalLensID: horizontalLensID,
                hardwareCost: nil,
                systemPressureCost: nil,
                issue: .deviceNotFound,
                sourcePolicy: sourcePolicy,
                appliedConfiguration: appliedConfiguration
            )
        }
        if sourcePolicy == .sharedSensorCrop {
            guard verticalLensID == horizontalLensID else {
                return DualAspectRuntimeSupportReport(
                    isSupported: false,
                    verticalLensID: vertical.uniqueID,
                    horizontalLensID: horizontal.uniqueID,
                    hardwareCost: nil,
                    systemPressureCost: nil,
                    issue: .sharedSourceMismatch,
                    sourcePolicy: sourcePolicy,
                    appliedConfiguration: appliedConfiguration
                )
            }
            return DualAspectRuntimeSupportReport(
                isSupported: true,
                verticalLensID: vertical.uniqueID,
                horizontalLensID: horizontal.uniqueID,
                hardwareCost: nil,
                systemPressureCost: nil,
                issue: nil,
                sourcePolicy: sourcePolicy,
                appliedConfiguration: appliedConfiguration
            )
        }
        guard verticalLensID != horizontalLensID else {
            return DualAspectRuntimeSupportReport(
                isSupported: false,
                verticalLensID: vertical.uniqueID,
                horizontalLensID: horizontal.uniqueID,
                hardwareCost: nil,
                systemPressureCost: nil,
                issue: .duplicateIndependentSource,
                sourcePolicy: sourcePolicy,
                appliedConfiguration: appliedConfiguration
            )
        }
        guard AVCaptureMultiCamSession.isMultiCamSupported else {
            return DualAspectRuntimeSupportReport(
                isSupported: false,
                verticalLensID: vertical.uniqueID,
                horizontalLensID: horizontal.uniqueID,
                hardwareCost: nil,
                systemPressureCost: nil,
                issue: .multiCamUnavailable,
                sourcePolicy: sourcePolicy,
                appliedConfiguration: appliedConfiguration
            )
        }
        guard vertical.formats.contains(where: { $0.isMultiCamSupported }),
              horizontal.formats.contains(where: { $0.isMultiCamSupported }) else {
            return DualAspectRuntimeSupportReport(
                isSupported: false,
                verticalLensID: vertical.uniqueID,
                horizontalLensID: horizontal.uniqueID,
                hardwareCost: nil,
                systemPressureCost: nil,
                issue: .noMultiCamFormats,
                sourcePolicy: sourcePolicy,
                appliedConfiguration: appliedConfiguration
            )
        }
        let supportedSets = discoverySession.supportedMultiCamDeviceSets
        guard supportedSets.contains(where: { set in
            let ids = Set(set.map(\.uniqueID))
            return ids.contains(vertical.uniqueID) && ids.contains(horizontal.uniqueID)
        }) else {
            return DualAspectRuntimeSupportReport(
                isSupported: false,
                verticalLensID: vertical.uniqueID,
                horizontalLensID: horizontal.uniqueID,
                hardwareCost: nil,
                systemPressureCost: nil,
                issue: .unsupportedDeviceSet,
                sourcePolicy: sourcePolicy,
                appliedConfiguration: appliedConfiguration
            )
        }
        let readsSession = configured && !sessionWedged
        let hardwareCost = readsSession ? session.hardwareCost : nil
        let systemPressureCost = readsSession ? session.systemPressureCost : nil
        let withinBudget = (hardwareCost.map { $0 <= 1 } ?? true)
            && (systemPressureCost.map { $0 <= 1 } ?? true)
        return DualAspectRuntimeSupportReport(
            isSupported: withinBudget,
            verticalLensID: vertical.uniqueID,
            horizontalLensID: horizontal.uniqueID,
            hardwareCost: hardwareCost,
            systemPressureCost: systemPressureCost,
            issue: withinBudget ? nil : .costExceeded,
            sourcePolicy: sourcePolicy,
            appliedConfiguration: appliedConfiguration
        )
    }

    public func start(
        request: DualAspectCaptureRequest,
        checkpoint: DualAspectOperationCheckpoint = { try Task.checkCancellation() }
    ) async throws -> DualAspectRuntimeSupportReport {
        guard !sessionWedged else { throw Self.wedgedSessionError }
        guard activeStartID == nil, !configured, !isRecording else {
            throw DualAspectRuntimeError.configurationFailed("The Dual Aspect independent sensor graph is already running.")
        }
        nextStartID &+= 1
        let startID = nextStartID
        activeStartID = startID
        defer {
            if activeStartID == startID {
                activeStartID = nil
            }
        }
        let verticalLensID = request.verticalLensID
        let horizontalLensID = request.horizontalLensID
        let verticalResolution = request.verticalResolution
        let horizontalResolution = request.horizontalResolution
        let verticalFrameRate = request.verticalFrameRate
        let horizontalFrameRate = request.horizontalFrameRate
        let verticalCropCenter = request.verticalCropCenter
        let horizontalCropCenter = request.horizontalCropCenter
        let rotationAngle = request.rotationAngle
        let physicalOrientation = request.physicalOrientation
        let sourcePolicy = request.sourcePolicy
        let verticalMirror = request.verticalMirror
        let horizontalMirror = request.horizontalMirror
        let verticalOrientation = request.verticalOrientation
        let horizontalOrientation = request.horizontalOrientation
        usesHorizonLevelRotation = request.usesHorizonLevelRotation
        sensorRotationOverrides = request.sensorRotationOverrides
        try await validateStartCheckpoint(checkpoint, operationID: startID)
        guard let verticalLensID, let horizontalLensID else {
            let report = supportReport(
                verticalLensID: verticalLensID,
                horizontalLensID: horizontalLensID,
                sourcePolicy: sourcePolicy,
                discoverySession: nil
            )
            throw DualAspectRuntimeError.unsupported(report.issue?.rawValue ?? "unsupported_lens_pair")
        }
        let discoverySession = Self.makeHardwareDiscoverySession()
        let report = supportReport(
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            sourcePolicy: sourcePolicy,
            discoverySession: discoverySession
        )
        guard report.isSupported else {
            throw DualAspectRuntimeError.unsupported(report.issue?.rawValue ?? "unsupported_lens_pair")
        }
        guard sourcePolicy == .independentSensors else {
            throw DualAspectRuntimeError.configurationFailed(
                "Shared sensor crop must be handled by the single sensor graph."
            )
        }
        let devices = Self.physicalVideoDevices(in: discoverySession.devices)
        try await validateStartCheckpoint(checkpoint, operationID: startID)
        guard let vertical = devices.first(where: { $0.uniqueID == verticalLensID }),
              let horizontal = devices.first(where: { $0.uniqueID == horizontalLensID }) else {
            throw DualAspectRuntimeError.unsupported("The selected physical lens could not be found.")
        }
        guard !configured, !isRecording else {
            throw DualAspectRuntimeError.configurationFailed("The Dual Aspect independent sensor graph is already running.")
        }
        appliedConfiguration = nil
        self.verticalResolution = verticalResolution
        self.horizontalResolution = horizontalResolution
        self.verticalFrameRate = max(1, verticalFrameRate)
        self.horizontalFrameRate = max(1, horizontalFrameRate)
        self.verticalCropCenter = verticalCropCenter
        self.horizontalCropCenter = horizontalCropCenter
        self.sourcePolicy = sourcePolicy
        self.verticalMirror = verticalMirror
        self.horizontalMirror = horizontalMirror
        self.verticalOrientation = verticalOrientation
        self.horizontalOrientation = horizontalOrientation
        self.rotationAngle = rotationAngle
        self.physicalOrientation = physicalOrientation
        let previousVerticalFormat = (
            vertical.activeFormat,
            vertical.activeVideoMinFrameDuration,
            vertical.activeVideoMaxFrameDuration
        )
        let previousHorizontalFormat = (
            horizontal.activeFormat,
            horizontal.activeVideoMinFrameDuration,
            horizontal.activeVideoMaxFrameDuration
        )
        var formatsApplied = false
        defer {
            if !formatsApplied {
                try? restoreFormat(
                    previousVerticalFormat.0,
                    minimumDuration: previousVerticalFormat.1,
                    maximumDuration: previousVerticalFormat.2,
                    on: vertical
                )
                try? restoreFormat(
                    previousHorizontalFormat.0,
                    minimumDuration: previousHorizontalFormat.1,
                    maximumDuration: previousHorizontalFormat.2,
                    on: horizontal
                )
            }
        }
        try await validateStartCheckpoint(checkpoint, operationID: startID)
        let verticalFormat = try configureFormat(
            vertical,
            resolution: verticalResolution,
            frameRate: verticalFrameRate,
            pane: .vertical
        )
        try await validateStartCheckpoint(checkpoint, operationID: startID)
        let horizontalFormat = try configureFormat(
            horizontal,
            resolution: horizontalResolution,
            frameRate: horizontalFrameRate,
            pane: .horizontal
        )
        self.verticalFrameRate = verticalFormat.frameRate
        self.horizontalFrameRate = horizontalFormat.frameRate
        let pendingAppliedConfiguration = DualAspectRuntimeReadback(
            sourcePolicy: sourcePolicy,
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            requestedVerticalResolution: verticalResolution,
            requestedHorizontalResolution: horizontalResolution,
            appliedVerticalResolution: verticalFormat.resolution,
            appliedHorizontalResolution: horizontalFormat.resolution,
            requestedVerticalFrameRate: verticalFrameRate,
            requestedHorizontalFrameRate: horizontalFrameRate,
            appliedVerticalFrameRate: verticalFormat.frameRate,
            appliedHorizontalFrameRate: horizontalFormat.frameRate,
            verticalFormatID: verticalFormat.formatID,
            horizontalFormatID: horizontalFormat.formatID,
            verticalMirror: verticalMirror,
            horizontalMirror: horizontalMirror,
            verticalOrientation: verticalOrientation,
            horizontalOrientation: horizontalOrientation,
            commonEpoch: orientationEpoch,
            fallbackReasons: [verticalFormat.fallbackReason, horizontalFormat.fallbackReason]
                .compactMap { $0 }
        )
        try await validateStartCheckpoint(checkpoint, operationID: startID)
        try configureGraph(vertical: vertical, horizontal: horizontal, formatsAlreadyConfigured: true)
        appliedConfiguration = pendingAppliedConfiguration
        configured = true
        formatsApplied = true
        if (session.hardwareCost > 1 || session.systemPressureCost > 1), audioInput != nil {
            removeAudioGraph()
            recordDiagnostic("dual_aspect_audio_removed_for_cost", [
                "hardware_cost": String(session.hardwareCost),
                "system_pressure_cost": String(session.systemPressureCost)
            ])
        }
        let configuredReport = supportReport(
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            sourcePolicy: sourcePolicy,
            discoverySession: discoverySession
        )
        guard configuredReport.hardwareCost.map({ $0 <= 1 }) ?? true,
              configuredReport.systemPressureCost.map({ $0 <= 1 }) ?? true else {
            try stop()
            throw DualAspectRuntimeError.unsupported("The hardware cost of the selected independent sensor lenses exceeds the limit.")
        }
        let verticalPreviewDelegate = DualAspectPreviewSampleBufferDelegate(frameSink: verticalFrameSink)
        let horizontalPreviewDelegate = DualAspectPreviewSampleBufferDelegate(frameSink: horizontalFrameSink)
        self.verticalPreviewDelegate = verticalPreviewDelegate
        self.horizontalPreviewDelegate = horizontalPreviewDelegate
        delegates = [verticalPreviewDelegate, horizontalPreviewDelegate]
        verticalOutput.setSampleBufferDelegate(verticalPreviewDelegate, queue: verticalQueue)
        horizontalOutput.setSampleBufferDelegate(horizontalPreviewDelegate, queue: horizontalQueue)
        installAudioWaveformDelegate()
        guard startSessionBounded() else { throw Self.wedgedSessionError }
        guard session.isRunning else {
            try stop()
            throw DualAspectRuntimeError.configurationFailed("The Dual Aspect independent sensor session could not be started.")
        }
        recordDiagnostic("dual_aspect_lens_graph_started", [
            "vertical_lens_id": verticalLensID,
            "horizontal_lens_id": horizontalLensID,
            "source_policy": sourcePolicy.rawValue,
            "vertical_applied_format": appliedConfiguration?.verticalFormatID ?? "none",
            "horizontal_applied_format": appliedConfiguration?.horizontalFormatID ?? "none",
            "vertical_output_resolution": appliedConfiguration?.appliedVerticalResolution?.rawValue ?? "none",
            "horizontal_output_resolution": appliedConfiguration?.appliedHorizontalResolution?.rawValue ?? "none",
            "vertical_applied_fps": String(appliedConfiguration?.appliedVerticalFrameRate ?? 0),
            "horizontal_applied_fps": String(appliedConfiguration?.appliedHorizontalFrameRate ?? 0),
            "physical_orientation": physicalOrientation.rawValue,
            "vertical_orientation": verticalOrientation.rawValue,
            "horizontal_orientation": horizontalOrientation.rawValue,
            "fallback_reasons": appliedConfiguration?.fallbackReasons.joined(separator: ";") ?? "",
            "hardware_cost": String(session.hardwareCost),
            "system_pressure_cost": String(session.systemPressureCost)
        ])
        return supportReport(
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            sourcePolicy: sourcePolicy,
            discoverySession: discoverySession
        )
    }

    public func startRecording(
        request: DualAspectRecordingRequest,
        adapters: DualAspectRecordingAdapters
    ) throws {
        guard configured, !sessionWedged, session.isRunning else { throw DualAspectRuntimeError.notConfigured }
        guard !isRecording, recorder == nil else { throw DualAspectRuntimeError.alreadyRecording }
        lastAirPodsVideoOrigin = nil
        waveformSampleHandler = adapters.waveformSample ?? waveformSampleHandler
        waveformGeneration = adapters.waveformGeneration
        let verticalURL = request.verticalURL
        let horizontalURL = request.horizontalURL
        let directory = verticalURL.deletingLastPathComponent()
        let savePerRouteWAV = request.savePerRouteWAV
        let assignedRouteIDs = [
            audioRoutingPlan.verticalRouteID,
            audioRoutingPlan.horizontalRouteID
        ].compactMap { $0 }
        let audioStoragePlan = DualCaptureAudioStoragePlan.make(
            routeIDs: audioRoutes.map(\.descriptor.routeID),
            assignedRouteIDs: assignedRouteIDs,
            savePerRouteWAV: savePerRouteWAV
        )
        let routeByID = Dictionary(uniqueKeysWithValues: audioRoutes.map {
            ($0.descriptor.routeID, $0.descriptor)
        })
        let stemURLs = Dictionary(uniqueKeysWithValues: audioStoragePlan.stagingWAVRouteIDs
            .enumerated().map { index, routeID in
                let role = routeByID[routeID]?.role.rawValue ?? "route"
                return (
                    routeID,
                    directory.appendingPathComponent(
                        "microphone-\(role)-\(String(format: "%02d", index + 1)).wav"
                    )
                )
            })
        recordingCommonEpoch = request.commonEpoch ?? orientationEpoch
        appliedConfiguration = appliedConfiguration?.applyingCommonEpoch(recordingCommonEpoch)
        recordingAppliedConfiguration = appliedConfiguration
        let recordingConfiguration = DualRecordingConfiguration(
            audio: AudioMixProfile(
                assignedRouteIDs: audioStoragePlan.assignedRouteIDs,
                finalMixRouteIDs: audioStoragePlan.finalMixRouteIDs,
                savePerRouteWAV: savePerRouteWAV,
                preserveAllSpeech: true
            ),
            storagePolicy: request.storagePolicy
        )
        // DALAND1108: the files must not follow the fixed-canvas preview angle (it turns the other way).
        let verticalWriterAngle = fixedCanvasWriterAngle(for: verticalInput?.device)
        let horizontalWriterAngle = fixedCanvasWriterAngle(for: horizontalInput?.device)
        let verticalFrameRotation = DualAspectFrameRotation.degrees(
            source: verticalWriterAngle == nil ? verticalFrameSink.orientationResolutionSnapshot : nil,
            fallback: verticalWriterAngle ?? Double(rotationAngle), orientation: verticalOrientation,
            defaultOrientation: .portrait
        )
        let horizontalFrameRotation = DualAspectFrameRotation.degrees(
            source: horizontalWriterAngle == nil ? horizontalFrameSink.orientationResolutionSnapshot : nil,
            fallback: horizontalWriterAngle ?? Double(rotationAngle), orientation: horizontalOrientation,
            defaultOrientation: .landscapeRight
        )
        let coordinator = DualCaptureRecordingCoordinator(
            frontURL: verticalURL,
            backURL: horizontalURL,
            audioRoutes: audioRoutes.map(\.descriptor),
            frontAudioRouteID: audioRoutingPlan.verticalRouteID,
            backAudioRouteID: audioRoutingPlan.horizontalRouteID,
            stemURLs: stemURLs,
            videoCodec: .hevc,
            hdrEnabled: false,
            frontFrameRate: verticalFrameRate,
            backFrameRate: horizontalFrameRate,
            videoRotationAngle: rotationAngle,
            frontVideoRotationAngle: CGFloat(verticalFrameRotation),
            backVideoRotationAngle: CGFloat(horizontalFrameRotation),
            frontVideoMirrored: verticalMirror,
            backVideoMirrored: horizontalMirror,
            frontMetadataItems: adapters.metadataItems(verticalInput?.device, "front"),
            backMetadataItems: adapters.metadataItems(horizontalInput?.device, "back"),
            diagnosticRecorder: adapters.recordDiagnostic,
            diagnosticErrorRecorder: adapters.recordDiagnosticError,
            captureErrorFactory: adapters.captureError,
            recordingConfiguration: recordingConfiguration,
            synchronizationClock: session.synchronizationClock
        )
        recorder = coordinator
        let verticalDelegate = DualAspectSampleBufferDelegate(
            frameSink: verticalFrameSink,
            side: .front,
            recorder: coordinator
        )
        let horizontalDelegate = DualAspectSampleBufferDelegate(
            frameSink: horizontalFrameSink,
            side: .back,
            recorder: coordinator
        )
        let audioDelegates = audioRoutes.map { route in
            DualAspectAudioSampleBufferDelegate(
                route: route.descriptor,
                recorder: coordinator,
                waveformSample: waveformSampleHandler,
                waveformGeneration: adapters.waveformGeneration,
                recordDiagnostic: adapters.recordDiagnostic,
                audioRoutingPlan: audioRoutingPlan
            )
        }
        delegates = [verticalDelegate as NSObject, horizontalDelegate as NSObject]
            + audioDelegates.map { $0 as NSObject }
        verticalOutput.setSampleBufferDelegate(verticalDelegate, queue: verticalQueue)
        horizontalOutput.setSampleBufferDelegate(horizontalDelegate, queue: horizontalQueue)
        for (route, delegate) in zip(audioRoutes, audioDelegates) {
            route.output.setSampleBufferDelegate(delegate, queue: route.queue)
        }
        isRecording = true
        adapters.recordDiagnostic("dual_aspect_lens_recording_started", [
            "vertical_frame_rotation": String(verticalFrameRotation),
            "horizontal_frame_rotation": String(horizontalFrameRotation),
            "vertical_lens_id": verticalInput?.device.uniqueID ?? "none",
            "horizontal_lens_id": horizontalInput?.device.uniqueID ?? "none",
            "common_epoch": recordingCommonEpoch.map(String.init) ?? "none",
            "vertical_resolution": verticalResolution.rawValue,
            "horizontal_resolution": horizontalResolution.rawValue,
            "physical_orientation": physicalOrientation.rawValue,
            "vertical_orientation": verticalOrientation.rawValue,
            "horizontal_orientation": horizontalOrientation.rawValue,
            "vertical_frame_rate": String(verticalFrameRate),
            "horizontal_frame_rate": String(horizontalFrameRate),
            "audio_routing_mode": audioRoutingPlan.mode.rawValue,
            "audio_routing_fallback": audioRoutingPlan.fallbackReason?.rawValue ?? "none",
            "vertical_audio_route": audioRoutingPlan.verticalRouteID ?? "none",
            "horizontal_audio_route": audioRoutingPlan.horizontalRouteID ?? "none",
            "unused_audio_routes": audioStoragePlan.unusedRouteIDs.joined(separator: ","),
            "wav_export_routes": audioStoragePlan.exportedWAVRouteIDs.joined(separator: ",")
        ])
    }

    public func setExternalAudioSessionManaged(_ managed: Bool) {
        guard !sessionWedged else { return }
        session.usesApplicationAudioSession = true
        session.automaticallyConfiguresApplicationAudioSession = !managed
    }

    private var lastAirPodsVideoOrigin: Double?
    public func recordingAudioHostOrigin() -> Double? { lastAirPodsVideoOrigin }

    public func recordingAudioHostOrigin(sourceSeconds: Double) -> Double? {
        guard sourceSeconds.isFinite, let clock = session.synchronizationClock else { return nil }
        let time = CMSyncConvertTime(CMTime(seconds: sourceSeconds, preferredTimescale: 1_000_000), from: clock, to: CMClockGetHostTimeClock())
        return time.isNumeric && time.seconds.isFinite ? time.seconds : nil
    }

    public func stopRecording() async throws -> DualAspectRuntimeTake {
        guard isRecording, let recorder else { throw DualAspectRuntimeError.notRecording }
        isRecording = false
        recorder.stopAcceptingSamples()
        self.recorder = nil
        let appliedConfigurationSnapshot = recordingAppliedConfiguration ?? appliedConfiguration
        verticalOutput.setSampleBufferDelegate(verticalPreviewDelegate, queue: verticalQueue)
        horizontalOutput.setSampleBufferDelegate(horizontalPreviewDelegate, queue: horizontalQueue)
        audioRoutes.forEach { $0.output.setSampleBufferDelegate(nil, queue: nil) }
        verticalQueue.sync {}
        horizontalQueue.sync {}
        audioRoutes.forEach { $0.queue.sync {} }
        delegates = [verticalPreviewDelegate, horizontalPreviewDelegate]
            .compactMap { $0 }
        defer { installAudioWaveformDelegate() }
        let result = try await recorder.finish()
        lastAirPodsVideoOrigin = recordingAudioHostOrigin(sourceSeconds: result.commonStartSeconds)
        return DualAspectRuntimeTake(
            recording: result,
            audioRoutingPlan: audioRoutingPlan,
            commonEpoch: recordingCommonEpoch,
            sourcePolicy: sourcePolicy,
            appliedConfiguration: appliedConfigurationSnapshot,
            stagingAudioFilesByRouteID: recorder.stagingAudioFilesByRouteID()
        )
    }

    public func stop() throws {
        if isRecording {
            throw DualAspectRuntimeError.recordingMustStopFirst
        }
        activeStartID = nil
        // SPEED11130 (K1): stopRunning()/beginConfiguration() on a wedged session never return. The
        // teardown runs from `recoverFromWedgedStart` once the start comes back.
        guard !sessionWedged else { return }
        verticalOutput.setSampleBufferDelegate(nil, queue: nil)
        horizontalOutput.setSampleBufferDelegate(nil, queue: nil)
        audioRoutes.forEach { $0.output.setSampleBufferDelegate(nil, queue: nil) }
        delegates.removeAll()
        if session.isRunning { session.stopRunning() }
        session.beginConfiguration()
        if let verticalInput, session.inputs.contains(where: { $0 === verticalInput }) { session.removeInput(verticalInput) }
        if let horizontalInput, session.inputs.contains(where: { $0 === horizontalInput }) { session.removeInput(horizontalInput) }
        if let audioInput, session.inputs.contains(where: { $0 === audioInput }) { session.removeInput(audioInput) }
        if session.outputs.contains(where: { $0 === verticalOutput }) { session.removeOutput(verticalOutput) }
        if session.outputs.contains(where: { $0 === horizontalOutput }) { session.removeOutput(horizontalOutput) }
        for route in audioRoutes where session.outputs.contains(where: { $0 === route.output }) {
            session.removeOutput(route.output)
        }
        _ = try? runCatchingObjCException { session.commitConfiguration() }
        verticalInput = nil
        horizontalInput = nil
        audioInput = nil
        audioRoutes.removeAll()
        audioRoutingPlan = DualAspectAudioRoutingPlan(routes: [])
        verticalConnection = nil
        horizontalConnection = nil
        recordingCommonEpoch = nil
        recordingAppliedConfiguration = nil
        appliedConfiguration = nil
        configured = false
        verticalFrameSink.setOrientationResolution(nil)
        horizontalFrameSink.setOrientationResolution(nil)
        verticalPreviewDelegate = nil
        horizontalPreviewDelegate = nil
        recordDiagnostic("dual_aspect_lens_graph_stopped", [:])
    }

    static let wedgedSessionError = DualAspectRuntimeError.configurationFailed(
        "Dual Aspect stopped responding. Close and reopen the app to use it again.")

    /// SPEED11130 (K1): `AVCaptureMultiCamSession.startRunning()` has no timeout. Bound it the way the
    /// single camera (`SingleCameraSessionRuntime.startRunning(timeout:)`) and Multi Camera
    /// (`startSessionBounded`) starts do, so this actor is not parked and later stop/cancel messages run.
    /// Each attempt gets its own queue: a wedged attempt parks its thread for good.
    private func startSessionBounded() -> Bool {
        if session.isRunning { return true }
        let session = self.session
        let semaphore = DispatchSemaphore(value: 0)
        let attempt = DualAspectStartAttempt()
        DispatchQueue(
            label: "com.taption.shotguide.dualaspect-start-\(UUID().uuidString)",
            qos: .userInitiated
        ).async { [weak self] in
            if !session.isRunning { session.startRunning() }
            // A start that comes back after the watchdog gave up is stopped (the failure was already
            // reported) and the skipped teardown runs, so Dual Aspect can be opened again.
            if attempt.finish() {
                session.stopRunning()
                Task { await self?.recoverFromWedgedStart() }
            }
            semaphore.signal()
        }
        let seconds = Self.sessionStartTimeoutSeconds
        guard semaphore.wait(timeout: .now() + seconds) == .success else {
            guard attempt.timeOut() else { return true }   // it came back just now
            sessionWedged = true
            recordDiagnostic("dual_aspect_session_start_watchdog_fired", [
                "timeout_ms": String(Int(seconds * 1000)),
                // Never read the wedged session: its start thread holds the session lock.
                "session_running": "wedged"
            ])
            return false
        }
        return true
    }

    private func recoverFromWedgedStart() {
        guard sessionWedged else { return }
        sessionWedged = false
        recordDiagnostic("dual_aspect_session_start_recovered", [:])
        guard !isRecording else { return }
        try? stop()
    }

    private func validateStartCheckpoint(
        _ checkpoint: DualAspectOperationCheckpoint,
        operationID: UInt64
    ) async throws {
        try await checkpoint()
        guard activeStartID == operationID else { throw CancellationError() }
    }

    private func configureGraph(
        vertical: AVCaptureDevice,
        horizontal: AVCaptureDevice,
        formatsAlreadyConfigured: Bool = false
    ) throws {
        let verticalInput = try AVCaptureDeviceInput(device: vertical)
        let horizontalInput = try AVCaptureDeviceInput(device: horizontal)
        let candidateAudioInput: AVCaptureDeviceInput?
        if CameraHardwareDiscovery.authorizationState(for: .audio) == .authorized {
            candidateAudioInput = CameraHardwareDiscovery.makeDefaultAudioInput()
        } else {
            candidateAudioInput = nil
        }
        if !formatsAlreadyConfigured {
            _ = try configureFormat(
                vertical,
                resolution: verticalResolution,
                frameRate: verticalFrameRate,
                pane: .vertical
            )
            _ = try configureFormat(
                horizontal,
                resolution: horizontalResolution,
                frameRate: horizontalFrameRate,
                pane: .horizontal
            )
        }
        session.beginConfiguration()
        var succeeded = false
        defer {
            if !succeeded {
                for route in audioRoutes where session.outputs.contains(where: { $0 === route.output }) {
                    session.removeOutput(route.output)
                }
                if session.outputs.contains(where: { $0 === verticalOutput }) { session.removeOutput(verticalOutput) }
                if session.outputs.contains(where: { $0 === horizontalOutput }) { session.removeOutput(horizontalOutput) }
                if session.inputs.contains(where: { $0 === verticalInput }) { session.removeInput(verticalInput) }
                if session.inputs.contains(where: { $0 === horizontalInput }) { session.removeInput(horizontalInput) }
                if let candidateAudioInput,
                   session.inputs.contains(where: { $0 === candidateAudioInput }) {
                    session.removeInput(candidateAudioInput)
                }
                audioRoutes.removeAll()
                audioRoutingPlan = DualAspectAudioRoutingPlan(routes: [])
            }
            _ = try? runCatchingObjCException { session.commitConfiguration() }
        }
        guard session.canAddInput(verticalInput), session.canAddInput(horizontalInput),
              session.canAddOutput(verticalOutput), session.canAddOutput(horizontalOutput) else {
            throw DualAspectRuntimeError.unsupported("The Dual Aspect independent sensor graph could not be configured.")
        }
        session.addInputWithNoConnections(verticalInput)
        session.addInputWithNoConnections(horizontalInput)
        session.addOutputWithNoConnections(verticalOutput)
        session.addOutputWithNoConnections(horizontalOutput)
        let verticalConnection = try addConnection(
            input: verticalInput,
            output: verticalOutput,
            rotationAngle: 0
        )
        let horizontalConnection = try addConnection(
            input: horizontalInput,
            output: horizontalOutput,
            rotationAngle: 0
        )
        if let candidateAudioInput,
           session.canAddInput(candidateAudioInput) {
            session.addInputWithNoConnections(candidateAudioInput)
            let configuredRoutes = configureAudioRoutes(for: candidateAudioInput)
            if !configuredRoutes.isEmpty {
                self.audioInput = candidateAudioInput
            } else {
                session.removeInput(candidateAudioInput)
                audioRoutingPlan = DualAspectAudioRoutingPlan(routes: [])
            }
        }
        self.verticalInput = verticalInput
        self.horizontalInput = horizontalInput
        self.verticalConnection = verticalConnection
        self.horizontalConnection = horizontalConnection
        refreshSensorOrientationResolutions()
        succeeded = true
    }

    private func configureAudioRoutes(
        for input: AVCaptureDeviceInput
    ) -> [ConfiguredDualCaptureAudioRoute] {
        struct Candidate {
            let id: String
            let position: AVCaptureDevice.Position
            let port: AVCaptureInput.Port
        }
        struct Connected {
            let candidate: Candidate
            let output: AVCaptureAudioDataOutput
            let queue: DispatchQueue
        }

        let requestedPositions: [AVCaptureDevice.Position] = [.front, .back, .unspecified]
        var candidates: [Candidate] = []
        var seenPorts = Set<ObjectIdentifier>()
        for position in requestedPositions {
            let ports = input.ports(
                for: .audio,
                sourceDeviceType: .microphone,
                sourceDevicePosition: position
            )
            for (index, port) in ports.enumerated()
                where seenPorts.insert(ObjectIdentifier(port)).inserted {
                candidates.append(Candidate(
                    id: "dualAspect-\(Self.audioPositionName(port.sourceDevicePosition))-\(index)",
                    position: port.sourceDevicePosition,
                    port: port
                ))
            }
        }
        for (index, port) in input.ports.filter({ $0.mediaType == .audio }).enumerated()
            where seenPorts.insert(ObjectIdentifier(port)).inserted {
            candidates.append(Candidate(
                id: "dualAspect-\(Self.audioPositionName(port.sourceDevicePosition))-\(index)",
                position: port.sourceDevicePosition,
                port: port
            ))
        }

        var connected: [Connected] = []
        for candidate in candidates {
            let output = AVCaptureAudioDataOutput()
            guard session.canAddOutput(output) else { continue }
            session.addOutputWithNoConnections(output)
            let connection = AVCaptureConnection(inputPorts: [candidate.port], output: output)
            guard session.canAddConnection(connection) else {
                session.removeOutput(output)
                continue
            }
            session.addConnection(connection)
            connected.append(Connected(
                candidate: candidate,
                output: output,
                queue: DispatchQueue(label: "com.taption.shotguide.dualaspect.audio.\(candidate.id)")
            ))
        }

        let snapshots = connected.map { route in
            DualAspectAudioRouteSnapshot(
                id: route.candidate.id,
                label: Self.audioPositionName(route.candidate.position),
                position: Self.cameraPosition(route.candidate.position),
                channelCount: route.candidate.port.formatDescription.flatMap {
                    CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame
                }.map { Int($0) } ?? 1
            )
        }
        let plan = DualAspectAudioRoutingPlan(routes: snapshots)
        let routes = connected.map { route in
            let role: DualCaptureAudioRole
            if route.candidate.id == plan.verticalRouteID,
               route.candidate.id == plan.horizontalRouteID {
                role = .aggregate
            } else if route.candidate.id == plan.verticalRouteID {
                role = .frontCamera
            } else if route.candidate.id == plan.horizontalRouteID {
                role = .backCamera
            } else {
                role = .unused
            }
            return ConfiguredDualCaptureAudioRoute(
                descriptor: DualCaptureAudioRouteDescriptor(
                    routeID: route.candidate.id,
                    role: role,
                    sourcePosition: Self.audioPositionName(route.candidate.position)
                ),
                port: route.candidate.port,
                output: route.output,
                queue: route.queue
            )
        }
        audioRoutingPlan = plan
        audioRoutes = routes
        recordDiagnostic("dual_aspect_audio_routes_configured", [
            "candidate_count": String(candidates.count),
            "connected_count": String(routes.count),
            "mode": plan.mode.rawValue,
            "fallback_reason": plan.fallbackReason?.rawValue ?? "none",
            "vertical_route": plan.verticalRouteID ?? "none",
            "horizontal_route": plan.horizontalRouteID ?? "none",
            "unused_routes": plan.unusedRouteIDs.joined(separator: ","),
            "routes": routes.map {
                "\($0.descriptor.routeID)|\($0.descriptor.sourcePosition)|\($0.descriptor.role.rawValue)"
            }.joined(separator: ";")
        ])
        return routes
    }

    private func installAudioWaveformDelegate() {
        guard audioInput != nil, let waveformSampleHandler, !audioRoutes.isEmpty else {
            audioRoutes.forEach { $0.output.setSampleBufferDelegate(nil, queue: nil) }
            delegates.removeAll { $0 is DualAspectAudioSampleBufferDelegate }
            return
        }
        let audioDelegates = audioRoutes.map { route in
            DualAspectAudioSampleBufferDelegate(
                route: route.descriptor,
                recorder: nil,
                waveformSample: waveformSampleHandler,
                waveformGeneration: waveformGenerationProvider?() ?? waveformGeneration,
                recordDiagnostic: nil,
                audioRoutingPlan: audioRoutingPlan
            )
        }
        delegates.removeAll { $0 is DualAspectAudioSampleBufferDelegate }
        delegates.append(contentsOf: audioDelegates)
        for (route, delegate) in zip(audioRoutes, audioDelegates) {
            route.output.setSampleBufferDelegate(delegate, queue: route.queue)
        }
    }

    private static func cameraPosition(
        _ position: AVCaptureDevice.Position
    ) -> CameraCore.CameraPosition? {
        switch position {
        case .front: .front
        case .back: .back
        default: nil
        }
    }

    private static func audioPositionName(
        _ position: AVCaptureDevice.Position
    ) -> String {
        switch position {
        case .front: "front"
        case .back: "back"
        case .unspecified: "unspecified"
        @unknown default: "unknown"
        }
    }

    private func removeAudioGraph() {
        audioRoutes.forEach { $0.output.setSampleBufferDelegate(nil, queue: nil) }
        session.beginConfiguration()
        for route in audioRoutes where session.outputs.contains(where: { $0 === route.output }) {
            session.removeOutput(route.output)
        }
        if let audioInput,
           session.inputs.contains(where: { $0 === audioInput }) {
            session.removeInput(audioInput)
        }
        _ = try? runCatchingObjCException { session.commitConfiguration() }
        audioInput = nil
        audioRoutes.removeAll()
        audioRoutingPlan = DualAspectAudioRoutingPlan(routes: [])
        delegates.removeAll()
    }

    private func addConnection(
        input: AVCaptureDeviceInput,
        output: AVCaptureVideoDataOutput,
        rotationAngle: CGFloat
    ) throws -> AVCaptureConnection {
        guard let port = input.ports.first(where: { $0.mediaType == .video }) else {
            throw DualAspectRuntimeError.unsupported("The independent sensor video port could not be found.")
        }
        let connection = AVCaptureConnection(inputPorts: [port], output: output)
        guard session.canAddConnection(connection) else {
            throw DualAspectRuntimeError.unsupported("The independent sensor preview connection could not be configured.")
        }
        if connection.isVideoRotationAngleSupported(rotationAngle) {
            connection.videoRotationAngle = rotationAngle
        }
        session.addConnection(connection)
        return connection
    }

    private func refreshSensorOrientationResolutions() {
        orientationEpoch &+= 1
        if let device = verticalInput?.device {
            let sensor = sensorOrientationRegistry.snapshot(
                device: device,
                orientationEpoch: orientationEpoch
            )
            verticalFrameSink.setOrientationResolution(CameraOrientationResolution(
                sensor: sensor,
                canvas: Self.outputCanvas(for: verticalOrientation),
                mirror: verticalMirror,
                physicalOrientation: physicalOrientation,
                previewRotationDegrees: sensorRotationOverrides[sensorRole(for: device)]
                    ?? previewAngle(for: device, sensor: sensor),
                captureRotationDegrees: sensorRotationOverrides[sensorRole(for: device)]
                    ?? (usesHorizonLevelRotation
                        ? sensor.captureAngle
                        : lockedAngle(for: device)),
                orientationEpoch: orientationEpoch
            ))
        }
        if let device = horizontalInput?.device {
            let sensor = sensorOrientationRegistry.snapshot(
                device: device,
                orientationEpoch: orientationEpoch
            )
            horizontalFrameSink.setOrientationResolution(CameraOrientationResolution(
                sensor: sensor,
                canvas: Self.outputCanvas(for: horizontalOrientation),
                mirror: horizontalMirror,
                physicalOrientation: physicalOrientation,
                previewRotationDegrees: sensorRotationOverrides[sensorRole(for: device)]
                    ?? previewAngle(for: device, sensor: sensor),
                captureRotationDegrees: sensorRotationOverrides[sensorRole(for: device)]
                    ?? (usesHorizonLevelRotation
                        ? sensor.captureAngle
                        : lockedAngle(for: device)),
                orientationEpoch: orientationEpoch
            ))
        }
    }

    /// DAFRONT1107 (user: in Portrait on Top the front pane turned upside down when the phone was held
    /// sideways): the app's device angle is the back camera's. Like Multi Cam, map it to this lens,
    /// so the front camera gets its own landscape angles (0° and 180° swap).
    /// DALAND1108 (files pulled from iPhone 18 and iPhone 11, 11/8): the writer turns the track clockwise,
    /// so on the fixed canvas the files take the capture angle for the way the phone is held. The preview
    /// angle left the back upside down, and the HEAD angle (sensor level angle) laid both files on their side.
    private func fixedCanvasWriterAngle(for device: AVCaptureDevice?) -> Double? {
        guard let device, fixedCanvasPreviewRotation != nil else { return nil }
        return lockedAngle(for: device)
    }

    private func lockedAngle(for device: AVCaptureDevice) -> Double {
        sensorOrientationRegistry.captureRotationAngle(
            for: device, deviceOrientationAngle: Double(rotationAngle)
        )
    }

    /// DALAND1107 (user: Multi Camera held sideways showed the front upside down and the back a quarter
    /// turn off): the screen keeps a portrait canvas and turns only the controls, so the preview is
    /// drawn for that canvas, as Multi Cam does. Following the handset turned it a second time.
    private func previewAngle(for device: AVCaptureDevice, sensor: SensorUprightSnapshot) -> Double {
        if let fixedCanvasPreviewRotation {
            // DALAND1108 (11/8, checked by eye on iPhone 18 Pro Max and iPhone 11 Pro, portrait and both
            // landscapes): on the fixed canvas each pane keeps its portrait angle whichever way the phone is
            // held. The preview turns frames with Core Image, which turns the other way from the capture
            // angle, so every pane takes 360 minus its portrait capture angle (back 270, front 270 on
            // iPhone 11 and 0 on iPhone 18). The capture angle as-is left both backs upside down.
            let portraitCapture = sensorOrientationRegistry.captureRotationAngle(
                for: device, deviceOrientationAngle: fixedCanvasPreviewRotation
            )
            return (360 - portraitCapture).truncatingRemainder(dividingBy: 360)
        }
        return usesHorizonLevelRotation ? sensor.previewAngle : lockedAngle(for: device)
    }

    private func sensorRole(for device: AVCaptureDevice) -> MultiCameraRole {
        switch device.deviceType {
        case .builtInUltraWideCamera: return .backUltraWide
        case .builtInTelephotoCamera: return .backTelephoto
        case .builtInTrueDepthCamera: return .front
        default: return device.position == .front ? .front : .backWide
        }
    }

    private struct ConfiguredFormat {
        let resolution: DualAspectCaptureResolution
        let frameRate: Double
        let formatID: String?
        let fallbackReason: String?
    }

    private static func outputCanvas(
        for orientation: CameraPhysicalOrientation
    ) -> CameraModeOutputCanvas {
        switch orientation {
        case .portrait, .portraitUpsideDown: .portrait
        case .landscapeLeft, .landscapeRight: .landscape
        }
    }

    private func configureFormat(
        _ device: AVCaptureDevice,
        resolution: DualAspectCaptureResolution,
        frameRate: Double,
        pane: DualAspectCapturePane
    ) throws -> ConfiguredFormat {
        let candidates = device.formats.filter(\.isMultiCamSupported)
        guard !candidates.isEmpty else {
            throw DualAspectRuntimeError.unsupported("The selected lens does not support a multi-camera video format.")
        }
        let requestedFrameRate = Self.normalizedFrameRate(
            frameRate,
            for: device,
            resolution: resolution,
            pane: pane,
            physicalOrientation: physicalOrientation
        )
        let outputResolution: (AVCaptureDevice.Format) -> DualAspectCaptureResolution = { format in
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return DualAspectCaptureResolution(
                width: Int(dimensions.width),
                height: Int(dimensions.height)
            ).maximumAspectCrop(
                portrait: pane == .vertical,
                deviceOrientation: self.physicalOrientation
            )
        }
        let resolutionCandidates = candidates.filter { format in
            resolution.isAutomatic || Self.canProvideOutput(
                outputResolution(format),
                requested: resolution
            )
        }
        let fpsCandidates = resolutionCandidates.filter {
            $0.videoSupportedFrameRateRanges.contains {
                $0.minFrameRate <= requestedFrameRate && $0.maxFrameRate >= requestedFrameRate
            }
        }
        let exactCandidates = fpsCandidates.isEmpty ? resolutionCandidates : fpsCandidates
        let candidate = exactCandidates.sorted { lhs, rhs in
            let leftOutput = outputResolution(lhs)
            let rightOutput = outputResolution(rhs)
            if resolution.isAutomatic {
                if leftOutput.pixelCount != rightOutput.pixelCount {
                    return leftOutput.pixelCount > rightOutput.pixelCount
                }
            } else if leftOutput.pixelCount != rightOutput.pixelCount {
                return leftOutput.pixelCount < rightOutput.pixelCount
            }
            let left = CMVideoFormatDescriptionGetDimensions(lhs.formatDescription)
            let right = CMVideoFormatDescriptionGetDimensions(rhs.formatDescription)
            let leftPixels = Int64(left.width) * Int64(left.height)
            let rightPixels = Int64(right.width) * Int64(right.height)
            if leftPixels != rightPixels { return leftPixels > rightPixels }
            return Self.maximumFrameRate(for: lhs) > Self.maximumFrameRate(for: rhs)
        }.first ?? candidates.sorted { lhs, rhs in
            let requestedPixels = resolution.isAutomatic
                ? Int64.max
                : Int64(max(resolution.width, 1)) * Int64(max(resolution.height, 1))
            let leftOutput = outputResolution(lhs)
            let rightOutput = outputResolution(rhs)
            let leftPixels = Int64(leftOutput.pixelCount)
            let rightPixels = Int64(rightOutput.pixelCount)
            if requestedPixels == Int64.max {
                if leftPixels != rightPixels { return leftPixels > rightPixels }
                return Self.maximumFrameRate(for: lhs) > Self.maximumFrameRate(for: rhs)
            }
            let leftDistance = abs(leftPixels - requestedPixels)
            let rightDistance = abs(rightPixels - requestedPixels)
            if leftDistance != rightDistance { return leftDistance < rightDistance }
            return Self.maximumFrameRate(for: lhs) > Self.maximumFrameRate(for: rhs)
        }.first
        guard let candidate else {
            throw DualAspectRuntimeError.unsupported("The video format of the selected lens could not be configured.")
        }
        let appliedFrameRate = Self.clampedFrameRate(requestedFrameRate, for: candidate)
        let dimensions = CMVideoFormatDescriptionGetDimensions(candidate.formatDescription)
        let sourceOutputResolution = outputResolution(candidate)
        let appliedResolution = resolution.isAutomatic
            ? sourceOutputResolution
            : (Self.canProvideOutput(sourceOutputResolution, requested: resolution)
                ? resolution
                : sourceOutputResolution)
        let formatIndex = device.formats.firstIndex { $0 === candidate }
        let maximumFrameRate = candidate.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
        let formatID = formatIndex.map {
            "format-\($0)-\(dimensions.width)x\(dimensions.height)-\(maximumFrameRate)"
        }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = candidate
        UltraWideGeometricCorrection.applyWhileLocked(device)
        if UltraWideGeometricCorrection.containsUltraWide(device) {
            var fields = UltraWideGeometricCorrection.diagnosticFields(for: device)
            fields["device"] = device.localizedName
            fields["pane"] = pane.rawValue
            recordDiagnostic("ultrawide_geometric_correction", fields)
        }
        let duration = CMTime(value: 1, timescale: CMTimeScale(max(1, Int(appliedFrameRate.rounded()))))
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
        guard device.activeFormat === candidate else {
            throw DualAspectRuntimeError.configurationFailed(
                "The result of applying activeFormat on \(device.localizedName) differs from the requested format."
            )
        }
        let actualFrameRate = CMTimeGetSeconds(device.activeVideoMinFrameDuration)
        let readbackFrameRate = actualFrameRate.isFinite && actualFrameRate > 0
            ? 1 / actualFrameRate
            : appliedFrameRate
        var fallbackReasons: [String] = []
        if resolutionCandidates.isEmpty || fpsCandidates.isEmpty {
            fallbackReasons.append(
                "\(device.localizedName) format/FPS fallback: requested=\(resolution.rawValue)@\(requestedFrameRate), applied=\(appliedResolution.rawValue)@\(readbackFrameRate)"
            )
        }
        if frameRate > 0,
           abs(readbackFrameRate - frameRate) > 0.01,
           fpsCandidates.contains(where: { $0 === candidate }) {
            fallbackReasons.append(
                "\(device.localizedName) FPS fallback: requested=\(frameRate), applied=\(readbackFrameRate)"
            )
        }
        return ConfiguredFormat(
            resolution: appliedResolution,
            frameRate: readbackFrameRate,
            formatID: formatID,
            fallbackReason: fallbackReasons.isEmpty ? nil : fallbackReasons.joined(separator: "; ")
        )
    }

    private static func clampedFrameRate(
        _ requested: Double,
        for format: AVCaptureDevice.Format
    ) -> Double {
        let ranges = format.videoSupportedFrameRateRanges
            .sorted { $0.minFrameRate < $1.minFrameRate }
        guard let first = ranges.first else { return max(1, requested) }
        if ranges.contains(where: {
            $0.minFrameRate <= requested && requested <= $0.maxFrameRate
        }) {
            return requested
        }
        if requested < first.minFrameRate { return first.minFrameRate }
        return ranges.last?.maxFrameRate ?? max(1, requested)
    }

    private static func maximumFrameRate(for format: AVCaptureDevice.Format) -> Double {
        format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
    }

    private static func normalizedFrameRate(
        _ requested: Double,
        for device: AVCaptureDevice,
        resolution: DualAspectCaptureResolution,
        pane: DualAspectCapturePane,
        physicalOrientation: CameraPhysicalOrientation
    ) -> Double {
        guard requested.isFinite, requested > 0 else {
            let candidates = device.formats
                .filter { format in
                    guard format.isMultiCamSupported else { return false }
                guard !resolution.isAutomatic else { return true }
                let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                    let outputResolution = DualAspectCaptureResolution(
                        width: Int(dimensions.width),
                        height: Int(dimensions.height)
                    ).maximumAspectCrop(
                        portrait: pane == .vertical,
                        deviceOrientation: physicalOrientation
                    )
                    return canProvideOutput(outputResolution, requested: resolution)
                }
            let maximumPixelCount = candidates.map { format in
                let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                return Int64(dimensions.width) * Int64(dimensions.height)
            }.max() ?? Int64(0)
            return candidates
                .filter {
                    let dimensions = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
                    return Int64(dimensions.width) * Int64(dimensions.height) == maximumPixelCount
                }
                .map(Self.maximumFrameRate)
                .filter { $0.isFinite && $0 > 0 }
                .max() ?? 30
        }
        return requested
    }

    private static func canProvideOutput(
        _ source: DualAspectCaptureResolution,
        requested: DualAspectCaptureResolution
    ) -> Bool {
        guard !requested.isAutomatic else { return true }
        return max(source.width, source.height) >= max(requested.width, requested.height)
            && min(source.width, source.height) >= min(requested.width, requested.height)
    }

    private func restoreFormat(
        _ format: AVCaptureDevice.Format,
        minimumDuration: CMTime,
        maximumDuration: CMTime,
        on device: AVCaptureDevice
    ) throws {
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = format
        UltraWideGeometricCorrection.applyWhileLocked(device)
        device.activeVideoMinFrameDuration = minimumDuration
        device.activeVideoMaxFrameDuration = maximumDuration
    }

    private static func makeHardwareDiscoverySession() -> AVCaptureDevice.DiscoverySession {
        CameraHardwareDiscovery.discoverySession(
            position: .unspecified,
            deviceTypes: CameraHardwareDiscovery.videoDeviceTypes
        )
    }

    private static func physicalVideoDevices(
        in devices: [AVCaptureDevice]
    ) -> [AVCaptureDevice] {
        devices.filter { $0.constituentDevices.isEmpty }
    }

}
#endif

private struct ConfiguredDualCaptureAudioRoute {
    let descriptor: DualCaptureAudioRouteDescriptor
    let port: AVCaptureInput.Port
    let output: AVCaptureAudioDataOutput
    let queue: DispatchQueue
}

private final class DualAspectPreviewSampleBufferDelegate: NSObject,
    AVCaptureVideoDataOutputSampleBufferDelegate {
    private let frameSink: any DualAspectPreviewFrameSink

    init(frameSink: any DualAspectPreviewFrameSink) {
        self.frameSink = frameSink
        super.init()
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        frameSink.receive(output, didOutput: sampleBuffer, from: connection)
    }
}

private final class DualAspectSampleBufferDelegate: NSObject,
    AVCaptureVideoDataOutputSampleBufferDelegate {
    private let frameSink: any DualAspectPreviewFrameSink
    private let side: DualCaptureCameraSide
    private let recorder: DualCaptureRecordingCoordinator

    init(
        frameSink: any DualAspectPreviewFrameSink,
        side: DualCaptureCameraSide,
        recorder: DualCaptureRecordingCoordinator
    ) {
        self.frameSink = frameSink
        self.side = side
        self.recorder = recorder
        super.init()
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        frameSink.receive(output, didOutput: sampleBuffer, from: connection)
        recorder.appendVideo(sampleBuffer, side: side)
    }
}

private final class DualAspectAudioSampleBufferDelegate: NSObject,
    AVCaptureAudioDataOutputSampleBufferDelegate {
    private let route: DualCaptureAudioRouteDescriptor
    private let recorder: DualCaptureRecordingCoordinator?
    private let waveformSample: DualAspectWaveformSampleHandler?
    private let waveformGeneration: UInt64
    private let recordDiagnostic: (@Sendable (String, [String: String]) -> Void)?
    private let routeID: String
    private let label: String
    private let isShared: Bool
    private var didRecordWriterBridge = false

    init(
        route: DualCaptureAudioRouteDescriptor,
        recorder: DualCaptureRecordingCoordinator?,
        waveformSample: DualAspectWaveformSampleHandler?,
        waveformGeneration: UInt64,
        recordDiagnostic: (@Sendable (String, [String: String]) -> Void)?,
        audioRoutingPlan: DualAspectAudioRoutingPlan
    ) {
        self.route = route
        self.recorder = recorder
        self.waveformSample = waveformSample
        self.waveformGeneration = waveformGeneration
        self.recordDiagnostic = recordDiagnostic
        routeID = "dualAspect.\(route.role.rawValue).\(route.routeID)"
        label = switch route.role {
        case .frontCamera: "Vertical"
        case .backCamera: "Horizontal"
        case .aggregate: "Shared"
        // MICNAM1003: keep the routing role; present the extra input as auxiliary.
        case .unused: "Aux"
        }
        isShared = route.role == .aggregate
            || (audioRoutingPlan.verticalRouteID == route.routeID
                && audioRoutingPlan.horizontalRouteID == route.routeID)
        super.init()
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        waveformSample?(
            sampleBuffer,
            routeID,
            label,
            isShared,
            waveformGeneration
        )
        guard let recorder else { return }
        let result = recorder.appendAudio(sampleBuffer, routeID: route.routeID)
        if !didRecordWriterBridge,
           waveformSample != nil,
           result == .accepted {
            let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            if timestamp.isNumeric {
                didRecordWriterBridge = true
                let role: String = switch route.role {
                case .frontCamera: "front"
                case .backCamera: "back"
                case .aggregate: "shared"
                case .unused: "unused"
                }
                recordDiagnostic?("audio_waveform_writer_same_sample", [
                    "role": role,
                    "pts_seconds": String(format: "%.6f", timestamp.seconds),
                    "writer_disposition": result.rawValue
                ])
            }
        }
    }
}
