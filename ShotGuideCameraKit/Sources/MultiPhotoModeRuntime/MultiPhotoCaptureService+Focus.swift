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

// REFACTOR1117: moved unchanged out of MultiPhotoCaptureService.swift (focus and exposure on the session queue).
extension MultiPhotoCaptureService {
    func configureContinuousPreviewFocus(on device: AVCaptureDevice) throws {
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if device.isSmoothAutoFocusSupported { device.isSmoothAutoFocusEnabled = false }
        CameraMacroFocusControl.applyToLockedDevice(device)
        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        } else if device.isFocusModeSupported(.autoFocus) {
            device.focusMode = .autoFocus
        }
        device.isSubjectAreaChangeMonitoringEnabled = true
        if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        } else if device.isExposureModeSupported(.autoExpose) {
            device.exposureMode = .autoExpose
        }
    }

    func updateFocusRequestOnQueue(
        role: MultiCameraRole,
        displayPoint: CGPoint,
        locksWhenConverged: Bool
    ) throws {
        let normalizedDisplayPoint = CGPoint(
            x: min(max(displayPoint.x, 0), 1),
            y: min(max(displayPoint.y, 0), 1)
        )
        let devicePoint = deviceFocusPoint(
            fromDisplayPoint: normalizedDisplayPoint,
            role: role
        )
        let now = DispatchTime.now().uptimeNanoseconds
        let request = PendingFocusRequest(
            displayPoint: normalizedDisplayPoint,
            devicePoint: devicePoint,
            requestUptime: now,
            locksWhenConverged: locksWhenConverged
        )
        pendingFocusRequests[role] = request

        guard let configured = configuredPreviewInputs.first(where: { $0.role == role }) else {
            publishFocusState(
                role: role,
                phase: .queued,
                displayPoint: normalizedDisplayPoint,
                devicePoint: devicePoint,
                hardwareLocked: false
            )
            emit("preview_focus_queued", [
                "role": role.rawValue,
                "display_x": String(describing: normalizedDisplayPoint.x),
                "display_y": String(describing: normalizedDisplayPoint.y),
                "generation": String(previewCycleGeneration)
            ])
            return
        }

        let device = configured.device
        guard device.isFocusPointOfInterestSupported || device.isExposurePointOfInterestSupported else {
            throw MultiPhotoCaptureError.captureFailed(
                "The \(role.rawValue) camera does not support focus and exposure point selection."
            )
        }
        try device.lockForConfiguration()
        if device.isSmoothAutoFocusSupported { device.isSmoothAutoFocusEnabled = false }
        CameraMacroFocusControl.applyToLockedDevice(device)
        if device.isFocusPointOfInterestSupported {
            device.focusPointOfInterest = devicePoint
            // A tap requests a fresh scan, including when continuous AF is idle.
            if device.isFocusModeSupported(.autoFocus) {
                device.focusMode = .autoFocus
            } else if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
        }
        if device.isExposurePointOfInterestSupported {
            device.exposurePointOfInterest = devicePoint
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            } else if device.isExposureModeSupported(.autoExpose) {
                device.exposureMode = .autoExpose
            }
        }
        device.isSubjectAreaChangeMonitoringEnabled = true
        device.unlockForConfiguration()

        let requestGeneration = (focusRequestGenerations[role] ?? 0) &+ 1
        focusRequestGenerations[role] = requestGeneration
        publishFocusState(
            role: role,
            phase: .adjusting,
            displayPoint: normalizedDisplayPoint,
            devicePoint: devicePoint,
            hardwareLocked: false
        )
        let focusStartedFields: [String: String] = [
            "role": role.rawValue,
            "display_x": String(describing: normalizedDisplayPoint.x),
            "display_y": String(describing: normalizedDisplayPoint.y),
            "device_x": String(describing: devicePoint.x),
            "device_y": String(describing: devicePoint.y),
            "locks_when_converged": String(locksWhenConverged),
            "continuous_auto_focus": String(device.focusMode == .continuousAutoFocus),
            "one_shot_auto_focus": String(device.focusMode == .autoFocus),
            "lens_position": String(device.lensPosition),
            "minimum_focus_distance_mm": String(device.minimumFocusDistance),
            "generation": String(previewCycleGeneration)
        ]
        emit("preview_focus_started", focusStartedFields)
        monitorFocusConvergenceOnQueue(
            role: role,
            requestGeneration: requestGeneration,
            request: request,
            sawAdjustingFocus: false
        )
    }

    private func monitorFocusConvergenceOnQueue(
        role: MultiCameraRole,
        requestGeneration: UInt64,
        request: PendingFocusRequest,
        sawAdjustingFocus: Bool
    ) {
        queue.asyncAfter(deadline: .now() + .milliseconds(50)) { [weak self] in
            guard let self,
                  self.focusRequestGenerations[role] == requestGeneration else { return }
            guard let configured = self.configuredPreviewInputs.first(where: { $0.role == role }) else {
                self.publishFocusState(
                    role: role,
                    phase: .queued,
                    displayPoint: request.displayPoint,
                    devicePoint: request.devicePoint,
                    hardwareLocked: false
                )
                return
            }
            let now = DispatchTime.now().uptimeNanoseconds
            let elapsed = now - request.requestUptime
            let observedAdjustment = sawAdjustingFocus || configured.device.isAdjustingFocus
            let oneShot = configured.device.isFocusModeSupported(.autoFocus)
                && configured.device.isFocusPointOfInterestSupported
            let supportsFocus = configured.device.isFocusModeSupported(.autoFocus)
                || configured.device.isFocusModeSupported(.continuousAutoFocus)
            let scanCompleted = !supportsFocus
                ? !configured.device.isAdjustingExposure
                : (oneShot ? configured.device.focusMode == .locked : observedAdjustment)
            let minimumDistance = configured.device.minimumFocusDistance
            let atNearLimit = role == .backTelephoto
                && minimumDistance >= 0 && configured.device.lensPosition <= 0.05
            if !configured.device.isAdjustingFocus, scanCompleted, elapsed >= 150_000_000 {
                self.emit("preview_focus_scan_completed", [
                    "role": role.rawValue,
                    "one_shot": String(oneShot),
                    "lens_position": String(configured.device.lensPosition),
                    "minimum_focus_distance_mm": String(configured.device.minimumFocusDistance),
                    "observed_adjustment": String(observedAdjustment)
                ])
                do {
                    let shouldLock = request.locksWhenConverged
                        && self.requestedLockedRole == role && !atNearLimit
                    if shouldLock {
                        try self.lockFocusExposureOnQueue(configured.device)
                    } else {
                        self.pendingFocusRequests.removeValue(forKey: role)
                        try self.configureContinuousPreviewFocus(on: configured.device)
                    }
                    if !atNearLimit {
                        self.recordFocusLatencyOnQueue(
                            role: role,
                            milliseconds: Double(elapsed) / 1_000_000
                        )
                    }
                    self.publishFocusState(
                        role: role,
                        phase: atNearLimit ? .tooClose : (shouldLock ? .locked : .converged),
                        displayPoint: request.displayPoint,
                        devicePoint: request.devicePoint,
                        hardwareLocked: shouldLock,
                        minimumFocusDistanceMillimeters: minimumDistance >= 0 ? minimumDistance : nil
                    )
                } catch {
                    self.publishFocusState(
                        role: role,
                        phase: .failed,
                        displayPoint: request.displayPoint,
                        devicePoint: request.devicePoint,
                        hardwareLocked: false
                    )
                }
                return
            }
            if elapsed < 1_500_000_000 {
                self.monitorFocusConvergenceOnQueue(
                    role: role,
                    requestGeneration: requestGeneration,
                    request: request,
                    sawAdjustingFocus: observedAdjustment
                )
                return
            }

            self.pendingFocusRequests.removeValue(forKey: role)
            self.publishFocusState(
                role: role,
                phase: atNearLimit ? .tooClose : .failed,
                displayPoint: request.displayPoint,
                devicePoint: request.devicePoint,
                hardwareLocked: false,
                minimumFocusDistanceMillimeters: minimumDistance >= 0 ? minimumDistance : nil
            )
            self.emit("preview_focus_failed", [
                "role": role.rawValue,
                "reason": atNearLimit ? "minimum_focus_limit" : "convergence_timeout",
                "minimum_focus_distance_mm": minimumDistance >= 0 ? String(minimumDistance) : "unknown",
                "latency_ms": String(Double(elapsed) / 1_000_000),
                "generation": String(self.previewCycleGeneration)
            ])
        }
    }

    func applyPendingFocusRequestsForLiveRolesOnQueue() {
        let liveRoles = Set(configuredPreviewInputs.map(\.role))
        for role in liveRoles {
            guard let request = pendingFocusRequests[role] else { continue }
            try? updateFocusRequestOnQueue(
                role: role,
                displayPoint: request.displayPoint,
                locksWhenConverged: request.locksWhenConverged
            )
        }
    }

    private func lockFocusExposureOnQueue(_ device: AVCaptureDevice) throws {
        guard device.isFocusModeSupported(.locked),
              device.isExposureModeSupported(.locked) else {
            throw MultiPhotoCaptureError.captureFailed("AE/AF LOCK is not supported.")
        }
        try device.lockForConfiguration()
        device.focusMode = .locked
        device.exposureMode = .locked
        device.unlockForConfiguration()
    }

    func unlockFocusExposureOnQueue(role: MultiCameraRole) throws {
        guard let configured = configuredPreviewInputs.first(where: { $0.role == role }) else {
            return
        }
        try configureContinuousPreviewFocus(on: configured.device)
    }

    func deviceFocusPoint(
        fromDisplayPoint point: CGPoint,
        role: MultiCameraRole
    ) -> CGPoint {
        let resolution = orientationResolution(for: role)
        return MultiPhotoFocusPointMapper.devicePoint(
            fromDisplayPoint: point,
            videoRotationDegrees: resolution.previewRotationDegrees,
            isMirrored: resolution.mirror
        )
    }

    func publishFocusState(
        role: MultiCameraRole,
        phase: MultiPhotoFocusPhase,
        displayPoint: CGPoint,
        devicePoint: CGPoint,
        hardwareLocked: Bool,
        minimumFocusDistanceMillimeters: Int? = nil
    ) {
        let state = MultiPhotoFocusState(
            role: role,
            phase: phase,
            displayPoint: displayPoint,
            devicePoint: devicePoint,
            isHardwareLocked: hardwareLocked,
            minimumFocusDistanceMillimeters: minimumFocusDistanceMillimeters,
            orientationResolution: orientationResolution(for: role)
        )
        let handler = eventLock.withLock { storedFocusStateHandler }
        handler?(state)
    }

    private func recordFocusLatencyOnQueue(role: MultiCameraRole, milliseconds: Double) {
        var samples = focusLatencySamplesMilliseconds[role] ?? []
        samples.append(milliseconds)
        if samples.count > 100 { samples.removeFirst(samples.count - 100) }
        focusLatencySamplesMilliseconds[role] = samples
        let sorted = samples.sorted()
        func percentile(_ value: Double) -> Double {
            let index = min(
                max(Int(ceil(Double(sorted.count) * value)) - 1, 0),
                sorted.count - 1
            )
            return sorted[index]
        }
        emit("preview_focus_converged", [
            "role": role.rawValue,
            "latency_ms": String(format: "%.2f", milliseconds),
            "p50_ms": String(format: "%.2f", percentile(0.50)),
            "p95_ms": String(format: "%.2f", percentile(0.95)),
            "max_ms": String(format: "%.2f", sorted.last ?? milliseconds),
            "sample_count": String(sorted.count),
            "generation": String(previewCycleGeneration)
        ])
    }
}

#endif
