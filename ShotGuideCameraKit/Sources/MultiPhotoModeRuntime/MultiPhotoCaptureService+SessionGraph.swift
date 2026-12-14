#if os(iOS) || os(tvOS) || os(visionOS) || targetEnvironment(macCatalyst)

@preconcurrency import AVFoundation
import CameraCore
import CameraHardwareKit
import CameraMediaProcessing
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import ImagePipeline
import LUTKit
import MultiPhotoModeKit
import simd

// REFACTOR1117: moved unchanged out of MultiPhotoCaptureService.swift (capture graph configuration, session start/stop, phase capture).
extension MultiPhotoCaptureService {
    func configure(
        phase: MultiPhotoCapturePhase,
        maximumPhotoPixelCount: Int?,
        requestedPhotoDimensions: MultiPhotoDimensions?,
        operationID: UUID,
        phaseIndex: Int
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                var configurationOpen = false
                do {
                    guard AVCaptureMultiCamSession.isMultiCamSupported else {
                        throw MultiPhotoCaptureError.multiCamUnavailable
                    }
                    let inputConfigurations = try self.captureInputConfigurations(
                        for: phase,
                        requestedPhotoDimensions: requestedPhotoDimensions,
                        maximumPhotoPixelCount: maximumPhotoPixelCount
                    )
                    let budgetKey = self.hardwareBudgetKey(
                        for: phase,
                        inputs: inputConfigurations,
                        requestedPhotoDimensions: requestedPhotoDimensions,
                        maximumPhotoPixelCount: maximumPhotoPixelCount
                    )
                    if phase.roles.count > 1,
                       let previousCost = self.hardwareBudgetRejections[budgetKey] {
                        self.emit("capture_hardware_budget_cache_hit", [
                            "operation_id": operationID.uuidString,
                            "phase": String(phaseIndex),
                            "rejected_roles": phase.roles.map(\.rawValue).joined(separator: ","),
                            "device_ids": phase.deviceIDs.joined(separator: ","),
                            "configuration_key": Self.hardwareBudgetKeyDescription(budgetKey),
                            "prior_hardware_cost": String(previousCost),
                            "reason": "same_capture_configuration_previously_exceeded_hardware_budget",
                            "actual_plan": "sequential_fallback_before_configuration"
                        ])
                        throw MultiPhotoCaptureError.hardwareBudgetExceeded(previousCost)
                    }
                    self.session.beginConfiguration()
                    configurationOpen = true
                    for connection in self.session.connections {
                        self.session.removeConnection(connection)
                    }
                    self.previewConnections.removeAll(keepingCapacity: false)
                    self.previewDataOutputs.values.forEach {
                        $0.setSampleBufferDelegate(nil, queue: nil)
                    }
                    self.previewDataOutputs.removeAll(keepingCapacity: false)
                    self.previewFrameDelegates.removeAll(keepingCapacity: false)
                    self.previewFrameSourceGenerations.removeAll(keepingCapacity: false)
                    self.session.outputs.forEach(self.session.removeOutput)
                    self.session.inputs.forEach(self.session.removeInput)
                    self.configuredOutputs.removeAll(keepingCapacity: true)
                    self.configuredPreviewInputs.removeAll(keepingCapacity: false)

                    for inputConfiguration in inputConfigurations {
                        let role = inputConfiguration.role
                        let deviceID = inputConfiguration.deviceID
                        let device = inputConfiguration.device
                        try self.applySustainableFormat(
                            inputConfiguration.sustainableFormat,
                            on: device
                        )
                        // MERGESYNC1113: which sensor format each lens shoots from. iPhone 11 Pro, 11/13: the wide's
                        // shutter comes about 0.7 s after its request even when it is the only lens; the
                        // ultra-wide's does not. The format is the first suspect.
                        self.emit("capture_format_applied", Self.formatDiagnostics(
                            device.activeFormat, role: role, candidates: self.sustainableFormats(for: device)
                        ))
                        // MP4FOC1009: retain the selected AF point and restore
                        // continuous AF after a format change. An explicit
                        // user AE/AF lock must survive this graph transition.
                        if self.requestedLockedRole != role {
                            try self.configureContinuousPreviewFocus(on: device)
                        }
                        let input = try AVCaptureDeviceInput(device: device)
                        guard self.session.canAddInput(input) else {
                            throw MultiPhotoCaptureError.cannotAddInput(deviceID)
                        }
                        self.session.addInputWithNoConnections(input)
                        self.applyUltraWideGeometricCorrection(to: device, role: role)
                        // MPFAST1005: this is a still-only stream, not a video
                        // recording FPS. Match the existing MultiPhoto preview
                        // reservation while retaining native still dimensions
                        // and balanced quality. Adding the input clears the cap.
                        // MERGESYNC1113: one or two lenses feed the capture graph at 30 fps, three keep 15. The photos
                        // are taken from frames already in hand; at 15 fps the ultra-wide's was about 0.25 s old and
                        // the wide's 0.01-0.12 s, at 30 fps 0.14 s and 0.06-0.09 s, so the two shutters are 0.06-0.08 s
                        // apart instead of 0.12-0.25 s (iPhone 11 Pro, 11/13). The two-lens graph costs 0.69 instead
                        // of 0.45; three lenses at 30 fps were not tried and could pass the budget.
                        // Probe: `-camera.multiPhoto.captureInputFPS 15|30` forces either.
                        let forcedInputFPS = UserDefaults.standard.integer(forKey: "camera.multiPhoto.captureInputFPS")
                        let inputFPS: Int32 = forcedInputFPS == 15 || forcedInputFPS == 30
                            ? Int32(forcedInputFPS) : (phase.roles.count <= 2 ? 30 : 15)
                        input.videoMinFrameDurationOverride = CMTime(value: 1, timescale: inputFPS)

                        let output = AVCapturePhotoOutput()
                        guard self.session.canAddOutput(output) else {
                            throw MultiPhotoCaptureError.cannotAddOutput(deviceID)
                        }
                        self.session.addOutputWithNoConnections(output)
                        guard let port = input.ports.first(where: { $0.mediaType == .video }) else {
                            throw MultiPhotoCaptureError.cannotAddInput(deviceID)
                        }
                        let connection = AVCaptureConnection(inputPorts: [port], output: output)
                        let orientation = self.sensorOrientationRegistry.snapshot(
                            device: device,
                            role: role,
                            orientationEpoch: self.orientationEpoch,
                            supportsMirroring: role == .front,
                            mirrorsByDefault: role == .front
                        )
                        self.sensorOrientationSnapshots[role] = orientation
                        self.applyVideoRotation(
                            to: connection,
                            angle: self.captureRotationAngle(for: role)
                        )
                        guard self.session.canAddConnection(connection) else {
                            throw MultiPhotoCaptureError.cannotAddOutput(deviceID)
                        }
                        self.session.addConnection(connection)
                        self.configureFastPhotoCapture(on: output)
                        if let dimensions = inputConfiguration.selectedPhotoDimensions {
                            output.maxPhotoDimensions = dimensions
                        }
                        let configuredOutput = ConfiguredPhotoOutput(
                            role: role,
                            deviceID: deviceID,
                            device: device,
                            input: input,
                            output: output
                        )
                        self.configuredOutputs.append(configuredOutput)
                        self.preparePhotoSettings(for: configuredOutput, preallocatesPhotoResources: phase.roles.count == 1)
                    }
                    configurationOpen = false
                    try runCatchingObjCException { self.session.commitConfiguration() }
                    let hardwareCost = self.session.hardwareCost
                    self.emit("capture_graph_configured", [
                        "operation_id": operationID.uuidString,
                        "phase": String(phaseIndex),
                        "roles": phase.roles.map(\.rawValue).joined(separator: ","),
                        "hardware_cost": String(hardwareCost),
                        "input_max_fps": "15",
                        "photo_quality": "balanced"
                    ])
                    guard hardwareCost <= 1 else {
                        let error = MultiPhotoCaptureError.hardwareBudgetExceeded(hardwareCost)
                        if MultiPhotoHardwareBudgetPolicy.shouldRemember(cost: hardwareCost, phase: phase) {
                            self.rememberHardwareBudgetRejection(budgetKey, cost: hardwareCost)
                            self.emit("capture_hardware_budget_rejection_cached", [
                                "operation_id": operationID.uuidString,
                                "phase": String(phaseIndex),
                                "roles": phase.roles.map(\.rawValue).joined(separator: ","),
                                "device_ids": phase.deviceIDs.joined(separator: ","),
                                "requested_dimensions": Self.dimensionDescription(requestedPhotoDimensions),
                                "maximum_pixel_count": maximumPhotoPixelCount.map { String($0) } ?? "none",
                                "configuration_key": Self.hardwareBudgetKeyDescription(budgetKey),
                                "hardware_cost": String(hardwareCost),
                                "reason": "committed_capture_graph_hardware_cost_exceeded_one",
                                "actual_plan": "rejected_before_start_running"
                            ])
                        }
                        throw error
                    }
                    continuation.resume()
                } catch {
                    if configurationOpen { _ = try? runCatchingObjCException { self.session.commitConfiguration() } }
                    self.configuredOutputs.removeAll(keepingCapacity: false)
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func startSession() async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if !self.session.isRunning { self.session.startRunning() }
                self.emit("capture_session_start_result", [
                    "is_running": String(self.session.isRunning),
                    "is_interrupted": String(self.session.isInterrupted),
                    "input_count": String(self.session.inputs.count),
                    "output_count": String(self.session.outputs.count),
                    "hardware_cost": String(self.session.hardwareCost),
                    "system_pressure_cost": self.sessionSystemPressureCostDescription,
                    "multi_cam_supported": String(AVCaptureMultiCamSession.isMultiCamSupported)
                ])
                continuation.resume()
            }
        }
    }

    func observeSessionNotifications() {
        let center = NotificationCenter.default
        sessionNotificationObservers = [
            center.addObserver(
                forName: AVCaptureSession.runtimeErrorNotification,
                object: session,
                queue: nil
            ) { [weak self] notification in
                let error = notification.userInfo?[AVCaptureSessionErrorKey] as? NSError
                let fields = [
                    "domain": error?.domain ?? "unknown",
                    "code": error.map { String($0.code) } ?? "unknown",
                    "description": error?.localizedDescription ?? "unknown"
                ]
                // REVTOP1027 (C8): these notifications can arrive on main while `queue` is
                // inside startRunning(); read the session state on `queue`, not here.
                self?.queue.async { [weak self] in
                    guard let self else { return }
                    self.emit("capture_session_runtime_error", fields.merging([
                        "is_running": String(self.session.isRunning),
                        "is_interrupted": String(self.session.isInterrupted),
                        "hardware_cost": String(self.session.hardwareCost),
                        "system_pressure_cost": self.sessionSystemPressureCostDescription
                    ]) { $1 })
                }
            },
            center.addObserver(
                forName: AVCaptureSession.wasInterruptedNotification,
                object: session,
                queue: nil
            ) { [weak self] notification in
                let reason = (notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber)?
                    .stringValue ?? "unknown"
                self?.queue.async { [weak self] in
                    guard let self else { return }
                    self.emit("capture_session_interrupted", [
                        "reason": reason,
                        "is_running": String(self.session.isRunning),
                        "hardware_cost": String(self.session.hardwareCost),
                        "system_pressure_cost": self.sessionSystemPressureCostDescription
                    ])
                }
            },
            center.addObserver(
                forName: AVCaptureSession.interruptionEndedNotification,
                object: session,
                queue: nil
            ) { [weak self] _ in
                self?.queue.async { [weak self] in
                    guard let self else { return }
                    self.emit("capture_session_interruption_ended", [
                        "is_running": String(self.session.isRunning)
                    ])
                }
            }
        ]
    }

    private var sessionSystemPressureCostDescription: String {
        #if os(visionOS)
        return "unavailable"
        #else
        return String(session.systemPressureCost)
        #endif
    }

    func preparedCaptureGraphMatches(
        phase: MultiPhotoCapturePhase,
        maximumPhotoPixelCount: Int?
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                let matches = MultiPhotoCaptureGraphReadiness.preparedGraphMatches(
                    session: self.session,
                    outputs: self.configuredOutputs,
                    phase: phase,
                    hasActiveDelegates: !self.activeDelegates.isEmpty,
                    requestedDimensions: {
                        self.requestedPhotoDimensionsByRole[$0] ?? self.previewRequestedPhotoDimensions
                    },
                    expectedDimensions: {
                        self.preferredPhotoDimensions(
                            for: $0.device,
                            role: $0.role,
                            preferLowestCost: false,
                            requested: self.previewRequestedPhotoDimensions,
                            maximumPixelCount: maximumPhotoPixelCount
                        )
                    },
                    photoAspectMatches: Self.photoAspectMatches
                )
                continuation.resume(returning: matches)
            }
        }
    }

    private func configureFastPhotoCapture(on output: AVCapturePhotoOutput) {
        output.maxPhotoQualityPrioritization = .balanced
        if output.isZeroShutterLagSupported {
            output.isZeroShutterLagEnabled = true
        }
        if output.isResponsiveCaptureSupported {
            output.isResponsiveCaptureEnabled = true
        }
        // APICAM1105 (user): it can lower quality during rapid captures, so Multi Photo keeps it off.
        if output.isFastCapturePrioritizationSupported {
            output.isFastCapturePrioritizationEnabled = false
        }
    }

    func preparePhotoSettings(for configured: ConfiguredPhotoOutput, preallocatesPhotoResources: Bool = true) {
        let output = configured.output
        let settings = AVCapturePhotoSettings()
        settings.maxPhotoDimensions = configured.output.maxPhotoDimensions
        settings.photoQualityPrioritization = configured.output.maxPhotoQualityPrioritization
        let shutterSound = PhotoShutterSoundConfiguration.apply(
            to: settings,
            output: configured.output
        )
        let role = configured.role.rawValue
        let dimensions = configured.output.maxPhotoDimensions
        emit("photo_dimensions_applied", [
            "role": role, "width": String(dimensions.width), "height": String(dimensions.height)
        ])
        // MPFAST1005: simultaneous outputs share the native preparation
        // budget. Per-output reservation can starve the other sensors; let the
        // grouped requests schedule those resources together instead.
        guard preallocatesPhotoResources else {
            emit("photo_preparation_scheduled_with_group", ["role": role])
            return
        }
        output.setPreparedPhotoSettingsArray([settings]) { [weak self] prepared, error in
            guard let self else { return }
            let failure = error?.localizedDescription
            self.queue.async {
                // Ignore preparation callbacks from an already retired graph.
                guard self.configuredOutputs.contains(where: { $0.output === output }) else { return }
                self.emit("photo_settings_prepared", [
                    "role": role,
                    "width": String(dimensions.width),
                    "height": String(dimensions.height),
                    "prepared": String(prepared),
                    "error": failure ?? ""
                ].merging(shutterSound.diagnosticFields) { _, value in value })
            }
        }
    }

    func stopSession() async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if self.session.isRunning { self.session.stopRunning() }
                continuation.resume()
            }
        }
    }

    func waitUntilCaptureReady(
        phase: MultiPhotoCapturePhase,
        operation: OperationToken
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(3))
        var lastReason = "session_not_ready"
        while clock.now < deadline {
            try validate(operation)
            let check = await withCheckedContinuation { continuation in
                queue.async {
                    continuation.resume(returning: self.captureReadinessCheck(for: phase))
                }
            }
            switch check {
            case .ready:
                return
            case .waiting(let reason):
                lastReason = reason
                try await Task.sleep(for: .milliseconds(40))
            case .failed(let error):
                throw error
            }
        }
        throw MultiPhotoCaptureError.captureOutputNotReady(lastReason)
    }

    private func captureReadinessCheck(for phase: MultiPhotoCapturePhase) -> CaptureReadinessCheck {
        MultiPhotoCaptureGraphReadiness.check(
            session: session,
            outputs: configuredOutputs,
            phase: phase,
            hasActiveDelegates: !activeDelegates.isEmpty,
            deviceRole: { self.role(for: $0) }
        )
    }

    func capturePhase(
        phase: MultiPhotoCapturePhase,
        preferredCaptureRole: MultiCameraRole?,
        fallbackTimestamp: CaptureClock,
        operation: OperationToken,
        maximumAdditionalBytes: Int
    ) async throws -> MultiPhotoPhaseOutcome<CapturedPhoto> {
        let submissionGate = MultiPhotoCaptureSubmissionGate()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    guard self.captureOperation.isOperationValid(operation) else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    guard phase.roles.count == phase.deviceIDs.count else {
                        continuation.resume(throwing: MultiPhotoCaptureError.captureFailed("The photo roles and device configuration do not match."))
                        return
                    }
                    let outputs = self.configuredOutputs
                    guard outputs.count == phase.roles.count else {
                        continuation.resume(throwing: MultiPhotoCaptureError.captureFailed(
                            "The photo output configuration does not match."
                        ))
                        return
                    }
                    guard maximumAdditionalBytes > 0 else {
                        continuation.resume(throwing: MultiPhotoCaptureError.memoryLimitExceeded)
                        return
                    }
                    switch self.captureReadinessCheck(for: phase) {
                    case .ready:
                        break
                    case .waiting(let reason):
                        continuation.resume(throwing: MultiPhotoCaptureError.captureOutputNotReady(reason))
                        return
                    case .failed(let error):
                        continuation.resume(throwing: error)
                        return
                    }
                    let coordinatorID = UUID()
                    let coordinator = CapturePhaseCoordinator(
                        expectedRoles: outputs.map(\.role),
                        maxBytes: maximumAdditionalBytes
                    ) { result in
                        self.captureOperation.clearActivePhaseCoordinator(id: coordinatorID)
                        continuation.resume(with: result)
                    }
                    self.captureOperation.setActivePhaseCoordinator(coordinator, id: coordinatorID, submissionGate: submissionGate)
                    // MPFAST1005: prepare the whole group before submitting any
                    // shutter request. No diagnostic callback belongs between
                    // two capturePhoto calls in a simultaneous phase.
                    var requests: [(output: AVCapturePhotoOutput, settings: AVCapturePhotoSettings,
                        delegate: MultiPhotoDelegate, delegateID: String, fields: [String: String])] = []
                    let submissionOrder = MultiPhotoCapturePriorityPolicy.fastestFirstSubmissionOrder(
                        roles: outputs.map(\.role), preferredRole: preferredCaptureRole,
                        userFocusedRoles: self.userFocusedRoles
                    )
                    for outputIndex in submissionOrder {
                        let configured = outputs[outputIndex]
                        let delegateID = UUID().uuidString
                        let orientationResolution = self.orientationResolution(for: configured.role)
                        let delegate = MultiPhotoDelegate(
                            role: configured.role,
                            deviceID: configured.deviceID,
                            appliedPhotoDimensions: MultiPhotoDimensions(
                                width: Int(configured.output.maxPhotoDimensions.width),
                                height: Int(configured.output.maxPhotoDimensions.height)
                            ),
                            fallbackTimestamp: fallbackTimestamp,
                            orientationResolution: orientationResolution
                        ) { result in
                            self.queue.async {
                                self.activeDelegates.removeValue(forKey: delegateID)
                                switch result {
                                case .success(let photo):
                                    if let sample = photo.calibrationSample {
                                        // DISTTABLE1112: values the device sent with this shot.
                                        switch self.lensDistortionStore.record(role: photo.role, sample: sample) {
                                        case .success(let entry):
                                            self.emit("lens_distortion_delivered", [
                                                "role": photo.role.rawValue,
                                                "coefficients": entry.coefficients.map { String($0) }.joined(separator: ","),
                                                "fit_residual_px": String(entry.fitResidualPixels ?? 0)
                                            ])
                                        case .failure(let error):
                                            self.emit("lens_distortion_delivered", [
                                                "role": photo.role.rawValue, "fit_error": String(describing: error)
                                            ])
                                        }
                                    }
                                    self.emit("photo_delegate_complete", [
                                        "operation_id": operation.id.uuidString,
                                        "role": photo.role.rawValue,
                                        "device": photo.deviceID,
                                        "bytes": String(photo.data.count),
                                        "native_capture_timestamp_valid": String(photo.hasNativeCaptureTimestamp),
                                        "capture_timestamp_ns": String(photo.presentationTimestamp.nanoseconds),
                                        "processing_callback_timestamp_ns": String(photo.hostTimestamp.nanoseconds)
                                    ])
                                case .failure(let error):
                                    let lensError = MultiPhotoCaptureError.lensFailure(role: configured.role, error: error)
                                    self.emit("photo_delegate_failed", [
                                        "operation_id": operation.id.uuidString,
                                        "role": configured.role.rawValue,
                                        "device": configured.deviceID,
                                        "error": error.localizedDescription,
                                        "error_domain": lensError.underlyingDomain ?? "none",
                                        "error_code": lensError.underlyingCode.map { String($0) } ?? "none",
                                        "media_services_reset": String(lensError.isMediaServicesReset)
                                    ])
                                }
                                coordinator.receive(role: configured.role, result)
                            }
                        }
                        self.activeDelegates[delegateID] = delegate
                        let settings = AVCapturePhotoSettings()
                        settings.maxPhotoDimensions = configured.output.maxPhotoDimensions
                        settings.photoQualityPrioritization = configured.output.maxPhotoQualityPrioritization
                        // MERGESYNC1113 (probe): `-camera.multiPhoto.captureQuality speed` asks for the fastest
                        // shutter. iPhone 11 Pro, 11/13: with `balanced` the three requests leave within 3 ms but
                        // the wide's shutter comes 0.74 s after its request (ultra-wide and telephoto: under 0.1 s).
                        #if DEBUG
                        if UserDefaults.standard.string(forKey: "camera.multiPhoto.captureQuality") == "speed" {
                            settings.photoQualityPrioritization = .speed
                        }
                        #endif
                        let shutterSound = PhotoShutterSoundConfiguration.apply(
                            to: settings,
                            output: configured.output
                        )
                        // DISTTABLE1112: ask for the lens values only where AVFoundation allows it. Nothing
                        // about the capture is changed to make it allowed; the answer is recorded.
                        let calibrationSupported = configured.output.isCameraCalibrationDataDeliverySupported
                        let calibrationDelivery = LensCalibrationDeliveryPolicy.decision(
                            outputSupportsDelivery: calibrationSupported,
                            constituentDeviceCount: settings.virtualDeviceConstituentPhotoDeliveryEnabledDevices.count
                        )
                        if calibrationDelivery.isEnabled {
                            settings.isCameraCalibrationDataDeliveryEnabled = true
                        }
                        let requestFields = [
                            "operation_id": operation.id.uuidString,
                            "role": configured.role.rawValue,
                            "device": configured.deviceID,
                            "width": String(settings.maxPhotoDimensions.width),
                            "height": String(settings.maxPhotoDimensions.height),
                            "quality": String(settings.photoQualityPrioritization.rawValue),
                            "exposure_ms": String(format: "%.2f", configured.device.exposureDuration.seconds * 1000),
                            "readiness": String(configured.output.captureReadiness.rawValue),
                            "capture_rotation": String(orientationResolution.captureRotationDegrees),
                            "orientation_epoch": String(orientationResolution.orientationEpoch),
                            "mirrored": String(orientationResolution.captureTransform.mirrorsHorizontally),
                            "zero_shutter_lag": String(configured.output.isZeroShutterLagEnabled),
                            "responsive_capture": String(configured.output.isResponsiveCaptureEnabled),
                            "fast_capture": String(configured.output.isFastCapturePrioritizationEnabled),
                            "preferred_capture_role": preferredCaptureRole?.rawValue ?? "none",
                            "calibration_delivery_supported": String(calibrationSupported),
                            "calibration_delivery": calibrationDelivery.reason
                        ].merging(MultiPhotoCaptureFocusReadiness.diagnosticFields(for: configured.device)) { _, value in value }
                            .merging(shutterSound.diagnosticFields) { _, value in value }
                        requests.append((configured.output, settings, delegate, delegateID, requestFields))
                    }
                    if !self.captureOperation.isOperationValid(operation) { submissionGate.cancel() }
                    var submittedAt: [UInt64] = []
                    var rejected: [(index: Int, error: Error)] = []
                    let submitted = submissionGate.submitIfActive {
                        for (index, request) in requests.enumerated() {
                            submittedAt.append(DispatchTime.now().uptimeNanoseconds)
                            if let error = self.photoSubmissionGuard({
                                request.output.capturePhoto(with: request.settings, delegate: request.delegate)
                            }) {
                                rejected.append((index, error))
                            }
                        }
                    }
                    guard submitted else {
                        for request in requests {
                            self.activeDelegates.removeValue(forKey: request.delegateID)
                        }
                        coordinator.cancel(with: CancellationError())
                        return
                    }
                    // RELFIX1126: a refused request never calls its delegate, so it is reported here.
                    for (index, error) in rejected {
                        let role = outputs[submissionOrder[index]].role
                        self.activeDelegates.removeValue(forKey: requests[index].delegateID)
                        self.emit("photo_request_rejected", requests[index].fields.merging(
                            ["error": error.localizedDescription]) { _, value in value })
                        coordinator.receive(role: role, .failure(error))
                    }
                    // AUDIT1113 (A4): the deadline keeps the photos that arrived; silent lenses are reported.
                    // C5 (PAIDQA1120): a delegate that never answers is dropped when the deadline fires, so
                    // it cannot make `activeDelegates` look busy until `stop()`.
                    let delegateIDs = requests.map(\.delegateID)
                    self.queue.asyncAfter(deadline: .now() + 15) {
                        coordinator.timeOut()
                        for id in delegateIDs { self.activeDelegates.removeValue(forKey: id) }
                    }
                    for (index, request) in requests.enumerated() {
                        self.emit("photo_request_begin", request.fields.merging([
                            "request_host_nanoseconds": String(submittedAt[index]),
                            "group_request_span_nanoseconds": String((submittedAt.last ?? 0) - (submittedAt.first ?? 0))
                        ]) { _, value in value })
                    }
                }
            }
        } onCancel: {
            submissionGate.cancel()
            self.captureOperation.cancelActivePhaseCoordinator(with: CancellationError())
        }
    }
}

#endif
