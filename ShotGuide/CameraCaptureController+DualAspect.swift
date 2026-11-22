import enum CameraCore.RecordingPhotoLibraryPolicy
import enum CameraCore.RecordingControlPhase
import enum CameraCore.RecordingCaptureActionPolicy
import enum CameraCore.AppScreenRecordingPolicy
import enum CameraCore.CaptureLUTPublicationPolicy
import enum CameraCore.RideHUDMapCameraPolicy
import enum CameraCore.RideHUDMapOrientation
@preconcurrency import AVFoundation
import struct CameraCore.PhotoQRCodePayload
import Observation
import AVKit
import os
import CoreVideo
import CameraMediaProcessing
import CameraPreviewKit
import enum CameraCore.CameraMode
import enum CameraCore.HorizonLockMode
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CaptureGeneration
import struct CameraCore.CaptureGraphPlan
import enum CameraCore.CaptureOutputStoragePolicy
import struct CameraCore.CaptureGraphSignature
import struct CameraCore.CaptureReadiness
import enum CameraCore.CaptureResourceReadiness
import enum CameraCore.MultiCameraRole
import struct CameraCore.CaptureClock
import struct CameraCore.MultiPhotoLUTConfiguration
import struct CameraCore.MultiPhotoCapturePlan
import struct CameraCore.MultiPhotoPreviewPlan
import struct CameraCore.MultiPhotoCaptureManifest
import struct CameraCore.MultiPhotoTake
import struct CameraCore.MultiPhotoPhaseTiming
import struct CameraCore.MultiPhotoDimensions
import struct CameraCore.MultiPhotoCalibrationProfile
import enum CameraCore.MultiPhotoCompositionFOV
import struct CameraCore.MultiPhotoCompositionRequest
import CameraUI
import CameraContracts
import MultiCameraModes
import MultiCameraModeRuntime
import Combine
import LUTKit
@preconcurrency import CoreLocation
import CoreMotion
import CryptoKit
import class MultiPhotoModeRuntime.MultiPhotoCaptureService
import struct MultiPhotoModeRuntime.MultiPhotoFocusState
import struct MultiPhotoModeRuntime.MultiPhotoMemoryResult
import struct MultiPhotoModeRuntime.MultiPhotoProcessingProgress
import struct MultiPhotoModeRuntime.MultiPhotoStagedResult
import enum MultiPhotoModeRuntime.MultiPhotoProductionResultPolicy
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import enum ImagePipeline.MultiPhotoOutputFormat
import ImageIO
import struct LUTKit.LUTLibrary
import Photos
import SensorEngine
import SwiftUI
import UIKit

// RFTOP1019A: Dual Aspect preview configuration handling moved out of CameraCaptureController.swift unchanged.
extension CameraCaptureController {
    func updateDualAspectPreviewConfiguration(_ configuration: DualAspectPreviewConfiguration) {
        if isCameraUIOnly {
            dualAspectPreviewConfiguration = configuration
            return
        }
        let currentConfiguration = dualAspectPreviewConfiguration
        let graphConfigurationChanged = configuration.lensConfiguration
                != dualAspectPreviewConfiguration.lensConfiguration
            || configuration.verticalResolution != dualAspectPreviewConfiguration.verticalResolution
            || configuration.horizontalResolution != dualAspectPreviewConfiguration.horizontalResolution
            || configuration.verticalFrameRate != dualAspectPreviewConfiguration.verticalFrameRate
            || configuration.horizontalFrameRate != dualAspectPreviewConfiguration.horizontalFrameRate
        let presentationConfigurationChanged = configuration.sourceFraming
                != currentConfiguration.sourceFraming
            || configuration.verticalMirror != currentConfiguration.verticalMirror
            || configuration.horizontalMirror != currentConfiguration.horizontalMirror
            || configuration.verticalOrientation != currentConfiguration.verticalOrientation
            || configuration.horizontalOrientation != currentConfiguration.horizontalOrientation
        guard !dualAspectConfigurationMutationBlocked
                || (!graphConfigurationChanged && !presentationConfigurationChanged) else {
            return
        }
        dualAspectPreviewConfiguration = configuration
        let previousPresentation = dualAspectPresentationTask
        dualAspectPresentationTask = Task { [weak self] in
            await previousPresentation?.value
            guard let self, dualAspectPreviewConfiguration == configuration else { return }
            await dualAspectLensService.setPanePresentation(
                verticalMirror: configuration.verticalMirror,
                horizontalMirror: configuration.horizontalMirror,
                verticalOrientation: configuration.verticalOrientation,
                horizontalOrientation: configuration.horizontalOrientation
            )
        }
        if graphConfigurationChanged {
            refreshDualAspectLensSupport()
            if settings.mode == .dualAspect, !isRecording {
                var captureSettings = settings
                if configuration.lensConfiguration.sourcePolicy == .sharedSensorCrop,
                   let sharedLensID = configuration.lensConfiguration.verticalLensID {
                    captureSettings.lensID = sharedLensID
                    captureSettings.videoResolution = sharedDualAspectSourceResolution(configuration)
                    captureSettings.frameRate = max(
                        configuration.verticalFrameRate,
                        configuration.horizontalFrameRate
                    )
                    captureSettings.mirrorFrontCamera = false
                    captureSettings.position = capability.lenses
                        .first(where: { $0.id == sharedLensID })
                        .map { $0.position == .front ? .front : .back }
                        ?? captureSettings.position
                }
                applySettings(captureSettings, requiresReconfiguration: true)
            }
        }
    }

    func setDualAspectLens(_ lensID: String, pane: DualAspectPreviewPane) {
        guard !dualAspectConfigurationMutationBlocked else { return }
        guard dualAspectLensOptions.contains(where: { $0.id == lensID }) else { return }
        var configuration = dualAspectPreviewConfiguration
        switch pane {
        case .vertical:
            configuration.lensConfiguration.verticalLensID = lensID
            configuration.verticalMirror = dualAspectLensIsFront(lensID)
        case .horizontal:
            configuration.lensConfiguration.horizontalLensID = lensID
            configuration.horizontalMirror = dualAspectLensIsFront(lensID)
        }
        configuration.lensConfiguration.sourcePolicy =
            configuration.lensConfiguration.verticalLensID == configuration.lensConfiguration.horizontalLensID
                ? .sharedSensorCrop : .independentSensors
        reconcileDualAspectFormat(for: pane, configuration: &configuration)
        if configuration.lensConfiguration.sourcePolicy == .sharedSensorCrop {
            reconcileDualAspectFormat(for: .vertical, configuration: &configuration)
            reconcileDualAspectFormat(for: .horizontal, configuration: &configuration)
        }
        if hasActiveCaptureSession { pendingMultiCameraRestore = (settings, dualAspectPreviewConfiguration) }
        updateDualAspectPreviewConfiguration(configuration)
    }

    func setDualAspectSourcePolicy(_ sourcePolicy: DualAspectSourcePolicy) {
        guard !dualAspectConfigurationMutationBlocked else { return }
        var configuration = dualAspectPreviewConfiguration
        configuration.lensConfiguration.sourcePolicy = sourcePolicy
        if sourcePolicy == .sharedSensorCrop,
           let lensID = configuration.lensConfiguration.verticalLensID {
            configuration.lensConfiguration.horizontalLensID = lensID
        } else if sourcePolicy == .independentSensors,
                  configuration.lensConfiguration.verticalLensID
                    == configuration.lensConfiguration.horizontalLensID {
            let replacement = dualAspectLensOptions.first {
                $0.id != configuration.lensConfiguration.verticalLensID
            }?.id
            configuration.lensConfiguration.horizontalLensID = replacement
        }
        reconcileDualAspectFormat(for: .vertical, configuration: &configuration)
        reconcileDualAspectFormat(for: .horizontal, configuration: &configuration)
        updateDualAspectPreviewConfiguration(configuration)
    }

    func setDualAspectMirror(_ mirrored: Bool, pane: DualAspectPreviewPane) {
        guard !dualAspectConfigurationMutationBlocked else { return }
        var configuration = dualAspectPreviewConfiguration
        switch pane {
        case .vertical: configuration.verticalMirror = mirrored
        case .horizontal: configuration.horizontalMirror = mirrored
        }
        updateDualAspectPreviewConfiguration(configuration)
    }

    func setDualAspectOrientation(
        _ orientation: CameraPhysicalOrientation,
        pane: DualAspectPreviewPane
    ) {
        guard !dualAspectConfigurationMutationBlocked else { return }
        var configuration = dualAspectPreviewConfiguration
        switch pane {
        case .vertical: configuration.verticalOrientation = orientation
        case .horizontal: configuration.horizontalOrientation = orientation
        }
        updateDualAspectPreviewConfiguration(configuration)
    }

    func setDualAspectResolution(
        _ resolution: CaptureVideoResolution,
        pane: DualAspectPreviewPane
    ) {
        guard !dualAspectConfigurationMutationBlocked else { return }
        var configuration = dualAspectPreviewConfiguration
        switch pane {
        case .vertical: configuration.verticalResolution = resolution
        case .horizontal: configuration.horizontalResolution = resolution
        }
        reconcileDualAspectFrameRate(for: pane, configuration: &configuration)
        updateDualAspectPreviewConfiguration(configuration)
    }

    func setDualAspectFrameRate(_ frameRate: Double, pane: DualAspectPreviewPane) {
        guard !dualAspectConfigurationMutationBlocked else { return }
        let resolution = dualAspectPreviewConfiguration.resolution(for: pane)
        guard dualAspectVideoOptions(for: pane).contains(where: {
            $0.resolution == resolution && $0.frameRate == frameRate
        }) else {
            return
        }
        var configuration = dualAspectPreviewConfiguration
        switch pane {
        case .vertical: configuration.verticalFrameRate = frameRate
        case .horizontal: configuration.horizontalFrameRate = frameRate
        }
        updateDualAspectPreviewConfiguration(configuration)
    }

    func dualAspectVideoOptions(for pane: DualAspectPreviewPane) -> [DualCaptureVideoOption] {
        dualAspectVideoOptions(for: pane, configuration: dualAspectPreviewConfiguration)
    }

    func dualAspectVideoOptions(
        for pane: DualAspectPreviewPane,
        configuration: DualAspectPreviewConfiguration
    ) -> [DualCaptureVideoOption] {
        let lensID = pane == .vertical
            ? configuration.lensConfiguration.verticalLensID
            : configuration.lensConfiguration.horizontalLensID
        guard let lensID else { return [] }
        let requiresMultiCamFormat = configuration.lensConfiguration.sourcePolicy == .independentSensors
        var formats: [MultiCameraSensorVideoFormat] = []
        var outputResolutionsByFormatID: [String: [MultiCameraCaptureResolution]] = [:]
        for (deviceOrder, format) in capability.formats.enumerated() {
            guard format.deviceID == lensID,
                  !requiresMultiCamFormat || format.supportsMultiCam else { continue }
            let sourceResolution = CaptureVideoResolution(width: format.width, height: format.height)
            let crop = sourceResolution.maximumAspectCrop(
                portrait: pane == .vertical,
                deviceOrientation: physicalDeviceOrientation
            )
            let outputResolutions = CaptureVideoResolution.sortedUnique(
                ([crop] + [CaptureVideoResolution.uhd4K, .hd1080, .hd720].filter {
                    max($0.width, $0.height) <= max(crop.width, crop.height)
                        && min($0.width, $0.height) <= min(crop.width, crop.height)
                }).filter(\.atLeastHD1080)
            )
            formats.append(MultiCameraSensorVideoFormat(
                id: format.id,
                width: format.width,
                height: format.height,
                frameRateRanges: [SensorFrameRateRange(
                    minimum: format.minimumFrameRate,
                    maximum: format.maximumFrameRate
                )],
                isBinned: false,
                deviceOrder: deviceOrder
            ))
            outputResolutionsByFormatID[format.id] = outputResolutions.map {
                MultiCameraCaptureResolution(width: $0.width, height: $0.height)
            }
        }
        return MultiCameraVideoFormatPolicy.dualAspectVideoOptions(
            for: formats,
            outputResolutionsByFormatID: outputResolutionsByFormatID
        ).map {
            DualCaptureVideoOption(
                resolution: CaptureVideoResolution(width: $0.resolution.width, height: $0.resolution.height),
                frameRate: $0.frameRate,
                width: $0.width,
                height: $0.height
            )
        }
    }

    func sharedDualAspectSourceResolution(_ configuration: DualAspectPreviewConfiguration) -> CaptureVideoResolution {
        Self.sharedDualAspectSourceResolution(
            configuration: configuration,
            formats: capability.formats,
            physicalOrientation: physicalDeviceOrientation
        )
    }

    nonisolated static func sharedDualAspectSourceResolution(
        configuration: DualAspectPreviewConfiguration,
        formats: [CameraFormat],
        physicalOrientation: CameraPhysicalOrientation
    ) -> CaptureVideoResolution {
        guard let lensID = configuration.lensConfiguration.verticalLensID else {
            return .automatic
        }
        let candidates = formats.filter { $0.deviceID == lensID }.map { format in
            let source = CaptureVideoResolution(width: format.width, height: format.height)
            let verticalCrop = source.maximumAspectCrop(
                    portrait: true,
                    deviceOrientation: physicalOrientation
                )
            let horizontalCrop = source.maximumAspectCrop(
                    portrait: false,
                    deviceOrientation: physicalOrientation
                )
            return DualAspectSharedSensorCandidate(
                sourceResolution: MultiCameraCaptureResolution(width: source.width, height: source.height),
                verticalCropResolution: MultiCameraCaptureResolution(
                    width: verticalCrop.width,
                    height: verticalCrop.height
                ),
                horizontalCropResolution: MultiCameraCaptureResolution(
                    width: horizontalCrop.width,
                    height: horizontalCrop.height
                ),
                maximumFrameRate: format.maximumFrameRate
            )
        }
        let selected = DualAspectSharedSensorResolutionPolicy.selectSourceResolution(
            candidates: candidates,
            requestedVerticalResolution: MultiCameraCaptureResolution(
                width: configuration.verticalResolution.width,
                height: configuration.verticalResolution.height
            ),
            requestedHorizontalResolution: MultiCameraCaptureResolution(
                width: configuration.horizontalResolution.width,
                height: configuration.horizontalResolution.height
            ),
            verticalFrameRate: configuration.verticalFrameRate,
            horizontalFrameRate: configuration.horizontalFrameRate
        )
        return CaptureVideoResolution(width: selected.width, height: selected.height)
    }

    func reconcileDualAspectFormat(
        for pane: DualAspectPreviewPane,
        configuration: inout DualAspectPreviewConfiguration
    ) {
        let options = dualAspectVideoOptions(for: pane, configuration: configuration)
        guard !options.isEmpty else { return }
        let currentResolution = configuration.resolution(for: pane)
        if !options.contains(where: { $0.resolution == currentResolution }) {
            let replacement = options.max {
                $0.resolution.pixelCount < $1.resolution.pixelCount
            }?.resolution
                ?? .hd1080
            switch pane {
            case .vertical: configuration.verticalResolution = replacement
            case .horizontal: configuration.horizontalResolution = replacement
            }
        }
        reconcileDualAspectFrameRate(for: pane, configuration: &configuration)
    }

    func reconcileDualAspectFrameRate(
        for pane: DualAspectPreviewPane,
        configuration: inout DualAspectPreviewConfiguration
    ) {
        let resolution = configuration.resolution(for: pane)
        let rates = dualAspectVideoOptions(for: pane, configuration: configuration)
            .filter { $0.resolution == resolution }
            .map(\.frameRate)
        guard !rates.isEmpty, !rates.contains(configuration.frameRate(for: pane)) else { return }
        let replacement = rates.max() ?? 30
        switch pane {
        case .vertical: configuration.verticalFrameRate = replacement
        case .horizontal: configuration.horizontalFrameRate = replacement
        }
    }

    func refreshDualAspectLensSupport() {
        let configuration = dualAspectPreviewConfiguration.lensConfiguration
        let sourcePolicy = configuration.sourcePolicy
        Task { [weak self] in
            guard let self else { return }
            let report = await dualAspectLensService.supportReport(
                verticalLensID: configuration.verticalLensID,
                horizontalLensID: configuration.horizontalLensID,
                sourcePolicy: sourcePolicy
            )
            // A slower earlier request must not overwrite the newer lens choice.
            guard dualAspectPreviewConfiguration.lensConfiguration == configuration else { return }
            dualAspectLensSupport = report
        }
    }

    func ensureDualAspectLensSelection(from capability: CaptureCapability) {
        guard settings.mode == .dualAspect else { return }
        let options = capability.lenses.filter {
            !$0.isVirtualDevice
                && [.wide, .ultraWide, .telephoto, .trueDepth].contains($0.kind)
        }.sorted {
            if $0.position != $1.position { return $0.position == .back }
            return $0.localizedName < $1.localizedName
        }
        guard !options.isEmpty else { return }
        var configuration = dualAspectPreviewConfiguration
        if !configuration.lensConfiguration.hasLensSelection {
            let primary = options.first(where: { $0.position == .back }) ?? options[0]
            let secondary = configuration.lensConfiguration.sourcePolicy == .independentSensors
                ? options.first(where: { $0.id != primary.id })?.id ?? primary.id
                : primary.id
            configuration.lensConfiguration = DualAspectLensConfiguration(
                verticalLensID: primary.id,
                horizontalLensID: secondary,
                sourcePolicy: configuration.lensConfiguration.sourcePolicy
            )
        } else if configuration.lensConfiguration.sourcePolicy == .sharedSensorCrop,
                  configuration.lensConfiguration.verticalLensID
                    != configuration.lensConfiguration.horizontalLensID {
            configuration.lensConfiguration.horizontalLensID = configuration.lensConfiguration.verticalLensID
        }
        reconcileDualAspectFormat(for: .vertical, configuration: &configuration)
        reconcileDualAspectFormat(for: .horizontal, configuration: &configuration)
        if !configuration.frontMirrorDefaulted {
            configuration.verticalMirror = dualAspectLensIsFront(
                configuration.lensConfiguration.verticalLensID, in: capability
            )
            configuration.horizontalMirror = dualAspectLensIsFront(
                configuration.lensConfiguration.horizontalLensID, in: capability
            )
            configuration.frontMirrorDefaulted = true
        }
        if configuration != dualAspectPreviewConfiguration {
            dualAspectPreviewConfiguration = configuration
        }
    }

    /// FRMIR1108: the front camera is mirrored on screen and in the saved file unless the user turns it off.
    func dualAspectLensIsFront(_ lensID: String?, in capability: CaptureCapability? = nil) -> Bool {
        guard let lensID else { return false }
        return (capability ?? self.capability).lenses.first(where: { $0.id == lensID })?.position == .front
    }

    func setDualActivePane(_ pane: MultiCamPreviewPane) {
        activeDualPane = pane
    }

    func dualAspectPaneRotation(for pane: DualAspectPreviewPane) -> CameraSensorRotation {
        let slot: MultiCamPreviewPane = pane == .vertical ? .front : .back
        if let saved = dualPaneRotations[slot] { return saved }
        let orientation = dualAspectPreviewConfiguration.orientation(for: pane)
        if orientation == CameraSensorRotation.zero.dualAspectPhysicalOrientation(for: pane) { return .automatic }
        return CameraSensorRotation.allCases.first {
            $0.dualAspectPhysicalOrientation(for: pane) == orientation
        } ?? .automatic
    }

    func setDualAspectPaneRotation(_ rotation: CameraSensorRotation, pane: DualAspectPreviewPane) {
        guard !dualAspectConfigurationMutationBlocked else { return }
        let slot: MultiCamPreviewPane = pane == .vertical ? .front : .back
        dualPaneRotations[slot] = rotation
        UserDefaults.standard.set(rotation.rawValue, forKey: "camera.multicam.rotation.\(slot.rawValue)")
        let orientation = (rotation == .automatic ? CameraSensorRotation.zero : rotation)
            .dualAspectPhysicalOrientation(for: pane)!
        setDualAspectOrientation(orientation, pane: pane)
    }

    func dualPaneOutputSize(for pane: MultiCamPreviewPane) -> CGSize {
        let side: DualCaptureCameraSide = pane == .front ? .front : .back
        let resolution = appliedDualVideoConfiguration?.applied.resolution(for: side)
            ?? (pane == .front ? settings.dualFrontVideoResolution : settings.dualBackVideoResolution)
        let resolved = resolution.isAutomatic ? CaptureVideoResolution.uhd4K : resolution
        return CGSize(width: resolved.width, height: resolved.height)
    }

    func dualAppliedStatus(for pane: MultiCamPreviewPane) -> String? {
        if let multiCameraConfigurationNotice { return multiCameraConfigurationNotice }
        guard let applied = appliedDualVideoConfiguration else { return nil }
        let side: DualCaptureCameraSide = pane == .front ? .front : .back
        let resolution = applied.applied.resolution(for: side)
        let fps = applied.applied.frameRate(for: side)
        let format = "Applied: \(resolution.width) × \(resolution.height) · \(Int(fps)) FPS"
        return applied.didFallback ? format + "\nLimited by the active camera combination or available resources." : format
    }

    func dualAspectAppliedStatus(for pane: DualAspectPreviewPane) -> String? {
        let configuration = isRecording
            ? (recordingDualAspectConfiguration ?? dualAspectPreviewConfiguration)
            : dualAspectPreviewConfiguration
        guard configuration.lensConfiguration.sourcePolicy == .sharedSensorCrop else {
            return nil
        }
        let applied = isRecording
            ? (recordingDualAspectAppliedConfiguration ?? dualAspectLensSupport.appliedConfiguration)
            : dualAspectLensSupport.appliedConfiguration
        guard let applied else { return nil }
        let resolution = pane == .vertical
            ? applied.appliedVerticalResolution
            : applied.appliedHorizontalResolution
        guard let resolution else { return nil }
        let sourceResolution = (applied.verticalFormatID ?? applied.horizontalFormatID)
            .flatMap { formatID in
                capability.formats.first(where: { $0.id == formatID })
            }
            .map { CaptureVideoResolution(width: $0.width, height: $0.height) }
            ?? capability.activeVideoResolution
            ?? resolution
        let sourceOrientation = recordingPhysicalOrientation ?? appliedPhysicalDeviceOrientation
        let sourceIsPortrait = sourceOrientation == .portrait || sourceOrientation == .portraitUpsideDown
        let sourceSize = CGSize(width: sourceIsPortrait ? min(sourceResolution.width, sourceResolution.height) : max(sourceResolution.width, sourceResolution.height),
                                height: sourceIsPortrait ? max(sourceResolution.width, sourceResolution.height) : min(sourceResolution.width, sourceResolution.height))
        let requested = DualAspectVideoProcessor.outputDescriptor(resolution: configuration.resolution(for: pane), portrait: pane == .vertical)
        let crop = DualAspectVideoProcessor.framedCropRect(source: CGRect(origin: .zero, size: sourceSize),
            targetRatio: requested.ratio, center: pane == .vertical ? configuration.verticalCenter.point : configuration.horizontalCenter.point,
            framing: configuration.sourceFraming)
        let file = DualAspectVideoProcessor.outputSize(crop: crop, preferred: requested.size, maximum: sourceSize,
            preserveRequestedSize: configuration.sourceFraming == .fullView)
        let image = AVMakeRect(aspectRatio: crop.size, insideRect: CGRect(origin: .zero, size: file)).size
        let role = configuration.sourceFraming == .fullView ? "Full" : (pane == .horizontal ? "Landscape" : "Crop")
        return "\(configuration.sourceFraming.title) · \(role)\nFile: \(Int(file.width)) × \(Int(file.height)) · Image: \(Int(image.width)) × \(Int(image.height))"

    }

    var dualAspectRecordingRotationDegrees: Double? {
        guard isRecording,
              recordingDualAspectConfiguration?.lensConfiguration.sourcePolicy == .sharedSensorCrop,
              let startPhysicalOrientation = recordingPhysicalOrientation else {
            return nil
        }
        return DualAspectRecordingRotation.presentationDegrees(
            paneOrientation: .portrait,
            defaultPaneOrientation: .portrait,
            startPhysicalOrientation: startPhysicalOrientation,
            currentPhysicalOrientation: physicalDeviceOrientation
        )
    }

    func setDualSensor(_ lensID: String, pane: MultiCamPreviewPane) {
        // RELQA1121: a sensor picked while the camera is busy is applied when it is free (`applySettings` defers it).
        guard !isRecording else { return }
        var updated = settings
        if pane == .front { updated.dualFrontLensID = lensID }
        else { updated.dualBackLensID = lensID }
        dualSensorSelectionGeneration &+= 1
        let generation = dualSensorSelectionGeneration
        Task { [weak self] in
            guard let self else { return }
            if !LaunchArguments.has(.cameraDemo) {
                let report = await multiCamService.capabilityReport(
                    frontDeviceID: updated.dualFrontLensID, backDeviceID: updated.dualBackLensID
                )
                guard generation == dualSensorSelectionGeneration, !isRecording else { return }
                guard report.isSupported else {
                    publishError(CaptureError.unsupported(report.reason ?? "This camera combination is not supported."))
                    return
                }
            }
            guard generation == dualSensorSelectionGeneration, !isRecording else { return }
            if hasActiveCaptureSession { pendingMultiCameraRestore = (settings, dualAspectPreviewConfiguration) }
            multiCameraConfigurationNotice = nil
            applySettings(updated)
        }
    }

    func dualAspectSensorRole(for pane: DualAspectPreviewPane) -> MultiCameraRole {
        let lensID = pane == .vertical
            ? dualAspectPreviewConfiguration.lensConfiguration.verticalLensID
            : dualAspectPreviewConfiguration.lensConfiguration.horizontalLensID
        let position = capability.lenses.first(where: { $0.id == lensID })?.position ?? .back
        return sensorRole(for: position, lensID: lensID)
    }
}
