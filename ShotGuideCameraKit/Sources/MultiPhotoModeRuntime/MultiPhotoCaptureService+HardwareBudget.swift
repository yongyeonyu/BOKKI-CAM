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

// REFACTOR1117: moved unchanged out of MultiPhotoCaptureService.swift (hardware-budget avoidance and sustainable formats).
extension MultiPhotoCaptureService {
    func avoidingKnownHardwareBudgetRejections(
        in plan: MultiPhotoCapturePlan,
        requestedPhotoDimensions: MultiPhotoDimensions?,
        maximumPhotoPixelCount: Int?,
        operationID: UUID
    ) async -> MultiPhotoCapturePlan {
        await withCheckedContinuation { continuation in
            queue.async {
                var phases: [MultiPhotoCapturePhase] = []
                var hits: [(MultiPhotoCapturePhase, Float, MultiPhotoHardwareBudgetKey)] = []
                var pendingPhases = plan.phases
                while !pendingPhases.isEmpty {
                    let phase = pendingPhases.removeFirst()
                    guard phase.roles.count > 1,
                          let key = try? self.hardwareBudgetKey(
                            for: phase,
                            requestedPhotoDimensions: requestedPhotoDimensions,
                            maximumPhotoPixelCount: maximumPhotoPixelCount
                          ) else {
                        phases.append(phase)
                        continue
                    }
                    guard let rejectedCost = self.hardwareBudgetRejections[key] else {
                        self.emit("capture_hardware_budget_cache_miss", [
                            "operation_id": operationID.uuidString,
                            "roles": phase.roles.map(\.rawValue).joined(separator: ","),
                            "device_ids": phase.deviceIDs.joined(separator: ","),
                            "configuration_key": Self.hardwareBudgetKeyDescription(key),
                            "reason": "no_prior_hardware_budget_overage_for_exact_configuration",
                            "actual_plan": self.capturePlanDescription(plan)
                        ])
                        phases.append(phase)
                        continue
                    }
                    hits.append((phase, rejectedCost, key))
                    let smaller = MultiPhotoHardwareBudgetPolicy.reducedConcurrencyPhases(for: phase)
                        ?? MultiPhotoHardwareBudgetPolicy.sequentialPhases(for: phase)
                        ?? [phase]
                    pendingPhases.insert(contentsOf: smaller, at: 0)
                }
                guard !hits.isEmpty else {
                    continuation.resume(returning: plan)
                    return
                }
                for (phase, cost, key) in hits {
                    self.emit("capture_hardware_budget_cache_hit", [
                        "operation_id": operationID.uuidString,
                        "rejected_roles": phase.roles.map(\.rawValue).joined(separator: ","),
                        "device_ids": phase.deviceIDs.joined(separator: ","),
                        "requested_dimensions": Self.dimensionDescription(requestedPhotoDimensions),
                        "maximum_pixel_count": maximumPhotoPixelCount.map { String($0) } ?? "none",
                        "configuration_key": Self.hardwareBudgetKeyDescription(key),
                        "prior_hardware_cost": String(cost),
                        "reason": "same_capture_configuration_previously_exceeded_hardware_budget",
                        "actual_plan": self.capturePlanDescription(MultiPhotoCapturePlan(
                            kind: .sequential, phases: phases, isExactSimultaneous: false))
                    ])
                }
                let allSingleRolePhases = phases.allSatisfy { $0.roles.count == 1 }
                continuation.resume(returning: MultiPhotoCapturePlan(
                    kind: .sequential,
                    phases: phases,
                    isExactSimultaneous: false,
                    reason: "cached_hardware_budget_smaller_concurrent_groups",
                    strategy: allSingleRolePhases ? .sequential : self.strategy(for: phases)
                ))
            }
        }
    }

    func hardwareBudgetKey(
        for phase: MultiPhotoCapturePhase,
        requestedPhotoDimensions: MultiPhotoDimensions?,
        maximumPhotoPixelCount: Int?
    ) throws -> MultiPhotoHardwareBudgetKey {
        let inputs = try captureInputConfigurations(
            for: phase,
            requestedPhotoDimensions: requestedPhotoDimensions,
            maximumPhotoPixelCount: maximumPhotoPixelCount
        )
        return hardwareBudgetKey(
            for: phase,
            inputs: inputs,
            requestedPhotoDimensions: requestedPhotoDimensions,
            maximumPhotoPixelCount: maximumPhotoPixelCount
        )
    }

    func captureInputConfigurations(
        for phase: MultiPhotoCapturePhase,
        requestedPhotoDimensions: MultiPhotoDimensions?,
        maximumPhotoPixelCount: Int?
    ) throws -> [CaptureInputConfiguration] {
        guard phase.roles.count == phase.deviceIDs.count else {
            throw MultiPhotoCaptureError.noSupportedPlan
        }
        var inputs: [CaptureInputConfiguration] = []
        for (role, deviceID) in zip(phase.roles, phase.deviceIDs) {
            guard let device = device(withID: deviceID) else {
                throw MultiPhotoCaptureError.deviceNotFound(deviceID)
            }
            guard self.role(for: device) == role else {
                throw MultiPhotoCaptureError.roleDeviceMismatch(role: role.rawValue, deviceID: deviceID)
            }
            let requestedOverride = requestedPhotoDimensionsByRole[role]
            let effectiveRequested = requestedOverride ?? requestedPhotoDimensions
            let maximumOverride = maximumPhotoPixelCountsByRole[role]
            let effectiveMaximum = maximumOverride ?? maximumPhotoPixelCount
            let sustainableFormat = try preferredSustainableFormat(
                for: device,
                preferLowestCost: false,
                requested: effectiveRequested,
                fewLenses: phase.roles.count <= 2
            )
            let selectedPhotoDimensions = Self.selectPhotoDimensions(
                sustainableFormat.supportedMaxPhotoDimensions,
                requested: effectiveRequested,
                preferLowestCost: false,
                maximumPixelCount: effectiveMaximum
            )
            inputs.append(CaptureInputConfiguration(
                role: role,
                deviceID: deviceID,
                device: device,
                sustainableFormat: sustainableFormat,
                requestedDimensionsOverride: requestedOverride,
                effectiveRequestedDimensions: effectiveRequested,
                maximumPixelCountOverride: maximumOverride,
                effectiveMaximumPixelCount: effectiveMaximum,
                selectedPhotoDimensions: selectedPhotoDimensions
            ))
        }
        return inputs
    }

    func hardwareBudgetKey(
        for phase: MultiPhotoCapturePhase,
        inputs: [CaptureInputConfiguration],
        requestedPhotoDimensions: MultiPhotoDimensions?,
        maximumPhotoPixelCount: Int?
    ) -> MultiPhotoHardwareBudgetKey {
        let roleConfigurations = inputs.map { input in
            let format = input.sustainableFormat
            let supportedPhotoDimensions = format.supportedMaxPhotoDimensions
                .filter { $0.width > 0 && $0.height > 0 }
                .map { MultiPhotoDimensions(width: Int($0.width), height: Int($0.height)) }
                .sorted {
                    if $0.width != $1.width { return $0.width < $1.width }
                    return $0.height < $1.height
                }
            let selectedPhotoDimensions = input.selectedPhotoDimensions.map {
                MultiPhotoDimensions(width: Int($0.width), height: Int($0.height))
            }
            let videoDimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return MultiPhotoHardwareBudgetRoleConfiguration(
                role: input.role,
                deviceID: input.deviceID,
                requestedDimensionsOverride: input.requestedDimensionsOverride,
                effectiveRequestedDimensions: input.effectiveRequestedDimensions,
                maximumPixelCountOverride: input.maximumPixelCountOverride,
                effectiveMaximumPixelCount: input.effectiveMaximumPixelCount,
                selectedVideoWidth: Int(videoDimensions.width),
                selectedVideoHeight: Int(videoDimensions.height),
                selectedVideoMediaSubtype: CMFormatDescriptionGetMediaSubType(format.formatDescription),
                selectedVideoFormatIndex: input.device.formats.firstIndex(where: { $0 === format }) ?? -1,
                supportedFrameRateRanges: format.videoSupportedFrameRateRanges.map {
                    MultiPhotoFrameRateRange(
                        minimumFPS: $0.minFrameRate,
                        maximumFPS: $0.maxFrameRate
                    )
                }.sorted {
                    if $0.minimumFPS != $1.minimumFPS { return $0.minimumFPS < $1.minimumFPS }
                    return $0.maximumFPS < $1.maximumFPS
                },
                configuredFrameRate: 15,
                captureRotationDegrees: Double(captureRotationAngle(for: input.role)),
                supportedPhotoDimensions: supportedPhotoDimensions,
                selectedPhotoDimensions: selectedPhotoDimensions
            )
        }
        return MultiPhotoHardwareBudgetKey(
            roles: phase.roles,
            deviceIDs: phase.deviceIDs,
            requestedPhotoDimensions: requestedPhotoDimensions,
            maximumPhotoPixelCount: maximumPhotoPixelCount,
            roleConfigurations: roleConfigurations
        )
    }

    static func dimensionDescription(_ dimensions: MultiPhotoDimensions?) -> String {
        guard let dimensions else { return "none" }
        return "\(dimensions.width)x\(dimensions.height)"
    }

    static func hardwareBudgetKeyDescription(_ key: MultiPhotoHardwareBudgetKey) -> String {
        let roles = key.roleConfigurations.map { configuration in
            "\(configuration.role.rawValue)=\(configuration.deviceID){" +
            "roleRequest=\(dimensionDescription(configuration.requestedDimensionsOverride))," +
            "request=\(dimensionDescription(configuration.effectiveRequestedDimensions))," +
                "roleMaxPixels=\(configuration.maximumPixelCountOverride.map { String($0) } ?? "none")," +
                "maxPixels=\(configuration.effectiveMaximumPixelCount.map { String($0) } ?? "none")," +
            "video=\(configuration.selectedVideoWidth)x\(configuration.selectedVideoHeight)#\(configuration.selectedVideoFormatIndex)," +
            "subtype=\(configuration.selectedVideoMediaSubtype)," +
            "frameRates=\(configuration.supportedFrameRateRanges.map { "\($0.minimumFPS)-\($0.maximumFPS)" }.joined(separator: "+"))@\(configuration.configuredFrameRate)," +
            "supportedPhoto=\(configuration.supportedPhotoDimensions.map { dimensionDescription($0) }.joined(separator: "+"))," +
            "photo=\(dimensionDescription(configuration.selectedPhotoDimensions))," +
            "rotation=\(configuration.captureRotationDegrees)}"
        }.joined(separator: "|")
        return "globalRequest=\(dimensionDescription(key.requestedPhotoDimensions));" +
            "globalMaxPixels=\(key.maximumPhotoPixelCount.map { String($0) } ?? "none");" + roles
    }

    func capturePlanDescription(_ plan: MultiPhotoCapturePlan) -> String {
        plan.phases.map { phase in
            zip(phase.roles, phase.deviceIDs).map { role, deviceID in
                "\(role.rawValue)=\(deviceID)"
            }.joined(separator: "+")
        }.joined(separator: "|")
    }

    func rememberHardwareBudgetRejection(
        _ key: MultiPhotoHardwareBudgetKey,
        cost: Float
    ) {
        hardwareBudgetRejections.remember(key, cost: cost)
    }

    func setPreviewFormat(
        on device: AVCaptureDevice,
        preferLowestCost: Bool
    ) throws {
        let candidates = device.formats.filter { format in
            format.isMultiCamSupported
                && format.videoSupportedFrameRateRanges.contains {
                    $0.minFrameRate <= 15 && $0.maxFrameRate >= 15
                }
        }.sorted { lhs, rhs in
            let left = CMVideoFormatDescriptionGetDimensions(lhs.formatDescription)
            let right = CMVideoFormatDescriptionGetDimensions(rhs.formatDescription)
            return Int64(left.width) * Int64(left.height) < Int64(right.width) * Int64(right.height)
        }
        guard !candidates.isEmpty else {
            throw MultiPhotoCaptureError.noSupportedFormat(device.uniqueID)
        }
        let target: AVCaptureDevice.Format
        if preferLowestCost {
            target = candidates[0]
        } else {
            target = candidates.last(where: {
                let dimensions = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
                return Int64(dimensions.width) * Int64(dimensions.height) <= 1_920 * 1_080
            }) ?? candidates[0]
        }
        guard let range = target.videoSupportedFrameRateRanges.first(where: {
            $0.minFrameRate <= 15 && $0.maxFrameRate >= 15
        }) else {
            throw MultiPhotoCaptureError.noSupportedFormat(device.uniqueID)
        }
        let requestedRate = 15.0
        let frameRate = min(max(requestedRate, range.minFrameRate), range.maxFrameRate)
        let timescale = CMTimeScale(max(1, Int32(frameRate.rounded(.down))))
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        // MP4FOC1009: activeFormat resets the focus/exposure points of
        // interest. A shutter-time graph change must keep the tapped subject;
        // avoid resetting the format when the current one already matches.
        if device.activeFormat !== target {
            let focusPoint = device.focusPointOfInterest
            let exposurePoint = device.exposurePointOfInterest
            device.activeFormat = target
            if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = focusPoint }
            if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = exposurePoint }
        }
        UltraWideGeometricCorrection.applyWhileLocked(device)
        let duration = CMTime(value: 1, timescale: timescale)
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
        let applied = CMVideoFormatDescriptionGetDimensions(target.formatDescription)
        emit("preview_format_applied", [
            "role": role(for: device)?.rawValue ?? "unknown",
            "width": String(applied.width), "height": String(applied.height),
            "fps": String(frameRate), "budget_fallback": String(preferLowestCost)
        ])
    }

    func reducePreviewHardwareCost() throws {
        session.beginConfiguration()
        do {
            for configured in configuredPreviewInputs {
                try setPreviewFormat(on: configured.device, preferLowestCost: true)
            }
            for configured in configuredOutputs {
                if let dimensions = preferredPhotoDimensions(
                    for: configured.device,
                    role: configured.role,
                    preferLowestCost: true,
                    requested: previewRequestedPhotoDimensions,
                    maximumPixelCount: previewMaximumPhotoPixelCount
                ) {
                    configured.output.maxPhotoDimensions = dimensions
                }
                preparePhotoSettings(for: configured)
            }
            try runCatchingObjCException { session.commitConfiguration() }
        } catch {
            _ = try? runCatchingObjCException { session.commitConfiguration() }
            throw error
        }
    }

    func sustainableFormats(for device: AVCaptureDevice) -> [AVCaptureDevice.Format] {
        device.formats.filter { format in
            format.isMultiCamSupported
                && format.videoSupportedFrameRateRanges.contains {
                    $0.minFrameRate <= 30 && $0.maxFrameRate >= 30
                }
        }.sorted { lhs, rhs in
            let left = CMVideoFormatDescriptionGetDimensions(lhs.formatDescription)
            let right = CMVideoFormatDescriptionGetDimensions(rhs.formatDescription)
            return Int64(left.width) * Int64(left.height) < Int64(right.width) * Int64(right.height)
        }
    }

    private static func formatLabel(_ format: AVCaptureDevice.Format) -> String {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let photo = format.supportedMaxPhotoDimensions.map { "\($0.width)x\($0.height)" }.joined(separator: "/")
        return "\(dimensions.width)x\(dimensions.height)"
            + (format.isVideoBinned ? "b" : "")
            + String(format: "@%.0f", Double(format.videoFieldOfView))
            + (format.isHighestPhotoQualitySupported ? "H" : "")
            + "[\(photo)]"
    }

    static func formatDiagnostics(
        _ format: AVCaptureDevice.Format,
        role: MultiCameraRole,
        candidates: [AVCaptureDevice.Format]
    ) -> [String: String] {
        [
            "role": role.rawValue,
            "format": formatLabel(format),
            "binned": String(format.isVideoBinned),
            "highest_photo_quality": String(format.isHighestPhotoQualitySupported),
            "choice": UserDefaults.standard.string(forKey: "camera.multiPhoto.captureFormat") ?? "default",
            // width x height, b = binned, @ field of view, H = highest photo quality, [photo sizes]
            "candidates": candidates.map(formatLabel).joined(separator: " ")
        ]
    }

    func applySustainableFormat(
        _ target: AVCaptureDevice.Format,
        on device: AVCaptureDevice
    ) throws {
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = target
        UltraWideGeometricCorrection.applyWhileLocked(device)
        CameraMacroFocusControl.applyToLockedDevice(device)
        let duration = CMTime(value: 1, timescale: 30)
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
    }

    func preferredSustainableFormat(
        for device: AVCaptureDevice,
        preferLowestCost: Bool,
        requested: MultiPhotoDimensions?,
        fewLenses: Bool = false
    ) throws -> AVCaptureDevice.Format {
        let candidates = sustainableFormats(for: device)
        guard !candidates.isEmpty else {
            throw MultiPhotoCaptureError.noSupportedFormat(device.uniqueID)
        }
        let requestMatchingCandidates = requested.map { requested in
            candidates.filter { format in
                format.supportedMaxPhotoDimensions.contains {
                    Int($0.width) >= requested.width
                        && Int($0.height) >= requested.height
                        && Self.photoAspectMatches($0, requested: requested)
                }
            }
        } ?? []
        let eligibleCandidates = requestMatchingCandidates.isEmpty ? candidates : requestMatchingCandidates
        let target: AVCaptureDevice.Format
        // MERGESYNC1113: the lenses shoot from a format of up to 1920x1440 (was 1920x1080). With a 4:3 photo the
        // 1080p limit left only 640x480 (no 4:3 format lies between), and from that format the iPhone 11 Pro
        // takes some photos long after the request: the wide 0.65-0.84 s late, alone or in a group, and in one
        // three-lens take the telephoto 0.98 s late. From 1920x1440 every lens takes a frame already in hand
        // (11/13): wide and ultra-wide shutters 0.19 s apart instead of 0.70-0.87 s (graph cost 0.45), all
        // three within 0.22 s (cost 0.59, was 0.53). A graph over budget still falls back as before.
        // Probe: `-camera.multiPhoto.captureFormat small|largest|unbinned|fourThirds`.
        _ = fewLenses
        let pixelLimit: Int64 = UserDefaults.standard.string(forKey: "camera.multiPhoto.captureFormat") != "small"
            ? 1_920 * 1_440 : 1_920 * 1_080
        let probe = UserDefaults.standard.string(forKey: "camera.multiPhoto.captureFormat")
        func isFourThirds(_ format: AVCaptureDevice.Format) -> Bool {
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return abs(Double(dimensions.width) / Double(max(1, dimensions.height)) - 4.0 / 3.0) < 0.02
        }
        if !preferLowestCost, probe == "largest", let format = eligibleCandidates.last {
            target = format
        } else if !preferLowestCost, probe == "unbinned", let format = eligibleCandidates.last(where: { !$0.isVideoBinned }) {
            target = format
        } else if !preferLowestCost, probe == "fourThirds", let format = eligibleCandidates.last(where: isFourThirds) {
            target = format
        } else if preferLowestCost {
            target = eligibleCandidates[0]
        } else {
            target = eligibleCandidates.last(where: {
                let dimensions = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
                return Int64(dimensions.width) * Int64(dimensions.height) <= pixelLimit
            }) ?? eligibleCandidates[0]
        }
        return target
    }
}

#endif
