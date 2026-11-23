// STRUCT1101 (R7): split from MultiCamCaptureService.swift; bodies unchanged. Night-exposure code stays in the main file.
@preconcurrency import AVFoundation
import CameraCore
import CameraMediaProcessing
import CameraModesKit
import CameraPreviewKit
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

extension MultiCamCaptureService {
    struct CameraPairDiscovery {
        let devices: [AVCaptureDevice]
        let front: AVCaptureDevice?
        let back: AVCaptureDevice?
        let isSupportedPair: Bool
        let supportedBackCameraIDs: [String]
        let deviceSummary: String
        let supportedSetSummary: String
    }

    func discoverCameraPair(
        preferredFrontDeviceID: String? = nil,
        preferredBackDeviceID: String? = nil
    ) -> CameraPairDiscovery {
        let discovery = CameraHardwareDiscovery.discoverySession()
        // UIFMT1020C: multi-camera uses the real single-lens sensors only. The combined multi-lens
        // cameras (Dual / Triple) and any set that contains one are never offered.
        let physicalDevices = discovery.devices.filter { !$0.isVirtualDevice }
        let supportedSets = discovery.supportedMultiCamDeviceSets
            .map(Array.init)
            .filter { set in set.allSatisfy { !$0.isVirtualDevice } }
        let descriptors = supportedSets.map { $0.map(Self.descriptor) }
        // A saved choice that points at a combined multi-lens camera (offered by earlier builds) is ignored,
        // otherwise the pair selection would find no match and multi-camera could not start.
        let physicalIDs = Set(physicalDevices.map(\.uniqueID))
        let selectedIDs = DualCaptureDevicePairSelector.select(
            availableDevices: physicalDevices.map(Self.descriptor),
            supportedSets: descriptors,
            preferredFrontID: preferredFrontDeviceID.flatMap { physicalIDs.contains($0) ? $0 : nil },
            preferredBackID: preferredBackDeviceID.flatMap { physicalIDs.contains($0) ? $0 : nil }
        )
        let devicesByID = Dictionary(uniqueKeysWithValues: physicalDevices.map { ($0.uniqueID, $0) })
        let isSupportedPair: Bool = {
            guard let selectedIDs,
                  let front = devicesByID[selectedIDs.frontID],
                  let back = devicesByID[selectedIDs.backID] else { return false }
            if front.uniqueID == back.uniqueID {
                return front.formats.contains(where: \.isMultiCamSupported)
            }
            return supportedSets.contains { set in
                let ids = Set(set.map(\.uniqueID))
                return ids.contains(front.uniqueID) && ids.contains(back.uniqueID)
            }
        }()
        let supportedBackCameraIDs = Set(
            supportedSets.flatMap { set in
                set.filter { $0.position == .back }.map(\.uniqueID)
            }
            + physicalDevices.filter { device in
                device.position == .back
                    && device.formats.contains(where: \.isMultiCamSupported)
            }.map(\.uniqueID)
        ).sorted()
        let setSummary = supportedSets.enumerated().map { index, set in
            "set\(index)=[\(set.map(Self.deviceSummary).sorted().joined(separator: ","))]"
        }.joined(separator: ";")
        return CameraPairDiscovery(
            devices: physicalDevices,
            front: selectedIDs.flatMap { devicesByID[$0.frontID] },
            back: selectedIDs.flatMap { devicesByID[$0.backID] },
            isSupportedPair: isSupportedPair,
            supportedBackCameraIDs: supportedBackCameraIDs,
            deviceSummary: physicalDevices.map(Self.deviceSummary).joined(separator: ";"),
            supportedSetSummary: setSummary.isEmpty ? "none" : setSummary
        )
    }

    struct MultiCamFormatInventory {
        let sensorFormats: [MultiCameraSensorVideoFormat]
        let streamFormats: [SensorVideoFormat]
        let sensorGeneration: UInt64
        private let formatsByID: [String: AVCaptureDevice.Format]
        private let idsByFormatIdentity: [ObjectIdentifier: String]

        init(device: AVCaptureDevice) {
            var sensorFormats: [MultiCameraSensorVideoFormat] = []
            var streamFormats: [SensorVideoFormat] = []
            var formatsByID: [String: AVCaptureDevice.Format] = [:]
            var idsByFormatIdentity: [ObjectIdentifier: String] = [:]
            var generation: UInt64 = 14_695_981_039_346_656_037
            func mix(_ text: String) {
                for byte in text.utf8 {
                    generation ^= UInt64(byte)
                    generation &*= 1_099_511_628_211
                }
            }
            mix(device.uniqueID)

            for (index, format) in device.formats.enumerated() {
                let id = MultiCamCaptureService.formatID(for: format, index: index)
                formatsByID[id] = format
                idsByFormatIdentity[ObjectIdentifier(format)] = id
                guard format.isMultiCamSupported else { continue }

                let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                let ranges = format.videoSupportedFrameRateRanges.map {
                    SensorFrameRateRange(minimum: $0.minFrameRate, maximum: $0.maxFrameRate)
                }
                sensorFormats.append(MultiCameraSensorVideoFormat(
                    id: id,
                    width: Int(dimensions.width),
                    height: Int(dimensions.height),
                    frameRateRanges: ranges,
                    isBinned: format.isVideoBinned,
                    deviceOrder: index
                ))
                if let minimum = ranges.map(\.minimum).min(),
                   let maximum = ranges.map(\.maximum).max(), maximum > 0 {
                    streamFormats.append(SensorVideoFormat(
                        id: id,
                        width: Int(dimensions.width),
                        height: Int(dimensions.height),
                        minimumFrameRate: minimum,
                        maximumFrameRate: maximum,
                        supportsHDR: format.isVideoHDRSupported,
                        supportsMultiCam: true,
                        bitDepth: format.isVideoHDRSupported ? 10 : 8,
                        supportsStabilization: format.isVideoStabilizationModeSupported(.standard)
                            || format.isVideoStabilizationModeSupported(.cinematicExtended),
                        frameRateRanges: ranges
                    ))
                }
                let nativeRanges = format.videoSupportedFrameRateRanges.map {
                    "\($0.minFrameRate)-\($0.maxFrameRate)"
                }.joined(separator: ",")
                mix(
                    "\(index)|\(dimensions.width)x\(dimensions.height)|\(nativeRanges)|"
                        + "\(format.isVideoHDRSupported)|\(format.isVideoBinned)"
                )
            }

            self.sensorFormats = sensorFormats
            self.streamFormats = streamFormats
            self.sensorGeneration = generation
            self.formatsByID = formatsByID
            self.idsByFormatIdentity = idsByFormatIdentity
        }

        func format(matching id: String) -> AVCaptureDevice.Format? {
            formatsByID[id]
        }

        func id(for format: AVCaptureDevice.Format) -> String? {
            idsByFormatIdentity[ObjectIdentifier(format)]
        }

        func matchingFormats(width: Int, height: Int, frameRate: Double) -> [AVCaptureDevice.Format] {
            MultiCameraVideoFormatPolicy.matchingFormats(
                sensorFormats,
                width: width,
                height: height,
                frameRate: frameRate
            ).compactMap { formatsByID[$0.id] }
        }
    }

    private static func sensorVideoCapability(
        for device: AVCaptureDevice,
        inventory: MultiCamFormatInventory
    ) -> SensorVideoCapability {
        let stream = streamCapability(for: device, inventory: inventory)
        return SensorVideoCapability(
            deviceID: stream.deviceID,
            position: stream.position == .front ? .front : .back,
            lensKind: CameraCore.CameraLensKind(
                rawValue: CameraHardwareDiscovery.sensorKind(for: device.deviceType).rawValue
            ) ?? .unknown,
            formats: stream.formats
        )
    }

    static func streamCapability(
        for device: AVCaptureDevice,
        inventory: MultiCamFormatInventory
    ) -> DualCaptureStreamCapability {
        let activeDimensions = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        return DualCaptureStreamCapability(
            deviceID: device.uniqueID,
            deviceName: device.localizedName,
            position: device.position == .front ? .front : .back,
            formats: inventory.streamFormats,
            activeFormatID: inventory.id(for: device.activeFormat),
            activeWidth: Int(activeDimensions.width),
            activeHeight: Int(activeDimensions.height),
            activeMinimumFrameRate: MultiCameraVideoFormatPolicy.frameRate(
                from: device.activeVideoMaxFrameDuration
            ),
            activeMaximumFrameRate: MultiCameraVideoFormatPolicy.frameRate(
                from: device.activeVideoMinFrameDuration
            )
        )
    }

    private static func formatID(for format: AVCaptureDevice.Format, index: Int) -> String {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let maxFPS = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
        return "format-\(index)-\(dimensions.width)x\(dimensions.height)-\(maxFPS)"
    }

    private static func formatPlanKey(
        front: AVCaptureDevice,
        back: AVCaptureDevice,
        configuration: DualCaptureVideoConfiguration,
        frontInventory: MultiCamFormatInventory,
        backInventory: MultiCamFormatInventory,
        stabilization: VideoConnectionStabilizationPreference
    ) -> MultiCamFormatPlanKey {
        MultiCamFormatPlanKey(
            frontDeviceID: front.uniqueID,
            backDeviceID: back.uniqueID,
            frontSensorGeneration: frontInventory.sensorGeneration,
            backSensorGeneration: backInventory.sensorGeneration,
            configuration: configuration.multiCameraRuntimeValue,
            stabilizationModeRawValue: stabilization.modeRawValue
        )
    }

    func applyVideoConfiguration(
        _ requested: DualCaptureVideoConfiguration,
        checkpoint: MultiCamOperationCheckpoint
    ) async throws -> DualCaptureAppliedVideoConfiguration {
        cancelledOperationRestart?.cancel()
        cancelledOperationRestart = nil
        try await checkpoint()
        guard !sessionWedged else { throw Self.wedgedSessionError }
        guard !isRecording, !isFinishingRecording, pendingGraphTeardownCount == 0,
              let front = frontInput?.device,
              let back = backInput?.device else { throw CaptureError.notConfigured }
        // Format recovery also calls this directly on an already running graph.
        let resumesPreview = session.isRunning
        if resumesPreview {
            session.stopRunning()
            frontQueue.sync { }
            backQueue.sync { }
        }
        defer {
            if resumesPreview, !sessionWedged, configured, !session.isRunning {
                if Task.isCancelled { scheduleRestartAfterCancelledOperation() } else { startSessionBounded(phase: "video_configuration_resume") }
            }
        }
        // MCRES1029B: "Automatic" stays at 1080p on iPhone 11-class phones (policy + tests in
        // MultiCameraRecordingPolicy); an explicit resolution from the sensor menu is untouched.
        // Applied before the shared-device path so a single-device graph is capped too.
        let requested = Self.applyingAutomaticResolutionLimit(to: requested)
        if front === back {
            return try await applySharedDeviceVideoConfiguration(
                requested,
                device: front,
                checkpoint: checkpoint
            )
        }
        let frontInventory = Self.MultiCamFormatInventory(device: front)
        let backInventory = Self.MultiCamFormatInventory(device: back)
        let frontFormats = frontInventory.sensorFormats
        let backFormats = backInventory.sensorFormats
        let frontRequest = DualCaptureVideoConfiguration(
            resolution: requested.resolution(for: .front),
            frameRate: MultiCameraVideoFormatPolicy.normalizedFrameRate(
                requested.frameRate(for: .front),
                resolution: requested.resolution(for: .front).multiCameraRuntimeValue,
                formats: frontFormats
            ),
            codec: requested.codec,
            mainPane: requested.mainPane
        )
        let backRequest = DualCaptureVideoConfiguration(
            resolution: requested.resolution(for: .back),
            frameRate: MultiCameraVideoFormatPolicy.normalizedFrameRate(
                requested.frameRate(for: .back),
                resolution: requested.resolution(for: .back).multiCameraRuntimeValue,
                formats: backFormats
            ),
            codec: requested.codec,
            mainPane: requested.mainPane
        )
        let negotiated = DualSensorVideoNegotiator().negotiate(
            front: Self.sensorVideoCapability(for: front, inventory: frontInventory),
            back: Self.sensorVideoCapability(for: back, inventory: backInventory),
            frontRequest: SensorVideoRequest(
                width: frontRequest.resolution.isAutomatic ? nil : frontRequest.resolution.width,
                height: frontRequest.resolution.isAutomatic ? nil : frontRequest.resolution.height,
                frameRate: frontRequest.frameRate
            ),
            backRequest: SensorVideoRequest(
                width: backRequest.resolution.isAutomatic ? nil : backRequest.resolution.width,
                height: backRequest.resolution.isAutomatic ? nil : backRequest.resolution.height,
                frameRate: backRequest.frameRate
            )
        )
        guard let negotiated,
              let negotiatedFrontFormat = frontInventory.format(matching: negotiated.front.formatID),
              let negotiatedBackFormat = backInventory.format(matching: negotiated.back.formatID) else {
            throw CaptureError.unsupported("The requested front and back MultiCam resolution and FPS cannot be applied.")
        }
        let negotiatedFrontOption = DualCaptureVideoOption(
            resolution: CaptureVideoResolution(
                width: negotiated.front.width,
                height: negotiated.front.height
            ),
            frameRate: negotiated.front.frameRate,
            width: negotiated.front.width,
            height: negotiated.front.height
        )
        let negotiatedBackOption = DualCaptureVideoOption(
            resolution: CaptureVideoResolution(
                width: negotiated.back.width,
                height: negotiated.back.height
            ),
            frameRate: negotiated.back.frameRate,
            width: negotiated.back.width,
            height: negotiated.back.height
        )
        let frontOptions = [negotiatedFrontOption] + MultiCameraVideoFormatPolicy.rankedFallbacks(
            for: frontRequest.multiCameraRuntimeValue,
            options: MultiCameraVideoFormatPolicy.videoOptions(for: frontFormats)
        ).map(\.dualCaptureValue).filter { $0 != negotiatedFrontOption }
        let backOptions = [negotiatedBackOption] + MultiCameraVideoFormatPolicy.rankedFallbacks(
            for: backRequest.multiCameraRuntimeValue,
            options: MultiCameraVideoFormatPolicy.videoOptions(for: backFormats)
        ).map(\.dualCaptureValue).filter { $0 != negotiatedBackOption }
        let codec: CaptureVideoCodec = requested.codec == .proRes422 ? .hevc : requested.codec
        let planKey = Self.formatPlanKey(
            front: front,
            back: back,
            configuration: requested,
            frontInventory: frontInventory,
            backInventory: backInventory,
            stabilization: requestedStabilization
        )
        var formatApplicationCount = 0
        var formatScanApplicationCount = 0
        var usedCachedPlan = false
        var selected: (
            frontOption: DualCaptureVideoOption,
            backOption: DualCaptureVideoOption,
            frontFormat: AVCaptureDevice.Format,
            backFormat: AVCaptureDevice.Format,
            hdrApplied: Bool
        )?
        var shouldRestoreConfiguration = true
        let previousFrontConfiguration = MultiCameraCaptureGraphRuntime.captureDeviceConfiguration(front)
        let previousBackConfiguration = MultiCameraCaptureGraphRuntime.captureDeviceConfiguration(back)
        let rollbackFrontInput = frontInput
        let rollbackBackInput = backInput
        let previousFrontMinimumFrameDurationOverride = rollbackFrontInput?.videoMinFrameDurationOverride
        let previousBackMinimumFrameDurationOverride = rollbackBackInput?.videoMinFrameDurationOverride
        defer {
            if shouldRestoreConfiguration {
                session.beginConfiguration()
                do {
                    try MultiCameraCaptureGraphRuntime.restoreDeviceConfiguration(
                        previousFrontConfiguration,
                        on: front
                    )
                } catch {
                    CameraDiagnostics.shared.record(
                        error: error,
                        event: "multicam_independent_scan_front_rollback_failed"
                    )
                }
                do {
                    try MultiCameraCaptureGraphRuntime.restoreDeviceConfiguration(
                        previousBackConfiguration,
                        on: back
                    )
                } catch {
                    CameraDiagnostics.shared.record(
                        error: error,
                        event: "multicam_independent_scan_back_rollback_failed"
                    )
                }
                if let rollbackFrontInput, let previousFrontMinimumFrameDurationOverride {
                    rollbackFrontInput.videoMinFrameDurationOverride = previousFrontMinimumFrameDurationOverride
                }
                if let rollbackBackInput, let previousBackMinimumFrameDurationOverride {
                    rollbackBackInput.videoMinFrameDurationOverride = previousBackMinimumFrameDurationOverride
                }
                session.commitConfiguration()
            }
        }

        if let cached = formatPlanCache.plan(for: planKey),
           let frontFormat = frontInventory.format(matching: cached.frontFormatID),
           let backFormat = backInventory.format(matching: cached.backFormatID) {
            do {
                let frontOption = cached.frontOption.dualCaptureValue
                let backOption = cached.backOption.dualCaptureValue
                try await checkpoint()
                formatApplicationCount += 1
                try graph.applyFormats(
                    front: frontFormat,
                    back: backFormat,
                    frontFrameRate: frontOption.frameRate,
                    backFrameRate: backOption.frameRate,
                    frontDevice: front,
                    backDevice: back,
                    hdrEnabled: cached.hdrApplied
                )
                applyStabilizationToConnections(recordReadback: false)
                try await checkpoint()
                let resourceCosts = graph.resourceCostSnapshot()
                if MultiCameraResourceCostPolicy.isWithinBudget(
                    hardwareCost: resourceCosts.hardwareCost,
                    systemPressureCost: resourceCosts.systemPressureCost
                ) {
                    selected = (
                        frontOption,
                        backOption,
                        frontFormat,
                        backFormat,
                        cached.hdrApplied
                    )
                    usedCachedPlan = true
                    lastFormatPlanCacheHit = true
                    CameraDiagnostics.shared.record("multicam_format_plan_cache_hit", fields: [
                        "front_format_id": cached.frontFormatID,
                        "back_format_id": cached.backFormatID,
                        "configuration_scan_count": "0",
                        "format_application_count": "1",
                        "hardware_cost": String(resourceCosts.hardwareCost),
                        "system_pressure_cost": String(resourceCosts.systemPressureCost)
                    ])
                } else {
                    formatPlanCache.removePlan(for: planKey)
                    CameraDiagnostics.shared.record("multicam_format_plan_cache_rejected", fields: [
                        "reason": "resource_cost_changed",
                        "hardware_cost": String(resourceCosts.hardwareCost),
                        "system_pressure_cost": String(resourceCosts.systemPressureCost)
                    ])
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                formatPlanCache.removePlan(for: planKey)
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "multicam_format_plan_cache_rejected",
                    fields: ["reason": "format_apply_failed"]
                )
            }
        } else {
            formatPlanCache.removePlan(for: planKey)
        }

        let scan = try await MultiCameraIndependentFormatScanner.scan(
            isolatedBy: self,
            frontOptions: selected == nil ? frontOptions.map(\.multiCameraRuntimeValue) : [],
            backOptions: selected == nil ? backOptions.map(\.multiCameraRuntimeValue) : [],
            mainPane: requested.mainPane,
            requestedHDR: requested.hdrEnabled,
            checkpoint: checkpoint,
            frontFormats: { option in
                let matching = frontInventory.matchingFormats(
                        width: option.width,
                        height: option.height,
                        frameRate: option.frameRate
                    )
                let compatible = VideoStabilizationConnectionRuntime.compatibleFormats(
                    for: requestedStabilization, among: matching, requiresHDR: requested.hdrEnabled)
                if requestedStabilization != .off, requestedStabilization != .automatic,
                   !compatible.isEmpty { return compatible }
                return option == negotiatedFrontOption.multiCameraRuntimeValue
                    ? [negotiatedFrontFormat] : matching
            },
            backFormats: { option in
                let matching = backInventory.matchingFormats(
                        width: option.width,
                        height: option.height,
                        frameRate: option.frameRate
                    )
                let compatible = VideoStabilizationConnectionRuntime.compatibleFormats(
                    for: requestedStabilization, among: matching, requiresHDR: requested.hdrEnabled)
                if requestedStabilization != .off, requestedStabilization != .automatic,
                   !compatible.isEmpty { return compatible }
                return option == negotiatedBackOption.multiCameraRuntimeValue
                    ? [negotiatedBackFormat] : matching
            },
            hdrApplied: { frontFormat, backFormat in
                requested.hdrEnabled
                    && codec == .hevc
                    && frontFormat.isVideoHDRSupported
                    && backFormat.isVideoHDRSupported
                    && frontOutput.availableVideoPixelFormatTypes.contains(
                        kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                    )
                    && backOutput.availableVideoPixelFormatTypes.contains(
                        kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                    )
            },
            apply: { candidate, phase in
                formatApplicationCount += 1
                if phase == .candidate { formatScanApplicationCount += 1 }
                do {
                    try graph.applyFormats(
                        front: candidate.frontFormat,
                        back: candidate.backFormat,
                        frontFrameRate: candidate.frontOption.frameRate,
                        backFrameRate: candidate.backOption.frameRate,
                        frontDevice: front,
                        backDevice: back,
                        hdrEnabled: candidate.hdrApplied
                    )
                    applyStabilizationToConnections(recordReadback: false)
                    return true
                } catch {
                    let event = phase == .candidate
                        ? "multicam_independent_format_candidate_failed"
                        : "multicam_independent_format_selection_failed"
                    CameraDiagnostics.shared.record(error: error, event: event)
                    return false
                }
            },
            readCosts: {
                let resourceCosts = graph.resourceCostSnapshot()
                return (
                    hardwareCost: resourceCosts.hardwareCost,
                    pressureCost: resourceCosts.systemPressureCost
                )
            },
            didEvaluate: { candidate, preflight in
                CameraDiagnostics.shared.record(
                    "multicam_independent_format_candidate_preflight",
                    fields: [
                        "front": "\(candidate.frontOption.resolution.rawValue)@\(candidate.frontOption.frameRate)",
                        "back": "\(candidate.backOption.resolution.rawValue)@\(candidate.backOption.frameRate)",
                        "front_format_id": frontInventory.id(for: candidate.frontFormat) ?? "unknown",
                        "back_format_id": backInventory.id(for: candidate.backFormat) ?? "unknown",
                        "front_binned": String(candidate.frontFormat.isVideoBinned),
                        "back_binned": String(candidate.backFormat.isVideoBinned),
                        "hardware_cost": String(preflight.hardwareCost),
                        "system_pressure_cost": String(preflight.pressureCost),
                        "accepted": String(preflight.accepted)
                    ]
                )
            },
            didFindBest: { candidate, preflight, pairCount in
                CameraDiagnostics.shared.record("multicam_independent_format_preflight", fields: [
                    "front": "\(candidate.frontOption.resolution.rawValue)@\(candidate.frontOption.frameRate)",
                    "back": "\(candidate.backOption.resolution.rawValue)@\(candidate.backOption.frameRate)",
                    "front_format_id": frontInventory.id(for: candidate.frontFormat) ?? "unknown",
                    "back_format_id": backInventory.id(for: candidate.backFormat) ?? "unknown",
                    "format_pair_count": String(pairCount),
                    "hardware_cost": String(preflight.hardwareCost),
                    "system_pressure_cost": String(preflight.pressureCost),
                    "accepted": String(preflight.accepted)
                ])
            },
            didRejectSelection: { _, preflight in
                CameraDiagnostics.shared.record("multicam_independent_format_selection_cost_changed", fields: [
                    "hardware_cost": String(preflight.hardwareCost),
                    "system_pressure_cost": String(preflight.pressureCost)
                ])
            }
        )
        if let selection = scan.selection {
            let candidate = selection.candidate
            selected = (
                candidate.frontOption.dualCaptureValue,
                candidate.backOption.dualCaptureValue,
                candidate.frontFormat,
                candidate.backFormat,
                candidate.hdrApplied
            )
        }
        guard let selected else {
            throw CaptureError.unsupported("Independent front and back formats cannot be applied within the MultiCam cost limit.")
        }
        let selectedFrontFormatID = frontInventory.id(for: selected.frontFormat) ?? "unknown"
        let selectedBackFormatID = backInventory.id(for: selected.backFormat) ?? "unknown"
        if !usedCachedPlan {
            formatPlanCache.insert(
                ValidatedMultiCamFormatPlan(
                    frontOption: selected.frontOption.multiCameraRuntimeValue,
                    backOption: selected.backOption.multiCameraRuntimeValue,
                    frontFormatID: selectedFrontFormatID,
                    backFormatID: selectedBackFormatID,
                    hdrApplied: selected.hdrApplied
                ),
                for: planKey
            )
            CameraDiagnostics.shared.record("multicam_format_plan_cached", fields: [
                "front_format_id": selectedFrontFormatID,
                "back_format_id": selectedBackFormatID,
                "configuration_scan_count": String(formatScanApplicationCount),
                "format_application_count": String(formatApplicationCount)
            ])
        }
        let frontPixelFormats = Set(frontOutput.availableVideoPixelFormatTypes)
        let backPixelFormats = Set(backOutput.availableVideoPixelFormatTypes)
        let preferredPixelFormats = MultiCameraVideoFormatPolicy.preferredPixelFormatTypes(
            hdrApplied: selected.hdrApplied
        )
        let pixelFormat = preferredPixelFormats.first {
            frontPixelFormats.contains($0) && backPixelFormats.contains($0)
        }
        if let pixelFormat {
            let settings = [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat]
            frontOutput.videoSettings = settings
            backOutput.videoSettings = settings
        } else {
            // An empty dictionary keeps AVFoundation on each output's native format.
            // Do not force a format that only one output advertises: the setter raises
            // an Objective-C exception instead of returning a Swift error.
            frontOutput.videoSettings = [:]
            backOutput.videoSettings = [:]
        }
        CameraDiagnostics.shared.record("multicam_video_output_pixel_format", fields: [
            "selected": pixelFormat.map(String.init) ?? "native",
            "front_preview_sized": String(frontOutput.deliversPreviewSizedOutputBuffers),
            "back_preview_sized": String(backOutput.deliversPreviewSizedOutputBuffers),
            "front_available": frontPixelFormats.sorted().map(String.init).joined(separator: ","),
            "back_available": backPixelFormats.sorted().map(String.init).joined(separator: ",")
        ])
        let applied = DualCaptureVideoConfiguration(
            resolution: selected.backOption.resolution,
            frameRate: selected.backOption.frameRate,
            frontResolution: selected.frontOption.resolution,
            frontFrameRate: selected.frontOption.frameRate,
            backResolution: selected.backOption.resolution,
            backFrameRate: selected.backOption.frameRate,
            codec: codec,
            hdrEnabled: selected.hdrApplied,
            performancePolicy: requested.performancePolicy,
            encodingQuality: requested.encodingQuality,
            encoderTopology: requested.encoderTopology,
            processingMode: requested.processingMode,
            mainPane: requested.mainPane
        )
        let frontDimensions = CMVideoFormatDescriptionGetDimensions(selected.frontFormat.formatDescription)
        let backDimensions = CMVideoFormatDescriptionGetDimensions(selected.backFormat.formatDescription)
        var fallbackReasons = negotiated.fallbackReasons
        if pixelFormat == nil {
            fallbackReasons.append("pixel_format_fallback_native")
        }
        if requested.resolution(for: .front) != .automatic,
           requested.resolution(for: .front) != selected.frontOption.resolution {
            fallbackReasons.append("front_resolution_fallback")
        }
        if requested.frameRate(for: .front) > 0,
           requested.frameRate(for: .front) != selected.frontOption.frameRate {
            fallbackReasons.append("front_frame_rate_fallback")
        }
        if requested.resolution(for: .back) != .automatic,
           requested.resolution(for: .back) != selected.backOption.resolution {
            fallbackReasons.append("back_resolution_fallback")
        }
        if requested.frameRate(for: .back) > 0,
           requested.frameRate(for: .back) != selected.backOption.frameRate {
            fallbackReasons.append("back_frame_rate_fallback")
        }
        if requested.codec == .proRes422 { fallbackReasons.append("codec_fallback_prores_unavailable") }
        if requested.hdrEnabled != selected.hdrApplied { fallbackReasons.append("hdr_fallback_unavailable") }
        let result = DualCaptureAppliedVideoConfiguration(
            requested: requested,
            applied: applied,
            frontWidth: Int(frontDimensions.width),
            frontHeight: Int(frontDimensions.height),
            backWidth: Int(backDimensions.width),
            backHeight: Int(backDimensions.height),
            didFallback: !fallbackReasons.isEmpty,
            frontFormatID: selectedFrontFormatID,
            backFormatID: selectedBackFormatID,
            frontFrameRate: MultiCameraVideoFormatPolicy.frameRate(from: front.activeVideoMinFrameDuration),
            backFrameRate: MultiCameraVideoFormatPolicy.frameRate(from: back.activeVideoMinFrameDuration),
            fallbackReasons: fallbackReasons
        )
        let resourceCosts = graph.resourceCostSnapshot()
        CameraDiagnostics.shared.record("multicam_video_configuration_applied", fields: [
            "requested_resolution": requested.resolution.rawValue,
            "requested_fps": String(requested.frameRate),
            "front_requested_resolution": requested.resolution(for: .front).rawValue,
            "front_requested_fps": String(requested.frameRate(for: .front)),
            "back_requested_resolution": requested.resolution(for: .back).rawValue,
            "back_requested_fps": String(requested.frameRate(for: .back)),
            "applied_resolution": applied.resolution.rawValue,
            "applied_fps": String(applied.frameRate),
            "front_applied_resolution": selected.frontOption.resolution.rawValue,
            "back_applied_resolution": selected.backOption.resolution.rawValue,
            "codec": applied.codec.rawValue,
            "performance_policy": applied.performancePolicy.rawValue,
            "encoding_quality_requested": requested.encodingQuality.rawValue,
            "encoding_quality_applied": applied.encodingQuality.rawValue,
            "encoder_topology": applied.encoderTopology.rawValue,
            "processing_mode": applied.processingMode.rawValue,
            "hdr_requested": String(requested.hdrEnabled),
            "hdr_applied": String(selected.hdrApplied),
            "front_dimensions": "\(frontDimensions.width)x\(frontDimensions.height)",
            "back_dimensions": "\(backDimensions.width)x\(backDimensions.height)",
            "did_fallback": String(result.didFallback),
            "fallback_reasons": fallbackReasons.joined(separator: ","),
            "front_format_id": result.frontFormatID ?? "unknown",
            "back_format_id": result.backFormatID ?? "unknown",
            "front_applied_fps": result.frontFrameRate.map { String($0) } ?? "unknown",
            "back_applied_fps": result.backFrameRate.map { String($0) } ?? "unknown",
            "front_input_max_fps": frontInput.flatMap {
                MultiCameraVideoFormatPolicy.frameRate(from: $0.videoMinFrameDurationOverride)
            }.map { String($0) } ?? "unbounded",
            "back_input_max_fps": backInput.flatMap {
                MultiCameraVideoFormatPolicy.frameRate(from: $0.videoMinFrameDurationOverride)
            }.map { String($0) } ?? "unbounded",
            "hardware_cost": String(resourceCosts.hardwareCost),
            "system_pressure_cost": String(resourceCosts.systemPressureCost)
        ])
        try await checkpoint()
        lastFormatPlanCacheHit = usedCachedPlan
        shouldRestoreConfiguration = false
        return result
    }

    /// A physical device may feed both logical slots. AVFoundation exposes one
    /// format and one source cadence for that input, while each output can
    /// retain its own writer FPS and rotation contract. The source cadence is
    /// therefore the higher requested slot rate and the writer drops frames
    /// for the lower slot.
    private func applySharedDeviceVideoConfiguration(
        _ requested: DualCaptureVideoConfiguration,
        device: AVCaptureDevice,
        checkpoint: MultiCamOperationCheckpoint
    ) async throws -> DualCaptureAppliedVideoConfiguration {
        guard let input = frontInput, input === backInput else {
            throw CaptureError.configurationFailed("The shared sensor input state is inconsistent.")
        }
        let frontRequest = requested.resolution(for: .front)
        let backRequest = requested.resolution(for: .back)
        let inventory = Self.MultiCamFormatInventory(device: device)
        let sensorFormats = inventory.sensorFormats
        guard !sensorFormats.isEmpty else {
            throw CaptureError.unsupported("The selected shared sensor has no MultiCam format.")
        }
        let originalCandidates = MultiCameraVideoFormatPolicy.sharedSensorPlans(
            for: requested.multiCameraRuntimeValue,
            formats: sensorFormats
        ).compactMap { plan in
            inventory.format(matching: plan.formatID).map {
                MultiCameraSharedSensorFormatScanner.Candidate(plan: plan, format: $0)
            }
        }
        // Prefer native stabilization within the existing source/output
        // contract; a smaller or slower plan cannot win on stabilization alone.
        let firstPlan = originalCandidates.first?.plan
        let compatibleFormats = VideoStabilizationConnectionRuntime.compatibleFormats(
            for: requestedStabilization, among: originalCandidates.map(\.format),
            requiresHDR: requested.hdrEnabled)
        let compatibleIdentities = Set(compatibleFormats.map(ObjectIdentifier.init))
        let compatibleCandidates = originalCandidates.filter {
            $0.plan.sourceResolution == firstPlan?.sourceResolution
                && $0.plan.sourceFrameRate == firstPlan?.sourceFrameRate
                && compatibleIdentities.contains(ObjectIdentifier($0.format))
        }
        let candidatePool = requestedStabilization != .off && requestedStabilization != .automatic
            && !compatibleCandidates.isEmpty ? compatibleCandidates : originalCandidates
        guard !candidatePool.isEmpty else {
            throw CaptureError.unsupported("The shared sensor cannot apply the requested resolution and frame rate.")
        }
        let previousDeviceConfiguration = MultiCameraCaptureGraphRuntime.captureDeviceConfiguration(device)
        let previousMinimumFrameDurationOverride = input.videoMinFrameDurationOverride
        var shouldRestoreConfiguration = true
        defer {
            if shouldRestoreConfiguration {
                session.beginConfiguration()
                do {
                    try MultiCameraCaptureGraphRuntime.restoreDeviceConfiguration(
                        previousDeviceConfiguration,
                        on: device
                    )
                } catch {
                    CameraDiagnostics.shared.record(
                        error: error,
                        event: "multicam_shared_scan_rollback_failed"
                    )
                }
                input.videoMinFrameDurationOverride = previousMinimumFrameDurationOverride
                session.commitConfiguration()
            }
        }
        let codec: CaptureVideoCodec = requested.codec == .proRes422 ? .hevc : requested.codec
        let selectedCandidate = try await MultiCameraSharedSensorFormatScanner.selectFirstWithinBudget(
            isolatedBy: self,
            candidates: candidatePool,
            checkpoint: checkpoint,
            hdrApplied: { candidate in
                requested.hdrEnabled
                && codec == .hevc
                && candidate.format.isVideoHDRSupported
                && frontOutput.availableVideoPixelFormatTypes.contains(
                    kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                )
                && backOutput.availableVideoPixelFormatTypes.contains(
                    kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                )
            },
            apply: { candidate, candidateHDR in
                try graph.applySharedFormat(
                    candidate.format,
                    frameRate: candidate.plan.sourceFrameRate,
                    input: input,
                    hdrEnabled: candidateHDR
                )
            },
            readCosts: {
                let resourceCosts = graph.resourceCostSnapshot()
                return (
                    hardwareCost: resourceCosts.hardwareCost,
                    systemPressureCost: resourceCosts.systemPressureCost
                )
            },
            didFail: { candidate, error in
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "multicam_shared_input_format_candidate_failed",
                    fields: ["frame_rate": String(candidate.plan.sourceFrameRate)]
                )
            },
            didEvaluate: { candidate, _, hardwareCost, pressureCost, accepted in
                CameraDiagnostics.shared.record("multicam_shared_input_format_candidate_preflight", fields: [
                    "format_id": candidate.plan.formatID,
                    "frame_rate": String(candidate.plan.sourceFrameRate),
                    "hardware_cost": String(hardwareCost),
                    "system_pressure_cost": String(pressureCost),
                    "accepted": String(accepted)
                ])
            }
        )
        guard let selectedCandidate else {
            throw CaptureError.unsupported("The shared sensor exceeds the MultiCam cost limit.")
        }
        let resourceCosts = graph.resourceCostSnapshot()
        guard MultiCameraResourceCostPolicy.isWithinBudget(
            hardwareCost: resourceCosts.hardwareCost,
            systemPressureCost: resourceCosts.systemPressureCost
        ) else {
            throw CaptureError.unsupported("The shared sensor exceeds the MultiCam cost limit.")
        }
        let candidate = selectedCandidate.candidate.format
        let selectedPlan = selectedCandidate.candidate.plan
        let sourceFrameRate = selectedPlan.sourceFrameRate
        let appliedFrontFrameRate = selectedPlan.frontOutputFrameRate
        let appliedBackFrameRate = selectedPlan.backOutputFrameRate
        let hdrApplied = selectedCandidate.hdrApplied
        let dimensions = CMVideoFormatDescriptionGetDimensions(candidate.formatDescription)
        let actualResolution = CaptureVideoResolution(
            width: selectedPlan.sourceResolution.width,
            height: selectedPlan.sourceResolution.height
        )
        let frontOutputResolution = CaptureVideoResolution(
            width: selectedPlan.frontOutputResolution.width,
            height: selectedPlan.frontOutputResolution.height
        )
        let backOutputResolution = CaptureVideoResolution(
            width: selectedPlan.backOutputResolution.width,
            height: selectedPlan.backOutputResolution.height
        )
        let formatID = selectedPlan.formatID
        var fallbackReasons: [String] = []
        if !frontRequest.isAutomatic && frontOutputResolution != frontRequest {
            fallbackReasons.append("front_resolution_fallback")
        }
        if !backRequest.isAutomatic && backOutputResolution != backRequest {
            fallbackReasons.append("back_resolution_fallback")
        }
        if requested.frameRate(for: .front) > 0,
           abs(appliedFrontFrameRate - requested.frameRate(for: .front)) > 0.01 {
            fallbackReasons.append("front_frame_rate_fallback")
        }
        if requested.frameRate(for: .back) > 0,
           abs(appliedBackFrameRate - requested.frameRate(for: .back)) > 0.01 {
            fallbackReasons.append("back_frame_rate_fallback")
        }
        if requested.codec == .proRes422 { fallbackReasons.append("codec_fallback_prores_unavailable") }
        if requested.hdrEnabled != hdrApplied { fallbackReasons.append("hdr_fallback_unavailable") }
        let applied = DualCaptureVideoConfiguration(
            resolution: actualResolution,
            frameRate: appliedBackFrameRate,
            frontResolution: frontOutputResolution,
            frontFrameRate: appliedFrontFrameRate,
            backResolution: backOutputResolution,
            backFrameRate: appliedBackFrameRate,
            codec: codec,
            hdrEnabled: hdrApplied,
            performancePolicy: requested.performancePolicy,
            encodingQuality: requested.encodingQuality,
            encoderTopology: requested.encoderTopology,
            processingMode: requested.processingMode,
            mainPane: requested.mainPane
        )
        let result = DualCaptureAppliedVideoConfiguration(
            requested: requested,
            applied: applied,
            frontWidth: frontOutputResolution.width,
            frontHeight: frontOutputResolution.height,
            backWidth: backOutputResolution.width,
            backHeight: backOutputResolution.height,
            didFallback: !fallbackReasons.isEmpty,
            frontFormatID: formatID,
            backFormatID: formatID,
            frontFrameRate: appliedFrontFrameRate,
            backFrameRate: appliedBackFrameRate,
            fallbackReasons: fallbackReasons
        )
        let appliedResourceCosts = graph.resourceCostSnapshot()
        CameraDiagnostics.shared.record("multicam_shared_input_format_applied", fields: [
            "device_id": device.uniqueID,
            "format_id": formatID,
            "dimensions": "\(dimensions.width)x\(dimensions.height)",
            "source_fps": String(sourceFrameRate),
            "front_output_fps": String(appliedFrontFrameRate),
            "back_output_fps": String(appliedBackFrameRate),
            "hardware_cost": String(appliedResourceCosts.hardwareCost),
            "system_pressure_cost": String(appliedResourceCosts.systemPressureCost),
            "fallback_reasons": fallbackReasons.joined(separator: ",")
        ])
        shouldRestoreConfiguration = false
        return result
    }

    /// MCRES1029B: replaces an Automatic side with the policy's pixel limit on capped phones.
    private static func applyingAutomaticResolutionLimit(
        to requested: DualCaptureVideoConfiguration
    ) -> DualCaptureVideoConfiguration {
        let machine = CameraDiagnostics.hardwareModel()
        guard let limits = MultiCameraAutomaticResolutionPolicy.automaticLimits(machineIdentifier: machine),
              let backCap = CaptureVideoResolution(rawValue: "\(limits.back.width)x\(limits.back.height)"),
              let frontCap = CaptureVideoResolution(rawValue: "\(limits.front.width)x\(limits.front.height)")
        else { return requested }
        let frontCapped = requested.resolution(for: .front).isAutomatic
        let backCapped = requested.resolution(for: .back).isAutomatic
        guard frontCapped || backCapped else { return requested }
        CameraDiagnostics.shared.record("multicam_automatic_resolution_capped", fields: [
            "machine": machine,
            "limit": "back=\(limits.back.width)x\(limits.back.height)@\(Int(limits.back.frameRate))"
                + ",front=\(limits.front.width)x\(limits.front.height)@\(Int(limits.front.frameRate))",
            "sides": [frontCapped ? "front" : nil, backCapped ? "back" : nil].compactMap { $0 }.joined(separator: ",")
        ])
        // A side whose frame rate is automatic (0) is pinned to its limit's rate as well.
        func cappedRate(_ rate: Double?, when capped: Bool, limit: Double, fallback: Double) -> Double? {
            capped && (rate ?? fallback) <= 0 ? limit : rate
        }
        return DualCaptureVideoConfiguration(
            // The shared resolution only feeds a side without its own value; both capped sides
            // get explicit values below, so it is left as requested.
            resolution: requested.resolution,
            // The shared rate is pinned only when both sides are capped; an explicit side keeps
            // its own automatic pick through the per-side rates below.
            frameRate: frontCapped && backCapped && requested.frameRate <= 0 ? limits.back.frameRate : requested.frameRate,
            frontResolution: frontCapped ? frontCap : requested.frontResolution,
            frontFrameRate: cappedRate(requested.frontFrameRate, when: frontCapped, limit: limits.front.frameRate,
                                       fallback: requested.frameRate),
            backResolution: backCapped ? backCap : requested.backResolution,
            backFrameRate: cappedRate(requested.backFrameRate, when: backCapped, limit: limits.back.frameRate,
                                      fallback: requested.frameRate),
            codec: requested.codec,
            hdrEnabled: requested.hdrEnabled,
            performancePolicy: requested.performancePolicy,
            encodingQuality: requested.encodingQuality,
            encoderTopology: requested.encoderTopology,
            processingMode: requested.processingMode,
            mainPane: requested.mainPane
        )
    }
}
