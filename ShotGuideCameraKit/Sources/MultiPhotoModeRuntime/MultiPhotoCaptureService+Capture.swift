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

// REFACTOR1117: moved unchanged out of MultiPhotoCaptureService.swift (capture, originals and staged processing entry points).
extension MultiPhotoCaptureService {
    public func capture(
        roles: [MultiCameraRole],
        lutConfiguration: MultiPhotoLUTConfiguration = .init(),
        lutLibrary: LUTLibrary = .init(),
        outputFormat: MultiPhotoOutputFormat = .heif,
        requestedPhotoDimensions: MultiPhotoDimensions? = nil,
        maximumPhotoPixelCount: Int? = nil,
        compositionRequest: MultiPhotoCompositionRequest? = nil
    ) async throws -> MultiPhotoMemoryResult {
        let staged = try await captureOriginals(
            roles: roles,
            requestedPhotoDimensions: requestedPhotoDimensions,
            maximumPhotoPixelCount: maximumPhotoPixelCount
        )
        return await processStagedOriginals(
            staged,
            lutConfiguration: lutConfiguration,
            lutLibrary: lutLibrary,
            outputFormat: outputFormat,
            compositionRequest: compositionRequest
        )
    }

    /// Captures every requested sensor into memory first. This method returns
    /// before any LUT derivative or Photos write is started, allowing callers
    /// to restore the live preview immediately after the final photo delegate.
    /// MPTORCH1108 (user): Multi Photo fires three lenses in a row, so the light stays on until all are taken.
    /// `true` only arms the light: it is lit once each lens group's session is running (lit earlier it
    /// blinks when the take restarts the session). `false` turns it off and returns the first failure
    /// seen while the take ran, or nil when every application succeeded.
    @discardableResult
    public func setCaptureTorch(_ enabled: Bool) async -> String? {
        await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            queue.async { [self] in
                captureTorchEnabled = enabled
                if enabled {
                    captureTorchLastFailure = nil
                    continuation.resume(returning: nil)
                } else {
                    let offFailure = applyCaptureTorchOnQueue()
                    continuation.resume(returning: captureTorchLastFailure ?? offFailure)
                }
            }
        }
    }

    /// The take stops and restarts the session between lens groups, which drops the torch.
    private func reapplyCaptureTorch() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                if captureTorchEnabled, let failure = applyCaptureTorchOnQueue(), captureTorchLastFailure == nil {
                    captureTorchLastFailure = failure
                }
                continuation.resume()
            }
        }
    }

    private func readUserFocusedRoles() async -> Set<MultiCameraRole> {
        await withCheckedContinuation { (continuation: CheckedContinuation<Set<MultiCameraRole>, Never>) in
            queue.async { [self] in
                continuation.resume(returning: userFocusedRoles)
            }
        }
    }

    private func applyCaptureTorchOnQueue() -> String? {
        let devices = session.inputs.compactMap { ($0 as? AVCaptureDeviceInput)?.device }.filter(\.hasTorch)
        guard let device = devices.first(where: { $0.deviceType == .builtInWideAngleCamera }) ?? devices.first else {
            return "no_torch_device"
        }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if captureTorchEnabled { try device.setTorchModeOn(level: 1) } else { device.torchMode = .off }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public func captureOriginals(
        roles: [MultiCameraRole],
        preferredCaptureRole: MultiCameraRole? = nil,
        requestedPhotoDimensions: MultiPhotoDimensions? = nil,
        maximumPhotoPixelCount: Int? = nil,
        horizonRollRadians: Double? = nil,
        horizonFixedCropRadians: Double? = nil,
        horizonOutputIsHEIF: Bool = true
    ) async throws -> MultiPhotoStagedResult {
        let operation = try captureOperation.beginOperation()
        defer { captureOperation.finishOperation(operation) }
        let operationStartedAt = hostClock()
        await pausePreviewCycling(clearPhases: false)
        guard AVCaptureMultiCamSession.isMultiCamSupported else {
            throw MultiPhotoCaptureError.multiCamUnavailable
        }
        previewRequestedPhotoDimensions = requestedPhotoDimensions
        previewMaximumPhotoPixelCount = maximumPhotoPixelCount

        let originalPlan = self.plan(for: roles, preferredCaptureRole: preferredCaptureRole)
        var plan = await avoidingKnownHardwareBudgetRejections(
            in: originalPlan,
            requestedPhotoDimensions: requestedPhotoDimensions,
            maximumPhotoPixelCount: maximumPhotoPixelCount,
            operationID: operation.id
        )
        plan = MultiPhotoCapturePriorityPolicy.prioritizing(plan, preferredRole: preferredCaptureRole)
        guard plan.kind != .unavailable else { throw MultiPhotoCaptureError.noSupportedPlan }
        emit("capture_originals_begin", [
            "operation_id": operation.id.uuidString,
            "roles": roles.map(\.rawValue).joined(separator: ","),
            "preferred_capture_role": preferredCaptureRole?.rawValue ?? "none",
            "strategy": plan.strategy?.rawValue ?? "unknown",
            "phase_count": String(plan.phases.count),
            "planned_phases": capturePlanDescription(plan),
            "plan_reason": plan.reason ?? "none"
        ])

        let takeID = UUID().uuidString
        let commonStart = hostClock()
        var capturedPhotos: [CapturedPhoto] = []
        var completedPhases: [MultiPhotoCapturePhase] = []
        var phaseTimings: [MultiPhotoPhaseTiming] = []
        var retainedBytes = 0

        var didUseSequentialFallback = false
        var currentPhase: MultiPhotoCapturePhase?
        // AUDIT1113 (A4/D4): lenses that failed in this take, and how many reset retries were used.
        var roleFailures: [MultiPhotoRoleFailure] = []
        var mediaServicesResetRetries = 0
        captureLoop: while true {
            do {
                try validate(operation)
                let phaseIndexBase = phaseTimings.count
                var canReusePreparedFirstPhase = false
                if let firstPhase = plan.phases.first {
                    canReusePreparedFirstPhase = await preparedCaptureGraphMatches(
                        phase: firstPhase,
                        maximumPhotoPixelCount: maximumPhotoPixelCount
                    )
                }
                if canReusePreparedFirstPhase {
                    emit("warm_capture_graph_reused", [
                        "operation_id": operation.id.uuidString,
                        "roles": plan.phases[0].roles.map(\.rawValue).joined(separator: ",")
                    ])
                } else {
                    try await stopSession()
                }
                for (phaseIndex, phase) in plan.phases.enumerated() {
                    currentPhase = phase
                    let manifestPhaseIndex = phaseIndexBase + phaseIndex
                    emit("phase_prepare_begin", [
                        "operation_id": operation.id.uuidString,
                        "phase": String(manifestPhaseIndex),
                        "roles": phase.roles.map(\.rawValue).joined(separator: ","),
                        "devices": phase.deviceIDs.joined(separator: ",")
                    ])
                    try validate(operation)
                    if phaseIndex != 0 || !canReusePreparedFirstPhase {
                        try await configure(
                            phase: phase,
                            maximumPhotoPixelCount: maximumPhotoPixelCount,
                            requestedPhotoDimensions: requestedPhotoDimensions,
                            operationID: operation.id,
                            phaseIndex: manifestPhaseIndex
                        )
                        try validate(operation)
                        try await startSession()
                    }
                    await reapplyCaptureTorch()
                    try await waitUntilCaptureReady(phase: phase, operation: operation)
                    // REVIEW1130 K2: read on the queue without blocking a cooperative thread.
                    let focusedRoles = await readUserFocusedRoles()
                    try await MultiPhotoCaptureFocusReadiness.waitUntilSettled(
                        on: queue,
                        operationID: operation.id,
                        isPreparedGraph: phaseIndex == 0 && canReusePreparedFirstPhase,
                        userFocusedRoles: focusedRoles,
                        automaticRoleCapSeconds: Self.automaticRoleCapSeconds,
                        outputs: {
                            try self.validate(operation)
                            return self.configuredOutputs
                        },
                        record: { self.emit($0, $1) }
                    )
                    emit("phase_prepare_ready", [
                        "operation_id": operation.id.uuidString,
                        "phase": String(manifestPhaseIndex),
                        "output_count": String(phase.roles.count),
                        "warm_graph": String(phaseIndex == 0 && canReusePreparedFirstPhase),
                        "elapsed_ms": String(
                            Double(operationStartedAt.offset(to: hostClock())) / 1_000_000
                        )
                    ])
                    let phaseStart = hostClock()
                    let outcome = try await capturePhase(
                        phase: phase,
                        preferredCaptureRole: preferredCaptureRole,
                        fallbackTimestamp: phaseStart,
                        operation: operation,
                        maximumAdditionalBytes: maxInMemoryBytes - retainedBytes
                    )
                    try validate(operation)
                    try await stopSession()
                    canReusePreparedFirstPhase = false

                    var captured: [CapturedPhoto] = []
                    for item in outcome.photos {
                        // AUDIT1113: a photo over the byte cap costs that lens only.
                        guard retainedBytes + item.data.count <= maxInMemoryBytes else {
                            roleFailures.append(MultiPhotoRoleFailure(role: item.role, error: .memoryLimitExceeded))
                            continue
                        }
                        retainedBytes += item.data.count
                        captured.append(item)
                        capturedPhotos.append(item)
                    }
                    roleFailures.append(contentsOf: outcome.failures)
                    for failure in outcome.failures {
                        emit("photo_lens_failed_take_continues", [
                            "audit": "AUDIT1113",
                            "operation_id": operation.id.uuidString,
                            "role": failure.role.rawValue,
                            "error": failure.error.localizedDescription,
                            "error_domain": failure.error.underlyingDomain ?? "none",
                            "error_code": failure.error.underlyingCode.map { String($0) } ?? "none",
                            "kept_photo_count": String(capturedPhotos.count)
                        ])
                    }
                    if outcome.failures.contains(where: { if case .captureTimedOut = $0.error { return true }; return false }) {
                        // A lens that never answered still owns its delegate; let it drain before the next phase.
                        try? await waitForDelegatesToDrain(timeout: .seconds(4))
                    }
                    if let first = captured.map(\.presentationTimestamp).min(by: {
                        $0.nanoseconds < $1.nanoseconds
                    }), let last = captured.map(\.presentationTimestamp).max(by: {
                        $0.nanoseconds < $1.nanoseconds
                    }) {
                        phaseTimings.append(MultiPhotoPhaseTiming(
                            phaseIndex: manifestPhaseIndex,
                            firstCaptureTimestamp: first,
                            lastCaptureTimestamp: last,
                            actualDurationNanoseconds: first.offset(to: last)
                        ))
                    }
                    completedPhases.append(phase)
                    currentPhase = nil
                }
                // AUDIT1113 (D4): lenses that failed with a media-services reset (-11819) are taken again
                // (`multiPhotoRetryLimit`); the loop restarts the session for them (stop → configure → start → ready).
                let retryRoles = MediaServicesResetPolicy.rolesToRetry(
                    failures: roleFailures.map { ($0.role, $0.error.isMediaServicesReset) },
                    retriesUsed: mediaServicesResetRetries
                ).filter { role in !capturedPhotos.contains { $0.role == role } }
                if !retryRoles.isEmpty {
                    mediaServicesResetRetries += 1
                    roleFailures.removeAll { retryRoles.contains($0.role) }
                    let retryPlan = MultiPhotoCapturePriorityPolicy.prioritizing(
                        self.plan(for: retryRoles), preferredRole: preferredCaptureRole)
                    emit("multi_photo_media_services_reset_retry", [
                        "audit": "AUDIT1113",
                        "operation_id": operation.id.uuidString,
                        "roles": retryRoles.map(\.rawValue).joined(separator: ","),
                        "kept_photo_count": String(capturedPhotos.count),
                        "attempt": String(mediaServicesResetRetries),
                        "actual_plan": capturePlanDescription(retryPlan)
                    ])
                    if retryPlan.kind != .unavailable {
                        // Give the media server a moment to come back before the session restarts.
                        // NEXT1128: a second reset in a row waits longer.
                        try await Task.sleep(for: .milliseconds(500 * mediaServicesResetRetries))
                        plan = retryPlan
                        continue captureLoop
                    }
                    roleFailures.append(contentsOf: retryRoles.map {
                        MultiPhotoRoleFailure(role: $0, error: .noSupportedPlan)
                    })
                }
                break
            } catch let captureError {
                try? await stopSession()
                var delegatesDrained = true
                do {
                    try await waitForDelegatesToDrain(timeout: .seconds(4))
                } catch let drainError {
                    delegatesDrained = false
                    emit("photo_delegate_drain_timeout", [
                        "timeout_ms": "4000",
                        "operation_id": operation.id.uuidString,
                        "capture_error": captureError.localizedDescription,
                        "drain_error": drainError.localizedDescription
                    ])
                }
                // AUDIT1113: a lens that already failed in this take is not taken again by the fallback.
                let completedRoles = Set(capturedPhotos.map(\.role)).union(roleFailures.map(\.role))
                let remainingRoles = roles.filter { !completedRoles.contains($0) }
                let canFallback = shouldFallBackToSequential(captureError)
                    && !isSingleRoleHardwareBudgetFailure(captureError, phase: currentPhase)
                let canRefineConcurrency = isHardwareBudgetOverage(captureError)
                    && (currentPhase?.roles.count ?? 0) > 1
                guard delegatesDrained,
                      (!didUseSequentialFallback || canRefineConcurrency),
                      canFallback,
                      !remainingRoles.isEmpty else {
                    emit("capture_originals_failed", [
                        "operation_id": operation.id.uuidString,
                        "error": captureError.localizedDescription,
                        "failed_phase": currentPhase.map { $0.roles.map(\.rawValue).joined(separator: ",") } ?? "unknown",
                        "actual_plan": capturePlanDescription(plan),
                        "exact_simultaneous": String(plan.isExactSimultaneous),
                        "unsupported_single_role_hardware_cost": String(
                            isSingleRoleHardwareBudgetFailure(captureError, phase: currentPhase)
                        ),
                        "kept_photo_count": String(capturedPhotos.count)
                    ])
                    // AUDIT1113 (A4): photos already received are saved; the lenses still to come are
                    // reported missing. A cancelled take (mode left) keeps nothing, as before.
                    guard !capturedPhotos.isEmpty, !(captureError is CancellationError),
                          captureOperation.isOperationValid(operation) else {
                        throw captureError
                    }
                    let failure = MultiPhotoCaptureError.lensFailure(
                        role: remainingRoles.first ?? currentPhase?.roles.first ?? .backWide, error: captureError)
                    roleFailures.append(contentsOf: remainingRoles.map { MultiPhotoRoleFailure(role: $0, error: failure) })
                    break captureLoop
                }
                didUseSequentialFallback = true
                previewMaximumPhotoPixelCount = maximumPhotoPixelCount
                let fallbackPlan: MultiPhotoCapturePlan
                if canRefineConcurrency, let failedPhase = currentPhase,
                   let refined = MultiPhotoHardwareBudgetPolicy.reducedConcurrencyPhases(for: failedPhase) {
                    let retryPhases = plan.phases.flatMap { phase -> [MultiPhotoCapturePhase] in
                        let candidates = phase == failedPhase ? refined : [phase]
                        return candidates.compactMap { candidate in
                            let pairs = zip(candidate.roles, candidate.deviceIDs).filter { !completedRoles.contains($0.0) }
                            guard !pairs.isEmpty else { return nil }
                            return MultiPhotoCapturePhase(roles: pairs.map(\.0), deviceIDs: pairs.map(\.1))
                        }
                    }
                    fallbackPlan = MultiPhotoCapturePlan(kind: .sequential, phases: retryPhases,
                        isExactSimultaneous: false, reason: "hardware_budget_smaller_concurrent_group",
                        strategy: self.strategy(for: retryPhases))
                } else if remainingRoles.count == roles.count {
                    fallbackPlan = sequentialPlan(for: remainingRoles) ?? MultiPhotoCapturePlan(
                        kind: .unavailable,
                        isExactSimultaneous: false,
                        reason: "requested_roles_not_supported"
                    )
                } else {
                    fallbackPlan = self.plan(for: remainingRoles)
                }
                let retryPlan = MultiPhotoCapturePriorityPolicy.prioritizing(
                    fallbackPlan, preferredRole: preferredCaptureRole
                )
                emit("capture_sequential_fallback", [
                    "operation_id": operation.id.uuidString,
                    "error": captureError.localizedDescription,
                    "remaining_roles": remainingRoles.map(\.rawValue).joined(separator: ","),
                    "plan_reason": retryPlan.reason ?? "none",
                    "actual_plan": capturePlanDescription(retryPlan),
                    "exact_simultaneous": String(retryPlan.isExactSimultaneous)
                ])
                plan = retryPlan
                guard plan.kind != .unavailable else {
                    throw MultiPhotoCaptureError.noSupportedPlan
                }
            }
        }

        let orderedCapturedPhotos = capturedPhotos.sorted {
            (MultiCameraRole.allCases.firstIndex(of: $0.role) ?? .max)
                < (MultiCameraRole.allCases.firstIndex(of: $1.role) ?? .max)
        }
        guard let presentationStart = orderedCapturedPhotos.map(\.presentationTimestamp.nanoseconds).min()
            .map(CaptureClock.init(nanoseconds:)) else {
            // AUDIT1113 (D4): every lens failed; report the first lens error with its domain/code.
            throw roleFailures.first?.error ?? MultiPhotoCaptureError.captureFailed("There is no capture result.")
        }
        var assets: [MultiPhotoAsset] = []
        var dataByAssetID: [String: Data] = [:]
        var appliedDimensions: [MultiCameraRole: MultiPhotoDimensions] = [:]
        for item in orderedCapturedPhotos {
            let assetID = "\(takeID)-\(item.role.rawValue)"
            var leveling: MultiPhotoHorizonLeveling?
            defer {
                // MERGEHZ1113: what Horizon did to this picture travels with its asset.
                if let leveling, let index = assets.lastIndex(where: { $0.id == assetID }) {
                    assets[index] = assets[index].withHorizonLeveling(leveling)
                }
            }
            assets.append(MultiPhotoAsset(
                id: assetID,
                role: item.role,
                deviceID: item.deviceID,
                url: memoryURL(takeID: takeID, role: item.role),
                captureTimestamp: item.presentationTimestamp,
                hostTimestamp: item.hostTimestamp,
                presentationTimestampDeltaNanoseconds: presentationStart.offset(to: item.presentationTimestamp),
                hostTimestampDeltaNanoseconds: commonStart.offset(to: item.hostTimestamp),
                orientationResolution: item.orientationResolution
            ))
            let requested = requestedPhotoDimensionsByRole[item.role] ?? requestedPhotoDimensions
            do {
                let output = try Self.resizedPhotoData(item.data, requested: requested)
                let levelled = Self.horizonLevelledPhoto(
                    output.data, rollRadians: horizonRollRadians, fixedCropRadians: horizonFixedCropRadians, isHEIF: horizonOutputIsHEIF
                )
                dataByAssetID[assetID] = levelled.data
                leveling = levelled.leveling
                appliedDimensions[item.role] = output.dimensions
            } catch {
                // Preserve the captured image if encoding the smaller copy fails.
                let levelled = Self.horizonLevelledPhoto(
                    item.data, rollRadians: horizonRollRadians, fixedCropRadians: horizonFixedCropRadians, isHEIF: horizonOutputIsHEIF
                )
                dataByAssetID[assetID] = levelled.data
                leveling = levelled.leveling
                appliedDimensions[item.role] = item.appliedPhotoDimensions
                emit("photo_resize_failed", ["role": item.role.rawValue, "error": error.localizedDescription])
            }
        }
        let adjustmentReasons: [MultiCameraRole: String] = Dictionary(uniqueKeysWithValues: capturedPhotos.compactMap { photo in
            let requested = self.requestedPhotoDimensionsByRole[photo.role] ?? requestedPhotoDimensions
            guard let requested else { return nil }
            let applied = appliedDimensions[photo.role] ?? photo.appliedPhotoDimensions
            guard applied != requested else { return nil }
            return (photo.role, "requested_dimensions_not_supported_by_sensor")
        })
        let resolution = MultiPhotoResolutionConfiguration(
            requested: requestedPhotoDimensions,
            appliedByRole: appliedDimensions,
            adjustmentReasons: adjustmentReasons
        )
        let finalPlan = planWithCompletedPhases(
            completedPhases,
            fallbackPlan: plan,
            originalPlan: originalPlan
        )
        let measuredPlan = measuredPlan(finalPlan, assets: assets, resolution: resolution,
            nativeCaptureTimestamps: capturedPhotos.map {
                $0.hasNativeCaptureTimestamp ? $0.presentationTimestamp.nanoseconds : nil
            })
        // AUDIT1113 (A4): the take carries which lens is missing and why; it travels with the deferred job.
        let captureFailures = roleFailures.map { failure in
            MultiPhotoManifestError(
                assetID: "\(takeID)-\(failure.role.rawValue)", role: failure.role, stage: "capture",
                message: failure.error.localizedDescription
                    + (failure.error.underlyingCode.map { " (\(failure.error.underlyingDomain ?? "") \($0))" } ?? "")
            )
        }
        let take = MultiPhotoTake(
            takeID: takeID,
            plan: measuredPlan,
            commonStart: commonStart,
            assets: assets,
            captureFailures: captureFailures
        )
        let staged = MultiPhotoStagedResult(
            take: take,
            phaseTimings: phaseTimings,
            dataByAssetID: dataByAssetID
        )
        emit("capture_originals_complete", [
            "operation_id": operation.id.uuidString,
            "take_id": takeID,
            "asset_count": String(assets.count),
            "missing_roles": roleFailures.map(\.role.rawValue).joined(separator: ","),
            "reset_retry_used": String(mediaServicesResetRetries > 0),
            "reset_retry_count": String(mediaServicesResetRetries),
            "bytes": String(dataByAssetID.values.reduce(0) { $0 + $1.count })
        ])
        return staged
    }

    /// Runs bounded, sequential derivative processing away from the caller's
    /// executor. Originals are always retained even when one derivative fails.
    public func processStagedOriginals(
        _ staged: MultiPhotoStagedResult,
        lutConfiguration: MultiPhotoLUTConfiguration = .init(),
        lutLibrary: LUTLibrary = .init(),
        outputFormat: MultiPhotoOutputFormat = .heif,
        compositionRequest: MultiPhotoCompositionRequest? = nil,
        progress: (@Sendable (MultiPhotoProcessingProgress) -> Void)? = nil
    ) async -> MultiPhotoMemoryResult {
        let maximumBytes = maxInMemoryBytes
        // WIDEBIG1112: the detached work has no instance; it reports through this.
        let emitEvent: @Sendable (String, [String: String]) -> Void = { [weak self] event, fields in
            self?.emit(event, fields)
        }
        return await Task.detached(priority: .userInitiated) {
            let derivativeResult = Self.processDerivatives(
                assets: staged.take.assets,
                dataByAssetID: staged.dataByAssetID,
                lutConfiguration: lutConfiguration,
                lutLibrary: lutLibrary,
                outputFormat: outputFormat,
                takeID: staged.take.takeID,
                retainedBytes: staged.dataByAssetID.values.reduce(0) { $0 + $1.count },
                maximumBytes: maximumBytes,
                progress: progress
            )
            let compositionInputDataByAssetID = Self.compositionInputDataByAssetID(
                originals: staged.dataByAssetID,
                derivedAssets: derivativeResult.derivedAssets,
                derivatives: derivativeResult.dataByDerivedAssetID
            )
            // AUDIT1113 (A4): a lens that delivered no photo is reported in the manifest by role.
            var errors = staged.take.captureFailures + derivativeResult.errors
            var compositionAssets: [MultiPhotoCompositionAsset] = []
            var dataByCompositionAssetID: [String: Data] = [:]
            var fusionProvenance: RearUltraWideFusionProvenance?
            var compositionProvenance: MultiPhotoFusionProvenance?
            if let compositionRequest, compositionRequest.targetFOV == .wideExtended {
                // WIDEBIG1112: wide + ultra-wide merge; no three-role or 50 ms rule.
                let outcome = Self.processWideExtendedComposition(
                    staged: staged,
                    request: compositionRequest,
                    requiresLUTInputs: lutConfiguration.identifier?.isEmpty == false,
                    derivativeResult: derivativeResult,
                    inputDataByAssetID: compositionInputDataByAssetID,
                    outputFormat: outputFormat,
                    maximumBytes: maximumBytes
                )
                emitEvent(outcome.event, outcome.fields)
                // DEVCAL1113: the phone's own prediction next to the measurement.
                if let check = outcome.deviceCheckFields {
                    emitEvent("wide_extended_device_check", check)
                }
                if let asset = outcome.asset, let data = outcome.data {
                    compositionAssets.append(asset)
                    dataByCompositionAssetID[asset.id] = data
                }
                if let error = outcome.error { errors.append(error) }
                compositionProvenance = outcome.provenance
            } else if let compositionRequest {
                let requiredRoleOrder = MultiPhotoProductionResultPolicy.allowedRoles
                let requiredRoles = Set(requiredRoleOrder)
                let capturedRoles = staged.take.assets.map(\.role)
                if !MultiPhotoProductionResultPolicy.accepts(
                    requestedRoles: requiredRoleOrder,
                    capturedRoles: capturedRoles
                ) || !staged.take.plan.isExactSimultaneous {
                    let missing = staged.take.missingRoles
                    errors.append(MultiPhotoManifestError(
                        assetID: staged.take.takeID,
                        role: missing.first ?? .backWide,
                        stage: "composition",
                        message: missing.isEmpty
                            ? "The rear three-camera result was not an exact simultaneous capture, so it was not composited."
                            // AUDIT1113: name the lens instead of blaming the timing.
                            : "Composite skipped: the \(missing.map(\.rawValue).joined(separator: ", ")) photo was not captured. The other photos were saved."
                    ))
                } else if lutConfiguration.identifier?.isEmpty == false,
                          !Self.hasCompleteCompositionLUTInputs(
                              assets: staged.take.assets,
                              derivedAssets: derivativeResult.derivedAssets,
                              derivatives: derivativeResult.dataByDerivedAssetID,
                              requiredRoles: requiredRoles
                          ) {
                    errors.append(MultiPhotoManifestError(
                        assetID: staged.take.takeID,
                        role: .backWide,
                        stage: "composition",
                        message: "The LUT-processed version was missing, so compositing was skipped instead of mixing with the original."
                    ))
                } else {
                    let capturedCompositionAssets = staged.take.assets.filter {
                        requiredRoles.contains($0.role)
                    }
                    guard capturedCompositionAssets.count == requiredRoles.count,
                          Set(capturedCompositionAssets.map(\.role)).count == requiredRoles.count,
                          Set(capturedCompositionAssets.map(\.id)).count == requiredRoles.count,
                          capturedCompositionAssets.allSatisfy({ staged.dataByAssetID[$0.id] != nil }) else {
                        errors.append(MultiPhotoManifestError(
                            assetID: staged.take.takeID,
                            role: .backWide,
                            stage: "composition",
                            message: "The composite input camera roles or original data are duplicated or missing."
                        ))
                        return MultiPhotoMemoryResult(
                            take: staged.take,
                            manifest: MultiPhotoCaptureManifest(
                                takeID: staged.take.takeID,
                                plan: staged.take.plan,
                                commonStart: staged.take.commonStart,
                                phaseTimings: staged.phaseTimings,
                                assets: staged.take.assets,
                                lutConfiguration: lutConfiguration,
                                derivedAssets: derivativeResult.derivedAssets,
                                errors: errors
                            ),
                            dataByAssetID: staged.dataByAssetID,
                            dataByDerivedAssetID: derivativeResult.dataByDerivedAssetID
                        )
                    }
                    // baseline-v1 retains the established processor contract;
                    // measured fusion/expansion requires a real calibration profile.
                    if compositionRequest.targetFOV == .telephoto,
                       compositionRequest.calibration.version != "baseline-v1" {
                        do {
                            let expansion = try TelephotoPanoramaExpansionCore().process(
                                take: staged.take,
                                dataByAssetID: compositionInputDataByAssetID,
                                calibration: compositionRequest.calibration,
                                outputFormat: outputFormat
                            )
                            compositionProvenance = expansion.provenance.manifestRecord
                            guard expansion.isDerived, let asset = expansion.asset else {
                                errors.append(MultiPhotoManifestError(
                                    assetID: staged.take.takeID,
                                    role: .backTelephoto,
                                    stage: "composition",
                                    message: "Telephoto reference-only fallback: \(expansion.fallbackReason ?? "expansion_unavailable")"
                                ))
                                return MultiPhotoMemoryResult(
                                    take: staged.take,
                                    manifest: MultiPhotoCaptureManifest(
                                        takeID: staged.take.takeID,
                                        plan: staged.take.plan,
                                        commonStart: staged.take.commonStart,
                                        phaseTimings: staged.phaseTimings,
                                        assets: staged.take.assets,
                                        lutConfiguration: lutConfiguration,
                                        derivedAssets: derivativeResult.derivedAssets,
                                        errors: errors,
                                        fusionProvenance: compositionProvenance
                                    ),
                                    dataByAssetID: staged.dataByAssetID,
                                    dataByDerivedAssetID: derivativeResult.dataByDerivedAssetID
                                )
                            }
                            let retainedBytes = staged.dataByAssetID.values.reduce(0) { $0 + $1.count }
                                + derivativeResult.dataByDerivedAssetID.values.reduce(0) { $0 + $1.count }
                            guard retainedBytes <= maximumBytes,
                                  expansion.data.count <= maximumBytes - retainedBytes else {
                                throw MultiPhotoCompositionError.memoryLimitExceeded
                            }
                            compositionAssets.append(asset)
                            dataByCompositionAssetID[asset.id] = expansion.data
                        } catch {
                            errors.append(MultiPhotoManifestError(
                                assetID: staged.take.takeID,
                                role: .backTelephoto,
                                stage: "composition",
                                message: error.localizedDescription
                            ))
                        }
                    } else if compositionRequest.targetFOV == .ultraWide,
                       compositionRequest.calibration.version != "baseline-v1" {
                        do {
                            let fusion = try RearUltraWideDetailFusionCore().process(
                                take: staged.take,
                                dataByAssetID: compositionInputDataByAssetID,
                                calibration: compositionRequest.calibration,
                                outputFormat: outputFormat
                            )
                            fusionProvenance = fusion.provenance
                            compositionProvenance = fusion.provenance.manifestRecord
                            guard fusion.isDerived, let asset = fusion.asset else {
                                errors.append(MultiPhotoManifestError(
                                    assetID: staged.take.takeID,
                                    role: .backUltraWide,
                                    stage: "composition",
                                    message: "Ultra-wide reference-only fallback: \(fusion.fallbackReason ?? "fusion_unavailable")"
                                ))
                                return MultiPhotoMemoryResult(
                                    take: staged.take,
                                    manifest: MultiPhotoCaptureManifest(
                                        takeID: staged.take.takeID,
                                        plan: staged.take.plan,
                                        commonStart: staged.take.commonStart,
                                        phaseTimings: staged.phaseTimings,
                                        assets: staged.take.assets,
                                        lutConfiguration: lutConfiguration,
                                        derivedAssets: derivativeResult.derivedAssets,
                                        errors: errors,
                                        fusionProvenance: compositionProvenance
                                    ),
                                    dataByAssetID: staged.dataByAssetID,
                                    dataByDerivedAssetID: derivativeResult.dataByDerivedAssetID,
                                    fusionProvenance: fusionProvenance
                                )
                            }
                            let retainedBytes = staged.dataByAssetID.values.reduce(0) { $0 + $1.count }
                                + derivativeResult.dataByDerivedAssetID.values.reduce(0) { $0 + $1.count }
                            guard retainedBytes <= maximumBytes,
                                  fusion.data.count <= maximumBytes - retainedBytes else {
                                throw MultiPhotoCompositionError.memoryLimitExceeded
                            }
                            compositionAssets.append(asset)
                            dataByCompositionAssetID[asset.id] = fusion.data
                        } catch {
                            errors.append(MultiPhotoManifestError(
                                assetID: staged.take.takeID,
                                role: .backWide,
                                stage: "composition",
                                message: error.localizedDescription
                            ))
                        }
                    } else {
                        let dataByRole = Dictionary(
                            uniqueKeysWithValues: capturedCompositionAssets.compactMap { asset -> (MultiCameraRole, Data)? in
                                guard let data = compositionInputDataByAssetID[asset.id] else { return nil }
                                return (asset.role, data)
                            }
                        )
                        let assetIDsByRole = Dictionary(
                            uniqueKeysWithValues: capturedCompositionAssets.map { ($0.role, $0.id) }
                        )
                        do {
                            let composition = try MultiPhotoCompositionProcessor.shared.process(
                                originalDataByRole: dataByRole,
                                assetIDsByRole: assetIDsByRole,
                                request: compositionRequest,
                                outputFormat: outputFormat
                            )
                            let retainedBytes = staged.dataByAssetID.values.reduce(0) { $0 + $1.count }
                                + derivativeResult.dataByDerivedAssetID.values.reduce(0) { $0 + $1.count }
                            guard retainedBytes <= maximumBytes,
                                  composition.data.count <= maximumBytes - retainedBytes else {
                                throw MultiPhotoCompositionError.memoryLimitExceeded
                            }
                            compositionAssets.append(composition.asset)
                            dataByCompositionAssetID[composition.asset.id] = composition.data
                        } catch {
                            errors.append(MultiPhotoManifestError(
                                assetID: staged.take.takeID,
                                role: .backWide,
                                stage: "composition",
                                message: error.localizedDescription
                            ))
                        }
                    }
                }
            }
            let manifest = MultiPhotoCaptureManifest(
                takeID: staged.take.takeID,
                plan: staged.take.plan,
                commonStart: staged.take.commonStart,
                phaseTimings: staged.phaseTimings,
                assets: staged.take.assets,
                lutConfiguration: lutConfiguration,
                derivedAssets: derivativeResult.derivedAssets,
                compositionAssets: compositionAssets.isEmpty ? nil : compositionAssets,
                errors: errors,
                fusionProvenance: compositionProvenance
            )
            return MultiPhotoMemoryResult(
                take: staged.take,
                manifest: manifest,
                dataByAssetID: staged.dataByAssetID,
                dataByDerivedAssetID: derivativeResult.dataByDerivedAssetID,
                dataByCompositionAssetID: dataByCompositionAssetID,
                fusionProvenance: fusionProvenance
            )
        }.value
    }
}

#endif
