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

// REFACTOR1117: moved unchanged out of MultiPhotoCaptureService.swift (rolling preview cycle).
extension MultiPhotoCaptureService {
    func reschedulePreviewCycleForFocusChangeOnQueue() {
        guard previewCyclePhases.count > 1 else { return }
        previewCycleTimer?.setEventHandler {}
        previewCycleTimer?.cancel()
        previewCycleTimer = nil
        previewNextPhaseDeadlineUptime = DispatchTime.now().uptimeNanoseconds + 50_000_000
        scheduleNextPreviewCycleOnQueue(generation: previewCycleGeneration)
    }

    func pausePreviewCycling(clearPhases: Bool) async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.invalidatePreviewCycleOnQueue(clearPhases: clearPhases)
                continuation.resume()
            }
        }
        while await isPreviewCycleTransitionActive() {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    func resumePreviewCyclingAfterManualRefresh() async {
        await withCheckedContinuation { continuation in
            queue.async {
                guard self.previewCyclePhases.count > 1 else {
                    continuation.resume()
                    return
                }
                self.previewNextPhaseDeadlineUptime = nil
                self.scheduleNextPreviewCycleOnQueue(
                    generation: self.previewCycleGeneration
                )
                continuation.resume()
            }
        }
    }

    func resetPreviewInitializationTracking() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.previewInitializedRoles.removeAll(keepingCapacity: true)
                continuation.resume()
            }
        }
    }

    private func invalidatePreviewCycleOnQueue(clearPhases: Bool) {
        previewCycleGeneration &+= 1
        previewCycleTimer?.setEventHandler {}
        previewCycleTimer?.cancel()
        previewCycleTimer = nil
        previewNextPhaseDeadlineUptime = nil
        previewTransitionContinuity.removeAll(keepingCapacity: true)
        if clearPhases {
            previewCyclePhases.removeAll(keepingCapacity: false)
            previewCycleIndex = 0
            previewBasePhase = nil
            frontRefreshPhase = nil
            previewPolicy = .balanced
            previewMasterPlan = nil
            previewFallbackPlan = nil
            previewCadence = MultiPhotoPreviewCadenceController(tier: .milliseconds500)
            previewLatencyEstimator = MultiPhotoPreviewLatencyEstimator()
        }
    }

    func startPreviewCycling(plan: MultiPhotoPreviewPlan) async {
        let phases = previewPhases(from: plan)
        let fallbackPlan: MultiPhotoPreviewPlan? = if plan.isRollingOverlap {
            MultiPhotoPreviewPlanner(capability: discoverAdaptiveCapability())
                .plan(for: plan.requestedRoles, policy: .rearPinned)
        } else if plan.isRearPinned {
            plan
        } else {
            nil
        }
        let fallbackPhases = fallbackPlan.map(previewPhases(from:)) ?? []
        await withCheckedContinuation { continuation in
            queue.async {
                self.invalidatePreviewCycleOnQueue(clearPhases: false)
                self.previewCyclePhases = phases
                self.previewCycleIndex = 0
                self.previewBasePhase = fallbackPhases.first ?? phases.first
                self.frontRefreshPhase = fallbackPhases.dropFirst().first { $0.roles == [.front] }
                    ?? phases.dropFirst().first { $0.roles == [.front] }
                self.previewPolicy = plan.policy
                self.previewMasterPlan = plan
                self.previewFallbackPlan = fallbackPlan
                self.previewCadence = MultiPhotoPreviewCadenceController(tier: .milliseconds500)
                self.previewLatencyEstimator = MultiPhotoPreviewLatencyEstimator()
                self.previewNextPhaseDeadlineUptime = nil
                let generation = self.previewCycleGeneration
                guard phases.count > 1 else {
                    continuation.resume()
                    return
                }
                self.scheduleNextPreviewCycleOnQueue(generation: generation)
                continuation.resume()
            }
        }
    }

    private func scheduleNextPreviewCycleOnQueue(generation: UInt64) {
        guard previewCycleGeneration == generation,
              !previewResourceThrottled,
              previewCyclePhases.count > 1,
              previewCycleTimer == nil else { return }
        let dwellMilliseconds: Int
        switch previewPolicy {
        case .rollingOverlap:
            dwellMilliseconds = previewCadence.tier.dwellMilliseconds
        case .rearPinned:
            dwellMilliseconds = 1_000
        case .balanced:
            dwellMilliseconds = 1_500
        }
        let now = DispatchTime.now().uptimeNanoseconds
        if previewNextPhaseDeadlineUptime == nil || previewNextPhaseDeadlineUptime! <= now {
            previewNextPhaseDeadlineUptime = previewLatencyEstimator.nextPhaseDeadlineUptime(
                previousDeadlineUptime: previewNextPhaseDeadlineUptime,
                nowUptime: now,
                dwellMilliseconds: dwellMilliseconds
            )
        }
        guard let phaseDeadlineUptime = previewNextPhaseDeadlineUptime else { return }
        let requestedStartUptime = previewPolicy == .rollingOverlap
            ? previewLatencyEstimator.transitionStartUptime(
                phaseDeadlineUptime: phaseDeadlineUptime,
                dwellMilliseconds: dwellMilliseconds
            )
            : phaseDeadlineUptime
        let timerStartUptime = max(now + 1_000_000, requestedStartUptime)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(
            deadline: DispatchTime(uptimeNanoseconds: timerStartUptime),
            leeway: .milliseconds(min(120, max(20, dwellMilliseconds / 5)))
        )
        emit("preview_phase_scheduled", [
            "phase_deadline_uptime_ns": String(phaseDeadlineUptime),
            "transition_start_uptime_ns": String(timerStartUptime),
            "estimated_ewma_ms": String(format: "%.2f", previewLatencyEstimator.ewmaMilliseconds),
            "estimated_p95_ms": String(format: "%.2f", previewLatencyEstimator.p95Milliseconds),
            "applied_cadence_ms": String(dwellMilliseconds),
            "generation": String(generation)
        ])
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.previewCycleTimer?.setEventHandler {}
            self.previewCycleTimer?.cancel()
            self.previewCycleTimer = nil
            guard self.previewCycleGeneration == generation else { return }
            if self.captureOperationIsActive {
                self.previewNextPhaseDeadlineUptime = self.previewLatencyEstimator
                    .nextPhaseDeadlineUptime(
                        previousDeadlineUptime: phaseDeadlineUptime,
                        nowUptime: DispatchTime.now().uptimeNanoseconds,
                        dwellMilliseconds: dwellMilliseconds
                    )
                self.scheduleNextPreviewCycleOnQueue(generation: generation)
                return
            }
            if self.previewPolicy == .rearPinned {
                if self.frontRefreshPhase != nil {
                    self.refreshFrontPreviewOnQueue(generation: generation)
                } else {
                    self.beginRollingPreviewTransitionOnQueue(
                        generation: generation,
                        phaseDeadlineUptime: phaseDeadlineUptime,
                        enforceRollingWindowContract: false
                    )
                }
            } else if self.previewPolicy == .rollingOverlap
                && self.previewCadence.tier == .rearPinnedFrontRefresh {
                self.refreshFrontPreviewOnQueue(generation: generation)
            } else if self.previewPolicy == .rollingOverlap {
                self.beginRollingPreviewTransitionOnQueue(
                    generation: generation,
                    phaseDeadlineUptime: phaseDeadlineUptime
                )
            } else {
                self.advancePreviewCycleOnQueue(generation: generation)
            }
        }
        previewCycleTimer = timer
        timer.resume()
    }

    private func beginRollingPreviewTransitionOnQueue(
        generation: UInt64,
        phaseDeadlineUptime: UInt64,
        enforceRollingWindowContract: Bool = true
    ) {
        guard previewCycleGeneration == generation,
              previewCyclePhases.count > 1,
              !captureOperationIsActive,
              !previewCycleTransitionActive else { return }

        let currentPhase = MultiPhotoCapturePhase(
            roles: configuredPreviewInputs.map(\.role),
            deviceIDs: configuredPreviewInputs.map(\.deviceID)
        )
        let matchingIndex = previewCyclePhases.firstIndex {
            $0.roles == currentPhase.roles && $0.deviceIDs == currentPhase.deviceIDs
        }
        let nextIndex: Int? = {
            let start = matchingIndex ?? -1
            for offset in 1...previewCyclePhases.count {
                let candidate = (start + offset + previewCyclePhases.count)
                    % previewCyclePhases.count
                if candidate == matchingIndex { continue }
                if let requestedLockedRole,
                   !previewCyclePhases[candidate].roles.contains(requestedLockedRole) {
                    continue
                }
                return candidate
            }
            return nil
        }()
        guard let nextIndex else {
            previewNextPhaseDeadlineUptime = previewLatencyEstimator.nextPhaseDeadlineUptime(
                previousDeadlineUptime: phaseDeadlineUptime,
                nowUptime: DispatchTime.now().uptimeNanoseconds,
                dwellMilliseconds: previewCadence.tier.dwellMilliseconds
            )
            emit("preview_phase_pinned", [
                "locked_role": requestedLockedRole?.rawValue ?? "none",
                "roles": currentPhase.roles.map(\.rawValue).joined(separator: ","),
                "generation": String(generation)
            ])
            scheduleNextPreviewCycleOnQueue(generation: generation)
            return
        }
        let nextPhase = previewCyclePhases[nextIndex]
        let preservedRoles = nextPhase.roles.filter { role in
            guard let currentIndex = currentPhase.roles.firstIndex(of: role),
                  let nextRoleIndex = nextPhase.roles.firstIndex(of: role) else { return false }
            return currentPhase.deviceIDs[currentIndex] == nextPhase.deviceIDs[nextRoleIndex]
        }
        let exitingRoles = currentPhase.roles.filter { !preservedRoles.contains($0) }
        let enteringRoles = nextPhase.roles.filter { !preservedRoles.contains($0) }
        if matchingIndex != nil,
           enforceRollingWindowContract,
           (preservedRoles.count != 2 || exitingRoles.count != 1 || enteringRoles.count != 1) {
            emit("preview_phase_failed", [
                "error": "rolling_transition_contract_mismatch",
                "preserved_count": String(preservedRoles.count),
                "exiting_count": String(exitingRoles.count),
                "entering_count": String(enteringRoles.count),
                "generation": String(generation)
            ])
            invalidatePreviewCycleOnQueue(clearPhases: false)
            return
        }
        guard !enteringRoles.isEmpty else {
            emit("preview_phase_failed", [
                "error": "rolling_transition_has_no_entering_role",
                "generation": String(generation)
            ])
            invalidatePreviewCycleOnQueue(clearPhases: false)
            return
        }

        previewCycleTransitionActive = true
        let baselines = Dictionary(uniqueKeysWithValues: enteringRoles.map {
            ($0, previewFrameTimestamps[$0])
        })
        let cachedFrameTimestamp = exitingRoles.compactMap { previewFrameTimestamps[$0] }
            .max(by: { $0.nanoseconds < $1.nanoseconds })
        let startedAt = DispatchTime.now().uptimeNanoseconds
        if let plan = previewMasterPlan {
            publishPreviewPlan(plan.runtimePlan(
                activeRoles: preservedRoles,
                refreshingRoles: enteringRoles,
                reason: "rolling_transition"
            ))
        }
        emit("preview_transition_started", [
            "phase": String(nextIndex),
            "preserved_roles": preservedRoles.map(\.rawValue).joined(separator: ","),
            "exiting_roles": exitingRoles.map(\.rawValue).joined(separator: ","),
            "entering_roles": enteringRoles.map(\.rawValue).joined(separator: ","),
            "requested_cadence_ms": "250",
            "applied_cadence_ms": String(previewCadence.tier.dwellMilliseconds),
            "phase_deadline_uptime_ns": String(phaseDeadlineUptime),
            "locked_role": requestedLockedRole?.rawValue ?? "none",
            "actual_live_count": String(preservedRoles.count),
            "generation": String(generation)
        ])
        previewTransitionContinuity = Dictionary(uniqueKeysWithValues: preservedRoles.compactMap {
            role -> (MultiCameraRole, MultiPhotoPTSContinuityTracker)? in
            guard let baseline = previewFrameTimestamps[role],
                  let frameDuration = appliedPreviewFrameDurationNanosecondsOnQueue(for: role) else {
                return nil
            }
            return (
                role,
                MultiPhotoPTSContinuityTracker(
                    baselinePresentationTimestampNanoseconds: baseline.nanoseconds,
                    appliedFrameDurationNanoseconds: frameDuration
                )
            )
        })
        let safeFallbackPhase: MultiPhotoCapturePhase? = if let requestedLockedRole {
            previewCyclePhases.first { $0.roles.contains(requestedLockedRole) }
        } else {
            previewBasePhase
        }
        Task { [weak self] in
            guard let self else { return }
            await self.performRollingPreviewTransition(
                generation: generation,
                previousPhase: currentPhase,
                nextPhase: nextPhase,
                nextIndex: nextIndex,
                enteringRoles: enteringRoles,
                baselines: baselines,
                cachedFrameTimestamp: cachedFrameTimestamp,
                startedAt: startedAt,
                phaseDeadlineUptime: phaseDeadlineUptime,
                safeFallbackPhase: safeFallbackPhase
            )
        }
    }

    private func performRollingPreviewTransition(
        generation: UInt64,
        previousPhase: MultiPhotoCapturePhase,
        nextPhase: MultiPhotoCapturePhase,
        nextIndex: Int,
        enteringRoles: [MultiCameraRole],
        baselines: [MultiCameraRole: CaptureClock?],
        cachedFrameTimestamp: CaptureClock?,
        startedAt: UInt64,
        phaseDeadlineUptime: UInt64,
        safeFallbackPhase: MultiPhotoCapturePhase?
    ) async {
        do {
            let result = try await transitionPreview(
                to: nextPhase,
                maximumPhotoPixelCount: previewMaximumPhotoPixelCount,
                expectedPreviewGeneration: generation
            )
            try await startSession()
            let sessionStartedAt = DispatchTime.now().uptimeNanoseconds
            let framesByRole = try await waitForAdvancingPreviewFrames(
                for: enteringRoles,
                after: baselines
            )
            guard await isPreviewCycleGenerationValid(generation),
                  !captureOperationIsActive else {
                await setPreviewCycleTransitionActive(false)
                return
            }
            let finishedAt = DispatchTime.now().uptimeNanoseconds
            await withCheckedContinuation { continuation in
                queue.async {
                    guard self.previewCycleGeneration == generation,
                          !self.captureOperationIsActive else {
                        self.previewCycleTransitionActive = false
                        continuation.resume()
                        return
                    }
                    self.previewCycleIndex = nextIndex
                    let appliedCadence = self.previewCadence.tier
                    let commitStartToFirstPTS = Double(finishedAt - result.commitStartedUptime)
                        / 1_000_000
                    let commitToFirstPTS = Double(finishedAt - result.commitCompletedUptime)
                        / 1_000_000
                    self.previewLatencyEstimator.record(milliseconds: commitToFirstPTS)
                    let continuity = result.preservedRoles.compactMap { role in
                        self.previewTransitionContinuity[role].map { (role, $0) }
                    }
                    let continuityIsComplete = continuity.count == result.preservedRoles.count
                        && continuity.allSatisfy { $0.1.advancingFrameCount > 0 }
                    let continuityWithinTwoFrames = continuityIsComplete
                        && continuity.allSatisfy { $0.1.isWithinTwoFrameLimit }
                    let continuityGapFrames = continuity.map { role, tracker in
                        String(format: "%@=%.3f", role.rawValue, tracker.maximumGapFrames)
                    }.joined(separator: ",")
                    let continuityGapNanoseconds = continuity.map { role, tracker in
                        "\(role.rawValue)=\(tracker.maximumGapNanoseconds)"
                    }.joined(separator: ",")
                    let continuityFrameDurations = continuity.map { role, tracker in
                        "\(role.rawValue)=\(tracker.appliedFrameDurationNanoseconds)"
                    }.joined(separator: ",")
                    let continuitySampleCounts = continuity.map { role, tracker in
                        "\(role.rawValue)=\(tracker.advancingFrameCount)"
                    }.joined(separator: ",")
                    self.previewTransitionContinuity.removeAll(keepingCapacity: true)
                    let thermalState = ProcessInfo.processInfo.thermalState
                    let stable = result.hardwareCost <= 0.9
                        && result.systemPressureCost <= 0.9
                        && thermalState != .serious
                        && thermalState != .critical
                        && commitToFirstPTS <= Double(appliedCadence.dwellMilliseconds * 2)
                        && continuityWithinTwoFrames
                    let nextCadence = stable
                        ? self.previewCadence.recordStableTransition()
                        : self.previewCadence.recordFailure()
                    if let plan = self.previewMasterPlan {
                        self.publishPreviewPlan(plan.runtimePlan(
                            activeRoles: nextPhase.roles,
                            reason: "rolling_live"
                        ))
                    }
                    let firstFrameTimestamp = framesByRole.values.min {
                        $0.nanoseconds < $1.nanoseconds
                    }
                    let cacheAgeMilliseconds = cachedFrameTimestamp.flatMap { cached in
                        firstFrameTimestamp.map {
                            max(0, $0.nanoseconds - cached.nanoseconds) / 1_000_000
                        }
                    }
                    let queueWaitMilliseconds = Double(
                        result.configurationStartedUptime - startedAt
                    ) / 1_000_000
                    let preCommitMilliseconds = Double(
                        result.commitStartedUptime - result.configurationStartedUptime
                    ) / 1_000_000
                    let commitMilliseconds = Double(
                        result.commitCompletedUptime - result.commitStartedUptime
                    ) / 1_000_000
                    let sessionStartMilliseconds = Double(
                        sessionStartedAt - result.commitCompletedUptime
                    ) / 1_000_000
                    let firstPTSAfterSessionMilliseconds = Double(
                        finishedAt - sessionStartedAt
                    ) / 1_000_000
                    let firstPTSByRole = enteringRoles.compactMap { role in
                        framesByRole[role].map { "\(role.rawValue)=\($0.nanoseconds)" }
                    }.joined(separator: ",")
                    let deadlineOffsetMilliseconds = Double(
                        Int64(finishedAt) - Int64(phaseDeadlineUptime)
                    ) / 1_000_000
                    self.emit("preview_phase_advanced", [
                        "phase": String(nextIndex),
                        "roles": nextPhase.roles.map(\.rawValue).joined(separator: ","),
                        "preserved_roles": result.preservedRoles.map(\.rawValue).joined(separator: ","),
                        "exiting_roles": result.exitingRoles.map(\.rawValue).joined(separator: ","),
                        "entering_roles": result.enteringRoles.map(\.rawValue).joined(separator: ","),
                        "preserved_connection_count": String(result.preservedConnectionCount),
                        "preserved_pts_gap_frames": continuityGapFrames,
                        "preserved_pts_max_gap_ns": continuityGapNanoseconds,
                        "preserved_pts_frame_duration_ns": continuityFrameDurations,
                        "preserved_pts_sample_count": continuitySampleCounts,
                        "preserved_pts_within_two_frames": continuityIsComplete
                            ? String(continuityWithinTwoFrames)
                            : "unknown",
                        "first_pts_ns": String(firstFrameTimestamp?.nanoseconds ?? 0),
                        "first_pts_ns_by_role": firstPTSByRole,
                        "queue_wait_ms": String(format: "%.2f", queueWaitMilliseconds),
                        "pre_commit_ms": String(format: "%.2f", preCommitMilliseconds),
                        "commit_ms": String(format: "%.2f", commitMilliseconds),
                        "session_start_ms": String(format: "%.2f", sessionStartMilliseconds),
                        "first_pts_after_session_ms": String(
                            format: "%.2f",
                            firstPTSAfterSessionMilliseconds
                        ),
                        "commit_start_to_first_pts_ms": String(
                            format: "%.2f",
                            commitStartToFirstPTS
                        ),
                        "commit_to_first_pts_ms": String(format: "%.2f", commitToFirstPTS),
                        "post_commit_to_first_pts_ms": String(format: "%.2f", commitToFirstPTS),
                        "commit_to_first_pts_ewma_ms": String(
                            format: "%.2f",
                            self.previewLatencyEstimator.ewmaMilliseconds
                        ),
                        "commit_to_first_pts_p50_ms": String(
                            format: "%.2f",
                            self.previewLatencyEstimator.p50Milliseconds
                        ),
                        "commit_to_first_pts_p95_ms": String(
                            format: "%.2f",
                            self.previewLatencyEstimator.p95Milliseconds
                        ),
                        "commit_to_first_pts_max_ms": String(
                            format: "%.2f",
                            self.previewLatencyEstimator.maximumMilliseconds
                        ),
                        "phase_deadline_uptime_ns": String(phaseDeadlineUptime),
                        "phase_deadline_offset_ms": String(format: "%.2f", deadlineOffsetMilliseconds),
                        "cache_age_ms": cacheAgeMilliseconds.map(String.init) ?? "unknown",
                        "requested_cadence_ms": "250",
                        "applied_cadence_ms": String(appliedCadence.dwellMilliseconds),
                        "next_cadence": nextCadence.rawValue,
                        "actual_live_count": String(nextPhase.roles.count),
                        "hardware_cost": String(result.hardwareCost),
                        "system_pressure_cost": String(result.systemPressureCost),
                        "thermal": Self.thermalStateName(thermalState),
                        "stable": String(stable),
                        "generation": String(generation)
                    ])
                    self.previewCycleTransitionActive = false
                    self.previewNextPhaseDeadlineUptime = self.previewLatencyEstimator
                        .nextPhaseDeadlineUptime(
                            previousDeadlineUptime: phaseDeadlineUptime,
                            nowUptime: finishedAt,
                            dwellMilliseconds: nextCadence.dwellMilliseconds
                        )
                    self.scheduleNextPreviewCycleOnQueue(generation: generation)
                    continuation.resume()
                }
            }
        } catch {
            guard await isPreviewCycleGenerationValid(generation),
                  !captureOperationIsActive else {
                await setPreviewCycleTransitionActive(false)
                return
            }
            var rollback = "failed"
            do {
                try await configurePreview(
                    phase: previousPhase,
                    maximumPhotoPixelCount: previewMaximumPhotoPixelCount,
                    capturesPreviewFrames: true,
                    expectedPreviewGeneration: generation
                )
                try await startSession()
                rollback = "restored"
            } catch {
                rollback = "failed"
            }
            if rollback == "failed",
               let safeFallbackPhase,
               safeFallbackPhase.roles != previousPhase.roles
                || safeFallbackPhase.deviceIDs != previousPhase.deviceIDs {
                do {
                    try await configurePreview(
                        phase: safeFallbackPhase,
                        maximumPhotoPixelCount: previewMaximumPhotoPixelCount,
                        capturesPreviewFrames: true,
                        expectedPreviewGeneration: generation
                    )
                    try await startSession()
                    rollback = "safe_fallback"
                } catch {
                    rollback = "failed"
                }
            }
            let rollbackResult = rollback
            let failureDescription = error.localizedDescription
            await withCheckedContinuation { continuation in
                queue.async {
                    self.previewTransitionContinuity.removeAll(keepingCapacity: true)
                    guard self.previewCycleGeneration == generation else {
                        self.previewCycleTransitionActive = false
                        continuation.resume()
                        return
                    }
                    self.previewCycleTransitionActive = false
                    if rollbackResult == "restored" || rollbackResult == "safe_fallback" {
                        let activeRoles: [MultiCameraRole]
                        let plan: MultiPhotoPreviewPlan?
                        let nextCadence: MultiPhotoPreviewCadenceTier
                        if rollbackResult == "safe_fallback", let safeFallbackPhase {
                            activeRoles = safeFallbackPhase.roles
                            if self.requestedLockedRole == nil {
                                self.previewCadence = MultiPhotoPreviewCadenceController(
                                    tier: .rearPinnedFrontRefresh
                                )
                                plan = self.previewFallbackPlan ?? self.previewMasterPlan
                                nextCadence = .rearPinnedFrontRefresh
                            } else {
                                self.previewCadence = MultiPhotoPreviewCadenceController(
                                    tier: .milliseconds1000
                                )
                                plan = self.previewMasterPlan
                                nextCadence = .milliseconds1000
                            }
                            if let fallbackIndex = self.previewCyclePhases.firstIndex(where: {
                                $0.roles == safeFallbackPhase.roles
                                    && $0.deviceIDs == safeFallbackPhase.deviceIDs
                            }) {
                                self.previewCycleIndex = fallbackIndex
                            }
                        } else {
                            activeRoles = previousPhase.roles
                            plan = self.previewMasterPlan
                            nextCadence = self.previewCadence.recordFailure()
                        }
                        if let plan {
                            self.publishPreviewPlan(plan.runtimePlan(
                                activeRoles: activeRoles,
                                reason: "rolling_rollback"
                            ))
                        }
                        self.emit("preview_rolling_transition_failed", [
                            "phase": String(nextIndex),
                            "roles": nextPhase.roles.map(\.rawValue).joined(separator: ","),
                            "error": failureDescription,
                            "rollback": rollbackResult,
                            "next_cadence": nextCadence.rawValue,
                            "generation": String(generation)
                        ])
                        self.scheduleNextPreviewCycleOnQueue(generation: generation)
                    } else {
                        self.emit("preview_phase_failed", [
                            "phase": String(nextIndex),
                            "roles": nextPhase.roles.map(\.rawValue).joined(separator: ","),
                            "error": failureDescription,
                            "rollback": rollbackResult,
                            "generation": String(generation)
                        ])
                        self.invalidatePreviewCycleOnQueue(clearPhases: false)
                    }
                    continuation.resume()
                }
            }
        }
    }

    private func waitForAdvancingPreviewFrames(
        for roles: [MultiCameraRole],
        after baselines: [MultiCameraRole: CaptureClock?]
    ) async throws -> [MultiCameraRole: CaptureClock] {
        try await withThrowingTaskGroup(of: (MultiCameraRole, CaptureClock).self) { group in
            for role in roles {
                group.addTask {
                    let frame = try await self.waitForAdvancingPreviewFrame(
                        for: role,
                        after: baselines[role] ?? nil
                    )
                    return (role, frame)
                }
            }
            var frames: [MultiCameraRole: CaptureClock] = [:]
            for try await (role, frame) in group {
                frames[role] = frame
            }
            return frames
        }
    }

    private func refreshFrontPreviewOnQueue(generation: UInt64) {
        guard previewCycleGeneration == generation,
              !captureOperationIsActive,
              !previewCycleTransitionActive,
              let basePhase = previewBasePhase,
              let frontPhase = frontRefreshPhase else { return }
        previewCycleTransitionActive = true
        Task { [weak self] in
            await self?.performFrontPreviewRefresh(
                generation: generation,
                basePhase: basePhase,
                frontPhase: frontPhase
            )
        }
    }

    private func performFrontPreviewRefresh(
        generation: UInt64,
        basePhase: MultiPhotoCapturePhase,
        frontPhase: MultiPhotoCapturePhase
    ) async {
        let startedAt = DispatchTime.now().uptimeNanoseconds
        let baseline = await latestPreviewFrameTimestamp(for: .front)
        do {
            guard await isPreviewCycleGenerationValid(generation), !captureOperationIsActive else {
                await setPreviewCycleTransitionActive(false)
                return
            }
            await publishFallbackRuntimePlan(
                generation: generation,
                activeRoles: [],
                refreshingRole: .front,
                reason: "front_refresh"
            )
            try await configurePreview(
                phase: frontPhase,
                maximumPhotoPixelCount: previewMaximumPhotoPixelCount,
                capturesPreviewFrames: true,
                expectedPreviewGeneration: generation
            )
            try await startSession()
            let frame = try await waitForAdvancingPreviewFrame(
                for: .front,
                after: baseline
            )
            guard await isPreviewCycleGenerationValid(generation), !captureOperationIsActive else {
                await setPreviewCycleTransitionActive(false)
                return
            }
            try await configurePreview(
                phase: basePhase,
                maximumPhotoPixelCount: previewMaximumPhotoPixelCount,
                capturesPreviewFrames: true,
                expectedPreviewGeneration: generation
            )
            try await startSession()
            let finishedAt = DispatchTime.now().uptimeNanoseconds
            await withCheckedContinuation { continuation in
                queue.async {
                    guard self.previewCycleGeneration == generation else {
                        self.previewCycleTransitionActive = false
                        continuation.resume()
                        return
                    }
                    if let plan = self.previewFallbackPlan ?? self.previewMasterPlan {
                        self.publishPreviewPlan(plan.runtimePlan(
                            activeRoles: basePhase.roles,
                            reason: "front_refresh_restored"
                        ))
                    }
                    let durationMilliseconds = Int((finishedAt - startedAt) / 1_000_000)
                    let thermalState = ProcessInfo.processInfo.thermalState
                    let stable = self.session.hardwareCost <= 0.9
                        && self.session.systemPressureCost <= 0.9
                        && thermalState != .serious
                        && thermalState != .critical
                        && durationMilliseconds <= 3_000
                    let nextCadence = self.previewPolicy == .rollingOverlap
                        ? (stable
                            ? self.previewCadence.recordStableTransition()
                            : self.previewCadence.recordFailure())
                        : self.previewCadence.tier
                    if let matchingIndex = self.previewCyclePhases.firstIndex(where: {
                        $0.roles == basePhase.roles && $0.deviceIDs == basePhase.deviceIDs
                    }) {
                        self.previewCycleIndex = matchingIndex
                    }
                    self.emit("preview_front_refresh_restored", [
                        "refresh_frame_pts": String(frame.nanoseconds),
                        "refresh_duration_ms": String(durationMilliseconds),
                        "next_cadence": nextCadence.rawValue,
                        "hardware_cost": String(self.session.hardwareCost),
                        "system_pressure_cost": String(self.session.systemPressureCost),
                        "thermal": Self.thermalStateName(thermalState),
                        "generation": String(generation)
                    ])
                    self.previewCycleTransitionActive = false
                    self.scheduleNextPreviewCycleOnQueue(generation: generation)
                    continuation.resume()
                }
            }
        } catch is CancellationError {
            await setPreviewCycleTransitionActive(false)
        } catch {
            guard await isPreviewCycleGenerationValid(generation),
                  !captureOperationIsActive else {
                await setPreviewCycleTransitionActive(false)
                return
            }
            var rollback = "failed"
            do {
                try await configurePreview(
                    phase: basePhase,
                    maximumPhotoPixelCount: previewMaximumPhotoPixelCount,
                    capturesPreviewFrames: true,
                    expectedPreviewGeneration: generation
                )
                try await startSession()
                rollback = "restored"
            } catch {
                rollback = "failed"
            }
            let rollbackResult = rollback
            let failureDescription = error.localizedDescription
            await withCheckedContinuation { continuation in
                queue.async {
                    guard self.previewCycleGeneration == generation else {
                        self.previewCycleTransitionActive = false
                        continuation.resume()
                        return
                    }
                    self.previewCycleTransitionActive = false
                    if rollbackResult == "restored" {
                        if self.previewPolicy == .rollingOverlap {
                            _ = self.previewCadence.recordFailure()
                        }
                        if let plan = self.previewFallbackPlan ?? self.previewMasterPlan {
                            self.publishPreviewPlan(plan.runtimePlan(
                                activeRoles: basePhase.roles,
                                reason: "front_refresh_rollback"
                            ))
                        }
                        self.emit("preview_front_refresh_retry", [
                            "error": failureDescription,
                            "rollback": rollbackResult,
                            "next_cadence": self.previewCadence.tier.rawValue,
                            "generation": String(generation)
                        ])
                        self.scheduleNextPreviewCycleOnQueue(generation: generation)
                    } else {
                        self.emit("preview_front_refresh_failed", [
                            "error": failureDescription,
                            "rollback": rollbackResult,
                            "generation": String(generation)
                        ])
                        self.invalidatePreviewCycleOnQueue(clearPhases: false)
                    }
                    continuation.resume()
                }
            }
        }
    }

    private func publishFallbackRuntimePlan(
        generation: UInt64,
        activeRoles: [MultiCameraRole],
        refreshingRole: MultiCameraRole?,
        reason: String
    ) async {
        await withCheckedContinuation { continuation in
            queue.async {
                guard self.previewCycleGeneration == generation else {
                    continuation.resume()
                    return
                }
                if let plan = self.previewFallbackPlan ?? self.previewMasterPlan {
                    self.publishPreviewPlan(plan.runtimePlan(
                        activeRoles: activeRoles,
                        refreshingRole: refreshingRole,
                        reason: reason
                    ))
                }
                continuation.resume()
            }
        }
    }

    private func isPreviewCycleGenerationValid(_ generation: UInt64) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.previewCycleGeneration == generation)
            }
        }
    }

    private func setPreviewCycleTransitionActive(_ active: Bool) async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.previewCycleTransitionActive = active
                continuation.resume()
            }
        }
    }

    private func isPreviewCycleTransitionActive() async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.previewCycleTransitionActive)
            }
        }
    }

    private func advancePreviewCycleOnQueue(generation: UInt64) {
        guard previewCycleGeneration == generation,
              previewCyclePhases.count > 1,
              !captureOperationIsActive else { return }
        let nextIndex = (previewCycleIndex + 1) % previewCyclePhases.count
        let phase = previewCyclePhases[nextIndex]
        do {
            try configurePreviewOnQueue(
                phase: phase,
                maximumPhotoPixelCount: previewMaximumPhotoPixelCount
            )
            if !session.isRunning { session.startRunning() }
            previewCycleIndex = nextIndex
            emit("preview_phase_advanced", [
                "phase": String(nextIndex),
                "roles": phase.roles.map(\.rawValue).joined(separator: ",")
            ])
            scheduleNextPreviewCycleOnQueue(generation: generation)
        } catch {
            let previousPhase = previewCyclePhases[previewCycleIndex]
            var rollback = "not_attempted"
            do {
                try configurePreviewOnQueue(
                    phase: previousPhase,
                    maximumPhotoPixelCount: previewMaximumPhotoPixelCount
                )
                if !session.isRunning { session.startRunning() }
                rollback = "restored"
            } catch {
                rollback = "failed"
            }
            invalidatePreviewCycleOnQueue(clearPhases: false)
            emit("preview_phase_failed", [
                "phase": String(nextIndex),
                "roles": phase.roles.map(\.rawValue).joined(separator: ","),
                "error": error.localizedDescription,
                "rollback": rollback
            ])
        }
    }
}

#endif
