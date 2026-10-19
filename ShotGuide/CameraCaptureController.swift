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
import CameraHardwareKit
import CameraInteractionKit
import CameraMediaProcessing
import CameraPreviewKit
import CameraSessionRuntime
import SingleCameraModeRuntime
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
import CameraModesKit
import CameraUI
import CameraContracts
import DeviceHealthKit
import MultiCameraModes
import MultiCameraModeRuntime
import Combine
import LUTKit
import VideoModes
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

enum CameraAccessState: Equatable {
    case checking
    case ready
    case restricted
    case denied
    case unavailable
}

enum ActiveCaptureGraph: String, Equatable, Hashable, Sendable {
    case none
    case single
    case multiCam
    case dualAspect
    case multiPhoto
}

enum MultiPhotoWorkStage: Equatable, Sendable {
    case capturing
    case processing
    case saving
}

struct MultiPhotoWorkProgress: Equatable, Sendable {
    let stage: MultiPhotoWorkStage
    let completed: Int
    let total: Int

    var fraction: Double {
        guard total > 0 else { return 0 }
        return min(max(Double(completed) / Double(total), 0), 1)
    }
}

struct MultiPhotoProcessingIdentity: Equatable, Sendable {
    let lifecycleGeneration: Int
    let sequence: UInt64
}

typealias CameraResourceHealthLevel = DeviceHealthKit.CameraResourceHealthLevel
typealias CameraResourceHealth = DeviceHealthKit.CameraResourceHealth

struct CameraResourcePressureToken: Equatable, Sendable {
    let lifecycleGeneration: Int
    let recordingEpoch: UInt64

    func matches(lifecycleGeneration: Int, recordingEpoch: UInt64) -> Bool {
        self.lifecycleGeneration == lifecycleGeneration && self.recordingEpoch == recordingEpoch
    }
}

struct CameraResourceHistorySample: Equatable, Sendable {
    let timestamp: Date
    let health: CameraResourceHealth
}

struct CameraLaunchRecoveryState: Equatable {
    let settings: ShotGuideCaptureSettings
    let pendingSettings: ShotGuideCaptureSettings?
    let recoveredFromUncleanLaunch: Bool
}

enum CameraReliabilitySoakProfile: String, CaseIterable {
    case fhd30
    case fhd60
    case uhd4K30 = "4k30"

    var resolution: CaptureVideoResolution {
        switch self {
        case .fhd30, .fhd60: .hd1080
        case .uhd4K30: .uhd4K
        }
    }

    var frameRate: Double {
        switch self {
        case .fhd30, .uhd4K30: 30
        case .fhd60: 60
        }
    }

    var accessibilityValue: String {
        let stream = "\(resolution.rawValue)@\(Int(frameRate))"
        return "front=\(stream);back=\(stream)"
    }

    static func requested(arguments: [String]) -> CameraReliabilitySoakProfile? {
        guard arguments.contains("-ShotGuideUITestSoak"),
              let optionIndex = arguments.firstIndex(of: "-ShotGuideUITestSoakProfile"),
              arguments.indices.contains(optionIndex + 1) else { return nil }
        return CameraReliabilitySoakProfile(rawValue: arguments[optionIndex + 1])
    }

    func apply(to settings: inout ShotGuideCaptureSettings) {
        settings.videoResolution = resolution
        settings.frameRate = frameRate
        settings.dualFrontVideoResolution = resolution
        settings.dualFrontFrameRate = frameRate
        settings.dualBackVideoResolution = resolution
        settings.dualBackFrameRate = frameRate
        settings.videoPerformancePolicy = .resolutionAndFrameRatePriority
        settings.videoEncodingQuality = .high
        settings.dualEncoderTopology = .automatic
        settings.hdrEnabled = false
    }
}

struct CameraLaunchJournal {
    // The legacy active flag covered the whole foreground lifetime, so a
    // normal force-quit was indistinguishable from a failed cold start.
    private static let activeKey = "camera.launch.startPending"
    private static let recoveryModeKey = "camera.launch.recovery.mode"
    private static let recoveryPositionKey = "camera.launch.recovery.position"
    private static let recoveryLensKey = "camera.launch.recovery.lens"
    private static let recoveryLivePhotoKey = "camera.launch.recovery.livePhoto"

    static func recoveryState(
        loadedSettings: ShotGuideCaptureSettings,
        defaults: UserDefaults = .standard,
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> CameraLaunchRecoveryState {
        // PERF1011A1: diagnostic launches must neither consume nor create the
        // user's recovery journal, including interrupted background startups.
        guard CameraCaptureController.shouldPersistCapturePreferences(arguments: arguments) else {
            return CameraLaunchRecoveryState(
                settings: loadedSettings,
                pendingSettings: nil,
                recoveredFromUncleanLaunch: false
            )
        }
        let wasUnclean = defaults.bool(forKey: activeKey)
        let pendingMode = defaults.string(forKey: recoveryModeKey).flatMap(CameraMode.init(rawValue:))
        var pendingSettings: ShotGuideCaptureSettings?

        if wasUnclean, pendingMode == nil {
            pendingSettings = loadedSettings
            persistPending(loadedSettings, defaults: defaults)
        } else if let pendingMode {
            var restored = loadedSettings
            restored.mode = pendingMode
            if let rawPosition = defaults.string(forKey: recoveryPositionKey),
               let position = CameraLensPosition(rawValue: rawPosition) {
                restored.position = position
            }
            restored.lensID = defaults.string(forKey: recoveryLensKey)
            restored.livePhotoEnabled = defaults.bool(forKey: recoveryLivePhotoKey)
            pendingSettings = restored
        }

        guard let pendingSettings else {
            return CameraLaunchRecoveryState(
                settings: loadedSettings,
                pendingSettings: nil,
                recoveredFromUncleanLaunch: false
            )
        }

        var safe = loadedSettings
        safe.mode = .photo
        safe.position = .back
        safe.lensID = nil
        safe.livePhotoEnabled = false
        return CameraLaunchRecoveryState(
            settings: safe,
            pendingSettings: pendingSettings,
            recoveredFromUncleanLaunch: wasUnclean
        )
    }

    static func markActive(
        defaults: UserDefaults = .standard,
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) {
        guard CameraCaptureController.shouldPersistCapturePreferences(arguments: arguments) else { return }
        defaults.set(true, forKey: activeKey)
    }

    static func markClean(
        defaults: UserDefaults = .standard,
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) {
        guard CameraCaptureController.shouldPersistCapturePreferences(arguments: arguments) else { return }
        defaults.set(false, forKey: activeKey)
    }

    static func clearRecovery(
        defaults: UserDefaults = .standard,
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) {
        guard CameraCaptureController.shouldPersistCapturePreferences(arguments: arguments) else { return }
        defaults.removeObject(forKey: recoveryModeKey)
        defaults.removeObject(forKey: recoveryPositionKey)
        defaults.removeObject(forKey: recoveryLensKey)
        defaults.removeObject(forKey: recoveryLivePhotoKey)
    }

    private static func persistPending(_ settings: ShotGuideCaptureSettings, defaults: UserDefaults) {
        defaults.set(settings.mode.rawValue, forKey: recoveryModeKey)
        defaults.set(settings.position.rawValue, forKey: recoveryPositionKey)
        if let lensID = settings.lensID {
            defaults.set(lensID, forKey: recoveryLensKey)
        } else {
            defaults.removeObject(forKey: recoveryLensKey)
        }
        defaults.set(settings.livePhotoEnabled, forKey: recoveryLivePhotoKey)
    }
}

enum DualCapturePhotoArtifactKind: String, Codable, Sendable {
    case video
    case audio
}

struct PendingDualAspectProcessingPlan: Codable, Equatable, Sendable {
    let sourceURL: URL
    let configuration: DualAspectPreviewConfiguration
    let rotationTimeline: DualAspectRecordingRotationTimeline?
    let commonEpoch: UInt64
    let appliedConfiguration: DualAspectCaptureReadback?
    let lutIdentifier: String?
    let lutIntensity: Double
    let outputStoragePolicy: CaptureOutputStoragePolicy

    init(
        sourceURL: URL,
        configuration: DualAspectPreviewConfiguration,
        rotationTimeline: DualAspectRecordingRotationTimeline?,
        commonEpoch: UInt64,
        appliedConfiguration: DualAspectCaptureReadback?,
        lutIdentifier: String?,
        lutIntensity: Double,
        outputStoragePolicy: CaptureOutputStoragePolicy
    ) {
        self.sourceURL = sourceURL
        self.configuration = configuration
        self.rotationTimeline = rotationTimeline
        self.commonEpoch = commonEpoch
        self.appliedConfiguration = appliedConfiguration
        self.lutIdentifier = lutIdentifier
        self.lutIntensity = min(max(lutIntensity.isFinite ? lutIntensity : 0, 0), 1)
        self.outputStoragePolicy = outputStoragePolicy
    }
}

struct PendingDualCapturePhotoSave: Codable, Sendable {
    let videoURLs: [URL]
    let audioURLs: [URL]
    let metadataSnapshot: CaptureMetadataSnapshot?
    let audioRenderPlan: DualCaptureAudioRenderPlan?
    let dualAspectProcessingPlan: PendingDualAspectProcessingPlan?
    let dualAspectProcessingDirectory: URL?
    let videoIdentifiers: [String: String]
    let audioIdentifiers: [String: String]
    let failures: [String: String]

    init(
        videoURLs: [URL],
        audioURLs: [URL] = [],
        metadataSnapshot: CaptureMetadataSnapshot?,
        audioRenderPlan: DualCaptureAudioRenderPlan? = nil,
        dualAspectProcessingPlan: PendingDualAspectProcessingPlan? = nil,
        dualAspectProcessingDirectory: URL? = nil,
        videoIdentifiers: [String: String] = [:],
        audioIdentifiers: [String: String] = [:],
        failures: [String: String] = [:]
    ) {
        let uniqueVideoURLs = Self.unique(videoURLs)
        let uniqueAudioURLs = Self.unique(audioURLs)
        let videoPaths = Set(uniqueVideoURLs.map(\.path))
        let audioPaths = Set(uniqueAudioURLs.map(\.path))
        self.videoURLs = uniqueVideoURLs
        self.audioURLs = uniqueAudioURLs
        self.metadataSnapshot = metadataSnapshot
        self.audioRenderPlan = audioRenderPlan
        self.dualAspectProcessingPlan = dualAspectProcessingPlan
        self.dualAspectProcessingDirectory = dualAspectProcessingDirectory
        self.videoIdentifiers = videoIdentifiers.filter { videoPaths.contains($0.key) }
        self.audioIdentifiers = audioIdentifiers.filter { audioPaths.contains($0.key) }
        self.failures = failures
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            videoURLs: try values.decode([URL].self, forKey: .videoURLs),
            audioURLs: try values.decodeIfPresent([URL].self, forKey: .audioURLs) ?? [],
            metadataSnapshot: try values.decodeIfPresent(
                CaptureMetadataSnapshot.self,
                forKey: .metadataSnapshot
            ),
            audioRenderPlan: try values.decodeIfPresent(
                DualCaptureAudioRenderPlan.self,
                forKey: .audioRenderPlan
            ),
            dualAspectProcessingPlan: try values.decodeIfPresent(
                PendingDualAspectProcessingPlan.self,
                forKey: .dualAspectProcessingPlan
            ),
            dualAspectProcessingDirectory: try values.decodeIfPresent(
                URL.self,
                forKey: .dualAspectProcessingDirectory
            ),
            videoIdentifiers: try values.decodeIfPresent(
                [String: String].self,
                forKey: .videoIdentifiers
            ) ?? [:],
            audioIdentifiers: try values.decodeIfPresent(
                [String: String].self,
                forKey: .audioIdentifiers
            ) ?? [:],
            failures: try values.decodeIfPresent(
                [String: String].self,
                forKey: .failures
            ) ?? [:]
        )
    }

    var pendingVideoURLs: [URL] {
        videoURLs.filter {
            $0.path != dualAspectProcessingPlan?.sourceURL.path
                && videoIdentifiers[$0.path] == nil
        }
    }

    var pendingAudioURLs: [URL] {
        audioURLs.filter { audioIdentifiers[$0.path] == nil }
    }

    var isComplete: Bool {
        audioRenderPlan == nil
            && dualAspectProcessingPlan == nil
            && pendingVideoURLs.isEmpty
            && pendingAudioURLs.isEmpty
    }

    func updatingRenderedAudio(
        videoURLs renderedVideoURLs: [URL],
        audioURLs renderedAudioURLs: [URL],
        remainingPlan: DualCaptureAudioRenderPlan?,
        renderFailures: [String: String]
    ) -> PendingDualCapturePhotoSave {
        var updatedFailures = failures.filter { !$0.key.hasPrefix("render:") }
        for (key, value) in renderFailures {
            updatedFailures["render:\(key)"] = value
        }
        return PendingDualCapturePhotoSave(
            videoURLs: videoURLs + renderedVideoURLs,
            audioURLs: audioURLs + renderedAudioURLs,
            metadataSnapshot: metadataSnapshot,
            audioRenderPlan: remainingPlan,
            dualAspectProcessingPlan: dualAspectProcessingPlan,
            dualAspectProcessingDirectory: dualAspectProcessingDirectory,
            videoIdentifiers: videoIdentifiers,
            audioIdentifiers: audioIdentifiers,
            failures: updatedFailures
        )
    }

    func recording(
        identifier: String,
        for url: URL,
        kind: DualCapturePhotoArtifactKind
    ) -> PendingDualCapturePhotoSave {
        var videos = videoIdentifiers
        var audio = audioIdentifiers
        switch kind {
        case .video: videos[url.path] = identifier
        case .audio: audio[url.path] = identifier
        }
        var updatedFailures = failures
        updatedFailures.removeValue(forKey: "\(kind.rawValue):\(url.lastPathComponent)")
        return PendingDualCapturePhotoSave(
            videoURLs: videoURLs,
            audioURLs: audioURLs,
            metadataSnapshot: metadataSnapshot,
            audioRenderPlan: audioRenderPlan,
            dualAspectProcessingPlan: dualAspectProcessingPlan,
            dualAspectProcessingDirectory: dualAspectProcessingDirectory,
            videoIdentifiers: videos,
            audioIdentifiers: audio,
            failures: updatedFailures
        )
    }

    func recording(
        error: String,
        for url: URL,
        kind: DualCapturePhotoArtifactKind
    ) -> PendingDualCapturePhotoSave {
        var updatedFailures = failures
        updatedFailures["\(kind.rawValue):\(url.lastPathComponent)"] = error
        return PendingDualCapturePhotoSave(
            videoURLs: videoURLs,
            audioURLs: audioURLs,
            metadataSnapshot: metadataSnapshot,
            audioRenderPlan: audioRenderPlan,
            dualAspectProcessingPlan: dualAspectProcessingPlan,
            dualAspectProcessingDirectory: dualAspectProcessingDirectory,
            videoIdentifiers: videoIdentifiers,
            audioIdentifiers: audioIdentifiers,
            failures: updatedFailures
        )
    }

    func replacingDualAspectProcessing(
        with videoURLs: [URL],
        processingDirectory: URL?,
        failures: [String: String]
    ) -> PendingDualCapturePhotoSave {
        let sourcePath = dualAspectProcessingPlan?.sourceURL.path
        let retainedVideoURLs = self.videoURLs.filter { $0.path != sourcePath }
        var updatedFailures = self.failures
        updatedFailures.removeValue(forKey: "dualAspectProcessing")
        updatedFailures.removeValue(forKey: "dualAspectProcessing.lut")
        updatedFailures.merge(failures) { _, new in new }
        return PendingDualCapturePhotoSave(
            videoURLs: retainedVideoURLs + videoURLs,
            audioURLs: audioURLs,
            metadataSnapshot: metadataSnapshot,
            audioRenderPlan: audioRenderPlan,
            dualAspectProcessingPlan: nil,
            dualAspectProcessingDirectory: processingDirectory,
            videoIdentifiers: videoIdentifiers,
            audioIdentifiers: audioIdentifiers,
            failures: updatedFailures
        )
    }

    func recordingDualAspectProcessing(error: String) -> PendingDualCapturePhotoSave {
        var updatedFailures = failures
        updatedFailures["dualAspectProcessing"] = error
        return PendingDualCapturePhotoSave(
            videoURLs: videoURLs,
            audioURLs: audioURLs,
            metadataSnapshot: metadataSnapshot,
            audioRenderPlan: audioRenderPlan,
            dualAspectProcessingPlan: dualAspectProcessingPlan,
            dualAspectProcessingDirectory: dualAspectProcessingDirectory,
            videoIdentifiers: videoIdentifiers,
            audioIdentifiers: audioIdentifiers,
            failures: updatedFailures
        )
    }

    private static func unique(_ urls: [URL]) -> [URL] {
        var seen = Set<URL>()
        return urls.filter { seen.insert($0).inserted }
    }
}

private struct DualCapturePhotoSaveSummary {
    let videoIdentifiers: [String]
    let audioIdentifiers: [String]
    let failures: [String: String]
    let isComplete: Bool

    init(_ job: PendingDualCapturePhotoSave) {
        videoIdentifiers = job.videoURLs.compactMap { job.videoIdentifiers[$0.path] }
        audioIdentifiers = job.audioURLs.compactMap { job.audioIdentifiers[$0.path] }
        failures = job.failures
        isComplete = job.isComplete
    }
}

private struct PreviewFrameDeliveryPolicySignature: Equatable {
    let lifecycleGeneration: Int
    let sessionActive: Bool
    let mode: CameraMode
    let frameRate: Double
    let singleEnabled: Bool
    let singleCopyPolicy: CameraPreviewFrameCopyPolicy
    let multiCamEnabled: Bool
    let multiCamCopyPolicy: CameraPreviewFrameCopyPolicy
    let dualAspectIndependent: Bool
    let dualAspectCopyPolicy: CameraPreviewFrameCopyPolicy
    let singleResolution: CaptureVideoResolution
    let frontResolution: CaptureVideoResolution
    let backResolution: CaptureVideoResolution
    let maximumBufferCount: Int
}

struct SensorRAWReview {
    let image: UIImage
    let nativeWidth: Int
    let nativeHeight: Int
    let capturedAt: Date
}

/// Main-actor presentation model around the actor-isolated capture service.
/// Guide layers live only in SwiftUI and never enter this media pipeline.
@MainActor
@Observable
final class CameraCaptureController {
    nonisolated static func shouldPersistCapturePreferences(arguments: [String]) -> Bool {
        !arguments.contains("-ShotGuideUITestNoPreferencePersistence")
            && CameraReliabilitySoakProfile.requested(arguments: arguments) == nil
    }

    nonisolated static func shouldDeferMultiCamAudioOutputs(
        recordingMode: CameraMode,
        wantsPhotoLibrarySave: Bool,
        prioritizesDurableSave: Bool,
        usesPictureInPicture: Bool,
        reliabilitySoakRequested: Bool,
        deliveredAudioRouteCount: Int
    ) -> Bool {
        recordingMode == .dualCapture
            && wantsPhotoLibrarySave
            && !prioritizesDurableSave
            && !usesPictureInPicture
            && !reliabilitySoakRequested
            && deliveredAudioRouteCount > 0
    }

    nonisolated static func isCurrentMultiPhotoProcessing(
        _ identity: MultiPhotoProcessingIdentity,
        activeIdentity: MultiPhotoProcessingIdentity?,
        lifecycleGeneration: Int
    ) -> Bool {
        identity.lifecycleGeneration == lifecycleGeneration
            && activeIdentity == identity
    }

    nonisolated static func shouldRetainAudioWaveforms(
        duringModeTransition: Bool,
        targetMode: CameraMode,
        hasDisplayedWaveforms: Bool
    ) -> Bool {
        duringModeTransition
            && targetMode.requiresVideoRecording
            && targetMode != .timeLapse
            && hasDisplayedWaveforms
    }

    nonisolated static func audioWaveformsMatchVideoCamera(
        _ snapshots: [AudioWaveformSnapshot],
        position: CameraLensPosition
    ) -> Bool {
        let expectedRouteID = position == .front ? "single.front" : "single.back"
        return snapshots.allSatisfy { $0.routeID == expectedRouteID }
    }

    nonisolated static func dualAspectReadinessUsesIndependentDrivers(
        configuration: DualAspectLensConfiguration,
        support: DualAspectLensSupportReport
    ) -> Bool {
        configuration.usesIndependentLenses && support.isSupported
    }

    nonisolated static func dualAspectSharedSourceResolution(
        vertical: CaptureVideoResolution,
        horizontal: CaptureVideoResolution
    ) -> CaptureVideoResolution {
        vertical.pixelCount >= horizontal.pixelCount ? vertical : horizontal
    }

    nonisolated static func dualAspectSharedLensSupportReport(
        configuration: DualAspectPreviewConfiguration,
        capability: CaptureCapability,
        commonEpoch: UInt64?,
        physicalOrientation: CameraPhysicalOrientation = .portrait
    ) -> DualAspectLensSupportReport {
        let lensConfiguration = configuration.lensConfiguration
        guard let verticalLensID = lensConfiguration.verticalLensID,
              let horizontalLensID = lensConfiguration.horizontalLensID else {
            return .unavailable("세로·가로 렌즈를 각각 선택해야 합니다.")
        }
        let requestedSourceResolution = sharedDualAspectSourceResolution(
            configuration: configuration, formats: capability.formats,
            physicalOrientation: physicalOrientation
        )
        let appliedResolution = capability.activeVideoResolution
        func outputResolution(_ requested: CaptureVideoResolution, portrait: Bool) -> CaptureVideoResolution? {
            guard let appliedResolution else { return nil }
            let crop = appliedResolution.maximumAspectCrop(portrait: portrait, deviceOrientation: physicalOrientation)
            if requested.isAutomatic { return crop }
            return max(requested.width, requested.height) <= max(crop.width, crop.height)
                && min(requested.width, requested.height) <= min(crop.width, crop.height) ? requested : crop
        }
        let appliedFrameRate = capability.activeVideoFrameRate
        let lensSelectionIsShared = verticalLensID == horizontalLensID
        let activeLensMatchesSelection = lensSelectionIsShared
            && capability.activeVideoDeviceID == verticalLensID
        let formatID = appliedResolution.flatMap { resolution in
            capability.formats.first {
                $0.deviceID == capability.activeVideoDeviceID
                    && $0.width == resolution.width
                    && $0.height == resolution.height
            }?.id
        }
        var fallbackReasons: [String] = []
        if !lensSelectionIsShared {
            fallbackReasons.append(
                "shared source lens selection mismatch: vertical=\(verticalLensID), horizontal=\(horizontalLensID)"
            )
        } else if !activeLensMatchesSelection {
            fallbackReasons.append(
                "shared source lens fallback: requested=\(verticalLensID), applied=\(capability.activeVideoDeviceID ?? "none")"
            )
        }
        if let appliedResolution, !requestedSourceResolution.isAutomatic, appliedResolution != requestedSourceResolution {
            fallbackReasons.append(
                "shared source format fallback: requested=\(requestedSourceResolution.rawValue), applied=\(appliedResolution.rawValue)"
            )
        }
        let requestedFrameRate = max(
            configuration.verticalFrameRate,
            configuration.horizontalFrameRate
        )
        if let appliedFrameRate, requestedFrameRate > 0,
           abs(appliedFrameRate - requestedFrameRate) > 0.01 {
            fallbackReasons.append(
                "shared source FPS fallback: requested=\(requestedFrameRate), applied=\(appliedFrameRate)"
            )
        }
        let readback = DualAspectCaptureReadback(
            sourcePolicy: .sharedSensorCrop,
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            requestedVerticalResolution: configuration.verticalResolution,
            requestedHorizontalResolution: configuration.horizontalResolution,
            appliedVerticalResolution: outputResolution(configuration.verticalResolution, portrait: true),
            appliedHorizontalResolution: outputResolution(configuration.horizontalResolution, portrait: false),
            requestedVerticalFrameRate: configuration.verticalFrameRate,
            requestedHorizontalFrameRate: configuration.horizontalFrameRate,
            appliedVerticalFrameRate: appliedFrameRate.map { configuration.verticalFrameRate > 0 ? min($0, configuration.verticalFrameRate) : $0 },
            appliedHorizontalFrameRate: appliedFrameRate.map { configuration.horizontalFrameRate > 0 ? min($0, configuration.horizontalFrameRate) : $0 },
            verticalFormatID: formatID,
            horizontalFormatID: formatID,
            verticalMirror: configuration.verticalMirror,
            horizontalMirror: configuration.horizontalMirror,
            verticalOrientation: configuration.verticalOrientation,
            horizontalOrientation: configuration.horizontalOrientation,
            commonEpoch: commonEpoch,
            fallbackReasons: fallbackReasons
        )
        return DualAspectLensSupportReport(
            isSupported: appliedResolution != nil && activeLensMatchesSelection,
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            hardwareCost: nil,
            systemPressureCost: nil,
            reason: !lensSelectionIsShared
                ? "공통 센서는 세로·가로에 같은 물리 렌즈를 적용해야 합니다."
                : !activeLensMatchesSelection
                ? "공통 센서에 선택한 물리 렌즈가 적용되지 않았습니다."
                : appliedResolution == nil
                ? "공통 센서의 실제 적용 포맷을 읽을 수 없습니다."
                : nil,
            sourcePolicy: .sharedSensorCrop,
            appliedConfiguration: readback
        )
    }

    nonisolated static func usesBackgroundOnlyPhotoLUT(for mode: CameraMode) -> Bool {
        mode == .portrait || mode == .cinematic
    }

    let sensorDriver = CameraSensorDriver(bufferLimit: 6)
    let levelMonitor = CameraLevelMonitor()
    let previewCoordinateConverter = CameraPreviewCoordinateConverter()

    /// The session is exposed only for the hardware-backed preview layer.
    /// Session mutations remain serialized inside `CameraCaptureService`.
    var previewSession: AVCaptureSession { captureService.session }

    func updateSinglePreviewBinding(
        _ reference: CameraNativePreviewLayerReference
    ) async -> SingleCameraNativePreviewBinding.Outcome {
        await captureService.updatePreviewBinding(reference)
    }
    var dualPreviewSession: AVCaptureMultiCamSession { multiCamService.session }
    var dualPreviewService: MultiCamCaptureService { multiCamService }
    // APRAUT1007: bridge existing graph owners to the isolated aperture display.
    @ObservationIgnored lazy var apertureReadbackSource = CameraApertureReadbackSource(
        single: captureService, multi: multiCamService,
        dualAspect: dualAspectLensService, multiPhoto: multiPhotoCaptureService
    )
    var dualFrontSensorDriver: CameraSensorDriver { multiCamService.frontSensorDriver }
    var dualBackSensorDriver: CameraSensorDriver { multiCamService.backSensorDriver }
    var dualAspectPreviewSensorDriver: CameraSensorDriver {
        dualAspectIndependentGraphActive ? dualAspectLensService.verticalSensorDriver : sensorDriver
    }
    var dualAspectPreviewSecondarySensorDriver: CameraSensorDriver? {
        dualAspectIndependentGraphActive ? dualAspectLensService.horizontalSensorDriver : nil
    }

    private(set) var accessState: CameraAccessState = .checking
    // MDMUIX1001: UI availability is independent of camera/capture readiness.
    var isCameraUIOnly: Bool { accessState == .restricted || accessState == .denied }
    var cameraUIOnlyReadbackValue: String {
        "access=\(accessState);graph=\(activeCaptureGraph.rawValue);single_running=\(previewSession.isRunning);multi_running=\(dualPreviewSession.isRunning)"
    }
    private(set) var isModeTransitioning = false {
        didSet { scheduleDeferredCameraControlIfReady() }
    }
    private(set) var capability = CaptureCapability.unavailable
    @ObservationIgnored private let modePreferencesCoordinator = CameraModePreferencesCoordinator()
    private var restoringModePreferences = false
    private var pendingModeProfile: CameraModeSettingsProfile?
    private var modePreferencesEnabled: Bool {
        !isCameraUIOnly
            && Self.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments)
            && !ProcessInfo.processInfo.arguments.contains(where: {
                $0.hasPrefix("-ShotGuideUITest") || $0 == "-ShotGuideCameraDemo"
            })
    }

    var settings: ShotGuideCaptureSettings
    private(set) var isRecording = false {
        didSet {
            CameraProcessingActivity.shared.setRecording(isRecording || recordingStartTask != nil, owner: ObjectIdentifier(self))
            scheduleDeferredCameraControlIfReady()
        }
    }
    private(set) var isRecordingPaused = false
    private(set) var isQuickTake = false
    private(set) var recordingDuration: TimeInterval = 0
    private(set) var isBusy = false {
        didSet {
            scheduleDeferredCameraControlIfReady()
            if !isBusy { showScreenRecordingRecoveryIfReady() }
        }
    }
    private(set) var countdown: Int?
    private(set) var resourceHealth = CameraResourceHealth.unavailable
    private(set) var resourceHistory: [CameraResourceHistorySample] = []
    private(set) var recentThumbnail: UIImage?
    private(set) var recentResult: CaptureResult?
    private(set) var sensorRAWReview: SensorRAWReview?
    private(set) var screenRecordingRecovery: MultiCameraScreenRecovery?
    private(set) var presentsScreenRecordingRecovery = false
    func dismissScreenRecordingRecovery(id: UUID? = nil) {
        guard id == nil || screenRecordingRecovery?.id == id else { return }
        screenRecordingRecovery = nil
        presentsScreenRecordingRecovery = false
        photoLibrarySync.refresh()
    }
    func presentPendingScreenRecordingRecovery() {
        if screenRecordingRecovery == nil {
            screenRecordingRecovery = multiCameraScreenRecording.takeInterruptedRecovery()
        }
        showScreenRecordingRecoveryIfReady()
    }
    private func showScreenRecordingRecoveryIfReady() {
        guard screenRecordingRecovery != nil, !isBusy, recordingControlPhase == .idle else { return }
        presentsScreenRecordingRecovery = true
    }
    var lastError: String?
    private(set) var microphoneFormatConflict: String?
    private var pendingMicrophoneSettings: ShotGuideCaptureSettings?
    private var pendingMicrophoneSupportedSettings: ShotGuideCaptureSettings?
    var hasSupportedMicrophoneAlternative: Bool { pendingMicrophoneSupportedSettings != nil }

    private(set) var thermalWarningMessage: String?
    private(set) var diagnosticsExportStatus: String?
    private(set) var diagnosticsShareURL: URL?
    private(set) var locationTaggingStatus = "위치 태그 꺼짐"
    private(set) var rideLocation: RideLocationSnapshot?
    private(set) var rideTrack: [RideCoordinate] = []
    private(set) var rideTelemetry: RideTelemetryState?
    private(set) var rideLocationAuthorization: CLAuthorizationStatus = .notDetermined
    /// Automatic enhancements are no longer a user-facing choice, so every
    /// write is normalized: a device that persisted `false` while the toggles
    /// still existed gets the current default instead of staying degraded.
    var processingOptions = CameraProcessingOptions() {
        didSet { processingOptions.applyAutomaticDefaults() }
    }
    private(set) var qualityLabEnabled = false
    private(set) var availableLUTs: [CameraLUTItem] = []
    private var selectedLUTRegion: LUTEditingTarget = .background
    private var regionalLUTRevision = 0
    private var recordingRegionalLUTSnapshot: RegionLUTSnapshot?
    // PERF1011A1: acceptance LUT changes stay local to this controller and mode.
    private var transientRegionalLUTPreferences: [CameraMode: RegionalLUTPreference] = [:]

    var supportsRegionalLUT: Bool {
        settings.mode == .photo || settings.mode == .portrait || settings.mode == .cinematic
    }

    var lutEditingTarget: LUTEditingTarget {
        guard supportsRegionalLUT, regionalLUTPreference.usesRegions else { return .all }
        return selectedLUTRegion == .all ? .background : selectedLUTRegion
    }

    private var regionalLUTPreference: RegionalLUTPreference {
        get {
            if let value = transientRegionalLUTPreferences[settings.mode] {
                return value
            }
            if let data = UserDefaults.standard.data(forKey: "camera.lut.regions.\(settings.mode.rawValue)"),
               let value = try? JSONDecoder().decode(RegionalLUTPreference.self, from: data) {
                return value
            }
            var value = RegionalLUTPreference()
            value.backgroundIdentifier = selectedLUTIdentifier
            value.backgroundIntensity = lutIntensity
            value.allIdentifier = selectedLUTIdentifier
            value.allIntensity = lutIntensity
            return value
        }
        set {
            if Self.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) {
                guard let data = try? JSONEncoder().encode(newValue) else { return }
                UserDefaults.standard.set(data, forKey: "camera.lut.regions.\(settings.mode.rawValue)")
            } else {
                transientRegionalLUTPreferences[settings.mode] = newValue
            }
            regionalLUTRevision &+= 1
            refreshPreviewFrameDeliveryAfterControlChange()
        }
    }

    var editingLUTIdentifier: String {
        guard supportsRegionalLUT else { return selectedLUTIdentifier }
        let value = regionalLUTPreference
        switch lutEditingTarget {
        case .all: return value.allIdentifier
        case .person: return value.personIdentifier
        case .background: return value.backgroundIdentifier
        }
    }

    var editingLUTIntensity: Double {
        guard supportsRegionalLUT else { return lutIntensity }
        let value = regionalLUTPreference
        switch lutEditingTarget {
        case .all: return value.allIntensity
        case .person: return value.personIntensity
        case .background: return value.backgroundIntensity
        }
    }

    var previewLUTIntensity: Double {
        supportsRegionalLUT ? regionalLUTPreference.allIntensity : lutIntensity
    }

    func setLUTEditingTarget(_ target: LUTEditingTarget) {
        guard !isRecording else { return }
        selectedLUTRegion = target
        guard supportsRegionalLUT else { return }
        var value = regionalLUTPreference
        value.usesRegions = target != .all
        regionalLUTPreference = value
    }

    func selectEditingLUT(_ identifier: String) {
        guard !isRecording else { return }
        guard supportsRegionalLUT else { selectLUT(identifier); return }
        guard availableLUTs.contains(where: { $0.id == identifier }) else { return }
        var value = regionalLUTPreference
        value.usesRegions = lutEditingTarget != .all
        switch lutEditingTarget {
        case .all: value.allIdentifier = identifier
        case .person: value.personIdentifier = identifier
        case .background: value.backgroundIdentifier = identifier
        }
        regionalLUTPreference = value
    }

    func setEditingLUTIntensity(_ intensity: Double) {
        guard !isRecording, intensity.isFinite else { return }
        let amount = min(max(intensity, 0), 1)
        guard supportsRegionalLUT else { lutIntensity = amount; return }
        var value = regionalLUTPreference
        value.usesRegions = lutEditingTarget != .all
        switch lutEditingTarget {
        case .all: value.allIntensity = amount
        case .person: value.personIntensity = amount
        case .background: value.backgroundIntensity = amount
        }
        regionalLUTPreference = value
    }

    var activeRegionalLUT: RegionLUTSnapshot? {
        guard supportsRegionalLUT else { return nil }
        if isRecording {
            return recordingRegionalLUTSnapshot?.hasEffect == true ? recordingRegionalLUTSnapshot : nil
        }
        let value = regionalLUTPreference
        guard value.usesRegions else { return nil }
        let snapshot = RegionLUTSnapshot(
            person: availableLUTs.first { $0.id == value.personIdentifier && !$0.isIdentity }?.cube,
            personIntensity: value.personIntensity,
            background: availableLUTs.first { $0.id == value.backgroundIdentifier && !$0.isIdentity }?.cube,
            backgroundIntensity: value.backgroundIntensity
        )
        return snapshot.hasEffect ? snapshot : nil
    }

    /// APRALL2801: the requested software-aperture f-number when the effect is
    /// active in a non-Cinematic mode, else nil. Cinematic uses the hardware
    /// simulated aperture and is intentionally excluded. When the active format
    /// has a physical variable aperture (iPhone 18 Pro Max class), the real lens
    /// is driven in `CameraCaptureService.configureDevice`, so the software blur
    /// is suppressed here to avoid applying the effect twice.
    var activeSoftwareApertureFNumber: Double? {
        if settings.mode == .portrait {
            guard settings.photoCodec != .raw, !settings.livePhotoEnabled else { return nil }
            // APRPOR1017C: the physical lens makes the bokeh; no software blur on top.
            guard !capability.hardwareApertureStatus.isSupported else { return nil }
            return settings.portraitEffects.effectiveApertureFNumber
        }
        guard settings.mode != .cinematic, settings.mode != .spatialVideo, settings.mode != .pano,
              settings.softwareApertureEnabled else { return nil }
        guard !capability.hardwareApertureStatus.isSupported else { return nil }
        let fNumber = Double(settings.simulatedAperture)
        return SoftwareApertureRenderer.hasEffect(fNumber: fNumber) ? fNumber : nil
    }

    /// Set when the processed (LUT/Metal) preview renderer fails to produce
    /// frames (e.g. full-resolution horizon buffers starving the GPU). The view
    /// uses this to fall back to the native preview layer so the surface is not
    /// a permanent black screen (HZBLK92301). Horizon Lock stays ON — only the
    /// on-screen preview render path falls back; recording is unaffected.
    private(set) var lutPreviewRendererFailed = false

    func reportLUTPreviewFailure() {
        // ICDBG1001A: an intentionally stopped/rebuilding graph is expected
        // to have stale frames; it must not latch the native fallback.
        guard hasActiveCaptureSession, !isModeTransitioning, startupTask == nil else {
            CameraDiagnostics.shared.record("lut_preview_failure_deferred", fields: [
                "mode": settings.mode.rawValue,
                "reason": "graph_preparing"
            ])
            return
        }
        CameraDiagnostics.shared.record("lut_preview_waiting_for_renderer", fields: [
            "mode": settings.mode.rawValue,
            "horizon_lock_enabled": String(settings.horizonLockMode.isEnabled)
        ])
        if !lutPreviewRendererFailed { lutPreviewRendererFailed = true }
    }

    /// Clear the processed-preview failure latch when the preview pipeline is
    /// reconfigured (mode change, horizon toggle, camera flip), so a transient
    /// failure does not permanently pin the preview to the native path.
    func clearLUTPreviewFailure() {
        if lutPreviewRendererFailed { lutPreviewRendererFailed = false }
    }
    var selectedLUTIdentifier: String = "identity" {
        didSet {
            guard Self.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) else {
                refreshPreviewFrameDeliveryAfterControlChange()
                return
            }
            UserDefaults.standard.set(selectedLUTIdentifier, forKey: "camera.lut.identifier")
            refreshPreviewFrameDeliveryAfterControlChange()
        }
    }
    var lutIntensity: Double = 1 {
        didSet {
            guard Self.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) else {
                refreshPreviewFrameDeliveryAfterControlChange()
                return
            }
            UserDefaults.standard.set(lutIntensity, forKey: "camera.lut.intensity")
            refreshPreviewFrameDeliveryAfterControlChange()
        }
    }
    private var dualSensorSelectionGeneration = 0
    private var pendingMultiCameraRestore: (settings: ShotGuideCaptureSettings, aspect: DualAspectPreviewConfiguration)?
    private(set) var multiCameraConfigurationNotice: String?
    private var dualPaneRotations: [MultiCamPreviewPane: CameraSensorRotation] = [:]
    private(set) var multiCameraLayout: MultiCameraLayout = .pictureInPicture {
        didSet {
            if !isCameraUIOnly,
               Self.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) {
                UserDefaults.standard.set(multiCameraLayout.rawValue, forKey: "camera.multicam.layout")
            }
        }
    }
    var dualPreviewConfiguration = MultiCamPreviewConfiguration.backMain {
        didSet {
            if !isCameraUIOnly { Self.saveDualPreviewConfiguration(dualPreviewConfiguration) }
            recordingCompositionSession?.updateConfiguration(dualPreviewConfiguration, hostSeconds: Self.currentHostTimeSeconds)
        }
    }
    var dualAspectPreviewConfiguration = DualAspectPreviewConfiguration() {
        didSet { if !isCameraUIOnly { Self.saveDualAspectPreviewConfiguration(dualAspectPreviewConfiguration) } }
    }
    private(set) var dualAspectLensSupport = DualAspectLensSupportReport.unavailable(
        "세로·가로 렌즈를 각각 선택해야 합니다."
    )
    private(set) var activeDualPane: MultiCamPreviewPane = .back
    private(set) var dualPreviewGeneration = 0
    private(set) var dualPreviewCaptureGeneration: CaptureGeneration?
    private(set) var multiCamPreviewAttachAllowed = true
    /// Bumped when an async rotation application lands in the capture services
    /// so the camera screen re-reads rotation-dependent layout (was
    /// objectWillChange.send() before the @Observable migration).
    private(set) var orientationApplicationRevision = 0
    private(set) var singlePreviewGeneration = 0
    private(set) var availableDualVideoOptions: [DualCaptureVideoOption] = []
    private(set) var availableDualFrontVideoOptions: [DualCaptureVideoOption] = []
    private(set) var availableDualBackVideoOptions: [DualCaptureVideoOption] = []
    private(set) var availableDualBackCameraIDs: Set<String> = []
    private(set) var appliedDualVideoConfiguration: DualCaptureAppliedVideoConfiguration?
    private(set) var cameraOrientationState = CameraOrientationState(
        interfaceOrientation: .portrait,
        epoch: 0,
        isLocked: false
    )
    private(set) var physicalDeviceOrientation = CameraPhysicalOrientation.portrait
    private(set) var videoRotationAngle: CGFloat = 90
    var orientationLock: CameraOrientationLock =
        CameraOrientationLock(
            rawValue: UserDefaults.standard.string(forKey: "camera.orientation.lock") ?? ""
        ) ?? .automatic {
        didSet {
            UserDefaults.standard.set(orientationLock.rawValue, forKey: "camera.orientation.lock")
            updateVideoRotation()
        }
    }
    private(set) var sensorRotations: [MultiCameraRole: CameraSensorRotation] =
        CameraCaptureController.loadSensorRotations()
    private(set) var multiPhotoResolutions: [MultiCameraRole: CapturePhotoResolution] =
        CameraCaptureController.loadMultiPhotoResolutions()
    private(set) var multiPhotoSupportedResolutions: [MultiCameraRole: [CapturePhotoResolution]] = [:]
    /// FOCMNU2801: per-frame subject boxes live in their own store so ~30 Hz
    /// updates redraw only the subject overlay, not the whole camera screen
    /// (which rebuilt the top-bar Menus mid-tap and dropped selections).
    let cinematicSubjectStore = CinematicSubjectStore()
    /// QRLIVE1018A: QR codes currently visible in the photo-mode preview.
    private(set) var liveQRCodes: [PhotoQRCodePayload] = []
    private var liveQRCodeTask: Task<Void, Never>?
    var multiPhotoPreviewLayout: MultiPhotoPreviewLayout = .rearThree {
        didSet {
            // MPHTST1004: physical UI tests must not replace the user's layout.
            guard Self.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) else { return }
            UserDefaults.standard.set(
                multiPhotoPreviewLayout.rawValue,
                forKey: "camera.multiPhoto.previewLayout"
            )
        }
    }
    var multiPhotoCompositionFOV: MultiPhotoCompositionFOV =
        MultiPhotoCompositionFOV(
            rawValue: UserDefaults.standard.string(forKey: "camera.multiPhoto.compositionFOV") ?? ""
        ) ?? .ultraWide {
        didSet {
            guard Self.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) else { return }
            UserDefaults.standard.set(
                multiPhotoCompositionFOV.rawValue,
                forKey: "camera.multiPhoto.compositionFOV"
            )
        }
    }
    private(set) var multiPhotoPlan: MultiPhotoCapturePlan?
    private(set) var multiPhotoPreviewPlan: MultiPhotoPreviewPlan?
    private(set) var multiPhotoPreparedResolutions: [MultiCameraRole: CGSize] = [:]
    private(set) var multiPhotoAppliedResolutions: [MultiCameraRole: CGSize] = [:]
    private(set) var multiPhotoThumbnails: [MultiCameraRole: UIImage] = [:]
    private(set) var multiPhotoCompositionPreviewImage: UIImage? = nil
    private(set) var multiPhotoCompositionPreviewState = "disabled"
    private(set) var multiPhotoAppliedPhotoDimensions: [MultiCameraRole: MultiPhotoDimensions] = [:]
    private(set) var multiPhotoPreviewGeneration = 0
    private(set) var multiPhotoProgress: MultiPhotoWorkProgress?
    private(set) var selectedMultiPhotoRoles: Set<MultiCameraRole> = [
        .backUltraWide,
        .backWide,
        .backTelephoto
    ]
    private(set) var multiPhotoFocusStates: [MultiCameraRole: MultiPhotoFocusState] = [:]
    private(set) var multiPhotoCaptureReadbackValue = "state=idle"
    private(set) var multiPhotoHorizonAngleReadbackValue = "state=idle"
    private(set) var multiPhotoTransitionReadbackValue = "state=idle"
    private var modeVideoFormatMemory: [String: CameraModeVideoFormatMemory] = [:]
    private var needsInitialVideoDefaults = true
    private var horizonUnlockedVideoFormat: (resolution: CaptureVideoResolution, frameRate: Double)?
    private(set) var sensorRegistryReadbackValue = "state=uninitialized"
    private(set) var sensorBufferPoolReadbackValue = "state=unprepared"
    private(set) var microphoneReadiness = MicrophoneReadinessReport.unavailable
    private(set) var dualHighCostPreviewEnabled = true
    private(set) var activeCaptureGraph: ActiveCaptureGraph = .none
    private(set) var recoveryModeAvailable: CameraMode?
    private(set) var audioWaveforms: [AudioWaveformSnapshot] = []
    private(set) var enhancedMicrophoneStatus = "Off"

    var displayedAudioWaveforms: [AudioWaveformSnapshot] {
        let base = settings.mode == .video && settings.enhancedMicrophoneEnabled
            ? EnhancedMicrophonePresentation.snapshots(
                audioWaveforms,
                directionalRoutes: settings.usesMultiCamSession
            ) : audioWaveforms
        // MICWGT2901: every input feeding the take gets its own card: the iPhone
        // track (live only while the dual-route take runs) and AirPods.
        return base + [iPhoneTrackMicrophone, airPodsMicrophone].compactMap { $0 }
    }

    /// AIRWGT2801: left-docked AirPods microphone card, shown while a Bluetooth
    /// microphone is connected. Level is live only during a take (the AirPods
    /// track recorder owns the Bluetooth input); otherwise it reads "Ready".
    private(set) var airPodsMicrophone: AudioWaveformSnapshot?
    private var airPodsRouteObserver: NSObjectProtocol?
    private var airPodsLevelSequence: UInt64 = 0
    /// MICWGT2901: iPhone built-in input of the dual-route AirPods take.
    private(set) var iPhoneTrackMicrophone: AudioWaveformSnapshot?
    private var iPhoneTrackLevelSequence: UInt64 = 0

    private func airPodsSnapshot(rms: Float = -80, peak: Float = -80, live: Bool = false) -> AudioWaveformSnapshot {
        AudioWaveformSnapshot(
            routeID: "airpods", label: "AirPods", samples: [], rmsDecibels: rms,
            peakDecibels: peak, peakHoldDecibels: peak, isClipping: peak >= -0.5, isShared: false,
            presentationTime: ProcessInfo.processInfo.systemUptime,
            updateSequence: live ? airPodsLevelSequence : 0,
            availabilityLabel: live ? nil : "Ready"
        )
    }

    private func refreshAirPodsMicrophone() {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        // AIRLR1018A: render the left/right earbud card without earbuds (UI fixture only).
        if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestFakeAirPodsStereo") {
            airPodsLevelSequence &+= 1
            airPodsMicrophone = AudioWaveformSnapshot(
                routeID: "airpods", label: "AirPods Pro", samples: [], rmsDecibels: -22,
                peakDecibels: -14, peakHoldDecibels: -12, isClipping: false, isShared: false,
                presentationTime: ProcessInfo.processInfo.systemUptime,
                updateSequence: airPodsLevelSequence, availabilityLabel: nil,
                channelDecibels: [-22, -80])
            return
        }
        #endif
        guard AirPodsTrackRecorder.hasBluetoothMicrophone else {
            if airPodsMicrophone != nil { airPodsMicrophone = nil }
            return
        }
        // AIRAUTO1018A: while AirPods are the live microphone the main widget already shows them
        // (icon, left/right levels); the separate Ready card appears only for a take.
        let liveInputIsBluetooth = AVAudioSession.sharedInstance().currentRoute.inputs.contains {
            $0.portType == .bluetoothHFP || $0.portType == .bluetoothLE
        }
        if !AirPodsTrackRecorder.shared.isActive, liveInputIsBluetooth, settings.singleCameraMode == .video {
            if airPodsMicrophone != nil { airPodsMicrophone = nil }
            return
        }
        if !AirPodsTrackRecorder.shared.isActive || airPodsMicrophone == nil {
            airPodsMicrophone = airPodsSnapshot()
        }
        if !AirPodsTrackRecorder.shared.isActive, iPhoneTrackMicrophone != nil {
            iPhoneTrackMicrophone = nil
        }
    }

    private func startAirPodsMicrophoneMonitoring() {
        refreshAirPodsMicrophone()
        guard airPodsRouteObserver == nil else { return }
        airPodsRouteObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshAirPodsMicrophone() }
        }
        AirPodsTrackRecorder.shared.levelHandler = { [weak self] role, rms, peak in
            Task { @MainActor [weak self] in
                guard let self, AirPodsTrackRecorder.shared.isActive else { return }
                switch role {
                case .AirPods:
                    if airPodsMicrophone?.availabilityLabel != nil {
                        CameraDiagnostics.shared.record("take_input_level_live", fields: ["role": "AirPods"])
                    }
                    airPodsLevelSequence &+= 1
                    airPodsMicrophone = airPodsSnapshot(rms: rms, peak: peak, live: true)
                case .iPhone:
                    if iPhoneTrackMicrophone == nil {
                        CameraDiagnostics.shared.record("take_input_level_live", fields: ["role": "iPhone"])
                    }
                    iPhoneTrackLevelSequence &+= 1
                    iPhoneTrackMicrophone = AudioWaveformSnapshot(
                        routeID: "airpods.iphone", label: "iPhone", samples: [], rmsDecibels: rms,
                        peakDecibels: peak, peakHoldDecibels: peak, isClipping: peak >= -0.5,
                        isShared: false, presentationTime: ProcessInfo.processInfo.systemUptime,
                        updateSequence: iPhoneTrackLevelSequence
                    )
                }
            }
        }
    }
    private(set) var reliabilitySoakFinalResultValue = "pending"
    private(set) var reliabilitySoakWaveformValue = "pending"
    private(set) var captureReliabilityReadbackValue = "state=idle"

    /// SESRACE925 session-churn stress readback (opt-in device UI test only).
    /// Format: state=<running|done>;iterations=<n>;modeSwitches=<n>;flips=<n>;quarantine=<n>;alive=<true>
    private(set) var sessionChurnReadbackValue = "state=idle;iterations=0;modeRequests=0;flips=0;quarantine=0;alive=true"
    private var sessionChurnTask: Task<Void, Never>?
    private(set) var performanceReadbackValue = "state=idle"
    private var performanceTask: Task<Void, Never>?

    var audioWaveformInputReadiness: AudioWaveformInputReadiness {
        if !audioWaveforms.isEmpty { return .live }
        return microphoneReadiness.overallReadiness == .ready ? .routePrepared : .preparing
    }

    @ObservationIgnored private lazy var captureService = CameraCaptureService(
        previewOrientationDriver: sensorDriver,
        portraitLockedPreviewCanvas: UIDevice.current.userInterfaceIdiom == .phone
    )
    private let multiCamService = MultiCamCaptureService()
    private let dualAspectLensService = DualAspectLensCaptureService()
    let captureSessionCoordinator = CaptureSessionCoordinator()
    let multiPhotoCaptureService = MultiPhotoCaptureService()
    private let frameProcessor = CameraFrameProcessor()
    private let rawBurstMerger = FocusStackMerger()
    private let burstMerger = CameraBurstMerger()
    private let qualityLab = CameraQualityLab()
    private let dualAspectProcessor = DualAspectVideoProcessor()
    private let pipVideoProcessor = DualCapturePiPVideoProcessor()
    private let denoisedVideoProcessor = CameraDenoisedVideoProcessor()
    private let lutLibrary = CameraLUTLibrary()
    private let lutVideoProcessor = CameraLUTVideoProcessor()
    private let rideHUDVideoProcessor = RideHUDVideoProcessor()
    private let audioCompanionMovieProcessor = AudioCompanionMovieProcessor()
    private let photoLibrarySync = RecentPhotoLibrarySync()
    private let audioWaveformMeter = AudioWaveformMeter()
    private let locationService = CameraLocationService()
    // RFC0161006: generation and startup/shutdown tasks share one lifecycle owner.
    @ObservationIgnored private let lifecycleTasks = CaptureLifecycleTaskCoordinator()
    @ObservationIgnored private var startupTask: Task<Void, Never>? {
        get { lifecycleTasks.pendingStartupTask }
        set { lifecycleTasks.installStartup(newValue) }
    }
    private var horizonLockPreflightTask: Task<Void, Never>?
    @ObservationIgnored private var horizonLockRuntimeRecoveryTask: Task<Void, Never>?
    private var horizonLockPreflightGeneration: UInt64 = 0
    private var shutdownTask: Task<Void, Never>? {
        get { lifecycleTasks.shutdownTask }
        set { lifecycleTasks.shutdownTask = newValue }
    }
    // RFC0141006: one task/generation owner for photo, multi-photo and burst.
    @ObservationIgnored private let captureTaskCoordinator = CaptureTaskCoordinator()
    @ObservationIgnored private var sensorRAWReviewTask: Task<Void, Never>?
    @ObservationIgnored private var multiPhotoProcessingTask: Task<Void, Never>?
    private var multiPhotoProcessingTaskIdentity: MultiPhotoProcessingIdentity?
    private var activeMultiPhotoProcessingIdentity: MultiPhotoProcessingIdentity?
    private var multiPhotoProcessingSequence: UInt64 = 0
    @ObservationIgnored private var multiPhotoCompositionPreviewTask: Task<Void, Never>?
    @ObservationIgnored private var simulatedApertureTask: Task<Void, Never>?
    private var simulatedApertureUpdateGeneration: UInt64 = 0
    @ObservationIgnored private var exposureTask: Task<Void, Never>?
    @ObservationIgnored private var zoomTask: Task<Void, Never>?
    @ObservationIgnored private var cinematicSubjectTask: Task<Void, Never>?
    @ObservationIgnored private var dualResourceMonitorTask: Task<Void, Never>?
    // RFC0151006: keep recording-start identity and pending Task under one owner.
    @ObservationIgnored private let recordingStartCoordinator = RecordingStartTaskCoordinator()
    @ObservationIgnored private var recordingStartTask: Task<Void, Never>? {
        get { recordingStartCoordinator.pendingTask }
        set {
            recordingStartCoordinator.install(newValue)
            CameraProcessingActivity.shared.setRecording(isRecording || recordingStartTask != nil, owner: ObjectIdentifier(self))
        }
    }
    // RFC0171006: one owner for observed finalization and its background lease.
    @ObservationIgnored private let recordingFinalizationCoordinator =
        RecordingFinalizationTaskCoordinator<UIBackgroundTaskIdentifier>(invalidBackgroundTaskIdentifier: .invalid)
    private var recordingFinalizeTask: Task<Void, Never>? {
        get { recordingFinalizationCoordinator.pendingTask }
        set {
            recordingFinalizationCoordinator.pendingTask = newValue
            if newValue == nil { showScreenRecordingRecoveryIfReady() }
        }
    }
    // RECSP1015A: phase is observable through the existing task owners.
    private var pendingRecordingRestartSource: String?
    var recordingRestartQueued: Bool { pendingRecordingRestartSource != nil }
    var recordingControlPhase: RecordingControlPhase {
        if recordingFinalizeTask != nil { return .finishing }
        if recordingStartTask != nil { return .starting }
        return isRecording ? .recording : .idle
    }
    var acceptsRecordingControl: Bool {
        let action = RecordingCaptureActionPolicy.action(phase: recordingControlPhase,
            isVideoMode: settings.mode.requiresVideoRecording,
            lifecycleActive: isLifecycleActive && screenRecordingRecovery == nil,
            restartAlreadyQueued: recordingRestartQueued)
        return action != .normalCapture && action != .ignore
    }
    private var recordingWantsPhotoLibrarySave = false
    private(set) var airPodsRecordingStatus: String?
    private var completedAirPodsAudioPlan: AirPodsMovieAudioPlan?
    private var airPodsOwningGraph: ActiveCaptureGraph = .none
    private var recordingEffectiveEnhancedMicrophone = false
    private var interruptionRecoveryPending = false
    private var recordingRuntimeRecoveryError: NSError?
    private var photoDuringRecordingInFlight = false
    private var lastThermalWarningState: String?
    @ObservationIgnored private var pendingVideoSaveTask: Task<Void, Never>?
    @ObservationIgnored private var recentVideoThumbnailTask: Task<Void, Never>?
    @ObservationIgnored private var diagnosticsUploadTask: Task<Void, Never>?
    private var priorityProcessingTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var deferredControlTask: Task<Void, Never>?
    @ObservationIgnored private var sensorShutdownBackgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var sensorShutdownBackgroundTaskGeneration: UInt64 = 0
    @ObservationIgnored private var recordingTimer: Timer?
    @ObservationIgnored private var sessionObservers: [NSObjectProtocol] = []
    private var remoteCoordinator: CameraRemoteCoordinator?
    private var isLifecycleActive = false
    @ObservationIgnored private var deviceOrientationNotificationsActive = false
    private(set) var hasActiveCaptureSession = false
    private var lifecycleGeneration: Int {
        get { lifecycleTasks.generation }
        set { lifecycleTasks.generation = newValue }
    }
    private var previewFrameDeliveryControlRevision: UInt64 = 0
    private var appliedPreviewFrameDeliveryPolicy: PreviewFrameDeliveryPolicySignature?
    private var previewFrameDeliveryPolicyRequestedCount: UInt64 = 0
    private var previewFrameDeliveryPolicyAppliedCount: UInt64 = 0
    private var previewFrameDeliveryPolicyNoOpCount: UInt64 = 0
    private var recordingEpoch: UInt64 = 0
    private var latestInterfaceOrientation: CameraInterfaceOrientation?
    private var lastValidInterfaceOrientation: CameraInterfaceOrientation = .portrait
    private var hasValidPhysicalDeviceOrientation = false
    private var appliedPhysicalDeviceOrientation = CameraPhysicalOrientation.portrait
    private var orientationEpoch: UInt64 = 0
    private(set) var processedPreviewRaster: CGSize = .zero
    private(set) var horizonLockActivationOrientation: CameraInterfaceOrientation?
    private var requestedHorizonActivationOrientation: CameraInterfaceOrientation?
    private var recordingOrientationState: CameraOrientationState?
    private var recordingPhysicalOrientation: CameraPhysicalOrientation?
    private var recordingDualAspectRotationSamples: [DualAspectRecordingOrientationSample] = []
    private var recordingDualAspectSourceStartPTS: CMTime?
    private var recordingDualAspectConfiguration: DualAspectPreviewConfiguration?
    private var recordingDualAspectAppliedConfiguration: DualAspectCaptureReadback?
    private var recordingDualPreviewConfiguration: MultiCamPreviewConfiguration?
    private var recordingCommonEpoch: UInt64?
    private var recordingCompositionSession: RecordingCompositionSession?
    @ObservationIgnored private let multiCameraScreenRecording = MultiCameraScreenRecording()
    private var recordingUsesScreenCapture = false {
        didSet {
            guard oldValue != recordingUsesScreenCapture else { return }
            CameraDiagnostics.shared.record("multicam_screen_preview_selection", fields: [
                "screen_recording": String(recordingUsesScreenCapture),
                "stored_processing_mode": settings.multiCamProcessingMode.rawValue,
                "preview_mode_selected_for_take": dualPreviewProcessingMode.rawValue,
                "reason": recordingUsesScreenCapture ? "screen_capturable_preview" : "restore_selected_preview"
            ])
            // PIPSC1015A: release screen-only frame delivery after every stop/failure.
            if oldValue && !recordingUsesScreenCapture {
                applyPreviewFrameDeliveryPolicy(for: settings)
            }
        }
    }
    private var captureOrientationState: CameraOrientationState?
    private var pendingRecoverySettings: ShotGuideCaptureSettings?
    private var runtimeRecoveryAttempts = 0
    // WHTSCR926B: after normal recovery is exhausted, try once more in a light
    // safe mode (Photo/back) before blanking the surface, so a low-end device
    // that cannot sustain the restored heavy mode (e.g. multiPhoto on A13) shows
    // a working native preview instead of a permanent white screen.
    private var hasAttemptedSafeModeFallback = false
    private var isGraphRecoveryInProgress = false
    private var hasCompletedInitialCameraCheck = false
    private var activeCaptureSignature: CaptureGraphSignature?
    private var preparingCaptureGraph: ActiveCaptureGraph?
    private var transitionCoordinator = CaptureTransitionCoordinator()
    private var lastRideTrackLocation: CLLocation?
    private var rideTelemetryReducer = RideTelemetryReducer()
    private var recordingRideTelemetryTimeline = RideTelemetryTimeline()
    private var isRecordingRideTelemetry = false
    private var audioWaveformSeenRoles: Set<String> = []
    private var audioWaveformTelemetryStartedUptime = 0.0
    private var audioWaveformTelemetrySnapshotCount = 0
    private var skipsPhotoSaveForUITesting: Bool {
        ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestSkipPhotoSave")
    }
    private var usesRideHUDPreviewFixture: Bool {
        ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestRideHUDPreview")
    }
    private enum DeferredCameraControl {
        case mode(CameraMode)
        case layout(MultiCameraLayout)
        case settings(ShotGuideCaptureSettings)
    }
    private var dualAspectPresentationTask: Task<Void, Never>?
    private var deferredCameraControl: DeferredCameraControl?

    var selectedMode: CameraMode {
        switch deferredCameraControl {
        case .mode(let mode): mode
        case .layout(let layout): layout.engineMode
        case .settings(let pending): pending.mode
        case nil: settings.mode
        }
    }
    private var recordingLUTSnapshot: CameraLUTSelectionSnapshot?
    private var recordingOutputStoragePolicySnapshot: CaptureOutputStoragePolicy?
    private var recordingRideHUDStyleSnapshot: RideHUDStyle?
    private var recordingRideHUDLayoutSnapshot: RideHUDVideoLayout?
    private var recordingRideMeasurementSnapshot: RideMeasurementSystem?
    private var recordingRideHUDDerivedOutputSnapshot: RideHUDDerivedOutputPolicy?
    private var latestMultiPhotoPreviewPlanSequence: UInt64 = 0
    private var recordingMetadataSnapshot: CaptureMetadataSnapshot?
    private struct MultiPhotoPreviewSample: Sendable {
        let data: Data
        let timestampNanoseconds: Int64
        let generation: UInt64
    }
    private var latestMultiPhotoCompositionSamples: [MultiCameraRole: MultiPhotoPreviewSample] = [:]
    private var latestMultiPhotoCompositionGenerationByRole: [MultiCameraRole: UInt64] = [:]
    private var multiPhotoCompositionPreviewSequence: UInt64 = 0
    private var lastMultiPhotoCompositionPreviewScheduledUptime: UInt64 = 0
    private var multiPhotoCalibrationProfile: MultiPhotoCalibrationProfile?

    private struct CameraLUTSelectionSnapshot: Equatable, Sendable {
        let identifier: String
        let intensity: Double
        let item: CameraLUTItem?

        var usesCreativeEffect: Bool { item?.isIdentity == false && intensity.isFinite && intensity > 0 }

        func originalPublicationIntent(regionalHasEffect: Bool) -> Bool? {
            CaptureLUTPublicationPolicy.originalPublicationIntent(
                hasNonIdentityLUT: item?.isIdentity == false,
                intensity: intensity, regionalHasEffect: regionalHasEffect)
        }
    }

    var dualAspectLensOptions: [CameraLens] {
        capability.lenses
            .filter { !$0.isVirtualDevice }
            .filter {
                [.wide, .ultraWide, .telephoto, .trueDepth].contains($0.kind)
            }
            .sorted {
                if $0.position != $1.position { return $0.position == .back }
                return $0.localizedName < $1.localizedName
            }
    }

    var dualAspectLensCaptureEnabled: Bool {
        guard settings.mode == .dualAspect else { return true }
        let configuration = dualAspectPreviewConfiguration.lensConfiguration
        guard configuration.hasLensSelection else { return false }
        if configuration.sourcePolicy == .sharedSensorCrop {
            return configuration.verticalLensID == configuration.horizontalLensID
        }
        return dualAspectLensSupport.isSupported && dualAspectIndependentGraphActive
    }

    private var dualAspectIndependentGraphActive: Bool {
        settings.mode == .dualAspect
            && dualAspectPreviewConfiguration.lensConfiguration.usesIndependentLenses
            && activeCaptureGraph == .dualAspect
            && dualAspectLensSupport.isSupported
    }

    private var dualAspectConfigurationMutationBlocked: Bool {
        isRecording || recordingStartTask != nil || recordingFinalizeTask != nil
    }

    var multiPhotoRoles: [MultiCameraRole] { MultiPhotoProductionResultPolicy.allowedRoles }

    var multiPhotoCaptureRoles: [MultiCameraRole] {
        multiPhotoRoles.filter(selectedMultiPhotoRoles.contains)
    }

    var preferredMultiPhotoCaptureRole: MultiCameraRole?

    private var multiPhotoMaximumPhotoPixelCount: Int? {
        settings.photoResolution.pixelCount
    }

    private var multiPhotoRequestedPhotoDimensions: MultiPhotoDimensions {
        MultiPhotoDimensions(
            width: settings.photoResolution.width,
            height: settings.photoResolution.height
        )
    }

    private var multiPhotoCompositionRequest: MultiPhotoCompositionRequest? {
        guard let calibration = multiPhotoCalibrationProfile else { return nil }
        let resolution = multiPhotoResolution(for: multiPhotoCompositionFOV.referenceRole)
        return MultiPhotoCompositionRequest(
            targetFOV: multiPhotoCompositionFOV,
            outputDimensions: MultiPhotoDimensions(width: resolution.width, height: resolution.height),
            calibration: calibration
        )
    }

    var multiPhotoCaptureEnabled: Bool {
        settings.mode != .multiPhoto
            || (
                multiPhotoPlan?.kind != .unavailable
                    && hasActiveCaptureSession
                    && resourceAllows(.multiPhotoCapture)
            )
    }

    var usesDegradedMultiPhotoPreview: Bool {
        guard settings.mode == .multiPhoto else { return false }
#if targetEnvironment(simulator)
        // Demo graphs bypass the physical-camera resource preflight.
        let isDemo = ProcessInfo.processInfo.arguments.contains("-ShotGuideCameraDemo")
#else
        let isDemo = false
#endif
        return CameraPreviewSurface.requiresSingleMultiPhotoPreview(
            hasActiveMultiPhotoPreview: hasActiveCaptureSession && activeCaptureGraph == .multiPhoto,
            hasSettledSingleFallback: hasActiveCaptureSession && !isModeTransitioning && activeCaptureGraph == .single,
            multiPhotoAllowed: isDemo || resourceAllows(.multiPhotoCapture)
        )
    }

    var resourceAllocationPlanReadbackValue: String {
        CameraDiagnostics.shared.resourceAllocationPlan?.readbackValue ?? "state=unavailable"
    }

    private func resourceAllows(_ feature: ResourceFeature) -> Bool {
        CameraDiagnostics.shared.resourceAllocationPlan?.allows(feature) ?? true
    }

    private func resourceBlockReason(_ feature: ResourceFeature) -> String {
        let plan = CameraDiagnostics.shared.resourceAllocationPlan
        let reasons = plan?.reasons.joined(separator: ",") ?? "runtime_probe_pending"
        return "\(feature.rawValue):\(reasons)"
    }

    private func setCaptureReliabilityState(_ state: String, mode: CameraMode) {
        captureReliabilityReadbackValue = [
            "state=\(state)",
            "kind=\(mode.isPhotoMode ? "photo" : "video")",
            "mode=\(mode.rawValue)"
        ].joined(separator: ";")
    }

    private func setCaptureReliabilityFailure(for mode: CameraMode) {
        captureReliabilityReadbackValue = [
            "state=failed",
            "kind=\(mode.isPhotoMode ? "photo" : "video")",
            "mode=\(mode.rawValue)",
            "errorCount=1"
        ].joined(separator: ";")
    }

    private func rejectCapture(for mode: CameraMode, reason: String) {
        CameraDiagnostics.shared.record("capture_rejected", fields: [
            "mode": mode.rawValue,
            "reason": reason,
            "access_state": String(describing: accessState),
            "is_busy": String(isBusy),
            "is_mode_transitioning": String(isModeTransitioning)
        ])
        setCaptureReliabilityState("rejected", mode: mode)
    }

    private func updateCaptureReliabilityReadback(for result: CaptureResult) {
        let previewRestored = hasActiveCaptureSession && activeCaptureGraph != .none
        if result.kind == .photo {
            let nativeOriginalSaved = result.metadata["nativeOriginalSavedToPhotos"]
                ?? (result.metadata["nativeOriginalPreserved"] == "false"
                    ? "false"
                    : String(result.savedToPhotos))
            captureReliabilityReadbackValue = [
                "state=completed",
                "kind=photo",
                "mode=\(result.mode.rawValue)",
                "savedToPhotos=\(result.savedToPhotos)",
                "dataBytes=\(result.data?.count ?? 0)",
                "nativeOriginalBytes=\(result.photoPayload?.imageData.count ?? 0)",
                "nativeOriginalSavedToPhotos=\(nativeOriginalSaved)",
                "photoLibraryIdentifier=\(captureReliabilityReadbackRequested ? (result.metadata["photoLibraryIdentifier"] ?? "missing") : "redacted")",
                "nativeOriginalPhotoLibraryIdentifier=\(captureReliabilityReadbackRequested ? (result.metadata["nativeOriginalPhotoLibraryIdentifier"] ?? "missing") : "redacted")",
                "bayerRAW=\(result.metadata["bayerRAW"] ?? "false")",
                "appleProRAW=\(result.metadata["appleProRAW"] ?? "false")",
                "rawPhotoDimensions=\(result.metadata["rawPhotoDimensions"] ?? "0x0")",
                "previewRestored=\(previewRestored)",
                "errorCount=0"
            ].joined(separator: ";")
            return
        }

        func metadata(_ key: String) -> String {
            result.metadata[key] ?? "missing"
        }
        let dualAspectRoleCount = result.metadata["dualAspectResultRoles"]?
            .split(separator: ",").count ?? 0
        let photoLibraryVideoCount = result.metadata["photoLibraryVideoIdentifiers"]?
            .split(separator: ";").count ?? 0
        let photoLibraryFailureCount = result.metadata["photoLibraryArtifactFailures"]?
            .split(separator: ";").count ?? 0
        let processingFailed = result.metadata["processingState"] == "failed"
        captureReliabilityReadbackValue = [
            "state=\(processingFailed ? "failed" : "completed")",
            "kind=video",
            "mode=\(result.mode.rawValue)",
            "savedToPhotos=\(result.savedToPhotos)",
            "processingState=\(metadata("processingState"))",
            "processingErrorDomain=\(metadata("processingErrorDomain"))",
            "processingErrorCode=\(metadata("processingErrorCode"))",
            "originalSavedToPhotos=\(metadata("originalSavedToPhotos"))",
            "mov=\(metadata("recordingFileExtension") == "mov")",
            "trackReadback=\(metadata("recordingTrackReadback"))",
            "videoDecode=\(metadata("recordingVideoDecode"))",
            "encodedWidth=\(metadata("recordingEncodedWidth"))",
            "encodedHeight=\(metadata("recordingEncodedHeight"))",
            "presentationWidth=\(metadata("recordingPresentationWidth"))",
            "presentationHeight=\(metadata("recordingPresentationHeight"))",
            "trackRotationDegrees=\(metadata("recordingTrackRotationDegrees"))",
            "nominalFPS=\(metadata("recordingNominalFrameRate"))",
            "measuredFPS=\(metadata("recordingMeasuredFrameRate"))",
            "durationSeconds=\(metadata("recordingDurationSeconds"))",
            "videoSamples=\(metadata("recordingVideoSampleCount"))",
            "audioSamples=\(metadata("recordingAudioSampleCount"))",
            "audioTrackCount=\(metadata("recordingAudioTrackCount"))",
            "videoStartPTS=\(metadata("recordingVideoStartPTS"))",
            "videoLastPTS=\(metadata("recordingVideoLastPTS"))",
            "videoEndPTS=\(metadata("recordingVideoEndPTS"))",
            "videoMaxPTSRegressionMs=\(metadata("recordingVideoMaxPTSRegressionMs"))",
            "audioStartPTS=\(metadata("recordingAudioStartPTS"))",
            "audioEndPTS=\(metadata("recordingAudioEndPTS"))",
            "avStartSkewMs=\(metadata("recordingAVStartSkewMs"))",
            "dualAspectRoleCount=\(dualAspectRoleCount)",
            "photoLibraryVideoCount=\(photoLibraryVideoCount)",
            "photoLibraryFailureCount=\(photoLibraryFailureCount)",
            "processingJobID=\(captureReliabilityReadbackRequested ? metadata("processingJobID") : "redacted")",
            "originalPhotoLibraryIdentifiers=\(captureReliabilityReadbackRequested ? metadata("originalPhotoLibraryIdentifiers").replacingOccurrences(of: ";", with: ",") : "redacted")",
            "photoLibraryVideoIdentifiers=\(captureReliabilityReadbackRequested ? metadata("photoLibraryVideoIdentifiers").replacingOccurrences(of: ";", with: ",") : "redacted")",
            "previewRestored=\(previewRestored)",
            "errorCount=\(processingFailed ? 1 : 0)"
        ].joined(separator: ";")
    }

    // Only exposed by the opt-in capture reliability accessibility surface.
    // The shutter's "busy" value also includes readiness guards, so keep
    // live readiness separate from the last saved capture's metadata.
    var captureReliabilityAccessibilityValue: String {
        let readiness = [
            "controllerBusy=\(isBusy)",
            "modeTransitioning=\(isModeTransitioning)",
            "recording=\(isRecording)",
            "pendingRecordingStart=\(recordingStartTask != nil)",
            "dualAspectCaptureEnabled=\(dualAspectLensCaptureEnabled)",
            "dualAspectSupported=\(dualAspectLensSupport.isSupported)",
            "dualAspectSourcePolicy=\(dualAspectPreviewConfiguration.lensConfiguration.sourcePolicy.rawValue)",
            "dualAspectSupportReason=\((dualAspectLensSupport.reason ?? "none").replacingOccurrences(of: ";", with: ","))"
        ]
        return ([captureReliabilityReadbackValue] + readiness).joined(separator: ";")
    }

    var multiPhotoCapabilityReadbackValue: String {
        guard settings.mode == .multiPhoto else { return "state=inactive" }
        guard let multiPhotoPlan else { return "state=checking" }
        let reason = (multiPhotoPlan.reason ?? "none")
            .replacingOccurrences(of: ";", with: ",")
        let previewPolicy = multiPhotoPreviewPlan?.policy.rawValue ?? "unavailable"
        return [
            "state=\(multiPhotoPlan.kind == .unavailable ? "unsupported" : "supported")",
            "plan=\(multiPhotoPlan.kind.rawValue)",
            "preview=\(previewPolicy)",
            "reason=\(reason)"
        ].joined(separator: ";")
    }

    var cameraCapabilityReadbackValue: String {
        guard capability.hasBackCamera || capability.hasFrontCamera else {
            return "state=checking"
        }

        func formatList(_ formats: [CameraFormat]) -> String {
            var seen = Set<String>()
            return formats
                .sorted {
                    if $0.width == $1.width, $0.height == $1.height {
                        return $0.maximumFrameRate < $1.maximumFrameRate
                    }
                    return $0.width * $0.height < $1.width * $1.height
                }
                .compactMap { format in
                    let value = "\(format.width)x\(format.height)@\(Int(format.maximumFrameRate.rounded()))"
                    return seen.insert(value).inserted ? value : nil
                }
                .joined(separator: "|")
        }

        func optionList(_ options: [DualCaptureVideoOption]) -> String {
            options
                .sorted {
                    if $0.width == $1.width, $0.height == $1.height {
                        return $0.frameRate < $1.frameRate
                    }
                    return $0.width * $0.height < $1.width * $1.height
                }
                .map { "\($0.width)x\($0.height)@\(Int($0.frameRate.rounded()))" }
                .joined(separator: "|")
        }

        let allRear = capability.formats.filter { $0.position == .back }
        let multiCamRear = allRear.filter(\.supportsMultiCam)
        let allFront = capability.formats.filter { $0.position == .front }
        let active = capability.activeVideoResolution?.rawValue ?? "none"
        return [
            "state=ready",
            "mode=\(settings.mode.rawValue)",
            "active=\(active)",
            "combinationOptions=\(optionList(VideoCombinationFormatPolicy.options(settings: settings, capability: capability)))",
            "selectedResolution=\(settings.videoResolution.rawValue)",
            "selectedFPS=\(settings.frameRate)",
            "activeFPS=\(capability.activeVideoFrameRate ?? 0)",
            "selectedSensor=\(VideoCombinationFormatPolicy.selectedPhysicalSensorID(settings: settings, capability: capability) ?? "unavailable")",
            "zoomRequested=\(capability.zoomReadback.requestedDisplayFactor)",
            "zoomApplied=\(capability.zoomReadback.appliedDisplayFactor)",
            "zoomHardware=\(capability.zoomReadback.appliedHardwareFactor)",
            "zoomMultiplier=\(capability.zoomReadback.displayMultiplier)",
            "zoomSource=\(capability.zoomReadback.source.rawValue)",
            "zoomFallback=\(capability.zoomReadback.fallbackReason)",
            "activeLensID=\(capability.zoomReadback.activeLensID ?? "unavailable")",
            "activeLensKind=\(capability.zoomReadback.activeLensKind?.rawValue ?? "unavailable")",
            "cinematicZoomMin=\(capability.zoomReadback.cinematicMinimumDisplayFactor ?? 0)",
            "cinematicZoomMax=\(capability.zoomReadback.cinematicMaximumDisplayFactor ?? 0)",
            "zoomSwitchovers=\(capability.zoomReadback.switchOverDisplayFactors.map { String($0) }.joined(separator: "|"))",
            "rearAll=\(formatList(allRear))",
            "rearMultiCam=\(formatList(multiCamRear))",
            "frontAll=\(formatList(allFront))",
            "dualBack=\(optionList(availableDualBackVideoOptions))",
            "dualFront=\(optionList(availableDualFrontVideoOptions))"
        ].joined(separator: ";")
    }

    init(capability: CaptureCapability = .unavailable) {
        self.capability = capability
        var loadedSettings = Self.loadSettings()
        let restoresModeJSON = Self.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments)
            && !ProcessInfo.processInfo.arguments.contains(where: {
                $0.hasPrefix("-ShotGuideUITest") || $0 == "-ShotGuideCameraDemo"
            })
        if restoresModeJSON, let profile = CameraModeSettingsStore.shared.lastProfile {
            loadedSettings = profile.settings
            loadedSettings.resetHorizonForLaunch()
            loadedSettings.enforceAudioPolicy()
        }
        loadedSettings.restoreRideHUDRecordingOutputPreference()
        let launchArguments = ProcessInfo.processInfo.arguments
        Self.purgeUITestCaptureStagingIfRequested(arguments: launchArguments)
        let testInitialMode = launchArguments.firstIndex(of: "-ShotGuideInitialMode").flatMap {
            launchArguments.indices.contains($0 + 1)
                ? CameraMode(rawValue: launchArguments[$0 + 1])
                : nil
        }
        let launchRecovery = CameraLaunchJournal.recoveryState(loadedSettings: loadedSettings)
        settings = launchRecovery.settings
        settings.backgroundCompositionEnabled = CameraModeSettingsStore.backgroundCompositionEnabled
        // Restore the last mode before publishing the first UI frame. Runtime
        // graph preparation still checks hardware/resources and handles failures.
        modeVideoFormatMemory = Self.loadModeVideoFormatMemory()
        // Applied after `loadSettings` because it collapses an automatic
        // resolution to 1080p, which is not the device maximum.
        if !restoresModeJSON || (CameraModeSettingsStore.shared.lastProfile == nil
            && UserDefaults.standard.object(forKey: "camera.mode") == nil) {
            settings.applyLaunchDefaults { capability.supports($0) }
        }
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        // CRTPOS1006: explicit UI fixtures must survive automatic launch defaults.
        // Restore only supplied fields, and keep ordinary app preferences intact.
        if launchArguments.contains("-ShotGuideUITestNoPreferencePersistence") {
            if launchArguments.contains("-camera.video.resolution"),
               let requested = UserDefaults.standard.string(forKey: "camera.video.resolution")
                    .flatMap(CaptureVideoResolution.init(rawValue:)) {
                settings.videoResolution = requested
            }
            if launchArguments.contains("-camera.video.frameRate") {
                settings.frameRate = UserDefaults.standard.double(forKey: "camera.video.frameRate")
            }
            if launchArguments.contains("-camera.video.dual.front.resolution") {
                settings.dualFrontVideoResolution = loadedSettings.dualFrontVideoResolution
            }
            if launchArguments.contains("-camera.video.dual.front.frameRate") {
                settings.dualFrontFrameRate = UserDefaults.standard.double(forKey: "camera.video.dual.front.frameRate")
            }
            if launchArguments.contains("-camera.video.dual.back.resolution") {
                settings.dualBackVideoResolution = loadedSettings.dualBackVideoResolution
            }
            if launchArguments.contains("-camera.video.dual.back.frameRate") {
                settings.dualBackFrameRate = UserDefaults.standard.double(forKey: "camera.video.dual.back.frameRate")
            }
        }
        #endif
        if restoresModeJSON, CameraModeSettingsStore.shared.profile(for: .video) != nil {
            needsInitialVideoDefaults = false
        }
        settings.enforceAudioPolicy()
        pendingRecoverySettings = launchRecovery.pendingSettings
        recoveryModeAvailable = launchRecovery.pendingSettings?.mode
        if let testInitialMode {
            settings.mode = testInitialMode
            settings.enforceAudioPolicy()
            pendingRecoverySettings = nil
            recoveryModeAvailable = nil
        }
        settings.mode = Self.migratingRemovedCameraMode(settings.mode)
        if var pending = pendingRecoverySettings {
            pending.mode = Self.migratingRemovedCameraMode(pending.mode)
            pendingRecoverySettings = pending
            recoveryModeAvailable = pending.mode
        }
        if let index = launchArguments.firstIndex(of: "-ShotGuideUITestCameraPosition"),
           launchArguments.indices.contains(index + 1),
           let position = CameraLensPosition(rawValue: launchArguments[index + 1]) {
            settings.position = position
            settings.lensID = nil
            settings.zoomFactor = 1
            needsInitialVideoDefaults = false
        }
#if targetEnvironment(simulator)
        if launchArguments.contains("-ShotGuideUITestEnhancedMicrophone") {
            settings.mode = .video
            settings.enhancedMicrophoneEnabled = true
            settings.enforceAudioPolicy()
            pendingRecoverySettings = nil
            recoveryModeAvailable = nil
        }
#endif
        if launchArguments.contains("-ShotGuideUITestRideHUDPreview") {
            settings.mode = .dualCapture
            settings.rideHUDEnabled = true
            settings.rideHUDStyle = .dashboard
            settings.enforceAudioPolicy()
            pendingRecoverySettings = nil
            recoveryModeAvailable = nil
            let timestamp = Date()
            rideLocationAuthorization = .authorizedWhenInUse
            rideLocation = RideLocationSnapshot(
                latitude: 37.566_48,
                longitude: 126.977_95,
                speedMetersPerSecond: 2.58,
                altitude: 21,
                horizontalAccuracy: 4,
                verticalAccuracy: 4,
                courseDegrees: 180,
                isFullAccuracy: true,
                timestamp: timestamp
            )
            rideTrack = [
                RideCoordinate(latitude: 37.567_20, longitude: 126.976_20),
                RideCoordinate(latitude: 37.566_90, longitude: 126.976_85),
                RideCoordinate(latitude: 37.566_65, longitude: 126.977_42),
                RideCoordinate(latitude: 37.566_48, longitude: 126.977_95),
                RideCoordinate(latitude: 37.566_22, longitude: 126.978_70)
            ]
            rideTelemetry = RideTelemetryState(
                timestamp: timestamp,
                latitude: 37.566_48,
                longitude: 126.977_95,
                speedMetersPerSecond: 2.58,
                altitudeMeters: 21,
                horizontalAccuracy: 4,
                courseDegrees: 180,
                distanceMeters: 0,
                gradePercent: 3,
                elapsedSeconds: 0,
                recordingMetrics: launchArguments.contains("-ShotGuideUITestHUDLongPace")
                    ? .init(distanceMeters: 10, elapsedSeconds: 291.24) : .init()
            )
        }
        let soakProfile = CameraReliabilitySoakProfile.requested(arguments: launchArguments)
        if let soakProfile {
            soakProfile.apply(to: &settings)
            settings.enforceAudioPolicy()
            CameraDiagnostics.shared.record("reliability_soak_profile_requested", fields: [
                "profile": soakProfile.rawValue,
                "front_resolution": soakProfile.resolution.rawValue,
                "front_frame_rate": String(soakProfile.frameRate),
                "back_resolution": soakProfile.resolution.rawValue,
                "back_frame_rate": String(soakProfile.frameRate)
            ])
        }
        settings.enforcePortraitColorAdaptation()
        settings = Self.settingsByEnforcingHorizonLockHDRCompatibility(settings)
        if launchRecovery.pendingSettings != nil {
            Self.saveSettings(Self.settingsByEnforcingHorizonLockHDRCompatibility(
                launchRecovery.settings
            ))
        }
        dualPreviewConfiguration = Self.loadDualPreviewConfiguration()
        for pane in MultiCamPreviewPane.allCases {
            if let raw = UserDefaults.standard.string(forKey: "camera.multicam.rotation.\(pane.rawValue)"),
               let rotation = CameraSensorRotation(rawValue: raw) {
                dualPaneRotations[pane] = rotation
            }
        }
        dualAspectPreviewConfiguration = Self.loadDualAspectPreviewConfiguration()
        multiCameraLayout = MultiCameraLayout.restored(
            rawValue: testInitialMode == nil ? UserDefaults.standard.string(forKey: "camera.multicam.layout") : nil,
            legacyMode: settings.mode, previewMode: dualPreviewConfiguration.mode,
            verticalFirst: dualAspectPreviewConfiguration.verticalPaneFirst
        )
        if testInitialMode == nil,
           (!restoresModeJSON || CameraModeSettingsStore.shared.profile(for: settings.mode) == nil),
           settings.mode == .dualCapture,
           multiCameraLayout.engineMode == .dualAspect {
            settings.mode = .dualAspect
            Self.saveSettings(settings)
        }
        if let storedLayout = UserDefaults.standard.string(forKey: "camera.multiPhoto.previewLayout"),
           let layout = MultiPhotoPreviewLayout(rawValue: storedLayout) {
            multiPhotoPreviewLayout = [.grid2x2, .heroPlusThree].contains(layout) ? .rearThree : layout
        }
        let storedRoles = UserDefaults.standard.stringArray(forKey: "camera.multiPhoto.selectedRoles")?
            .compactMap(MultiCameraRole.init(rawValue:)) ?? []
        let rearRoles = Set(MultiPhotoProductionResultPolicy.allowedRoles)
        let restoredRoles = Set(storedRoles).intersection(rearRoles)
        selectedMultiPhotoRoles = restoredRoles.isEmpty ? rearRoles : restoredRoles
        if launchArguments.contains("-ShotGuideSelectAllMultiPhotoRoles") {
            selectedMultiPhotoRoles = rearRoles
        }
        // Existing preferences seed the first JSON profile.
        selectedLUTIdentifier = restoresModeJSON
            ? (UserDefaults.standard.string(forKey: "camera.lut.identifier") ?? "identity")
            : "identity"
        lutIntensity = UserDefaults.standard.object(forKey: "camera.lut.intensity") as? Double ?? 1
        if Self.shouldPersistCapturePreferences(arguments: launchArguments) {
            var migrated = RegionalLUTPreference()
            migrated.backgroundIdentifier = selectedLUTIdentifier
            migrated.backgroundIntensity = lutIntensity
            migrated.allIdentifier = selectedLUTIdentifier
            migrated.allIntensity = lutIntensity
            if let data = try? JSONEncoder().encode(migrated) {
                for mode in [CameraMode.portrait, .cinematic] {
                    let key = "camera.lut.regions.\(mode.rawValue)"
                    if UserDefaults.standard.object(forKey: key) == nil {
                        UserDefaults.standard.set(data, forKey: key)
                    }
                }
            }
        }
        if restoresModeJSON, let profile = CameraModeSettingsStore.shared.profile(for: settings.mode) {
            restoreModeProfileExtras(profile)
        }
        locationTaggingStatus = locationService.statusText
        rideLocationAuthorization = locationService.authorizationStatus
        locationService.statusDidChange = { [weak self] status in
            guard let self else { return }
            self.locationTaggingStatus = status
            self.rideLocationAuthorization = self.locationService.authorizationStatus
        }
        locationService.locationDidChange = { [weak self] location in
            self?.updateRideLocation(location)
        }
        // MAPDIR1005: compass ticks update direction without re-consuming GPS
        // (which would otherwise filter speed repeatedly and change distance).
        locationService.mapDirectionDidChange = { [weak self] in
            guard let self else { return }
            // A mode tap is independent of GPS availability. The timeline still
            // requires its own valid geographic fix before displaying a map.
            if self.isRecordingRideTelemetry, !self.recordingUsesScreenCapture {
                self.recordingRideTelemetryTimeline.appendMapDirection(
                    atHostSeconds: Self.currentHostTimeSeconds,
                    headingDegrees: self.locationService.currentHeadingDegrees(),
                    orientation: self.locationService.mapOrientation)
            }
            guard let updated = self.locationService.applyingMapDirection(
                to: self.rideLocation, telemetry: self.rideTelemetry
            ) else { return }
            self.rideLocation = updated.location
            self.rideTelemetry = updated.telemetry
            if let telemetry = updated.telemetry {
                self.recordingCompositionSession?.updateTelemetry(telemetry)
            }
        }
        audioWaveformMeter.setObserver { [weak self] snapshots in
            Task { @MainActor [weak self] in
                self?.handleAudioWaveformSnapshots(snapshots)
            }
        }
        multiPhotoCaptureService.eventHandler = { [weak self] event, fields in
            CameraDiagnostics.shared.record("multi_photo_service_" + event, fields: fields)
            if event == "photo_dimensions_applied",
               let rawRole = fields["role"], let role = MultiCameraRole(rawValue: rawRole),
               let width = fields["width"].flatMap(Int.init),
               let height = fields["height"].flatMap(Int.init), width > 0, height > 0 {
                Task { @MainActor [weak self] in
                    self?.multiPhotoAppliedResolutions[role] = CGSize(width: width, height: height)
                }
            }
            if event == "preview_phase_advanced" {
                let keys = [
                    "phase", "roles", "preserved_roles", "exiting_roles", "entering_roles",
                    "generation", "preserved_pts_gap_frames", "preserved_pts_within_two_frames",
                    "commit_start_to_first_pts_ms", "commit_to_first_pts_ms",
                    "commit_to_first_pts_ewma_ms", "commit_to_first_pts_p95_ms"
                ]
                let readback = (["state=advanced"] + keys.compactMap { key in
                    fields[key].map { "\(key)=\($0)" }
                }).joined(separator: ";")
                Task { @MainActor [weak self] in
                    self?.multiPhotoTransitionReadbackValue = readback
                }
                return
            }
            if event == "preview_front_refresh_failed" || event == "preview_phase_failed" {
                Task { @MainActor [weak self] in
                    self?.handleMultiPhotoServiceFailure(event: event, fields: fields)
                }
            }
        }
        multiPhotoCaptureService.previewFrameHandler = { [weak self] role, data, _ in
            Task { @MainActor [weak self] in
                guard let self, let image = UIImage(data: data) else { return }
                self.multiPhotoThumbnails[role] = image
            }
        }
        multiPhotoCaptureService.previewCompositionFrameHandler = { [weak self] role, data, clock, generation in
            Task { @MainActor [weak self] in
                self?.receiveMultiPhotoCompositionPreview(
                    role: role,
                    data: data,
                    timestamp: clock,
                    generation: generation
                )
            }
        }
        multiPhotoCaptureService.previewPlanHandler = { [weak self] plan, sequence in
            Task { @MainActor [weak self] in
                guard let self,
                      self.isLifecycleActive,
                      self.settings.mode == .multiPhoto,
                      sequence > self.latestMultiPhotoPreviewPlanSequence else { return }
                self.latestMultiPhotoPreviewPlanSequence = sequence
                if self.multiPhotoPreviewPlan != plan {
                    self.resetMultiPhotoCompositionPreview(
                        state: "waiting_for_three_live_frames",
                        reason: "preview_plan_changed"
                    )
                }
                self.multiPhotoPreviewPlan = plan
                self.updateMultiPhotoCompositionPreviewState(for: plan)
            }
        }
        multiPhotoCaptureService.focusStateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                self?.multiPhotoFocusStates[state.role] = state
            }
        }
        let rasterState = OSAllocatedUnfairLock(initialState: CGSize.zero)
        sensorDriver.addLiveFrameHandler { @Sendable [weak self] buffer, _ in
            let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
            let changed = rasterState.withLock { previous in
                guard previous != size else { return false }
                previous = size
                return true
            }
            if changed {
                Task { @MainActor [weak self] in self?.processedPreviewRaster = size }
            }
        }
        beginDeviceOrientationNotifications()
        observeSessionNotifications()
        refreshResourceHealth()
        remoteCoordinator = CameraRemoteCoordinator(camera: self)
        updateSystemCameraContext()
        photoLibrarySync.onThumbnail = { [weak self] thumbnail in
            guard let thumbnail else { return }
            self?.recentThumbnail = thumbnail
        }
        startAirPodsMicrophoneMonitoring()
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        // QRLIVE1018C: show the preview QR chip without a camera-visible code (UI fixture only).
        if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestFakeLiveQR") {
            liveQRCodes = PhotoQRCodePayload.unique(["https://www.apple.com"])
        }
        #endif
        liveQRCodeTask = Task { [weak self, stream = captureService.liveQRCodes] in
            for await codes in stream {
                guard let self, !Task.isCancelled else { return }
                #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
                if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestFakeLiveQR") { continue }
                #endif
                let next = settings.mode.isPhotoMode ? PhotoQRCodePayload.unique(codes) : []
                if liveQRCodes != next {
                    liveQRCodes = next
                    if !next.isEmpty {
                        CameraDiagnostics.shared.record("live_qr_detected", fields: [
                            "mode": settings.mode.rawValue, "count": String(next.count),
                            "has_url": String(next.contains { $0.url != nil })
                        ])
                    }
                }
            }
        }
        cinematicSubjectTask = Task { [weak self, stream = captureService.cinematicSubjects] in
            for await subjects in stream {
                guard let self, !Task.isCancelled else { return }
                let next = settings.mode == .cinematic ? subjects : []
                if cinematicSubjectStore.subjects != next { cinematicSubjectStore.subjects = next }
            }
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                await self.captureService.setAudioWaveformMeter(self.audioWaveformMeter)
                await self.captureService.setEnhancedMicrophoneObserver { [weak self] status in
                    Task { @MainActor [weak self] in self?.enhancedMicrophoneStatus = status }
                }
                await self.captureService.setHorizonLockFailureObserver { [weak self] message in
                    Task { @MainActor [weak self] in
                        self?.handleHorizonLockRuntimeFailure(message)
                    }
                }
                await self.multiCamService.setAudioWaveformMeter(self.audioWaveformMeter)
                await self.dualAspectLensService.setAudioWaveformMeter(self.audioWaveformMeter)
                self.availableLUTs = try await self.lutLibrary.load()
                if !self.availableLUTs.contains(where: { $0.id == self.selectedLUTIdentifier }) {
                    self.selectedLUTIdentifier = "identity"
                }
                self.reconcileGlobalLUTSelection()
                self.refreshPreviewFrameDeliveryAfterControlChange()
                await self.resumePendingMultiPhotoProcessingIfNeeded()
            } catch {
                CameraDiagnostics.shared.record(error: error, event: "lut_library_load_failed")
            }
        }
        CameraDiagnostics.shared.record("camera_controller_initialized", fields: [
            "initial_mode": settings.mode.rawValue,
            "recovered_unclean_launch": String(launchRecovery.recoveredFromUncleanLaunch),
            "pending_recovery_mode": recoveryModeAvailable?.rawValue ?? "none",
            "camera_authorization": CameraHardwareDiscovery
                .authorizationState(for: .video).rawValue,
            "microphone_authorization": CameraHardwareDiscovery
                .authorizationState(for: .audio).rawValue
        ])
        observeModePreferences()
        CameraDiagnostics.shared.startReliabilitySoakIfRequested()
    }

    deinit {
        CameraProcessingActivity.shared.setRecording(false, owner: ObjectIdentifier(self))
        let orientationNotificationsActive = deviceOrientationNotificationsActive
        let sensorShutdownTaskID = sensorShutdownBackgroundTaskID
        let levelMonitor = levelMonitor
        let locationService = locationService
        lifecycleTasks.cancelStartup()
        horizonLockRuntimeRecoveryTask?.cancel()
        captureTaskCoordinator.cancel()
        sensorRAWReviewTask?.cancel()
        multiPhotoProcessingTask?.cancel()
        multiPhotoCompositionPreviewTask?.cancel()
        simulatedApertureTask?.cancel()
        multiPhotoCaptureService.setCompositionPreviewEnabled(false)
        multiPhotoCaptureService.clearHandlers()
        exposureTask?.cancel()
        zoomTask?.cancel()
        cinematicSubjectTask?.cancel()
        dualResourceMonitorTask?.cancel()
        recordingStartCoordinator.cancel()
        pendingVideoSaveTask?.cancel()
        recentVideoThumbnailTask?.cancel()
        diagnosticsUploadTask?.cancel()
        deferredControlTask?.cancel()
        recordingTimer?.invalidate()
        photoLibrarySync.stop()
        CoreMotionHorizonLockSource.cancelPrefetch()
        sessionObservers.forEach(NotificationCenter.default.removeObserver)
        Task { @MainActor in
            levelMonitor.stop()
            locationService.update(enabled: false, active: false)
            if orientationNotificationsActive {
                UIDevice.current.endGeneratingDeviceOrientationNotifications()
            }
            if sensorShutdownTaskID != .invalid {
                UIApplication.shared.endBackgroundTask(sensorShutdownTaskID)
            }
        }
    }

    static func isEnabledProductMode(_ mode: CameraMode) -> Bool {
        mode != .spatialPhoto && mode != .spatialVideo && mode != .pano
    }

    static func migratingRemovedCameraMode(_ mode: CameraMode) -> CameraMode {
        switch mode {
        case .spatialPhoto, .pano: .photo // PANDEL1001: preserve legacy decoding.
        case .spatialVideo: .video
        default: mode
        }
    }

    var availableModes: [CameraMode] {
        capability.availableModes.filter(Self.isEnabledProductMode)
    }

    var availableLenses: [CameraLens] {
        if settings.usesMultiCamSession {
            return capability.lenses.filter {
                $0.position == .back
                    && availableDualBackCameraIDs.contains($0.id)
                    && !$0.isVirtualDevice
            }.sorted { $0.nativeZoomFactor < $1.nativeZoomFactor }
        }
        return capability.lenses.filter { $0.position == settings.position }
    }

    var activePreviewLUT: CameraLUTItem? {
        if supportsRegionalLUT {
            let value = regionalLUTPreference
            if value.usesRegions {
                return nil
            }
            return value.allIntensity > 0
                ? availableLUTs.first { $0.id == value.allIdentifier && !$0.isIdentity } : nil
        }
        guard selectedLUTIdentifier != "identity", lutIntensity > 0 else { return nil }
        return availableLUTs.first { $0.id == selectedLUTIdentifier }
    }

    var activeDualPreviewLUT: CameraLUTItem? {
        guard let lut = activePreviewLUT else { return nil }
        return resourceHealth.thermalState == "critical"
            || resourceHealth.memoryPressure.lowercased() == "critical" ? nil : lut
    }

    var sensorRAWCaptureSelected: Bool {
        settings.mode == .photo && settings.photoCodec == .raw
    }

    var sensorRAWCaptureAvailable: Bool {
        settings.mode == .photo && capability.supportsRAW
    }

    nonisolated static func requiresLUTPreviewFrames(
        identifier: String,
        intensity: Double
    ) -> Bool {
        identifier != "identity" && intensity > 0
    }

    nonisolated static func videoOutputURLs(
        processed: [URL],
        processingOriginals: [URL],
        storagePolicy: CaptureOutputStoragePolicy
    ) -> [URL] {
        let candidates = storagePolicy == .originalAndProcessed
            ? processed + processingOriginals
            : processed
        var seen = Set<URL>()
        return candidates.filter { seen.insert($0.standardizedFileURL).inserted }
    }

    private var selectedLUTRequiresPreviewFrames: Bool {
        if supportsRegionalLUT {
            return regionalLUTPreference.requiresPreviewFrames
        }
        return Self.requiresLUTPreviewFrames(
            identifier: selectedLUTIdentifier,
            intensity: lutIntensity
        )
    }

    private func singlePreviewFrameDeliveryRequired(for configuration: ShotGuideCaptureSettings) -> Bool {
        let analysisEnabled = configuration.histogramEnabled
            || configuration.zebraEnabled
            || configuration.focusPeakingEnabled
            || configuration.waveformEnabled
            || configuration.rgbParadeEnabled
            || configuration.vectorscopeEnabled
        let portraitLightingEnabled = configuration.mode == .portrait
            && configuration.photoCodec != .raw && !configuration.livePhotoEnabled
            && configuration.portraitLightingEffect != .natural
            && configuration.portraitLightingIntensity > 0
        let apertureEnabled = configuration.mode == .portrait
            ? configuration.photoCodec != .raw && !configuration.livePhotoEnabled
                && configuration.portraitEffects.effectiveApertureFNumber != nil
                && !capability.hardwareApertureStatus.isSupported
            : configuration.softwareApertureEnabled && !capability.hardwareApertureStatus.isSupported
        return SingleCameraPreviewFrameDeliveryPolicy.requiresSoftwarePreviewFrames(
            mode: configuration.isSingleSensorCreator ? .video : configuration.mode,
            dualAspectUsesIndependentLenses:
                dualAspectPreviewConfiguration.lensConfiguration.usesIndependentLenses,
            horizonLockEnabled: configuration.horizonLockMode.isEnabled,
            lutRequiresFrames: selectedLUTRequiresPreviewFrames,
            qualityLabEnabled: qualityLabEnabled,
            analysisOverlaysEnabled: analysisEnabled,
            portraitLightingEnabled: portraitLightingEnabled,
            softwareApertureEnabled: apertureEnabled,
            stabilizedVideoPreviewEnabled: configuration.stabilizedSingleCameraPreviewEnabled
        )
    }

    // PIPSC1015A: a screen-recording take explicitly selects the software preview
    // surface. Persisted HW-only preference and normal native capture stay intact.
    var dualPreviewProcessingMode: MultiCamProcessingMode {
        recordingUsesScreenCapture ? .softwareAndHardware : settings.multiCamProcessingMode
    }

    private func multiCamPreviewFrameDeliveryRequired(for configuration: ShotGuideCaptureSettings) -> Bool {
        MultiCameraPreviewFrameDeliveryPolicy.requiresSoftwarePreviewFrames(
            isMultiCameraMode: configuration.usesMultiCamSession,
            softwarePreviewSelected: recordingUsesScreenCapture || configuration.multiCamProcessingMode == .softwareAndHardware,
            previewEffectsRequireFrames: activeDualPreviewLUT != nil && selectedLUTRequiresPreviewFrames
        )
    }

    private func applyPreviewFrameDeliveryPolicy(for configuration: ShotGuideCaptureSettings) {
        previewFrameDeliveryPolicyRequestedCount &+= 1
        // No composition card is displayed; per-sensor previews and capture remain active.
        let compositionPreviewEnabled = false
        multiPhotoCaptureService.setCompositionPreviewEnabled(compositionPreviewEnabled)
        if !compositionPreviewEnabled,
           (multiPhotoCompositionPreviewState != "disabled"
                || multiPhotoCompositionPreviewTask != nil
                || !latestMultiPhotoCompositionSamples.isEmpty
                || multiPhotoCompositionPreviewImage != nil) {
            resetMultiPhotoCompositionPreview(state: "disabled", reason: "composition_disabled")
        }
        let singleEnabled = singlePreviewFrameDeliveryRequired(for: configuration)
        let multiCamEnabled = multiCamPreviewFrameDeliveryRequired(for: configuration)
        // Quality Lab reads full-rate current/recent snapshots outside preview handlers.
        let singleCopyPolicy: CameraPreviewFrameCopyPolicy =
            singleEnabled && !qualityLabEnabled
                ? .thermalLimitedPreview
                : .fullRate
        let multiCamCopyPolicy: CameraPreviewFrameCopyPolicy =
            multiCamEnabled && !recordingUsesScreenCapture ? .thermalLimitedPreview : .fullRate
        let dualAspectIndependentPreviewRequired =
            configuration.mode == .dualAspect
                && dualAspectPreviewConfiguration.lensConfiguration.usesIndependentLenses
        let dualAspectCopyPolicy: CameraPreviewFrameCopyPolicy =
            dualAspectIndependentPreviewRequired ? .thermalLimitedPreview : .fullRate
        let singleResolution = capability.activeVideoResolution ?? configuration.videoResolution
        let frontResolution = appliedDualVideoConfiguration?.applied.resolution(for: .front)
            ?? configuration.dualFrontVideoResolution
        let backResolution = appliedDualVideoConfiguration?.applied.resolution(for: .back)
            ?? configuration.dualBackVideoResolution
        let preferredBuffers = CameraDiagnostics.shared.resourceAllocationPlan?.preferredBufferedFrames ?? 2
        let maximumBufferCount = min(8, max(4, preferredBuffers))
        let signature = PreviewFrameDeliveryPolicySignature(
            lifecycleGeneration: lifecycleGeneration,
            sessionActive: hasActiveCaptureSession,
            mode: configuration.mode,
            frameRate: configuration.frameRate,
            singleEnabled: singleEnabled,
            singleCopyPolicy: singleCopyPolicy,
            multiCamEnabled: multiCamEnabled,
            multiCamCopyPolicy: multiCamCopyPolicy,
            dualAspectIndependent: dualAspectIndependentPreviewRequired,
            dualAspectCopyPolicy: dualAspectCopyPolicy,
            singleResolution: singleResolution,
            frontResolution: frontResolution,
            backResolution: backResolution,
            maximumBufferCount: maximumBufferCount
        )
        guard appliedPreviewFrameDeliveryPolicy != signature else {
            previewFrameDeliveryPolicyNoOpCount &+= 1
            sensorBufferPoolReadbackValue = sensorDriver.bufferPoolReadbackValue
            CameraDiagnostics.shared.record("preview_frame_delivery_policy", fields: [
                "outcome": "no_op",
                "mode": configuration.mode.rawValue,
                "single_enabled": String(singleEnabled),
                "single_copy_policy": String(describing: singleCopyPolicy),
                "multicam_enabled": String(multiCamEnabled),
                "multicam_copy_policy": String(describing: multiCamCopyPolicy),
                "dual_aspect_independent_preview": String(dualAspectIndependentPreviewRequired),
                "dual_aspect_copy_policy": String(describing: dualAspectCopyPolicy),
                "reason": "same_signature",
                "requested_count": String(previewFrameDeliveryPolicyRequestedCount),
                "applied_count": String(previewFrameDeliveryPolicyAppliedCount),
                "no_op_count": String(previewFrameDeliveryPolicyNoOpCount)
            ])
            return
        }
        sensorDriver.setFrameCopyPolicy(singleCopyPolicy)
        dualFrontSensorDriver.setFrameCopyPolicy(multiCamCopyPolicy)
        dualBackSensorDriver.setFrameCopyPolicy(multiCamCopyPolicy)
        dualAspectLensService.verticalSensorDriver.setFrameCopyPolicy(dualAspectCopyPolicy)
        dualAspectLensService.horizontalSensorDriver.setFrameCopyPolicy(dualAspectCopyPolicy)
        sensorDriver.setFrameDeliveryEnabled(singleEnabled)
        dualFrontSensorDriver.setFrameDeliveryEnabled(multiCamEnabled)
        dualBackSensorDriver.setFrameDeliveryEnabled(multiCamEnabled)
        if singleEnabled, hasActiveCaptureSession {
            prepareSensorBufferPool(
                for: sensorDriver,
                resolution: singleResolution
            )
        }
        if multiCamEnabled, hasActiveCaptureSession {
            prepareSensorBufferPool(
                for: dualFrontSensorDriver,
                resolution: frontResolution
            )
            prepareSensorBufferPool(
                for: dualBackSensorDriver,
                resolution: backResolution
            )
        }
        let singlePoolReady = !singleEnabled || !hasActiveCaptureSession
            || sensorDriver.bufferPoolReadbackValue.hasPrefix("state=ready")
        let frontPoolReady = !multiCamEnabled || !hasActiveCaptureSession
            || dualFrontSensorDriver.bufferPoolReadbackValue.hasPrefix("state=ready")
        let backPoolReady = !multiCamEnabled || !hasActiveCaptureSession
            || dualBackSensorDriver.bufferPoolReadbackValue.hasPrefix("state=ready")
        appliedPreviewFrameDeliveryPolicy = singlePoolReady && frontPoolReady && backPoolReady
            ? signature
            : nil
        sensorBufferPoolReadbackValue = sensorDriver.bufferPoolReadbackValue
        previewFrameDeliveryPolicyAppliedCount &+= 1
        CameraDiagnostics.shared.record("preview_frame_delivery_policy", fields: [
            "outcome": "applied",
            "mode": configuration.mode.rawValue,
            "single_enabled": String(singleEnabled),
            "single_copy_policy": String(describing: singleCopyPolicy),
            "multicam_enabled": String(multiCamEnabled),
            "multicam_copy_policy": String(describing: multiCamCopyPolicy),
            "dual_aspect_independent_preview": String(dualAspectIndependentPreviewRequired),
            "dual_aspect_copy_policy": String(describing: dualAspectCopyPolicy),
            "reason": singleEnabled || multiCamEnabled || dualAspectIndependentPreviewRequired
                ? "frame_consumer"
                : "native_preview_only",
            "pool_ready": String(singlePoolReady && frontPoolReady && backPoolReady),
            "requested_count": String(previewFrameDeliveryPolicyRequestedCount),
            "applied_count": String(previewFrameDeliveryPolicyAppliedCount),
            "no_op_count": String(previewFrameDeliveryPolicyNoOpCount)
        ])
    }

    private func refreshPreviewFrameDeliveryAfterControlChange() {
        guard isLifecycleActive else { return }
        let configuration = settings
        applyPreviewFrameDeliveryPolicy(for: configuration)
        guard hasActiveCaptureSession else { return }
        let singleEnabled = singlePreviewFrameDeliveryRequired(for: configuration)
        let generation = lifecycleGeneration
        previewFrameDeliveryControlRevision &+= 1
        let revision = previewFrameDeliveryControlRevision
        Task { [weak self] in
            guard let self else { return }
            guard isLifecycleActive,
                  lifecycleGeneration == generation,
                  previewFrameDeliveryControlRevision == revision else { return }
            await captureService.setVideoFrameSink(
                singleEnabled ? sensorDriver : nil,
                generation: CaptureGeneration(rawValue: UInt64(max(0, generation)))
            )
        }
    }

    private func updateLocationService(active: Bool) {
        let rideHUD = active
            && settings.mode == .dualCapture
            && settings.rideHUDEnabled
        if usesRideHUDPreviewFixture {
            return
        }
        locationService.update(
            enabled: settings.locationTaggingEnabled,
            active: active,
            rideHUD: rideHUD
        )
        if !rideHUD {
            rideLocation = nil
            rideTrack.removeAll(keepingCapacity: true)
            lastRideTrackLocation = nil
            rideTelemetry = nil
            // HUDREC1009: suspension clears GPS, while retaining this take's metrics.
            if isRecordingRideTelemetry || (settings.mode == .dualCapture && settings.rideHUDEnabled) {
                rideTelemetryReducer.clearLocation()
            } else {
                rideTelemetryReducer.reset()
            }
            if !isRecording {
                recordingRideTelemetryTimeline = RideTelemetryTimeline()
                isRecordingRideTelemetry = false
            }
        }
    }

    private func updateRideLocation(_ location: CLLocation?) {
        let now = Date() // HUDSPD1003: live and recorded acceptance share one clock.
        guard let location,
              RideHUDMapCameraPolicy.isUsableFix(
                latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                horizontalAccuracy: location.horizontalAccuracy,
                timestampSeconds: location.timestamp.timeIntervalSince1970,
                nowSeconds: now.timeIntervalSince1970
              ) else {
            rideLocation = nil
            rideTelemetryReducer.markLocationUnavailable()
            recordingCompositionSession?.updateTelemetry(nil)
            if isRecordingRideTelemetry, !recordingUsesScreenCapture {
                recordingRideTelemetryTimeline.markLocationUnavailable(atHostSeconds: Self.currentHostTimeSeconds)
            }
            return
        }

        rideLocation = RideLocationSnapshot(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            speedMetersPerSecond: location.speed >= 0 ? location.speed : nil,
            altitude: location.verticalAccuracy >= 0 ? location.altitude : nil,
            horizontalAccuracy: location.horizontalAccuracy,
            verticalAccuracy: location.verticalAccuracy >= 0 ? location.verticalAccuracy : nil,
            courseDegrees: location.course >= 0 ? location.course : nil,
            isFullAccuracy: locationService.isFullAccuracy,
            timestamp: location.timestamp,
            headingDegrees: locationService.currentHeadingDegrees(at: now)
        )

        let input = RideTelemetryInput(
            timestamp: location.timestamp,
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            speedMetersPerSecond: location.speed >= 0 ? location.speed : nil,
            altitudeMeters: location.verticalAccuracy >= 0 ? location.altitude : nil,
            horizontalAccuracy: location.horizontalAccuracy,
            verticalAccuracy: location.verticalAccuracy >= 0 ? location.verticalAccuracy : nil,
            courseDegrees: location.course >= 0 ? location.course : nil,
            isFullAccuracy: locationService.isFullAccuracy
        )
        if var telemetry = rideTelemetryReducer.consume(
            input,
            now: now
        ) {
            telemetry.accelerationG = levelMonitor.isAvailable ? levelMonitor.userAccelerationG : nil
            telemetry.headingDegrees = locationService.currentHeadingDegrees(at: now)
            telemetry.mapOrientation = locationService.mapOrientation
            rideTelemetry = telemetry
            recordingCompositionSession?.updateTelemetry(telemetry)
            if isRecordingRideTelemetry, !recordingUsesScreenCapture {
                recordingRideTelemetryTimeline.append(RideTelemetryTimelineSample(
                    hostTimeSeconds: Self.currentHostTimeSeconds,
                    state: telemetry
                ))
                recordingRideTelemetryTimeline.appendMapDirection(
                    atHostSeconds: Self.currentHostTimeSeconds, headingDegrees: telemetry.headingDegrees,
                    orientation: locationService.mapOrientation)
            }
        }

        let shouldAppendTrackPoint: Bool
        if let lastRideTrackLocation {
            shouldAppendTrackPoint = location.distance(from: lastRideTrackLocation) >= 2
        } else {
            shouldAppendTrackPoint = true
        }
        if shouldAppendTrackPoint {
            rideTrack.append(
                RideCoordinate(
                    latitude: location.coordinate.latitude,
                    longitude: location.coordinate.longitude
                )
            )
            if rideTrack.count > 300 {
                rideTrack.removeFirst(rideTrack.count - 300)
            }
            lastRideTrackLocation = location
        }
    }

    private static var currentHostTimeSeconds: Double {
        CMClockGetTime(CMClockGetHostTimeClock()).seconds
    }

    func updateRideHUDMapOrientation(_ orientation: RideHUDMapOrientation) {
        locationService.updateMapOrientation(orientation)
    }

    private func beginRecordingFinalizationBackgroundTask() {
        recordingFinalizationCoordinator.beginBackgroundTask {
            UIApplication.shared.beginBackgroundTask(
                withName: "ShotGuide Recording Finalization"
            ) {
                CameraDiagnostics.shared.record("recording_finalization_background_time_expired")
            }
        }
    }

    private func endRecordingFinalizationBackgroundTask() {
        recordingFinalizationCoordinator.endBackgroundTask {
            UIApplication.shared.endBackgroundTask($0)
        }
    }

    private func beginDeviceOrientationNotifications() {
        guard !deviceOrientationNotificationsActive else { return }
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        deviceOrientationNotificationsActive = true
        updatePhysicalDeviceOrientation()
    }

    private func endDeviceOrientationNotifications() {
        guard deviceOrientationNotificationsActive else { return }
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
        deviceOrientationNotificationsActive = false
    }

    @discardableResult
    private func beginSensorShutdownBackgroundTask() -> UInt64 {
        sensorShutdownBackgroundTaskGeneration &+= 1
        let generation = sensorShutdownBackgroundTaskGeneration
        guard sensorShutdownBackgroundTaskID == .invalid else { return generation }
        sensorShutdownBackgroundTaskID = UIApplication.shared.beginBackgroundTask(
            withName: "ShotGuide Sensor Shutdown"
        ) { [weak self] in
            CameraDiagnostics.shared.record("sensor_shutdown_background_time_expired")
            Task { @MainActor [weak self] in
                self?.endSensorShutdownBackgroundTask()
            }
        }
        return generation
    }

    private func endSensorShutdownBackgroundTask(generation: UInt64? = nil) {
        guard generation == nil || generation == sensorShutdownBackgroundTaskGeneration,
              sensorShutdownBackgroundTaskID != .invalid else { return }
        let identifier = sensorShutdownBackgroundTaskID
        sensorShutdownBackgroundTaskID = .invalid
        UIApplication.shared.endBackgroundTask(identifier)
    }

    private func invalidateCaptureTask(resetBusy: Bool = false) {
        captureTaskCoordinator.invalidate()
        if resetBusy { isBusy = false }
    }

    private func beginMultiPhotoProcessing() -> MultiPhotoProcessingIdentity {
        multiPhotoProcessingSequence &+= 1
        let identity = MultiPhotoProcessingIdentity(
            lifecycleGeneration: lifecycleGeneration,
            sequence: multiPhotoProcessingSequence
        )
        activeMultiPhotoProcessingIdentity = identity
        return identity
    }

    private func ownsMultiPhotoProcessing(_ identity: MultiPhotoProcessingIdentity) -> Bool {
        Self.isCurrentMultiPhotoProcessing(
            identity,
            activeIdentity: activeMultiPhotoProcessingIdentity,
            lifecycleGeneration: lifecycleGeneration
        )
    }

    private func invalidateMultiPhotoProcessingPresentation() {
        activeMultiPhotoProcessingIdentity = nil
        countdown = nil
        multiPhotoProgress = nil
        multiPhotoCaptureReadbackValue = "state=idle"
        multiPhotoHorizonAngleReadbackValue = "state=idle"
    }

    func start() {
        beginDeviceOrientationNotifications()
        endRecordingFinalizationBackgroundTask()
        endSensorShutdownBackgroundTask()
        if !isLifecycleActive { runtimeRecoveryAttempts = 0; hasAttemptedSafeModeFallback = false }
        isLifecycleActive = true
        updateLocationService(active: true)
        retryPendingDualCapturePhotoSavesIfNeeded()
        startCapture()
    }

    func resumePreview() {
        guard screenRecordingRecovery == nil else { return }
        beginDeviceOrientationNotifications()
        endRecordingFinalizationBackgroundTask()
        endSensorShutdownBackgroundTask()
        if !isLifecycleActive { runtimeRecoveryAttempts = 0; hasAttemptedSafeModeFallback = false }
        isLifecycleActive = true
        updateLocationService(active: true)
        retryPendingDualCapturePhotoSavesIfNeeded()
        if hasActiveCaptureSession {
            CameraLaunchJournal.markClean()
            levelMonitor.start()
            CameraDiagnostics.shared.record("camera_preview_resumed_after_interruption", fields: [
                "graph": activeCaptureGraph.rawValue,
                "mode": settings.mode.rawValue
            ])
            return
        }
        startCapture()
    }

    func suspendForBackground() {
        // OMNMX1015A: iCloud itself owns the transfer; optional progress polling
        // must not keep running after the camera leaves the foreground.
        diagnosticsUploadTask?.cancel()
        diagnosticsUploadTask = nil
        persistModeProfile()
        performanceTask?.cancel()
        let shutdownBackgroundGeneration = beginSensorShutdownBackgroundTask()
        endDeviceOrientationNotifications()
        CoreMotionHorizonLockSource.cancelPrefetch()
        updateLocationService(active: false)
        levelMonitor.stop()
        cancelPriorityProcessing()
        invalidateHorizonLockPreflight()
        guard isLifecycleActive else {
            if let previousShutdown = shutdownTask {
                shutdownTask = Task { [self] in
                    await previousShutdown.value
                    endSensorShutdownBackgroundTask(generation: shutdownBackgroundGeneration)
                }
            } else {
                endSensorShutdownBackgroundTask(generation: shutdownBackgroundGeneration)
            }
            return
        }
        if isRecording || recordingFinalizeTask != nil {
            beginRecordingFinalizationBackgroundTask()
        }
        if isRecording, recordingFinalizeTask == nil {
            stopRecording(deferPhotoLibrarySave: settings.usesMultiCamSession)
        }
        guard startupTask == nil, hasActiveCaptureSession else {
            stopCaptureSession(backgroundTaskGeneration: shutdownBackgroundGeneration)
            return
        }
        let pendingRecordingStart = recordingStartTask
        recordingStartTask?.cancel()
        recordingStartTask = nil
        let pendingRecordingFinalization = recordingFinalizeTask
        let suspendedGraph = activeCaptureGraph
        isLifecycleActive = false
        isGraphRecoveryInProgress = false
        // The cancelled startup no longer owns this generation, so its defer cannot release busy.
        if isModeTransitioning { isBusy = false }
        isModeTransitioning = false
        hasActiveCaptureSession = false
        activeCaptureGraph = .none
        lifecycleGeneration &+= 1
        invalidateCaptureTask(resetBusy: true)
        invalidateMultiPhotoProcessingPresentation()
        dualResourceMonitorTask?.cancel()
        dualResourceMonitorTask = nil
        exposureTask?.cancel()
        exposureTask = nil
        deferredControlTask?.cancel()
        deferredControlTask = nil
        deferredCameraControl = nil
        audioWaveformMeter.reset()
        CameraDiagnostics.shared.record("camera_controller_suspended_for_background", fields: [
            "graph": suspendedGraph.rawValue,
            "mode": settings.mode.rawValue,
            "is_recording": String(isRecording)
        ])

        let previousShutdown = shutdownTask
        let suspendGeneration = lifecycleGeneration
        shutdownTask = Task { [self] in
            await previousShutdown?.value
            await pendingRecordingStart?.value
            await pendingRecordingFinalization?.value
            defer {
                endSensorShutdownBackgroundTask(generation: shutdownBackgroundGeneration)
            }
            guard !isLifecycleActive, lifecycleGeneration == suspendGeneration else { return }
            await resetAllCaptureResources(reason: "background")
            guard !isLifecycleActive, lifecycleGeneration == suspendGeneration else { return }
            endRecordingFinalizationBackgroundTask()
            CameraLaunchJournal.markClean()
            CameraDiagnostics.shared.record("camera_controller_background_suspension_settled", fields: [
                "generation": String(suspendGeneration)
            ])
        }
    }

    #if SHOTGUIDE_RECORDING_ACCEPTANCE
    // REC11T1004: an opt-in physical test may release the hot camera while
    // keeping its acceptance task alive. Normal lifecycle stop still cancels it.
    func pauseRecordingAcceptancePreviewForThermalHeadroom() -> Bool {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-ShotGuideUITestRecordingRepeat"),
              arguments.contains("-ShotGuideUITestNoPreferencePersistence"),
              !isRecording, !isBusy, !isModeTransitioning else { return false }
        stopCaptureSession(backgroundTaskGeneration: nil)
        return true
    }
    #endif

    func stop() {
        persistModeProfile()
        performanceTask?.cancel()
        let shutdownBackgroundGeneration = UIApplication.shared.applicationState == .active
            ? nil
            : beginSensorShutdownBackgroundTask()
        stopCaptureSession(backgroundTaskGeneration: shutdownBackgroundGeneration)
    }

    private func stopCaptureSession(backgroundTaskGeneration: UInt64?) {
        endDeviceOrientationNotifications()
        CoreMotionHorizonLockSource.cancelPrefetch()
        invalidateHorizonLockPreflight()
        if isRecording || recordingFinalizeTask != nil {
            beginRecordingFinalizationBackgroundTask()
        }
        if isRecording, recordingFinalizeTask == nil {
            stopRecording()
        }
        let pendingRecordingStart = recordingStartTask
        recordingStartTask?.cancel()
        recordingStartTask = nil
        let pendingRecordingFinalization = recordingFinalizeTask
        isLifecycleActive = false
        updateLocationService(active: false)
        isGraphRecoveryInProgress = false
        // The cancelled startup no longer owns this generation, so its defer cannot release busy.
        if isModeTransitioning { isBusy = false }
        isModeTransitioning = false
        hasActiveCaptureSession = false
        activeCaptureGraph = .none
        lifecycleGeneration &+= 1
        let pendingStartup = startupTask
        pendingStartup?.cancel()
        startupTask = nil
        invalidateCaptureTask(resetBusy: true)
        invalidateMultiPhotoProcessingPresentation()
        dualResourceMonitorTask?.cancel()
        dualResourceMonitorTask = nil
        deferredControlTask?.cancel()
        deferredControlTask = nil
        deferredCameraControl = nil
        levelMonitor.stop()
        audioWaveformMeter.reset()
        CameraDiagnostics.shared.record("camera_controller_stop", fields: [
            "mode": settings.mode.rawValue,
            "is_recording": String(isRecording)
        ])
        let previousShutdown = shutdownTask
        let stopGeneration = lifecycleGeneration
        shutdownTask = Task { [self] in
            await previousShutdown?.value
            await pendingStartup?.value
            await pendingRecordingStart?.value
            await pendingRecordingFinalization?.value
            defer {
                if let backgroundTaskGeneration {
                    endSensorShutdownBackgroundTask(generation: backgroundTaskGeneration)
                }
            }
            await resetAllCaptureResources(reason: "lifecycle_stop")
            guard !isLifecycleActive, lifecycleGeneration == stopGeneration else { return }
            endRecordingFinalizationBackgroundTask()
            CameraLaunchJournal.markClean()
            CameraDiagnostics.shared.record("camera_controller_stopped_cleanly", fields: [
                "generation": String(stopGeneration)
            ])
        }
    }

    func exportDiagnostics() {
        diagnosticsExportStatus = "진단 로그를 준비하고 있습니다."
        CameraDiagnostics.shared.record("diagnostics_export_requested", fields: [
            "mode": settings.mode.rawValue,
            "access_state": String(describing: accessState)
        ])
        Task { [weak self] in
            guard let self else { return }
            do {
                let packageURL = try CameraDiagnostics.shared.makePackage()
                do {
                    let result = try await Task.detached(priority: .utility) {
                        try ShotGuideDiagnosticsICloudExporter.export(packageURL: packageURL)
                    }.value
                    diagnosticsShareURL = nil
                    publishDiagnosticsStatus("BOKKI CAM 진단 로그를 iCloud Drive에 저장했습니다. 동기화 중입니다.")
                    CameraDiagnostics.shared.record("diagnostics_icloud_export_queued", fields: [
                        "filename": result.destinationURL.lastPathComponent,
                        "folder": ShotGuideDiagnosticsICloudExporter.folderName,
                        "container": ShotGuideDiagnosticsICloudExporter.containerIdentifier
                    ])
                    CameraDiagnostics.shared.record("diagnostics_icloud_save_completed", fields: [
                        "filename": result.destinationURL.lastPathComponent,
                        "folder": ShotGuideDiagnosticsICloudExporter.folderName
                    ])
                    monitorDiagnosticsUpload(at: result.destinationURL)
                } catch {
                    diagnosticsShareURL = packageURL
                    publishDiagnosticsStatus("iCloud Drive를 사용할 수 없어 로컬 공유 화면을 열었습니다.")
                    CameraDiagnostics.shared.record(
                        error: error,
                        event: "diagnostics_icloud_export_failed",
                        fields: ["local_package": packageURL.lastPathComponent]
                    )
                }
            } catch {
                diagnosticsExportStatus = nil
                publishError(error)
            }
        }
    }

    func dismissDiagnosticsShare() {
        diagnosticsShareURL = nil
    }

    private func handleAudioWaveformSnapshots(_ snapshots: [AudioWaveformSnapshot]) {
        if settings.mode == .video,
           !settings.enhancedMicrophoneEnabled,
           !Self.audioWaveformsMatchVideoCamera(snapshots, position: settings.position) {
            audioWaveforms = []
            return
        }
        guard !snapshots.isEmpty else {
            let enhanced = settings.mode == .video && settings.enhancedMicrophoneEnabled
            let shouldRetainDuringTransition = !enhanced && Self.shouldRetainAudioWaveforms(
                duringModeTransition: isModeTransitioning,
                targetMode: settings.mode,
                hasDisplayedWaveforms: !audioWaveforms.isEmpty
            )
            let shouldRetainForActiveVideoPresentation = isLifecycleActive
                && !enhanced
                && settings.mode.requiresVideoRecording
                && settings.mode != .timeLapse
                && !audioWaveforms.isEmpty
            if !shouldRetainDuringTransition && !shouldRetainForActiveVideoPresentation {
                audioWaveforms = []
            }
            audioWaveformSeenRoles.removeAll()
            audioWaveformTelemetryStartedUptime = 0
            audioWaveformTelemetrySnapshotCount = 0
            reliabilitySoakWaveformValue = "pending"
            return
        }

        let isFirstSampleForGeneration = audioWaveformSeenRoles.isEmpty
        audioWaveforms = snapshots
        if isFirstSampleForGeneration {
            CameraDiagnostics.shared.record("audio_waveform_first_sample_ready", fields: [
                "mode": settings.mode.rawValue,
                "route_count": String(snapshots.count),
                "route_prepared": String(microphoneReadiness.overallReadiness == .ready)
            ])
        }

        for snapshot in snapshots {
            let role = Self.audioWaveformRole(for: snapshot)
            guard audioWaveformSeenRoles.insert(role).inserted else { continue }
            CameraDiagnostics.shared.record("audio_waveform_route_live", fields: [
                "mode": settings.mode.rawValue,
                "role": role,
                "shared": String(snapshot.isShared),
                "rms_db": String(format: "%.1f", snapshot.rmsDecibels),
                "peak_db": String(format: "%.1f", snapshot.peakDecibels),
                "pts_seconds": String(format: "%.6f", snapshot.presentationTime)
            ])
        }

        let uptime = ProcessInfo.processInfo.systemUptime
        if audioWaveformTelemetryStartedUptime == 0 {
            audioWaveformTelemetryStartedUptime = uptime
        }
        audioWaveformTelemetrySnapshotCount += 1
        let telemetryDuration = uptime - audioWaveformTelemetryStartedUptime
        guard telemetryDuration >= 5 else { return }
        let timestamps = snapshots.map(\.presentationTime).filter { $0.isFinite && $0 > 0 }
        let ptsSkewMilliseconds: Double
        if let minimum = timestamps.min(), let maximum = timestamps.max() {
            ptsSkewMilliseconds = max(0, (maximum - minimum) * 1_000)
        } else {
            ptsSkewMilliseconds = 0
        }
        CameraDiagnostics.shared.record("audio_waveform_telemetry", fields: [
            "mode": settings.mode.rawValue,
            "route_count": String(snapshots.count),
            "clipping_routes": String(snapshots.filter(\.isClipping).count),
            "max_peak_db": String(format: "%.1f", snapshots.map(\.peakDecibels).max() ?? -80),
            "pts_skew_ms": String(format: "%.1f", ptsSkewMilliseconds),
            "ui_snapshot_hz": String(
                format: "%.1f",
                Double(audioWaveformTelemetrySnapshotCount) / telemetryDuration
            ),
            "thermal_state": Self.thermalStateName(ProcessInfo.processInfo.thermalState)
        ])
        if requestedReliabilitySoakProfile != nil {
            var sequences: [String: UInt64] = [:]
            for snapshot in snapshots {
                let role = Self.audioWaveformRole(for: snapshot)
                sequences[role] = max(sequences[role, default: 0], snapshot.updateSequence)
            }
            reliabilitySoakWaveformValue = sequences
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }
                .joined(separator: ";")
        }
        audioWaveformTelemetryStartedUptime = uptime
        audioWaveformTelemetrySnapshotCount = 0
    }

    private static func audioWaveformRole(for snapshot: AudioWaveformSnapshot) -> String {
        let route = snapshot.routeID.lowercased()
        if route.contains("front") { return "front" }
        if route.contains("back") { return "back" }
        if route.contains("unused") { return "unused" }
        return snapshot.isShared ? "shared" : "microphone"
    }

    private static func thermalStateName(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }

    func setMode(_ mode: CameraMode) {
        guard Self.isEnabledProductMode(mode) else { return }
        if startupTask != nil, accessState != .ready {
            deferCameraControl(.mode(mode))
            return
        }
        let resolvedMode = mode == .dualCapture ? multiCameraLayout.engineMode : mode
        if isCameraUIOnly {
            guard availableModes.contains(resolvedMode) else { return }
            var updated = settings
            updated.mode = resolvedMode
            applySettings(updated, requiresReconfiguration: false)
            return
        }
        invalidateHorizonLockPreflight()
        let isRequestedModeAvailable = availableModes.contains(resolvedMode)
        let modeChangeDecision = CameraModeChangePolicy.decision(
            requestedMode: resolvedMode,
            currentMode: settings.mode,
            isRequestedModeAvailable: isRequestedModeAvailable,
            isBusy: isBusy,
            isModeTransitioning: isModeTransitioning,
            isRecording: isRecording,
            isPanoramaCapturing: false
        )
        switch modeChangeDecision {
        case .deferUntilIdle:
            deferCameraControl(.mode(resolvedMode))
            return
        case .reject:
            CameraDiagnostics.shared.record("camera_mode_change_rejected", fields: [
                "requested": resolvedMode.rawValue,
                "current": settings.mode.rawValue,
                "busy": String(isBusy),
                "transitioning": String(isModeTransitioning),
                "recording": String(isRecording),
                "available": String(isRequestedModeAvailable)
            ])
            return
        case .unchanged:
            return
        case .change:
            break
        }
        CameraDiagnostics.shared.record("camera_mode_change_requested", fields: [
            "from": settings.mode.rawValue,
            "to": resolvedMode.rawValue
        ])
        persistModeProfile()
        pendingModeProfile = nil
        clearPendingLaunchRecovery()
        if modePreferencesEnabled, let profile = CameraModeSettingsStore.shared.profile(for: resolvedMode) {
            pendingModeProfile = profile
            var restored = profile.settings
            restored.backgroundCompositionEnabled = CameraModeSettingsStore.backgroundCompositionEnabled
            restored.horizonLockCaptureOrientation = nil
            restored.enforceAudioPolicy()
            restored.restoreRideHUDRecordingOutputPreference()
            applySettings(restored, restoringModePreferences: true)
            audioWaveformMeter.reset()
            return
        }
        var updated = settings
        updated.mode = resolvedMode
        // PORTRA1003: first-use Portrait starts with its own rendering defaults;
        // persisted profiles still restore every explicit choice above.
        if resolvedMode == .portrait {
            updated.portraitEffects = .init()
            updated.portraitLightingEffect = .natural
            updated.portraitLightingIntensity = 1
            updated.focusControlMode = .automatic
            updated.focusExposureLocked = false
            updated.photoCodec = .heif
            updated.livePhotoEnabled = false
        }
        updated.histogramEnabled = false
        updated.zebraEnabled = false
        updated.focusPeakingEnabled = false
        updated.waveformEnabled = false
        updated.rgbParadeEnabled = false
        updated.vectorscopeEnabled = false
        if resolvedMode != .cinematic { cinematicSubjectStore.subjects = [] }
        let selection = CameraModePolicyRegistry.standard.settingsBySelecting(
            resolvedMode,
            from: updated.contractSettings
        )
        updated.applyModeSelection(selection)
        if resolvedMode == .video, needsInitialVideoDefaults,
           let selection = Self.preferredDefaultVideoFormat(in: capability, hdrEnabled: updated.hdrEnabled) {
            updated.position = .back
            updated.lensID = selection.lensID
            updated.zoomFactor = 1
            updated.videoResolution = selection.resolution
            updated.frameRate = selection.frameRate
            needsInitialVideoDefaults = false
            CameraDiagnostics.shared.record("video_initial_format_selected", fields: [
                "resolution": selection.resolution.rawValue,
                "frame_rate": String(selection.frameRate),
                "lens_kind": "wide",
                "zoom": "1"
            ])
        } else if let remembered = modeVideoFormatMemory[Self.modeCameraMemoryKey(for: updated)] {
            updated = remembered.applying(to: updated)
        } else if updated.mode.requiresVideoRecording, !updated.usesMultiCamSession {
            // Use the largest raster and its highest supported rate together.
            if let best = highestResolutionFormat(for: updated.position, lensID: updated.lensID) {
                updated.videoResolution = CaptureVideoResolution(width: best.width, height: best.height)
                updated.frameRate = VideoModeSelectionPolicy.resolvedFrameRate(
                    for: updated.mode,
                    requestedFrameRate: best.maximumFrameRate
                )
            }
        }
        if resolvedMode == .cinematic { updated.lensID = nil }
        if resolvedMode == .multiPhoto { updated.livePhotoEnabled = false }
        updated.enforceAudioPolicy()
        if resolvedMode == .dualAspect,
           !dualAspectPreviewConfiguration.lensConfiguration.hasLensSelection {
            let options = dualAspectLensOptions
            if let defaultLens = options.first(where: { $0.position == .back }) ?? options.first {
                var configuration = dualAspectPreviewConfiguration
                configuration.lensConfiguration = DualAspectLensConfiguration(
                    verticalLensID: defaultLens.id,
                    horizontalLensID: defaultLens.id,
                    sourcePolicy: .sharedSensorCrop
                )
                dualAspectPreviewConfiguration = configuration
            }
        }
        applySettings(updated)
        audioWaveformMeter.reset()
    }

    func applySettings(_ updated: ShotGuideCaptureSettings, retryMultiCamFormat: Bool = false,
                       restoringModePreferences: Bool = false) {
        guard Self.isEnabledProductMode(updated.mode) else { return }
        if isCameraUIOnly {
            applySettings(updated, requiresReconfiguration: false)
            return
        }
        if case .unsupported(let reason) = VideoCombinationFormatPolicy.actionHorizonLockStatus(for: updated) {
            publishDiagnosticsStatus(reason)
            return
        }
        let selectMaximum = !restoringModePreferences
            && VideoCombinationFormatPolicy.shouldSelectMaximum(previous: settings, updated: updated)
        guard !isRecording || !selectMaximum else { return }
        if updated.mode == .video, updated.horizonLockMode.isEnabled,
           !settings.horizonLockMode.isEnabled || updated.videoCaptureFraming != settings.videoCaptureFraming {
            requestedHorizonActivationOrientation = Self.cameraInterfaceOrientation(from: physicalDeviceOrientation)
        }

        var updated = updated
        if updated.usesMultiCamSession {
            if updated.horizonLockMode.isEnabled {
                if settings.mode == updated.mode, settings.horizonLockMode.isEnabled,
                   updated.multiCamProcessingMode == .hardwareOnly {
                    publishDiagnosticsStatus("Horizon Lock requires SW + HW. Turn Horizon Lock off to use HW only.")
                    return
                }
                if !settings.horizonLockMode.isEnabled || settings.mode != updated.mode {
                    updated.multiCamProcessingModeBeforeHorizon = updated.multiCamProcessingMode
                }
                updated.multiCamProcessingMode = .softwareAndHardware
            } else if settings.mode == updated.mode, settings.horizonLockMode.isEnabled {
                if updated.multiCamProcessingMode == settings.multiCamProcessingMode,
                   let previous = settings.multiCamProcessingModeBeforeHorizon {
                    updated.multiCamProcessingMode = previous
                }
                updated.multiCamProcessingModeBeforeHorizon = nil
            }
        }
        // NATIVE43 (MODSW1015A): 4:3 video is recorded from a native 4:3 sensor format, never cropped
        // afterwards (the crop re-encode cost ≈3 s on 4K plus a second HEVC generation). A stored
        // non-4:3 raster is replaced by the best native 4:3 combination and the change is announced.
        if let native = VideoCombinationFormatPolicy.nativeFourByThreeReplacement(for: updated, capability: capability) {
            CameraDiagnostics.shared.record("video_native_four_by_three_selected", fields: [
                "previous_resolution": updated.videoResolution.rawValue,
                "previous_frame_rate": String(updated.frameRate),
                "resolution": native.resolution.rawValue,
                "frame_rate": String(native.frameRate)
            ])
            updated.videoResolution = native.resolution
            updated.frameRate = native.frameRate
            publishDiagnosticsStatus(
                "4:3 video records natively at \(native.resolution.width)×\(native.resolution.height) · \(Int(native.frameRate.rounded())) FPS (no crop)."
            )
        }
        let requestedSettings = updated
        updated = Self.settingsByEnforcingHorizonLockHDRCompatibility(updated)
        let didAutoDisableHorizonLockHDR = requestedSettings.hdrEnabled && !updated.hdrEnabled
        if !restoringModePreferences, updated.mode.isPhotoMode, updated.horizonLockMode.isEnabled,
           !settings.horizonLockMode.isEnabled,
           let largest = capability.supportedPhotoResolutions.max(by: {
               Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height)
           }) {
            updated.photoResolution = largest
        }
        invalidateHorizonLockPreflight()
        if updated.mode == .video, updated.horizonLockMode.isEnabled, updated != settings {
            let previous = settings
            let wasHorizonActive = restoringModePreferences || (previous.mode == .video && previous.horizonLockMode.isEnabled)
            let generation = horizonLockPreflightGeneration
            horizonLockPreflightTask = Task { [weak self] in
                defer {
                    if let self, self.horizonLockPreflightGeneration == generation {
                        self.horizonLockPreflightTask = nil
                    }
                }
                guard let self else { return }
                var candidate = updated
                // HZUWDF0001: start on this side's physical ultra-wide when available,
                // then select its highest supported Horizon Lock format.
                // Later combination/lens changes use the same capability list
                // as the floating menu. Manual format picks remain unchanged.
                let formatLens: CameraLens? = restoringModePreferences ? nil : !wasHorizonActive
                    ? (self.capability.lenses.first(where: {
                        $0.position == candidate.position && $0.kind == .ultraWide && !$0.isVirtualDevice
                    }) ?? self.capability.lenses.first(where: {
                        $0.position == candidate.position && $0.kind == .wide && !$0.isVirtualDevice
                            && abs($0.nativeZoomFactor - 1) < 0.01
                    }))
                    : (previous.lensID != candidate.lensID
                        ? self.capability.lenses.first(where: { $0.id == candidate.lensID }) : nil)
                if let formatLens {
                    candidate.position = formatLens.position
                    candidate.lensID = formatLens.id
                    candidate.zoomFactor = formatLens.minimumZoomFactor
                }
                if selectMaximum || formatLens != nil {
                    guard self.selectMaximumCombinationFormat(&candidate) else { return }
                    // Capability filtering handles lens/audio/stabilization constraints;
                    // the live preflight still validates codec and session support.
                }
                let support = await captureService.horizonLockSupport(for: candidate)
                guard !Task.isCancelled,
                      horizonLockPreflightGeneration == generation,
                      settings == previous,
                      !isRecording else { return }
                if support.isSupported {
                    if !wasHorizonActive {
                        horizonUnlockedVideoFormat = (
                            previous.mode == .video ? previous.videoResolution : updated.videoResolution,
                            previous.mode == .video ? previous.frameRate : updated.frameRate
                        )
                    }
                    if !wasHorizonActive
                        || UserDefaults.standard.object(forKey: "camera.video.horizonUnlockedFrameRate") == nil {
                        let unlockedFrameRate = previous.mode.requiresVideoRecording
                            ? previous.frameRate
                            : updated.frameRate
                        if unlockedFrameRate.isFinite, unlockedFrameRate > 0 {
                            UserDefaults.standard.set(
                                unlockedFrameRate,
                                forKey: "camera.video.horizonUnlockedFrameRate"
                            )
                        }
                    }
                    var resolved = candidate
                    resolved.frameRate = support.frameRate
                    CameraDiagnostics.shared.record("horizon_lock_preflight_supported", fields: [
                        "generation": String(generation),
                        "frame_rate": String(support.frameRate),
                        "hdr_auto_disabled": String(didAutoDisableHorizonLockHDR)
                    ])
                    applyValidatedSettings(resolved, retryMultiCamFormat: retryMultiCamFormat)
                    if didAutoDisableHorizonLockHDR {
                        CameraDiagnostics.shared.record("horizon_lock_hdr_auto_disabled", fields: [
                            "generation": String(generation),
                            "mode": resolved.mode.rawValue
                        ])
                        publishDiagnosticsStatus("HDR was turned off automatically for Horizon Lock.")
                    }
                } else {
                    if selectMaximum {
                        publishDiagnosticsStatus(support.reason ?? "This camera combination is unavailable.")
                        return
                    }
                    let storedRate = UserDefaults.standard.object(
                        forKey: "camera.video.horizonUnlockedFrameRate"
                    ) as? Double
                    let restoredRate = storedRate.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
                        ?? (updated.frameRate.isFinite && updated.frameRate > 0 ? updated.frameRate : nil)
                    let resolved = Self.settingsAfterHorizonLockFailure(
                        requestedSettings,
                        unlockedFrameRate: restoredRate
                    )
                    let reason = support.reason ?? "Horizon Lock unavailable"
                    CameraDiagnostics.shared.record("horizon_lock_preflight_disabled", fields: [
                        "generation": String(generation),
                        "reason": reason,
                        "restored_frame_rate": String(resolved.frameRate),
                        "mode": resolved.mode.rawValue
                    ])
                    applyValidatedSettings(resolved, retryMultiCamFormat: retryMultiCamFormat)
                    publishDiagnosticsStatus(
                        "Horizon Lock was disabled: " + reason + " Video is ready."
                    )
                }
            }
        } else {
            var resolved = updated
            if selectMaximum {
                guard selectMaximumCombinationFormat(&resolved) else { return }
                if !resolved.horizonLockMode.isEnabled { horizonUnlockedVideoFormat = nil }
            } else if settings.mode == .video, updated.mode == .video,
                      settings.horizonLockMode.isEnabled, !updated.horizonLockMode.isEnabled {
                if let unlocked = horizonUnlockedVideoFormat {
                    resolved.videoResolution = unlocked.resolution
                    resolved.frameRate = unlocked.frameRate
                } else if let previousRate = UserDefaults.standard.object(
                    forKey: "camera.video.horizonUnlockedFrameRate"
                ) as? Double {
                    resolved.frameRate = previousRate
                }
                horizonUnlockedVideoFormat = nil
            }
            applyValidatedSettings(resolved, retryMultiCamFormat: retryMultiCamFormat)
        }
    }

    private func selectMaximumCombinationFormat(_ candidate: inout ShotGuideCaptureSettings) -> Bool {
        var options = VideoCombinationFormatPolicy.options(settings: candidate, capability: capability)
        // A virtual camera may not expose a MultiCam format. Keep the currently
        // observed physical sensor instead of borrowing another lens's formats.
        if options.isEmpty, candidate.lensID == nil,
           let physicalID = VideoCombinationFormatPolicy.selectedPhysicalSensorID(settings: candidate, capability: capability) {
            candidate.lensID = physicalID
            options = VideoCombinationFormatPolicy.options(settings: candidate, capability: capability)
        }
        guard let maximum = options.first else {
            CameraDiagnostics.shared.record("video_combination_selection_failed", fields: [
                "request_id": "VIDENT2701", "from_mode": settings.mode.rawValue,
                "requested_lens": candidate.lensID ?? "automatic",
                "active_device": capability.activeVideoDeviceID ?? "unavailable",
                "position": candidate.position.rawValue, "format_count": String(capability.formats.count),
                "horizon": candidate.horizonLockMode.rawValue,
                "enhanced_mic": String(candidate.enhancedMicrophoneEnabled),
                "stabilization": String(describing: candidate.stabilization),
                "shake_strength": candidate.shakeStabilizationStrength.rawValue
            ])
            publishDiagnosticsStatus("No supported resolution for this sensor and camera combination.")
            return false
        }
        candidate.videoResolution = maximum.resolution
        candidate.frameRate = maximum.frameRate
        CameraDiagnostics.shared.record("video_combination_maximum_selected", fields: [
            "request_id": "FMTMIC2701", "lens": candidate.lensID ?? capability.activeVideoDeviceID ?? "unavailable",
            "resolution": maximum.resolution.rawValue, "frame_rate": String(maximum.frameRate),
            "horizon": candidate.horizonLockMode.rawValue,
            "enhanced_mic": String(candidate.enhancedMicrophoneEnabled),
            "shake_strength": candidate.shakeStabilizationStrength.rawValue,
            "options": options.map { "\($0.resolution.rawValue)@\($0.frameRate)" }.joined(separator: "|")
        ])
        return true
    }

    nonisolated static func settingsByEnforcingHorizonLockHDRCompatibility(
        _ settings: ShotGuideCaptureSettings
    ) -> ShotGuideCaptureSettings {
        var resolved = settings
        if resolved.horizonLockMode.isEnabled {
            // VID11R2801: the Horizon Lock video recorder crops 1:1 during its
            // encode (aspectCropRatio), so Video keeps 1:1; everything else is 4:3.
            let keepsSquare = resolved.singleCameraMode == .video && resolved.aspectRatio == .oneByOne
            if !keepsSquare { resolved.aspectRatio = .fourByThree }
        }
        let resolution = HorizonLockHDRPolicy.resolve(
            mode: resolved.mode,
            horizonLockEnabled: resolved.horizonLockMode.isEnabled,
            hdrEnabled: resolved.hdrEnabled
        )
        resolved.hdrEnabled = resolution.hdrEnabled
        return resolved
    }

    nonisolated static func settingsAfterHorizonLockFailure(
        _ settings: ShotGuideCaptureSettings,
        unlockedFrameRate: Double?
    ) -> ShotGuideCaptureSettings {
        var resolved = settings
        resolved.horizonLockMode = .off
        if settings.mode == .video, let unlockedFrameRate,
           unlockedFrameRate.isFinite, unlockedFrameRate > 0 {
            resolved.frameRate = unlockedFrameRate
        }
        return resolved
    }

    private func handleHorizonLockRuntimeFailure(_ message: String) {
        guard isLifecycleActive,
              (settings.mode == .video || settings.mode == .cinematic),
              settings.horizonLockMode.isEnabled,
              horizonLockRuntimeRecoveryTask == nil else { return }
        let error = CaptureError.captureFailed(message)
        CameraDiagnostics.shared.record("horizon_lock_runtime_recovery_requested", fields: [
            "recording": String(isRecording),
            "mode": settings.horizonLockMode.rawValue
        ])
        guard isRecording else {
            let storedRate = UserDefaults.standard.object(
                forKey: "camera.video.horizonUnlockedFrameRate"
            ) as? Double
            applySettings(Self.settingsAfterHorizonLockFailure(
                settings,
                unlockedFrameRate: storedRate
            ))
            publishError(error)
            return
        }

        let finalizeTask = stopRecording(deferPhotoLibrarySave: true)
        horizonLockRuntimeRecoveryTask = Task { [weak self] in
            await finalizeTask.value
            guard let self else { return }
            defer { horizonLockRuntimeRecoveryTask = nil }
            guard isLifecycleActive,
                  (settings.mode == .video || settings.mode == .cinematic),
                  settings.horizonLockMode.isEnabled else { return }
            let storedRate = UserDefaults.standard.object(
                forKey: "camera.video.horizonUnlockedFrameRate"
            ) as? Double
            applySettings(Self.settingsAfterHorizonLockFailure(
                settings,
                unlockedFrameRate: storedRate
            ))
            publishError(error)
        }
    }

    private func invalidateHorizonLockPreflight() {
        horizonLockPreflightGeneration &+= 1
        horizonLockPreflightTask?.cancel()
        horizonLockPreflightTask = nil
    }

    private func applyValidatedSettings(_ updated: ShotGuideCaptureSettings, retryMultiCamFormat: Bool) {
        let updated = updated.enforcingAudioPolicy()
        guard !isRecording || (updated.enhancedMicrophoneEnabled == settings.enhancedMicrophoneEnabled
            && updated.horizonLockMode == settings.horizonLockMode) else { return }
        let previous = settings
        let manualControlsChanged = previous.exposureControlMode != updated.exposureControlMode
            || previous.manualISO != updated.manualISO
            || previous.manualExposureDurationSeconds != updated.manualExposureDurationSeconds
            || previous.focusControlMode != updated.focusControlMode
            || previous.manualFocusPosition != updated.manualFocusPosition
            || previous.whiteBalanceControlMode != updated.whiteBalanceControlMode
            || previous.whiteBalanceTemperature != updated.whiteBalanceTemperature
            || previous.whiteBalanceTint != updated.whiteBalanceTint
            || (updated.mode == .portrait
                && previous.portraitEffects.facePriorityEnabled != updated.portraitEffects.facePriorityEnabled)
        // A repeated explicit selection must retry a resource-limited format,
        // even when the stored request already equals the user's selection.
        let needsReconfiguration = (retryMultiCamFormat && updated.usesMultiCamSession
                && appliedDualVideoConfiguration?.hasRequestedFormatMismatch == true)
            || previous.mode != updated.mode
            || previous.isSingleSensorCreator != updated.isSingleSensorCreator
            || previous.position != updated.position
            || previous.lensID != updated.lensID
            || previous.videoResolution != updated.videoResolution
            || previous.frameRate != updated.frameRate
            || previous.timeLapseIntervalSeconds != updated.timeLapseIntervalSeconds
            || previous.dualFrontVideoResolution != updated.dualFrontVideoResolution
            || previous.dualFrontFrameRate != updated.dualFrontFrameRate
            || previous.dualBackVideoResolution != updated.dualBackVideoResolution
            || previous.dualBackFrameRate != updated.dualBackFrameRate
            || previous.dualFrontLensID != updated.dualFrontLensID
            || previous.dualBackLensID != updated.dualBackLensID
            || previous.hdrEnabled != updated.hdrEnabled
            || previous.videoPerformancePolicy != updated.videoPerformancePolicy
            || previous.videoEncodingQuality != updated.videoEncodingQuality
            || previous.dualEncoderTopology != updated.dualEncoderTopology
            || previous.multiCamProcessingMode != updated.multiCamProcessingMode
            || previous.livePhotoEnabled != updated.livePhotoEnabled
            || previous.photoResolution != updated.photoResolution
            || previous.photoCodec != updated.photoCodec
            || previous.videoCodec != updated.videoCodec
            || previous.stabilization != updated.stabilization
            || previous.shakeStabilizationStrength != updated.shakeStabilizationStrength
            || previous.videoStabilizationChoice != updated.videoStabilizationChoice
            || previous.includeAudio != updated.includeAudio
            || previous.enhancedMicrophoneEnabled != updated.enhancedMicrophoneEnabled
            || previous.horizonLockMode != updated.horizonLockMode
            || previous.mirrorFrontCamera != updated.mirrorFrontCamera
            || (updated.mode == .cinematic
                && previous.zoomFactor != updated.zoomFactor
                && (updated.zoomFactor < capability.cinematicMinimumZoomFactor - 0.01
                    || updated.zoomFactor > capability.cinematicMaximumZoomFactor + 0.01))
        if (isBusy || isModeTransitioning) && needsReconfiguration {
            deferCameraControl(.settings(updated))
            return
        }
        applySettings(updated, requiresReconfiguration: needsReconfiguration)

        if previous.simulatedAperture != updated.simulatedAperture,
           updated.mode == .cinematic,
           !needsReconfiguration,
           hasActiveCaptureSession,
           activeCaptureGraph == .single,
           !isBusy,
           !isModeTransitioning {
            simulatedApertureUpdateGeneration &+= 1
            let updateGeneration = simulatedApertureUpdateGeneration
            let captureGeneration = lifecycleGeneration
            simulatedApertureTask?.cancel()
            simulatedApertureTask = Task { [weak self] in
                defer {
                    if let self,
                       self.simulatedApertureUpdateGeneration == updateGeneration {
                        self.simulatedApertureTask = nil
                    }
                }
                do {
                    guard let self, !Task.isCancelled else { return }
                    let appliedCapability = try await self.captureService.setSimulatedAperture(
                        updated.simulatedAperture
                    )
                    guard !Task.isCancelled,
                          self.simulatedApertureUpdateGeneration == updateGeneration,
                          self.lifecycleGeneration == captureGeneration,
                          self.isLifecycleActive,
                          self.settings.mode == .cinematic else { return }
                    self.capability = appliedCapability.preservingCoordinatedModeSupport(from: self.capability)
                    let applied = appliedCapability.cinematicStatus.appliedAperture
                    if applied > 0,
                       abs(self.settings.simulatedAperture - applied) > 0.001 {
                        self.settings.simulatedAperture = applied
                        Self.saveSettings(self.settings)
                    }
                } catch is CancellationError {
                    return
                } catch {
                    guard let self,
                          self.simulatedApertureUpdateGeneration == updateGeneration else { return }
                    self.publishError(error)
                }
            }
        }

        if previous.zoomFactor != updated.zoomFactor, !needsReconfiguration {
            zoomTask?.cancel()
            let captureGeneration = lifecycleGeneration
            zoomTask = Task { [weak self] in
                guard let self else { return }
                guard !Task.isCancelled else { return }
                if updated.usesMultiCamSession {
                    try? await multiCamService.setZoomFactor(updated.zoomFactor, side: .back)
                } else {
                    if let appliedCapability = try? await captureService.setZoomFactor(updated.zoomFactor) {
                        guard !Task.isCancelled,
                              lifecycleGeneration == captureGeneration,
                              isLifecycleActive,
                              settings.mode == updated.mode else { return }
                        self.capability = appliedCapability.preservingCoordinatedModeSupport(from: self.capability)
                        let applied = appliedCapability.zoomReadback.appliedDisplayFactor
                        if abs(self.settings.zoomFactor - applied) > 0.01 {
                            self.settings.zoomFactor = applied
                            Self.saveSettings(self.settings)
                        }
                    }
                }
            }
        }
        if previous.exposureBias != updated.exposureBias, !needsReconfiguration {
            scheduleExposureBias(updated.exposureBias)
        }
        if previous.depthMonitorEnabled != updated.depthMonitorEnabled, !needsReconfiguration {
            Task { [weak self] in await self?.captureService.refreshPreviewDepthOutput() }
        }
        if previous.torchLevel != updated.torchLevel {
            Task { [weak self] in
                guard let self else { return }
                if updated.usesMultiCamSession {
                    try? await multiCamService.setTorchLevel(updated.torchLevel, side: .back)
                } else {
                    try? await captureService.setTorchLevel(updated.torchLevel)
                }
            }
        }
        // APRPOR1017C: Portrait's blur setting is the lens f-number on variable-aperture
        // hardware; apply it live without rebuilding the graph.
        if updated.mode == .portrait, !updated.usesMultiCamSession, !needsReconfiguration,
           capability.hardwareApertureStatus.isSupported,
           previous.portraitEffects.apertureFNumber != updated.portraitEffects.apertureFNumber
            || previous.portraitEffects.backgroundBlurEnabled != updated.portraitEffects.backgroundBlurEnabled {
            Task { [weak self] in
                guard let self, let applied = try? await captureService.setHardwareAperture(updated) else { return }
                guard self.settings.mode == .portrait, self.settings.lensID == updated.lensID,
                      self.settings.portraitEffects == updated.portraitEffects else { return }
                self.capability.hardwareApertureStatus = applied
            }
        }
        // APRALL2801: a hardware variable aperture (iPhone 18 Pro Max class) is
        // driven live on the device; the software depth-of-field path needs no
        // device call (the published f-number flows through the render pipeline).
        // Cinematic keeps its own simulatedAperture path and is excluded here.
        if updated.mode != .cinematic,
           previous.simulatedAperture != updated.simulatedAperture
            || previous.softwareApertureEnabled != updated.softwareApertureEnabled,
           !needsReconfiguration {
            Task { [weak self] in
                guard let self else { return }
                if updated.usesMultiCamSession {
                    try? await multiCamService.setHardwareAperture(
                        fNumber: updated.simulatedAperture,
                        enabled: updated.softwareApertureEnabled,
                        side: .back
                    )
                    try? await multiCamService.setHardwareAperture(
                        fNumber: updated.simulatedAperture,
                        enabled: updated.softwareApertureEnabled,
                        side: .front
                    )
                } else if let applied = try? await captureService.setHardwareAperture(updated) {
                    guard self.settings.mode == updated.mode,
                          self.settings.lensID == updated.lensID,
                          self.settings.position == updated.position,
                          self.settings.simulatedAperture == updated.simulatedAperture,
                          self.settings.softwareApertureEnabled == updated.softwareApertureEnabled else { return }
                    self.capability.hardwareApertureStatus = applied
                    // APRDET1006: the exposure setter completes asynchronously.
                    // Refresh its physical value without publishing an older edit
                    // over a newer one or rebuilding the capture graph.
                    for _ in 0..<2 where applied.isSupported && applied.isActive {
                        try? await Task.sleep(for: .milliseconds(150))
                        guard self.settings.mode == updated.mode,
                              self.settings.lensID == updated.lensID,
                              self.settings.position == updated.position,
                              self.settings.simulatedAperture == updated.simulatedAperture,
                              self.settings.softwareApertureEnabled == updated.softwareApertureEnabled else { return }
                        let refreshed = await captureService.hardwareApertureCapabilityStatus()
                        guard self.settings.mode == updated.mode,
                              self.settings.lensID == updated.lensID,
                              self.settings.position == updated.position,
                              self.settings.simulatedAperture == updated.simulatedAperture,
                              self.settings.softwareApertureEnabled == updated.softwareApertureEnabled else { return }
                        self.capability.hardwareApertureStatus = refreshed
                        if abs(refreshed.appliedAperture - refreshed.requestedAperture) < 0.005 { break }
                    }
                }
            }
        }
        if previous.focusExposureLocked != updated.focusExposureLocked {
            Task { [weak self] in
                do {
                    try await self?.captureService.setFocusExposureLocked(updated.focusExposureLocked)
                } catch {
                    self?.publishError(error)
                }
            }
        }
        if previous.cinematicFocusBehavior != updated.cinematicFocusBehavior,
           updated.mode == .cinematic,
           !needsReconfiguration {
            Task { [weak self] in
                do {
                    try await self?.captureService.setCinematicFocusBehavior(
                        updated.cinematicFocusBehavior
                    )
                } catch {
                    self?.publishError(error)
                }
            }
        }
        if manualControlsChanged, !needsReconfiguration, !updated.usesMultiCamSession {
            Task { [weak self] in
                do {
                    try await self?.captureService.applyManualControls(updated)
                } catch {
                    self?.publishError(error)
                }
            }
        }
    }

    private func deferCameraControl(_ control: DeferredCameraControl) {
        let replacedPendingControl = deferredCameraControl != nil
        deferredCameraControl = control
        let controlKind = switch control {
        case .mode: "mode"
        case .layout: "layout"
        case .settings: "settings"
        }
        CameraDiagnostics.shared.record("camera_control_deferred", fields: [
            "kind": controlKind,
            "replaced_pending": String(replacedPendingControl)
        ])
        scheduleDeferredCameraControlIfReady()
    }

    private func scheduleDeferredCameraControlIfReady() {
        guard deferredCameraControl != nil, deferredControlTask == nil,
              isLifecycleActive, (accessState == .ready || isCameraUIOnly), startupTask == nil,
              !isBusy, !isModeTransitioning,
              !isRecording else { return }
        // Run after the startup/finalization stack has released its task ownership.
        deferredControlTask = Task { [weak self] in
            guard !Task.isCancelled, let self else { return }
            deferredControlTask = nil
            guard isLifecycleActive, (accessState == .ready || isCameraUIOnly), startupTask == nil,
                  !isBusy, !isModeTransitioning,
                  !isRecording else { return }
            let pending = deferredCameraControl
            deferredCameraControl = nil
            switch pending {
            case .mode(let mode): setMode(mode)
            case .layout(let layout): setMultiCameraLayout(layout)
            case .settings(let settings): applySettings(settings)
            case nil: break
            }
        }
    }

    func focusCinematicSubject(_ subject: CinematicSubject) {
        guard settings.mode == .cinematic else { return }
        let command = CinematicFocusCommand(
            objectID: subject.objectID,
            normalizedPoint: CGPoint(x: subject.bounds.midX, y: subject.bounds.midY),
            behavior: .tracking
        )
        Task { [weak self] in
            do {
                guard let self else { return }
                _ = try await captureService.focusCinematicSubject(command: command)
                settings.cinematicFocusBehavior = .tracking
                Self.saveSettings(settings)
            } catch {
                self?.publishError(error)
            }
        }
    }

    func flipCamera() {
        guard settings.mode != .multiPhoto, !isRecording, recordingStartTask == nil,
              recordingFinalizeTask == nil else { return }
        if settings.mode == .dualAspect {
            setMultiCameraLayout(multiCameraLayout == .portraitOnTop ? .landscapeOnTop : .portraitOnTop)
            return
        }
        if settings.usesMultiCamSession {
            var updated = dualPreviewConfiguration
            updated.mainPane = updated.mainPane.opposite
            dualPreviewConfiguration = updated
            return
        }
        guard !isRecording else { return }
        var updated = settings
        updated.position = settings.position == .back ? .front : .back
        updated.lensID = nil
        updated.zoomFactor = 1
        applySettings(updated, requiresReconfiguration: true)
    }

    /// SESRACE925 verification: rapidly churns session identity through the real
    /// public mode/flip APIs so the retired-session eviction path (which used to
    /// crash on synchronous release) runs many times. Opt-in, device-only; started
    /// from the camera surface when `-ShotGuideUITestSessionChurn` is present.
    /// It changes no production behaviour — it only exercises existing entry points.
    func startSessionChurnStressIfRequested() {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-ShotGuideUITestSessionChurn") else { return }
        guard sessionChurnTask == nil else { return }

        let iterations: Int = {
            guard let idx = arguments.firstIndex(of: "-ShotGuideUITestSessionChurnIterations"),
                  arguments.indices.contains(idx + 1),
                  let value = Int(arguments[idx + 1]) else { return 40 }
            return min(max(value, 1), 400)
        }()

        // Family-changing sequence: single ↔ multiCam swaps grow the retired[]
        // ring past its 3-generation cap, forcing the overflow eviction that
        // previously deallocated a session on the lifecycle path (SESRACE925).
        // NAT18T1003: exercise current product modes. This runs before initial
        // capability discovery; setMode checks actual availability for each
        // request. Removed modes stay excluded even on supporting hardware.
        let churnModes: [CameraMode] = [.video, .dualCapture, .cinematic,
                                       .dualAspect, .slowMotion, .portrait, .photo]
            .filter(Self.isEnabledProductMode)
        guard !churnModes.isEmpty else { return }

        sessionChurnTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var modeRequests = 0
            var flips = 0
            var cinematicAudioToVideo = 0
            self.sessionChurnReadbackValue =
                "state=running;iterations=0;modeRequests=0;flips=0;cinematicAudioToVideo=0;quarantine=\(self.captureService.retiredQuarantineCount);alive=true"
            CameraDiagnostics.shared.record("session_churn_stress_started", fields: [
                "planned_iterations": String(iterations)
            ])

            for iteration in 1...iterations {
                let mode = churnModes[iteration % churnModes.count]
                self.setMode(mode)
                modeRequests += 1
                // Keep rapid requests overlapping. This counter measures requests;
                // MODBEN1002 separately verifies graph readiness and resolved lens.
                try? await Task.sleep(nanoseconds: 220_000_000)

                // SESCMT925: the commitConfiguration exception was a
                // cinematic(FOA audio live) → video warm reconfigure. When
                // cinematic actually settled, wait (bounded) for its FOA audio
                // waveform route to go live, then switch straight to video so
                // the exact failing transition is exercised.
                if mode == .cinematic, self.settings.mode == .cinematic {
                    var waited = 0
                    while self.audioWaveformInputReadiness != .live, waited < 20 {
                        try? await Task.sleep(nanoseconds: 100_000_000)
                        waited += 1
                    }
                    let audioLive = self.audioWaveformInputReadiness == .live
                    self.setMode(.video)
                    modeRequests += 1
                    try? await Task.sleep(nanoseconds: 220_000_000)
                    if audioLive, self.settings.mode == .video {
                        cinematicAudioToVideo += 1
                    }
                }

                if iteration % 3 == 0 {
                    self.flipCamera()
                    flips += 1
                    try? await Task.sleep(nanoseconds: 160_000_000)
                }

                self.sessionChurnReadbackValue =
                    "state=running;iterations=\(iteration);modeRequests=\(modeRequests);flips=\(flips);cinematicAudioToVideo=\(cinematicAudioToVideo);quarantine=\(self.captureService.retiredQuarantineCount);alive=true"
            }

            let quarantine = self.captureService.retiredQuarantineCount
            let spatialProductEnabled = Self.isEnabledProductMode(.spatialVideo)
            self.sessionChurnReadbackValue =
                "state=done;iterations=\(iterations);modeRequests=\(modeRequests);flips=\(flips);cinematicAudioToVideo=\(cinematicAudioToVideo);spatialProductEnabled=\(spatialProductEnabled);quarantine=\(quarantine);alive=true"
            CameraDiagnostics.shared.record("session_churn_stress_finished", fields: [
                "iterations": String(iterations),
                "mode_requests": String(modeRequests),
                "flips": String(flips),
                "cinematic_audio_to_video": String(cinematicAudioToVideo),
                "spatial_product_enabled": String(spatialProductEnabled),
                "retired_quarantine_count": String(quarantine)
            ])
            self.sessionChurnTask = nil
        }
    }

    func setMultiCameraLayout(_ layout: MultiCameraLayout) {
        if isCameraUIOnly {
            multiCameraLayout = layout
            if let previewMode = MultiCamPreviewLayoutMode(rawValue: layout.rawValue) {
                setDualPreviewMode(previewMode)
            }
            if settings.mode != .creator { setMode(layout.engineMode) }
            return
        }
        guard layout != .singleSensor || settings.mode == .creator else { return }
        guard !isRecording, recordingStartTask == nil, recordingFinalizeTask == nil else { return }
        if isBusy || isModeTransitioning {
            deferCameraControl(.layout(layout))
            return
        }
        if settings.mode == .creator {
            var updated = settings
            updated.creatorSingleSensor = layout == .singleSensor
            if updated.isSingleSensorCreator,
               !capability.lenses.contains(where: { $0.id == updated.lensID && !$0.isVirtualDevice }) {
                let lenses = capability.lenses.filter { $0.position == updated.position && !$0.isVirtualDevice }
                updated.lensID = (lenses.first { $0.kind == .wide } ?? lenses.first)?.id
                updated.zoomFactor = 1
            }
            if let previewMode = MultiCamPreviewLayoutMode(rawValue: layout.rawValue) {
                setDualPreviewMode(previewMode)
            }
            applySettings(updated)
            return
        }
        multiCameraLayout = layout
        if layout.engineMode == .dualAspect {
            var configuration = dualAspectPreviewConfiguration
            if settings.mode == .dualCapture {
                configuration.lensConfiguration = DualAspectLensConfiguration(
                    verticalLensID: settings.dualFrontLensID,
                    horizontalLensID: settings.dualBackLensID,
                    sourcePolicy: settings.dualFrontLensID == settings.dualBackLensID
                        ? .sharedSensorCrop : .independentSensors
                )
                configuration.verticalResolution = settings.dualFrontVideoResolution
                configuration.horizontalResolution = settings.dualBackVideoResolution
                configuration.verticalFrameRate = settings.dualFrontFrameRate
                configuration.horizontalFrameRate = settings.dualBackFrameRate
                // `.automatic` maps to `nil`, which means "leave the sensor
                // coordinator's choice intact". Substituting `.zero` here pinned
                // the pane to a fixed physical orientation, so an Auto pane
                // stopped following device rotation in the Dual Aspect layouts.
                // Only an explicit rotation may overwrite the configuration.
                if let verticalRotation = dualPaneRotation(for: .front)
                    .dualAspectPhysicalOrientation(for: .vertical) {
                    configuration.verticalOrientation = verticalRotation
                }
                if let horizontalRotation = dualPaneRotation(for: .back)
                    .dualAspectPhysicalOrientation(for: .horizontal) {
                    configuration.horizontalOrientation = horizontalRotation
                }
                reconcileDualAspectFormat(for: .vertical, configuration: &configuration)
                reconcileDualAspectFormat(for: .horizontal, configuration: &configuration)
            }
            configuration.verticalPaneFirst = layout == .portraitOnTop
            updateDualAspectPreviewConfiguration(configuration)
        } else if let previewMode = MultiCamPreviewLayoutMode(rawValue: layout.rawValue) {
            if settings.mode == .dualAspect {
                settings.dualFrontLensID = dualAspectPreviewConfiguration.lensConfiguration.verticalLensID
                settings.dualBackLensID = dualAspectPreviewConfiguration.lensConfiguration.horizontalLensID
                settings.dualFrontVideoResolution = dualAspectPreviewConfiguration.verticalResolution
                settings.dualBackVideoResolution = dualAspectPreviewConfiguration.horizontalResolution
                settings.dualFrontFrameRate = dualAspectPreviewConfiguration.verticalFrameRate
                settings.dualBackFrameRate = dualAspectPreviewConfiguration.horizontalFrameRate
                modeVideoFormatMemory[Self.modeCameraMemoryKey(mode: .dualCapture, position: settings.position, lensID: settings.lensID)] = CameraModeVideoFormatMemory(settings: settings)
            }
            setDualPreviewMode(previewMode)
        }
        setMode(layout.engineMode)
    }

    func selectVisibleMode(_ mode: CameraMode) {
        setMode(mode == .dualCapture ? multiCameraLayout.engineMode : mode)
    }

    func setDualPreviewMode(_ mode: MultiCamPreviewLayoutMode) {
        var updated = dualPreviewConfiguration
        updated.mode = mode
        dualPreviewConfiguration = updated
    }

    func toggleDualPreviewMask() {
        var updated = dualPreviewConfiguration
        updated.pipMask = updated.pipMask == .circle ? .roundedRectangle : .circle
        if updated.pipMask == .circle {
            updated.pipRect = updated.pipRect.normalized(for: .circle)
        }
        dualPreviewConfiguration = updated
    }

    func updateDualPreviewConfiguration(_ configuration: MultiCamPreviewConfiguration) {
        dualPreviewConfiguration = configuration
    }

    func setMultiPhotoPreviewLayout(_ layout: MultiPhotoPreviewLayout) {
        guard !isBusy else { return }
        multiPhotoPreviewLayout = [.grid2x2, .heroPlusThree].contains(layout) ? .rearThree : layout
    }

    func setMultiPhotoCompositionFOV(_ fov: MultiPhotoCompositionFOV) {
        guard !isBusy else { return }
        multiPhotoCompositionFOV = fov
        if settings.multiCamProcessingMode == .softwareAndHardware {
            resetMultiPhotoCompositionPreview(
                state: "waiting_for_three_live_frames",
                reason: "fov_changed"
            )
        }
        CameraDiagnostics.shared.record("multi_photo_composition_fov_changed", fields: [
            "target_fov": fov.rawValue
        ])
    }

    private func resetMultiPhotoCompositionPreview(state: String, reason: String) {
        multiPhotoCompositionPreviewTask?.cancel()
        multiPhotoCompositionPreviewTask = nil
        latestMultiPhotoCompositionSamples.removeAll(keepingCapacity: true)
        lastMultiPhotoCompositionPreviewScheduledUptime = 0
        multiPhotoCompositionPreviewSequence &+= 1
        multiPhotoCompositionPreviewImage = nil
        multiPhotoCompositionPreviewState = state
        CameraDiagnostics.shared.record("multi_photo_composition_preview_reset", fields: [
            "reason": reason,
            "state": state
        ])
    }

    private func updateMultiPhotoCompositionPreviewState(for plan: MultiPhotoPreviewPlan) {
        guard settings.mode == .multiPhoto,
              settings.multiCamProcessingMode == .softwareAndHardware else {
            multiPhotoCompositionPreviewState = "disabled"
            return
        }
        guard multiPhotoCalibrationProfile != nil else {
            multiPhotoCompositionPreviewState = "calibration_unavailable"
            return
        }
        if !plan.isExactAllLive {
            multiPhotoCompositionPreviewState = "cached_or_rotating"
        } else if multiPhotoCompositionPreviewImage == nil {
            multiPhotoCompositionPreviewState = "waiting_for_three_live_frames"
        }
    }

    private func receiveMultiPhotoCompositionPreview(
        role: MultiCameraRole,
        data: Data,
        timestamp: CaptureClock,
        generation: UInt64
    ) {
        guard isLifecycleActive,
              !isModeTransitioning,
              hasActiveCaptureSession,
              activeCaptureGraph == .multiPhoto,
              settings.mode == .multiPhoto,
              settings.multiCamProcessingMode == .softwareAndHardware,
              let plan = multiPhotoPreviewPlan else { return }
        let requiredRoles = MultiPhotoProductionResultPolicy.allowedRoles
        guard Set(plan.requestedRoles) == Set(requiredRoles),
              Set(plan.liveRoles) == Set(requiredRoles),
              requiredRoles.contains(role) else { return }
        // CRITFL1005: selected composition stays active below critical.
        if resourceHealth.thermalState == "critical"
            || resourceHealth.memoryPressure.lowercased() == "critical" {
            multiPhotoCompositionPreviewState = "throttled_thermal_or_memory"
            CameraDiagnostics.shared.record("multi_photo_composition_preview_throttled", fields: [
                "thermal_state": resourceHealth.thermalState,
                "memory_pressure": resourceHealth.memoryPressure
            ])
            return
        }
        if let latestGeneration = latestMultiPhotoCompositionGenerationByRole[role],
           generation < latestGeneration {
            CameraDiagnostics.shared.record("multi_photo_composition_preview_stale_callback", fields: [
                "role": role.rawValue,
                "generation": String(generation),
                "latest_generation": String(latestGeneration)
            ])
            return
        }
        latestMultiPhotoCompositionGenerationByRole[role] = generation
        latestMultiPhotoCompositionSamples[role] = MultiPhotoPreviewSample(
            data: data,
            timestampNanoseconds: timestamp.nanoseconds,
            generation: generation
        )
        guard plan.isExactAllLive else {
            multiPhotoCompositionPreviewState = "cached_or_rotating"
            return
        }
        guard requiredRoles.allSatisfy({ latestMultiPhotoCompositionSamples[$0] != nil }) else {
            multiPhotoCompositionPreviewState = "waiting_for_three_live_frames"
            return
        }
        let samples = requiredRoles.compactMap { latestMultiPhotoCompositionSamples[$0] }
        let minimumTimestamp = samples.map(\.timestampNanoseconds).min() ?? 0
        let maximumTimestamp = samples.map(\.timestampNanoseconds).max() ?? 0
        guard maximumTimestamp - minimumTimestamp <= 2 * 33_333_333 else {
            multiPhotoCompositionPreviewState = "stale_pts"
            return
        }
        guard multiPhotoCompositionPreviewTask == nil else {
            return
        }
        let now = DispatchTime.now().uptimeNanoseconds
        guard now - lastMultiPhotoCompositionPreviewScheduledUptime >= 200_000_000 else {
            return
        }
        let dataByRole = Dictionary(uniqueKeysWithValues: zip(requiredRoles, samples).map {
            ($0.0, $0.1.data)
        })
        let assetIDsByRole = Dictionary(uniqueKeysWithValues: requiredRoles.map {
            ($0, "preview-\($0.rawValue)")
        })
        let fov = multiPhotoCompositionFOV
        guard let calibration = multiPhotoCalibrationProfile else {
            multiPhotoCompositionPreviewState = "calibration_unavailable"
            return
        }
        multiPhotoCompositionPreviewSequence &+= 1
        let sequence = multiPhotoCompositionPreviewSequence
        lastMultiPhotoCompositionPreviewScheduledUptime = now
        multiPhotoCompositionPreviewState = "processing"
        multiPhotoCompositionPreviewTask = Task { [weak self] in
            defer {
                if let self,
                   self.multiPhotoCompositionPreviewSequence == sequence {
                    self.multiPhotoCompositionPreviewTask = nil
                }
            }
            let data = await Task.detached(priority: .utility) { () -> Data? in
                do {
                    return try MultiPhotoCompositionProcessor.shared.process(
                        originalDataByRole: dataByRole,
                        assetIDsByRole: assetIDsByRole,
                        request: MultiPhotoCompositionRequest(
                            targetFOV: fov,
                            outputDimensions: MultiPhotoDimensions(width: 640, height: 480),
                            calibration: calibration
                        ),
                        outputFormat: .jpeg
                    ).data
                } catch {
                    return nil
                }
            }.value
            guard let self, !Task.isCancelled,
                  self.multiPhotoCompositionPreviewSequence == sequence,
                  self.isLifecycleActive,
                  !self.isModeTransitioning,
                  self.hasActiveCaptureSession,
                  self.activeCaptureGraph == .multiPhoto,
                  self.settings.mode == .multiPhoto,
                  self.settings.multiCamProcessingMode == .softwareAndHardware else { return }
            guard let data, let image = UIImage(data: data) else {
                self.multiPhotoCompositionPreviewState = "composition_failed"
                CameraDiagnostics.shared.record("multi_photo_composition_preview_failed")
                return
            }
            self.multiPhotoCompositionPreviewImage = image
            self.multiPhotoCompositionPreviewState = "ready"
        }
    }

    func toggleMultiPhotoRole(_ role: MultiCameraRole) {
        guard settings.mode == .multiPhoto, !isBusy else { return }
        guard multiPhotoRoles.contains(role) else { return }
        let availableRoles = Set(
            multiPhotoCaptureService.discoverCapability().devices.map(\.role)
        )
        guard availableRoles.contains(role) else { return }
        var updated = selectedMultiPhotoRoles
        if updated.contains(role) {
            guard updated.count > 1 else { return }
            updated.remove(role)
        } else {
            updated.insert(role)
        }
        selectedMultiPhotoRoles = updated
        if updated.contains(role) { preferMultiPhotoCaptureRole(role) }
        if settings.multiCamProcessingMode == .softwareAndHardware {
            resetMultiPhotoCompositionPreview(
                state: "waiting_for_three_live_frames",
                reason: "capture_roles_changed"
            )
        }
        if Self.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) {
            UserDefaults.standard.set(
                multiPhotoRoles.filter(updated.contains).map(\.rawValue),
                forKey: "camera.multiPhoto.selectedRoles"
            )
        }
        CameraDiagnostics.shared.record("multi_photo_selection_changed", fields: [
            "roles": multiPhotoCaptureRoles.map(\.rawValue).joined(separator: ",")
        ])
    }

    func focusMultiPhotoRole(_ role: MultiCameraRole, at point: CGPoint) {
        guard settings.mode == .multiPhoto, !isBusy, multiPhotoRoles.contains(role) else { return }
        preferMultiPhotoCaptureRole(role)
        Task { [weak self] in
            guard let self else { return }
            do {
                try await multiPhotoCaptureService.focusAndExpose(
                    role: role,
                    atDisplayPoint: point
                )
            } catch {
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "multi_photo_focus_failed"
                )
            }
        }
    }

    func toggleMultiPhotoFocusExposureLock(_ role: MultiCameraRole, at point: CGPoint) {
        guard settings.mode == .multiPhoto, !isBusy, multiPhotoRoles.contains(role) else { return }
        preferMultiPhotoCaptureRole(role)
        Task { [weak self] in
            guard let self else { return }
            do {
                let locked = try await multiPhotoCaptureService.toggleFocusExposureLock(
                    role: role,
                    atDisplayPoint: point
                )
                CameraDiagnostics.shared.record("multi_photo_focus_lock_changed", fields: [
                    "role": role.rawValue,
                    "locked": String(locked)
                ])
            } catch {
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "multi_photo_focus_lock_failed"
                )
            }
        }
    }

    func reportMultiPhotoPreviewError(_ error: Error) {
        CameraDiagnostics.shared.record(error: error, event: "multi_photo_preview_failed")
        guard settings.mode == .multiPhoto, activeCaptureGraph == .multiPhoto else {
            CameraDiagnostics.shared.record("multi_photo_preview_failure_ignored_stale_graph")
            return
        }
        publishError(error)
        recoverCameraGraph(after: error, source: "multi_photo_preview")
    }

    private func handleMultiPhotoServiceFailure(
        event: String,
        fields: [String: String]
    ) {
        guard settings.mode == .multiPhoto, activeCaptureGraph == .multiPhoto else { return }
        let error = CaptureError.configurationFailed(
            fields["error"] ?? "멀티 카메라 미리보기 순환에 실패했습니다."
        )
        publishError(error)
        recoverCameraGraph(after: error, source: "multi_photo_service_\(event)")
    }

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
        case .vertical: configuration.lensConfiguration.verticalLensID = lensID
        case .horizontal: configuration.lensConfiguration.horizontalLensID = lensID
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

    private func dualAspectVideoOptions(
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

    private func sharedDualAspectSourceResolution(_ configuration: DualAspectPreviewConfiguration) -> CaptureVideoResolution {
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

    private func reconcileDualAspectFormat(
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

    private func reconcileDualAspectFrameRate(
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

    private func refreshDualAspectLensSupport() {
        let configuration = dualAspectPreviewConfiguration.lensConfiguration
        let sourcePolicy = configuration.sourcePolicy
        Task { [weak self] in
            guard let self else { return }
            dualAspectLensSupport = await dualAspectLensService.supportReport(
                verticalLensID: configuration.verticalLensID,
                horizontalLensID: configuration.horizontalLensID,
                sourcePolicy: sourcePolicy
            )
        }
    }

    private func ensureDualAspectLensSelection(from capability: CaptureCapability) {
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
        if configuration != dualAspectPreviewConfiguration {
            dualAspectPreviewConfiguration = configuration
        }
    }

    func setDualActivePane(_ pane: MultiCamPreviewPane) {
        activeDualPane = pane
    }

    func focusAndExpose(at devicePoint: CGPoint, pane: MultiCamPreviewPane) {
        Task { [weak self] in
            do {
                try await self?.multiCamService.focusAndExpose(
                    at: devicePoint,
                    side: pane == .front ? .front : .back
                )
            } catch {
                self?.publishError(error)
            }
        }
    }

    func focusAndExpose(at devicePoint: CGPoint, pane: DualAspectPreviewPane) {
        guard settings.mode == .dualAspect,
              activeCaptureGraph == .dualAspect,
              !isBusy,
              !isRecording,
              !isModeTransitioning else { return }
        guard dualAspectIndependentGraphActive else {
            focusAndExpose(atDevicePoint: devicePoint)
            return
        }
        Task { [weak self] in
            do {
                try await self?.dualAspectLensService.focusAndExpose(
                    at: devicePoint,
                    pane: pane
                )
            } catch {
                self?.publishError(error)
            }
        }
    }

    func focusAndExpose(at normalizedPoint: CGPoint) {
        focusAndExpose(atDevicePoint: captureDevicePoint(from: normalizedPoint))
    }

    func focusAndExpose(atDevicePoint devicePoint: CGPoint) {
        let captureGeneration = lifecycleGeneration
        let requestedMode = settings.mode
        Task {
            do {
                try await captureService.focus(at: devicePoint)
                try await captureService.expose(at: devicePoint)
                if let minimumDistance = await captureService.photoTelephotoNearFocusLimit() {
                    publishDiagnosticsStatus("Telephoto near focus limit · Move farther away (minimum \(minimumDistance) mm)")
                }
                if requestedMode == .cinematic {
                    try await Task.sleep(for: .milliseconds(120))
                    let refreshed = await captureService.currentCapability()
                    guard isLifecycleActive,
                          lifecycleGeneration == captureGeneration,
                          settings.mode == requestedMode else { return }
                    capability = refreshed.preservingCoordinatedModeSupport(from: capability)
                }
            } catch {
                publishError(error)
            }
        }
    }

    private func reconcileExposureBias(_ applied: Float) {
        guard applied.isFinite, settings.exposureBias != applied else { return }
        settings.exposureBias = applied
        Self.saveSettings(settings)
    }

    private func scheduleExposureBias(_ requested: Float) {
        exposureTask?.cancel()
        exposureTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(for: .milliseconds(35))
                try Task.checkCancellation()
                let applied = try await captureService.setExposureBias(requested)
                try Task.checkCancellation()
                reconcileExposureBias(applied)
            } catch is CancellationError {
                CameraDiagnostics.shared.record("multi_photo_capture_cancelled")
            } catch {
                let applied = await captureService.currentCaptureSettings().exposureBias
                reconcileExposureBias(applied)
                CameraDiagnostics.shared.record(error: error, event: "exposure_bias_failed")
            }
        }
    }

    private func captureDevicePoint(from point: CGPoint) -> CGPoint {
        let transformed: CGPoint
        switch effectiveDeviceOrientation() {
        case .landscapeLeft:
            transformed = point
        case .landscapeRight:
            transformed = CGPoint(x: 1 - point.x, y: 1 - point.y)
        case .portraitUpsideDown:
            transformed = CGPoint(x: 1 - point.y, y: point.x)
        default:
            transformed = CGPoint(x: point.y, y: 1 - point.x)
        }
        if settings.position == .front && settings.mirrorFrontCamera {
            return CGPoint(x: 1 - transformed.x, y: transformed.y)
        }
        return transformed
    }

    func capture() {
        capture(source: "ui")
    }

    func captureFromCameraEvent() {
        guard !ActionCaptureRequest.shared.suppressesCameraEvent else { return }
        capture(source: "camera_capture_event")
    }

    func captureFromActionIntent(_ request: UUID) async {
        let requests = ActionCaptureRequest.shared
        defer { requests.finish(request) }
        while requests.isPending(request), !Task.isCancelled {
            // Start-only semantics: a second shortcut never toggles an active take off.
            if isRecording || recordingStartTask != nil { return }
            if isLifecycleActive, UIApplication.shared.applicationState == .active,
               accessState == .ready, hasActiveCaptureSession,
               activeCaptureGraph != .none, startupTask == nil,
               !isModeTransitioning, !isBusy {
                capture(source: "action_button_shortcut")
                return
            }
            if accessState == .unavailable { return }
            do { try await Task.sleep(for: .milliseconds(50)) }
            catch { return }
        }
        if !Task.isCancelled, requests.id == request {
            CameraDiagnostics.shared.record("action_capture_request_expired")
        }
    }

    func captureFromRemote() {
        capture(source: "watch_remote")
    }

    private func capture(source: String) {
        // Stop/cancel/restart intent must not be dropped by the general busy gate.
        switch RecordingCaptureActionPolicy.action(phase: recordingControlPhase,
            isVideoMode: settings.mode.requiresVideoRecording, lifecycleActive: isLifecycleActive,
            restartAlreadyQueued: recordingRestartQueued) {
        case .cancelStart:
            recordingStartTask?.cancel()
            CameraDiagnostics.shared.record("recording_start_cancel_requested", fields: ["source": source])
            return
        case .stop:
            stopRecording(restorePreviewSettings: isQuickTake)
            return
        case .queueRestart:
            pendingRecordingRestartSource = source
            CameraDiagnostics.shared.record("recording_restart_queued", fields: ["source": source])
            return
        case .ignore: return
        case .normalCapture: break
        }
        guard !isModeTransitioning else {
            rejectCapture(for: settings.mode, reason: "mode_transitioning")
            return
        }
        guard accessState == .ready else {
            rejectCapture(for: settings.mode, reason: "access_not_ready")
            return
        }
        guard !isBusy else {
            rejectCapture(for: settings.mode, reason: "capture_busy")
            return
        }
        CameraDiagnostics.shared.refreshRuntimeResourceState()
        refreshResourceHealth()
        if settings.mode == .multiPhoto {
            guard resourceAllows(.multiPhotoCapture) else {
                publishError(CaptureError.unsupported(resourceBlockReason(.multiPhotoCapture)))
                return
            }
            captureMultiPhoto()
            return
        }
        guard settings.mode != .dualAspect || dualAspectLensCaptureEnabled || isRecording else {
            publishError(CaptureError.unsupported(
                dualAspectLensSupport.reason ?? "선택한 렌즈 조합을 사용할 수 없습니다."
            ))
            return
        }
        if settings.usesMultiCamSession && !resourceAllows(.multiCameraCapture) {
            publishError(CaptureError.unsupported(resourceBlockReason(.multiCameraCapture)))
            return
        }
        if isRecording {
            stopRecording(restorePreviewSettings: isQuickTake)
        } else if settings.mode.requiresVideoRecording {
            startRecording(source: source)
        } else {
            capturePhoto()
        }
    }

    func capturePhoto() {
        guard accessState == .ready, !isBusy, !isModeTransitioning else {
            rejectCapture(for: settings.mode, reason: "photo_gate_not_ready")
            return
        }
        recentVideoThumbnailTask?.cancel()
        recentVideoThumbnailTask = nil
        setCaptureReliabilityState("busy", mode: settings.mode)
        invalidateCaptureTask()
        sensorRAWReviewTask?.cancel()
        sensorRAWReview = nil
        isBusy = true
        let captureSettings = settings
        let colorEffectSnapshot = currentLUTSelectionSnapshot(
            allowsCreativeEffect: settings.photoCodec != .raw
        )
        let regionalLUTSnapshot = activeRegionalLUT
        // APRALL2801: software depth-of-field for Photo/Portrait stills. nil when
        // off or in Cinematic (Cinematic uses the hardware simulated aperture).
        let softwareApertureFNumber = activeSoftwareApertureFNumber
        var portraitEffects = captureSettings.mode == .portrait
            && captureSettings.photoCodec != .raw && !captureSettings.livePhotoEnabled
            ? captureSettings.portraitEffects : nil
        // APRPOR1017C: with a physical variable aperture the saved photo keeps the lens
        // bokeh; only Portrait Lighting is rendered.
        if capability.hardwareApertureStatus.isSupported { portraitEffects?.backgroundBlurEnabled = false }
        let portraitRenderingRequired = portraitEffects?.requiresRendering(
            lighting: captureSettings.portraitLightingEffect,
            intensity: Double(captureSettings.portraitLightingIntensity)
        ) == true
        updateVideoRotation()
        let orientationState = cameraOrientationState
        let physicalOrientation = appliedPhysicalDeviceOrientation
        // PHZLOCK91E: snapshot the residual roll at shutter time. The save
        // path crops only for tilt beyond the ~2° green band, so a level shot
        // is still full-resolution — no need to force nil at green, and passing
        // the residual keeps the saved photo identical to the continuous
        // preview (no jump at the green↔yellow boundary).
        let horizonPhotoRoll: Double? = (settings.horizonLockMode.isEnabled && settings.mode.isPhotoMode)
            ? levelMonitor.gravityRollRadians
            : nil
        captureOrientationState = orientationState
        CameraDiagnostics.shared.record("photo_orientation_snapshot", fields: [
            "interface_orientation": orientationState.interfaceOrientation.rawValue,
            "rotation_angle": String(orientationState.videoRotationAngle),
            "epoch": String(orientationState.epoch)
        ])
        let captureGeneration = captureTaskCoordinator.generation
        captureTaskCoordinator.install(Task { [weak self] in
            guard let self else { return }
            await Task.yield()
            guard captureTaskCoordinator.generation == captureGeneration else { return }
            defer {
                if captureTaskCoordinator.finish(if: captureGeneration) {
                    captureOrientationState = nil
                    isBusy = false
                    countdown = nil
                    updateVideoRotation()
                }
            }
            do {
                await applyVideoRotation(
                    for: orientationState,
                    physicalOrientation: physicalOrientation
                )
                try Task.checkCancellation()
                var request = captureSettings
                let selectedPhotoLUT = colorEffectSnapshot.item
                let shouldSaveFinalPhoto = request.saveToPhotos
                let originalPublicationIntent = colorEffectSnapshot.originalPublicationIntent(
                    regionalHasEffect: regionalLUTSnapshot?.hasEffect == true)
                let defersPhotoEffects = shouldSaveFinalPhoto && request.photoCodec != .raw
                    && (originalPublicationIntent == false || softwareApertureFNumber != nil || portraitRenderingRequired)
                // LUTFST1011: persist the source locally; only the graded final is
                // published for new LUT captures. Legacy queue jobs keep their policy.
                if defersPhotoEffects { request.saveToPhotos = false }
                if request.timerDuration > 0 {
                    for remaining in stride(from: Int(request.timerDuration), through: 1, by: -1) {
                        try Task.checkCancellation()
                        countdown = remaining
                        try await Task.sleep(for: .seconds(1))
                    }
                    request.timerDuration = 0
                }
                let metadataSnapshot = captureMetadataSnapshot(
                    mediaFields: ["captureType": "photo"]
                )
                let nativeResult = try await captureService.capturePhoto(
                    settings: request,
                    metadataSnapshot: metadataSnapshot,
                    horizonRollRadians: horizonPhotoRoll,
                    defersPortraitEffects: defersPhotoEffects && request.mode == .portrait
                )
                var result = nativeResult
                if defersPhotoEffects {
                    // APRALL2801: route through deferred processing whenever a LUT
                    // OR software depth-of-field is requested. With no LUT the
                    // cube is identity, so only the background blur is applied.
                    let lutCube = selectedPhotoLUT?.cube ?? LUTCatalog.identity3D(size: 17)
                    let takeID: String
                    do {
                        takeID = try await DeferredPhotoProcessing.shared.enqueueSinglePhoto(
                            nativeResult: nativeResult,
                            lutCube: lutCube,
                            intensity: colorEffectSnapshot.intensity,
                            codec: request.photoCodec,
                            backgroundOnly: regionalLUTSnapshot != nil,
                            metadataSnapshot: metadataSnapshot,
                            regionalLUT: regionalLUTSnapshot,
                            storagePolicy: originalPublicationIntent == false ? .processedOnly : request.outputStoragePolicy,
                            publishOriginalToPhotos: originalPublicationIntent,
                            softwareApertureFNumber: softwareApertureFNumber,
                            portraitEffects: portraitEffects,
                            portraitLightingEffect: portraitEffects != nil ? captureSettings.portraitLightingEffect : nil,
                            portraitLightingIntensity: portraitEffects != nil ? Double(captureSettings.portraitLightingIntensity) : nil
                        )
                    } catch {
                        CameraDiagnostics.shared.record(error: error, event: "photo_enqueue_failed")
                        recentResult = nativeResult
                        throw error
                    }
                    CaptureIdleScheduler.schedule()
                    result = CaptureResult(
                        kind: nativeResult.kind,
                        mode: nativeResult.mode, capturedAt: nativeResult.capturedAt,
                        metadata: nativeResult.metadata.merging([
                            "processingState": "processing_lut",
                            "processingJobID": takeID,
                            "nativeOriginalPreserved": "true"
                        ]) { _, new in new },
                        savedToPhotos: false
                    )
                } else if let data = nativeResult.data,
                   request.photoCodec != .raw,
                   let item = selectedPhotoLUT {
                    let intensity = colorEffectSnapshot.intensity
                    let output = try await Task.detached(priority: .userInitiated) {
                        if regionalLUTSnapshot != nil {
                            let pixelFormat = nativeResult.metadata["depthDataPixelFormat"].flatMap(UInt32.init)
                            let disparityFormats: Set<OSType> = [
                                kCVPixelFormatType_DisparityFloat16, kCVPixelFormatType_DisparityFloat32
                            ]
                            return try CinematicBackgroundLUTRenderer.apply(
                                item, intensity: intensity, to: data,
                                depthData: nativeResult.photoPayload?.depthData,
                                depthIsDisparity: pixelFormat.map(disparityFormats.contains) ?? false,
                                portraitEffectsMatte: nativeResult.photoPayload?.portraitEffectsMatte,
                                codec: request.photoCodec, regionalLUT: regionalLUTSnapshot
                            )
                        }
                        return (
                            data: try CameraLUTRenderer.apply(
                                item, intensity: intensity, to: data, codec: request.photoCodec
                            ),
                            maskSource: "full_frame"
                        )
                    }.value
                    result = try await captureService.saveProcessedPhoto(
                        output.data, mode: request.mode,
                        metadata: nativeResult.metadata.merging([
                            "lutIdentifier": regionalLUTSnapshot?.metadataIdentifier ?? item.id,
                            "lutIntensity": String(intensity),
                            "lutScope": regionalLUTSnapshot != nil ? "regions" : "full_frame",
                            "backgroundMaskSource": output.maskSource,
                            "nativeOriginalPreserved": "false",
                            "pipeline": "shotguide_lut_final"
                        ]) { _, new in new },
                        photoPayload: nativeResult.photoPayload,
                        saveToPhotos: false, codec: request.photoCodec,
                        metadataSnapshot: metadataSnapshot
                    )
                }
                guard captureTaskCoordinator.generation == captureGeneration else { return }
                captureOrientationState = nil
                updateVideoRotation()
                recentResult = result
                if let takeID = result.metadata["processingJobID"] {
                    schedulePriorityPhotoProcessing(takeID: takeID)
                }
                if let data = result.data {
                    recentThumbnail = UIImage(data: data)
                }
                scheduleSensorRAWReview(for: result, codec: request.photoCodec)
                updateCaptureReliabilityReadback(for: result)
                photoLibrarySync.refresh()
                recordQualitySampleIfEnabled()
            } catch is CancellationError {
                return
            } catch {
                guard captureTaskCoordinator.generation == captureGeneration else { return }
                setCaptureReliabilityFailure(for: settings.mode)
                publishError(error)
            }
        })
    }

    func dismissSensorRAWReview() {
        sensorRAWReviewTask?.cancel()
        sensorRAWReviewTask = nil
        sensorRAWReview = nil
    }

    private func scheduleSensorRAWReview(for result: CaptureResult, codec: CapturePhotoCodec) {
        guard SensorRAWReviewRenderer.shouldRender(codec: codec, metadata: result.metadata),
              let data = result.data else { return }
        sensorRAWReviewTask = Task { [weak self] in
            let rendered = await Task.detached(priority: .userInitiated) {
                SensorRAWReviewRenderer.render(data)
            }.value
            guard !Task.isCancelled,
                  let rendered,
                  let image = UIImage(data: rendered.imageData),
                  let self else {
                CameraDiagnostics.shared.record("sensor_raw_review_failed", fields: [
                    "capture_format": "apple_proraw_dng"
                ])
                return
            }
            sensorRAWReview = SensorRAWReview(
                image: image,
                nativeWidth: rendered.nativeWidth,
                nativeHeight: rendered.nativeHeight,
                capturedAt: result.capturedAt
            )
            CameraDiagnostics.shared.record("sensor_raw_review_ready", fields: [
                "capture_format": "apple_proraw_dng",
                "native_dimensions": "\(rendered.nativeWidth)x\(rendered.nativeHeight)",
                "rendering": "core_image_raw_review"
            ])
        }
    }

    private func captureMultiPhoto() {
        guard accessState == .ready, !isBusy, !isModeTransitioning else { return }
        let captureRoles = multiPhotoCaptureRoles
        let preferredRole = preferredMultiPhotoCaptureRole.flatMap { captureRoles.contains($0) ? $0 : nil }
        let selectedPlan = multiPhotoCaptureService.plan(for: captureRoles, preferredCaptureRole: preferredRole)
        let maximumPhotoPixelCount = multiPhotoMaximumPhotoPixelCount
        guard !captureRoles.isEmpty,
              selectedPlan.kind != .unavailable,
              hasActiveCaptureSession else {
            publishError(CaptureError.unsupported(
                selectedPlan.reason ?? "선택한 카메라 촬영 조합을 구성할 수 없습니다."
            ))
            return
        }

        invalidateCaptureTask()
        let colorEffectSnapshot = currentLUTSelectionSnapshot(
            allowsCreativeEffect: settings.photoCodec != .raw
        )
        let colorEffectLibrary = LUTLibrary(availableLUTs.map(\.cube))
        let shouldSaveToPhotos = settings.saveToPhotos && !skipsPhotoSaveForUITesting
        refreshMultiPhotoSupportedResolutions()
        let compositionRequest = multiPhotoCompositionRequest
        let generation = lifecycleGeneration
        let captureGeneration = captureTaskCoordinator.generation
        updateVideoRotation()
        let orientationState = cameraOrientationState
        let physicalOrientation = appliedPhysicalDeviceOrientation
        captureOrientationState = orientationState
        multiPhotoCaptureReadbackValue = "state=busy;selected="
            + captureRoles.map(\.rawValue).joined(separator: ",")
        multiPhotoHorizonAngleReadbackValue = "state=pending"
        CameraDiagnostics.shared.record("multi_photo_orientation_snapshot", fields: [
            "interface_orientation": orientationState.interfaceOrientation.rawValue,
            "rotation_angle": String(orientationState.videoRotationAngle),
            "epoch": String(orientationState.epoch)
        ])
        captureTaskCoordinator.install(Task { [weak self] in
            guard let self else { return }
            guard captureTaskCoordinator.generation == captureGeneration else { return }
            isBusy = true
            countdown = nil
            multiPhotoProgress = MultiPhotoWorkProgress(
                stage: .capturing,
                completed: 0,
                total: captureRoles.count
            )
            do {
                await applyVideoRotation(
                    for: orientationState,
                    physicalOrientation: physicalOrientation
                )
                try Task.checkCancellation()
                if settings.timerDuration > 0 {
                    for remaining in stride(from: Int(settings.timerDuration), through: 1, by: -1) {
                        try Task.checkCancellation()
                        countdown = remaining
                        try await Task.sleep(for: .seconds(1))
                    }
                }

                try validateMultiPhotoCapture(generation: generation)
                let metadataSnapshot = captureMetadataSnapshot(
                    mediaFields: ["captureType": "multiPhoto"]
                )
                let lutConfiguration = MultiPhotoLUTConfiguration(
                    identifier: colorEffectSnapshot.usesCreativeEffect
                        ? colorEffectSnapshot.identifier
                        : nil,
                    intensity: colorEffectSnapshot.usesCreativeEffect
                        ? colorEffectSnapshot.intensity
                        : 0
                )
                let originalPublicationIntent = colorEffectSnapshot.originalPublicationIntent(regionalHasEffect: false)
                let outputFormat: MultiPhotoOutputFormat = settings.photoCodec == .jpeg ? .jpeg : .heif
                await applyMultiPhotoResolutionOverrides()
                // Horizon Lock in multi-photo: level every sensor's image by the
                // roll at shutter time (skip RAW, same as the single path).
                let multiPhotoHorizonRoll: Double? = (settings.horizonLockMode.isEnabled
                    && settings.photoCodec != .raw)
                    ? levelMonitor.gravityRollRadians
                    : nil
                let motionSampleAvailable = levelMonitor.hasDeviceMotionSample
                let gravity = motionSampleAvailable ? levelMonitor.levelGravity : nil
                let gravityProjection = gravity.map {
                    sqrt($0.x * $0.x + $0.y * $0.y)
                }
                let horizonAngleReason: String
                if !settings.horizonLockMode.isEnabled {
                    horizonAngleReason = "off"
                } else if settings.photoCodec == .raw {
                    horizonAngleReason = "rawPreserved"
                } else if !levelMonitor.isAvailable {
                    horizonAngleReason = "motionUnavailable"
                } else if !motionSampleAvailable {
                    horizonAngleReason = "awaitingMotionSample"
                } else if (gravityProjection ?? 0) < 0.25 {
                    horizonAngleReason = "nearFlat"
                } else if multiPhotoHorizonRoll == nil {
                    horizonAngleReason = "rollUnavailable"
                } else {
                    horizonAngleReason = "available"
                }
                var horizonAngleFields: [String: String] = [
                    "state": "recorded",
                    "horizon_enabled": String(settings.horizonLockMode.isEnabled),
                    "horizon_mode": settings.horizonLockMode.rawValue,
                    "photo_codec": settings.photoCodec.rawValue,
                    "motion_available": String(levelMonitor.isAvailable),
                    "motion_sample_available": String(motionSampleAvailable),
                    "gravity_x": gravity.map { String($0.x) } ?? "unavailable",
                    "gravity_y": gravity.map { String($0.y) } ?? "unavailable",
                    "gravity_z": gravity.map { String($0.z) } ?? "unavailable",
                    "gravity_xy_projection": gravityProjection.map { String($0) } ?? "unavailable",
                    "shutter_roll_radians": multiPhotoHorizonRoll.map { String($0) } ?? "none",
                    "reason": horizonAngleReason
                ]
                horizonAngleFields["requested_roles"] = captureRoles.map(\.rawValue).joined(separator: ",")
                horizonAngleFields["planned_strategy"] = selectedPlan.strategy?.rawValue ?? "unknown"
                multiPhotoHorizonAngleReadbackValue = [
                    "state=recorded",
                    "horizonEnabled=\(horizonAngleFields["horizon_enabled"] ?? "false")",
                    "mode=\(settings.horizonLockMode.rawValue)",
                    "photoCodec=\(settings.photoCodec.rawValue)",
                    "motionAvailable=\(horizonAngleFields["motion_available"] ?? "false")",
                    "motionSampleAvailable=\(horizonAngleFields["motion_sample_available"] ?? "false")",
                    "gravityX=\(horizonAngleFields["gravity_x"] ?? "unavailable")",
                    "gravityY=\(horizonAngleFields["gravity_y"] ?? "unavailable")",
                    "gravityZ=\(horizonAngleFields["gravity_z"] ?? "unavailable")",
                    "projection=\(horizonAngleFields["gravity_xy_projection"] ?? "unavailable")",
                    "rollRadians=\(horizonAngleFields["shutter_roll_radians"] ?? "none")",
                    "reason=\(horizonAngleReason)"
                ].joined(separator: ";")
                CameraDiagnostics.shared.record("multi_photo_capture_started", fields: horizonAngleFields)
                let staged = try await multiPhotoCaptureService.captureOriginals(
                    roles: captureRoles,
                    preferredCaptureRole: preferredRole,
                    requestedPhotoDimensions: multiPhotoRequestedPhotoDimensions,
                    maximumPhotoPixelCount: maximumPhotoPixelCount,
                    horizonRollRadians: multiPhotoHorizonRoll,
                    horizonOutputIsHEIF: settings.photoCodec != .jpeg
                )
                guard MultiPhotoProductionResultPolicy.accepts(
                    requestedRoles: captureRoles,
                    capturedRoles: staged.take.assets.map(\.role)
                ) else {
                    throw CaptureError.captureFailed("후면 멀티사진 촬영 결과가 요청한 카메라 구성과 일치하지 않습니다.")
                }
                CameraDiagnostics.shared.record("multi_photo_originals_staged", fields: [
                    "take_id": staged.take.takeID,
                    "asset_count": String(staged.take.assets.count),
                    "selected_roles": captureRoles.map(\.rawValue).joined(separator: ","),
                    "staged_roles": staged.take.assets.map(\.role.rawValue).joined(separator: ","),
                    "phase_count": String(staged.phaseTimings.count),
                    "bytes": String(staged.dataByAssetID.values.reduce(0) { $0 + $1.count })
                ])

                if shouldSaveToPhotos {
                    let takeID: String
                    do {
                        takeID = try await DeferredPhotoProcessing.shared.enqueue(
                            staged: staged,
                            lutConfiguration: lutConfiguration,
                            lutLibrary: colorEffectLibrary,
                            outputFormat: outputFormat,
                            compositionRequest: compositionRequest,
                            metadataSnapshot: metadataSnapshot,
                            storagePolicy: originalPublicationIntent == false ? .processedOnly : settings.outputStoragePolicy,
                            publishOriginalToPhotos: originalPublicationIntent
                        )
                    } catch {
                        CameraDiagnostics.shared.record(error: error, event: "multi_photo_enqueue_failed")
                        _ = try await persistMultiPhotoStaging(
                            staged,
                            lutConfiguration: lutConfiguration,
                            lutLibrary: colorEffectLibrary,
                            outputFormat: outputFormat,
                            saveToPhotos: originalPublicationIntent != false,
                            outputStoragePolicy: originalPublicationIntent == false ? .processedOnly : settings.outputStoragePolicy,
                            compositionRequest: compositionRequest,
                            metadataSnapshot: metadataSnapshot
                        )
                        throw error
                    }
                    CaptureIdleScheduler.schedule()
                    var processingMetadata = [
                        "processingJobID": takeID,
                        "processingState": "processing_lut",
                        "takeID": takeID,
                        "assetCount": String(staged.take.assets.count)
                    ]
                    if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestMultiPhotoReliability") {
                        processingMetadata["photoRoleOrder"] = staged.take.assets
                            .sorted { $0.id < $1.id }
                            .map { $0.role.rawValue }
                            .joined(separator: ",")
                        processingMetadata["horizonRollRadians"] = multiPhotoHorizonRoll.map { String($0) } ?? "unavailable"
                    }
                    recentResult = CaptureResult(
                        kind: .photo, mode: .multiPhoto,
                        capturedAt: metadataSnapshot.capturedAt,
                        metadata: processingMetadata, savedToPhotos: false
                    )
                    multiPhotoCaptureReadbackValue = "state=processing_lut;take_id=" + takeID
                    schedulePriorityPhotoProcessing(takeID: takeID)
                    guard captureTaskCoordinator.finish(if: captureGeneration) else { return }
                    captureOrientationState = nil
                    updateVideoRotation()
                    try validateMultiPhotoCapture(generation: generation)
                    countdown = nil
                    multiPhotoProgress = nil
                    isBusy = false
                    photoLibrarySync.refresh()
                    await restoreMultiPhotoPreviewIfNeeded(generation: generation)
                    return
                }
                guard captureTaskCoordinator.finish(if: captureGeneration) else { return }
                captureOrientationState = nil
                updateVideoRotation()
                try validateMultiPhotoCapture(generation: generation)
                let outputStoragePolicy = CaptureOutputStoragePolicy.processedOnly
                let processingIdentity = beginMultiPhotoProcessing()
                multiPhotoProcessingTaskIdentity = processingIdentity
                multiPhotoProcessingTask = Task { [weak self] in
                    await self?.finishMultiPhotoProcessing(
                        staged,
                        lutConfiguration: lutConfiguration,
                        lutLibrary: colorEffectLibrary,
                        outputFormat: outputFormat,
                        compositionRequest: compositionRequest,
                        saveToPhotos: shouldSaveToPhotos,
                        outputStoragePolicy: outputStoragePolicy,
                        metadataSnapshot: metadataSnapshot,
                        requestedRoles: captureRoles,
                        processingIdentity: processingIdentity
                    )
                }
                Task { [weak self] in
                    await self?.restoreMultiPhotoPreviewIfNeeded(generation: generation)
                }
            } catch is CancellationError {
                guard captureTaskCoordinator.finish(if: captureGeneration) else { return }
                CameraDiagnostics.shared.record("multi_photo_capture_cancelled")
                multiPhotoCaptureReadbackValue = "state=cancelled"
                countdown = nil
                multiPhotoProgress = nil
                isBusy = false
                captureOrientationState = nil
                updateVideoRotation()
            } catch {
                guard captureTaskCoordinator.finish(if: captureGeneration) else { return }
                CameraDiagnostics.shared.record(error: error, event: "multi_photo_capture_failed")
                multiPhotoCaptureReadbackValue = "state=failed"
                publishError(error)
                countdown = nil
                multiPhotoProgress = nil
                isBusy = false
                captureOrientationState = nil
                updateVideoRotation()
                await restoreMultiPhotoPreviewIfNeeded(generation: generation)
            }
        })
    }

    private func restoreMultiPhotoPreviewIfNeeded(generation: Int) async {
        guard isLifecycleActive,
              lifecycleGeneration == generation,
              settings.mode == .multiPhoto,
              !Task.isCancelled else { return }
        do {
            let plan = try await prepareCaptureGraph(
                for: settings,
                generation: generation
            )
            let service = multiPhotoCaptureService
            let roles = multiPhotoRoles
            let requestedDimensions = multiPhotoRequestedPhotoDimensions
            let maximumPixelCount = multiPhotoMaximumPhotoPixelCount
            await applyMultiPhotoResolutionOverrides()
            let preparation = try await captureSessionCoordinator.start(
                generation: plan.generation
            ) { _ in
                try await service.preparePreview(
                    roles: roles,
                    previewCyclingEnabled: true,
                    requestedPhotoDimensions: requestedDimensions,
                    maximumPhotoPixelCount: maximumPixelCount
                )
            }
            try validateMultiPhotoCapture(generation: generation)
            multiPhotoPlan = preparation.capturePlan
            multiPhotoPreviewPlan = preparation.previewPlan
            multiPhotoPreviewGeneration &+= 1
            try await finishStartup(graph: .multiPhoto, plan: plan)
            CameraDiagnostics.shared.record("multi_photo_preview_restored")
        } catch is CancellationError {
            return
        } catch {
            hasActiveCaptureSession = false
            CameraDiagnostics.shared.record(error: error, event: "multi_photo_preview_restore_failed")
            publishError(error)
        }
    }

    private func finishMultiPhotoProcessing(
        _ staged: MultiPhotoStagedResult,
        lutConfiguration: MultiPhotoLUTConfiguration,
        lutLibrary: LUTLibrary,
        outputFormat: MultiPhotoOutputFormat,
        compositionRequest: MultiPhotoCompositionRequest? = nil,
        saveToPhotos: Bool,
        outputStoragePolicy: CaptureOutputStoragePolicy,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        requestedRoles: [MultiCameraRole]? = nil,
        existingStagingDirectory: URL? = nil,
        existingPhotoLibraryIdentifiers: [String: String] = [:],
        existingPhotoLibraryFailures: [String: String] = [:],
        processingIdentity: MultiPhotoProcessingIdentity
    ) async {
        let backgroundTask = UIApplication.shared.beginBackgroundTask(
            withName: "ShotGuide Multi Photo"
        ) {
            CameraDiagnostics.shared.record("multi_photo_background_time_expired", fields: [
                "take_id": staged.take.takeID
            ])
        }
        var stagingDirectory = existingStagingDirectory
        defer {
            if ownsMultiPhotoProcessing(processingIdentity) {
                countdown = nil
                multiPhotoProgress = nil
                isBusy = false
                activeMultiPhotoProcessingIdentity = nil
            }
            if multiPhotoProcessingTaskIdentity == processingIdentity {
                multiPhotoProcessingTask = nil
                multiPhotoProcessingTaskIdentity = nil
            }
            if backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTask)
            }
        }

        do {
            if stagingDirectory == nil {
                stagingDirectory = try await persistMultiPhotoStaging(
                    staged,
                    lutConfiguration: lutConfiguration,
                    lutLibrary: lutLibrary,
                    outputFormat: outputFormat,
                    saveToPhotos: saveToPhotos,
                    outputStoragePolicy: outputStoragePolicy,
                    compositionRequest: compositionRequest,
                    metadataSnapshot: metadataSnapshot
                )
            }
            if ownsMultiPhotoProcessing(processingIdentity) {
                multiPhotoProgress = MultiPhotoWorkProgress(
                    stage: .processing,
                    completed: 0,
                    total: staged.take.assets.count
                )
            }
            let memoryResult = await multiPhotoCaptureService.processStagedOriginals(
                staged,
                lutConfiguration: lutConfiguration,
                lutLibrary: lutLibrary,
                outputFormat: outputFormat,
                compositionRequest: compositionRequest
            ) { [weak self] progress in
                Task { @MainActor [weak self] in
                    guard let self,
                          self.ownsMultiPhotoProcessing(processingIdentity) else { return }
                    self.multiPhotoProgress = MultiPhotoWorkProgress(
                        stage: .processing,
                        completed: progress.completed,
                        total: progress.total
                    )
                }
            }
            let assetCount = memoryResult.take.assets.count
            let compositionCount = memoryResult.manifest.compositionAssets?.count ?? 0
            if ownsMultiPhotoProcessing(processingIdentity) {
                multiPhotoProgress = MultiPhotoWorkProgress(
                    stage: .saving,
                    completed: 0,
                    total: assetCount + compositionCount
                )
            }
            let saveSummary = saveToPhotos
                ? await saveMultiPhotoToPhotoLibrary(
                    memoryResult,
                    existingIdentifiers: existingPhotoLibraryIdentifiers,
                    existingFailures: existingPhotoLibraryFailures,
                    checkpointDirectory: stagingDirectory,
                    outputStoragePolicy: .processedOnly,
                    compositionRequested: compositionRequest != nil,
                    metadataSnapshot: metadataSnapshot
                ) { [weak self] completed, total in
                    guard let self,
                          self.ownsMultiPhotoProcessing(processingIdentity) else { return }
                    self.multiPhotoProgress = MultiPhotoWorkProgress(
                        stage: .saving,
                        completed: completed,
                        total: total
                    )
                }
                : .empty
            var photoAssetRoleByID: [String: String] = [:]
            for asset in memoryResult.take.assets {
                photoAssetRoleByID[asset.id] = asset.role.rawValue
                if let derivedAsset = memoryResult.manifest.derivedAssets.first(
                    where: { $0.originalAssetID == asset.id }
                ) {
                    photoAssetRoleByID[derivedAsset.id] = asset.role.rawValue
                }
            }
            if let compositionAsset = memoryResult.manifest.compositionAssets?.first {
                photoAssetRoleByID[compositionAsset.id] = compositionAsset.referenceRole.rawValue
            }
            let photoAssetReadback = await readMultiPhotoPhotoLibraryAssets(
                identifiers: saveSummary.identifiers,
                rolesByAssetID: photoAssetRoleByID
            )
            let manifestURL = try persistMultiPhotoManifest(
                memoryResult,
                photoLibraryIdentifiers: saveSummary.identifiers,
                photoLibraryFailures: saveSummary.failures,
                outputStoragePolicy: outputStoragePolicy,
                metadataSnapshot: metadataSnapshot
            )
            if let stagingDirectory,
               !saveToPhotos || (saveSummary.failures.isEmpty
                    && saveSummary.identifiers.count == saveSummary.expectedCount) {
                try? FileManager.default.removeItem(at: stagingDirectory)
            }
            guard ownsMultiPhotoProcessing(processingIdentity) else { return }
            let thumbnails = makeMultiPhotoThumbnails(memoryResult)
            multiPhotoThumbnails = thumbnails
            multiPhotoPlan = memoryResult.take.plan
            multiPhotoAppliedPhotoDimensions = memoryResult.take.plan.resolution?.appliedByRole ?? [:]

            let compositionAsset = memoryResult.manifest.compositionAssets?.first
            let compositionData = compositionAsset.flatMap {
                memoryResult.dataByCompositionAssetID[$0.id]
            }
            let heroAsset = memoryResult.take.assets.first { $0.role == .backWide }
                ?? memoryResult.take.assets.first
            let heroDerivative = heroAsset.flatMap { asset in
                memoryResult.manifest.derivedAssets.first { $0.originalAssetID == asset.id }
            }
            let heroData = compositionData ?? heroDerivative.flatMap {
                memoryResult.dataByDerivedAssetID[$0.id]
            } ?? heroAsset.flatMap { memoryResult.dataByAssetID[$0.id] }
            let maximumHostDelta = memoryResult.take.assets
                .map { abs($0.hostTimestampDeltaNanoseconds) }
                .max() ?? 0
            let maximumPresentationDelta = memoryResult.take.assets
                .map { abs($0.presentationTimestampDeltaNanoseconds) }
                .max() ?? 0
            recentResult = CaptureResult(
                kind: .photo,
                data: heroData,
                fileURL: manifestURL,
                mode: .multiPhoto,
                capturedAt: metadataSnapshot?.capturedAt ?? Date(),
                metadata: [
                    "takeID": memoryResult.take.takeID,
                    "capturePlan": memoryResult.take.plan.kind.rawValue,
                    "captureStrategy": memoryResult.take.plan.strategy?.rawValue ?? "unspecified",
                    "capturePhaseCount": String(memoryResult.manifest.phaseTimings.count),
                    "isExactSimultaneous": String(memoryResult.take.plan.isExactSimultaneous),
                    "assetCount": String(memoryResult.take.assets.count),
                    "derivedAssetCount": String(memoryResult.manifest.derivedAssets.count),
                    "compositionAssetCount": String(memoryResult.manifest.compositionAssets?.count ?? 0),
                    "compositionFOV": compositionAsset?.targetFOV.rawValue ?? "none",
                    "compositionAssetID": compositionAsset?.id ?? "none",
                    "derivativeErrorCount": String(memoryResult.manifest.errors.count),
                    "outputStoragePolicy": outputStoragePolicy.rawValue,
                    "maximumHostDeltaNanoseconds": String(maximumHostDelta),
                    "maximumPresentationDeltaNanoseconds": String(maximumPresentationDelta),
                    "photoLibraryFailureCount": String(saveSummary.failures.count),
                    "manifestURL": manifestURL.path,
                    "guideComposited": "false"
                ],
                savedToPhotos: saveSummary.failures.isEmpty
                    && saveSummary.identifiers.count == saveSummary.expectedCount
            )
            recentThumbnail = compositionData.flatMap(UIImage.init(data:))
                ?? thumbnails[.backWide]
                ?? thumbnails.values.first
            photoLibrarySync.refresh()
            let stagedRoles = staged.take.assets.map(\.role)
            let selectedRoles = requestedRoles ?? staged.take.plan.phases
                .flatMap(\.roles)
                .reduce(into: [MultiCameraRole]()) { roles, role in
                    if !roles.contains(role) { roles.append(role) }
                }
            let orientationReadback = memoryResult.take.assets.map { asset in
                guard let orientation = asset.orientationResolution else {
                    return "\(asset.role.rawValue):missing"
                }
                return [
                    asset.role.rawValue,
                    String(Int(orientation.previewRotationDegrees.rounded())),
                    String(Int(orientation.captureRotationDegrees.rounded())),
                    orientation.mirror ? "1" : "0",
                    orientation.physicalOrientation.rawValue,
                    String(orientation.orientationEpoch)
                ].joined(separator: ":")
            }.joined(separator: ",")
            multiPhotoCaptureReadbackValue = [
                "state=completed",
                "selected=\(selectedRoles.map(\.rawValue).joined(separator: ","))",
                "staged=\(stagedRoles.map(\.rawValue).joined(separator: ","))",
                "saved=\(memoryResult.take.assets.map(\.role.rawValue).joined(separator: ","))",
                "savedCount=\(memoryResult.take.assets.count)",
                "orientations=\(orientationReadback)",
                "composition=\(compositionAsset?.id ?? "none")",
                "photos=\(saveSummary.identifiers.count)",
                "expectedPhotos=\(saveSummary.expectedCount)",
                "photoAssets=\(photoAssetReadback)",
                "failures=\(saveSummary.failures.count)"
            ].joined(separator: ";")
            CameraDiagnostics.shared.record("multi_photo_capture_completed", fields: [
                "take_id": memoryResult.take.takeID,
                "plan": memoryResult.take.plan.kind.rawValue,
                "strategy": memoryResult.take.plan.strategy?.rawValue ?? "unspecified",
                "phase_count": String(memoryResult.manifest.phaseTimings.count),
                "exact_simultaneous": String(memoryResult.take.plan.isExactSimultaneous),
                "asset_count": String(memoryResult.take.assets.count),
                "selected_roles": selectedRoles.map(\.rawValue).joined(separator: ","),
                "saved_roles": memoryResult.take.assets.map(\.role.rawValue).joined(separator: ","),
                "saved_count": String(memoryResult.take.assets.count),
                "orientations": orientationReadback,
                "composition_asset_id": compositionAsset?.id ?? "none",
                "composition_fov": compositionAsset?.targetFOV.rawValue ?? "none",
                "photo_library_saved_count": String(saveSummary.identifiers.count),
                "photo_library_expected_count": String(saveSummary.expectedCount),
                "output_storage_policy": outputStoragePolicy.rawValue,
                "derived_asset_count": String(memoryResult.manifest.derivedAssets.count),
                "derivative_error_count": String(memoryResult.manifest.errors.count),
                "maximum_host_delta_nanoseconds": String(maximumHostDelta),
                "maximum_presentation_delta_nanoseconds": String(maximumPresentationDelta),
                "photo_library_failure_count": String(saveSummary.failures.count)
            ])
        } catch is CancellationError {
            if ownsMultiPhotoProcessing(processingIdentity) {
                multiPhotoCaptureReadbackValue = "state=cancelled"
                CameraDiagnostics.shared.record("multi_photo_processing_cancelled", fields: [
                    "take_id": staged.take.takeID
                ])
            }
        } catch {
            if ownsMultiPhotoProcessing(processingIdentity) {
                multiPhotoCaptureReadbackValue = "state=failed"
                CameraDiagnostics.shared.record(error: error, event: "multi_photo_processing_failed")
                publishError(error)
            }
        }
    }

    private func persistMultiPhotoStaging(
        _ staged: MultiPhotoStagedResult,
        lutConfiguration: MultiPhotoLUTConfiguration,
        lutLibrary: LUTLibrary,
        outputFormat: MultiPhotoOutputFormat,
        saveToPhotos: Bool,
        outputStoragePolicy: CaptureOutputStoragePolicy,
        compositionRequest: MultiPhotoCompositionRequest?,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> URL {
        try await Task.detached(priority: .utility) {
            let root = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let directory = root
                .appendingPathComponent("ShotGuide", isDirectory: true)
                .appendingPathComponent("MultiPhoto", isDirectory: true)
                .appendingPathComponent("Pending", isDirectory: true)
                .appendingPathComponent(staged.take.takeID, isDirectory: true)
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            var assetFiles: [String: String] = [:]
            for asset in staged.take.assets {
                guard let data = staged.dataByAssetID[asset.id] else {
                    throw CaptureError.saveFailed("멀티 사진 원본 데이터가 없습니다.")
                }
                let filename = asset.role.rawValue + ".photo"
                try data.write(
                    to: directory.appendingPathComponent(filename),
                    options: .atomic
                )
                assetFiles[asset.id] = filename
            }
            if let identifier = lutConfiguration.identifier,
               lutConfiguration.intensity > 0,
               let cube = lutLibrary.lut(for: identifier) {
                try JSONEncoder().encode(cube).write(
                    to: directory.appendingPathComponent("lut-snapshot.json"),
                    options: .atomic
                )
            }
            let journal = StoredMultiPhotoStagingManifest(
                take: staged.take,
                phaseTimings: staged.phaseTimings,
                assetFiles: assetFiles,
                lutConfiguration: lutConfiguration,
                outputFormat: outputFormat,
                saveToPhotos: saveToPhotos,
                outputStoragePolicy: outputStoragePolicy,
                compositionRequest: compositionRequest,
                photoLibraryIdentifiers: [:],
                photoLibraryFailures: [:],
                capturedAt: metadataSnapshot?.capturedAt ?? Date(),
                metadataSnapshot: metadataSnapshot
            )
            try CameraPrivacySanitizer.sanitizedJSONData(
                journal,
                dateEncodingStrategy: .iso8601
            ).write(
                to: directory.appendingPathComponent("staging.json"),
                options: .atomic
            )
            return directory
        }.value
    }

    private func checkpointMultiPhotoStaging(
        at directory: URL,
        photoLibraryIdentifiers: [String: String],
        photoLibraryFailures: [String: String]
    ) async throws {
        try await Task.detached(priority: .utility) {
            let journalURL = directory.appendingPathComponent("staging.json")
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let current = try decoder.decode(
                StoredMultiPhotoStagingManifest.self,
                from: Data(contentsOf: journalURL)
            )
            let updated = current.updatingPhotoLibraryState(
                identifiers: photoLibraryIdentifiers,
                failures: photoLibraryFailures
            )
            try CameraPrivacySanitizer.sanitizedJSONData(
                updated,
                dateEncodingStrategy: .iso8601
            ).write(to: journalURL, options: .atomic)
        }.value
    }

    private func resumePendingMultiPhotoProcessingIfNeeded() async {
        guard multiPhotoProcessingTask == nil else { return }
        _ = await CaptureProcessingQueue.shared.runPending(mode: .priorityRecovery)
        CaptureIdleScheduler.schedule()
    }

    private func schedulePriorityPhotoProcessing(takeID: String) {
        let pending = recentResult?.metadata["processingJobID"] == takeID ? recentResult : nil
        let taskID = UUID()
        priorityProcessingTasks[taskID] = Task { [weak self] in
            defer {
                self?.priorityProcessingTasks.removeValue(forKey: taskID)
                CaptureIdleScheduler.schedule()
            }
            do {
                try await Self.requestPhotoLibrarySaveAuthorization()
                let originalIDs = try await DeferredPhotoProcessing.shared.saveOriginals(takeID: takeID)
                if let self, let pending, !originalIDs.isEmpty,
                   self.recentResult?.metadata["processingJobID"] == takeID {
                    let original = CaptureResult(kind: .photo, data: pending.data, mode: pending.mode,
                        capturedAt: pending.capturedAt, metadata: pending.metadata.merging([
                            "processingState": "originals_saved", "originalSavedToPhotos": "true",
                            "originalPhotoLibraryIdentifiers": originalIDs.joined(separator: ";")
                        ]) { _, new in new }, savedToPhotos: true)
                    self.recentResult = original
                    self.photoLibrarySync.refresh()
                    self.updateCaptureReliabilityReadback(for: original)
                }
                let identifiers = try await DeferredPhotoProcessing.shared.processPriority(takeID: takeID)
                guard let self else { return }
                photoLibrarySync.refresh()
                guard let pending, recentResult?.metadata["processingJobID"] == takeID else { return }
                // RVWAP1015A: priority processing can finish local composition
                // inputs before there is a final Photos asset. Do not report saved.
                if identifiers.isEmpty {
                    recentResult = CaptureResult(
                        kind: .photo, data: pending.data, mode: pending.mode,
                        capturedAt: pending.capturedAt,
                        metadata: pending.metadata.merging([
                            "processingState": "waiting_for_composition",
                            "photoLibraryIdentifiers": ""
                        ]) { _, new in new }, savedToPhotos: false
                    )
                    if pending.mode == .multiPhoto {
                        multiPhotoCaptureReadbackValue = "state=waiting_for_composition;take_id=\(takeID)"
                    }
                    return
                }
                if pending.mode == .multiPhoto {
                    let reliabilityProbe = ProcessInfo.processInfo.arguments
                        .contains("-ShotGuideUITestMultiPhotoReliability")
                    let exportPhotosProbe = ProcessInfo.processInfo.arguments
                        .contains("-ShotGuideUITestMultiPhotoHorizonPhotosExport")
                    guard recentResult?.metadata["processingJobID"] == takeID,
                          multiPhotoCaptureReadbackValue.contains("take_id=" + takeID) else { return }
                    if !reliabilityProbe {
                        multiPhotoCaptureReadbackValue = "state=saved;take_id=\(takeID)"
                    } else {
                        guard let roles = pending.metadata["photoRoleOrder"]?.split(separator: ",").map({ String($0) }) else {
                            multiPhotoCaptureReadbackValue = Self.multiPhotoReadbackFailure(
                                takeID: takeID,
                                roles: [],
                                photoCount: identifiers.count,
                                originalCount: originalIDs.count,
                                horizonRoll: pending.metadata["horizonRollRadians"] ?? "unavailable"
                            )
                            return
                        }
                    guard roles.count == identifiers.count else {
                        guard recentResult?.metadata["processingJobID"] == takeID,
                              multiPhotoCaptureReadbackValue.contains("take_id=" + takeID) else { return }
                        multiPhotoCaptureReadbackValue = [
                            "state=failed",
                            "take_id=\(takeID)",
                            "selected=\(roles.joined(separator: ","))",
                            "staged=\(roles.joined(separator: ","))",
                            "saved=",
                            "savedCount=0",
                            "photos=\(identifiers.count)",
                            "expectedPhotos=\(roles.count)",
                            "photoAssets=",
                            "horizonRollRadians=\(pending.metadata["horizonRollRadians"] ?? "unavailable")",
                            "failures=1"
                        ].joined(separator: ";")
                        return
                    }
                    let expectedRoles = pending.metadata["photoRoleOrder"] ?? ""
                    guard recentResult?.metadata["processingJobID"] == takeID,
                          multiPhotoCaptureReadbackValue.contains("take_id=" + takeID) else { return }
                    let actualRoles = roles.joined(separator: ",")
                        guard !exportPhotosProbe || roles.count == originalIDs.count else {
                            multiPhotoCaptureReadbackValue = Self.multiPhotoReadbackFailure(
                                takeID: takeID,
                                roles: roles,
                                photoCount: identifiers.count,
                                originalCount: originalIDs.count,
                                horizonRoll: pending.metadata["horizonRollRadians"] ?? "unavailable"
                            )
                            return
                        }
                        let originalRoleIdentifiers = Dictionary(uniqueKeysWithValues: zip(roles, originalIDs))
                        let correctedRoleIdentifiers = Dictionary(uniqueKeysWithValues: zip(roles, identifiers))
                        let rolesByAssetID = Dictionary(uniqueKeysWithValues: roles.map { ($0, $0) })
                        do {
                            let photoAssetReadback = await readMultiPhotoPhotoLibraryAssets(
                                identifiers: correctedRoleIdentifiers,
                                rolesByAssetID: rolesByAssetID
                            )
                            try Self.validateMultiPhotoAssetReadback(
                                photoAssetReadback,
                                expectedRoles: roles
                            )
                            let artifactRelativePath: String?
                            if exportPhotosProbe {
                                artifactRelativePath = try await exportMultiPhotoPhotoResources(
                                    takeID: takeID,
                                    originalIdentifiers: originalRoleIdentifiers,
                                    correctedIdentifiers: correctedRoleIdentifiers
                                )
                            } else {
                                artifactRelativePath = nil
                            }
                            guard recentResult?.metadata["processingJobID"] == takeID,
                                  multiPhotoCaptureReadbackValue.contains("take_id=" + takeID) else { return }
                            var readbackFields = [
                                "state=saved",
                                "take_id=\(takeID)",
                                "selected=\(expectedRoles)",
                                "staged=\(expectedRoles)",
                                "saved=\(actualRoles)",
                                "savedCount=\(identifiers.count)",
                                "photos=\(identifiers.count)",
                                "expectedPhotos=\(roles.count)",
                                "photoAssets=\(photoAssetReadback)",
                                "horizonRollRadians=\(pending.metadata["horizonRollRadians"] ?? "unavailable")",
                                "failures=0"
                            ]
                            if let artifactRelativePath {
                                readbackFields.append("artifactPath=\(artifactRelativePath)")
                                readbackFields.append("artifactManifest=\(artifactRelativePath)/manifest.json")
                            }
                            multiPhotoCaptureReadbackValue = readbackFields.joined(separator: ";")
                        } catch {
                            CameraDiagnostics.shared.record(error: error, event: "multi_photo_probe_readback_failed", fields: [
                                "take_id": takeID,
                                "roles": expectedRoles
                            ])
                            multiPhotoCaptureReadbackValue = Self.multiPhotoReadbackFailure(
                                takeID: takeID,
                                roles: roles,
                                photoCount: identifiers.count,
                                originalCount: originalIDs.count,
                                horizonRoll: pending.metadata["horizonRollRadians"] ?? "unavailable"
                            )
                        }
                    }
                }
                let data: Data?
                if let identifier = identifiers.first,
                   let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject {
                    data = await withCheckedContinuation { continuation in
                        let options = PHImageRequestOptions()
                        options.version = .current
                        options.deliveryMode = .highQualityFormat
                        PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) {
                            data, _, _, _ in continuation.resume(returning: data)
                        }
                    }
                } else { data = nil }
                guard recentResult?.metadata["processingJobID"] == takeID else { return }
                let result = CaptureResult(
                    kind: .photo, data: data, mode: pending.mode, capturedAt: pending.capturedAt,
                    metadata: (recentResult?.metadata ?? pending.metadata).merging([
                        "processingState": "complete",
                        "photoLibraryIdentifiers": identifiers.joined(separator: ";")
                    ]) { _, new in new }, savedToPhotos: true
                )
                recentResult = result
                if let data { recentThumbnail = UIImage(data: data) }
                updateCaptureReliabilityReadback(for: result)
            } catch {
                guard !Task.isCancelled else { return }
                CameraDiagnostics.shared.record(error: error, event: "priority_photo_processing_failed")
                if let self, let pending,
                   pending.mode == .multiPhoto,
                   self.recentResult?.metadata["processingJobID"] == takeID,
                   self.multiPhotoCaptureReadbackValue.contains("take_id=" + takeID) {
                    if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestMultiPhotoReliability") {
                        let roles = pending.metadata["photoRoleOrder"] ?? ""
                        self.multiPhotoCaptureReadbackValue = Self.multiPhotoReadbackFailure(
                            takeID: takeID,
                            roles: roles.split(separator: ",").map { String($0) },
                            photoCount: 0,
                            originalCount: 0,
                            horizonRoll: pending.metadata["horizonRollRadians"] ?? "unavailable"
                        )
                    } else {
                        self.multiPhotoCaptureReadbackValue = "state=failed;take_id=\(takeID)"
                    }
                }
                self?.publishError(error)
            }
        }
    }

    // RECSP1015A: decoding an album cover must not hold the capture graph lease.
    private func scheduleRecentVideoThumbnail(for result: CaptureResult) {
        recentVideoThumbnailTask?.cancel()
        recentVideoThumbnailTask = nil
        guard let url = result.fileURL else { return }
        let capturedAt = result.capturedAt
        recentVideoThumbnailTask = Task(priority: .utility) { [weak self] in
            // Let an immediately queued next take win before starting a decoder.
            do { try await Task.sleep(for: .milliseconds(150)) }
            catch { return }
            guard !Task.isCancelled, self?.isLifecycleActive == true,
                  self?.isBusy == false, self?.isRecording == false,
                  self?.recentResult?.capturedAt == capturedAt,
                  self?.recentResult?.fileURL == url else { return }
            let image = await Self.videoThumbnail(at: url)
            guard !Task.isCancelled, let self,
                  isLifecycleActive,
                  recentResult?.capturedAt == capturedAt,
                  recentResult?.fileURL == url, let image else { return }
            recentThumbnail = image
        }
    }

    private func schedulePriorityVideoProcessing(jobID: UUID) {
        let pending = recentResult
        let taskID = UUID()
        priorityProcessingTasks[taskID] = Task { [weak self] in
            defer {
                self?.priorityProcessingTasks.removeValue(forKey: taskID)
                CaptureIdleScheduler.schedule()
            }
            do {
                try await Self.requestPhotoLibrarySaveAuthorization()
                let processed = try await DeferredCaptureProcessing.shared.processPriority(jobID: jobID) {
                    @MainActor [weak self] identifiers in
                    guard let self, let pending, !identifiers.isEmpty,
                          recentResult?.metadata["processingJobID"] == jobID.uuidString else { return }
                    let result = CaptureResult(
                        kind: .video, fileURL: pending.fileURL, pairedVideoURL: pending.pairedVideoURL,
                        mode: pending.mode, capturedAt: pending.capturedAt,
                        metadata: pending.metadata.merging([
                            "processingState": "originals_saved",
                            "originalSavedToPhotos": "true",
                            "originalPhotoLibraryIdentifiers": identifiers.joined(separator: ";")
                        ]) { _, new in new }, savedToPhotos: true
                    )
                    recentResult = result
                    photoLibrarySync.refresh()
                    updateCaptureReliabilityReadback(for: result)
                    CameraPerformanceProbe.shared.videoOriginalsCompleted(jobID, identifiers: identifiers)
                }
                let urls = processed.urls
                guard let self else { return }
                photoLibrarySync.refresh()
                guard let pending, let url = urls.first,
                      recentResult?.metadata["processingJobID"] == jobID.uuidString else { return }
                let thumbnail = await Self.videoThumbnail(at: url)
                guard recentResult?.metadata["processingJobID"] == jobID.uuidString else { return }
                let result = CaptureResult(
                    kind: .video, fileURL: url, pairedVideoURL: urls.dropFirst().first,
                    mode: pending.mode, capturedAt: pending.capturedAt,
                    metadata: (recentResult?.metadata ?? pending.metadata).merging([
                        "processingState": processed.photoLibraryIdentifiers.isEmpty ? "waiting_for_composition"
                            : (pending.mode == .creator || pending.metadata["compositionRequested"] == "true" ? "completed" : "sensors_saved"),
                        "photoLibraryVideoIdentifiers": processed.photoLibraryIdentifiers.joined(separator: ";"),
                        "backVideoURL": pending.mode == .creator || pending.metadata["compositionRequested"] == "true" ? (pending.metadata["backVideoURL"] ?? "") : url.path,
                        "frontVideoURL": pending.mode == .creator || pending.metadata["compositionRequested"] == "true" ? (pending.metadata["frontVideoURL"] ?? "") : (urls.dropFirst().first?.path ?? "")
                    ]) { _, new in new }, savedToPhotos: !processed.photoLibraryIdentifiers.isEmpty
                )
                recentResult = result
                recentThumbnail = thumbnail
                updateCaptureReliabilityReadback(for: result)
            } catch DeferredCaptureProcessing.ProcessingError.resourceConstrained {
                guard !Task.isCancelled, let self else { return }
                CameraDiagnostics.shared.record(
                    error: DeferredCaptureProcessing.ProcessingError.resourceConstrained,
                    event: "priority_video_processing_deferred"
                )
                guard let current = recentResult,
                      current.metadata["processingJobID"] == jobID.uuidString else { return }
                let result = CaptureResult(
                    kind: .video, fileURL: current.fileURL, pairedVideoURL: current.pairedVideoURL,
                    mode: current.mode, capturedAt: current.capturedAt,
                    metadata: current.metadata.merging([
                        "processingState": "waiting_for_resources"
                    ]) { _, new in new }, savedToPhotos: current.savedToPhotos
                )
                recentResult = result
                updateCaptureReliabilityReadback(for: result)
            } catch {
                guard !Task.isCancelled, let self else { return }
                CameraDiagnostics.shared.record(error: error, event: "priority_video_processing_failed")
                if let current = recentResult,
                   current.metadata["processingJobID"] == jobID.uuidString {
                    let nsError = error as NSError
                    let result = CaptureResult(
                        kind: .video,
                        fileURL: current.fileURL,
                        pairedVideoURL: current.pairedVideoURL,
                        mode: current.mode,
                        capturedAt: current.capturedAt,
                        metadata: current.metadata.merging([
                            "processingState": "failed",
                            "processingErrorDomain": nsError.domain,
                            "processingErrorCode": String(nsError.code)
                        ]) { _, new in new },
                        savedToPhotos: current.savedToPhotos
                    )
                    recentResult = result
                    updateCaptureReliabilityReadback(for: result)
                }
                publishError(error)
            }
        }
    }

    func cancelPriorityProcessing() {
        for task in priorityProcessingTasks.values { task.cancel() }
    }

    private static func requestPhotoLibrarySaveAuthorization() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            throw CaptureError.saveFailed("사진 보관함 권한이 필요합니다. 촬영 원본은 앱에 안전하게 보관되어 있습니다.")
        }
    }

    private func loadPendingMultiPhotoJob() async throws -> RecoveredMultiPhotoJob? {
        try await Task.detached(priority: .utility) {
            let root = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let pendingRoot = root
                .appendingPathComponent("ShotGuide", isDirectory: true)
                .appendingPathComponent("MultiPhoto", isDirectory: true)
                .appendingPathComponent("Pending", isDirectory: true)
            guard FileManager.default.fileExists(atPath: pendingRoot.path) else { return nil }
            let quarantineRoot = pendingRoot
                .deletingLastPathComponent()
                .appendingPathComponent("Quarantine", isDirectory: true)
            func quarantine(_ directory: URL, reason: String) {
                do {
                    try FileManager.default.createDirectory(
                        at: quarantineRoot,
                        withIntermediateDirectories: true
                    )
                    var destination = quarantineRoot.appendingPathComponent(
                        directory.lastPathComponent,
                        isDirectory: true
                    )
                    if FileManager.default.fileExists(atPath: destination.path) {
                        destination = quarantineRoot.appendingPathComponent(
                            directory.lastPathComponent + "-" + UUID().uuidString,
                            isDirectory: true
                        )
                    }
                    try FileManager.default.moveItem(at: directory, to: destination)
                    CameraDiagnostics.shared.record("multi_photo_staging_quarantined", fields: [
                        "take_id": directory.lastPathComponent,
                        "reason": reason
                    ])
                } catch {
                    CameraDiagnostics.shared.record(
                        error: error,
                        event: "multi_photo_staging_quarantine_failed",
                        fields: ["take_id": directory.lastPathComponent, "reason": reason]
                    )
                }
            }
            let directories = try FileManager.default.contentsOfDirectory(
                at: pendingRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            var candidates: [(StoredMultiPhotoStagingManifest, URL)] = []
            for directory in directories {
                guard (try? directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                    continue
                }
                let journalURL = directory.appendingPathComponent("staging.json")
                guard let data = try? Data(contentsOf: journalURL),
                      let journal = try? decoder.decode(
                          StoredMultiPhotoStagingManifest.self,
                          from: data
                      ) else {
                    quarantine(directory, reason: "invalid_journal")
                    continue
                }
                guard !journal.hasReachedRecoveryAttemptLimit else {
                    quarantine(directory, reason: "recovery_retry_limit")
                    continue
                }
                candidates.append((journal, directory))
            }
            for (journal, directory) in candidates.sorted(by: { $0.0.capturedAt < $1.0.capturedAt }) {
                var dataByAssetID: [String: Data] = [:]
                var byteCount = 0
                var isValid = true
                for asset in journal.take.assets {
                    guard let filename = journal.assetFiles[asset.id],
                          filename == URL(fileURLWithPath: filename).lastPathComponent,
                          let data = try? Data(
                            contentsOf: directory.appendingPathComponent(filename),
                            options: .mappedIfSafe
                          ) else {
                        isValid = false
                        break
                    }
                    byteCount += data.count
                    guard byteCount <= 128 * 1024 * 1024 else {
                        isValid = false
                        break
                    }
                    dataByAssetID[asset.id] = data
                }
                guard isValid, dataByAssetID.count == journal.take.assets.count else {
                    quarantine(directory, reason: "missing_or_oversized_original")
                    continue
                }
                return RecoveredMultiPhotoJob(
                    staged: MultiPhotoStagedResult(
                        take: journal.take,
                        phaseTimings: journal.phaseTimings,
                        dataByAssetID: dataByAssetID
                    ),
                    lutConfiguration: journal.lutConfiguration,
                    outputFormat: journal.outputFormat,
                    saveToPhotos: journal.saveToPhotos,
                    outputStoragePolicy: journal.outputStoragePolicy,
                    compositionRequest: journal.compositionRequest,
                    photoLibraryIdentifiers: journal.photoLibraryIdentifiers,
                    photoLibraryFailures: journal.photoLibraryFailures,
                    metadataSnapshot: journal.metadataSnapshot,
                    directory: directory
                )
            }
            return nil
        }.value
    }

    private func recordMultiPhotoRecoveryAttempt(at directory: URL) async throws {
        try await Task.detached(priority: .utility) {
            let journalURL = directory.appendingPathComponent("staging.json")
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let current = try decoder.decode(
                StoredMultiPhotoStagingManifest.self,
                from: Data(contentsOf: journalURL)
            )
            let updated = current.recordingRecoveryAttempt(at: Date())
            try CameraPrivacySanitizer.sanitizedJSONData(
                updated,
                dateEncodingStrategy: .iso8601
            ).write(to: journalURL, options: .atomic)
        }.value
    }

    private func validateMultiPhotoCapture(generation: Int) throws {
        try Task.checkCancellation()
        guard isLifecycleActive,
              lifecycleGeneration == generation,
              settings.mode == .multiPhoto else {
            throw CancellationError()
        }
    }

    func toggleRecording() {
        guard settings.mode.requiresVideoRecording || isRecording else { return }
        capture(source: "toggle_recording")
    }

    func toggleRecordingPause() {
        guard isRecording, !isBusy, !settings.usesMultiCamSession, settings.mode != .timeLapse else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                if isRecordingPaused {
                    try await captureService.resumeRecording()
                    isRecordingPaused = false
                    startRecordingTimer()
                    if AirPodsTrackRecorder.shared.isActive { try AirPodsTrackRecorder.shared.resume() }
                } else {
                    try await captureService.pauseRecording()
                    isRecordingPaused = true
                    stopRecordingTimer()
                    if AirPodsTrackRecorder.shared.isActive { try AirPodsTrackRecorder.shared.pause() }
                }
            } catch {
                publishError(error)
            }
        }
    }

    func capturePhotoDuringRecording() {
        guard settings.mode.supportsPhotoDuringRecording else {
            publishError(CaptureError.unsupported("현재 모드에서는 녹화 중 사진 촬영을 지원하지 않습니다."))
            return
        }
        guard isRecording, !isBusy, !photoDuringRecordingInFlight else { return }
        photoDuringRecordingInFlight = true
        let colorEffect = currentLUTSelectionSnapshot(allowsCreativeEffect: settings.photoCodec != .raw)
        let regionalLUT = activeRegionalLUT
        let mode = settings.mode
        let codec = settings.photoCodec
        let saveToPhotos = settings.saveToPhotos
        let originalPublicationIntent = colorEffect.originalPublicationIntent(regionalHasEffect: regionalLUT?.hasEffect == true)
        let storagePolicy: CaptureOutputStoragePolicy = originalPublicationIntent == false ? .processedOnly : settings.outputStoragePolicy
        Task { [weak self] in
            guard let self else { return }
            defer { photoDuringRecordingInFlight = false }
            do {
                let metadataSnapshot = captureMetadataSnapshot(
                    mediaFields: ["captureType": "photoDuringRecording"]
                )
                let native = try await captureService.capturePhotoWhileRecording(
                    saveToPhotos: colorEffect.item == nil ? nil : false,
                    metadataSnapshot: metadataSnapshot
                )
                guard let item = colorEffect.item else {
                    recentResult = native
                    if let data = native.data { recentThumbnail = UIImage(data: data) }
                    photoLibrarySync.refresh()
                    return
                }
                if saveToPhotos {
                    let takeID: String
                    do {
                        takeID = try await DeferredPhotoProcessing.shared.enqueueSinglePhoto(
                            nativeResult: native, lutCube: item.cube,
                            intensity: colorEffect.intensity, codec: codec,
                            backgroundOnly: regionalLUT != nil,
                            metadataSnapshot: metadataSnapshot,
                            regionalLUT: regionalLUT, storagePolicy: storagePolicy,
                            publishOriginalToPhotos: originalPublicationIntent
                        )
                    } catch {
                        recentResult = native
                        throw error
                    }
                    recentResult = CaptureResult(
                        kind: .photo, mode: mode, capturedAt: native.capturedAt,
                        metadata: native.metadata.merging([
                            "processingState": "processing_lut",
                            "processingJobID": takeID
                        ]) { _, new in new }, savedToPhotos: false
                    )
                    schedulePriorityPhotoProcessing(takeID: takeID)
                } else if let data = native.photoPayload?.imageData ?? native.data {
                    let output = try await Task.detached(priority: .userInitiated) {
                        if regionalLUT != nil {
                            let pixelFormat = native.metadata["depthDataPixelFormat"].flatMap(UInt32.init)
                            let disparityFormats: Set<OSType> = [
                                kCVPixelFormatType_DisparityFloat16, kCVPixelFormatType_DisparityFloat32
                            ]
                            return try CinematicBackgroundLUTRenderer.apply(
                                item, intensity: colorEffect.intensity, to: data,
                                depthData: native.photoPayload?.depthData,
                                depthIsDisparity: pixelFormat.map(disparityFormats.contains) ?? false,
                                portraitEffectsMatte: native.photoPayload?.portraitEffectsMatte,
                                codec: codec, regionalLUT: regionalLUT
                            ).data
                        }
                        return try CameraLUTRenderer.apply(
                            item, intensity: colorEffect.intensity, to: data, codec: codec
                        )
                    }.value
                    recentResult = try await captureService.saveProcessedPhoto(
                        output, mode: mode,
                        metadata: native.metadata.merging([
                            "lutIdentifier": regionalLUT?.metadataIdentifier ?? item.id,
                            "lutScope": regionalLUT != nil ? "regions" : "full_frame"
                        ]) { _, new in new },
                        saveToPhotos: false, codec: codec, metadataSnapshot: metadataSnapshot
                    )
                    recentThumbnail = UIImage(data: output)
                } else {
                    throw CaptureError.captureFailed("녹화 중 사진 원본이 없습니다.")
                }
            } catch {
                publishError(error)
            }
        }
    }

    func captureBurst(count: Int = 10) {
        guard accessState == .ready,
              settings.mode.isPhotoMode,
              settings.mode != .multiPhoto,
              !isBusy else { return }
        invalidateCaptureTask()
        let captureGeneration = captureTaskCoordinator.generation
        captureTaskCoordinator.install(Task { [weak self] in
            guard let self else { return }
            guard captureTaskCoordinator.generation == captureGeneration else { return }
            isBusy = true
            defer {
                if captureTaskCoordinator.finish(if: captureGeneration) {
                    isBusy = false
                }
            }
            do {
                let captureSettings = settings
                let metadataSnapshot = captureMetadataSnapshot(
                    mediaFields: ["captureType": "burst"]
                )
                let results = try await captureService.captureBurst(
                    settings: captureSettings,
                    count: count,
                    metadataSnapshot: metadataSnapshot
                )
                var selectedResult = results.last
                let rawBurstMerge: FocusStackMergeResult?
                if captureSettings.photoCodec == .raw {
                    do {
                        rawBurstMerge = try await rawBurstMerger.merge(
                            imageData: results.compactMap(\.data),
                            outputFormat: .heif
                        )
                    } catch let error as FocusStackMergeError {
                        let description = error == .heifEncodingFailed
                            ? "RAW burst 합성 HEIF를 인코딩할 수 없습니다."
                            : error.localizedDescription
                        throw CaptureError.captureFailed(description)
                    }
                } else {
                    rawBurstMerge = nil
                }
                if let merged = rawBurstMerge {
                    selectedResult = try await captureService.saveProcessedPhoto(
                        merged.data,
                        mode: captureSettings.mode,
                        metadata: [
                            "burstPipeline": "raw_registered_focus_fusion_v1",
                            "burstOriginalCount": String(results.count),
                            "burstReferenceFrameIndex": String(merged.referenceFrameIndex),
                            "burstAlignedFrameCount": String(merged.alignedFrameCount),
                            "burstRejectedFrameIndices": merged.rejectedFrameIndices
                                .map(String.init).joined(separator: ","),
                            "nativeOriginalPreserved": String(
                                results.allSatisfy(\.savedToPhotos)
                            )
                        ],
                        saveToPhotos: captureSettings.saveToPhotos,
                        codec: .heif,
                        metadataSnapshot: metadataSnapshot
                    )
                }
                guard captureTaskCoordinator.generation == captureGeneration else { return }
                if let result = selectedResult {
                    recentResult = result
                    if let data = result.data { recentThumbnail = UIImage(data: data) }
                    photoLibrarySync.refresh()
                }
            } catch is CancellationError {
                return
            } catch {
                guard captureTaskCoordinator.generation == captureGeneration else { return }
                publishError(error)
            }
        })
    }

    func startQuickTake() {
        guard accessState == .ready,
              settings.mode.isPhotoMode,
              settings.mode != .multiPhoto,
              !isRecording,
              !isBusy else { return }
        var quickSettings = settings
        quickSettings.mode = .video
        quickSettings.livePhotoEnabled = false
        quickSettings.frameRate = 30
        quickSettings.videoResolution = .hd1080
        isQuickTake = true
        startRecording(settings: quickSettings, source: "quick_take")
    }

    func stopQuickTake() {
        guard isQuickTake, isRecording else { return }
        stopRecording(restorePreviewSettings: true)
    }

    func setQualityLabEnabled(_ enabled: Bool) {
        qualityLab.setOptIn(enabled)
        qualityLabEnabled = enabled
        refreshPreviewFrameDeliveryAfterControlChange()
    }

    func qualityLabExportURL() -> URL? {
        qualityLab.exportURL()
    }

    func deleteAllQualitySamples() {
        do {
            try qualityLab.deleteAll()
        } catch {
            publishError(error)
        }
    }

    func selectLUT(_ identifier: String) {
        guard availableLUTs.contains(where: { $0.id == identifier }) else { return }
        let previous = selectedLUTIdentifier
        selectedLUTIdentifier = identifier
        if settings.photoCodec == .raw {
            var updated = settings
            updated.photoCodec = capability.photoQuality.supportsHEIF ? .heif : .jpeg
            applySettings(updated)
        }
        CameraDiagnostics.shared.record("lut_selection_changed", fields: [
            "from": previous,
            "to": identifier,
            "mode": settings.mode.rawValue,
            "orientation_epoch": String(cameraOrientationState.epoch),
            "rotation_angle": String(cameraOrientationState.videoRotationAngle)
        ])
    }

    func selectSensorRAW() {
        guard sensorRAWCaptureAvailable else {
            publishError(CaptureError.unsupported("Apple ProRAW는 지원되는 iPhone Pro의 Photo 모드에서 사용할 수 있습니다."))
            return
        }
        selectedLUTIdentifier = "identity"
        var updated = settings
        updated.photoCodec = .raw
        updated.livePhotoEnabled = false
        updated.aspectRatio = .fourByThree
        applySettings(updated)
        CameraDiagnostics.shared.record("sensor_raw_selected", fields: [
            "mode": settings.mode.rawValue,
            "capture_format": "apple_proraw_dng",
            "creative_lut": "identity"
        ])
    }

    func importLUT(from url: URL) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await lutLibrary.importCube(from: url)
                availableLUTs = result.items
                if supportsRegionalLUT {
                    selectEditingLUT(result.importedIdentifier)
                } else {
                    selectedLUTIdentifier = result.importedIdentifier
                }
                reconcileGlobalLUTSelection()
            } catch {
                publishError(error)
            }
        }
    }

    private func reconcileGlobalLUTSelection() {
        guard availableLUTs.contains(where: { $0.id == selectedLUTIdentifier }) else {
            selectedLUTIdentifier = "identity"
            return
        }
        for role in MultiCameraRole.allCases {
            UserDefaults.standard.removeObject(forKey: "camera.multiPhoto.lut.\(role.rawValue)")
        }
    }

    // MODBEN1002: cold and warm paths must configure the same physical input.
    private func singleCaptureSettings(for requested: ShotGuideCaptureSettings) -> ShotGuideCaptureSettings {
        var applied = requested
        let configuration = dualAspectPreviewConfiguration
        if requested.mode == .dualAspect,
           !configuration.lensConfiguration.usesIndependentLenses,
           let sharedLensID = configuration.lensConfiguration.verticalLensID {
            applied.position = capability.lenses.first(where: { $0.id == sharedLensID })
                .map { $0.position == .front ? .front : .back } ?? .back
            applied.mirrorFrontCamera = false
            applied.lensID = sharedLensID
            applied.videoResolution = sharedDualAspectSourceResolution(configuration)
            applied.frameRate = max(configuration.verticalFrameRate, configuration.horizontalFrameRate)
        }
        return applied
    }

    private func captureGraphSignature(for settings: ShotGuideCaptureSettings) -> CaptureGraphSignature {
        CaptureGraphSignature.forSettings(
            singleCaptureSettings(for: settings),
            dualAspectUsesIndependentLenses: settings.mode == .dualAspect
                && dualAspectPreviewConfiguration.lensConfiguration.usesIndependentLenses
        )
    }

    private func captureGraphPlan(
        for settings: ShotGuideCaptureSettings,
        generation: Int
    ) -> CaptureGraphPlan {
        CaptureGraphPlan(
            generation: CaptureGeneration(rawValue: UInt64(max(0, generation))),
            signature: captureGraphSignature(for: settings),
            settings: settings.contractSettings
        )
    }

    private func prepareCaptureGraph(
        for settings: ShotGuideCaptureSettings,
        generation: Int
    ) async throws -> CaptureGraphPlan {
        let plan = captureGraphPlan(for: settings, generation: generation)
        let stop: CaptureSessionStopOperation
        switch plan.signature.family {
        case .single:
            let service = captureService
            stop = { await service.reset() }
        case .multiCam:
            let service = multiCamService
            stop = { try? await service.reset() }
        case .dualAspect:
            let service = dualAspectLensService
            stop = { try? await service.stop() }
        case .multiPhoto:
            let service = multiPhotoCaptureService
            stop = { try? await service.stop() }
        }
        try await captureSessionCoordinator.prepare(plan, stop: stop)
        return plan
    }

    private func microphoneCaptureReadiness(
        for settings: ShotGuideCaptureSettings
    ) -> CaptureResourceReadiness {
        guard settings.mode.requiresVideoRecording, settings.mode != .timeLapse else {
            return .ready
        }
        switch microphoneReadiness.overallReadiness {
        case .ready: return CaptureResourceReadiness.ready
        case .degraded: return CaptureResourceReadiness.degraded
        case .unavailable: return CaptureResourceReadiness.unavailable
        }
    }

    private func recordCreatorAudioRoutePrepared(for settings: ShotGuideCaptureSettings) {
        guard settings.mode == .creator else { return }
        CameraDiagnostics.shared.record("creator_audio_route_prepared", fields: [
            "readiness": microphoneReadiness.readbackValue,
            "first_sample_pending": String(audioWaveforms.isEmpty)
        ])
    }

    private func activeGraph(for signature: CaptureGraphSignature) -> ActiveCaptureGraph {
        switch signature.family {
        case .single: .single
        case .multiCam: .multiCam
        case .dualAspect: .dualAspect
        case .multiPhoto: .multiPhoto
        }
    }

    /// Shared-lens Dual Aspect runs on the single-session graph family.
    private func signature(_ signature: CaptureGraphSignature, backs graph: ActiveCaptureGraph) -> Bool {
        let family = activeGraph(for: signature)
        return family == graph || (graph == .dualAspect && family == .single)
    }

    private func startCapture(
        resourcesAlreadyReset: Bool = false,
        transitionOperation: CaptureTransitionOperation? = nil
    ) {
        guard isLifecycleActive else { return }
        guard startupTask == nil, !hasActiveCaptureSession else { return }
        // MDMUIX1001: deterministic UI-only entry on simulator or managed devices.
        if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestCameraRestricted") {
            updateAccessState(from: CaptureError.cameraRestricted)
            return
        }
        if let transitionOperation {
            guard transitionCoordinator.isCurrent(transitionOperation) else { return }
            lifecycleGeneration = transitionOperation.expectedStartupGeneration
        } else {
            lifecycleGeneration &+= 1
        }
        let generation = lifecycleGeneration
        let captureGeneration = CaptureGeneration(rawValue: UInt64(max(0, generation)))
        CameraLaunchJournal.markActive()
        if !isModeTransitioning { activeCaptureGraph = .none }
        CameraDiagnostics.shared.record("camera_start_requested", fields: [
            "mode": settings.mode.rawValue,
            "position": settings.position.rawValue,
            "operation_id": transitionOperation.map { String($0.id) } ?? "lifecycle",
            "resources_already_reset": String(resourcesAlreadyReset)
        ])
        let pendingShutdown = shutdownTask
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-ShotGuideCameraDemo") {
            startupTask = Task { [weak self] in
                guard let self else { return }
                defer {
                    if lifecycleGeneration == generation {
                        startupTask = nil
                        if transitionOperation != nil { isBusy = false }
                    }
                }
                await captureService.advanceVideoFrameSinkGeneration(to: captureGeneration)
                await pendingShutdown?.value
                // MODLAY1003: keep the old graph alive long enough for UI regression checks.
                let arguments = ProcessInfo.processInfo.arguments
                if transitionOperation != nil,
                   let index = arguments.firstIndex(of: "-ShotGuideUITestModeTransitionDelay"),
                   arguments.indices.contains(index + 1),
                   let seconds = Double(arguments[index + 1]), seconds > 0, seconds <= 12 {
                    try? await Task.sleep(for: .seconds(seconds))
                }
                guard !Task.isCancelled else { return }
                let previewsMultiPhoto = ProcessInfo.processInfo.arguments.contains(
                    "-ShotGuideUITestMultiPhotoReliability"
                )
                let videoFormatMenuFixture = ProcessInfo.processInfo.arguments.contains(
                    "-ShotGuideUITestVideoFormatMenus"
                )
                let sensorSelectionFixture = ProcessInfo.processInfo.arguments.contains(
                    "-ShotGuideUITestSensorSelection"
                )
                var demoCapability = CameraUIOnlyPreview.fixtureCapability
                demoCapability.supportsMultiPhoto = previewsMultiPhoto
                if videoFormatMenuFixture {
                    demoCapability.lenses = demoCapability.lenses.map { lens in
                        guard lens.id == "demo-back" else { return lens }
                        return CameraLens(
                            id: lens.id,
                            position: lens.position,
                            kind: .wide,
                            localizedName: lens.localizedName,
                            minimumZoomFactor: lens.minimumZoomFactor,
                            maximumZoomFactor: lens.maximumZoomFactor,
                            supportsFlash: lens.supportsFlash,
                            supportsTorch: lens.supportsTorch,
                            supportsDepth: lens.supportsDepth,
                            nativeZoomFactor: lens.nativeZoomFactor,
                            isVirtualDevice: false,
                            minimumFocusDistanceMillimeters: lens.minimumFocusDistanceMillimeters
                        )
                    }
                    let videoOptions = demoCapability.formats.flatMap { format in
                        [24.0, 25.0, 30.0, 48.0, 50.0, 60.0, 120.0, 240.0].compactMap { frameRate -> DualCaptureVideoOption? in
                            guard format.minimumFrameRate <= frameRate,
                                  format.maximumFrameRate >= frameRate else { return nil }
                            return DualCaptureVideoOption(
                                resolution: CaptureVideoResolution(width: format.width, height: format.height),
                                frameRate: frameRate,
                                width: format.width,
                                height: format.height
                            )
                        }
                    }
                    availableDualVideoOptions = videoOptions
                    availableDualFrontVideoOptions = videoOptions
                    availableDualBackVideoOptions = videoOptions
                    if !sensorSelectionFixture,
                       dualAspectPreviewConfiguration.lensConfiguration.verticalLensID != "demo-back"
                        || dualAspectPreviewConfiguration.lensConfiguration.horizontalLensID != "demo-back" {
                        dualAspectPreviewConfiguration = DualAspectPreviewConfiguration(
                            lensConfiguration: DualAspectLensConfiguration(
                                verticalLensID: "demo-back",
                                horizontalLensID: "demo-back",
                                sourcePolicy: .sharedSensorCrop
                            )
                        )
                    }
                }
                if sensorSelectionFixture {
                    demoCapability.lenses = demoCapability.lenses.map { lens in
                        guard lens.id == "demo-back", lens.isVirtualDevice else { return lens }
                        return CameraLens(
                            id: lens.id,
                            position: lens.position,
                            kind: .wide,
                            localizedName: lens.localizedName,
                            minimumZoomFactor: lens.minimumZoomFactor,
                            maximumZoomFactor: lens.maximumZoomFactor,
                            supportsFlash: lens.supportsFlash,
                            supportsTorch: lens.supportsTorch,
                            supportsDepth: lens.supportsDepth,
                            nativeZoomFactor: 1,
                            isVirtualDevice: false,
                            minimumFocusDistanceMillimeters: lens.minimumFocusDistanceMillimeters
                        )
                    }
                    demoCapability.lenses += [
                        CameraLens(
                            id: "demo-ultra",
                            position: .back,
                            kind: .ultraWide,
                            localizedName: "Ultra Wide Camera",
                            nativeZoomFactor: 0.5
                        ),
                        CameraLens(
                            id: "demo-telephoto",
                            position: .back,
                            kind: .telephoto,
                            localizedName: "Telephoto Camera",
                            nativeZoomFactor: 3
                        )
                    ]
                    let sensorFormats = demoCapability.formats
                        .filter { $0.deviceID == "demo-back" }
                        .flatMap { format in
                            ["demo-ultra", "demo-telephoto"].map { deviceID in
                                CameraFormat(
                                    id: format.id.replacingOccurrences(of: "demo-back", with: deviceID),
                                    deviceID: deviceID,
                                    position: .back,
                                    width: format.width,
                                    height: format.height,
                                    minimumFrameRate: format.minimumFrameRate,
                                    maximumFrameRate: format.maximumFrameRate,
                                    pixelFormatType: format.pixelFormatType,
                                    supportsHDR: format.supportsHDR,
                                    supportsMultiCam: format.supportsMultiCam,
                                    supportsCinematicVideo: format.supportsCinematicVideo,
                                    supportsSpatialVideo: format.supportsSpatialVideo
                                )
                            }
                        }
                    demoCapability.formats += sensorFormats
                    availableDualBackCameraIDs = ["demo-back", "demo-ultra", "demo-telephoto"]
                    let fixtureLensIDs = Set(demoCapability.lenses.map(\.id))
                    let fixtureConfiguration = dualAspectPreviewConfiguration.lensConfiguration
                    if settings.mode == .dualAspect,
                       fixtureConfiguration.verticalLensID.map(fixtureLensIDs.contains) != true
                        || fixtureConfiguration.horizontalLensID.map(fixtureLensIDs.contains) != true {
                        dualAspectPreviewConfiguration = DualAspectPreviewConfiguration(
                            lensConfiguration: DualAspectLensConfiguration(
                                verticalLensID: "demo-back",
                                horizontalLensID: "demo-ultra",
                                sourcePolicy: .independentSensors
                            )
                        )
                    }
                }
                capability = demoCapability
                if settings.dualFrontLensID == nil {
                    settings.dualFrontLensID = demoCapability.lenses.first(where: { $0.position == .front && !$0.isVirtualDevice })?.id
                }
                if settings.dualBackLensID == nil { settings.dualBackLensID = "demo-back" }
                if !availableModes.contains(settings.mode) { settings.mode = .photo }
                do {
                    let plan = try await prepareCaptureGraph(
                        for: settings,
                        generation: generation
                    )
                    _ = try await captureSessionCoordinator.start(
                        generation: plan.generation
                    ) { _ in true }
                    try await captureSessionCoordinator.publish(CaptureReadiness(
                        generation: plan.generation,
                        mode: plan.settings.mode,
                        camera: .ready,
                        preview: .ready,
                        microphone: .ready
                    ))
                    guard isLifecycleActive, lifecycleGeneration == generation else { return }
                    isModeTransitioning = false
                    accessState = .ready
                    CameraLaunchJournal.markClean()
                    hasActiveCaptureSession = true
                    if previewsMultiPhoto && settings.mode == .multiPhoto
                        && !arguments.contains("-ShotGuideUITestDegradedMultiPhotoPreview") {
                        activeCaptureGraph = .multiPhoto
                    } else if videoFormatMenuFixture && settings.usesMultiCamSession {
                        activeCaptureGraph = .multiCam
                    } else if videoFormatMenuFixture && settings.mode == .dualAspect {
                        activeCaptureGraph = .dualAspect
                    } else {
                        activeCaptureGraph = .single
                    }
                    activeCaptureSignature = plan.signature
                    levelMonitor.start()
                    if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestAudioLevelMeters") {
                        audioWaveforms = Self.simulatorAudioLevelMeterSnapshots(
                            enhanced: settings.mode == .video && settings.enhancedMicrophoneEnabled
                        )
                    }
                } catch {
                    guard isLifecycleActive, lifecycleGeneration == generation else { return }
                    accessState = .unavailable
                    publishError(error)
                }
            }
            return
        }
#endif
        if !hasCompletedInitialCameraCheck { accessState = .checking }
        startupTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if lifecycleGeneration == generation {
                    startupTask = nil
                    if transitionOperation != nil { isBusy = false }
                    scheduleDeferredCameraControlIfReady()
                }
            }
            // MODSW1015A: this cold start resets the old graph below (or it was already
            // reset), so do not spend session commits detaching its outputs first.
            await captureService.advanceVideoFrameSinkGeneration(to: captureGeneration, detachesOutputs: false)
            await pendingShutdown?.value
            guard !Task.isCancelled else { return }
            var initialMicrophonePreparation: Task<MicrophoneReadinessReport, Never>?
            do {
                guard isLifecycleActive, lifecycleGeneration == generation else { return }
                if let transitionOperation,
                   !transitionCoordinator.isCurrent(transitionOperation) {
                    return
                }
                if !hasCompletedInitialCameraCheck {
                    switch await captureService.requestAuthorization() {
                    case .authorized:
                        break
                    case .restricted:
                        throw CaptureError.cameraRestricted
                    case .denied:
                        throw CaptureError.cameraDenied
                    case .checking, .unavailable:
                        throw CaptureError.cameraUnavailable
                    }
                    if settings.mode.requiresVideoRecording,
                       settings.mode != .timeLapse {
                        initialMicrophonePreparation = Task { [captureService] in
                            await captureService.prepareMicrophoneRoutes()
                        }
                    }
                } else if settings.mode.requiresVideoRecording,
                          settings.mode != .timeLapse,
                          microphoneReadiness.overallReadiness != .ready {
                    microphoneReadiness = await captureService.prepareMicrophoneRoutes()
                }
                if !resourcesAlreadyReset {
                    let graphs = Set(
                        [activeCaptureGraph, preparingCaptureGraph]
                            .compactMap { $0 }
                            .filter { $0 != .none }
                    )
                    if !graphs.isEmpty {
                        await resetCaptureResources(
                            graphs: graphs,
                            reason: "startup",
                            preservePresentationGraph: isModeTransitioning
                        )
                    } else {
                        CameraDiagnostics.shared.record("camera_startup_reset_skipped", fields: [
                            "reason": hasCompletedInitialCameraCheck ? "no_active_graph" : "cold_launch"
                        ])
                    }
                }
                try Task.checkCancellation()
                guard isLifecycleActive, lifecycleGeneration == generation else { return }
                if settings.mode == .dualAspect {
                    if capability.formats.isEmpty {
                        capability = try await discoverAuthorizedCapabilities()
                        guard isLifecycleActive, lifecycleGeneration == generation else { return }
                    }
                    ensureDualAspectLensSelection(from: capability)
                }
                if settings.mode == .video, needsInitialVideoDefaults {
                    if capability.formats.isEmpty {
                        capability = try await discoverAuthorizedCapabilities()
                        guard isLifecycleActive, lifecycleGeneration == generation else { return }
                    }
                    if let selection = Self.preferredDefaultVideoFormat(in: capability, hdrEnabled: settings.hdrEnabled) {
                        var initialSettings = settings
                        initialSettings.position = .back
                        initialSettings.lensID = selection.lensID
                        initialSettings.zoomFactor = 1
                        // Automatic startup must use the same combination
                        // support as the menu. The sensor's unconstrained
                        // maximum can be invalid for Enhanced Microphone.
                        guard selectMaximumCombinationFormat(&initialSettings) else {
                            throw CaptureError.unsupported("No supported initial video format for this camera combination.")
                        }
                        settings = initialSettings
                        needsInitialVideoDefaults = false
                        Self.saveSettings(settings)
                        CameraDiagnostics.shared.record("video_initial_format_selected", fields: [
                            "resolution": settings.videoResolution.rawValue,
                            "frame_rate": String(settings.frameRate),
                            "enhanced_mic": String(settings.enhancedMicrophoneEnabled),
                            "stabilization_choice": settings.effectiveVideoStabilizationChoice.rawValue,
                            "lens_kind": "wide",
                            "zoom": "1"
                        ])
                    }
                }
                // A restored enhanced-mic preference needs the same explicit
                // format decision as a live menu change, before building a graph.
                if settings.mode == .video, settings.enhancedMicrophoneEnabled {
                    if capability.formats.isEmpty {
                        capability = try await discoverAuthorizedCapabilities()
                        guard isLifecycleActive, lifecycleGeneration == generation else { return }
                    }
                    if presentMicrophoneFormatConflictIfNeeded(settings) {
                        accessState = .unavailable
                        hasActiveCaptureSession = false
                        isModeTransitioning = false
                        isBusy = false
                        return
                    }
                }
                let requestedMode = settings.mode
                let targetSignature = captureGraphSignature(for: settings)
                preparingCaptureGraph = activeGraph(for: targetSignature)
                applyPreviewFrameDeliveryPolicy(for: settings)
                let singlePreviewFramesRequired = singlePreviewFrameDeliveryRequired(for: settings)
                await captureService.setVideoFrameSink(
                    singlePreviewFramesRequired ? sensorDriver : nil,
                    generation: captureGeneration
                )
                let requestedDualCapture = settings.usesMultiCamSession
                let requestedMultiPhoto = requestedMode == .multiPhoto
                CameraDiagnostics.shared.refreshRuntimeResourceState()
                refreshResourceHealth()
                if requestedDualCapture,
                   !resourceAllows(.multiCameraCapture) {
                    accessState = .unavailable
                    publishError(CaptureError.unsupported(resourceBlockReason(.multiCameraCapture)))
                    return
                }
                let usesDegradedMultiPhotoPreview = requestedMultiPhoto
                    && !resourceAllows(.multiPhotoCapture)
                let lensConfiguration = dualAspectPreviewConfiguration.lensConfiguration
                let requestedIndependentDualAspect = requestedMode == .dualAspect
                    && lensConfiguration.usesIndependentLenses
                let requiresAdvancedGraph = requestedDualCapture
                    || (requestedMultiPhoto && !usesDegradedMultiPhotoPreview)
                    || requestedIndependentDualAspect

                var discovered: CaptureCapability
                var singleStartupPlan: CaptureGraphPlan?
                if requiresAdvancedGraph {
                    discovered = hasCompletedInitialCameraCheck
                        ? capability
                        : try await discoverAuthorizedCapabilities()
                } else {
                    var singleCaptureSettings = settings
                    if usesDegradedMultiPhotoPreview {
                        singleCaptureSettings.mode = .photo
                        singleCaptureSettings.position = .back
                        singleCaptureSettings.lensID = nil
                        singleCaptureSettings.livePhotoEnabled = false
                        preparingCaptureGraph = .single
                    }
                    singleCaptureSettings = self.singleCaptureSettings(for: singleCaptureSettings)
                    let preparedSingleSettings = singleCaptureSettings
                    let service = captureService
                    let plan: CaptureGraphPlan
                    if usesDegradedMultiPhotoPreview {
                        plan = CaptureGraphPlan(
                            generation: CaptureGeneration(rawValue: UInt64(max(0, generation))),
                            signature: captureGraphSignature(for: preparedSingleSettings),
                            settings: settings.contractSettings
                        )
                        try await captureSessionCoordinator.prepare(
                            plan,
                            stop: { await service.reset() }
                        )
                    } else {
                        plan = try await prepareCaptureGraph(
                            for: preparedSingleSettings,
                            generation: generation
                        )
                    }
                    discovered = try await captureSessionCoordinator.start(
                        generation: plan.generation
                    ) { lease in
                        try await service.start(
                            settings: preparedSingleSettings,
                            checkpoint: { try await lease.checkpoint() }
                        )
                    }
                    singleStartupPlan = plan
                    if requestedMode == .dualAspect,
                       !requestedIndependentDualAspect {
                        dualAspectLensSupport = Self.dualAspectSharedLensSupportReport(
                            configuration: dualAspectPreviewConfiguration,
                            capability: discovered,
                            commonEpoch: cameraOrientationState.epoch,
                            physicalOrientation: physicalDeviceOrientation
                        )
                    }
                    if requestedMode != .dualAspect {
                        await reconcileSettingsWithAppliedCapture(using: discovered)
                    }
                }
                sensorRegistryReadbackValue = await captureService.sensorRegistryReadback()
                guard isLifecycleActive, lifecycleGeneration == generation else {
                    CameraDiagnostics.shared.record("camera_stale_startup_discarded", fields: [
                        "stale_generation": String(generation),
                        "current_generation": String(lifecycleGeneration),
                        "target_graph": targetSignature.family.rawValue
                    ])
                    return
                }
                let dualReport = await multiCamService.capabilityReport()
                CameraDiagnostics.shared.recordRuntimeCaptureMetrics(
                    hardwareCost: dualReport.hardwareCost,
                    systemPressureCost: dualReport.systemPressureCost
                )
                refreshResourceHealth()
                availableDualBackCameraIDs = Set(await multiCamService.supportedBackCameraIDs())
                if let selectedLensID = settings.dualFrontLensID,
                   !discovered.lenses.contains(where: { $0.id == selectedLensID && !$0.isVirtualDevice }) {
                    settings.dualFrontLensID = nil
                }
                if settings.dualFrontLensID == nil { settings.dualFrontLensID = dualReport.frontCameraID }
                if let selectedLensID = settings.dualBackLensID,
                   !discovered.lenses.contains(where: { $0.id == selectedLensID && !$0.isVirtualDevice }) {
                    settings.dualBackLensID = nil
                }
                if settings.dualBackLensID == nil {
                    settings.dualBackLensID = dualReport.backCameraID
                }
                Self.saveSettings(settings)
                discovered.supportsDualCapture = dualReport.isSupported
                discovered.supportsCreator = dualReport.isSupported
                let availableMultiPhotoPlan = multiPhotoCaptureService.plan(for: multiPhotoRoles)
                discovered.supportsMultiPhoto = availableMultiPhotoPlan.kind != .unavailable
                multiPhotoPlan = availableMultiPhotoPlan
                multiPhotoPreviewPlan = multiPhotoCaptureService.previewPlan(for: multiPhotoRoles)
                refreshMultiPhotoSupportedResolutions()
                multiPhotoCalibrationProfile = multiPhotoCaptureService.compositionCalibrationProfile()
                if multiPhotoCalibrationProfile == nil {
                    CameraDiagnostics.shared.record("multi_photo_composition_calibration_unavailable")
                }
                capability = discovered
                if let initialMicrophonePreparation {
                    microphoneReadiness = await initialMicrophonePreparation.value
                }
                ensureDualAspectLensSelection(from: discovered)
                if requestedMultiPhoto {
                    guard discovered.supportsMultiPhoto else {
                        hasActiveCaptureSession = false
                        accessState = .unavailable
                        publishError(CaptureError.unsupported(
                            availableMultiPhotoPlan.reason
                                ?? "이 기기에서 후면 3개 카메라 촬영 조합을 구성할 수 없습니다."
                        ))
                        return
                    }
                    if usesDegradedMultiPhotoPreview {
                        guard let singleStartupPlan else {
                            throw CaptureSessionCoordinatorError.graphNotPrepared
                        }
                        try await finishStartup(graph: .single, plan: singleStartupPlan)
                        thermalWarningMessage = "Multi-photo capture is paused until your device cools down or memory becomes available. The preview will remain open."
                        CameraDiagnostics.shared.record("multi_photo_degraded_preview_started", fields: [
                            "resource_plan": resourceAllocationPlanReadbackValue,
                            "capture_enabled": "false"
                        ])
                        return
                    }
                    let plan = try await prepareCaptureGraph(
                        for: settings,
                        generation: generation
                    )
                    let service = multiPhotoCaptureService
                    let roles = multiPhotoRoles
                    let requestedDimensions = multiPhotoRequestedPhotoDimensions
                    let maximumPixelCount = multiPhotoMaximumPhotoPixelCount
                    await applyMultiPhotoResolutionOverrides()
                    let preparation = try await captureSessionCoordinator.start(
                        generation: plan.generation
                    ) { _ in
                        try await service.preparePreview(
                            roles: roles,
                            previewCyclingEnabled: true,
                            requestedPhotoDimensions: requestedDimensions,
                            maximumPhotoPixelCount: maximumPixelCount
                        )
                    }
                    multiPhotoPlan = preparation.capturePlan
                    multiPhotoPreviewPlan = preparation.previewPlan
                    multiPhotoPreviewGeneration &+= 1
                    try await finishStartup(graph: .multiPhoto, plan: plan)
                    CameraDiagnostics.shared.record("multi_photo_preview_started", fields: [
                        "plan": preparation.capturePlan.kind.rawValue,
                        "exact_simultaneous": String(preparation.capturePlan.isExactSimultaneous),
                        "exact_all_live": String(preparation.previewPlan.isExactAllLive),
                        "live_roles": preparation.previewPlan.liveRoles.map(\.rawValue).joined(separator: ","),
                        "cached_roles": preparation.previewPlan.cachedRoles.map(\.rawValue).joined(separator: ","),
                        "rotating_roles": preparation.previewPlan.rotatingRoles.map(\.rawValue).joined(separator: ","),
                        "pinned_roles": preparation.previewPlan.pinnedRoles.map(\.rawValue).joined(separator: ","),
                        "preview_policy": preparation.previewPlan.policy.rawValue
                    ])
                    return
                }
                if requestedIndependentDualAspect {
                    let report = await dualAspectLensService.supportReport(
                        verticalLensID: lensConfiguration.verticalLensID,
                        horizontalLensID: lensConfiguration.horizontalLensID,
                        sourcePolicy: lensConfiguration.sourcePolicy
                    )
                    dualAspectLensSupport = report
                    guard report.isSupported else {
                        hasActiveCaptureSession = false
                        accessState = .unavailable
                        publishError(CaptureError.unsupported(report.reason ?? "선택한 렌즈 조합을 사용할 수 없습니다."))
                        return
                    }
                    let plan = try await prepareCaptureGraph(
                        for: settings,
                        generation: generation
                    )
                    let service = dualAspectLensService
                    let previewConfiguration = dualAspectPreviewConfiguration
                    let rotationAngle = videoRotationAngle
                    let started = try await captureSessionCoordinator.start(
                        generation: plan.generation
                    ) { lease in
                        try await service.start(
                            verticalLensID: lensConfiguration.verticalLensID,
                            horizontalLensID: lensConfiguration.horizontalLensID,
                            verticalResolution: previewConfiguration.verticalResolution,
                            horizontalResolution: previewConfiguration.horizontalResolution,
                            verticalFrameRate: previewConfiguration.verticalFrameRate,
                            horizontalFrameRate: previewConfiguration.horizontalFrameRate,
                            verticalCropCenter: previewConfiguration.verticalCenter.point,
                            horizontalCropCenter: previewConfiguration.appliedHorizontalCenter.point,
                            rotationAngle: rotationAngle,
                            physicalOrientation: self.physicalDeviceOrientation,
                            sourcePolicy: previewConfiguration.lensConfiguration.sourcePolicy,
                            verticalMirror: previewConfiguration.verticalMirror,
                            horizontalMirror: previewConfiguration.horizontalMirror,
                            verticalOrientation: previewConfiguration.verticalOrientation,
                            horizontalOrientation: previewConfiguration.horizontalOrientation,
                            checkpoint: { try await lease.checkpoint() }
                        )
                    }
                    dualAspectLensSupport = started
                    try await finishStartup(graph: .dualAspect, plan: plan)
                    return
                }
                if requestedDualCapture {
                    guard dualReport.isSupported else {
                        var fallback = settings
                        fallback.mode = .video
                        fallback.position = .back
                        fallback.lensID = nil
                        let fallbackSettings = fallback
                        let plan = try await prepareCaptureGraph(
                            for: fallbackSettings,
                            generation: generation
                        )
                        let service = captureService
                        let fallbackCapability = try await captureSessionCoordinator.start(
                            generation: plan.generation
                        ) { lease in
                            try await service.start(
                                settings: fallbackSettings,
                                checkpoint: { try await lease.checkpoint() }
                            )
                        }
                        settings = fallback
                        Self.saveSettings(fallback)
                        capability = fallbackCapability.preservingCoordinatedModeSupport(from: capability)
                        publishError(CaptureError.unsupported(
                            dualReport.reason ?? "이 기기의 전·후면 카메라 조합은 MultiCam을 지원하지 않습니다."
                        ))
                        try await finishStartup(graph: .single, plan: plan)
                        return
                    }
                    let plan = try await prepareCaptureGraph(
                        for: settings,
                        generation: generation
                    )
                    let service = multiCamService
                    let configuration = dualVideoConfiguration(for: settings)
                    let frontDeviceID = settings.dualFrontLensID
                    let backDeviceID = settings.dualBackLensID
                    let stabilization = settings.multiCameraStabilizationPreference
                    recordCreatorAudioRoutePrepared(for: settings)
                    _ = try await captureSessionCoordinator.start(
                        generation: plan.generation
                    ) { lease in
                        try await service.start(
                            configuration: configuration,
                            frontDeviceID: frontDeviceID,
                            backDeviceID: backDeviceID,
                            stabilization: stabilization,
                            checkpoint: { try await lease.checkpoint() }
                        )
                    }
                    await reconcileDualVideoConfiguration()
                    try await multiCamService.configureHorizonLock(settings: settings)
                    capability.supportsAutoMacro = await multiCamService.supportsMacroControl()
                    dualPreviewGeneration += 1
                    try await finishStartup(graph: .multiCam, plan: plan)
                    return
                }
                let singleGraph: ActiveCaptureGraph = requestedMode == .dualAspect ? .dualAspect : .single
                guard let singleStartupPlan else {
                    throw CaptureSessionCoordinatorError.graphNotPrepared
                }
                try await finishStartup(graph: singleGraph, plan: singleStartupPlan)
                if !availableModes.contains(settings.mode) {
                    setMode(.photo)
                }
            } catch {
                if error is CancellationError, !Task.isCancelled,
                   isLifecycleActive, lifecycleGeneration == generation {
                    CameraDiagnostics.shared.record("camera_startup_cancelled_while_current", fields: [
                        "mode": settings.mode.rawValue,
                        "generation": String(generation)
                    ])
                }
                guard !Task.isCancelled, !(error is CancellationError),
                      isLifecycleActive, lifecycleGeneration == generation else { return }
                await recoverFromStartFailure(error, generation: generation)
            }
        }
    }

    private func discoverAuthorizedCapabilities() async throws -> CaptureCapability {
        switch await captureService.requestAuthorization() {
        case .authorized:
            return await captureService.discoverCapabilities()
        case .restricted:
            throw CaptureError.cameraRestricted
        case .denied:
            throw CaptureError.cameraDenied
        case .checking, .unavailable:
            throw CaptureError.cameraUnavailable
        }
    }

    private func finishStartup(
        graph: ActiveCaptureGraph,
        plan: CaptureGraphPlan
    ) async throws {
        guard let generation = Int(exactly: plan.generation.rawValue) else {
            throw CancellationError()
        }
        guard isLifecycleActive, lifecycleGeneration == generation, !Task.isCancelled else {
            throw CancellationError()
        }
        let ready: Bool
        switch graph {
        case .single:
            // ICDBG1001A: bind the current consumer before waiting. LUT loading
            // can change frame demand after the initial graph was configured.
            let framesRequired = singlePreviewFrameDeliveryRequired(for: settings)
            applyPreviewFrameDeliveryPolicy(for: settings)
            await captureService.setVideoFrameSink(
                framesRequired ? sensorDriver : nil,
                generation: plan.generation
            )
            try Task.checkCancellation()
            guard isLifecycleActive, lifecycleGeneration == generation else {
                throw CancellationError()
            }
            if framesRequired {
                prepareSensorBufferPool(
                    for: sensorDriver,
                    resolution: capability.activeVideoResolution ?? settings.videoResolution
                )
                ready = await waitForAdvancingFrames(from: [sensorDriver])
            } else {
                ready = previewSession.isRunning
            }
        case .multiCam:
            // A rebuilt graph clears pane overrides. Restore them before accepting
            // preview frames, using the same orientation contract as recording.
            await applyVideoRotation(
                for: cameraOrientationState,
                physicalOrientation: appliedPhysicalDeviceOrientation
            )
            try Task.checkCancellation()
            guard isLifecycleActive, lifecycleGeneration == generation else {
                throw CancellationError()
            }
            if multiCamPreviewFrameDeliveryRequired(for: settings) {
                prepareSensorBufferPool(for: dualFrontSensorDriver, resolution: settings.dualFrontVideoResolution)
                prepareSensorBufferPool(for: dualBackSensorDriver, resolution: settings.dualBackVideoResolution)
                ready = await waitForAdvancingFrames(from: [dualFrontSensorDriver, dualBackSensorDriver])
            } else {
                ready = dualPreviewSession.isRunning
            }
        case .dualAspect:
            let independentMacroSensors = Self.dualAspectReadinessUsesIndependentDrivers(
                configuration: dualAspectPreviewConfiguration.lensConfiguration,
                support: dualAspectLensSupport)
            if independentMacroSensors {
                capability.supportsAutoMacro = try await dualAspectLensService.configureAutomaticMacro()
            }
            let usesIndependentDrivers = Self.dualAspectReadinessUsesIndependentDrivers(
                configuration: dualAspectPreviewConfiguration.lensConfiguration,
                support: dualAspectLensSupport
            )
            let primaryDriver = usesIndependentDrivers
                ? dualAspectLensService.verticalSensorDriver
                : sensorDriver
            let secondaryDriver = usesIndependentDrivers
                ? dualAspectLensService.horizontalSensorDriver
                : nil
            let drivers = secondaryDriver.map { [primaryDriver, $0] } ?? [primaryDriver]
            prepareSensorBufferPool(
                for: primaryDriver,
                resolution: dualAspectPreviewConfiguration.verticalResolution
            )
            if let secondaryDriver {
                prepareSensorBufferPool(
                    for: secondaryDriver,
                    resolution: dualAspectPreviewConfiguration.horizontalResolution
                )
            }
            ready = await waitForAdvancingFrames(from: drivers)
        case .multiPhoto:
            capability.supportsAutoMacro = try await multiPhotoCaptureService.configureAutomaticMacro()
            if let role = multiPhotoPreviewPlan?.liveRoles.first {
                ready = (try? await multiPhotoCaptureService.waitForAdvancingPreviewFrame(
                    for: role,
                    timeout: .seconds(5)
                )) != nil
            } else {
                ready = false
            }
        case .none:
            ready = false
        }
        try Task.checkCancellation()
        guard ready else { throw CaptureError.cameraUnavailable }
        guard isLifecycleActive, lifecycleGeneration == generation, !Task.isCancelled else {
            throw CancellationError()
        }
        let stabilizationStates = graph == .multiCam
            ? await multiCamService.stabilizationReadback() : [:]
        try Task.checkCancellation()
        guard isLifecycleActive, lifecycleGeneration == generation else { throw CancellationError() }
        capability.multiCameraStabilization = stabilizationStates
        let captureGeneration = plan.generation
        let expectedMode = plan.settings.mode
        if settings.mode != expectedMode {
            CameraDiagnostics.shared.record("camera_startup_plan_settings_mismatch", fields: [
                "generation": String(captureGeneration.rawValue),
                "plan_mode": expectedMode.rawValue,
                "current_mode": settings.mode.rawValue,
                "graph": graph.rawValue
            ])
        }
        let readiness = CaptureReadiness(
            generation: captureGeneration,
            mode: expectedMode,
            camera: .ready,
            preview: .ready,
            microphone: microphoneCaptureReadiness(for: settings)
        )
        let prePublicationSnapshot = await captureSessionCoordinator.snapshot()
        CameraDiagnostics.shared.record("camera_readiness_publication_attempt", fields: [
            "graph": graph.rawValue,
            "plan_generation": String(captureGeneration.rawValue),
            "plan_mode": expectedMode.rawValue,
            "readiness_generation": String(readiness.generation.rawValue),
            "readiness_mode": readiness.mode.rawValue,
            "current_mode": settings.mode.rawValue,
            "coordinator_phase": prePublicationSnapshot.phase.rawValue,
            "coordinator_generation": prePublicationSnapshot.plan.map {
                String($0.generation.rawValue)
            } ?? "none",
            "coordinator_mode": prePublicationSnapshot.plan?.settings.mode.rawValue ?? "none",
            "coordinator_family": prePublicationSnapshot.plan?.signature.family.rawValue ?? "none",
            "coordinator_request_id": String(prePublicationSnapshot.latestRequestID)
        ])
        let publishedSnapshot: CaptureSessionSnapshot
        do {
            publishedSnapshot = try await captureSessionCoordinator.publish(readiness)
        } catch {
            let failedSnapshot = await captureSessionCoordinator.snapshot()
            let trace = await captureSessionCoordinator.traceEvents().last
            CameraDiagnostics.shared.record(
                error: error,
                event: "camera_readiness_publication_failed",
                fields: [
                    "graph": graph.rawValue,
                    "plan_generation": String(captureGeneration.rawValue),
                    "plan_mode": expectedMode.rawValue,
                    "readiness_generation": String(readiness.generation.rawValue),
                    "readiness_mode": readiness.mode.rawValue,
                    "current_mode": settings.mode.rawValue,
                    "coordinator_phase": failedSnapshot.phase.rawValue,
                    "coordinator_generation": failedSnapshot.plan.map {
                        String($0.generation.rawValue)
                    } ?? "none",
                    "coordinator_mode": failedSnapshot.plan?.settings.mode.rawValue ?? "none",
                    "coordinator_family": failedSnapshot.plan?.signature.family.rawValue ?? "none",
                    "coordinator_request_id": String(failedSnapshot.latestRequestID),
                    "trace_command": trace?.command.rawValue ?? "none",
                    "trace_generation": trace?.generation.map {
                        String($0.rawValue)
                    } ?? "none",
                    "trace_family": trace?.family?.rawValue ?? "none",
                    "trace_detail": trace?.detail ?? "none"
                ]
            )
            throw error
        }
        let sessionSnapshot = await captureSessionCoordinator.snapshot()
        guard isLifecycleActive,
              lifecycleGeneration == generation,
              !Task.isCancelled,
              let publishedPlan = publishedSnapshot.plan,
              publishedPlan == plan,
              signature(publishedPlan.signature, backs: graph),
              sessionSnapshot.confirmsCurrentReadyPublication(
                publishedSnapshot,
                generation: captureGeneration,
                mode: expectedMode
              ) else {
            throw CancellationError()
        }
        if graph == .single || graph == .dualAspect {
            let previewFramesRequired = singlePreviewFrameDeliveryRequired(for: settings)
            applyPreviewFrameDeliveryPolicy(for: settings)
            await captureService.setVideoFrameSink(
                previewFramesRequired ? sensorDriver : nil,
                generation: captureGeneration
            )
        }
        let committedSnapshot = await captureSessionCoordinator.snapshot()
        guard isLifecycleActive,
              lifecycleGeneration == generation,
              !Task.isCancelled,
              let committedPlan = committedSnapshot.plan,
              committedPlan == plan,
              signature(committedPlan.signature, backs: graph),
              committedSnapshot.confirmsCurrentReadyPublication(
                publishedSnapshot,
                generation: captureGeneration,
                mode: expectedMode
              ) else {
            throw CancellationError()
        }
        if graph == .single {
            // Rebind the preview only after AVCaptureSession configuration has committed.
            singlePreviewGeneration &+= 1
        }
        dualPreviewCaptureGeneration = graph == .multiCam ? captureGeneration : nil
        if graph == .multiCam, !multiCamPreviewAttachAllowed { multiCamPreviewAttachAllowed = true }
        activeCaptureGraph = graph
        hasActiveCaptureSession = true
        pendingMultiCameraRestore = nil
        activeCaptureSignature = committedPlan.signature
        preparingCaptureGraph = nil
        hasCompletedInitialCameraCheck = true
        runtimeRecoveryAttempts = 0
        hasAttemptedSafeModeFallback = false
        let completedGraphRecovery = isGraphRecoveryInProgress
        isGraphRecoveryInProgress = false
        isModeTransitioning = false
        if completedGraphRecovery { isBusy = false }
        accessState = .ready
        CameraLaunchJournal.markClean()
        lastError = nil
        levelMonitor.start()
        updateVideoRotation()
        CameraDiagnostics.shared.record("camera_start_ready", fields: [
            "graph": graph.rawValue,
            "generation": String(generation),
            "mode": expectedMode.rawValue,
            "current_mode": settings.mode.rawValue,
            "busy": String(isBusy),
            "selected_lut": selectedLUTIdentifier,
            "single_preview_frames": String(singlePreviewFrameDeliveryRequired(for: settings)),
            "microphone_readiness": microphoneReadiness.readbackValue
        ])
        // BOOTSPD001: publish camera readiness before Photos/thumbnail work.
        photoLibrarySync.start()
        Task(priority: .utility) { [captureService] in
            await captureService.resumeAuthorizedPhotoLibraryRecovery()
        }
    }

    private func waitForAdvancingFrames(
        from drivers: [CameraSensorDriver],
        timeout: Duration = .seconds(5)
    ) async -> Bool {
        guard !drivers.isEmpty else { return false }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        let initialProgress = drivers.map { $0.frameProgress() }
        var advancingCounts = Array(repeating: 0, count: drivers.count)
        var lastSequences = initialProgress.map(\.sequence)
        while clock.now < deadline, !Task.isCancelled {
            for index in drivers.indices {
                let progress = drivers[index].frameProgress()
                if progress.sequence < lastSequences[index] {
                    lastSequences[index] = progress.sequence
                    advancingCounts[index] = 0
                    continue
                }
                if progress.sequence > lastSequences[index] {
                    advancingCounts[index] += Int(progress.sequence - lastSequences[index])
                    lastSequences[index] = progress.sequence
                }
            }
            if advancingCounts.allSatisfy({ $0 >= 2 }) { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        if Task.isCancelled { return false }
        CameraDiagnostics.shared.record("camera_first_frame_timeout", fields: [
            "drivers": String(drivers.count),
            "advancing_counts": advancingCounts.map(String.init).joined(separator: ","),
            "initial_sequences": initialProgress.map { String($0.sequence) }.joined(separator: ","),
            "final_sequences": lastSequences.map(String.init).joined(separator: ",")
        ])
        return false
    }

    private func prepareSensorBufferPool(
        for driver: CameraSensorDriver,
        resolution: CaptureVideoResolution
    ) {
        let preferredBuffers = CameraDiagnostics.shared.resourceAllocationPlan?.preferredBufferedFrames ?? 2
        let maximumBuffers = min(8, max(4, preferredBuffers))
        driver.prepareBufferPool(
            width: resolution.width,
            height: resolution.height,
            pixelFormatType: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            minimumBufferCount: 1,
            maximumBufferCount: maximumBuffers
        )
        sensorBufferPoolReadbackValue = driver.bufferPoolReadbackValue
        CameraDiagnostics.shared.record("sensor_buffer_pool_prepared", fields: [
            "width": String(resolution.width),
            "height": String(resolution.height),
            "minimum_buffers": "1",
            "requested_maximum_buffers": String(maximumBuffers),
            "pool_readback": driver.bufferPoolReadbackValue,
            "driver": driver === sensorDriver ? "single" : "multi_or_dual_aspect"
        ])
    }

    private func resetAllCaptureResources(
        reason: String,
        preservePresentationGraph: Bool = false
    ) async {
        await resetCaptureResources(
            graphs: [.single, .multiCam, .dualAspect, .multiPhoto],
            reason: reason,
            preservePresentationGraph: preservePresentationGraph
        )
    }

    private func resetCaptureResources(
        graphs: Set<ActiveCaptureGraph>,
        reason: String,
        preservePresentationGraph: Bool
    ) async {
        previewFrameDeliveryControlRevision &+= 1
        appliedPreviewFrameDeliveryPolicy = nil
        if !preservePresentationGraph { activeCaptureGraph = .none }
        hasActiveCaptureSession = false
        sensorDriver.setFrameDeliveryEnabled(false)
        dualFrontSensorDriver.setFrameDeliveryEnabled(false)
        dualBackSensorDriver.setFrameDeliveryEnabled(false)
        levelMonitor.stop()
        // MODSW1015A: the forced coordinator stop below resets the single graph, so
        // detaching its video-data/depth outputs first only adds session commits
        // (≈2.5 s when leaving Portrait). Graphs that survive keep the old detach.
        await captureService.advanceVideoFrameSinkGeneration(
            to: CaptureGeneration(rawValue: UInt64(max(0, lifecycleGeneration))),
            detachesOutputs: !graphs.contains(.single)
        )
        try? await captureSessionCoordinator.stop(force: true)
        sensorDriver.discardBufferedFrames()
        dualFrontSensorDriver.discardBufferedFrames()
        dualBackSensorDriver.discardBufferedFrames()
        multiPhotoThumbnails.removeAll(keepingCapacity: false)
        multiPhotoFocusStates.removeAll(keepingCapacity: false)
        resetMultiPhotoCompositionPreview(
            state: settings.mode == .multiPhoto
                && settings.multiCamProcessingMode == .softwareAndHardware
                ? "waiting_for_three_live_frames"
                : "disabled",
            reason: "capture_resources_reset"
        )
        multiPhotoPreviewPlan = nil
        multiPhotoAppliedResolutions = [:]
        multiPhotoTransitionReadbackValue = "state=idle"
        cinematicSubjectStore.subjects = []
        audioWaveformMeter.reset()
        activeCaptureSignature = nil
        preparingCaptureGraph = nil
        let allGraphs: Set<ActiveCaptureGraph> = [.single, .multiCam, .dualAspect, .multiPhoto]
        let resetEvent = graphs == allGraphs
            ? "camera_all_capture_resources_reset"
            : "camera_capture_resources_reset"
        CameraDiagnostics.shared.record(resetEvent, fields: [
            "reason": reason,
            "generation": String(lifecycleGeneration),
            "graphs": graphs.map(\.rawValue).sorted().joined(separator: ",")
        ])
    }

    /// A mode/format failure must not turn a usable camera into an access
    /// error. Keep the camera surface alive in Photo mode and let the caller
    /// explicitly retry the originally selected mode after a transient device
    /// or interruption change.
    private func recoverFromStartFailure(_ error: Error, generation: Int) async {
        switch error {
        case CaptureError.cameraRestricted, CaptureError.cameraDenied:
            isGraphRecoveryInProgress = false
            isModeTransitioning = false
            updateAccessState(from: error)
            return
        default:
            break
        }

        if let previous = pendingMultiCameraRestore {
            pendingMultiCameraRestore = nil
            await resetAllCaptureResources(reason: "restore_previous_sensor_configuration")
            guard isLifecycleActive, lifecycleGeneration == generation else { return }
            settings = previous.settings
            dualAspectPreviewConfiguration = previous.aspect
            Self.saveSettings(settings)
            multiCameraConfigurationNotice = "Keeping the previous camera setup. " + error.localizedDescription
            startupTask = nil
            isBusy = false
            isModeTransitioning = false
            startCapture(resourcesAlreadyReset: true)
            return
        }
        if (settings.mode == .video || settings.mode == .cinematic), settings.horizonLockMode.isEnabled {
            invalidateHorizonLockPreflight()
            await resetAllCaptureResources(reason: "horizon_lock_start_failed")
            guard isLifecycleActive, lifecycleGeneration == generation else { return }
            let storedRate = UserDefaults.standard.object(
                forKey: "camera.video.horizonUnlockedFrameRate"
            ) as? Double
            var recovered = Self.settingsAfterHorizonLockFailure(
                settings,
                unlockedFrameRate: storedRate
            )
            if settings.mode == .video, let unlocked = horizonUnlockedVideoFormat {
                recovered.videoResolution = unlocked.resolution
                recovered.frameRate = unlocked.frameRate
                horizonUnlockedVideoFormat = nil
            }
            settings = recovered
            Self.saveSettings(settings)
            publishDiagnosticsStatus(
                "Horizon Lock was disabled: " + error.localizedDescription + " Video is ready."
            )
            CameraDiagnostics.shared.record(error: error, event: "horizon_lock_start_failed_video_preserved")
            startupTask = nil
            isBusy = false
            isModeTransitioning = false
            isGraphRecoveryInProgress = false
            startCapture(resourcesAlreadyReset: true)
            return
        }
        CameraDiagnostics.shared.record(error: error, event: "camera_start_fallback_to_photo")
        let requestedSettings = settings
        var fallback = settings
        fallback.mode = .photo
        fallback.lensID = nil
        fallback.livePhotoEnabled = false
        do {
            await resetAllCaptureResources(reason: "startup_fallback")
            applyPreviewFrameDeliveryPolicy(for: fallback)
            let singlePreviewFramesRequired = singlePreviewFrameDeliveryRequired(for: fallback)
            await captureService.setVideoFrameSink(
                singlePreviewFramesRequired ? sensorDriver : nil,
                generation: CaptureGeneration(rawValue: UInt64(max(0, generation)))
            )
            let fallbackSettings = fallback
            let plan = try await prepareCaptureGraph(
                for: fallbackSettings,
                generation: generation
            )
            let service = captureService
            let discovered = try await captureSessionCoordinator.start(
                generation: plan.generation
            ) { lease in
                try await service.start(
                    settings: fallbackSettings,
                    checkpoint: { try await lease.checkpoint() }
                )
            }
            guard isLifecycleActive, lifecycleGeneration == generation else {
                try? await captureSessionCoordinator.stop(force: true)
                return
            }
            settings = fallback
            Self.saveSettings(fallback)
            capability = discovered.preservingCoordinatedModeSupport(from: capability)
            try await finishStartup(graph: .single, plan: plan)
            lastError = nil
            if requestedSettings.mode != .photo {
                pendingRecoverySettings = requestedSettings
                recoveryModeAvailable = requestedSettings.mode
                publishDiagnosticsStatus(
                    "\(requestedSettings.mode.title)을 시작하지 못해 사진 모드로 복구했습니다. 다시 시도할 수 있습니다."
                )
            }
            CameraDiagnostics.shared.record("camera_start_fallback_to_photo_succeeded", fields: [
                "requested_mode": requestedSettings.mode.rawValue,
                "fallback_mode": fallback.mode.rawValue
            ])
        } catch {
            guard isLifecycleActive, lifecycleGeneration == generation else { return }
            isGraphRecoveryInProgress = false
            isModeTransitioning = false
            switch error {
            case CaptureError.cameraRestricted, CaptureError.cameraDenied, CaptureError.cameraUnavailable:
                updateAccessState(from: error)
            default:
                accessState = .unavailable
            }
            publishError(error)
            CameraDiagnostics.shared.record(error: error, event: "camera_start_fallback_to_photo_failed")
        }
    }

    func retryCameraStart() {
        runtimeRecoveryAttempts = 0
        hasAttemptedSafeModeFallback = false
        // MDMUIX1001: return to stored physical settings before retrying authorization.
        if isCameraUIOnly {
            settings = Self.loadSettings()
            capability = .unavailable
        }
        stop()
        accessState = .checking
        hasCompletedInitialCameraCheck = false
        isLifecycleActive = true
        startCapture()
    }

    func retryRecoveredMode() {
        guard let recovered = pendingRecoverySettings else { return }
        pendingRecoverySettings = nil
        recoveryModeAvailable = nil
        CameraLaunchJournal.clearRecovery()
        settings = recovered.enforcingAudioPolicy()
        Self.saveSettings(settings)
        retryCameraStart()
    }

    func returnToPhotoMode() {
        clearPendingLaunchRecovery()
        var fallback = settings
        fallback.mode = .photo
        fallback.position = .back
        fallback.lensID = nil
        fallback.frameRate = 30
        fallback.livePhotoEnabled = false
        settings = fallback
        Self.saveSettings(fallback)
        retryCameraStart()
    }

    private func clearPendingLaunchRecovery() {
        guard pendingRecoverySettings != nil else { return }
        pendingRecoverySettings = nil
        recoveryModeAvailable = nil
        CameraLaunchJournal.clearRecovery()
    }

    private func presentMicrophoneFormatConflictIfNeeded(_ candidate: ShotGuideCaptureSettings) -> Bool {
        guard candidate.mode == .video, candidate.enhancedMicrophoneEnabled,
              !candidate.videoResolution.isAutomatic, !capability.formats.isEmpty else { return false }
        let lens = candidate.lensID ?? settings.lensID
        let formats = capability.formats.filter {
            (lens == nil ? $0.position == candidate.position : $0.deviceID == lens)
                && $0.supportsMultiCam && $0.supportsStandardVideoColor(hdrEnabled: candidate.hdrEnabled)
        }
        guard !formats.contains(where: {
            $0.width == candidate.videoResolution.width && $0.height == candidate.videoResolution.height
                && (candidate.frameRate <= 0 || (candidate.frameRate >= $0.minimumFrameRate - 0.01
                    && candidate.frameRate <= $0.maximumFrameRate + 0.01))
        }) else { return false }
        pendingMicrophoneSettings = candidate
        let best = formats.sorted {
            let left = Int64($0.width) * Int64($0.height)
            let right = Int64($1.width) * Int64($1.height)
            return left == right ? $0.maximumFrameRate > $1.maximumFrameRate : left > right
        }.first
        pendingMicrophoneSupportedSettings = best.map { format in
            var supported = candidate
            supported.videoResolution = CaptureVideoResolution(width: format.width, height: format.height)
            supported.frameRate = min(max(candidate.frameRate > 0 ? candidate.frameRate : 30,
                                          format.minimumFrameRate), format.maximumFrameRate)
            return supported
        }
        let alternative = pendingMicrophoneSupportedSettings.map {
            "Enhanced Microphone supports \($0.videoResolution.rawValue) at \(Int($0.frameRate)) fps."
        } ?? "Enhanced Microphone is unavailable for this lens."
        microphoneFormatConflict = "The selected resolution / FPS cannot be used with Enhanced Microphone. " + alternative
        CameraDiagnostics.shared.record("enhanced_microphone_format_conflict", fields: [
            "requested_resolution": candidate.videoResolution.rawValue,
            "requested_fps": String(candidate.frameRate),
            "lens": lens ?? "automatic",
            "supported_resolution": pendingMicrophoneSupportedSettings?.videoResolution.rawValue ?? "unavailable",
            "supported_fps": pendingMicrophoneSupportedSettings.map { String($0.frameRate) } ?? "unavailable",
            "active_session": String(hasActiveCaptureSession)
        ])
        return true
    }

    func resolveMicrophoneFormatConflict(useEnhanced: Bool?) {
        let candidate = useEnhanced == true ? pendingMicrophoneSupportedSettings : pendingMicrophoneSettings
        microphoneFormatConflict = nil
        pendingMicrophoneSettings = nil
        pendingMicrophoneSupportedSettings = nil
        guard let useEnhanced, var candidate else { return }
        candidate.enhancedMicrophoneEnabled = useEnhanced
        let needsRestart = !hasActiveCaptureSession && accessState != .ready
        applySettings(candidate, requiresReconfiguration: true)
        if needsRestart { retryCameraStart() }
    }

    private func applySettings(_ updated: ShotGuideCaptureSettings, requiresReconfiguration: Bool) {
        guard Self.isEnabledProductMode(updated.mode) else { return }
        if requiresReconfiguration, startupTask != nil, accessState != .ready {
            deferCameraControl(.settings(updated))
            return
        }
        invalidateHorizonLockPreflight()
        var updated = updated.enforcingAudioPolicy()
        guard !(isBusy && requiresReconfiguration) else { return }
        if presentMicrophoneFormatConflictIfNeeded(updated) { return }
        if let profile = pendingModeProfile, profile.settings.mode == updated.mode {
            pendingModeProfile = nil
            restoreModeProfileExtras(profile)
        }
        // MDMUIX1001: store UI selections without preflighting or touching hardware.
        if isCameraUIOnly {
            settings = updated
            // UI fixture lens/format choices must not replace real capture defaults.
            isBusy = false
            isModeTransitioning = false
            CameraDiagnostics.shared.record("camera_ui_only_settings_changed", fields: [
                "mode": updated.mode.rawValue,
                "access_state": String(describing: accessState),
                "hardware_applied": "false"
            ])
            return
        }
        if requiresReconfiguration { clearLUTPreviewFailure() }
        let previousSettings = settings
        let modeFormatChanged = previousSettings.mode != updated.mode
            || previousSettings.videoResolution != updated.videoResolution
            || previousSettings.frameRate != updated.frameRate
            || previousSettings.dualFrontVideoResolution != updated.dualFrontVideoResolution
            || previousSettings.dualFrontFrameRate != updated.dualFrontFrameRate
            || previousSettings.dualBackVideoResolution != updated.dualBackVideoResolution
            || previousSettings.dualBackFrameRate != updated.dualBackFrameRate
            || previousSettings.photoResolution != updated.photoResolution
            || previousSettings.photoCodec != updated.photoCodec
            || previousSettings.videoCodec != updated.videoCodec
            || previousSettings.whiteBalanceControlMode != updated.whiteBalanceControlMode
            || previousSettings.whiteBalanceTemperature != updated.whiteBalanceTemperature
            || previousSettings.whiteBalanceTint != updated.whiteBalanceTint
            || previousSettings.focusControlMode != updated.focusControlMode
            || previousSettings.manualFocusPosition != updated.manualFocusPosition
        if modeFormatChanged {
            // Persist per-(mode,camera) for every mode — photo modes save their
            // photo resolution / codec / WB / focus too.
            modeVideoFormatMemory[Self.modeCameraMemoryKey(for: previousSettings)] = CameraModeVideoFormatMemory(
                settings: previousSettings
            )
            modeVideoFormatMemory[Self.modeCameraMemoryKey(for: updated)] = CameraModeVideoFormatMemory(
                settings: updated
            )
            Self.saveModeVideoFormatMemory(modeVideoFormatMemory)
        }
        let sourceSignature = activeCaptureSignature ?? captureGraphSignature(for: previousSettings)
        let targetSignature = captureGraphSignature(for: updated)
        let operation = requiresReconfiguration
            ? transitionCoordinator.begin(
                source: sourceSignature,
                target: targetSignature,
                currentLifecycleGeneration: lifecycleGeneration
            )
            : nil
        let interruptedStartup = requiresReconfiguration ? startupTask : nil
        if let interruptedStartup {
            interruptedStartup.cancel()
            startupTask = nil
            isBusy = false
        }
        if requiresReconfiguration {
            appliedDualVideoConfiguration = nil
            simulatedApertureUpdateGeneration &+= 1
            simulatedApertureTask?.cancel()
            simulatedApertureTask = nil
        }
        if (updated.singleCameraMode == .video || updated.mode == .cinematic || updated.usesMultiCamSession), updated.horizonLockMode.isEnabled {
            if !previousSettings.horizonLockMode.isEnabled || previousSettings.mode != updated.mode
                || previousSettings.videoCaptureFraming != updated.videoCaptureFraming {
                horizonLockActivationOrientation = requestedHorizonActivationOrientation
                    ?? Self.cameraInterfaceOrientation(from: physicalDeviceOrientation)
            }
        } else {
            horizonLockActivationOrientation = nil
        }
        updated.horizonLockCaptureOrientation = horizonLockActivationOrientation
        requestedHorizonActivationOrientation = nil
        settings = updated
        if previousSettings.horizonLockMode != updated.horizonLockMode
            || previousSettings.videoCaptureFraming != updated.videoCaptureFraming {
            updateVideoRotation()
        }
        if previousSettings.enhancedMicrophoneEnabled != updated.enhancedMicrophoneEnabled {
            enhancedMicrophoneStatus = updated.enhancedMicrophoneEnabled ? "Preparing microphone inputs" : "Off"
            audioWaveforms = []
        }
        Self.saveSettings(updated)
        if previousSettings.mode != updated.mode { persistModeProfile() }
        refreshPreviewFrameDeliveryAfterControlChange()
        if previousSettings.mode != updated.mode
            || previousSettings.locationTaggingEnabled != updated.locationTaggingEnabled
            || previousSettings.rideHUDEnabled != updated.rideHUDEnabled
            || previousSettings.rideHUDStyle != updated.rideHUDStyle {
            updateLocationService(active: isLifecycleActive)
        }
        updateSystemCameraContext()
        guard requiresReconfiguration, accessState == .ready, !isRecording else { return }
        guard let operation else { return }
        let targetsMultiCamPreview = targetSignature.family == .multiCam
        if multiCamPreviewAttachAllowed != targetsMultiCamPreview {
            multiCamPreviewAttachAllowed = targetsMultiCamPreview
        }

        if canWarmReconfigureCapture(from: sourceSignature, to: targetSignature) {
            switch targetSignature.family {
            case .single:
                warmReconfigureSingleCapture(updated, operation: operation)
            case .multiCam:
                warmReconfigureMultiCamCapture(updated, operation: operation)
            case .dualAspect, .multiPhoto:
                break
            }
            return
        }

        isModeTransitioning = true
        isBusy = true
        hasActiveCaptureSession = false
        let graphsToReset = Set(
            [activeCaptureGraph, preparingCaptureGraph]
                .compactMap { $0 }
                .filter { $0 != .none }
        )
        let previousShutdown = shutdownTask
        shutdownTask = Task { [self] in
            await previousShutdown?.value
            await interruptedStartup?.value
            guard lifecycleGeneration == operation.expectedStartupGeneration,
                  transitionCoordinator.isCurrent(operation) else { return }
            if !graphsToReset.isEmpty {
                await resetCaptureResources(
                    graphs: graphsToReset,
                    reason: "settings_reconfiguration",
                    preservePresentationGraph: true
                )
            }
        }
        CameraDiagnostics.shared.record("camera_transition_cold_started", fields: [
            "operation_id": String(operation.id),
            "source_family": operation.source?.family.rawValue ?? "none",
            "target_family": operation.target.family.rawValue,
            "interrupted_startup": String(interruptedStartup != nil),
            "reset_graphs": graphsToReset.map(\.rawValue).sorted().joined(separator: ",")
        ])
        startCapture(resourcesAlreadyReset: true, transitionOperation: operation)
    }

    private func canWarmReconfigureCapture(
        from source: CaptureGraphSignature,
        to target: CaptureGraphSignature
    ) -> Bool {
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-ShotGuideCameraDemo") {
            return false
        }
#endif
        return CaptureReconfigurationPolicy.canReconfigure(
            from: source, to: target,
            activePresentation: CaptureGraphFamily(rawValue: activeCaptureGraph.rawValue),
            isLifecycleActive: isLifecycleActive,
            hasActiveSession: hasActiveCaptureSession,
            isStarting: startupTask != nil
        )
    }

    private func warmReconfigureSingleCapture(
        _ updated: ShotGuideCaptureSettings,
        operation: CaptureTransitionOperation
    ) {
        lifecycleGeneration = operation.expectedStartupGeneration
        let generation = lifecycleGeneration
        let captureGeneration = CaptureGeneration(rawValue: UInt64(max(0, generation)))
        isModeTransitioning = true
        isBusy = true
        let applied = singleCaptureSettings(for: updated)
        let presentation: ActiveCaptureGraph = updated.mode == .dualAspect ? .dualAspect : .single
        preparingCaptureGraph = presentation
        let phaseClock = ModeSwitchPhaseClock()
        CameraDiagnostics.shared.record("camera_warm_reconfiguration_started", fields: [
            "mode": updated.mode.rawValue,
            "lens": applied.lensID ?? "automatic",
            "generation": String(generation),
            "operation_id": String(operation.id)
        ])
        startupTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if lifecycleGeneration == generation {
                    startupTask = nil
                    preparingCaptureGraph = nil
                    isModeTransitioning = false
                    isBusy = false
                }
            }
            phaseClock.mark("task_begin")
            let previewFramesRequired = singlePreviewFrameDeliveryRequired(for: updated)
            applyPreviewFrameDeliveryPolicy(for: updated)
            phaseClock.mark("frame_policy")
            do {
                if updated.mode.requiresVideoRecording,
                   updated.mode != .timeLapse,
                   microphoneReadiness.overallReadiness != .ready {
                    microphoneReadiness = await captureService.prepareMicrophoneRoutes()
                }
                phaseClock.mark("microphone")
                let plan = captureGraphPlan(for: applied, generation: generation)
                let service = captureService
                let nextSink = previewFramesRequired ? sensorDriver : nil
                phaseClock.mark("plan")
                var discovered = try await captureSessionCoordinator.reconfigure(plan) { lease in
                    phaseClock.mark("coordinator_acquire")
                    defer { phaseClock.mark("service_reconfigure") }
                    return try await service.reconfigure(
                        settings: applied,
                        videoFrameSink: nextSink,
                        generation: captureGeneration,
                        checkpoint: { try await lease.checkpoint() }
                    )
                }
                phaseClock.mark("coordinator_return")
                try Task.checkCancellation()
                guard isLifecycleActive,
                      lifecycleGeneration == generation,
                      transitionCoordinator.isCurrent(operation) else { return }
                discovered = discovered.preservingCoordinatedModeSupport(from: capability)
                capability = discovered
                if updated.mode == .dualAspect {
                    dualAspectLensSupport = Self.dualAspectSharedLensSupportReport(
                        configuration: dualAspectPreviewConfiguration,
                        capability: discovered,
                        commonEpoch: cameraOrientationState.epoch,
                        physicalOrientation: physicalDeviceOrientation
                    )
                } else {
                    await reconcileSettingsWithAppliedCapture()
                }
                phaseClock.mark("reconcile")
                try await finishStartup(graph: presentation, plan: plan)
                phaseClock.mark("finish_startup")
                CameraDiagnostics.shared.record("single_warm_phase_timing", fields: phaseClock.fields(mode: updated.mode.rawValue))
                CameraDiagnostics.shared.record("camera_warm_reconfiguration_ready", fields: [
                    "mode": updated.mode.rawValue,
                    "generation": String(generation),
                    "operation_id": String(operation.id)
                ])
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled,
                      isLifecycleActive,
                      lifecycleGeneration == generation else { return }
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "camera_warm_reconfiguration_failed"
                )
                guard !Task.isCancelled,
                      isLifecycleActive,
                      lifecycleGeneration == generation else { return }
                await captureService.advanceVideoFrameSinkGeneration(to: captureGeneration)
                applyPreviewFrameDeliveryPolicy(for: updated)
                await captureService.setVideoFrameSink(
                    previewFramesRequired ? sensorDriver : nil,
                    generation: captureGeneration
                )
                do {
                    let plan = try await prepareCaptureGraph(
                        for: applied,
                        generation: generation
                    )
                    let service = captureService
                    var discovered = try await captureSessionCoordinator.start(
                        generation: plan.generation
                    ) { lease in
                        try await service.start(
                            settings: applied,
                            checkpoint: { try await lease.checkpoint() }
                        )
                    }
                    guard isLifecycleActive, lifecycleGeneration == generation else { return }
                    discovered = discovered.preservingCoordinatedModeSupport(from: capability)
                    capability = discovered
                    if updated.mode == .dualAspect {
                        dualAspectLensSupport = Self.dualAspectSharedLensSupportReport(
                            configuration: dualAspectPreviewConfiguration,
                            capability: discovered,
                            commonEpoch: cameraOrientationState.epoch,
                            physicalOrientation: physicalDeviceOrientation
                        )
                    } else {
                        await reconcileSettingsWithAppliedCapture()
                    }
                    try await finishStartup(graph: presentation, plan: plan)
                    CameraDiagnostics.shared.record("camera_warm_reconfiguration_cold_fallback_ready", fields: [
                        "mode": updated.mode.rawValue,
                        "generation": String(generation),
                        "operation_id": String(operation.id)
                    ])
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled,
                          isLifecycleActive,
                          lifecycleGeneration == generation else { return }
                    isModeTransitioning = false
                    hasActiveCaptureSession = false
                    activeCaptureGraph = .none
                    activeCaptureSignature = nil
                    preparingCaptureGraph = nil
                    await recoverFromStartFailure(error, generation: generation)
                }
            }
        }
    }

    private func warmReconfigureMultiCamCapture(
        _ updated: ShotGuideCaptureSettings,
        operation: CaptureTransitionOperation
    ) {
        lifecycleGeneration = operation.expectedStartupGeneration
        let generation = lifecycleGeneration
        let captureGeneration = CaptureGeneration(rawValue: UInt64(max(0, generation)))
        isModeTransitioning = true
        isBusy = true
        preparingCaptureGraph = .multiCam
        CameraDiagnostics.shared.record("multicam_warm_reconfiguration_started", fields: [
            "mode": updated.mode.rawValue,
            "generation": String(generation),
            "operation_id": String(operation.id)
        ])
        startupTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if lifecycleGeneration == generation {
                    startupTask = nil
                    preparingCaptureGraph = nil
                    isModeTransitioning = false
                    isBusy = false
                }
            }
            await captureService.advanceVideoFrameSinkGeneration(to: captureGeneration)
            do {
                if microphoneReadiness.overallReadiness != .ready {
                    microphoneReadiness = await captureService.prepareMicrophoneRoutes()
                }
                let plan = captureGraphPlan(for: updated, generation: generation)
                let service = multiCamService
                let configuration = dualVideoConfiguration(for: updated)
                let frontDeviceID = updated.dualFrontLensID
                let backDeviceID = updated.dualBackLensID
                let stabilization = updated.multiCameraStabilizationPreference
                recordCreatorAudioRoutePrepared(for: updated)
                let report = try await captureSessionCoordinator.reconfigure(plan) { lease in
                    try await service.start(
                        configuration: configuration,
                        frontDeviceID: frontDeviceID,
                        backDeviceID: backDeviceID,
                        stabilization: stabilization,
                        checkpoint: { try await lease.checkpoint() }
                    )
                }
                try Task.checkCancellation()
                guard isLifecycleActive,
                      lifecycleGeneration == generation,
                      transitionCoordinator.isCurrent(operation) else { return }
                capability.supportsDualCapture = report.isSupported
                capability.supportsCreator = report.isSupported
                CameraDiagnostics.shared.recordRuntimeCaptureMetrics(
                    hardwareCost: report.hardwareCost,
                    systemPressureCost: report.systemPressureCost
                )
                await reconcileDualVideoConfiguration()
                try await multiCamService.configureHorizonLock(settings: settings)
                capability.supportsAutoMacro = await multiCamService.supportsMacroControl()
                dualPreviewGeneration &+= 1
                try await finishStartup(graph: .multiCam, plan: plan)
                CameraDiagnostics.shared.record("multicam_warm_reconfiguration_ready", fields: [
                    "mode": updated.mode.rawValue,
                    "generation": String(generation),
                    "operation_id": String(operation.id)
                ])
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled,
                      isLifecycleActive,
                      lifecycleGeneration == generation,
                      transitionCoordinator.isCurrent(operation) else { return }
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "multicam_warm_reconfiguration_failed",
                    fields: ["operation_id": String(operation.id)]
                )
                guard !Task.isCancelled,
                      isLifecycleActive,
                      lifecycleGeneration == generation else { return }
                do {
                    let plan = try await prepareCaptureGraph(
                        for: updated,
                        generation: generation
                    )
                    let service = multiCamService
                    let configuration = dualVideoConfiguration(for: updated)
                    let frontDeviceID = updated.dualFrontLensID
                let backDeviceID = updated.dualBackLensID
                    let stabilization = updated.multiCameraStabilizationPreference
                    recordCreatorAudioRoutePrepared(for: updated)
                    let report = try await captureSessionCoordinator.start(
                        generation: plan.generation
                    ) { lease in
                        try await service.start(
                            configuration: configuration,
                            frontDeviceID: frontDeviceID,
                            backDeviceID: backDeviceID,
                            stabilization: stabilization,
                            checkpoint: { try await lease.checkpoint() }
                        )
                    }
                    capability.supportsDualCapture = report.isSupported
                    capability.supportsCreator = report.isSupported
                    await reconcileDualVideoConfiguration()
                    try await multiCamService.configureHorizonLock(settings: settings)
                    capability.supportsAutoMacro = await multiCamService.supportsMacroControl()
                    dualPreviewGeneration &+= 1
                    try await finishStartup(graph: .multiCam, plan: plan)
                    CameraDiagnostics.shared.record(
                        "multicam_warm_reconfiguration_cold_fallback_ready",
                        fields: [
                            "mode": updated.mode.rawValue,
                            "generation": String(generation),
                            "operation_id": String(operation.id)
                        ]
                    )
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled,
                          isLifecycleActive,
                          lifecycleGeneration == generation else { return }
                    isModeTransitioning = false
                    hasActiveCaptureSession = false
                    activeCaptureGraph = .none
                    activeCaptureSignature = nil
                    preparingCaptureGraph = nil
                    await recoverFromStartFailure(error, generation: generation)
                }
            }
        }
    }

    private func dualVideoConfiguration(
        for captureSettings: ShotGuideCaptureSettings
    ) -> DualCaptureVideoConfiguration {
        DualCaptureVideoConfiguration(
            resolution: captureSettings.videoResolution,
            frameRate: captureSettings.frameRate,
            frontResolution: captureSettings.dualFrontVideoResolution,
            frontFrameRate: captureSettings.dualFrontFrameRate,
            backResolution: captureSettings.dualBackVideoResolution,
            backFrameRate: captureSettings.dualBackFrameRate,
            codec: captureSettings.videoCodec,
            hdrEnabled: captureSettings.hdrEnabled,
            performancePolicy: captureSettings.videoPerformancePolicy,
            encodingQuality: captureSettings.videoEncodingQuality,
            encoderTopology: captureSettings.dualEncoderTopology,
            processingMode: captureSettings.multiCamProcessingMode,
            mainPane: dualPreviewConfiguration.mainPane == .front ? .front : .back
        )
    }

    private func reconcileSettingsWithAppliedCapture(
        using activeCapability: CaptureCapability? = nil
    ) async {
        let activeCapability = (activeCapability ?? capability)
            .preservingCoordinatedModeSupport(from: capability)
        capability = activeCapability
        let settingsSnapshot = settings
        let generation = lifecycleGeneration
        let appliedFrameRate: Double?
        if settingsSnapshot.mode == .slowMotion {
            let appliedSettings = await captureService.currentCaptureSettings()
            guard !Task.isCancelled,
                  isLifecycleActive,
                  lifecycleGeneration == generation,
                  settings == settingsSnapshot else { return }
            appliedFrameRate = appliedSettings.frameRate
        } else {
            appliedFrameRate = activeCapability.activeVideoFrameRate
        }
        let result = SingleCameraSettingsReconciliationPolicy.reconcile(
            .init(
                mode: settingsSnapshot.mode,
                requestedPhotoResolution: .init(
                    width: settingsSnapshot.photoResolution.width,
                    height: settingsSnapshot.photoResolution.height
                ),
                activePhotoResolution: activeCapability.activePhotoResolution.map {
                    .init(width: $0.width, height: $0.height)
                },
                supportedPhotoResolutions: activeCapability.supportedPhotoResolutions.map {
                    .init(width: $0.width, height: $0.height)
                },
                requestedVideoResolution: .init(
                    width: settingsSnapshot.videoResolution.width,
                    height: settingsSnapshot.videoResolution.height
                ),
                activeVideoResolution: activeCapability.activeVideoResolution.map {
                    .init(width: $0.width, height: $0.height)
                },
                requestedFrameRate: settingsSnapshot.frameRate,
                appliedFrameRate: appliedFrameRate,
                requestedZoomFactor: settingsSnapshot.zoomFactor,
                appliedZoomFactor: activeCapability.zoomReadback.source == .unavailable
                    ? nil
                    : activeCapability.zoomReadback.appliedDisplayFactor
            )
        )
        var didChange = false
        if let applied = result.portraitPhotoResolution {
            let requested = settingsSnapshot.photoResolution
            settings.photoResolution = CapturePhotoResolution(
                width: applied.width,
                height: applied.height
            )
            didChange = true
            CameraDiagnostics.shared.record("portrait_resolution_controls_reconciled", fields: [
                "requested_resolution": requested.rawValue,
                "applied_resolution": settings.photoResolution.rawValue
            ])
        }
        if result.videoResolutionFallback != nil,
           let applied = activeCapability.activeVideoResolution {
            CameraDiagnostics.shared.record("video_resolution_fallback_observed", fields: [
                "requested_resolution": settingsSnapshot.videoResolution.rawValue,
                "applied_resolution": applied.rawValue,
                "reason": "active_format_fallback_requested_setting_preserved"
            ])
        }
        if let fallback = result.photoResolutionFallback {
            let requested = settingsSnapshot.photoResolution
            settings.photoResolution = CapturePhotoResolution(
                width: fallback.applied.width,
                height: fallback.applied.height
            )
            didChange = true
            CameraDiagnostics.shared.record("photo_resolution_controls_reconciled", fields: [
                "requested_resolution": requested.rawValue,
                "applied_resolution": settings.photoResolution.rawValue,
                "reason": "requested_dimensions_unavailable"
            ])
        }
        if let applied = result.slowMotionFrameRate {
            settings.frameRate = applied
            didChange = true
            CameraDiagnostics.shared.record("slow_motion_controls_reconciled", fields: [
                "applied_fps": String(applied)
            ])
        }
        if let applied = result.cinematicFrameRate {
            let requested = settingsSnapshot.frameRate
            settings.frameRate = applied
            didChange = true
            CameraDiagnostics.shared.record("cinematic_frame_rate_controls_reconciled", fields: [
                "requested_fps": String(requested),
                "applied_fps": String(settings.frameRate)
            ])
        }
        if let applied = result.cinematicZoomFactor {
            settings.zoomFactor = applied
            didChange = true
            CameraDiagnostics.shared.record("cinematic_zoom_controls_reconciled", fields: [
                "applied_display_factor": String(applied),
                "source": activeCapability.zoomReadback.source.rawValue,
                "fallback_reason": activeCapability.zoomReadback.fallbackReason
            ])
        }
        if didChange {
            if settingsSnapshot.mode.requiresVideoRecording {
                modeVideoFormatMemory[Self.modeCameraMemoryKey(for: settings)] = CameraModeVideoFormatMemory(
                    settings: settings
                )
                Self.saveModeVideoFormatMemory(modeVideoFormatMemory)
            }
            Self.saveSettings(settings)
        }
    }

    private func reconcileDualVideoConfiguration() async {
        let options = await multiCamService.supportedVideoOptionsSnapshot()
        availableDualVideoOptions = options.common
        availableDualFrontVideoOptions = options.front
        availableDualBackVideoOptions = options.back
        guard let applied = await multiCamService.currentVideoConfiguration() else {
            appliedDualVideoConfiguration = nil
            return
        }
        appliedDualVideoConfiguration = applied
        CameraDiagnostics.shared.record("multicam_controls_reconciled", fields: [
            "requested_resolution": settings.videoResolution.rawValue,
            "requested_frame_rate": String(settings.frameRate),
            "front_requested_resolution": settings.dualFrontVideoResolution.rawValue,
            "front_requested_frame_rate": String(settings.dualFrontFrameRate),
            "back_requested_resolution": settings.dualBackVideoResolution.rawValue,
            "back_requested_frame_rate": String(settings.dualBackFrameRate),
            "applied_resolution": applied.applied.resolution.rawValue,
            "applied_frame_rate": String(applied.applied.frameRate),
            "front_applied_resolution": applied.applied.resolution(for: .front).rawValue,
            "front_applied_frame_rate": String(applied.applied.frameRate(for: .front)),
            "back_applied_resolution": applied.applied.resolution(for: .back).rawValue,
            "back_applied_frame_rate": String(applied.applied.frameRate(for: .back)),
            "codec": applied.applied.codec.rawValue,
            "performance_policy": applied.applied.performancePolicy.rawValue,
            "encoding_quality_requested": applied.requested.encodingQuality.rawValue,
            "encoding_quality_applied": applied.applied.encodingQuality.rawValue,
            "encoder_topology": applied.applied.encoderTopology.rawValue,
            "fallback": String(applied.didFallback)
        ])
    }

    var reliabilitySoakAppliedProfileValue: String {
        guard let appliedDualVideoConfiguration else { return "pending" }
        let frontFrameRate = appliedDualVideoConfiguration.frontFrameRate
            ?? appliedDualVideoConfiguration.applied.frameRate(for: .front)
        let backFrameRate = appliedDualVideoConfiguration.backFrameRate
            ?? appliedDualVideoConfiguration.applied.frameRate(for: .back)
        return "front=\(appliedDualVideoConfiguration.frontWidth)x"
            + "\(appliedDualVideoConfiguration.frontHeight)@\(Int(frontFrameRate.rounded()));"
            + "back=\(appliedDualVideoConfiguration.backWidth)x"
            + "\(appliedDualVideoConfiguration.backHeight)@\(Int(backFrameRate.rounded()))"
    }

    private var requestedReliabilitySoakProfile: CameraReliabilitySoakProfile? {
        CameraReliabilitySoakProfile.requested(arguments: ProcessInfo.processInfo.arguments)
    }

    private var captureReliabilityReadbackRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestCaptureReliability")
    }

    private func reliabilitySoakReadbackFields(
        take: DualCaptureTake,
        applied: DualCaptureAppliedVideoConfiguration?
    ) throws -> [String: String] {
        guard let profile = requestedReliabilitySoakProfile else { return [:] }
        guard let applied, let readback = take.readback else {
            throw CaptureError.captureFailed("듀얼 녹화의 실제 포맷 또는 미디어 readback이 없습니다.")
        }

        let expectedDuration = Double(CameraDiagnostics.reliabilitySoakDurationSeconds())
        let targetWidth = profile.resolution.width
        let targetHeight = profile.resolution.height
        let targetFrameRate = profile.frameRate
        let frontActiveFrameRate = applied.frontFrameRate
            ?? applied.applied.frameRate(for: .front)
        let backActiveFrameRate = applied.backFrameRate
            ?? applied.applied.frameRate(for: .back)
        var failures: [String] = []

        if applied.frontWidth != targetWidth || applied.frontHeight != targetHeight {
            failures.append("front_active_dimensions")
        }
        if applied.backWidth != targetWidth || applied.backHeight != targetHeight {
            failures.append("back_active_dimensions")
        }
        if abs(frontActiveFrameRate - targetFrameRate) > 0.6 {
            failures.append("front_active_fps")
        }
        if abs(backActiveFrameRate - targetFrameRate) > 0.6 {
            failures.append("back_active_fps")
        }
        if readback.front.encodedWidth != targetWidth
            || readback.front.encodedHeight != targetHeight {
            failures.append("front_encoded_dimensions")
        }
        if readback.back.encodedWidth != targetWidth
            || readback.back.encodedHeight != targetHeight {
            failures.append("back_encoded_dimensions")
        }
        if abs(readback.front.nominalFrameRate - targetFrameRate) > 1
            || abs(readback.front.measuredFrameRate - targetFrameRate) > 1 {
            failures.append("front_encoded_fps")
        }
        if abs(readback.back.nominalFrameRate - targetFrameRate) > 1
            || abs(readback.back.measuredFrameRate - targetFrameRate) > 1 {
            failures.append("back_encoded_fps")
        }
        if readback.front.durationSeconds + 2 < expectedDuration {
            failures.append("front_duration")
        }
        if readback.back.durationSeconds + 2 < expectedDuration {
            failures.append("back_duration")
        }
        if readback.front.audioTrackCount == 0 || readback.front.audioSampleCount == 0 {
            failures.append("front_audio_track")
        }
        if readback.back.audioTrackCount == 0 || readback.back.audioSampleCount == 0 {
            failures.append("back_audio_track")
        }
        if readback.audioStemCount == 0 || readback.audioStemSampleCount == 0 {
            failures.append("wav_stem")
        }
        if audioWaveformSeenRoles.count < 3 {
            failures.append("waveform_routes")
        }
        if readback.deliveredFrames == 0 || readback.droppedFrames != 0 {
            failures.append("capture_frame_drop")
        }
        if readback.encoderBackPressure > 0 {
            failures.append("encoder_back_pressure")
        }
        if readback.audioWriterBackPressure > 0 {
            failures.append("audio_writer_back_pressure")
        }
        let droppedFrameReasons = readback.droppedFrameReasons
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ",")

        let fields: [String: String] = [
            "profile": profile.rawValue,
            "actual_profile": reliabilitySoakAppliedProfileValue,
            "front_nominal_fps": String(readback.front.nominalFrameRate),
            "front_measured_fps": String(format: "%.3f", readback.front.measuredFrameRate),
            "front_duration_seconds": String(format: "%.3f", readback.front.durationSeconds),
            "back_nominal_fps": String(readback.back.nominalFrameRate),
            "back_measured_fps": String(format: "%.3f", readback.back.measuredFrameRate),
            "back_duration_seconds": String(format: "%.3f", readback.back.durationSeconds),
            "front_audio_track_count": String(readback.front.audioTrackCount),
            "back_audio_track_count": String(readback.back.audioTrackCount),
            "audio_stem_count": String(readback.audioStemCount),
            "audio_stem_sample_count": String(readback.audioStemSampleCount),
            "waveform_route_count": String(audioWaveformSeenRoles.count),
            "dropped_frames": String(readback.droppedFrames),
            "dropped_frame_reasons": droppedFrameReasons,
            "encoder_back_pressure": String(readback.encoderBackPressure),
            "audio_writer_back_pressure": String(readback.audioWriterBackPressure),
            "fallback_reasons": applied.fallbackReasons.joined(separator: ","),
            "result": failures.isEmpty ? "pass" : "fail",
            "failures": failures.joined(separator: ",")
        ]
        CameraDiagnostics.shared.record("reliability_soak_media_validation", fields: fields)
        guard failures.isEmpty else {
            throw CaptureError.captureFailed(
                "듀얼 녹화 실기기 readback 실패: \(failures.joined(separator: ", "))"
            )
        }
        return fields
    }

    private func setAirPodsSessionOwnership(_ managed: Bool) async {
        if managed { airPodsOwningGraph = activeCaptureGraph }
        switch airPodsOwningGraph {
        case .single: await captureService.setExternalAudioSessionManaged(managed)
        case .multiCam: await multiCamService.setExternalAudioSessionManaged(managed)
        case .dualAspect: await dualAspectLensService.setExternalAudioSessionManaged(managed)
        case .none, .multiPhoto: break
        }
        if !managed { airPodsOwningGraph = .none }
    }

    private func prepareAirPodsRecording(settings snapshot: ShotGuideCaptureSettings) async throws -> Bool {
        completedAirPodsAudioPlan = nil
        airPodsRecordingStatus = nil
        let audioSession = AVAudioSession.sharedInstance()
        CameraDiagnostics.shared.record("airpods_recording_prepare", fields: [
            "mode": snapshot.mode.rawValue,
            "include_audio": String(snapshot.includeAudio),
            "interval_seconds": String(snapshot.timeLapseIntervalSeconds),
            "audio_category": audioSession.category.rawValue,
            "audio_mode": audioSession.mode.rawValue,
            "audio_options": String(audioSession.categoryOptions.rawValue),
            "available_input_types": (audioSession.availableInputs ?? []).map { $0.portType.rawValue }.joined(separator: ","),
            "active_input_types": audioSession.currentRoute.inputs.map { $0.portType.rawValue }.joined(separator: ","),
            "active_output_types": audioSession.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ",")
        ])
        guard snapshot.includeAudio, snapshot.mode != .timeLapse,
              snapshot.timeLapseIntervalSeconds == 0 else { return false }
        // RECICL1005: a negative route discovery must leave native spatial audio
        // and the running capture graph untouched. Connected Bluetooth output
        // remains sufficient evidence when the capture category hides its input.
        guard AirPodsTrackRecorder.shouldDiscoverBluetoothMicrophone else {
            CameraDiagnostics.shared.record("airpods_recording_unavailable", fields: [
                "mode": snapshot.mode.rawValue, "reason": "no_bluetooth_route_evidence",
                "capture_audio_unchanged": "true"
            ])
            return false
        }
        if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized {
            guard await AVCaptureDevice.requestAccess(for: .audio) else { throw CaptureError.microphoneDenied }
        }
        let root = try FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true)
        let directory = root.appendingPathComponent("ShotGuide/AirPodsTakes/" + UUID().uuidString, isDirectory: true)
        // Stop capture services from reconfiguring audio during discovery.
        // The recorder configures a Bluetooth-capable category before probing.
        await setAirPodsSessionOwnership(true)
        AirPodsTrackRecorder.shared.statusHandler = { [weak self] message in
            Task { @MainActor [weak self] in self?.airPodsRecordingStatus = message }
        }
        do {
            let status = try AirPodsTrackRecorder.shared.startIfAvailable(directory: directory)
            if status == nil {
                await setAirPodsSessionOwnership(false)
                CameraDiagnostics.shared.record("airpods_recording_unavailable", fields: ["mode": snapshot.mode.rawValue])
            }
            if let status {
                // A selected route must never turn into a silent nil-plan success.
                completedAirPodsAudioPlan = AirPodsMovieAudioPlan(take: .init(
                    version: 1, createdAt: Date(), mode: status.mode,
                    fallbackReason: status.fallbackReason, tracks: [], pauseIntervals: [],
                    finishedAt: nil, failure: "Independent audio finalization did not complete."),
                    videoHostStartSeconds: nil)
                airPodsRecordingStatus = status.message + " · AirPods priority (Enhanced/Spatial audio paused)"
                CameraDiagnostics.shared.record("airpods_recording_selected", fields: [
                    "mode": snapshot.mode.rawValue, "audio_route": status.mode.rawValue,
                    "sources": status.roles.map(\.rawValue).joined(separator: ","),
                    "fallback": status.fallbackReason ?? "none"
                ])
                CameraDiagnostics.shared.record("airpods_route_probe", fields: AirPodsTrackRecorder.bluetoothRouteProbeFields())
            }
            return status != nil
        } catch {
            await setAirPodsSessionOwnership(false)
            // MODSW1015A (AIRPODS H1): a Bluetooth recorder failure must not abort the
            // whole take. Permission problems and cancellation still surface; every
            // other failure records with the normal capture-session audio instead.
            if error is CancellationError { throw error }
            if case AirPodsTrackRecorder.RecorderError.permissionDenied = error { throw error }
            CameraDiagnostics.shared.record(error: error, event: "airpods_recording_failed_capture_audio_fallback")
            airPodsRecordingStatus = nil
            publishDiagnosticsStatus("AirPods recording could not start. Recording with the standard microphone.")
            return false
        }
    }

    private func finishAirPodsRecording() async -> AirPodsMovieAudioPlan? {
        guard AirPodsTrackRecorder.shared.isActive else { return completedAirPodsAudioPlan }
        let origin: Double?
        if airPodsOwningGraph == .dualAspect {
            origin = await dualAspectLensService.recordingAudioHostOrigin()
        } else if airPodsOwningGraph == .multiCam {
            origin = await multiCamService.recordingAudioHostOrigin()
        } else { origin = await captureService.recordingAudioHostOrigin() }
        do {
            if let take = try AirPodsTrackRecorder.shared.finish() {
                let plan = AirPodsMovieAudioPlan(take: take, videoHostStartSeconds: origin)
                completedAirPodsAudioPlan = plan
                if let file = take.tracks.flatMap(\.segments).first?.fileURL {
                    try JSONEncoder().encode(plan).write(to: file.deletingLastPathComponent()
                        .appendingPathComponent("airpods-video-plan.json"), options: .atomic)
                }
                if let failure = take.failure { publishDiagnosticsStatus(failure) }
                if origin == nil { publishDiagnosticsStatus("Audio preserved; video clock verification is pending.") }
            }
        } catch {
            publishError(error)
            CameraDiagnostics.shared.record(error: error, event: "airpods_audio_finish_failed")
        }
        await setAirPodsSessionOwnership(false)
        refreshAirPodsMicrophone()
        return completedAirPodsAudioPlan
    }

    private func startRecording(
        settings requestedSettings: ShotGuideCaptureSettings? = nil,
        source: String
    ) {
        CameraDiagnostics.shared.record("recording_start_requested", fields: [
            "mode": (requestedSettings ?? settings).mode.rawValue,
            "source": source,
            "access_state": String(describing: accessState),
            "is_busy": String(isBusy),
            "is_mode_transitioning": String(isModeTransitioning),
            "has_pending_start": String(recordingStartTask != nil),
            "lifecycle_active": String(isLifecycleActive)
        ])
        guard hasActiveCaptureSession, activeCaptureGraph != .none else {
            rejectCapture(for: (requestedSettings ?? settings).mode, reason: "camera_graph_not_ready")
            return
        }
        guard recordingStartTask == nil, !isModeTransitioning else {
            CameraDiagnostics.shared.record("recording_start_rejected", fields: [
                "mode": (requestedSettings ?? settings).mode.rawValue,
                "source": source,
                "reason": recordingStartTask != nil ? "start_already_pending" : "mode_transitioning"
            ])
            rejectCapture(
                for: (requestedSettings ?? settings).mode,
                reason: recordingStartTask != nil ? "start_already_pending" : "mode_transitioning"
            )
            return
        }
        recentVideoThumbnailTask?.cancel()
        recentVideoThumbnailTask = nil
        setCaptureReliabilityState("starting", mode: (requestedSettings ?? settings).mode)
        if pendingVideoSaveTask != nil {
            pendingVideoSaveTask?.cancel()
            CameraDiagnostics.shared.record("multicam_pending_output_paused", fields: [
                "reason": "new_recording"
            ])
        }
        isBusy = true
        updateVideoRotation()
        var captureSettings = requestedSettings ?? settings
        captureSettings.enforceAudioPolicy()
        captureSettings.saveToPhotos = RecordingPhotoLibraryPolicy.shouldSave(
            mode: captureSettings.mode, saveToPhotos: captureSettings.saveToPhotos
        )
        if skipsPhotoSaveForUITesting { captureSettings.saveToPhotos = false }
        recordingWantsPhotoLibrarySave = captureSettings.saveToPhotos
        let recordsRideHUD = captureSettings.mode == .dualCapture && captureSettings.rideHUDEnabled
        recordingRideTelemetryTimeline = RideTelemetryTimeline()
        isRecordingRideTelemetry = recordsRideHUD
        if recordsRideHUD {
            // HUDREC1009: reset at the record request, before asynchronous camera admission.
            let timestamp = Date()
            let metrics = rideTelemetryReducer.beginRecording(at: timestamp)
            rideTelemetry = rideTelemetry?.applyingRecordingMetrics(metrics)
            recordingRideTelemetryTimeline.beginPresentation(
                atHostSeconds: Self.currentHostTimeSeconds, timestamp: timestamp)
        }
        recordingRideHUDStyleSnapshot = recordsRideHUD ? captureSettings.rideHUDStyle : nil
        recordingRideHUDLayoutSnapshot = recordsRideHUD ? .current() : nil
        recordingRideMeasurementSnapshot = recordsRideHUD ? .resolved() : nil
        recordingRideHUDDerivedOutputSnapshot = recordsRideHUD
            ? captureSettings.rideHUDDerivedOutput
            : nil
        if recordsRideHUD, let rideTelemetry, rideLocation != nil {
            recordingRideTelemetryTimeline.append(RideTelemetryTimelineSample(
                hostTimeSeconds: Self.currentHostTimeSeconds,
                state: rideTelemetry
            ))
        } else if recordsRideHUD {
            recordingRideTelemetryTimeline.markLocationUnavailable(atHostSeconds: Self.currentHostTimeSeconds)
        }
        let colorEffectSnapshot = currentLUTSelectionSnapshot()
        recordingRegionalLUTSnapshot = activeRegionalLUT
        recordingLUTSnapshot = colorEffectSnapshot
        recordingOutputStoragePolicySnapshot = colorEffectSnapshot.originalPublicationIntent(
            regionalHasEffect: recordingRegionalLUTSnapshot?.hasEffect == true) == false
            ? .processedOnly : captureSettings.outputStoragePolicy
        let shouldDeferVideoSave = captureSettings.saveToPhotos
        if shouldDeferVideoSave { captureSettings.saveToPhotos = false }
        if captureSettings.videoCodec == .av1Experimental {
            captureSettings.videoCodec = .hevc
            CameraDiagnostics.shared.record("av1_preflight_fallback", fields: [
                "reason": "software_encoder_runtime_unavailable",
                "fallback": "hevc"
            ])
            publishDiagnosticsStatus("AV1 인코더를 사용할 수 없어 녹화 전에 HEVC로 전환했습니다.")
        }
        if captureSettings.mode == .slowMotion || captureSettings.mode == .timeLapse {
            captureSettings.videoCodec = .hevc
        }
        let generation = lifecycleGeneration
        let sessionGeneration = CaptureGeneration(rawValue: UInt64(max(0, generation)))
        let commonEpoch = recordingEpoch &+ 1
        let dualAspectConfigurationSnapshot = captureSettings.mode == .dualAspect
            ? dualAspectPreviewConfiguration
            : nil
        let usesIndependentDualAspect = captureSettings.mode == .dualAspect
            && dualAspectConfigurationSnapshot?.lensConfiguration.usesIndependentLenses == true
        let usesSharedSensorDualAspect = captureSettings.mode == .dualAspect
            && dualAspectConfigurationSnapshot?.lensConfiguration.sourcePolicy == .sharedSensorCrop
        let usesMultiCam = captureSettings.usesMultiCamSession && !usesIndependentDualAspect
        let usesScreenCapture = AppScreenRecordingPolicy.usesSystemRecording(
            isMultiCameraVideo: captureSettings.mode == .dualCapture && usesMultiCam,
            pictureInPicture: dualPreviewConfiguration.mode == .pictureInPicture,
            hudEnabled: captureSettings.rideHUDEnabled)
        recordingUsesScreenCapture = usesScreenCapture
        recordingDualAspectConfiguration = dualAspectConfigurationSnapshot
        recordingDualPreviewConfiguration = usesMultiCam ? dualPreviewConfiguration : nil
        // PIPBG1003A: sidecar capture and frame rendering have independent lifetimes.
        if usesMultiCam, !usesScreenCapture, dualPreviewConfiguration.mode == .pictureInPicture {
            recordingCompositionSession = RecordingCompositionSession(
                configuration: dualPreviewConfiguration,
                hudStyle: recordsRideHUD && captureSettings.rideHUDDerivedOutput == .synchronizedHUD ? captureSettings.rideHUDStyle : nil,
                measurementSystem: recordingRideMeasurementSnapshot ?? .resolved(),
                hudLayout: recordingRideHUDLayoutSnapshot ?? .current(),
                backgroundEnabled: captureSettings.backgroundCompositionEnabled,
                hostSeconds: Self.currentHostTimeSeconds
            )
        } else { recordingCompositionSession = nil }
        recordingCommonEpoch = captureSettings.mode == .dualAspect ? commonEpoch : nil
        recordingDualAspectRotationSamples.removeAll(keepingCapacity: true)
        recordingDualAspectSourceStartPTS = nil
        let previewFramesRequired = singlePreviewFrameDeliveryRequired(for: captureSettings)
        applyPreviewFrameDeliveryPolicy(for: captureSettings)
        let orientationState = cameraOrientationState
        let physicalOrientation = appliedPhysicalDeviceOrientation
        recordingOrientationState = orientationState
        recordingPhysicalOrientation = physicalOrientation
        recordingDualAspectAppliedConfiguration = captureSettings.mode == .dualAspect
            ? dualAspectLensSupport.appliedConfiguration
            : nil
        let metadataSnapshot = captureMetadataSnapshot(
            mediaFields: [
                "captureType": "video",
                "mode": captureSettings.mode.rawValue,
                "videoCodec": captureSettings.videoCodec.rawValue
            ]
        )
        recordingMetadataSnapshot = metadataSnapshot
        CameraDiagnostics.shared.record("recording_orientation_snapshot", fields: [
            "interface_orientation": orientationState.interfaceOrientation.rawValue,
            "rotation_angle": String(orientationState.videoRotationAngle),
            "epoch": String(orientationState.epoch),
            "locked": String(orientationState.isLocked)
        ])
        // RECSP1015A: video starts are not delayed by an implicit Creator countdown.
        let startIdentity = recordingStartCoordinator.begin()
        let task = Task { [weak self] in
            guard let self else { return }
            // RECICL1005: recovery can change the graph before this task catches cancellation.
            defer {
                if recordingStartCoordinator.finish(startIdentity) {
                    CameraProcessingActivity.shared.setRecording(isRecording || recordingStartTask != nil, owner: ObjectIdentifier(self))
                    CameraDiagnostics.shared.record("recording_start_task_released", fields: [
                        "mode": captureSettings.mode.rawValue,
                        "generation": String(generation),
                        "current_generation": String(lifecycleGeneration)
                    ])
                }
            }
            do {
                audioWaveformSeenRoles.removeAll()
                try Task.checkCancellation()
                guard isLifecycleActive, lifecycleGeneration == generation else {
                    throw CancellationError()
                }
                try await captureSessionCoordinator.reserveRecordingStart(
                    generation: sessionGeneration
                )
                let airPodsActive = usesScreenCapture ? false
                    : try await prepareAirPodsRecording(settings: captureSettings)
                if airPodsActive { captureSettings.enhancedMicrophoneEnabled = false }
                recordingEffectiveEnhancedMicrophone = captureSettings.enhancedMicrophoneEnabled
                await applyVideoRotation(
                    for: orientationState,
                    physicalOrientation: physicalOrientation
                )
                try Task.checkCancellation()
                if usesScreenCapture {
                    multiCameraScreenRecording.onRecoveryAvailable = { [weak self] in
                        self?.presentPendingScreenRecordingRecovery()
                    }
                    multiCameraScreenRecording.onInterruption = { [weak self] message in
                        guard let self, self.recordingUsesScreenCapture else { return }
                        self.publishDiagnosticsStatus(message)
                        let finalization: Task<Void, Never>?
                        if self.isRecording { finalization = self.stopRecording() }
                        else {
                            self.recordingStartTask?.cancel()
                            finalization = self.recordingStartTask
                        }
                        Task { @MainActor [weak self] in
                            await finalization?.value
                            guard let self else { return }
                            self.presentPendingScreenRecordingRecovery()
                        }
                    }
                    publishDiagnosticsStatus("PIP + HUD records the whole app screen at system quality. iOS may ask for recording permission.")
                    try await multiCameraScreenRecording.start(includeAudio: captureSettings.includeAudio,
                        usesOmni: captureSettings.enhancedMicrophoneEnabled,
                        savePerRouteWAV: captureSettings.savePerRouteWAV,
                        hasPostOnlyEffects: activeSoftwareApertureFNumber != nil || recordingRegionalLUTSnapshot != nil)
                } else if usesIndependentDualAspect {
                    guard dualAspectLensCaptureEnabled else {
                        throw CaptureError.unsupported(
                            dualAspectLensSupport.reason ?? "선택한 렌즈 조합을 사용할 수 없습니다."
                        )
                    }
                    try await dualAspectLensService.startRecording(
                        metadataSnapshot: metadataSnapshot,
                        commonEpoch: commonEpoch,
                        storagePolicy: captureSettings.outputStoragePolicy,
                        savePerRouteWAV: captureSettings.savePerRouteWAV
                    )
                } else if usesMultiCam {
                    if let composition = recordingCompositionSession {
                        let size = await multiCamService.realtimeCompositionCanvasSize(
                            mainPane: dualPreviewConfiguration.mainPane)
                        await composition.prepareTelemetry(rideLocation == nil ? nil : rideTelemetry,
                            canvasAspectRatio: size.height / max(size.width, 1))
                        try Task.checkCancellation()
                    }
                    _ = try await multiCamService.startRecording(
                        metadataSnapshot: metadataSnapshot,
                        previewFrameDelivery: multiCamPreviewFrameDeliveryRequired(for: captureSettings),
                        storagePolicy: captureSettings.outputStoragePolicy,
                        savePerRouteWAV: captureSettings.savePerRouteWAV,
                        realtimePiPRequest: recordingCompositionSession.map { session in
                            RealtimeMultiCameraPiPRecordingRequest(state: session.state,
                                admissionFailure: (captureSettings.horizonLockMode.isEnabled || colorEffectSnapshot.item != nil
                                    || self.recordingRegionalLUTSnapshot != nil || self.activeSoftwareApertureFNumber != nil
                                    || AirPodsTrackRecorder.shared.isActive) ? "Effects or external audio require synchronized deferred composition" : nil,
                                screenCaptureRegion: PiPScreenCaptureSurfaceStore.shared.snapshot())
                        }
                    )
                } else {
                    await captureService.setVideoFrameSink(
                        previewFramesRequired ? sensorDriver : nil,
                        generation: CaptureGeneration(rawValue: UInt64(max(0, generation)))
                    )
                    try await captureService.startRecording(
                        settings: captureSettings,
                        metadataSnapshot: metadataSnapshot
                    )
                    if requestedSettings == nil, !AirPodsTrackRecorder.shared.isActive {
                        let refreshed = await captureService.currentCapability()
                        try Task.checkCancellation()
                        guard isLifecycleActive, lifecycleGeneration == generation else {
                            throw CancellationError()
                        }
                        await reconcileSettingsWithAppliedCapture(using: refreshed)
                    }
                }
                try Task.checkCancellation()
                guard isLifecycleActive, lifecycleGeneration == generation else {
                    throw CancellationError()
                }
                try await captureSessionCoordinator.markRecordingStarted(generation: sessionGeneration)
                try Task.checkCancellation()
                guard isLifecycleActive, lifecycleGeneration == generation else {
                    throw CancellationError()
                }
                recordingEpoch &+= 1
                if captureSettings.mode == .creator { countdown = nil }
                isRecording = true
                isRecordingPaused = false
                isBusy = false
                recordingDuration = 0
                if usesSharedSensorDualAspect {
                    recordingDualAspectSourceStartPTS = dualAspectPreviewSensorDriver
                        .currentPresentationTimestamp()
                    CameraDiagnostics.shared.record("dual_aspect_recording_source_start", fields: [
                        "source_pts_seconds": recordingDualAspectSourceStartPTS.map {
                            String(format: "%.6f", CMTimeGetSeconds($0))
                        } ?? "unknown",
                        "physical_orientation": physicalOrientation.rawValue
                    ])
                }
                setCaptureReliabilityState("recording", mode: captureSettings.mode)
                if requestedReliabilitySoakProfile != nil {
                    reliabilitySoakFinalResultValue = "recording"
                }
                startRecordingTimer()
                if usesMultiCam {
                    startDualResourceMonitor()
                }
                CameraDiagnostics.shared.record("recording_start_committed", fields: [
                    "mode": captureSettings.mode.rawValue,
                    "generation": String(generation)
                ])
            } catch is CancellationError {
                await discardStartedRecording(
                    usesIndependentDualAspect: usesIndependentDualAspect,
                    usesMultiCam: usesMultiCam, usesScreenCapture: usesScreenCapture
                )
                _ = await finishAirPodsRecording()
                await captureSessionCoordinator.markRecordingFinished(
                    generation: CaptureGeneration(rawValue: UInt64(max(0, generation)))
                )
                if lifecycleGeneration == generation {
                    isBusy = false
                    if captureSettings.mode == .creator { countdown = nil }
                    if requestedSettings != nil { isQuickTake = false }
                }
                if recordingStartCoordinator.owns(startIdentity) {
                    recordingOrientationState = nil
                    recordingPhysicalOrientation = nil
                    recordingDualAspectRotationSamples.removeAll(keepingCapacity: false)
                    recordingDualAspectSourceStartPTS = nil
                    recordingDualAspectConfiguration = nil
                    recordingDualAspectAppliedConfiguration = nil
                    recordingDualPreviewConfiguration = nil
                    recordingCompositionSession = nil
                    recordingCommonEpoch = nil
                    recordingLUTSnapshot = nil
                    recordingOutputStoragePolicySnapshot = nil
                    recordingRideHUDStyleSnapshot = nil
                    recordingRideHUDDerivedOutputSnapshot = nil
                    recordingRideTelemetryTimeline = RideTelemetryTimeline()
                    isRecordingRideTelemetry = false
                    let metrics = rideTelemetryReducer.cancelRecording()
                    rideTelemetry = rideTelemetry?.applyingRecordingMetrics(metrics)
                    recordingMetadataSnapshot = nil
                }
                setCaptureReliabilityState("cancelled", mode: captureSettings.mode)
                CameraDiagnostics.shared.record("recording_start_cancelled", fields: [
                    "mode": captureSettings.mode.rawValue,
                    "generation": String(generation)
                ])
            } catch {
                await discardStartedRecording(
                    usesIndependentDualAspect: usesIndependentDualAspect,
                    usesMultiCam: usesMultiCam, usesScreenCapture: usesScreenCapture
                )
                _ = await finishAirPodsRecording()
                await captureSessionCoordinator.markRecordingFinished(
                    generation: CaptureGeneration(rawValue: UInt64(max(0, generation)))
                )
                if lifecycleGeneration == generation, isLifecycleActive {
                    isBusy = false
                    if captureSettings.mode == .creator { countdown = nil }
                    if requestedSettings != nil { isQuickTake = false }
                    setCaptureReliabilityFailure(for: captureSettings.mode)
                    publishError(error)
                }
                if requestedReliabilitySoakProfile != nil {
                    reliabilitySoakFinalResultValue = "fail:recording_start"
                }
                if recordingStartCoordinator.owns(startIdentity) {
                    recordingOrientationState = nil
                    recordingPhysicalOrientation = nil
                    recordingDualAspectRotationSamples.removeAll(keepingCapacity: false)
                    recordingDualAspectSourceStartPTS = nil
                    recordingDualAspectConfiguration = nil
                    recordingDualAspectAppliedConfiguration = nil
                    recordingDualPreviewConfiguration = nil
                    recordingCompositionSession = nil
                    recordingCommonEpoch = nil
                    recordingLUTSnapshot = nil
                    recordingOutputStoragePolicySnapshot = nil
                    recordingRideHUDStyleSnapshot = nil
                    recordingRideHUDDerivedOutputSnapshot = nil
                    recordingRideTelemetryTimeline = RideTelemetryTimeline()
                    isRecordingRideTelemetry = false
                    let metrics = rideTelemetryReducer.cancelRecording()
                    rideTelemetry = rideTelemetry?.applyingRecordingMetrics(metrics)
                    recordingMetadataSnapshot = nil
                }
            }
        }
        recordingStartTask = task
    }

    private func discardStartedRecording(
        usesIndependentDualAspect: Bool,
        usesMultiCam: Bool,
        usesScreenCapture: Bool
    ) async {
        if usesScreenCapture {
            await multiCameraScreenRecording.finishCancelledStart()
            recordingUsesScreenCapture = false
        } else if usesIndependentDualAspect {
            _ = try? await dualAspectLensService.stopRecording()
        } else if usesMultiCam {
            _ = try? await multiCamService.stopRecording()
        } else {
            _ = try? await captureService.stopRecording()
        }
        recordingWantsPhotoLibrarySave = false
    }

    @discardableResult
    private func stopRecording(
        restorePreviewSettings: Bool = false,
        deferPhotoLibrarySave: Bool = false
    ) -> Task<Void, Never> {
        if let recordingFinalizeTask { return recordingFinalizeTask }
        let stopRequestedAt = Self.currentHostTimeSeconds
        CameraDiagnostics.shared.record("recording_stop_requested", fields: ["mode": settings.mode.rawValue])
        let recordingMode = settings.mode
        let recordingUsesMultiCam = settings.usesMultiCamSession
        let recordingUsesScreenCapture = self.recordingUsesScreenCapture
        let permitsAutomaticDenoiseCopy = SingleCameraVideoSavePolicy.permitsAutomaticDenoiseCopy(
            mode: recordingMode, isSingleSensorCreator: settings.isSingleSensorCreator)
        let multiCamHorizonRequested = recordingUsesMultiCam && settings.horizonLockMode.isEnabled
        recordingEpoch &+= 1
        let commonEpoch = recordingEpoch
        isBusy = true
        setCaptureReliabilityState("finalizing", mode: recordingMode)
        let colorEffectSnapshot = recordingLUTSnapshot ?? currentLUTSelectionSnapshot()
        let regionalLUTSnapshot = recordingRegionalLUTSnapshot
        recordingLUTSnapshot = nil
        let outputStoragePolicySnapshot = recordingOutputStoragePolicySnapshot
            ?? settings.outputStoragePolicy
        recordingOutputStoragePolicySnapshot = nil
        let rideHUDStyleSnapshot = recordingRideHUDStyleSnapshot
        recordingRideHUDStyleSnapshot = nil
        let rideHUDLayoutSnapshot = recordingRideHUDLayoutSnapshot ?? .current()
        recordingRideHUDLayoutSnapshot = nil
        let rideMeasurementSnapshot = recordingRideMeasurementSnapshot ?? .resolved()
        recordingRideMeasurementSnapshot = nil
        let rideHUDDerivedOutputSnapshot = recordingRideHUDDerivedOutputSnapshot
        recordingRideHUDDerivedOutputSnapshot = nil
        if isRecordingRideTelemetry {
            let metrics = rideTelemetryReducer.finishRecording(at: Date())
            rideTelemetry = rideTelemetry?.applyingRecordingMetrics(metrics)
            if !recordingUsesScreenCapture, let rideTelemetry, rideLocation != nil {
                recordingRideTelemetryTimeline.append(.init(
                    hostTimeSeconds: Self.currentHostTimeSeconds, state: rideTelemetry))
            }
        }
        let rideTelemetryTimelineSnapshot = recordingRideTelemetryTimeline
        recordingRideTelemetryTimeline = RideTelemetryTimeline()
        isRecordingRideTelemetry = false
        let dualAspectConfigurationSnapshot = recordingDualAspectConfiguration
        let dualPreviewConfigurationSnapshot = recordingDualPreviewConfiguration
        let compositionSessionSnapshot = recordingCompositionSession
        compositionSessionSnapshot?.finishHUDUpdates()
        recordingCompositionSession = nil
        let dualAspectRotationTimelineSnapshot = recordingDualAspectRotationTimelineSnapshot()
        let captureCommonEpoch = recordingCommonEpoch ?? commonEpoch
        let usesIndependentDualAspect = recordingMode == .dualAspect
            && dualAspectConfigurationSnapshot?.lensConfiguration.usesIndependentLenses == true
        let metadataSnapshot = recordingMetadataSnapshot
        recordingMetadataSnapshot = nil
        dualResourceMonitorTask?.cancel()
        dualResourceMonitorTask = nil
        stopRecordingTimer()
        let recordingDurationAtStop = recordingDuration
        let wantsPhotoLibrarySave = recordingWantsPhotoLibrarySave
        let shouldSaveToPhotos = wantsPhotoLibrarySave && !deferPhotoLibrarySave
        let thermalState = ProcessInfo.processInfo.thermalState
        let sessionGeneration = CaptureGeneration(
            rawValue: UInt64(max(0, lifecycleGeneration))
        )
        let prioritizeDurableSave = deferPhotoLibrarySave || thermalState == .critical
        CameraDiagnostics.shared.record("recording_finalize_priority_selected", fields: [
            "defer_photo_library_save": String(deferPhotoLibrarySave),
            "thermal_state": Self.thermalStateName(thermalState),
            "prioritize_durable_save": String(prioritizeDurableSave)
        ])
        let task = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            defer {
                if isLifecycleActive {
                    endRecordingFinalizationBackgroundTask()
                }
            }
            var soakReason = "recording_stopped"
            var soakResult = "pass"
            var soakFields: [String: String] = [
                "mode": settings.mode.rawValue,
                "recording_elapsed_seconds": String(format: "%.1f", recordingDurationAtStop)
            ]
            var stagingFiles = Set<URL>()
            var stagingDirectories = Set<URL>()
            var canDeleteStaging = true
            var deferredAspectCrop = false
            var backendRecordingStopped = false
            var retryPendingOutputsAfterFinalization = false
            do {
                var result: CaptureResult
                if recordingUsesScreenCapture {
                    // PIPSC1015A: the live screen already contains PIP/HUD/LUT.
                    // Save one system movie; no native sensor take or effect plan.
                    backendRecordingStopped = true
                    canDeleteStaging = false
                    result = try await multiCameraScreenRecording.finish(
                        saveToPhotos: wantsPhotoLibrarySave, metadataSnapshot: metadataSnapshot)
                } else if wantsPhotoLibrarySave {
                    let originals: [URL]
                    let directory: URL
                    var audioPlan: DualCaptureAudioRenderPlan?
                    var correctedVideoURLs: [URL]?
                    var correctedVideoOffsetsFromCommonStart: [Double]?
                    var correctionFailureReason: String?
                    var commonStartSeconds = 0.0
                    var realtimeCompositionURL: URL?
                    var compositionVideoBitRate: Int?
                    var realtimeCompositionHostStartSeconds: Double?
                    var captureFields: [String: String] = [:]
                    if usesIndependentDualAspect {
                        let take = try await dualAspectLensService.stopRecording(deferPostProcessing: true)
                        backendRecordingStopped = true
                        originals = [take.backVideoURL, take.frontVideoURL]
                        directory = take.frontVideoURL.deletingLastPathComponent()
                        audioPlan = take.audioRenderPlan
                        commonStartSeconds = take.manifest.commonStartSeconds
                    } else if recordingUsesMultiCam {
                        let take = try await multiCamService.stopRecording(
                            validateReadback: requestedReliabilitySoakProfile != nil
                                || captureReliabilityReadbackRequested
                        )
                        backendRecordingStopped = true
                        originals = [take.backVideoURL, take.frontVideoURL]
                        directory = take.frontVideoURL.deletingLastPathComponent()
                        audioPlan = take.audioRenderPlan
                        commonStartSeconds = take.manifest.commonStartSeconds
                        realtimeCompositionURL = take.realtimePiPVideoURL
                        compositionVideoBitRate = take.compositionVideoBitRate
                        realtimeCompositionHostStartSeconds = take.realtimePiPHostStartSeconds
                        captureFields["realtimeComposition"] = realtimeCompositionURL == nil ? "deferred" : "completed"
                        captureFields["realtimeCompositionFallbackReason"] = take.realtimePiPFailure ?? ""
                        if ProcessInfo.processInfo.arguments.contains(
                            "-ShotGuideUITestPerformanceMultiCamHorizon"
                        ) {
                            captureFields["multicamSyncManifestPath"] = directory
                                .appendingPathComponent("sync.json").path
                            captureFields["backHorizonVideoURL"] = take.backHorizonVideoURL?.path ?? ""
                            captureFields["frontHorizonVideoURL"] = take.frontHorizonVideoURL?.path ?? ""
                            captureFields["backHorizonStartOffsetSeconds"] = take.horizonTimelineOffsetsFromCommonStart[.back]
                                .map { String($0) } ?? "unavailable"
                            captureFields["frontHorizonStartOffsetSeconds"] = take.horizonTimelineOffsetsFromCommonStart[.front]
                                .map { String($0) } ?? "unavailable"
                            captureFields["horizonOutputErrors"] = take.horizonOutputErrors
                                .sorted { $0.key < $1.key }
                                .map { "\($0.key):\($0.value)" }
                                .joined(separator: "|")
                        }
                        if multiCamHorizonRequested {
                            let offsets = take.horizonTimelineOffsetsFromCommonStart
                            if let back = take.backHorizonVideoURL, let front = take.frontHorizonVideoURL,
                               let backOffset = offsets[.back], let frontOffset = offsets[.front],
                               take.horizonOutputErrors.isEmpty {
                                correctedVideoURLs = [back, front]
                                correctedVideoOffsetsFromCommonStart = [backOffset, frontOffset]
                            } else {
                                let failures = take.horizonOutputErrors.sorted(by: { $0.key < $1.key })
                                    .map { "\($0.key): \($0.value)" }.joined(separator: "; ")
                                let reason = failures.isEmpty
                                    ? "Horizon copy is incomplete; original sensor recordings are preserved."
                                    : failures
                                correctionFailureReason = reason
                                publishDiagnosticsStatus(reason)
                            }
                        }
                        refreshResourceHealth()
                        if requestedReliabilitySoakProfile != nil {
                            let applied = await multiCamService.currentVideoConfiguration()
                            soakFields.merge(try reliabilitySoakReadbackFields(take: take, applied: applied)) {
                                _, new in new
                            }
                            soakFields["staging_preserved"] = "true"
                            soakFields["processing_state"] = "waiting_for_device_idle"
                        }
                    } else {
                        let native = try await captureService.stopRecording(deferPostProcessing: true)
                        backendRecordingStopped = true
                        guard let source = native.fileURL else {
                            throw CaptureError.saveFailed("녹화 원본 파일이 없습니다.")
                        }
                        let staged = try stageSingleVideoForDeferredSave(source, moveSource: true)
                        directory = staged.directory
                        captureFields = native.metadata
                        if let message = native.metadata["cinematicHorizonError"] {
                            publishDiagnosticsStatus("Cinematic original preserved. Horizon copy failed: " + message)
                            correctionFailureReason = message
                        }
                        originals = [staged.url]
                        if native.mode == .cinematic, let derivative = native.pairedVideoURL {
                            let destination = staged.directory.appendingPathComponent("cinematic-horizon.mov")
                            do {
                                try FileManager.default.moveItem(at: derivative, to: destination)
                                correctedVideoURLs = [destination]
                                if AirPodsTrackRecorder.shared.isActive {
                                    if let offset = await captureService.recordingCorrectedAudioOffset() {
                                        correctedVideoOffsetsFromCommonStart = [offset]
                                    } else {
                                        correctionFailureReason = "Cinematic corrected audio/video clock is unavailable; original preserved."
                                    }
                                }
                            } catch {
                                captureFields["cinematicHorizonError"] = error.localizedDescription
                                correctionFailureReason = error.localizedDescription
                                CameraDiagnostics.shared.record(error: error, event: "cinematic_horizon_staging_failed")
                            }
                        }
                    }
                    stagingDirectories.insert(directory)
                    canDeleteStaging = false
                    let sharedPlan: PendingDualAspectProcessingPlan?
                    if recordingMode == .dualAspect, !usesIndependentDualAspect,
                       let configuration = dualAspectConfigurationSnapshot {
                        sharedPlan = PendingDualAspectProcessingPlan(
                            sourceURL: originals[0], configuration: configuration,
                            rotationTimeline: dualAspectRotationTimelineSnapshot,
                            commonEpoch: captureCommonEpoch,
                            appliedConfiguration: recordingDualAspectAppliedConfiguration,
                            lutIdentifier: colorEffectSnapshot.item?.id,
                            lutIntensity: colorEffectSnapshot.intensity,
                            outputStoragePolicy: outputStoragePolicySnapshot
                        )
                    } else {
                        sharedPlan = nil
                    }
                    let hud: DeferredCaptureHUD?
                    if rideHUDDerivedOutputSnapshot == .synchronizedHUD,
                       let style = rideHUDStyleSnapshot,
                       rideTelemetryTimelineSnapshot.hasPresentation {
                        hud = DeferredCaptureHUD(
                            style: style, measurementSystem: rideMeasurementSnapshot,
                            timeline: rideTelemetryTimelineSnapshot,
                            commonStartSeconds: commonStartSeconds,
                            layout: rideHUDLayoutSnapshot
                        )
                    } else { hud = nil }
                    let job = DeferredCaptureJob(
                        directory: directory, originalVideoURLs: originals,
                        correctedVideoURLs: correctedVideoURLs,
                        correctedVideoOffsetsFromCommonStart: correctedVideoOffsetsFromCommonStart,
                        correctionFailureReason: correctionFailureReason,
                        metadataSnapshot: metadataSnapshot,
                        airPodsAudioPlan: await finishAirPodsRecording(),
                        audioPlan: audioPlan,
                        lutCube: colorEffectSnapshot.item?.cube,
                        lutIntensity: colorEffectSnapshot.intensity,
                        softwareApertureFNumber: activeSoftwareApertureFNumber,
                        storagePolicy: colorEffectSnapshot.originalPublicationIntent(regionalHasEffect: regionalLUTSnapshot?.hasEffect == true) == false
                            ? .processedOnly : (recordingMode == .cinematic ? .originalAndProcessed : outputStoragePolicySnapshot),
                        publishOriginalToPhotos: colorEffectSnapshot.originalPublicationIntent(
                            regionalHasEffect: regionalLUTSnapshot?.hasEffect == true),
                        regionalLUT: regionalLUTSnapshot,
                        completesCompositionInForeground: recordingMode == .creator,
                        backgroundCompositionEnabled: compositionSessionSnapshot?.backgroundEnabled ?? settings.backgroundCompositionEnabled,
                        pipLayoutTimeline: compositionSessionSnapshot?.samples(commonStartSeconds: commonStartSeconds) ?? [],
                        realtimeCompositionURL: realtimeCompositionURL,
                        compositionVideoBitRate: compositionVideoBitRate,
                        realtimeCompositionHostStartSeconds: realtimeCompositionHostStartSeconds,
                        pipConfiguration: dualPreviewConfigurationSnapshot?.mode == .pictureInPicture
                            ? dualPreviewConfigurationSnapshot : nil,
                        hud: hud,
                        denoise: permitsAutomaticDenoiseCopy && !recordingUsesMultiCam
                            && recordingMode != .dualAspect && recordingMode != .timeLapse && recordingMode != .cinematic
                            && !(recordingMode == .video && recordingEffectiveEnhancedMicrophone),
                        dualAspectPlan: sharedPlan,
                        lutBackgroundOnly: regionalLUTSnapshot != nil,
                        independentDualAspectConfiguration: usesIndependentDualAspect
                            ? dualAspectConfigurationSnapshot : nil,
                        independentDualAspectSourcesAreNative: usesIndependentDualAspect,
                        slowMotion: recordingMode == .slowMotion,
                        timeLapse: recordingMode == .timeLapse
                    )
                    try await DeferredCaptureProcessing.shared.enqueue(job)
                    // CRTSAV1005: log the concrete take plan, without changing
                    // selected effects or rewriting an existing queue journal.
                    CameraDiagnostics.shared.record("single_video_save_plan", fields: [
                        "mode": recordingMode.rawValue,
                        "single_creator": String(recordingMode == .creator && !recordingUsesMultiCam),
                        "automatic_denoise_copy": String(job.denoise),
                        "lut_effect": String(colorEffectSnapshot.item?.isIdentity == false),
                        "regional_lut_effect": String(regionalLUTSnapshot?.hasEffect == true),
                        "software_aperture": String(job.softwareApertureFNumber != nil),
                        "hud_composition": String(job.hud != nil),
                        "pip_composition": String(job.pipConfiguration != nil),
                        "airpods_audio": String(job.airPodsAudioPlan != nil),
                        "job_id": job.id.uuidString
                    ])
                    CaptureIdleScheduler.schedule()
                    captureFields["processingState"] = "processing_lut"
                    captureFields["processingJobID"] = job.id.uuidString
                    captureFields["compositionRequested"] = String(job.pipConfiguration != nil)
                    captureFields["backgroundCompositionEnabled"] = String(job.backgroundCompositionEnabled)
                    // RTPIPH1006: a live-composited movie only needs its Photos
                    // transaction; do not announce another background encode.
                    if job.realtimeCompositionURL != nil {
                        publishDiagnosticsStatus("PIP and HUD recording finished. Saving to Photos.")
                    } else if job.pipConfiguration != nil {
                        let mapPreparationNeeded = job.hud?.requiresMapSnapshots == true && job.realtimeCompositionURL == nil
                        publishDiagnosticsStatus(job.backgroundCompositionEnabled
                            ? (mapPreparationNeeded
                                ? ("Preparing maps for background PIP and HUD composition. Keep the app open until preparation finishes; view progress in the processing queue.")
                                : ("Composing PIP and HUD in the background. View progress in the processing queue."))
                            : ("Composing PIP and HUD. Keep the app open; progress is shown in the processing queue."))
                    }
                    captureFields["photoLibraryVideoIdentifiers"] = ""
                    captureFields["nativeOriginalPreserved"] = "true"
                    captureFields["frontVideoURL"] = originals.count > 1 ? originals[1].path : ""
                    captureFields["backVideoURL"] = originals[0].path
                    // The deferred path hands the Dual Aspect panes to the
                    // background processor, so neither inline branch below runs
                    // and the readback reported no roles at all
                    // (dualAspectRoleCount read 0 while the panes were in fact
                    // produced). Mirror the inline paths' contract here, but
                    // only when a Dual Aspect plan was actually enqueued.
                    if recordingMode == .dualAspect,
                       sharedPlan != nil || usesIndependentDualAspect {
                        captureFields["dualAspectResultRoles"] = "vertical,horizontal"
                    }
                    result = CaptureResult(
                        kind: .video,
                        mode: recordingMode, capturedAt: metadataSnapshot?.capturedAt ?? Date(),
                        metadata: captureFields,
                        savedToPhotos: false
                    )
                } else if recordingMode == .dualAspect, usesIndependentDualAspect {
                    let take = try await dualAspectLensService.stopRecording()
                    backendRecordingStopped = true
                    stagingDirectories.insert(take.frontVideoURL.deletingLastPathComponent())
                    var verticalURL = take.frontVideoURL
                    var horizontalURL = take.backVideoURL
                    let manifestURL = take.frontVideoURL.deletingLastPathComponent()
                        .appendingPathComponent("sync.json")
                    guard let captureConfiguration = dualAspectConfigurationSnapshot else {
                        throw CaptureError.captureFailed("Dual Aspect 녹화 설정 snapshot이 없습니다.")
                    }
                    let lensConfiguration = captureConfiguration.lensConfiguration
                    let appliedReadback = take.manifest.appliedConfiguration
                    let cropped = try await dualAspectProcessor.process(
                        verticalSourceURL: take.frontVideoURL,
                        horizontalSourceURL: take.backVideoURL,
                        verticalResolution: appliedReadback?.appliedVerticalResolution ?? captureConfiguration.verticalResolution,
                        horizontalResolution: appliedReadback?.appliedHorizontalResolution ?? captureConfiguration.horizontalResolution,
                        verticalCenter: captureConfiguration.verticalCenter.point,
                        horizontalCenter: captureConfiguration.horizontalCenter.point,
                        metadataSnapshot: metadataSnapshot
                    )
                    verticalURL = cropped.vertical.fileURL
                    horizontalURL = cropped.horizontal.fileURL
                    stagingFiles.formUnion([verticalURL, horizontalURL])
                    var metadata: [String: String] = [
                        "vertical9x16URL": verticalURL.path,
                        "horizontal16x9URL": horizontalURL.path,
                        "dualAspectManifestURL": manifestURL.path,
                        "verticalLensID": lensConfiguration.verticalLensID ?? "",
                        "horizontalLensID": lensConfiguration.horizontalLensID ?? "",
                        "dualAspectSourcePolicy": lensConfiguration.sourcePolicy.rawValue,
                        "dualAspectCommonEpoch": String(take.manifest.commonEpoch ?? captureCommonEpoch),
                        "dualAspectResultRoles": "vertical,horizontal",
                        "independentLensGraph": "true",
                        "guideComposited": "false"
                    ]
                    if let appliedReadback {
                        metadata["dualAspectAppliedReadback"] = appliedReadback.readbackValue
                        metadata["dualAspectFallbackReasons"] = appliedReadback.fallbackReasons.joined(separator: ";")
                    }
                    if let item = colorEffectSnapshot.item {
                        do {
                            let verticalSourceURL = verticalURL
                            let horizontalSourceURL = horizontalURL
                            async let vertical = lutVideoProcessor.process(
                                sourceURL: verticalSourceURL,
                                item: item,
                                intensity: colorEffectSnapshot.intensity,
                                metadataSnapshot: metadataSnapshot?.addingMediaFields([
                                    "cameraRole": "vertical"
                                ])
                            )
                            async let horizontal = lutVideoProcessor.process(
                                sourceURL: horizontalSourceURL,
                                item: item,
                                intensity: colorEffectSnapshot.intensity,
                                metadataSnapshot: metadataSnapshot?.addingMediaFields([
                                    "cameraRole": "horizontal"
                                ])
                            )
                            let derivatives = try await (vertical, horizontal)
                            stagingFiles.formUnion([
                                derivatives.0.derivativeURL,
                                derivatives.1.derivativeURL
                            ])
                            verticalURL = derivatives.0.derivativeURL
                            horizontalURL = derivatives.1.derivativeURL
                            metadata["vertical9x16URL"] = verticalURL.path
                            metadata["horizontal16x9URL"] = horizontalURL.path
                            metadata["lutIdentifier"] = item.id
                            metadata["lutIntensity"] = String(colorEffectSnapshot.intensity)
                        } catch {
                            CameraDiagnostics.shared.record(
                                error: error,
                                event: "dual_aspect_independent_lut_failed"
                            )
                            canDeleteStaging = false
                            throw error
                        }
                    }
                    let audioRenderPlan = take.audioRenderPlan
                    let audioRender = await makeDualCaptureAudioOutputs(
                        plan: audioRenderPlan,
                        metadataSnapshot: metadataSnapshot
                    )
                    var audioOutputFailures = audioRender.failures
                    let expectedUnusedAudioCompanionCount = audioRenderPlan.unusedRouteSources.count
                    if audioRender.unusedCompanionsByRouteID.count
                        != expectedUnusedAudioCompanionCount {
                        audioOutputFailures["unusedOutputCount"] = "expected_\(expectedUnusedAudioCompanionCount)_actual_\(audioRender.unusedCompanionsByRouteID.count)"
                    }
                    if take.manifest.recordingConfiguration?.audio.savePerRouteWAV == true,
                       audioRenderPlan.exportedWAVURLs.count != audioRenderPlan.deliveredRouteIDs.count {
                        audioOutputFailures["wavOutputCount"] = "expected_\(audioRenderPlan.deliveredRouteIDs.count)_actual_\(audioRenderPlan.exportedWAVURLs.count)"
                    }
                    if !audioOutputFailures.isEmpty { canDeleteStaging = false }
                    let audioOutputManifest = makeDualCaptureAudioOutputManifest(
                        plan: audioRenderPlan,
                        render: DualCaptureAudioRenderResult(
                            unusedCompanionsByRouteID: audioRender.unusedCompanionsByRouteID,
                            finalMixRouteIDs: audioRender.finalMixRouteIDs,
                            finalMixMovieURL: audioRender.finalMixMovieURL,
                            failures: audioOutputFailures
                        )
                    )
                    let finalManifest = DualCaptureSyncManifest(
                        commonStartSeconds: take.manifest.commonStartSeconds,
                        frontFirstSampleSeconds: take.manifest.frontFirstSampleSeconds,
                        backFirstSampleSeconds: take.manifest.backFirstSampleSeconds,
                        audioFirstSampleSeconds: take.manifest.audioFirstSampleSeconds,
                        frontFrameCount: take.manifest.frontFrameCount,
                        backFrameCount: take.manifest.backFrameCount,
                        audioSampleCount: take.manifest.audioSampleCount,
                        frontVideoURL: verticalURL,
                        backVideoURL: horizontalURL,
                        audioURL: take.manifest.audioURL,
                        audioStems: take.manifest.audioStems,
                        recordingConfiguration: take.manifest.recordingConfiguration,
                        audioRoutingPlan: take.manifest.audioRoutingPlan,
                        audioOutputs: audioOutputManifest,
                        commonEpoch: take.manifest.commonEpoch ?? captureCommonEpoch,
                        sourcePolicy: take.manifest.sourcePolicy ?? lensConfiguration.sourcePolicy,
                        resultRoles: take.manifest.resultRoles ?? ["vertical", "horizontal"],
                        appliedConfiguration: take.manifest.appliedConfiguration
                    )
                    do {
                        try CameraPrivacySanitizer.sanitizedJSONData(finalManifest).write(
                            to: manifestURL,
                            options: .atomic
                        )
                    } catch {
                        audioOutputFailures["manifest"] = String(describing: error)
                        canDeleteStaging = false
                        CameraDiagnostics.shared.record(
                            error: error,
                            event: "dual_aspect_audio_output_manifest_write_failed"
                        )
                    }
                    let routingPlan = take.manifest.audioRoutingPlan
                    metadata["audioRoutingMode"] = routingPlan?.mode.rawValue ?? "unavailable"
                    metadata["audioRoutingFallbackReason"] = routingPlan?.fallbackReason?.rawValue ?? "none"
                    metadata["audioAvailableRouteIDs"] = routingPlan?.availableRoutes
                        .map(\.id).joined(separator: ",") ?? ""
                    metadata["verticalAudioRouteID"] = routingPlan?.verticalRouteID ?? ""
                    metadata["horizontalAudioRouteID"] = routingPlan?.horizontalRouteID ?? ""
                    metadata["unusedAudioRouteIDs"] = routingPlan?.unusedRouteIDs
                        .joined(separator: ",") ?? ""
                    metadata["unusedAudioCompanionURLs"] = audioRender
                        .unusedCompanionsByRouteID.keys.sorted().compactMap {
                            audioRender.unusedCompanionsByRouteID[$0]?.movieURL.path
                        }.joined(separator: ";")
                    metadata["finalMixAudioURL"] = audioRender.finalMixMovieURL?.path ?? ""
                    metadata["finalMixRouteIDs"] = audioRender.finalMixRouteIDs.joined(separator: ",")
                    metadata["routeWAVURLs"] = audioRenderPlan.exportedWAVURLs.keys.sorted().compactMap {
                        audioRenderPlan.exportedWAVURLs[$0]?.path
                    }.joined(separator: ";")
                    metadata["audioOutputFailures"] = audioOutputFailures.keys.sorted().map {
                        "\($0)=\(audioOutputFailures[$0] ?? "unknown")"
                    }.joined(separator: ";")
                    let processedVideoURLs = Self.videoOutputURLs(
                        processed: [verticalURL, horizontalURL],
                        processingOriginals: [],
                        storagePolicy: .processedOnly
                    )
                    let photoLibraryVideoURLs = Self.videoOutputURLs(
                        processed: processedVideoURLs,
                        processingOriginals: [take.frontVideoURL, take.backVideoURL],
                        storagePolicy: outputStoragePolicySnapshot
                    )
                    let processingOriginalAssetCount = photoLibraryVideoURLs.count
                        - processedVideoURLs.count
                    metadata["outputStoragePolicy"] = outputStoragePolicySnapshot.rawValue
                    metadata["processingOriginalAssetCount"] = String(processingOriginalAssetCount)
                    metadata["nativeOriginalPreserved"] = String(processingOriginalAssetCount > 0)
                    var photoLibrarySaveComplete = false
                    if wantsPhotoLibrarySave {
                        let saveSummary = await saveDualCaptureArtifacts(
                            videoURLs: photoLibraryVideoURLs + audioRender.videoURLs,
                            audioURLs: Array(audioRenderPlan.exportedWAVURLs.values),
                            directory: take.frontVideoURL.deletingLastPathComponent(),
                            metadataSnapshot: metadataSnapshot,
                            pendingAudioRenderPlan: audioOutputFailures.isEmpty
                                ? nil
                                : audioRenderPlan,
                            failures: audioOutputFailures,
                            deferUntilForeground: deferPhotoLibrarySave
                        )
                        photoLibrarySaveComplete = saveSummary.isComplete
                        canDeleteStaging = canDeleteStaging && saveSummary.isComplete
                        metadata["photoLibraryAudioIdentifiers"] = saveSummary.audioIdentifiers
                            .joined(separator: ";")
                        metadata["photoLibraryVideoIdentifiers"] = saveSummary.videoIdentifiers
                            .joined(separator: ";")
                        metadata["photoLibraryArtifactFailures"] = saveSummary.failures.keys.sorted().map {
                            "\($0)=\(saveSummary.failures[$0] ?? "unknown")"
                        }.joined(separator: ";")
                        if !saveSummary.isComplete {
                            metadata["photoLibrarySaveDeferred"] = "foreground"
                        }
                    }
                    result = CaptureResult(
                        kind: .video,
                        fileURL: verticalURL,
                        pairedVideoURL: horizontalURL,
                        mode: .dualAspect,
                        capturedAt: metadataSnapshot?.capturedAt ?? Date(),
                        metadata: metadata,
                        savedToPhotos: shouldSaveToPhotos
                            && photoLibrarySaveComplete
                            && audioOutputFailures.isEmpty
                    )
                } else if settings.usesMultiCamSession {
                    let take = try await multiCamService.stopRecording(
                        validateReadback: requestedReliabilitySoakProfile != nil
                            || captureReliabilityReadbackRequested
                    )
                    backendRecordingStopped = true
                    CameraDiagnostics.shared.recordRuntimeCaptureMetrics(
                        hardwareCost: nil,
                        systemPressureCost: nil,
                        droppedFrameCount: take.readback?.droppedFrames ?? 0,
                        writerBackPressureCount: Int(
                            ((take.readback?.encoderBackPressure ?? 0) * 1_000).rounded()
                        )
                    )
                    refreshResourceHealth()
                    let takeDirectory = take.frontVideoURL.deletingLastPathComponent()
                    stagingDirectories.insert(takeDirectory)
                    let appliedConfiguration = await multiCamService.currentVideoConfiguration()
                    if requestedReliabilitySoakProfile != nil {
                        soakFields.merge(
                            try reliabilitySoakReadbackFields(
                                take: take,
                                applied: appliedConfiguration
                            )
                        ) { _, new in new }
                    }
                    var preferredURL = take.backVideoURL
                    var pairedURL = take.frontVideoURL
                    var rideHUDDerivedURL: URL?
                    let takeOutputStoragePolicy = take.manifest.recordingConfiguration?.storagePolicy
                        ?? outputStoragePolicySnapshot
                    var metadata: [String: String] = [
                        "frontVideoURL": take.frontVideoURL.path,
                        "backVideoURL": take.backVideoURL.path,
                        "audioURL": take.audioURL?.path ?? "",
                        "audioStemURLs": take.audioStemURLs.map(\.path).joined(separator: ";"),
                        "syncManifestURL": takeDirectory.appendingPathComponent("sync.json").path,
                        "guideComposited": "false",
                        "outputStoragePolicy": takeOutputStoragePolicy.rawValue
                    ]
                    if let backReadback = take.readback?.back {
                        metadata["recordingFileExtension"] = take.backVideoURL.pathExtension.lowercased()
                        metadata["recordingTrackReadback"] = "valid"
                        metadata["recordingVideoDecode"] = String(backReadback.videoDecode)
                        metadata["recordingEncodedWidth"] = String(backReadback.encodedWidth)
                        metadata["recordingEncodedHeight"] = String(backReadback.encodedHeight)
                        metadata["recordingNominalFrameRate"] = String(backReadback.nominalFrameRate)
                        metadata["recordingMeasuredFrameRate"] = String(
                            format: "%.3f",
                            backReadback.measuredFrameRate
                        )
                        metadata["recordingDurationSeconds"] = String(
                            format: "%.6f",
                            backReadback.durationSeconds
                        )
                        metadata["recordingVideoSampleCount"] = String(backReadback.videoSampleCount)
                        metadata["recordingAudioSampleCount"] = String(backReadback.audioSampleCount)
                        metadata["recordingAudioTrackCount"] = String(backReadback.audioTrackCount)
                        metadata["recordingVideoEndPTS"] = String(
                            format: "%.6f",
                            backReadback.videoEndSeconds
                        )
                    }
                    if let appliedConfiguration {
                        metadata["appliedResolution"] = appliedConfiguration.applied.resolution.rawValue
                        metadata["appliedFrameRate"] = String(appliedConfiguration.applied.frameRate)
                        metadata["frontAppliedResolution"] = appliedConfiguration.applied.resolution(for: .front).rawValue
                        metadata["frontAppliedFrameRate"] = String(appliedConfiguration.applied.frameRate(for: .front))
                        metadata["frontAppliedFormatID"] = appliedConfiguration.frontFormatID ?? "unknown"
                        metadata["backAppliedResolution"] = appliedConfiguration.applied.resolution(for: .back).rawValue
                        metadata["backAppliedFrameRate"] = String(appliedConfiguration.applied.frameRate(for: .back))
                        metadata["backAppliedFormatID"] = appliedConfiguration.backFormatID ?? "unknown"
                        metadata["formatFallbackReasons"] = appliedConfiguration.fallbackReasons.joined(separator: ",")
                        metadata["appliedCodec"] = appliedConfiguration.applied.codec.rawValue
                        metadata["hdrApplied"] = String(appliedConfiguration.applied.hdrEnabled)
                    }

                    if prioritizeDurableSave {
                        metadata["postProcessingDeferred"] = "thermal_or_background"
                    } else if let item = colorEffectSnapshot.item {
                        do {
                            async let front = lutVideoProcessor.process(
                                sourceURL: take.frontVideoURL,
                                item: item,
                                intensity: colorEffectSnapshot.intensity,
                                metadataSnapshot: metadataSnapshot?.addingMediaFields([
                                    "cameraRole": "front"
                                ])
                            )
                            async let back = lutVideoProcessor.process(
                                sourceURL: take.backVideoURL,
                                item: item,
                                intensity: colorEffectSnapshot.intensity,
                                metadataSnapshot: metadataSnapshot?.addingMediaFields([
                                    "cameraRole": "back"
                                ])
                            )
                            let derivatives = try await (front, back)
                            stagingFiles.formUnion([
                                derivatives.0.derivativeURL,
                                derivatives.1.derivativeURL
                            ])
                            preferredURL = derivatives.1.derivativeURL
                            pairedURL = derivatives.0.derivativeURL
                            metadata["frontLUTVideoURL"] = derivatives.0.derivativeURL.path
                            metadata["backLUTVideoURL"] = derivatives.1.derivativeURL.path
                            metadata["lutIdentifier"] = item.id
                            metadata["lutIntensity"] = String(colorEffectSnapshot.intensity)
                        } catch {
                            CameraDiagnostics.shared.record(
                                error: error,
                                event: "multicam_lut_derivative_failed"
                            )
                            canDeleteStaging = false
                            throw error
                        }
                    }

                    if !prioritizeDurableSave,
                       rideHUDDerivedOutputSnapshot == .synchronizedHUD,
                       let rideHUDStyleSnapshot,
                       rideTelemetryTimelineSnapshot.hasPresentation {
                        do {
                            let layout = RideHUDVideoLayout.current()
                            let mapDirectory = FileManager.default.temporaryDirectory
                                .appendingPathComponent("RideHUDMap-\(UUID().uuidString)", isDirectory: true)
                            defer { try? FileManager.default.removeItem(at: mapDirectory) }
                            var mapSnapshots: RideHUDMapSnapshotProvider.Snapshots?
                            if rideHUDStyleSnapshot == .dashboard,
                               !rideTelemetryTimelineSnapshot.samples.isEmpty,
                               let size = try await RideHUDVideoProcessor.mapSnapshotSize(
                                   sourceURL: preferredURL, layout: layout
                               ) {
                                let duration = try await AVURLAsset(url: preferredURL).load(.duration)
                                mapSnapshots = try await RideHUDMapSnapshotProvider.build(
                                    timeline: rideTelemetryTimelineSnapshot,
                                    commonStartSeconds: take.manifest.commonStartSeconds,
                                    duration: duration.seconds, size: size, cacheDirectory: mapDirectory,
                                    placement: layout.dashboardLayout?.mapPlacement(snapshotSize: size) ?? .bottom,
                                    orientation: layout.dashboardLayout?.mapOrientation ?? .northUp,
                                    backgroundEnabled: layout.dashboardLayout?.mapBackgroundEnabled ?? true
                                )
                            }
                            let derivative = try await rideHUDVideoProcessor.process(
                                sourceURL: preferredURL,
                                style: rideHUDStyleSnapshot,
                                measurementSystem: .resolved(),
                                timeline: rideTelemetryTimelineSnapshot,
                                commonStartSeconds: take.manifest.commonStartSeconds,
                                layout: layout,
                                mapSnapshots: mapSnapshots,
                                metadataSnapshot: metadataSnapshot
                            )
                            rideHUDDerivedURL = derivative.fileURL
                            stagingFiles.insert(derivative.fileURL)
                            metadata["rideHUDStyle"] = rideHUDStyleSnapshot.rawValue
                            metadata["rideHUDDerivedURL"] = derivative.fileURL.path
                            metadata["rideHUDTelemetrySampleCount"] = String(
                                rideTelemetryTimelineSnapshot.samples.count
                            )
                            metadata["rideHUDCommonStartSeconds"] = String(
                                take.manifest.commonStartSeconds
                            )
                        } catch {
                            metadata["rideHUDDerivedFailure"] = String(describing: error)
                            CameraDiagnostics.shared.record(
                                error: error,
                                event: "ride_hud_derivative_failed"
                            )
                        }
                    } else if rideHUDDerivedOutputSnapshot == .synchronizedHUD,
                              prioritizeDurableSave {
                        metadata["rideHUDDerivedDeferred"] = "thermal_or_background"
                    }

                    let processedVideoURLs = Self.videoOutputURLs(
                        processed: [preferredURL, pairedURL],
                        processingOriginals: [],
                        storagePolicy: .processedOnly
                    )
                    let primaryVideoURLs: [URL]
                    if let rideHUDDerivedURL {
                        primaryVideoURLs = Self.videoOutputURLs(
                            processed: [rideHUDDerivedURL, take.backVideoURL, take.frontVideoURL],
                            processingOriginals: [],
                            storagePolicy: .processedOnly
                        )
                    } else {
                        primaryVideoURLs = Self.videoOutputURLs(
                            processed: processedVideoURLs,
                            processingOriginals: [take.backVideoURL, take.frontVideoURL],
                            storagePolicy: takeOutputStoragePolicy
                        )
                    }
                    let processingOriginalAssetCount = rideHUDDerivedURL == nil
                        ? primaryVideoURLs.count - processedVideoURLs.count
                        : 2
                    metadata["processingOriginalAssetCount"] = String(processingOriginalAssetCount)
                    metadata["nativeOriginalPreserved"] = String(processingOriginalAssetCount > 0)
                    metadata["rideHUDDerivedAssetCount"] = rideHUDDerivedURL == nil ? "0" : "1"

                    let audioRenderPlan = take.audioRenderPlan
                    let deferAudioOutputs = Self.shouldDeferMultiCamAudioOutputs(
                        recordingMode: recordingMode,
                        wantsPhotoLibrarySave: wantsPhotoLibrarySave,
                        prioritizesDurableSave: prioritizeDurableSave,
                        usesPictureInPicture: dualPreviewConfigurationSnapshot?.mode
                            == .pictureInPicture,
                        reliabilitySoakRequested: requestedReliabilitySoakProfile != nil,
                        deliveredAudioRouteCount: audioRenderPlan.deliveredRouteIDs.count
                    )
                    let audioRender: DualCaptureAudioRenderResult
                    if (prioritizeDurableSave || deferAudioOutputs),
                       !audioRenderPlan.deliveredRouteIDs.isEmpty {
                        let reason = prioritizeDurableSave
                            ? "thermal_or_background"
                            : "background_save"
                        audioRender = DualCaptureAudioRenderResult(
                            unusedCompanionsByRouteID: [:],
                            finalMixRouteIDs: [],
                            finalMixMovieURL: nil,
                            failures: ["deferred": reason]
                        )
                        canDeleteStaging = false
                        retryPendingOutputsAfterFinalization = deferAudioOutputs
                        metadata["audioOutputsDeferred"] = reason
                        CameraDiagnostics.shared.record("multicam_audio_outputs_deferred", fields: [
                            "reason": reason,
                            "route_count": String(audioRenderPlan.deliveredRouteIDs.count)
                        ])
                    } else {
                        audioRender = await makeDualCaptureAudioOutputs(
                            plan: audioRenderPlan,
                            metadataSnapshot: metadataSnapshot
                        )
                    }
                    var audioOutputFailures = audioRender.failures
                    let expectedUnusedAudioCompanionCount = audioRenderPlan
                        .unusedRouteSources.count
                    if !deferAudioOutputs,
                       !prioritizeDurableSave,
                       audioRender.unusedCompanionsByRouteID.count
                        != expectedUnusedAudioCompanionCount {
                        audioOutputFailures["unusedOutputCount"] = "expected_\(expectedUnusedAudioCompanionCount)_actual_\(audioRender.unusedCompanionsByRouteID.count)"
                    }
                    let routeWAVs = audioRenderPlan.exportedWAVURLs
                    if take.manifest.recordingConfiguration?.audio.savePerRouteWAV == true,
                       routeWAVs.count != audioRenderPlan.deliveredRouteIDs.count {
                        audioOutputFailures["wavOutputCount"] = "expected_\(audioRenderPlan.deliveredRouteIDs.count)_actual_\(routeWAVs.count)"
                    }
                    if !audioOutputFailures.isEmpty {
                        canDeleteStaging = false
                    }
                    let unusedAudioCompanions = audioRender.unusedCompanionsByRouteID
                        .keys.sorted().compactMap { audioRender.unusedCompanionsByRouteID[$0] }
                    metadata["unusedAudioCompanionURLs"] = unusedAudioCompanions
                        .map(\.movieURL.path)
                        .joined(separator: ";")
                    metadata["finalMixAudioURL"] = audioRender.finalMixMovieURL?.path ?? ""
                    metadata["finalMixRouteIDs"] = audioRender.finalMixRouteIDs.joined(separator: ",")
                    metadata["routeWAVURLs"] = routeWAVs.keys.sorted().compactMap {
                        routeWAVs[$0]?.path
                    }.joined(separator: ";")
                    let verifiedAudioRender = DualCaptureAudioRenderResult(
                        unusedCompanionsByRouteID: audioRender.unusedCompanionsByRouteID,
                        finalMixRouteIDs: audioRender.finalMixRouteIDs,
                        finalMixMovieURL: audioRender.finalMixMovieURL,
                        failures: audioOutputFailures
                    )
                    let audioOutputManifest = makeDualCaptureAudioOutputManifest(
                        plan: audioRenderPlan,
                        render: verifiedAudioRender
                    )
                    do {
                        try writeDualCaptureAudioOutputManifest(
                            audioOutputManifest,
                            baseManifest: take.manifest
                        )
                    } catch {
                        audioOutputFailures["manifest"] = String(describing: error)
                        canDeleteStaging = false
                        CameraDiagnostics.shared.record(
                            error: error,
                            event: "multicam_audio_output_manifest_write_failed"
                        )
                    }
                    metadata["audioOutputFailures"] = audioOutputFailures.keys.sorted().map {
                        "\($0)=\(audioOutputFailures[$0] ?? "unknown")"
                    }.joined(separator: ";")

                    var pipDerivedURL: URL?
                    if !prioritizeDurableSave,
                       let previewConfiguration = dualPreviewConfigurationSnapshot,
                       previewConfiguration.mode == .pictureInPicture {
                        do {
                            let pipURL = try await pipVideoProcessor.process(
                                frontURL: take.frontVideoURL,
                                backURL: take.backVideoURL,
                                configuration: previewConfiguration,
                                finalMixAudioURL: audioRender.finalMixMovieURL,
                                metadataSnapshot: metadataSnapshot
                            )
                            pipDerivedURL = pipURL
                            stagingFiles.insert(pipURL)
                            metadata["pipVideoURL"] = pipURL.path
                            metadata["pipMainRole"] = previewConfiguration.mainPane.rawValue
                            metadata["pipMask"] = (previewConfiguration.pipMask ?? .roundedRectangle).rawValue
                            metadata["pipAudioSource"] = audioRender.finalMixMovieURL == nil
                                ? "main_embedded"
                                : "final_mix"
                        } catch {
                            metadata["pipFailure"] = String(describing: error)
                            CameraDiagnostics.shared.record(
                                error: error,
                                event: "multicam_pip_derivative_failed"
                            )
                        }
                    }

                    var videoIdentifiers: [String] = []
                    var audioIdentifiers: [String] = []
                    var photoLibrarySaveComplete = false
                    if wantsPhotoLibrarySave {
                        let videoURLs = (pipDerivedURL.map { [$0] } ?? []) + primaryVideoURLs
                            + audioRender.videoURLs
                        let saveSummary = await saveDualCaptureArtifacts(
                            videoURLs: videoURLs,
                            audioURLs: take.exportedPerRouteWAVURLs,
                            directory: takeDirectory,
                            metadataSnapshot: metadataSnapshot,
                            pendingAudioRenderPlan: audioOutputFailures.isEmpty
                                ? nil
                                : audioRenderPlan,
                            failures: audioOutputFailures,
                            deferUntilForeground: deferPhotoLibrarySave
                        )
                        videoIdentifiers = saveSummary.videoIdentifiers
                        audioIdentifiers = saveSummary.audioIdentifiers
                        photoLibrarySaveComplete = saveSummary.isComplete
                        canDeleteStaging = canDeleteStaging && saveSummary.isComplete
                        metadata["photoLibraryAudioIdentifiers"] = audioIdentifiers
                            .joined(separator: ";")
                        metadata["photoLibraryVideoIdentifiers"] = videoIdentifiers.joined(separator: ";")
                        metadata["photoLibraryArtifactFailures"] = saveSummary.failures
                            .keys.sorted().map {
                                "\($0)=\(saveSummary.failures[$0] ?? "unknown")"
                            }.joined(separator: ";")
                        if !saveSummary.isComplete {
                            metadata["photoLibrarySaveDeferred"] = "foreground"
                        }
                    }
                    if requestedReliabilitySoakProfile != nil,
                       !audioOutputFailures.isEmpty {
                        throw CaptureError.captureFailed(
                            "오디오 파생 결과가 완결되지 않았습니다: \(audioOutputFailures.keys.sorted().joined(separator: ","))"
                        )
                    }
                    result = CaptureResult(
                        kind: .video,
                        fileURL: pipDerivedURL ?? rideHUDDerivedURL ?? preferredURL,
                        pairedVideoURL: pairedURL,
                        mode: settings.mode,
                        capturedAt: metadataSnapshot?.capturedAt ?? Date(),
                        metadata: metadata,
                        savedToPhotos: wantsPhotoLibrarySave
                            && photoLibrarySaveComplete
                            && audioOutputFailures.isEmpty
                    )
                } else {
                    // ASPCDEF1: a standard video's aspect crop re-encodes the whole take,
                    // so stop returns the uncropped file and the crop runs after ready.
                    #if SHOTGUIDE_RECORDING_ACCEPTANCE
                    // CROPDEF1: same-binary A/B switch that restores the inline crop for the baseline run.
                    let inlineAspectCropBaseline = ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestInlineAspectCrop")
                    #else
                    let inlineAspectCropBaseline = false
                    #endif
                    let defersAspectCrop = recordingMode == .video && !prioritizeDurableSave && !inlineAspectCropBaseline
                    result = try await captureService.stopRecording(deferAspectCrop: defersAspectCrop)
                    backendRecordingStopped = true
                    if let sourceURL = result.fileURL { stagingFiles.insert(sourceURL) }
                    deferredAspectCrop = result.metadata["aspectCropPending"] == "true"
                    if deferredAspectCrop { canDeleteStaging = false }
                    if !prioritizeDurableSave,
                       !deferredAspectCrop,
                       recordingMode != .timeLapse,
                       !(recordingMode == .video && settings.enhancedMicrophoneEnabled),
                       let sourceURL = result.fileURL {
                        do {
                            if shouldSaveToPhotos, !result.savedToPhotos {
                                try await saveVideosToPhotoLibrary(
                                    [sourceURL],
                                    metadataSnapshot: metadataSnapshot
                                )
                            }
                            if permitsAutomaticDenoiseCopy {
                                let derivativeURL = try await denoisedVideoProcessor.process(
                                    sourceURL: sourceURL,
                                    metadataSnapshot: metadataSnapshot
                                )
                                stagingFiles.insert(derivativeURL)
                                if shouldSaveToPhotos {
                                    try await saveVideosToPhotoLibrary(
                                        [derivativeURL],
                                        metadataSnapshot: metadataSnapshot
                                    )
                                }
                                var metadata = result.metadata
                                metadata["nativeVideoURL"] = sourceURL.path
                                metadata["denoisedVideoURL"] = derivativeURL.path
                                metadata["videoNoiseReduction"] = "temporal_v1"
                                metadata["audioNoiseReduction"] = "disabled"
                                metadata["nativeOriginalPreserved"] = String(
                                    result.savedToPhotos || shouldSaveToPhotos
                                )
                                result = CaptureResult(
                                    kind: .video,
                                    fileURL: derivativeURL,
                                    mode: result.mode,
                                    capturedAt: result.capturedAt,
                                    metadata: metadata,
                                    savedToPhotos: shouldSaveToPhotos
                                )
                            }
                        } catch {
                            CameraDiagnostics.shared.record(
                                error: error,
                                event: "video_denoise_derivative_failed"
                            )
                        }
                    }
                    if prioritizeDurableSave,
                       (recordingMode != .dualAspect || deferPhotoLibrarySave),
                       let sourceURL = result.fileURL {
                        if recordingMode == .dualAspect, wantsPhotoLibrarySave {
                            do {
                                guard let captureConfiguration = dualAspectConfigurationSnapshot else {
                                    throw CaptureError.captureFailed(
                                        "Dual Aspect 녹화 설정 snapshot이 없습니다."
                                    )
                                }
                                let staged = try stageSingleVideoForDeferredSave(sourceURL)
                                stagingDirectories.insert(staged.directory)
                                let processingPlan = PendingDualAspectProcessingPlan(
                                    sourceURL: staged.url,
                                    configuration: captureConfiguration,
                                    rotationTimeline: dualAspectRotationTimelineSnapshot,
                                    commonEpoch: captureCommonEpoch,
                                    appliedConfiguration: recordingDualAspectAppliedConfiguration,
                                    lutIdentifier: colorEffectSnapshot.item?.id,
                                    lutIntensity: colorEffectSnapshot.intensity,
                                    outputStoragePolicy: outputStoragePolicySnapshot
                                )
                                let saveSummary = await saveDualCaptureArtifacts(
                                    videoURLs: [staged.url],
                                    audioURLs: [],
                                    directory: staged.directory,
                                    metadataSnapshot: metadataSnapshot,
                                    pendingAudioRenderPlan: nil,
                                    failures: [:],
                                    deferUntilForeground: deferPhotoLibrarySave,
                                    pendingDualAspectProcessingPlan: processingPlan
                                )
                                canDeleteStaging = canDeleteStaging && saveSummary.isComplete
                                result.savedToPhotos = !deferPhotoLibrarySave && saveSummary.isComplete
                            } catch {
                                canDeleteStaging = false
                                CameraDiagnostics.shared.record(
                                    error: error,
                                    event: "dual_aspect_photo_library_save_staging_failed"
                                )
                            }
                        } else if wantsPhotoLibrarySave, !result.savedToPhotos {
                            do {
                                let staged = try stageSingleVideoForDeferredSave(sourceURL)
                                stagingDirectories.insert(staged.directory)
                                let saveSummary = await saveDualCaptureArtifacts(
                                    videoURLs: [staged.url],
                                    audioURLs: [],
                                    directory: staged.directory,
                                    metadataSnapshot: metadataSnapshot,
                                    pendingAudioRenderPlan: nil,
                                    failures: [:],
                                    deferUntilForeground: deferPhotoLibrarySave
                                )
                                canDeleteStaging = canDeleteStaging && saveSummary.isComplete
                                result.savedToPhotos = !deferPhotoLibrarySave && saveSummary.isComplete
                            } catch {
                                canDeleteStaging = false
                                CameraDiagnostics.shared.record(
                                    error: error,
                                    event: "single_video_photo_library_save_staging_failed"
                                )
                            }
                        }
                        CameraDiagnostics.shared.record("recording_native_original_preserved", fields: [
                            "mode": settings.mode.rawValue,
                            "thermal_state": Self.thermalStateName(thermalState),
                            "saved_to_photos": String(result.savedToPhotos)
                        ])
                    }
                    if settings.mode == .dualAspect,
                       !deferPhotoLibrarySave,
                       let sourceURL = result.fileURL {
                        var preservedSourceURL = sourceURL
                        do {
                            guard let captureConfiguration = dualAspectConfigurationSnapshot else {
                                throw CaptureError.captureFailed("Dual Aspect 녹화 설정 snapshot이 없습니다.")
                            }
                            let set = try await dualAspectProcessor.process(
                                sourceURL: sourceURL,
                                verticalResolution: captureConfiguration.verticalResolution,
                                horizontalResolution: captureConfiguration.horizontalResolution,
                                verticalFrameRate: captureConfiguration.verticalFrameRate,
                                horizontalFrameRate: captureConfiguration.horizontalFrameRate,
                                verticalCenter: captureConfiguration.verticalCenter.point,
                                horizontalCenter: captureConfiguration.appliedHorizontalCenter.point,
                                sourceFraming: captureConfiguration.sourceFraming,
                                verticalMirrored: captureConfiguration.verticalMirror,
                                horizontalMirrored: captureConfiguration.horizontalMirror,
                                verticalOrientation: captureConfiguration.verticalOrientation,
                                horizontalOrientation: captureConfiguration.horizontalOrientation,
                                metadataSnapshot: metadataSnapshot,
                                rotationTimeline: dualAspectRotationTimelineSnapshot
                            )
                            preservedSourceURL = set.masterURL
                            try CameraPrivacySanitizer.sanitizedJSONData(set).write(
                                to: set.manifestURL,
                                options: .atomic
                            )
                            stagingDirectories.insert(set.masterURL.deletingLastPathComponent())
                            var verticalURL = set.vertical.fileURL
                            var horizontalURL = set.horizontal.fileURL
                            let lensConfiguration = captureConfiguration.lensConfiguration
                            let syncManifestURL = set.masterURL.deletingLastPathComponent()
                                .appendingPathComponent("sync.json")
                            var metadata = result.metadata
                            metadata["masterURL"] = set.masterURL.path
                            metadata["dualAspectManifestURL"] = syncManifestURL.path
                            metadata["dualAspectSourceManifestURL"] = set.manifestURL.path
                            metadata["dualAspectSourcePolicy"] = lensConfiguration.sourcePolicy.rawValue
                            metadata["dualAspectCommonEpoch"] = String(captureCommonEpoch)
                            metadata["dualAspectResultRoles"] = "vertical,horizontal"
                            if let appliedReadback = dualAspectLensSupport.appliedConfiguration?
                                .applyingCommonEpoch(captureCommonEpoch) {
                                metadata["dualAspectAppliedReadback"] = appliedReadback.readbackValue
                                metadata["dualAspectFallbackReasons"] = appliedReadback.fallbackReasons.joined(separator: ";")
                            }
                            metadata["guideComposited"] = "false"
                            if let item = colorEffectSnapshot.item {
                                do {
                                    async let vertical = lutVideoProcessor.process(
                                        sourceURL: set.vertical.fileURL,
                                        item: item,
                                        intensity: colorEffectSnapshot.intensity,
                                        metadataSnapshot: metadataSnapshot?.addingMediaFields([
                                            "outputRole": "vertical"
                                        ])
                                    )
                                    async let horizontal = lutVideoProcessor.process(
                                        sourceURL: set.horizontal.fileURL,
                                        item: item,
                                        intensity: colorEffectSnapshot.intensity,
                                        metadataSnapshot: metadataSnapshot?.addingMediaFields([
                                            "outputRole": "horizontal"
                                        ])
                                    )
                                    let derivatives = try await (vertical, horizontal)
                                    stagingFiles.formUnion([
                                        derivatives.0.derivativeURL,
                                        derivatives.1.derivativeURL
                                    ])
                                    verticalURL = derivatives.0.derivativeURL
                                    horizontalURL = derivatives.1.derivativeURL
                                    metadata["lutIdentifier"] = item.id
                                    metadata["lutIntensity"] = String(colorEffectSnapshot.intensity)
                                } catch {
                                    CameraDiagnostics.shared.record(
                                        error: error,
                                        event: "dual_aspect_lut_failed"
                                    )
                                    canDeleteStaging = false
                                    throw error
                                }
                            }
                            let syncManifest = DualAspectCommonEpochManifest(
                                commonEpoch: captureCommonEpoch,
                                sourcePolicy: .sharedSensorCrop,
                                verticalLensID: lensConfiguration.verticalLensID,
                                horizontalLensID: lensConfiguration.horizontalLensID,
                                verticalURL: verticalURL,
                                horizontalURL: horizontalURL,
                                commonStartSeconds: result.metadata["recordingVideoStartPTS"].flatMap(Double.init),
                                verticalFirstSampleSeconds: result.metadata["recordingVideoStartPTS"].flatMap(Double.init),
                                horizontalFirstSampleSeconds: result.metadata["recordingVideoStartPTS"].flatMap(Double.init),
                                verticalFrameCount: result.metadata["recordingVideoSampleCount"].flatMap(Int.init),
                                horizontalFrameCount: result.metadata["recordingVideoSampleCount"].flatMap(Int.init),
                                audioFirstSampleSeconds: result.metadata["recordingAudioStartPTS"].flatMap(Double.init),
                                audioSampleCount: result.metadata["recordingAudioSampleCount"].flatMap(Int.init),
                                appliedConfiguration: dualAspectLensSupport.appliedConfiguration?
                                    .applyingCommonEpoch(captureCommonEpoch)
                            )
                            try CameraPrivacySanitizer.sanitizedJSONData(syncManifest).write(
                                to: syncManifestURL,
                                options: .atomic
                            )
                            let processedVideoURLs = Self.videoOutputURLs(
                                processed: [verticalURL, horizontalURL],
                                processingOriginals: [],
                                storagePolicy: .processedOnly
                            )
                            let photoLibraryVideoURLs = Self.videoOutputURLs(
                                processed: processedVideoURLs,
                                processingOriginals: [preservedSourceURL],
                                storagePolicy: outputStoragePolicySnapshot
                            )
                            let processingOriginalAssetCount = photoLibraryVideoURLs.count
                                - processedVideoURLs.count
                            metadata["outputStoragePolicy"] = outputStoragePolicySnapshot.rawValue
                            metadata["processingOriginalAssetCount"] = String(
                                processingOriginalAssetCount
                            )
                            metadata["nativeOriginalPreserved"] = String(
                                processingOriginalAssetCount > 0
                            )
                            metadata["vertical9x16URL"] = verticalURL.path
                            metadata["horizontal16x9URL"] = horizontalURL.path
                            var photoLibrarySaveComplete = false
                            if shouldSaveToPhotos {
                                let saveSummary = await saveDualCaptureArtifacts(
                                    videoURLs: photoLibraryVideoURLs,
                                    audioURLs: [],
                                    directory: set.masterURL.deletingLastPathComponent(),
                                    metadataSnapshot: metadataSnapshot,
                                    pendingAudioRenderPlan: nil,
                                    failures: [:],
                                    deferUntilForeground: false
                                )
                                photoLibrarySaveComplete = saveSummary.isComplete
                                canDeleteStaging = canDeleteStaging && saveSummary.isComplete
                                metadata["photoLibraryVideoIdentifiers"] = saveSummary
                                    .videoIdentifiers.joined(separator: ";")
                                metadata["photoLibraryArtifactFailures"] = saveSummary.failures
                                    .keys.sorted().map {
                                        "\($0)=\(saveSummary.failures[$0] ?? "unknown")"
                                    }.joined(separator: ";")
                                if !saveSummary.isComplete {
                                    metadata["photoLibrarySaveDeferred"] = "foreground"
                                }
                            }
                            result = CaptureResult(
                                kind: .video,
                                fileURL: verticalURL,
                                pairedVideoURL: horizontalURL,
                                mode: .dualAspect,
                                capturedAt: result.capturedAt,
                                metadata: metadata,
                                savedToPhotos: shouldSaveToPhotos && photoLibrarySaveComplete
                            )
                        } catch {
                            CameraDiagnostics.shared.record(
                                error: error,
                                event: "dual_aspect_derivative_failed",
                                fields: ["source_extension": sourceURL.pathExtension.lowercased()]
                            )
                            canDeleteStaging = false
                            throw error
                        }
                    }
                    if !prioritizeDurableSave,
                       settings.mode != .dualAspect,
                       let item = colorEffectSnapshot.item,
                       let sourceURL = (recordingMode == .cinematic
                           ? result.pairedVideoURL ?? result.fileURL : result.fileURL) {
                        var derivativeGenerated = false
                        do {
                            let derivative = try await lutVideoProcessor.process(
                                sourceURL: sourceURL,
                                item: item,
                                intensity: colorEffectSnapshot.intensity,
                                metadataSnapshot: metadataSnapshot,
                                backgroundOnly: regionalLUTSnapshot != nil,
                                regionalLUT: regionalLUTSnapshot
                            )
                            derivativeGenerated = true
                            stagingFiles.insert(derivative.derivativeURL)
                            let processedVideoURLs = Self.videoOutputURLs(
                                processed: [derivative.derivativeURL],
                                processingOriginals: [],
                                storagePolicy: .processedOnly
                            )
                            var photoLibraryVideoURLs = Self.videoOutputURLs(
                                processed: processedVideoURLs,
                                processingOriginals: [sourceURL],
                                storagePolicy: outputStoragePolicySnapshot
                            )
                            var metadata = result.metadata
                            var photoLibrarySaveComplete = !shouldSaveToPhotos
                            if shouldSaveToPhotos {
                                let stagedDerivative = try stageSingleVideoForDeferredSave(
                                    derivative.derivativeURL
                                )
                                stagingDirectories.insert(stagedDerivative.directory)
                                let processingOriginals = photoLibraryVideoURLs.contains(sourceURL)
                                    ? [stagedDerivative.directory.appendingPathComponent(sourceURL.lastPathComponent)]
                                    : []
                                if let processingOriginal = processingOriginals.first {
                                    try FileManager.default.copyItem(
                                        at: sourceURL,
                                        to: processingOriginal
                                    )
                                }
                                photoLibraryVideoURLs = Self.videoOutputURLs(
                                    processed: [stagedDerivative.url],
                                    processingOriginals: processingOriginals,
                                    storagePolicy: outputStoragePolicySnapshot
                                )
                                let saveSummary = await saveDualCaptureArtifacts(
                                    videoURLs: photoLibraryVideoURLs,
                                    audioURLs: [],
                                    directory: stagedDerivative.directory,
                                    metadataSnapshot: metadataSnapshot,
                                    pendingAudioRenderPlan: nil,
                                    failures: [:],
                                    deferUntilForeground: false
                                )
                                photoLibrarySaveComplete = saveSummary.isComplete
                                canDeleteStaging = canDeleteStaging && saveSummary.isComplete
                                metadata["photoLibraryVideoIdentifiers"] = saveSummary.videoIdentifiers
                                    .joined(separator: ";")
                                metadata["photoLibraryArtifactFailures"] = saveSummary.failures
                                    .keys.sorted().map {
                                        "\($0)=\(saveSummary.failures[$0] ?? "unknown")"
                                    }.joined(separator: ";")
                                if !saveSummary.isComplete {
                                    metadata["photoLibrarySaveDeferred"] = "foreground"
                                }
                            }
                            let processingOriginalAssetCount = shouldSaveToPhotos
                                ? photoLibraryVideoURLs.count - processedVideoURLs.count
                                : 0
                            metadata["nativeVideoURL"] = sourceURL.path
                            metadata["lutVideoURL"] = derivative.derivativeURL.path
                            metadata["lutIdentifier"] = item.id
                            metadata["lutIntensity"] = String(colorEffectSnapshot.intensity)
                            metadata["lutScope"] = recordingMode == .cinematic
                                ? "depth_background"
                                : "full_frame"
                            metadata["backgroundMaskSource"] = derivative.backgroundMaskSource
                            metadata["outputStoragePolicy"] = outputStoragePolicySnapshot.rawValue
                            metadata["processingOriginalAssetCount"] = String(
                                processingOriginalAssetCount
                            )
                            metadata["nativeOriginalPreserved"] = String(
                                processingOriginalAssetCount > 0
                            )
                            result = CaptureResult(
                                kind: .video,
                                fileURL: recordingMode == .cinematic ? result.fileURL : derivative.derivativeURL,
                                pairedVideoURL: recordingMode == .cinematic ? derivative.derivativeURL : nil,
                                mode: result.mode,
                                capturedAt: result.capturedAt,
                                metadata: metadata,
                                savedToPhotos: shouldSaveToPhotos
                                    && photoLibrarySaveComplete
                            )
                        } catch {
                            CameraDiagnostics.shared.record(
                                error: error,
                                event: "video_lut_derivative_failed",
                                fields: ["source_extension": sourceURL.pathExtension.lowercased()]
                            )
                            if derivativeGenerated {
                                canDeleteStaging = false
                            }
                            canDeleteStaging = false
                            throw error
                        }
                    }
                }
                if !recordingUsesScreenCapture, !wantsPhotoLibrarySave, let plan = await finishAirPodsRecording(),
                   let source = result.fileURL {
                    if let failure = plan.take.failure { throw CaptureError.saveFailed(failure) }
                    func renderAudio(_ input: URL, offset: Double = 0) async throws -> URL {
                        let output = input.deletingLastPathComponent()
                            .appendingPathComponent("airpods-" + UUID().uuidString + ".mov")
                        return try await AirPodsMovieAudio.render(source: input, destination: output,
                            plan: plan, outputStartOffset: offset)
                    }
                    let primary: URL
                    let paired: URL?
                    if recordingMode == .cinematic {
                        // Keep the editable native movie and all its private media tracks intact.
                        primary = source
                        let derivative = result.pairedVideoURL ?? source
                        let offset: Double
                        if result.pairedVideoURL != nil {
                            guard let verifiedOffset = await captureService.recordingCorrectedAudioOffset() else {
                                throw CaptureError.saveFailed("Corrected video/audio clock anchor is missing; originals are preserved.")
                            }
                            offset = verifiedOffset
                        } else { offset = 0 }
                        paired = try await renderAudio(derivative, offset: offset)
                    } else {
                        primary = try await renderAudio(source)
                        if let second = result.pairedVideoURL { paired = try await renderAudio(second) }
                        else { paired = nil }
                    }
                    result = CaptureResult(kind: result.kind, data: result.data, fileURL: primary,
                        pairedVideoURL: paired, mode: result.mode, capturedAt: result.capturedAt,
                        metadata: result.metadata.merging(["audioSources": plan.take.tracks.map { $0.role.rawValue }.joined(separator: ",")]) { _, new in new },
                        photoPayload: result.photoPayload, savedToPhotos: result.savedToPhotos)
                    canDeleteStaging = false
                }
                if recordingMode == .creator {
                    canDeleteStaging = false
                }
                if canDeleteStaging, result.savedToPhotos || !wantsPhotoLibrarySave {
                    let removed = await removeCaptureStaging(
                        files: stagingFiles,
                        directories: stagingDirectories
                    )
                    if requestedReliabilitySoakProfile != nil {
                        soakFields["staging_removed"] = String(removed)
                        guard removed else {
                            throw CaptureError.captureFailed("soak 촬영물 staging을 제거하지 못했습니다.")
                        }
                    }
                    if removed {
                        result = captureResultWithoutLocalMedia(result)
                    }
                }
                if requestedReliabilitySoakProfile != nil,
                   soakFields["result"] != "pass" {
                    throw CaptureError.captureFailed("soak 미디어 readback 완료값이 없습니다.")
                }
                recentResult = result
                if !prioritizeDurableSave { scheduleRecentVideoThumbnail(for: result) }
                if deferredAspectCrop {
                    scheduleDeferredAspectCrop(
                        for: result,
                        shouldSaveToPhotos: shouldSaveToPhotos,
                        wantsPhotoLibrarySave: wantsPhotoLibrarySave,
                        permitsAutomaticDenoiseCopy: permitsAutomaticDenoiseCopy,
                        metadataSnapshot: metadataSnapshot
                    )
                }
                if let rawID = result.metadata["processingJobID"], let jobID = UUID(uuidString: rawID) {
                    if result.metadata["compositionRequested"] != "true" { schedulePriorityVideoProcessing(jobID: jobID) }
                }
                updateCaptureReliabilityReadback(for: result)
                if isLifecycleActive {
                    photoLibrarySync.refresh()
                }
                await captureSessionCoordinator.markRecordingFinished(
                    generation: sessionGeneration
                )
                if result.metadata["compositionRequested"] == "true", let rawID = result.metadata["processingJobID"],
                   let jobID = UUID(uuidString: rawID) {
                    BackgroundCompositionCoordinator.start(jobID: jobID, enabled: result.metadata["backgroundCompositionEnabled"] != "false")
                }
                if restorePreviewSettings {
                    let restoreSettings = settings
                    let plan = captureGraphPlan(
                        for: restoreSettings,
                        generation: lifecycleGeneration
                    )
                    let service = captureService
                    let restoredCapability = try await captureSessionCoordinator.reconfigure(plan) { lease in
                        try await service.start(
                            settings: restoreSettings,
                            checkpoint: { try await lease.checkpoint() }
                        )
                    }
                    capability = restoredCapability.preservingCoordinatedModeSupport(from: capability)
                    try await finishStartup(graph: .single, plan: plan)
                }
            } catch {
                _ = await finishAirPodsRecording()
                if backendRecordingStopped {
                    await captureSessionCoordinator.markRecordingFinished(
                        generation: sessionGeneration
                    )
                } else {
                    try? await captureSessionCoordinator.stop(force: true)
                    hasActiveCaptureSession = false
                    activeCaptureGraph = .none
                    activeCaptureSignature = nil
                    preparingCaptureGraph = nil
                }
                soakReason = "capture_error"
                soakResult = "fail"
                if !stagingFiles.isEmpty || !stagingDirectories.isEmpty {
                    soakFields["staging_preserved"] = "true"
                    soakFields["staging_file_count"] = String(stagingFiles.count)
                    soakFields["staging_directory_count"] = String(stagingDirectories.count)
                    CameraDiagnostics.shared.record("recording_staging_preserved_after_failure", fields: [
                        "mode": recordingMode.rawValue,
                        "file_count": String(stagingFiles.count),
                        "directory_count": String(stagingDirectories.count)
                    ])
                }
                if isLifecycleActive {
                    setCaptureReliabilityFailure(for: recordingMode)
                    publishError(error)
                } else {
                    CameraDiagnostics.shared.record(
                        error: error,
                        event: "recording_finalize_error_suppressed_for_lifecycle_stop",
                        fields: ["mode": settings.mode.rawValue]
                    )
                }
            }
            let soakCompletion = CameraDiagnostics.shared.finishReliabilitySoak(
                reason: soakReason,
                result: soakResult,
                fields: soakFields
            )
            if let soakCompletion {
                reliabilitySoakFinalResultValue = soakCompletion.result == "pass"
                    ? "pass"
                    : "fail:\(soakCompletion.reason)"
            }
            isRecording = false
            recordingRegionalLUTSnapshot = nil
            isRecordingPaused = false
            isQuickTake = false
            isBusy = false
            recordingDuration = 0
            recordingFinalizeTask = nil
            recordingWantsPhotoLibrarySave = false
            self.recordingUsesScreenCapture = false
            recordingOrientationState = nil
            recordingPhysicalOrientation = nil
            recordingDualAspectRotationSamples.removeAll(keepingCapacity: false)
            recordingDualAspectSourceStartPTS = nil
            recordingDualAspectConfiguration = nil
            recordingDualAspectAppliedConfiguration = nil
            recordingDualPreviewConfiguration = nil
            recordingCommonEpoch = nil
            if recordingRuntimeRecoveryError == nil { updateVideoRotation() }
            if retryPendingOutputsAfterFinalization, isLifecycleActive {
                retryPendingDualCapturePhotoSavesIfNeeded()
            }
            if let runtimeError = recordingRuntimeRecoveryError {
                recordingRuntimeRecoveryError = nil
                interruptionRecoveryPending = false
                if isLifecycleActive {
                    publishDiagnosticsStatus("Recording interrupted by a camera error. Restoring preview.")
                    recoverFromRuntimeError(horizonGraphError: Self.shouldRecoverVideoAfterHorizonGraphError(
                        error: runtimeError, settings: settings), runtimeError: runtimeError)
                }
            } else if interruptionRecoveryPending {
                interruptionRecoveryPending = false
                if isLifecycleActive { resumePreview() }
            }
            let restartSource = pendingRecordingRestartSource
            pendingRecordingRestartSource = nil
            // A writer/tail failure previously left graph == none and the
            // shutter disabled until a manual mode change or app restart.
            if soakResult != "pass", isLifecycleActive, !hasActiveCaptureSession {
                CameraDiagnostics.shared.record("recording_finalize_preview_recovery_requested",
                    fields: ["mode": recordingMode.rawValue])
                resumePreview()
            }
            CameraDiagnostics.shared.record("recording_capture_rearmed", fields: [
                "mode": recordingMode.rawValue,
                "stop_to_rearm_seconds": String(Self.currentHostTimeSeconds - stopRequestedAt),
                "result": soakResult,
                "restart_queued": String(restartSource != nil)
            ])
            // All per-take state and the graph recording lease are released first.
            // The prior take is durable; its Photos/effects job proceeds independently.
            if soakResult == "pass", isLifecycleActive, hasActiveCaptureSession,
               !isModeTransitioning, let restartSource {
                capture(source: restartSource)
            }
        }
        recordingFinalizeTask = task
        return task
    }

    private func recordingDualAspectRotationTimelineSnapshot() -> DualAspectRecordingRotationTimeline? {
        guard let startPhysicalOrientation = recordingPhysicalOrientation,
              recordingDualAspectConfiguration?.lensConfiguration.sourcePolicy == .sharedSensorCrop else {
            return nil
        }
        return DualAspectRecordingRotationTimeline(
            startPhysicalOrientation: startPhysicalOrientation,
            samples: recordingDualAspectRotationSamples
        )
    }

    private func recordDualAspectRotationSample(
        for physicalOrientation: CameraPhysicalOrientation,
        sourceTimestamp: CMTime?
    ) {
        guard isRecording,
              settings.mode == .dualAspect,
              recordingDualAspectConfiguration?.lensConfiguration.sourcePolicy == .sharedSensorCrop,
              let sourceTimestamp,
              sourceTimestamp.isNumeric else {
            return
        }
        if recordingDualAspectSourceStartPTS == nil {
            recordingDualAspectSourceStartPTS = sourceTimestamp
        }
        guard let startPTS = recordingDualAspectSourceStartPTS,
              startPTS.isNumeric else { return }
        let timeSeconds = CMTimeGetSeconds(CMTimeSubtract(sourceTimestamp, startPTS))
        guard timeSeconds.isFinite, timeSeconds >= 0 else { return }
        if let lastSample = recordingDualAspectRotationSamples.last {
            guard timeSeconds >= lastSample.timeSeconds else { return }
            if timeSeconds == lastSample.timeSeconds {
                guard lastSample.physicalOrientation != physicalOrientation else { return }
                recordingDualAspectRotationSamples[recordingDualAspectRotationSamples.count - 1] =
                    DualAspectRecordingOrientationSample(
                        timeSeconds: timeSeconds,
                        physicalOrientation: physicalOrientation
                    )
                return
            }
        }
        recordingDualAspectRotationSamples.append(DualAspectRecordingOrientationSample(
            timeSeconds: timeSeconds,
            physicalOrientation: physicalOrientation
        ))
        CameraDiagnostics.shared.record("dual_aspect_recording_orientation_sample", fields: [
            "physical_orientation": physicalOrientation.rawValue,
            "source_pts_seconds": String(format: "%.6f", CMTimeGetSeconds(sourceTimestamp)),
            "relative_time_seconds": String(format: "%.6f", timeSeconds)
        ])
    }

    private func startRecordingTimer() {
        recordingTimer?.invalidate()
        recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.recordingDuration += 0.25
            }
        }
    }

    private func startDualResourceMonitor() {
        dualResourceMonitorTask?.cancel()
        let pressureToken = CameraResourcePressureToken(
            lifecycleGeneration: lifecycleGeneration,
            recordingEpoch: recordingEpoch
        )
        dualResourceMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, !Task.isCancelled, isRecording else { return }
                if recordingUsesScreenCapture {
                    // PIPSC1015A: screen recording has no sensor writer budget
                    // to govern, but critical pressure still safely ends it.
                    guard ProcessInfo.processInfo.thermalState == .critical
                            || CameraDiagnostics.currentMemoryPressure == .critical else { continue }
                    stopRecording(deferPhotoLibrarySave: true)
                    return
                }
                let decision = await multiCamService.handleResourcePressure()
                guard !Task.isCancelled,
                      pressureToken.matches(
                          lifecycleGeneration: lifecycleGeneration,
                          recordingEpoch: recordingEpoch
                      ),
                      isRecording else { return }
                dualHighCostPreviewEnabled = decision.usesHighCostPreview
                let thermalWarning = decision.reasons.contains("thermal_critical")
                guard decision.shouldSafelyFinishRecording, !isBusy else { continue }
                CameraDiagnostics.shared.record(
                    thermalWarning
                        ? "multicam_recording_thermal_warning_finalize_requested"
                        : "multicam_recording_safe_finish_requested",
                    fields: [
                        "tier": decision.tier.rawValue,
                        "reasons": decision.reasons.joined(separator: ","),
                        "thermal_state": Self.thermalStateName(ProcessInfo.processInfo.thermalState),
                        "recording_elapsed_seconds": String(format: "%.1f", recordingDuration)
                    ]
                )
                stopRecording(deferPhotoLibrarySave: thermalWarning)
                return
            }
        }
    }

    private func stopRecordingTimer() {
        recordingTimer?.invalidate()
        recordingTimer = nil
    }

    private struct DualCaptureAudioRenderResult {
        let unusedCompanionsByRouteID: [String: UnusedAudioCompanionMovie]
        let finalMixRouteIDs: [String]
        let finalMixMovieURL: URL?
        let failures: [String: String]

        var videoURLs: [URL] {
            unusedCompanionsByRouteID.keys.sorted().compactMap {
                unusedCompanionsByRouteID[$0]?.movieURL
            } + [finalMixMovieURL].compactMap { $0 }
        }
    }

    private func makeDualCaptureAudioOutputs(
        plan: DualCaptureAudioRenderPlan,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async -> DualCaptureAudioRenderResult {
        let beganAt = ProcessInfo.processInfo.systemUptime
        var companions: [String: UnusedAudioCompanionMovie] = [:]
        var failures: [String: String] = [:]
        let plannedRouteSet = Set(plan.plannedRouteIDs)
        let deliveredRouteSet = Set(plan.deliveredRouteIDs)
        if plannedRouteSet != deliveredRouteSet {
            let missing = plannedRouteSet.subtracting(deliveredRouteSet).sorted()
            let unexpected = deliveredRouteSet.subtracting(plannedRouteSet).sorted()
            failures["routeSet"] = "missing_\(missing.joined(separator: ","))_unexpected_\(unexpected.joined(separator: ","))"
        }
        let expectedUnusedRouteIDs = Set(
            plan.baseManifest.audioStems.filter { $0.role == .unused }.map(\.routeID)
        )
        let suppliedUnusedRouteIDs = Set(plan.unusedRouteSources.map(\.routeID))
        if expectedUnusedRouteIDs != suppliedUnusedRouteIDs {
            failures["unusedSources"] = "expected_\(expectedUnusedRouteIDs.sorted().joined(separator: ","))_actual_\(suppliedUnusedRouteIDs.sorted().joined(separator: ","))"
        }
        let fileLines = [
            Self.photoLibraryOriginalFilename(for: plan.baseManifest.backVideoURL),
            Self.photoLibraryOriginalFilename(for: plan.baseManifest.frontVideoURL)
        ]
        for source in plan.unusedRouteSources {
            let position = plan.baseManifest.audioStems.first { $0.routeID == source.routeID }?.sourcePosition
            let microphoneName: String = switch position {
            case "front": "Front Microphone"
            case "back": "Back Microphone"
            case "bottom": "Bottom Microphone"
            default: "Microphone (\(source.routeID))"
            }
            do {
                companions[source.routeID] = try await audioCompanionMovieProcessor.process(
                    wavURL: source.sourceURL,
                    displayLines: fileLines + [microphoneName],
                    metadataSnapshot: metadataSnapshot?.addingMediaFields([
                        "outputRole": "unusedAudioCompanion",
                        "audioRouteID": source.routeID
                    ])
                )
            } catch {
                failures["unused:\(source.routeID)"] = String(describing: error)
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "unused_audio_companion_failed",
                    fields: ["route_id": source.routeID]
                )
            }
        }
        let finalMixSources = plan.finalMixSources
        var finalMixMovieURL: URL?
        if !plan.deliveredRouteIDs.isEmpty {
            if Set(finalMixSources.map(\.routeID)) != deliveredRouteSet {
                failures["finalMixSources"] = "expected_\(plan.deliveredRouteIDs.joined(separator: ","))_actual_\(finalMixSources.map(\.routeID).joined(separator: ","))"
            }
            if finalMixSources.isEmpty {
                failures["finalMix"] = "actual_audio_source_missing"
            } else {
                do {
                    finalMixMovieURL = try await audioCompanionMovieProcessor.processFinalMix(
                        sources: finalMixSources,
                        outputURL: plan.finalMixMovieURL,
                        metadataSnapshot: metadataSnapshot?.addingMediaFields([
                            "outputRole": "finalMix",
                            "audioRouteIDs": finalMixSources.map(\.routeID).joined(separator: ",")
                        ]),
                        displayLines: fileLines + ["이 녹음은 합성으로 생성되었습니다."]
                    )
                } catch {
                    failures["finalMix"] = String(describing: error)
                    CameraDiagnostics.shared.record(
                        error: error,
                        event: "final_mix_audio_companion_failed",
                        fields: [
                            "route_ids": finalMixSources.map(\.routeID).joined(separator: ",")
                        ]
                    )
                }
            }
        }
        let result = DualCaptureAudioRenderResult(
            unusedCompanionsByRouteID: companions,
            finalMixRouteIDs: finalMixSources.map(\.routeID),
            finalMixMovieURL: finalMixMovieURL,
            failures: failures
        )
        CameraDiagnostics.shared.record("multicam_audio_outputs_completed", fields: [
            "route_count": String(plan.deliveredRouteIDs.count),
            "unused_companion_count": String(result.unusedCompanionsByRouteID.count),
            "final_mix_created": String(result.finalMixMovieURL != nil),
            "failure_count": String(result.failures.count),
            "elapsed_milliseconds": String(
                format: "%.3f",
                max(0, ProcessInfo.processInfo.systemUptime - beganAt) * 1_000
            )
        ])
        return result
    }

    private func makeDualCaptureAudioOutputManifest(
        plan: DualCaptureAudioRenderPlan,
        render: DualCaptureAudioRenderResult
    ) -> DualCaptureAudioOutputManifest {
        DualCaptureAudioOutputManifest(
            commonStartSeconds: plan.baseManifest.commonStartSeconds,
            unusedRouteMovieURLs: render.unusedCompanionsByRouteID.mapValues(\.movieURL),
            finalMixRouteIDs: render.finalMixRouteIDs,
            finalMixMovieURL: render.finalMixMovieURL,
            exportedWAVURLs: plan.exportedWAVURLs,
            failures: render.failures
        )
    }

    private func writeDualCaptureAudioOutputManifest(
        _ outputManifest: DualCaptureAudioOutputManifest,
        baseManifest: DualCaptureSyncManifest
    ) throws {
        let updatedManifest = baseManifest.includingAudioOutputs(outputManifest)
        try CameraPrivacySanitizer.sanitizedJSONData(updatedManifest).write(
            to: baseManifest.frontVideoURL.deletingLastPathComponent()
                .appendingPathComponent("sync.json"),
            options: .atomic
        )
    }

    private func saveMultiPhotoToPhotoLibrary(
        _ result: MultiPhotoMemoryResult,
        existingIdentifiers: [String: String] = [:],
        existingFailures: [String: String] = [:],
        checkpointDirectory: URL? = nil,
        outputStoragePolicy: CaptureOutputStoragePolicy,
        compositionRequested: Bool = false,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        progress: ((Int, Int) -> Void)? = nil
    ) async -> MultiPhotoLibrarySaveSummary {
        typealias SaveItem = (
            assetID: String,
            data: Data,
            role: MultiCameraRole,
            outputRole: String,
            compositionFOV: String?
        )
        let compositionAsset = result.manifest.compositionAssets?.first
        let compositionItem: SaveItem? = compositionAsset.flatMap { asset in
            guard let data = result.dataByCompositionAssetID[asset.id] else { return nil }
            return (asset.id, data, asset.referenceRole, "processed", asset.targetFOV.rawValue)
        }
        let requiresLUT = result.manifest.lutConfiguration.identifier != nil
        let derivativeByOriginalID = Dictionary(
            grouping: result.manifest.derivedAssets,
            by: \.originalAssetID
        ).compactMapValues { $0.first }
        let items: [SaveItem]
        items = (compositionItem.map { [$0] } ?? []) + result.take.assets.flatMap { asset -> [SaveItem] in
            let derivative: (id: String, data: Data)?
            if let derivedAsset = derivativeByOriginalID[asset.id],
               let data = result.dataByDerivedAssetID[derivedAsset.id] {
                derivative = (id: derivedAsset.id, data: data)
            } else {
                derivative = nil
            }
            var outputs: [SaveItem] = []
            if let derivative {
                outputs.append((
                    derivative.id,
                    derivative.data,
                    asset.role,
                    "processed",
                    nil
                ))
            } else if !requiresLUT, !compositionRequested, let originalData = result.dataByAssetID[asset.id] {
                outputs.append((asset.id, originalData, asset.role, "processed", nil))
            } else if !requiresLUT, compositionRequested, compositionItem == nil,
                      let originalData = result.dataByAssetID[asset.id] {
                outputs.append((asset.id, originalData, asset.role, "processed_fallback", nil))
            }
            return outputs
        }
        let expectedIDs = items.map(\.assetID)
        let missingAssetIDs = result.take.assets.compactMap { asset -> String? in
            if requiresLUT {
                guard let derivative = derivativeByOriginalID[asset.id],
                      result.dataByDerivedAssetID[derivative.id] != nil else { return asset.id }
            } else if result.dataByAssetID[asset.id] == nil {
                return asset.id
            }
            return nil
        }
        guard missingAssetIDs.isEmpty else {
            return MultiPhotoLibrarySaveSummary(
                identifiers: [:],
                failures: Dictionary(uniqueKeysWithValues: missingAssetIDs.map {
                    ($0, "encoded_photo_data_missing")
                }),
                expectedCount: expectedIDs.count
            )
        }
        let status = await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
        guard status == .authorized || status == .limited else {
            return MultiPhotoLibrarySaveSummary(
                identifiers: [:],
                failures: Dictionary(uniqueKeysWithValues: expectedIDs.map {
                    ($0, "photo_library_permission_denied")
                }),
                expectedCount: expectedIDs.count
            )
        }
        let album: PHAssetCollection
        do {
            album = try await ensureMultiPhotoAlbum()
        } catch {
            return MultiPhotoLibrarySaveSummary(
                identifiers: [:],
                failures: Dictionary(uniqueKeysWithValues: expectedIDs.map {
                    ($0, error.localizedDescription)
                }),
                expectedCount: expectedIDs.count
            )
        }
        var identifiers = existingMultiPhotoIdentifiers(
            in: album,
            expectedIDs: Set(expectedIDs),
            journalIdentifiers: existingIdentifiers,
            capturedAt: metadataSnapshot?.capturedAt
        )
        var failures = existingFailures.filter { expectedIDs.contains($0.key) }
        var pendingItems: [(
            item: SaveItem,
            metadata: CaptureMetadataSnapshot?
        )] = []
        progress?(0, items.count)
        for item in items where identifiers[item.assetID] == nil {
            var mediaFields = [
                "cameraRole": item.role.rawValue,
                "captureType": "multiPhoto",
                "outputRole": item.outputRole,
                "nativeOriginalPreserved": String(item.outputRole == "original")
            ]
            if let compositionFOV = item.compositionFOV {
                mediaFields["compositionFOV"] = compositionFOV
                mediaFields["guideComposited"] = "false"
            }
            let metadata = metadataSnapshot?.addingMediaFields(mediaFields)
            pendingItems.append((
                item: item,
                metadata: metadata
            ))
        }
        var batches = pendingItems.isEmpty ? [] : [pendingItems]
        while let pendingItems = batches.popLast() {
            var pendingIdentifiers: [String: String] = [:]
            var missingPlaceholderIDs: Set<String> = []
            var albumChangeUnavailable = false
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    guard let albumChange = PHAssetCollectionChangeRequest(for: album) else {
                        albumChangeUnavailable = true
                        return
                    }
                    for pending in pendingItems {
                        let request = PHAssetCreationRequest.forAsset()
                        request.creationDate = pending.metadata?.capturedAt ?? Date()
                        request.location = pending.metadata?.photoLibraryLocation
                        let data = autoreleasepool {
                            pending.metadata?.embeddingImageMetadata(
                                in: pending.item.data,
                                codec: .heif
                            ) ?? pending.item.data
                        }
                        let resourceOptions = PHAssetResourceCreationOptions()
                        resourceOptions.originalFilename = self.multiPhotoResourceFilename(
                            assetID: pending.item.assetID,
                            data: data
                        )
                        request.addResource(
                            with: .photo,
                            data: data,
                            options: resourceOptions
                        )
                        guard let placeholder = request.placeholderForCreatedAsset else {
                            missingPlaceholderIDs.insert(pending.item.assetID)
                            continue
                        }
                        pendingIdentifiers[pending.item.assetID] = placeholder.localIdentifier
                        albumChange.addAssets([placeholder] as NSArray)
                    }
                }
                for pending in pendingItems {
                    let assetID = pending.item.assetID
                    if let identifier = pendingIdentifiers[assetID] {
                        identifiers[assetID] = identifier
                        failures.removeValue(forKey: assetID)
                    } else if albumChangeUnavailable || missingPlaceholderIDs.contains(assetID) {
                        failures[assetID] = "photo_asset_identifier_missing"
                    }
                }
            } catch {
                if pendingItems.count > 1 {
                    // A bad derivative must not prevent the other originals from saving.
                    batches.append(contentsOf: pendingItems.reversed().map { [$0] })
                } else if let pending = pendingItems.first {
                    failures[pending.item.assetID] = error.localizedDescription
                }
            }
        }
        progress?(items.count, items.count)
        if let checkpointDirectory {
            do {
                try await checkpointMultiPhotoStaging(
                    at: checkpointDirectory,
                    photoLibraryIdentifiers: identifiers,
                    photoLibraryFailures: failures
                )
            } catch {
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "multi_photo_checkpoint_failed"
                )
            }
        }
        for (assetID, localIdentifier) in Array(identifiers) {
            guard PHAsset.fetchAssets(
                withLocalIdentifiers: [localIdentifier],
                options: nil
            ).firstObject != nil else {
                identifiers.removeValue(forKey: assetID)
                failures[assetID] = "photo_library_readback_failed"
                continue
            }
        }
        return MultiPhotoLibrarySaveSummary(
            identifiers: identifiers,
            failures: failures,
            expectedCount: expectedIDs.count
        )
    }

    private func existingMultiPhotoIdentifiers(
        in album: PHAssetCollection,
        expectedIDs: Set<String>,
        journalIdentifiers: [String: String],
        capturedAt: Date?
    ) -> [String: String] {
        var identifiers: [String: String] = [:]
        for (assetID, localIdentifier) in journalIdentifiers where expectedIDs.contains(assetID) {
            let result = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
            if result.firstObject != nil {
                identifiers[assetID] = localIdentifier
            }
        }
        guard identifiers.count < expectedIDs.count else { return identifiers }
        let options = PHFetchOptions()
        if let capturedAt {
            options.predicate = NSPredicate(
                format: "creationDate >= %@ AND creationDate <= %@",
                capturedAt.addingTimeInterval(-1) as NSDate,
                capturedAt.addingTimeInterval(1) as NSDate
            )
        }
        let assets = PHAsset.fetchAssets(in: album, options: options)
        assets.enumerateObjects { asset, _, _ in
            for resource in PHAssetResource.assetResources(for: asset) {
                guard resource.originalFilename.hasPrefix("ShotGuide-") else { continue }
                let stem = URL(fileURLWithPath: resource.originalFilename)
                    .deletingPathExtension()
                    .lastPathComponent
                    .replacingOccurrences(of: "ShotGuide-", with: "")
                if expectedIDs.contains(stem) {
                    identifiers[stem] = asset.localIdentifier
                }
            }
        }
        return identifiers
    }

    private nonisolated func multiPhotoResourceFilename(assetID: String, data: Data) -> String {
        let isJPEG = data.count >= 2 && data[data.startIndex] == 0xFF
            && data[data.index(after: data.startIndex)] == 0xD8
        return "ShotGuide-\(assetID).\(isJPEG ? "jpg" : "heic")"
    }

    private static func multiPhotoReadbackFailure(
        takeID: String,
        roles: [String],
        photoCount: Int,
        originalCount: Int,
        horizonRoll: String
    ) -> String {
        [
            "state=failed",
            "take_id=\(takeID)",
            "selected=\(roles.joined(separator: ","))",
            "staged=\(roles.joined(separator: ","))",
            "saved=",
            "savedCount=0",
            "photos=\(photoCount)",
            "expectedPhotos=\(roles.count)",
            "originalPhotos=\(originalCount)",
            "photoAssets=",
            "artifactPath=unavailable",
            "artifactManifest=unavailable",
            "horizonRollRadians=\(horizonRoll)",
            "failures=1"
        ].joined(separator: ";")
    }

    private static func validateMultiPhotoAssetReadback(
        _ value: String,
        expectedRoles: [String]
    ) throws {
        let entries = value.split(separator: ",").map(String.init)
        guard entries.count == expectedRoles.count else {
            throw CaptureError.saveFailed("Photos did not return every captured MultiPhoto role.")
        }
        for role in expectedRoles {
            guard let entry = entries.first(where: { $0.hasPrefix(role + ":") }),
                  !entry.contains(":missing"),
                  let dimensions = entry.split(separator: ":").dropFirst().first?.split(separator: "x"),
                  dimensions.count == 2,
                  let width = Int(dimensions[0]), width > 0,
                  let height = Int(dimensions[1]), height > 0,
                  let bytesField = entry.split(separator: ":").first(where: { $0.hasPrefix("bytes=") }),
                  let bytes = Int(bytesField.dropFirst("bytes=".count)), bytes > 0 else {
                throw CaptureError.saveFailed("Photos returned an incomplete pixel or image-data readback for \(role).")
            }
        }
    }

    private func exportMultiPhotoPhotoResources(
        takeID: String,
        originalIdentifiers: [String: String],
        correctedIdentifiers: [String: String]
    ) async throws -> String {
        guard Set(originalIdentifiers.keys) == Set(correctedIdentifiers.keys),
              !originalIdentifiers.isEmpty,
              Set(originalIdentifiers.values).count == originalIdentifiers.count,
              Set(correctedIdentifiers.values).count == correctedIdentifiers.count else {
            throw CaptureError.saveFailed("The current MultiPhoto take is missing original or corrected Photos identifiers.")
        }
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let relativeDirectory = "MPHZN27001/\(takeID)"
        let outputDirectory = documents.appendingPathComponent(relativeDirectory, isDirectory: true)
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        var resourceRows: [[String: String]] = []

        for role in originalIdentifiers.keys.sorted() {
            for (kind, name, identifier) in [
                ("original", "\(role)-original", originalIdentifiers[role]),
                ("result", "\(role)-result", correctedIdentifiers[role])
            ] {
                guard let identifier,
                      let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject,
                      let resource = PHAssetResource.assetResources(for: asset).first(where: { $0.type == .photo }) else {
                    throw CaptureError.saveFailed("Photos is missing the \(name) resource for this take.")
                }
                let ext = URL(fileURLWithPath: resource.originalFilename).pathExtension
                guard !ext.isEmpty else {
                    throw CaptureError.saveFailed("Photos returned a resource without a file extension for \(name).")
                }
                let destination = outputDirectory.appendingPathComponent("\(name).\(ext)")
                let options = PHAssetResourceRequestOptions()
                options.isNetworkAccessAllowed = false
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    PHAssetResourceManager.default().writeData(
                        for: resource,
                        toFile: destination,
                        options: options
                    ) { error in
                        if let error { continuation.resume(throwing: error) }
                        else { continuation.resume() }
                    }
                }
                let attributes = try FileManager.default.attributesOfItem(atPath: destination.path)
                guard let byteCount = attributes[.size] as? NSNumber, byteCount.intValue > 0 else {
                    throw CaptureError.saveFailed("Photos exported an empty resource for \(name).")
                }
                resourceRows.append([
                    "role": role,
                    "kind": kind,
                    "separateDerivative": String(kind == "result"
                        && identifier != originalIdentifiers[role]),
                    "photoLibraryIdentifier": identifier,
                    "file": destination.lastPathComponent,
                    "photosOriginalFilename": resource.originalFilename,
                    "pixelWidth": String(asset.pixelWidth),
                    "pixelHeight": String(asset.pixelHeight),
                    "bytes": String(byteCount.intValue)
                ])
            }
        }
        let manifest: [String: Any] = [
            "schema_version": 1,
            "take_id": takeID,
            "resource_count": resourceRows.count,
            "resources": resourceRows
        ]
        guard resourceRows.count == originalIdentifiers.count * 2 else {
            throw CaptureError.saveFailed("Photos resource export was incomplete for this take.")
        }
        let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        try manifestData.write(to: outputDirectory.appendingPathComponent("manifest.json"), options: .atomic)
        return relativeDirectory
    }

    private func readMultiPhotoPhotoLibraryAssets(
        identifiers: [String: String],
        rolesByAssetID: [String: String]
    ) async -> String {
        guard !identifiers.isEmpty else { return "" }
        var entries: [String] = []
        for (assetID, localIdentifier) in identifiers.sorted(by: { $0.key < $1.key }) {
            let role = rolesByAssetID[assetID] ?? assetID
            guard let asset = PHAsset.fetchAssets(
                withLocalIdentifiers: [localIdentifier],
                options: nil
            ).firstObject else {
                entries.append("\(role):missing")
                continue
            }
            let imageReadback = await requestMultiPhotoAssetImageReadback(for: asset)
            entries.append([
                role,
                "\(asset.pixelWidth)x\(asset.pixelHeight)",
                "orientation=\(imageReadback.orientation)",
                "bytes=\(imageReadback.bytes)"
            ].joined(separator: ":"))
        }
        return entries.joined(separator: ",")
    }

    private func requestMultiPhotoAssetImageReadback(
        for asset: PHAsset
    ) async -> (orientation: UInt32, bytes: Int) {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.version = .current
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = false
            PHImageManager.default().requestImageDataAndOrientation(
                for: asset,
                options: options
            ) { data, _, orientation, _ in
                continuation.resume(returning: (
                    orientation: orientation.rawValue,
                    bytes: data?.count ?? 0
                ))
            }
        }
    }

    private func ensureMultiPhotoAlbum() async throws -> PHAssetCollection {
        let title = "ShotGuide MultiCam"
        if let existing = fetchPhotoAlbum(named: title) { return existing }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
        }
        guard let created = fetchPhotoAlbum(named: title) else {
            throw CaptureError.saveFailed("ShotGuide MultiCam 앨범을 만들 수 없습니다.")
        }
        return created
    }

    private func fetchPhotoAlbum(named title: String) -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "localizedTitle = %@", title)
        return PHAssetCollection.fetchAssetCollections(
            with: .album,
            subtype: .albumRegular,
            options: options
        ).firstObject
    }

    private func persistMultiPhotoManifest(
        _ result: MultiPhotoMemoryResult,
        photoLibraryIdentifiers: [String: String],
        photoLibraryFailures: [String: String],
        outputStoragePolicy: CaptureOutputStoragePolicy,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) throws -> URL {
        let root = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = root
            .appendingPathComponent("ShotGuide", isDirectory: true)
            .appendingPathComponent("MultiPhoto", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let url = directory.appendingPathComponent("\(result.take.takeID).json")
        let manifest = StoredMultiPhotoManifest(
            take: result.take,
            captureManifest: result.manifest,
            photoLibraryIdentifiers: photoLibraryIdentifiers,
            photoLibraryFailures: photoLibraryFailures,
            outputStoragePolicy: outputStoragePolicy,
            captureMetadata: metadataSnapshot,
            savedAt: Date()
        )
        try CameraPrivacySanitizer.sanitizedJSONData(manifest).write(to: url, options: .atomic)
        return url
    }

    private func makeMultiPhotoThumbnails(
        _ result: MultiPhotoMemoryResult
    ) -> [MultiCameraRole: UIImage] {
        var thumbnails: [MultiCameraRole: UIImage] = [:]
        for asset in result.take.assets {
            let derivative = result.manifest.derivedAssets.first {
                $0.originalAssetID == asset.id
            }
            let data = derivative.flatMap { result.dataByDerivedAssetID[$0.id] }
                ?? result.dataByAssetID[asset.id]
            guard let data,
                  let source = CGImageSourceCreateWithData(data as CFData, nil) else { continue }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 640
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                options as CFDictionary
            ) else { continue }
            thumbnails[asset.role] = UIImage(cgImage: image)
        }
        return thumbnails
    }

    private func currentLUTSelectionSnapshot(
        allowsCreativeEffect: Bool = true
    ) -> CameraLUTSelectionSnapshot {
        if allowsCreativeEffect, supportsRegionalLUT {
            if let regional = activeRegionalLUT, regional.hasEffect {
                let cube = regional.personIntensity > 0 ? regional.person ?? regional.background : regional.background
                if let cube {
                    let item = CameraLUTItem(cube: cube)
                    return CameraLUTSelectionSnapshot(identifier: item.id, intensity: 1, item: item)
                }
            }
            let preference = regionalLUTPreference
            if !preference.usesRegions, preference.allIntensity > 0,
               let item = availableLUTs.first(where: { $0.id == preference.allIdentifier && !$0.isIdentity }) {
                return CameraLUTSelectionSnapshot(identifier: item.id, intensity: preference.allIntensity, item: item)
            }
            return CameraLUTSelectionSnapshot(identifier: "identity", intensity: 0, item: nil)
        }
        let intensity = min(max(lutIntensity, 0), 1)
        guard allowsCreativeEffect,
              selectedLUTIdentifier != "identity",
              intensity > 0,
              let item = availableLUTs.first(where: { $0.id == selectedLUTIdentifier }) else {
            return CameraLUTSelectionSnapshot(
                identifier: "identity",
                intensity: 0,
                item: nil
            )
        }
        return CameraLUTSelectionSnapshot(
            identifier: item.id,
            intensity: intensity,
            item: item
        )
    }

    private func captureMetadataSnapshot(
        capturedAt: Date = Date(),
        mediaFields: [String: String] = [:]
    ) -> CaptureMetadataSnapshot {
        let commonFields = [
            "mode": settings.mode.rawValue,
            "orientation": cameraOrientationState.interfaceOrientation.rawValue,
            "rotationAngle": String(cameraOrientationState.videoRotationAngle)
        ]
        return CaptureMetadataSnapshot.current(
            capturedAt: capturedAt,
            location: settings.locationTaggingEnabled
                ? locationService.snapshot(at: capturedAt)
                : nil,
            mediaFields: commonFields.merging(mediaFields) { _, new in new }
        )
    }

    private func dualCaptureStagingRoot() throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("ShotGuide/DualCaptures", isDirectory: true)
    }

    private func stageSingleVideoForDeferredSave(
        _ sourceURL: URL,
        moveSource: Bool = false
    ) throws -> (url: URL, directory: URL) {
        let directory = try dualCaptureStagingRoot()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stableURL = directory.appendingPathComponent(sourceURL.lastPathComponent)
        if moveSource {
            try FileManager.default.moveItem(at: sourceURL, to: stableURL)
        } else {
            try FileManager.default.copyItem(at: sourceURL, to: stableURL)
        }
        return (stableURL, directory)
    }

    private func persistPendingDualCapturePhotoSave(
        _ journal: PendingDualCapturePhotoSave,
        directory: URL
    ) throws {
        let sourceURLs = journal.videoURLs
            + journal.audioURLs
            + (journal.audioRenderPlan?.unusedRouteSources.map(\.sourceURL) ?? [])
            + (journal.audioRenderPlan?.finalMixSources.map(\.sourceURL) ?? [])
        guard !journal.videoURLs.isEmpty,
              sourceURLs.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
            throw CaptureError.saveFailed("사진 보관함 저장 또는 오디오 처리 원본이 없습니다.")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(journal).write(
            to: directory.appendingPathComponent("photo-library-pending.json"),
            options: .atomic
        )
    }

    private func removePendingDualCapturePhotoSave(at directory: URL) {
        try? FileManager.default.removeItem(
            at: directory.appendingPathComponent("photo-library-pending.json")
        )
    }

    private func loadPendingDualCapturePhotoSaves() -> [
        (directory: URL, job: PendingDualCapturePhotoSave)
    ] {
        guard let applicationSupport = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else { return [] }
        let shotGuideRoot = applicationSupport.appendingPathComponent("ShotGuide", isDirectory: true)
        let entries = ["DualCaptures", "DualAspectCaptures", "DualAspect"].flatMap { name in
            (try? FileManager.default.contentsOfDirectory(
                at: shotGuideRoot.appendingPathComponent(name, isDirectory: true),
                includingPropertiesForKeys: [.isDirectoryKey]
            )) ?? []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return entries.compactMap { directory in
            guard let values = try? directory.resourceValues(forKeys: [.isDirectoryKey]),
                  values.isDirectory == true else { return nil }
            let journalURL = directory.appendingPathComponent("photo-library-pending.json")
            guard let data = try? Data(contentsOf: journalURL),
                  let job = try? decoder.decode(PendingDualCapturePhotoSave.self, from: data),
                  !job.videoURLs.isEmpty else {
                return nil
            }
            let sourceURLs = job.videoURLs
                + job.audioURLs
                + (job.dualAspectProcessingPlan.map { [$0.sourceURL] } ?? [])
                + (job.audioRenderPlan?.unusedRouteSources.map(\.sourceURL) ?? [])
                + (job.audioRenderPlan?.finalMixSources.map(\.sourceURL) ?? [])
            guard sourceURLs.allSatisfy({
                FileManager.default.fileExists(atPath: $0.path)
            }) else { return nil }
            return (directory: directory, job: job)
        }.sorted {
            $0.directory.path < $1.directory.path
        }
    }

    private func saveDualCaptureArtifacts(
        videoURLs: [URL],
        audioURLs: [URL],
        directory: URL,
        metadataSnapshot: CaptureMetadataSnapshot?,
        pendingAudioRenderPlan: DualCaptureAudioRenderPlan?,
        failures: [String: String],
        deferUntilForeground: Bool,
        pendingDualAspectProcessingPlan: PendingDualAspectProcessingPlan? = nil
    ) async -> DualCapturePhotoSaveSummary {
        let renderFailures = Dictionary(uniqueKeysWithValues: failures.map {
            ("render:\($0.key)", $0.value)
        })
        var job = PendingDualCapturePhotoSave(
            videoURLs: videoURLs,
            audioURLs: audioURLs,
            metadataSnapshot: metadataSnapshot,
            audioRenderPlan: pendingAudioRenderPlan,
            dualAspectProcessingPlan: pendingDualAspectProcessingPlan,
            failures: renderFailures
        )
        do {
            try persistPendingDualCapturePhotoSave(job, directory: directory)
            CameraDiagnostics.shared.record("multicam_photo_library_save_journaled", fields: [
                "video_count": String(job.videoURLs.count),
                "audio_count": String(job.audioURLs.count),
                "render_pending": String(job.audioRenderPlan != nil),
                "dual_aspect_processing_pending": String(job.dualAspectProcessingPlan != nil)
            ])
        } catch {
            CameraDiagnostics.shared.record(
                error: error,
                event: "multicam_photo_library_save_journal_failed"
            )
            return DualCapturePhotoSaveSummary(job)
        }
        if deferUntilForeground {
            CameraDiagnostics.shared.record("multicam_photo_library_save_deferred", fields: [
                "video_count": String(job.videoURLs.count),
                "audio_count": String(job.audioURLs.count),
                "reason": "background",
                "dual_aspect_processing_pending": String(job.dualAspectProcessingPlan != nil)
            ])
            return DualCapturePhotoSaveSummary(job)
        }
        job = await savePendingDualCaptureArtifacts(job, directory: directory)
        if job.isComplete {
            removePendingDualCapturePhotoSave(at: directory)
            CameraDiagnostics.shared.record("multicam_photo_library_save_completed", fields: [
                "video_count": String(job.videoIdentifiers.count),
                "audio_count": String(job.audioIdentifiers.count)
            ])
        }
        return DualCapturePhotoSaveSummary(job)
    }

    private func processPendingDualAspectProcessing(
        _ pending: PendingDualCapturePhotoSave,
        directory: URL
    ) async -> PendingDualCapturePhotoSave {
        guard let plan = pending.dualAspectProcessingPlan else { return pending }
        do {
            let set = try await dualAspectProcessor.process(
                sourceURL: plan.sourceURL,
                verticalResolution: plan.appliedConfiguration?.appliedVerticalResolution
                    ?? plan.configuration.verticalResolution,
                horizontalResolution: plan.appliedConfiguration?.appliedHorizontalResolution
                    ?? plan.configuration.horizontalResolution,
                verticalFrameRate: plan.appliedConfiguration?.appliedVerticalFrameRate
                    ?? plan.configuration.verticalFrameRate,
                horizontalFrameRate: plan.appliedConfiguration?.appliedHorizontalFrameRate
                    ?? plan.configuration.horizontalFrameRate,
                verticalCenter: plan.configuration.verticalCenter.point,
                horizontalCenter: plan.configuration.appliedHorizontalCenter.point,
                sourceFraming: plan.configuration.sourceFraming,
                verticalMirrored: plan.configuration.verticalMirror,
                horizontalMirrored: plan.configuration.horizontalMirror,
                verticalOrientation: plan.configuration.verticalOrientation,
                horizontalOrientation: plan.configuration.horizontalOrientation,
                metadataSnapshot: pending.metadataSnapshot,
                rotationTimeline: plan.rotationTimeline
            )
            var verticalURL = set.vertical.fileURL
            var horizontalURL = set.horizontal.fileURL
            var processingFailures: [String: String] = [:]
            if let lutIdentifier = plan.lutIdentifier,
               lutIdentifier != "identity",
               plan.lutIntensity > 0 {
                if let item = availableLUTs.first(where: { $0.id == lutIdentifier }) {
                    do {
                        let verticalSourceURL = verticalURL
                        let horizontalSourceURL = horizontalURL
                        async let vertical = lutVideoProcessor.process(
                            sourceURL: verticalSourceURL,
                            item: item,
                            intensity: plan.lutIntensity,
                            metadataSnapshot: pending.metadataSnapshot?.addingMediaFields([
                                "outputRole": "vertical"
                            ])
                        )
                        async let horizontal = lutVideoProcessor.process(
                            sourceURL: horizontalSourceURL,
                            item: item,
                            intensity: plan.lutIntensity,
                            metadataSnapshot: pending.metadataSnapshot?.addingMediaFields([
                                "outputRole": "horizontal"
                            ])
                        )
                        let derivatives = try await (vertical, horizontal)
                        verticalURL = derivatives.0.derivativeURL
                        horizontalURL = derivatives.1.derivativeURL
                    } catch {
                        processingFailures["dualAspectProcessing.lut"] = String(describing: error)
                        CameraDiagnostics.shared.record(
                            error: error,
                            event: "dual_aspect_pending_lut_failed"
                        )
                    }
                } else {
                    processingFailures["dualAspectProcessing.lut"] = "unavailable_\(lutIdentifier)"
                    CameraDiagnostics.shared.record("dual_aspect_pending_lut_unavailable", fields: [
                        "lut_identifier": lutIdentifier
                    ])
                    // Preserve the native derivatives when an imported LUT has
                    // since been removed; the capture must still be recoverable.
                }
            }
            let processingDirectory = set.masterURL.deletingLastPathComponent()
            let syncManifestURL = processingDirectory.appendingPathComponent("sync.json")
            let syncManifest = DualAspectCommonEpochManifest(
                commonEpoch: plan.commonEpoch,
                sourcePolicy: plan.configuration.lensConfiguration.sourcePolicy,
                verticalLensID: plan.configuration.lensConfiguration.verticalLensID,
                horizontalLensID: plan.configuration.lensConfiguration.horizontalLensID,
                verticalURL: verticalURL,
                horizontalURL: horizontalURL,
                appliedConfiguration: plan.appliedConfiguration?.applyingCommonEpoch(plan.commonEpoch)
            )
            do {
                try CameraPrivacySanitizer.sanitizedJSONData(syncManifest).write(
                    to: syncManifestURL,
                    options: .atomic
                )
            } catch {
                processingFailures["dualAspectProcessing.manifest"] = String(describing: error)
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "dual_aspect_pending_manifest_failed"
                )
            }
            let processedVideoURLs = Self.videoOutputURLs(
                processed: [verticalURL, horizontalURL],
                processingOriginals: [],
                storagePolicy: .processedOnly
            )
            let photoLibraryVideoURLs = Self.videoOutputURLs(
                processed: processedVideoURLs,
                processingOriginals: [set.masterURL],
                storagePolicy: plan.outputStoragePolicy
            )
            let updated = pending.replacingDualAspectProcessing(
                with: photoLibraryVideoURLs,
                processingDirectory: processingDirectory,
                failures: processingFailures
            )
            try? persistPendingDualCapturePhotoSave(updated, directory: directory)
            CameraDiagnostics.shared.record("dual_aspect_pending_processing_completed", fields: [
                "source": plan.sourceURL.lastPathComponent,
                "vertical_resolution": "\(set.vertical.outputWidth)x\(set.vertical.outputHeight)",
                "horizontal_resolution": "\(set.horizontal.outputWidth)x\(set.horizontal.outputHeight)",
                "lut": plan.lutIdentifier ?? "identity",
                "storage_policy": plan.outputStoragePolicy.rawValue
            ])
            return updated
        } catch {
            let updated = pending.recordingDualAspectProcessing(error: String(describing: error))
            try? persistPendingDualCapturePhotoSave(updated, directory: directory)
            CameraDiagnostics.shared.record(
                error: error,
                event: "dual_aspect_pending_processing_failed",
                fields: ["source": plan.sourceURL.lastPathComponent]
            )
            return updated
        }
    }

    private func retryPendingDualCapturePhotoSavesIfNeeded() {
        guard isLifecycleActive, pendingVideoSaveTask == nil else { return }
        pendingVideoSaveTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { pendingVideoSaveTask = nil }
            _ = await CaptureProcessingQueue.shared.runPending(mode: .priorityRecovery)
            CaptureIdleScheduler.schedule()
            if isLifecycleActive { photoLibrarySync.refresh() }
        }
    }

    private struct DualCapturePhotoLibraryArtifact: Sendable {
        let url: URL
        let kind: DualCapturePhotoArtifactKind
    }

    private func savePendingDualCaptureArtifacts(
        _ pending: PendingDualCapturePhotoSave,
        directory: URL
    ) async -> PendingDualCapturePhotoSave {
        var job = pending
        let artifacts = job.pendingVideoURLs.map {
            DualCapturePhotoLibraryArtifact(url: $0, kind: .video)
        } + job.pendingAudioURLs.map {
            DualCapturePhotoLibraryArtifact(url: $0, kind: .audio)
        }
        guard !artifacts.isEmpty else { return job }

        let beganAt = ProcessInfo.processInfo.systemUptime
        let status = await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
        guard status == .authorized || status == .limited else {
            let error = CaptureError.saveFailed("사진 보관함 권한이 없습니다.")
            for artifact in artifacts {
                job = job.recording(
                    error: String(describing: error),
                    for: artifact.url,
                    kind: artifact.kind
                )
            }
            try? persistPendingDualCapturePhotoSave(job, directory: directory)
            CameraDiagnostics.shared.record(
                error: error,
                event: "multicam_photo_library_artifact_save_failed",
                fields: ["artifact_count": String(artifacts.count)]
            )
            return job
        }

        let existingIdentifiers = existingPhotoLibraryIdentifiers(
            for: artifacts,
            capturedAt: job.metadataSnapshot?.capturedAt
        )
        for artifact in artifacts {
            if let identifier = existingIdentifiers[artifact.url.path] {
                job = job.recording(
                    identifier: identifier,
                    for: artifact.url,
                    kind: artifact.kind
                )
            }
        }

        var transactionCount = 0
        var fallbackCount = 0
        for kind in [DualCapturePhotoArtifactKind.video, .audio] {
            let batch = artifacts.filter {
                $0.kind == kind
                    && (kind == .video
                        ? job.videoIdentifiers[$0.url.path]
                        : job.audioIdentifiers[$0.url.path]) == nil
            }
            guard !batch.isEmpty else { continue }
            guard !Task.isCancelled else { return job }
            do {
                transactionCount += 1
                let identifiers = try await saveMediaArtifactsToPhotoLibrary(
                    batch,
                    metadataSnapshot: job.metadataSnapshot
                )
                for artifact in batch {
                    if let identifier = identifiers[artifact.url.path] {
                        job = job.recording(
                            identifier: identifier,
                            for: artifact.url,
                            kind: artifact.kind
                        )
                    } else {
                        job = job.recording(
                            error: "photo_library_readback_failed",
                            for: artifact.url,
                            kind: artifact.kind
                        )
                    }
                }
                do {
                    try persistPendingDualCapturePhotoSave(job, directory: directory)
                } catch {
                    CameraDiagnostics.shared.record(
                        error: error,
                        event: "multicam_photo_library_journal_update_failed",
                        fields: ["kind": kind.rawValue]
                    )
                }
                CameraDiagnostics.shared.record("multicam_photo_library_batch_saved", fields: [
                    "kind": kind.rawValue,
                    "artifact_count": String(batch.count)
                ])
            } catch {
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "multicam_photo_library_batch_fallback",
                    fields: [
                        "kind": kind.rawValue,
                        "artifact_count": String(batch.count)
                    ]
                )
                for artifact in batch {
                    guard !Task.isCancelled else { return job }
                    fallbackCount += 1
                    do {
                        transactionCount += 1
                        let identifiers = try await saveMediaArtifactsToPhotoLibrary(
                            [artifact],
                            metadataSnapshot: job.metadataSnapshot
                        )
                        guard let identifier = identifiers[artifact.url.path] else {
                            throw CaptureError.saveFailed(
                                "미디어의 사진 보관함 저장 결과를 확인할 수 없습니다."
                            )
                        }
                        job = job.recording(
                            identifier: identifier,
                            for: artifact.url,
                            kind: artifact.kind
                        )
                    } catch {
                        job = job.recording(
                            error: String(describing: error),
                            for: artifact.url,
                            kind: artifact.kind
                        )
                        CameraDiagnostics.shared.record(
                            error: error,
                            event: "multicam_photo_library_artifact_save_failed",
                            fields: [
                                "kind": artifact.kind.rawValue,
                                "filename": artifact.url.lastPathComponent
                            ]
                        )
                    }
                    try? persistPendingDualCapturePhotoSave(job, directory: directory)
                }
            }
        }
        CameraDiagnostics.shared.record("multicam_photo_library_save_timing", fields: [
            "artifact_count": String(artifacts.count),
            "existing_count": String(existingIdentifiers.count),
            "transaction_count": String(transactionCount),
            "fallback_count": String(fallbackCount),
            "elapsed_milliseconds": String(
                format: "%.3f",
                max(0, ProcessInfo.processInfo.systemUptime - beganAt) * 1_000
            )
        ])
        return job
    }

    private func saveMediaArtifactsToPhotoLibrary(
        _ artifacts: [DualCapturePhotoLibraryArtifact],
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> [String: String] {
        guard !artifacts.isEmpty else { return [:] }
        var identifiers: [String: String] = [:]
        try await PHPhotoLibrary.shared().performChanges {
            for artifact in artifacts {
                let request = PHAssetCreationRequest.forAsset()
                request.creationDate = metadataSnapshot?.capturedAt
                request.location = metadataSnapshot?.photoLibraryLocation
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = Self.photoLibraryOriginalFilename(for: artifact.url)
                options.shouldMoveFile = false
                request.addResource(
                    with: artifact.kind == .video ? .video : .audio,
                    fileURL: artifact.url,
                    options: options
                )
                if let placeholder = request.placeholderForCreatedAsset {
                    identifiers[artifact.url.path] = placeholder.localIdentifier
                }
            }
        }
        let readback = PHAsset.fetchAssets(
            withLocalIdentifiers: Array(identifiers.values),
            options: nil
        )
        var confirmedIdentifiers = Set<String>()
        readback.enumerateObjects { asset, _, _ in
            confirmedIdentifiers.insert(asset.localIdentifier)
        }
        let confirmed = identifiers.filter { confirmedIdentifiers.contains($0.value) }
        CameraPerformanceProbe.shared.saved(Array(confirmed.values))
        return confirmed
    }

    nonisolated static func photoLibraryOriginalFilename(for url: URL) -> String {
        let canonicalPath = url.standardizedFileURL.path
        let digest = SHA256.hash(data: Data(canonicalPath.utf8))
            .prefix(10)
            .map { String(format: "%02x", $0) }
            .joined()
        let stem = String(url.deletingPathExtension().lastPathComponent.prefix(80))
        let suffix = url.pathExtension.isEmpty ? "" : ".\(url.pathExtension)"
        return "ShotGuide-\(digest)-\(stem)\(suffix)"
    }

    private func existingPhotoLibraryIdentifiers(
        for artifacts: [DualCapturePhotoLibraryArtifact],
        capturedAt: Date?
    ) -> [String: String] {
        guard let capturedAt else { return [:] }
        let pathByFilename = Dictionary(uniqueKeysWithValues: artifacts.map {
            (Self.photoLibraryOriginalFilename(for: $0.url), $0.url.path)
        })
        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "creationDate >= %@ AND creationDate <= %@",
            capturedAt.addingTimeInterval(-0.5) as NSDate,
            capturedAt.addingTimeInterval(0.5) as NSDate
        )
        let assets = PHAsset.fetchAssets(with: options)
        var identifiers: [String: String] = [:]
        assets.enumerateObjects { asset, _, _ in
            for resource in PHAssetResource.assetResources(for: asset) {
                guard let path = pathByFilename[resource.originalFilename] else { continue }
                identifiers[path] = asset.localIdentifier
            }
        }
        return identifiers
    }

    @discardableResult
    private func saveVideosToPhotoLibrary(
        _ urls: [URL],
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> [String] {
        guard !urls.isEmpty else { return [] }
        let status = await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
        guard status == .authorized || status == .limited else {
            throw CaptureError.saveFailed("사진 보관함 권한이 없습니다.")
        }
        var identifiers: [String] = []
        var mutationError: Error?
        try await PHPhotoLibrary.shared().performChanges {
            for url in urls {
                let request = PHAssetCreationRequest.forAsset()
                request.creationDate = metadataSnapshot?.capturedAt
                request.location = metadataSnapshot?.photoLibraryLocation
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = url.lastPathComponent
                options.shouldMoveFile = false
                request.addResource(with: .video, fileURL: url, options: options)
                guard let placeholder = request.placeholderForCreatedAsset else {
                    mutationError = CaptureError.saveFailed("동영상 자산 식별자를 만들 수 없습니다.")
                    return
                }
                identifiers.append(placeholder.localIdentifier)
            }
        }
        if let mutationError { throw mutationError }
        let readback = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        guard readback.count == identifiers.count else {
            throw CaptureError.saveFailed("동영상의 사진 보관함 저장 결과를 확인할 수 없습니다.")
        }
        CameraPerformanceProbe.shared.saved(identifiers)
        return identifiers
    }

    /// ASPCDEF1: completes a standard video take whose stop returned before the
    /// aspect crop. Only the cropped file reaches Photos. If the crop fails, the
    /// take stays uncropped in app storage, is not saved, and the error is shown.
    private func scheduleDeferredAspectCrop(
        for result: CaptureResult,
        shouldSaveToPhotos: Bool,
        wantsPhotoLibrarySave: Bool,
        permitsAutomaticDenoiseCopy: Bool,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) {
        guard let sourceURL = result.fileURL,
              let aspect = result.metadata["aspectCropAspect"].flatMap(CameraAspectRatio.init(rawValue:))
        else { return }
        let forceLandscape = result.metadata["aspectCropForceLandscape"] == "true"
        let startedAt = ProcessInfo.processInfo.systemUptime
        Task { [weak self] in
            var files: Set<URL> = [sourceURL]
            do {
                let croppedURL = try await CameraCaptureService.applyVideoAspectCropIfNeeded(
                    at: sourceURL,
                    aspect: aspect,
                    forceLandscape: forceLandscape,
                    strict: true
                )
                files.insert(croppedURL)
                let cropSeconds = ProcessInfo.processInfo.systemUptime - startedAt
                CameraDiagnostics.shared.record("deferred_aspect_crop_finished", fields: [
                    "aspect": aspect.rawValue,
                    "seconds": String(format: "%.2f", cropSeconds)
                ])
                guard let self else { return }
                var metadata = result.metadata
                for key in ["aspectCropPending", "aspectCropAspect", "aspectCropForceLandscape"] {
                    metadata[key] = nil
                }
                metadata["aspectCropDeferred"] = "completed"
                var finalURL = croppedURL
                var savedToPhotos = false
                if shouldSaveToPhotos {
                    _ = try await self.saveVideosToPhotoLibrary([croppedURL], metadataSnapshot: metadataSnapshot)
                    savedToPhotos = true
                }
                if permitsAutomaticDenoiseCopy {
                    do {
                        let derivativeURL = try await self.denoisedVideoProcessor.process(
                            sourceURL: croppedURL,
                            metadataSnapshot: metadataSnapshot
                        )
                        files.insert(derivativeURL)
                        if shouldSaveToPhotos {
                            _ = try await self.saveVideosToPhotoLibrary([derivativeURL], metadataSnapshot: metadataSnapshot)
                        }
                        metadata["nativeVideoURL"] = croppedURL.path
                        metadata["denoisedVideoURL"] = derivativeURL.path
                        metadata["videoNoiseReduction"] = "temporal_v1"
                        metadata["audioNoiseReduction"] = "disabled"
                        finalURL = derivativeURL
                    } catch {
                        CameraDiagnostics.shared.record(error: error, event: "video_denoise_derivative_failed")
                    }
                }
                let completed = CaptureResult(
                    kind: result.kind,
                    fileURL: finalURL,
                    mode: result.mode,
                    capturedAt: result.capturedAt,
                    metadata: metadata,
                    savedToPhotos: savedToPhotos
                )
                // Staging is removed only once the Photos copy exists, as on the
                // non-deferred path. A take that was not requested for Photos may go too.
                var published = completed
                if savedToPhotos || !wantsPhotoLibrarySave {
                    if await self.removeCaptureStaging(files: files, directories: []) {
                        published = self.captureResultWithoutLocalMedia(completed)
                    }
                }
                if self.recentResult?.fileURL == sourceURL {
                    self.recentResult = published
                    self.scheduleRecentVideoThumbnail(for: published)
                }
            } catch {
                CameraDiagnostics.shared.record(error: error, event: "deferred_aspect_crop_failed", fields: [
                    "aspect": aspect.rawValue
                ])
                self?.publishError(error)
            }
        }
    }

    private func removeCaptureStaging(
        files: Set<URL>,
        directories: Set<URL>
    ) async -> Bool {
        let verifySoakRoot = requestedReliabilitySoakProfile != nil
        let residualCounts = await Task.detached(priority: .utility) {
            for file in files {
                try? FileManager.default.removeItem(at: file)
            }
            for directory in directories.sorted(by: { $0.path.count > $1.path.count }) {
                try? FileManager.default.removeItem(at: directory)
            }
            let remainingRootEntries: Int
            if verifySoakRoot {
                let roots = Set(directories.map { $0.deletingLastPathComponent() })
                remainingRootEntries = roots.reduce(into: 0) { count, root in
                    count += (try? FileManager.default.contentsOfDirectory(
                        at: root,
                        includingPropertiesForKeys: nil
                    ).count) ?? 0
                }
            } else {
                remainingRootEntries = 0
            }
            return (
                files.filter { FileManager.default.fileExists(atPath: $0.path) }.count,
                directories.filter { FileManager.default.fileExists(atPath: $0.path) }.count,
                remainingRootEntries
            )
        }.value
        let fields = [
            "file_count": String(files.count),
            "directory_count": String(directories.count),
            "remaining_file_count": String(residualCounts.0),
            "remaining_directory_count": String(residualCounts.1),
            "remaining_soak_root_entry_count": String(residualCounts.2)
        ]
        let removed = residualCounts.0 == 0
            && residualCounts.1 == 0
            && (!verifySoakRoot || residualCounts.2 == 0)
        CameraDiagnostics.shared.record(
            removed ? "capture_staging_removed" : "capture_staging_removal_failed",
            fields: fields
        )
        return removed
    }

    private func captureResultWithoutLocalMedia(_ result: CaptureResult) -> CaptureResult {
        var metadata = result.metadata
        for key in [
            "frontVideoURL", "backVideoURL", "vertical9x16URL", "horizontal16x9URL",
            "masterURL", "frontLUTVideoURL", "backLUTVideoURL", "nativeVideoURL",
            "lutVideoURL", "audioURL", "audioStemURLs", "unusedAudioCompanionURLs",
            "syncManifestURL", "dualAspectManifestURL", "pipVideoURL", "finalMixAudioURL",
            "denoisedVideoURL"
        ] {
            metadata.removeValue(forKey: key)
        }
        metadata["localStagingRemoved"] = "true"
        return CaptureResult(
            kind: result.kind,
            data: result.data,
            fileURL: nil,
            pairedVideoURL: nil,
            mode: result.mode,
            capturedAt: result.capturedAt,
            metadata: metadata,
            photoPayload: result.photoPayload,
            savedToPhotos: result.savedToPhotos
        )
    }

    private func recordQualitySampleIfEnabled() {
        guard qualityLabEnabled, let pixelBuffer = sensorDriver.currentPixelBuffer() else { return }
        let frames = sensorDriver.recentPixelBuffers()
        Task { [weak self] in
            guard let self else { return }
            do {
                let options = processingOptions
                if let burst = await burstMerger.merge(pixelBuffers: frames), burst.decision.accepted {
                    let decision = CameraQualityPolicy.decision(requested: options.quality)
                    let metadata = FrameProcessingMetadata(
                        inputWidth: CVPixelBufferGetWidth(pixelBuffer),
                        inputHeight: CVPixelBufferGetHeight(pixelBuffer),
                        decision: decision,
                        appliedFeatures: ["shotguide_multiframe_registration", "shotguide_multiframe_average"],
                        portraitDepthApplied: false,
                        pipeline: .shotGuideBurst
                    )
                    let mergedResult = FrameProcessingResult(image: burst.image, metadata: metadata)
                    try qualityLab.record(original: pixelBuffer, processed: mergedResult)
                } else {
                    let result = try frameProcessor.process(
                        pixelBuffer: pixelBuffer,
                        options: options
                    )
                    try qualityLab.record(original: pixelBuffer, processed: result)
                }
            } catch {
                publishError(error)
            }
        }
    }

    private func updateAccessState(from error: Error) {
        hasActiveCaptureSession = false
        activeCaptureGraph = .none
        switch error {
        case CaptureError.cameraRestricted:
            accessState = .restricted
        case CaptureError.cameraDenied:
            accessState = .denied
        default:
            accessState = .unavailable
            publishError(error)
        }
        if isCameraUIOnly {
            // BOOTSPD001: restricted-camera UI still loads its library thumbnail.
            photoLibrarySync.start()
            // MDMUIX1001: fixture choices describe UI, never actual device support.
            capability = CameraUIOnlyPreview.fixtureCapability
            capability.supportsMultiPhoto = true
            isBusy = false
            isModeTransitioning = false
            lastError = nil
            CameraLaunchJournal.markClean()
            CameraDiagnostics.shared.record("camera_ui_only_entered", fields: [
                "access_state": String(describing: accessState),
                "capability_source": "ui_fixture",
                "capture_enabled": "false"
            ])
        }
    }

    private func publishError(_ error: Error) {
        let description = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        CameraDiagnostics.shared.record(error: error, event: "camera_error_presented", fields: [
            "mode": settings.mode.rawValue,
            "position": settings.position.rawValue,
            "access_state": String(describing: accessState)
        ])
        let diagnosticID = String(CameraDiagnostics.shared.sessionIdentifier.prefix(8))
        lastError = "\(description)\nDiagnostic ID: \(diagnosticID)"
    }

    private func publishDiagnosticsStatus(_ message: String) {
        diagnosticsExportStatus = message
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, diagnosticsExportStatus == message else { return }
            diagnosticsExportStatus = nil
        }
    }

    private func monitorDiagnosticsUpload(at url: URL) {
        diagnosticsUploadTask?.cancel()
        guard isLifecycleActive else { return }
        diagnosticsUploadTask = Task.detached(priority: .utility) {
            var elapsedSeconds = 0
            for (index, interval) in ShotGuideDiagnosticsICloudExporter.uploadPollIntervals.enumerated() {
                do {
                    try await Task.sleep(for: .seconds(interval))
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                elapsedSeconds += interval
                let status = ShotGuideDiagnosticsICloudExporter.uploadStatus(at: url)
                CameraDiagnostics.shared.record("diagnostics_icloud_upload_status", fields: [
                    "filename": url.lastPathComponent,
                    "is_ubiquitous": String(status.isUbiquitousItem),
                    "is_uploading": String(status.isUploading),
                    "is_uploaded": String(status.isUploaded),
                    "error": status.errorDescription ?? "none",
                    "phase": status.phase.rawValue,
                    "terminal": String(status.phase == .uploaded || status.phase == .failed),
                    "poll_index": String(index + 1),
                    "elapsed_seconds": String(elapsedSeconds)
                ])
                switch status.phase {
                case .uploaded:
                    CameraDiagnostics.shared.record("diagnostics_icloud_upload_completed", fields: [
                        "filename": url.lastPathComponent,
                        "elapsed_seconds": String(elapsedSeconds)
                    ])
                    return
                case .failed:
                    CameraDiagnostics.shared.record("diagnostics_icloud_upload_failed", fields: [
                        "filename": url.lastPathComponent,
                        "elapsed_seconds": String(elapsedSeconds),
                        "error": status.errorDescription ?? "unknown"
                    ])
                    return
                case .notUbiquitous, .uploading, .pending:
                    continue
                }
            }
            CameraDiagnostics.shared.record("diagnostics_icloud_upload_deferred", fields: [
                "filename": url.lastPathComponent,
                "elapsed_seconds": String(elapsedSeconds),
                "reason": "saved_to_icloud_drive_sync_continues"
            ])
        }
    }

    private func updateSystemCameraContext() {
        let context = ShotGuideCameraContext(
            cameraPosition: settings.position.rawValue,
            mode: settings.mode.rawValue
        )
        Task {
            try? await ShotGuideCameraCaptureIntent.updateAppContext(context)
        }
    }

    private func observeSessionNotifications() {
        let notifications = NotificationCenter.default
        sessionObservers = [
            notifications.addObserver(forName: .shotGuideCompositionCompleted, object: nil, queue: .main) { [weak self] notification in
                guard let jobID = notification.object as? UUID else { return }
                Task { @MainActor [weak self] in
                    guard let self, recentResult?.metadata["processingJobID"] == jobID.uuidString else { return }
                    schedulePriorityVideoProcessing(jobID: jobID)
                }
            },
            notifications.addObserver(
                forName: AVCaptureSession.wasInterruptedNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                Task { @MainActor [weak self] in
                    let reason = (notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber)?
                        .stringValue ?? "unknown"
                    let isCurrent = self?.isCurrentSession(notification.object) == true
                    var fields = [
                        "session": self?.sessionName(for: notification.object) ?? "unknown",
                        "reason": reason,
                        "is_current": String(isCurrent)
                    ]
                    if let session = notification.object as? AVCaptureSession {
                        fields["session_running"] = String(session.isRunning)
                        fields["session_interrupted"] = String(session.isInterrupted)
                    }
                    CameraDiagnostics.shared.record(
                        "capture_session_interrupted",
                        fields: fields
                    )
                    guard let self, isCurrent, self.isLifecycleActive else { return }
                    if self.isRecording {
                        CameraDiagnostics.shared.record("recording_interruption_finalize_requested", fields: [
                            "mode": self.settings.mode.rawValue,
                            "reason": reason
                        ])
                        self.stopRecording(deferPhotoLibrarySave: true)
                    } else if self.recordingStartTask != nil {
                        CameraDiagnostics.shared.record("recording_start_cancelled_for_interruption", fields: [
                            "mode": self.settings.mode.rawValue,
                            "reason": reason
                        ])
                        self.recordingStartTask?.cancel()
                    }
                }
            },
            notifications.addObserver(
                forName: AVCaptureSession.interruptionEndedNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    var fields = [
                        "session": self.sessionName(for: notification.object),
                        "finalization_in_flight": String(self.recordingFinalizeTask != nil)
                    ]
                    if let session = notification.object as? AVCaptureSession {
                        fields["session_running"] = String(session.isRunning)
                        fields["session_interrupted"] = String(session.isInterrupted)
                    }
                    CameraDiagnostics.shared.record(
                        "capture_session_interruption_ended",
                        fields: fields
                    )
                    guard self.isLifecycleActive else { return }
                    if self.recordingFinalizeTask != nil {
                        self.interruptionRecoveryPending = true
                        CameraDiagnostics.shared.record(
                            "capture_session_interruption_recovery_deferred",
                            fields: ["reason": "recording_finalization"]
                        )
                        return
                    }
                    self.resumePreview()
                }
            },
            notifications.addObserver(
                forName: AVCaptureSession.runtimeErrorNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                Task { @MainActor [weak self] in
                    let isCurrent = self?.isCurrentSession(notification.object) == true
                    var fields = [
                        "session": self?.sessionName(for: notification.object) ?? "unknown",
                        "is_current": String(isCurrent)
                    ]
                    if let error = notification.userInfo?[AVCaptureSessionErrorKey] as? Error {
                        fields["error"] = error.localizedDescription
                        fields["error_domain"] = (error as NSError).domain
                        fields["error_code"] = String((error as NSError).code)
                        if let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError {
                            fields["underlying_domain"] = underlying.domain
                            fields["underlying_code"] = String(underlying.code)
                            fields["underlying_error"] = underlying.localizedDescription
                        }
                    }
                    CameraDiagnostics.shared.record(
                        isCurrent ? "capture_session_runtime_error" : "capture_session_stale_runtime_error",
                        fields: fields
                    )
#if targetEnvironment(simulator)
                    let isDemoMode = ProcessInfo.processInfo.arguments.contains("-ShotGuideCameraDemo")
#else
                    let isDemoMode = false
#endif
                    guard let self,
                          !isDemoMode,
                          self.isLifecycleActive,
                          isCurrent else { return }
                    let runtimeError = notification.userInfo?[AVCaptureSessionErrorKey] as? NSError
                    if self.isRecording || self.recordingFinalizeTask != nil {
                        self.recordingRuntimeRecoveryError = runtimeError
                            ?? NSError(domain: AVFoundationErrorDomain, code: AVError.unknown.rawValue)
                        CameraDiagnostics.shared.record("recording_runtime_error_finalize_requested", fields: [
                            "mode": self.settings.mode.rawValue
                        ])
                        if self.recordingFinalizeTask == nil { self.stopRecording(deferPhotoLibrarySave: true) }
                        return
                    }
                    if self.recordingStartTask != nil {
                        CameraDiagnostics.shared.record("recording_start_cancelled_for_runtime_error", fields: [
                            "mode": self.settings.mode.rawValue
                        ])
                        self.recordingStartTask?.cancel()
                    }
                    if self.activeCaptureGraph == .multiPhoto,
                       self.multiPhotoProgress?.stage == .capturing {
                        CameraDiagnostics.shared.record(
                            "multi_photo_runtime_recovery_deferred_during_capture"
                        )
                        return
                    }
                    let isHorizonGraphError = runtimeError.map { error in
                        Self.shouldRecoverVideoAfterHorizonGraphError(
                            error: error as NSError,
                            settings: self.settings
                        )
                    } ?? false
                    if !isHorizonGraphError, let runtimeError {
                        self.publishError(runtimeError)
                    }
                    Task { await self.captureService.invalidateSensorRegistry(reason: "runtime_error") }
                    self.recoverFromRuntimeError(horizonGraphError: isHorizonGraphError, runtimeError: runtimeError)
                }
            },
            notifications.addObserver(
                forName: UIDevice.orientationDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.updatePhysicalDeviceOrientation() }
            },
            notifications.addObserver(
                forName: UIScene.didActivateNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.updateVideoRotation() }
            },
            notifications.addObserver(
                forName: UIScene.willEnterForegroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.updateVideoRotation() }
            },
            notifications.addObserver(
                forName: UIApplication.didReceiveMemoryWarningNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.sensorDriver.discardBufferedFrames()
                    self?.dualFrontSensorDriver.discardBufferedFrames()
                    self?.dualBackSensorDriver.discardBufferedFrames()
                    if self?.settings.mode == .multiPhoto, self?.isBusy != true {
                        self?.multiPhotoThumbnails.removeAll(keepingCapacity: false)
                    }
                    self?.handleDualResourcePressure(memoryWarning: true)
                }
            },
            notifications.addObserver(
                forName: ProcessInfo.thermalStateDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleDualResourcePressure(memoryWarning: false)
                }
            }
        ]
    }

    nonisolated static func shouldRecoverVideoAfterHorizonGraphError(
        error: NSError,
        settings: ShotGuideCaptureSettings
    ) -> Bool {
        error.domain == AVFoundationErrorDomain
            && (error.code == AVError.sessionHardwareCostOverage.rawValue
                || error.code == AVError.unknown.rawValue)
            && settings.mode == .video
            && settings.horizonLockMode.isEnabled
    }

    private func recoverFromRuntimeError(horizonGraphError: Bool, runtimeError: NSError? = nil) {
        if let runtimeError, runtimeError.domain == AVFoundationErrorDomain,
           runtimeError.code == AVError.mediaServicesWereReset.rawValue {
            recoverCameraGraph(after: runtimeError, source: "media_services_reset", fallbackSettings: settings)
            return
        }
        if horizonGraphError {
            let fallback = Self.settingsAfterHorizonLockFailure(
                settings,
                unlockedFrameRate: settings.frameRate
            )
            CameraDiagnostics.shared.record("horizon_lock_graph_error_recovery", fields: [
                "resolution": settings.videoResolution.rawValue,
                "frame_rate": String(settings.frameRate),
                "fallback_mode": fallback.mode.rawValue
            ])
            publishDiagnosticsStatus(
                "Horizon Lock was disabled after a camera error. Restoring Video."
            )
            recoverCameraGraph(
                after: CaptureError.cameraUnavailable,
                source: "runtime_error_horizon_graph",
                fallbackSettings: fallback
            )
            return
        }
        // CRTFX1015A: preserve the actual audio/session failure in recovery logs.
        recoverCameraGraph(after: runtimeError.map { $0 as Error } ?? CaptureError.cameraUnavailable,
                           source: "runtime_error")
    }

    private func recoverCameraGraph(
        after error: Error,
        source: String,
        fallbackSettings: ShotGuideCaptureSettings? = nil
    ) {
        // A pending Horizon Lock probe may have captured the same photo settings
        // used by recovery. Invalidate it before any recovery guard so it cannot
        // re-apply Video after the graph has fallen back to Photo.
        invalidateHorizonLockPreflight()
        guard isLifecycleActive, !isRecording else { return }
        guard !isGraphRecoveryInProgress else {
            CameraDiagnostics.shared.record("camera_graph_recovery_coalesced", fields: [
                "source": source
            ])
            return
        }
        guard runtimeRecoveryAttempts < 2 else {
            // WHTSCR926B: normal recovery is exhausted. Before blanking the
            // surface (white screen), try once in a light safe mode so a device
            // that cannot sustain the restored heavy mode still gets a preview.
            if !hasAttemptedSafeModeFallback, settings.mode != .photo {
                hasAttemptedSafeModeFallback = true
                runtimeRecoveryAttempts = 0
                var safe = settings
                safe.mode = .photo
                safe.position = .back
                safe.lensID = nil
                safe.livePhotoEnabled = false
                CameraDiagnostics.shared.record("camera_graph_recovery_safe_mode_fallback", fields: [
                    "source": source,
                    "from_mode": settings.mode.rawValue
                ])
                recoverCameraGraph(after: error, source: "\(source)_safe_mode", fallbackSettings: safe)
                return
            }
            hasActiveCaptureSession = false
            activeCaptureGraph = .none
            accessState = .unavailable
            isModeTransitioning = false
            CameraDiagnostics.shared.record("camera_graph_recovery_exhausted", fields: [
                "source": source
            ])
            let pendingRecordingStart = recordingStartTask
            pendingRecordingStart?.cancel()
            let previousShutdown = shutdownTask
            shutdownTask = Task { [self] in
                await previousShutdown?.value
                await pendingRecordingStart?.value
                await resetAllCaptureResources(reason: "graph_recovery_exhausted")
            }
            return
        }

        runtimeRecoveryAttempts += 1
        isGraphRecoveryInProgress = true
        isModeTransitioning = true
        hasActiveCaptureSession = false
        activeCaptureGraph = .none
        lifecycleGeneration &+= 1
        let previousStartup = startupTask
        startupTask?.cancel()
        startupTask = nil
        let pendingRecordingStart = recordingStartTask
        pendingRecordingStart?.cancel()
        let previousShutdown = shutdownTask
        var fallback = fallbackSettings ?? settings
        if fallbackSettings == nil {
            fallback.mode = .photo
            fallback.position = .back
            fallback.lensID = nil
            fallback.livePhotoEnabled = false
        }
        settings = fallback
        Self.saveSettings(fallback)
        updateSystemCameraContext()
        shutdownTask = Task { [self] in
            await previousShutdown?.value
            await previousStartup?.value
            // RECICL1005: complete old recording cleanup before the new graph owns its services.
            await pendingRecordingStart?.value
            await resetAllCaptureResources(reason: "graph_error_\(source)")
        }
        CameraDiagnostics.shared.record("camera_graph_recovery_started", fields: [
            "attempt": String(runtimeRecoveryAttempts),
            "source": source,
            "error": error.localizedDescription
        ])
        startCapture()
    }

    private func refreshResourceHealth() {
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-ShotGuideCameraDemo") {
            resourceHealth = .unavailable
            return
        }
#endif
        let diagnostics = CameraDiagnostics.shared
        let health = CameraResourceHealth.evaluate(
            snapshot: diagnostics.runtimeResourceSnapshot.map { snapshot in
                CameraResourceHealthSnapshot(
                    thermalState: snapshot.thermalState,
                    memoryPressure: snapshot.memoryPressure,
                    cameraHardwareCost: snapshot.cameraHardwareCost,
                    cameraSystemPressureCost: snapshot.cameraSystemPressureCost,
                    droppedFrameCount: snapshot.droppedFrameCount,
                    writerBackPressureCount: snapshot.writerBackPressureCount
                )
            },
            plan: diagnostics.resourceAllocationPlan.flatMap { plan in
                guard let tier = DeviceResourceAllocationTier(rawValue: plan.tier.rawValue) else {
                    return nil
                }
                return CameraResourceHealthPlan(tier: tier)
            },
            thermalStateOverride: Self.thermalStateName(ProcessInfo.processInfo.thermalState)
        )
        resourceHealth = health
        let warningState: String?
        if health.thermalState == "critical" {
            warningState = "thermal_critical"
        } else if health.memoryPressure.lowercased() == "critical" {
            warningState = "memory_critical"
        } else {
            warningState = nil
        }
        if warningState != lastThermalWarningState {
            lastThermalWarningState = warningState
            thermalWarningMessage = warningState.map { state in
                state == "memory_critical"
                    ? "Memory is critically low. Saving your recording before stopping."
                    : "Your device is too hot. Saving your recording before stopping."
            }
        }
        let now = Date()
        if resourceHistory.last?.health != health {
            resourceHistory.append(CameraResourceHistorySample(timestamp: now, health: health))
        }
        let cutoff = now.addingTimeInterval(-5 * 60)
        resourceHistory.removeAll { $0.timestamp < cutoff }
    }

    private func handleDualResourcePressure(memoryWarning: Bool) {
        CameraDiagnostics.shared.refreshRuntimeResourceState()
        refreshResourceHealth()
        let criticalWarning = resourceHealth.shouldPresentWarning
        let pressureToken = CameraResourcePressureToken(
            lifecycleGeneration: lifecycleGeneration,
            recordingEpoch: recordingEpoch
        )
        if settings.mode == .multiPhoto,
           activeCaptureGraph == .single,
           !criticalWarning,
           resourceAllows(.multiPhotoCapture),
           !isBusy,
           !isRecording {
            CameraDiagnostics.shared.record("multi_photo_resource_recovery_requested", fields: [
                "resource_plan": resourceAllocationPlanReadbackValue
            ])
            applySettings(settings, requiresReconfiguration: true)
            return
        }
        if settings.mode == .multiPhoto, activeCaptureGraph == .multiPhoto {
            // Keep the persistent rear preview alive through the warning band.
            // Disabling every preview delegate as soon as the health level leaves
            // stable made the UI look frozen while no recording was active. Stop
            // delivery only for an actual critical thermal/memory condition.
            let shouldThrottlePreview = resourceHealth.thermalState == "critical"
                || resourceHealth.memoryPressure.lowercased() == "critical"
            let reason = memoryWarning
                ? "memory_warning"
                : "\(resourceHealth.level.rawValue):\(resourceHealth.thermalState)"
            CameraDiagnostics.shared.record("multi_photo_preview_resource_policy_requested", fields: [
                "throttled": String(shouldThrottlePreview),
                "reason": reason,
                "health": resourceHealth.accessibilityValue
            ])
            if settings.multiCamProcessingMode == .softwareAndHardware,
               shouldThrottlePreview {
                resetMultiPhotoCompositionPreview(
                    state: "throttled_thermal_or_memory",
                    reason: "resource_throttled"
                )
            }
            Task { [weak self] in
                guard let self else { return }
                guard pressureToken.matches(
                    lifecycleGeneration: lifecycleGeneration,
                    recordingEpoch: recordingEpoch
                ), settings.mode == .multiPhoto else { return }
                await multiPhotoCaptureService.setPreviewResourceThrottled(
                    shouldThrottlePreview,
                    reason: reason
                )
            }
        }
        guard settings.usesMultiCamSession else {
            if criticalWarning, isRecording, !isBusy {
                CameraDiagnostics.shared.record("recording_thermal_warning_finalize_requested", fields: [
                    "mode": settings.mode.rawValue,
                    "thermal_state": resourceHealth.thermalState,
                    "recording_elapsed_seconds": String(format: "%.1f", recordingDuration)
                ])
                stopRecording(deferPhotoLibrarySave: true)
            }
            return
        }
        Task { [weak self] in
            guard let self else { return }
            let decision = await multiCamService.handleResourcePressure(memoryWarning: memoryWarning)
            guard !Task.isCancelled,
                  pressureToken.matches(
                      lifecycleGeneration: lifecycleGeneration,
                      recordingEpoch: recordingEpoch
                  ),
                  settings.usesMultiCamSession else {
                CameraDiagnostics.shared.record("resource_pressure_decision_stale_ignored", fields: [
                    "event_lifecycle_generation": String(pressureToken.lifecycleGeneration),
                    "current_lifecycle_generation": String(lifecycleGeneration),
                    "event_recording_epoch": String(pressureToken.recordingEpoch),
                    "current_recording_epoch": String(recordingEpoch)
                ])
                return
            }
            dualHighCostPreviewEnabled = decision.usesHighCostPreview
            applyPreviewFrameDeliveryPolicy(for: settings)
            let decisionThermalWarning = decision.reasons.contains("thermal_critical")
            if isRecording,
               !isBusy,
               decision.shouldSafelyFinishRecording || criticalWarning || decisionThermalWarning {
                let shouldDeferPhotoLibrarySave = criticalWarning || decisionThermalWarning
                CameraDiagnostics.shared.record(
                    shouldDeferPhotoLibrarySave
                        ? "multicam_recording_thermal_warning_finalize_requested"
                        : "multicam_recording_safe_finish_requested",
                    fields: [
                        "tier": decision.tier.rawValue,
                        "reasons": decision.reasons.joined(separator: ","),
                        "thermal_state": Self.thermalStateName(ProcessInfo.processInfo.thermalState),
                        "recording_elapsed_seconds": String(format: "%.1f", recordingDuration)
                    ]
                )
                stopRecording(deferPhotoLibrarySave: shouldDeferPhotoLibrarySave)
            }
        }
    }

    func dismissThermalWarning() {
        thermalWarningMessage = nil
    }

    private func sessionName(for object: Any?) -> String {
        if let session = object as? AVCaptureSession {
            if session === multiPhotoCaptureService.session { return "multi_photo" }
            if session === dualPreviewSession { return "multicam" }
            if session === previewSession { return "single" }
        }
        return "unknown"
    }

    private func isCurrentSession(_ object: Any?) -> Bool {
        guard let session = object as? AVCaptureSession else { return false }
        if activeCaptureGraph == .multiPhoto {
            return session === multiPhotoCaptureService.session
        }
        if activeCaptureGraph == .multiCam { return session === dualPreviewSession }
        return session === previewSession
    }

    func updateInterfaceOrientation(_ interfaceOrientation: UIInterfaceOrientation) {
        guard let orientation = Self.cameraInterfaceOrientation(from: interfaceOrientation) else { return }
        latestInterfaceOrientation = orientation
        locationService.updateHeadingOrientation(UIDevice.current.orientation)
        guard !hasValidPhysicalDeviceOrientation else { return }
        lastValidInterfaceOrientation = orientation
        updateVideoRotation(preferredOrientation: orientation)
    }

    private func updatePhysicalDeviceOrientation() {
        let physicalOrientation: CameraPhysicalOrientation
        if let testOrientation = Self.uiTestPhysicalOrientationOverride(
            arguments: ProcessInfo.processInfo.arguments
        ) {
            physicalOrientation = testOrientation
        } else {
            guard let deviceOrientation = Self.physicalOrientation(from: UIDevice.current.orientation) else {
                return
            }
            physicalOrientation = deviceOrientation
        }
        hasValidPhysicalDeviceOrientation = true
        let changed = physicalDeviceOrientation != physicalOrientation
        physicalDeviceOrientation = physicalOrientation
        locationService.updateHeadingOrientation(UIDevice.current.orientation)
        let captureOrientation = Self.cameraInterfaceOrientation(from: physicalOrientation)
        lastValidInterfaceOrientation = captureOrientation
        if changed {
            CameraDiagnostics.shared.record("camera_physical_orientation_changed", fields: [
                "physical_orientation": physicalOrientation.rawValue,
                "mode_text_rotation": String(physicalOrientation.modeTextRotationAngle)
            ])
            recordDualAspectRotationSample(
                for: physicalOrientation,
                sourceTimestamp: dualAspectPreviewSensorDriver.currentPresentationTimestamp()
            )
        }
        updateVideoRotation(preferredOrientation: captureOrientation)
        if changed,
           settings.mode == .dualAspect,
           dualAspectPreviewConfiguration.lensConfiguration.sourcePolicy == .independentSensors,
           !isRecording,
           !isBusy,
           !dualAspectConfigurationMutationBlocked {
            var configuration = dualAspectPreviewConfiguration
            reconcileDualAspectFormat(for: .vertical, configuration: &configuration)
            reconcileDualAspectFormat(for: .horizontal, configuration: &configuration)
            if configuration != dualAspectPreviewConfiguration {
                updateDualAspectPreviewConfiguration(configuration)
            }
        }
    }

    private func applyVideoRotation(
        for state: CameraOrientationState,
        physicalOrientation: CameraPhysicalOrientation,
        overrides: [MultiCameraRole: Double]? = nil
    ) async {
        guard isCurrentOrientationApplication(state, physicalOrientation: physicalOrientation) else {
            return
        }
        let rotationOverrides = overrides ?? sensorRotationOverrides()
        let angle = CGFloat(state.videoRotationAngle)
        await captureService.setVideoRotationAngle(
            angle,
            physicalOrientation: physicalOrientation,
            usesHorizonLevelRotation: !state.isLocked,
            sensorRotationOverrides: settings.mode == .dualAspect ? [:] : rotationOverrides
        )
        guard isCurrentOrientationApplication(state, physicalOrientation: physicalOrientation) else {
            return
        }
        await multiCamService.setRecordingRotationAngle(
            angle,
            physicalOrientation: physicalOrientation,
            fixedCanvasPreviewRotation: orientationLock == .automatic && !settings.horizonLockMode.isEnabled
                ? CGFloat(CameraCaptureService.portraitCanvasVideoPreviewAngle) : nil,
            frontRotationOverride: dualPaneRotation(for: .front).videoRotationAngle,
            backRotationOverride: dualPaneRotation(for: .back).videoRotationAngle
        )
        guard isCurrentOrientationApplication(state, physicalOrientation: physicalOrientation) else {
            return
        }
        await dualAspectLensService.setRotationAngle(
            angle,
            physicalOrientation: physicalOrientation,
            usesHorizonLevelRotation: !state.isLocked,
            sensorRotationOverrides: [:]
        )
        guard isCurrentOrientationApplication(state, physicalOrientation: physicalOrientation) else {
            return
        }
        await multiPhotoCaptureService.setVideoRotationAngle(
            angle,
            physicalOrientation: physicalOrientation,
            usesHorizonLevelRotation: !state.isLocked,
            fixedCanvasPreviewRotation: UIDevice.current.userInterfaceIdiom == .phone
                && orientationLock == .automatic
                ? CGFloat(CameraCaptureService.portraitCanvasVideoPreviewAngle) : nil,
            sensorRotationOverrides: rotationOverrides
        )
    }

    private func sensorRotationOverrides() -> [MultiCameraRole: Double] {
        if settings.mode == .video, settings.videoCaptureFraming == .landscape { return [:] }
        return Dictionary(uniqueKeysWithValues: sensorRotations.compactMap { role, rotation in
            rotation.videoRotationAngle.map { (role, $0) }
        })
    }

    private func applyMultiPhotoResolutionOverrides() async {
        refreshMultiPhotoSupportedResolutions()
        let dimensions = Dictionary(uniqueKeysWithValues: multiPhotoResolutions.map { role, resolution in
            (role, MultiPhotoDimensions(width: resolution.width, height: resolution.height))
        })
        let pixelCounts = Dictionary(uniqueKeysWithValues: multiPhotoResolutions.map { role, resolution in
            (role, resolution.pixelCount)
        })
        await multiPhotoCaptureService.setPhotoResolutionOverrides(
            dimensions,
            maximumPhotoPixelCounts: pixelCounts
        )
    }

    private func refreshMultiPhotoSupportedResolutions() {
        multiPhotoSupportedResolutions = Dictionary(uniqueKeysWithValues: multiPhotoRoles.map { role in
            let resolutions = multiPhotoCaptureService
                .supportedPhotoDimensions(for: role)
                .map { CapturePhotoResolution(width: $0.width, height: $0.height) }
            return (role, CapturePhotoResolution.sortedUnique(resolutions))
        })
        var updated = multiPhotoResolutions
        for role in multiPhotoRoles {
            guard let supported = multiPhotoSupportedResolutions[role],
                  let maximum = supported.last else { continue }
            let requested = updated[role] ?? settings.photoResolution
            guard !supported.contains(requested) else { continue }
            updated[role] = maximum
            UserDefaults.standard.set(maximum.rawValue, forKey: Self.multiPhotoResolutionDefaultsKey(for: role))
            CameraDiagnostics.shared.record("multi_photo_resolution_reconciled", fields: [
                "role": role.rawValue, "requested": requested.rawValue, "applied": maximum.rawValue
            ])
        }
        if updated != multiPhotoResolutions { multiPhotoResolutions = updated }
        refreshMultiPhotoPreparedResolutions()
    }

    private func refreshMultiPhotoPreparedResolutions() {
        multiPhotoPreparedResolutions = Dictionary(uniqueKeysWithValues: multiPhotoRoles.compactMap { role in
            let requested = multiPhotoResolution(for: role)
            guard let size = multiPhotoCaptureService.plannedPhotoDimensions(
                for: role,
                requested: MultiPhotoDimensions(width: requested.width, height: requested.height),
                maximumPixelCount: requested.pixelCount
            ) else { return nil }
            return (role, CGSize(width: size.width, height: size.height))
        })
    }

    private func isCurrentOrientationApplication(
        _ state: CameraOrientationState,
        physicalOrientation: CameraPhysicalOrientation
    ) -> Bool {
        state.epoch == cameraOrientationState.epoch
            && physicalOrientation == appliedPhysicalDeviceOrientation
    }

    private func updateVideoRotation(preferredOrientation: CameraInterfaceOrientation? = nil) {
        let orientation = effectiveInterfaceOrientation(preferredOrientation: preferredOrientation)
        let isLocked = orientationLock != .automatic || ((settings.mode == .video || settings.mode == .cinematic) && settings.horizonLockMode.isEnabled)
        guard !isRecording, recordingStartTask == nil, recordingFinalizeTask == nil, !captureTaskCoordinator.hasTask else {
            CameraDiagnostics.shared.record("camera_orientation_deferred_during_capture", fields: [
                "interface_orientation": orientation.rawValue,
                "rotation_angle": String(orientation.videoRotationAngle),
                "epoch": String(cameraOrientationState.epoch)
            ])
            return
        }
        guard orientation != cameraOrientationState.interfaceOrientation
            || isLocked != cameraOrientationState.isLocked
            || physicalDeviceOrientation != appliedPhysicalDeviceOrientation else { return }
        orientationEpoch &+= 1
        let state = CameraOrientationState(
            interfaceOrientation: orientation,
            epoch: orientationEpoch,
            isLocked: isLocked
        )
        cameraOrientationState = state
        appliedPhysicalDeviceOrientation = physicalDeviceOrientation
        videoRotationAngle = CGFloat(state.videoRotationAngle)
        CameraDiagnostics.shared.record("camera_orientation_applied", fields: [
            "interface_orientation": orientation.rawValue,
            "rotation_angle": String(state.videoRotationAngle),
            "epoch": String(state.epoch),
            "locked": String(state.isLocked)
        ])
        let physicalOrientation = appliedPhysicalDeviceOrientation
        Task { [weak self] in
            guard let self else { return }
            await applyVideoRotation(
                for: state,
                physicalOrientation: physicalOrientation
            )
        }
    }

    var levelHapticsAllowed: Bool {
        // BUBHAP1003: guide the bubble in recording modes too; microphone haptics are allowed by ShotGuideApp.
        !isBusy && !isModeTransitioning && !captureTaskCoordinator.hasTask
            && recordingStartTask == nil && recordingFinalizeTask == nil
    }

    func setVideoCaptureFraming(_ value: VideoCaptureFraming) {
        guard settings.mode == .video, !isRecording, !isBusy, !isModeTransitioning,
              recordingStartTask == nil, recordingFinalizeTask == nil else { return }
        var updated = settings
        updated.videoCaptureFraming = value
        if value == .landscape { updated.aspectRatio = .fourByThree }
        applySettings(updated)
    }

    func setOrientationLock(_ lock: CameraOrientationLock) {
        guard !isRecording, recordingStartTask == nil, recordingFinalizeTask == nil, orientationLock != lock else {
            return
        }
        orientationLock = lock
    }

    func sensorRotation(for role: MultiCameraRole) -> CameraSensorRotation {
        sensorRotations[role] ?? .automatic
    }

    var activeSensorRole: MultiCameraRole {
        sensorRole(for: settings.position, lensID: settings.lensID)
    }

    func dualSensorRole(for pane: MultiCamPreviewPane) -> MultiCameraRole {
        let lensID = pane == .front ? settings.dualFrontLensID : settings.dualBackLensID
        let position = capability.lenses.first(where: { $0.id == lensID })?.position
            ?? (pane == .front ? .front : .back)
        return sensorRole(for: position, lensID: lensID)
    }

    var dualBackSensorRole: MultiCameraRole { dualSensorRole(for: .back) }

    func dualPaneRotation(for pane: MultiCamPreviewPane) -> CameraSensorRotation {
        dualPaneRotations[pane] ?? sensorRotation(for: dualSensorRole(for: pane))
    }

    func dualPaneRotationAngle(for pane: MultiCamPreviewPane) -> CGFloat {
        CGFloat(dualPaneRotation(for: pane).videoRotationAngle ?? Double(videoRotationAngle))
    }

    func setDualPaneRotation(_ rotation: CameraSensorRotation, pane: MultiCamPreviewPane) {
        guard !isRecording, !isBusy, recordingStartTask == nil else { return }
        dualPaneRotations[pane] = rotation
        if Self.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) {
            UserDefaults.standard.set(rotation.rawValue, forKey: "camera.multicam.rotation.\(pane.rawValue)")
        }
        orientationEpoch &+= 1
        let state = CameraOrientationState(
            interfaceOrientation: cameraOrientationState.interfaceOrientation,
            epoch: orientationEpoch,
            isLocked: cameraOrientationState.isLocked
        )
        cameraOrientationState = state
        let physical = appliedPhysicalDeviceOrientation
        Task { [weak self] in
            guard let self else { return }
            await applyVideoRotation(for: state, physicalOrientation: physical)
            guard isCurrentOrientationApplication(state, physicalOrientation: physical) else { return }
            orientationApplicationRevision &+= 1
        }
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
        guard !isRecording, !isBusy, !isModeTransitioning else { return }
        var updated = settings
        if pane == .front { updated.dualFrontLensID = lensID }
        else { updated.dualBackLensID = lensID }
        dualSensorSelectionGeneration &+= 1
        let generation = dualSensorSelectionGeneration
        Task { [weak self] in
            guard let self else { return }
            if !ProcessInfo.processInfo.arguments.contains("-ShotGuideCameraDemo") {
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

    func previewRotationAngle(for role: MultiCameraRole) -> CGFloat {
        let fixedPhotoCanvas = settings.mode.isPhotoMode && orientationLock == .automatic
            && UIDevice.current.userInterfaceIdiom == .phone
        let automaticAngle = settings.mode == .video || settings.mode == .cinematic || fixedPhotoCanvas
            ? CameraCaptureService.portraitCanvasVideoPreviewAngle
            : Double(videoRotationAngle)
        if settings.usesUprightHorizonVideoRaster
            || (settings.mode == .video && settings.videoCaptureFraming == .landscape) {
            return CGFloat(automaticAngle)
        }
        return CGFloat(sensorRotation(for: role).videoRotationAngle ?? automaticAngle)
    }

    func setSensorRotation(_ rotation: CameraSensorRotation, for role: MultiCameraRole) {
        guard !isRecording,
              recordingStartTask == nil,
              recordingFinalizeTask == nil,
              !captureTaskCoordinator.hasTask else { return }
        var updated = sensorRotations
        updated[role] = rotation
        sensorRotations = updated
        let defaultsKey = Self.sensorRotationDefaultsKey(for: role)
        UserDefaults.standard.set(rotation.rawValue, forKey: defaultsKey)
        orientationEpoch &+= 1
        let state = CameraOrientationState(
            interfaceOrientation: cameraOrientationState.interfaceOrientation,
            epoch: orientationEpoch,
            isLocked: cameraOrientationState.isLocked
        )
        cameraOrientationState = state
        let physicalOrientation = appliedPhysicalDeviceOrientation
        let overrides = sensorRotationOverrides()
        Task { [weak self] in
            guard let self else { return }
            await applyVideoRotation(
                for: state,
                physicalOrientation: physicalOrientation,
                overrides: overrides
            )
            guard isCurrentOrientationApplication(state, physicalOrientation: physicalOrientation) else {
                return
            }
            orientationApplicationRevision &+= 1
        }
    }

    var multiPhotoPreviewCaptureResolutions: [MultiCameraRole: CGSize] {
        multiPhotoPreparedResolutions.merging(multiPhotoAppliedResolutions) { _, applied in applied }
    }

    func multiPhotoResolution(for role: MultiCameraRole) -> CapturePhotoResolution {
        multiPhotoResolutions[role] ?? settings.photoResolution
    }

    func supportedMultiPhotoResolutions(for role: MultiCameraRole) -> [CapturePhotoResolution] {
        multiPhotoSupportedResolutions[role] ?? []
    }

    func setMultiPhotoResolution(_ resolution: CapturePhotoResolution, for role: MultiCameraRole) {
        guard !isRecording,
              recordingStartTask == nil,
              recordingFinalizeTask == nil,
              !captureTaskCoordinator.hasTask else { return }
        if let supported = multiPhotoSupportedResolutions[role],
           !supported.isEmpty,
           !supported.contains(resolution) { return }
        var updated = multiPhotoResolutions
        updated[role] = resolution
        multiPhotoResolutions = updated
        multiPhotoAppliedResolutions[role] = nil
        refreshMultiPhotoPreparedResolutions()
        CameraDiagnostics.shared.record("multi_photo_resolution_selected", fields: [
            "role": role.rawValue, "resolution": resolution.rawValue
        ])
        UserDefaults.standard.set(
            resolution.rawValue,
            forKey: Self.multiPhotoResolutionDefaultsKey(for: role)
        )
        Task { [weak self] in
            guard let self else { return }
            await applyMultiPhotoResolutionOverrides()
        }
    }

    private func sensorRole(
        for position: CameraLensPosition,
        lensID: String?
    ) -> MultiCameraRole {
        guard position == .back else { return .front }
        let kind = lensID.flatMap { id in capability.lenses.first(where: { $0.id == id })?.kind }
        switch kind {
        case .ultraWide: return .backUltraWide
        case .telephoto: return .backTelephoto
        default: return .backWide
        }
    }

    private func effectiveDeviceOrientation() -> UIDeviceOrientation {
        let interfaceOrientation: CameraInterfaceOrientation
        if isRecording || recordingStartTask != nil || recordingFinalizeTask != nil {
            interfaceOrientation = recordingOrientationState?.interfaceOrientation
                ?? cameraOrientationState.interfaceOrientation
        } else if captureTaskCoordinator.hasTask {
            interfaceOrientation = captureOrientationState?.interfaceOrientation
                ?? cameraOrientationState.interfaceOrientation
        } else {
            interfaceOrientation = effectiveInterfaceOrientation()
        }
        switch interfaceOrientation {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeRight
        case .landscapeRight: return .landscapeLeft
        }
    }

    private func effectiveInterfaceOrientation(
        preferredOrientation: CameraInterfaceOrientation? = nil
    ) -> CameraInterfaceOrientation {
        if let preferredOrientation {
            lastValidInterfaceOrientation = preferredOrientation
        } else if hasValidPhysicalDeviceOrientation {
            lastValidInterfaceOrientation = Self.cameraInterfaceOrientation(
                from: physicalDeviceOrientation
            )
        } else if let sceneOrientation = sceneInterfaceOrientation() {
            latestInterfaceOrientation = sceneOrientation
            lastValidInterfaceOrientation = sceneOrientation
        } else if let latestInterfaceOrientation {
            lastValidInterfaceOrientation = latestInterfaceOrientation
        } else if let deviceOrientation = deviceInterfaceOrientation() {
            latestInterfaceOrientation = deviceOrientation
            lastValidInterfaceOrientation = deviceOrientation
        }

        if (settings.singleCameraMode == .video || settings.mode == .cinematic || settings.usesMultiCamSession), settings.horizonLockMode.isEnabled {
            if horizonLockActivationOrientation == nil { horizonLockActivationOrientation = lastValidInterfaceOrientation }
            settings.horizonLockCaptureOrientation = horizonLockActivationOrientation
            return horizonLockActivationOrientation ?? lastValidInterfaceOrientation
        }
        switch orientationLock {
        case .portrait:
            return .portrait
        case .landscape:
            return lastValidInterfaceOrientation.isLandscape
                ? lastValidInterfaceOrientation
                : .landscapeRight
        case .automatic:
            return lastValidInterfaceOrientation
        }
    }

    private func sceneInterfaceOrientation() -> CameraInterfaceOrientation? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive }
            ?? scenes.first { $0.activationState == .foregroundInactive }
            ?? scenes.first
        guard let scene else { return nil }
        return Self.cameraInterfaceOrientation(from: scene.effectiveGeometry.interfaceOrientation)
    }

    private func deviceInterfaceOrientation() -> CameraInterfaceOrientation? {
        switch UIDevice.current.orientation {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeRight
        case .landscapeRight: return .landscapeLeft
        default: return nil
        }
    }

    private static func cameraInterfaceOrientation(
        from orientation: UIInterfaceOrientation
    ) -> CameraInterfaceOrientation? {
        switch orientation {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        default: return nil
        }
    }

    private static func physicalOrientation(
        from orientation: UIDeviceOrientation
    ) -> CameraPhysicalOrientation? {
        switch orientation {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        default: return nil
        }
    }

    private static func uiTestPhysicalOrientationOverride(
        arguments: [String]
    ) -> CameraPhysicalOrientation? {
        guard arguments.contains("-ShotGuideUITestOrientation"),
              let index = arguments.firstIndex(of: "-ShotGuideUITestPhysicalOrientation"),
              arguments.indices.contains(index + 1) else { return nil }
        return CameraPhysicalOrientation(rawValue: arguments[index + 1])
    }

    private static func cameraInterfaceOrientation(
        from orientation: CameraPhysicalOrientation
    ) -> CameraInterfaceOrientation {
        switch orientation {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeRight
        case .landscapeRight: return .landscapeLeft
        }
    }

    private static func purgeUITestCaptureStagingIfRequested(arguments: [String]) {
        guard arguments.contains("-ShotGuideUITestSoak"),
              arguments.contains("-ShotGuideUITestSkipPhotoSave"),
              arguments.contains("-ShotGuideUITestPurgeCaptureStaging"),
              let applicationSupport = try? FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
              ) else { return }
        let root = applicationSupport.appendingPathComponent(
            "ShotGuide/DualCaptures",
            isDirectory: true
        )
        let entryCount = (try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil
        ).count) ?? 0
        do {
            if FileManager.default.fileExists(atPath: root.path) {
                try FileManager.default.removeItem(at: root)
            }
            CameraDiagnostics.shared.record("reliability_soak_staging_purged", fields: [
                "entry_count": String(entryCount),
                "remaining": String(FileManager.default.fileExists(atPath: root.path))
            ])
        } catch {
            CameraDiagnostics.shared.record(
                error: error,
                event: "reliability_soak_staging_purge_failed",
                fields: ["entry_count": String(entryCount)]
            )
        }
    }

    private static func videoThumbnail(at url: URL) async -> UIImage? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let asset = AVURLAsset(url: url)
        guard let videoTrack = try? await asset.loadTracks(withMediaType: .video),
              !videoTrack.isEmpty else { return nil }
        let duration = try? await asset.load(.duration)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 512, height: 512)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        // The first sample of a just-finalized movie can have no decodable
        // image yet. Request a frame shortly after the start, then fall back
        // to the first frame for very short clips.
        let previewSeconds = duration.flatMap { $0.isNumeric ? min(max($0.seconds * 0.1, 0.05), 0.5) : nil } ?? 0
        let previewTime = CMTime(seconds: previewSeconds, preferredTimescale: 600)
        var result = try? await generator.image(at: previewTime)
        if result == nil {
            result = try? await generator.image(at: .zero)
        }
        guard let result else { return nil }
        return UIImage(cgImage: result.image)
    }

    private static func sensorRotationDefaultsKey(for role: MultiCameraRole) -> String {
        "camera.sensor.rotation.\(role.rawValue)"
    }

    private static func multiPhotoResolutionDefaultsKey(for role: MultiCameraRole) -> String {
        "camera.multiPhoto.resolution.\(role.rawValue)"
    }

    private static func loadSensorRotations(
        defaults: UserDefaults = .standard
    ) -> [MultiCameraRole: CameraSensorRotation] {
        Dictionary(uniqueKeysWithValues: MultiCameraRole.allCases.compactMap { role in
            guard let rawValue = defaults.string(forKey: sensorRotationDefaultsKey(for: role)),
                  let rotation = CameraSensorRotation(rawValue: rawValue) else { return nil }
            return (role, rotation)
        })
    }

    private static func loadMultiPhotoResolutions(
        defaults: UserDefaults = .standard
    ) -> [MultiCameraRole: CapturePhotoResolution] {
        Dictionary(uniqueKeysWithValues: MultiCameraRole.allCases.compactMap { role in
            guard let rawValue = defaults.string(forKey: multiPhotoResolutionDefaultsKey(for: role)),
                  let resolution = CapturePhotoResolution(rawValue: rawValue) else { return nil }
            return (role, resolution)
        })
    }

    private func observeModePreferences() {
        guard modePreferencesEnabled else { return }
        if let error = CameraModeSettingsStore.shared.loadError {
            CameraDiagnostics.shared.record(error: error, event: "mode_settings_json_load_failed")
        }
        modePreferencesCoordinator.start(tracking: { [weak self] in
            guard let self else { return }
            _ = self.settings
            _ = self.sensorRotations
            _ = self.multiPhotoResolutions
            _ = self.orientationLock
            _ = self.dualPaneRotations
            _ = self.dualPreviewConfiguration
            _ = self.dualAspectPreviewConfiguration
            _ = self.multiCameraLayout
            _ = self.multiPhotoPreviewLayout
            _ = self.selectedMultiPhotoRoles
            _ = self.selectedLUTIdentifier
            _ = self.lutIntensity
            _ = self.regionalLUTRevision
        }, persist: { [weak self] in
            self?.persistModeProfile()
        })
    }

    private func persistModeProfile() {
        guard modePreferencesEnabled, !restoringModePreferences else { return }
        var profile = CameraModeSettingsProfile(settings: settings)
        profile.sensorRotations = Dictionary(uniqueKeysWithValues: sensorRotations.map { ($0.key.rawValue, $0.value) })
        profile.photoResolutions = Dictionary(uniqueKeysWithValues: multiPhotoResolutions.map { ($0.key.rawValue, $0.value) })
        profile.orientationLock = orientationLock
        profile.dualPaneRotations = Dictionary(uniqueKeysWithValues: dualPaneRotations.map { ($0.key.rawValue, $0.value) })
        profile.dualPreview = dualPreviewConfiguration
        profile.dualAspect = dualAspectPreviewConfiguration
        profile.multiCameraLayout = multiCameraLayout
        profile.multiPhotoLayout = multiPhotoPreviewLayout.rawValue
        profile.selectedPhotoRoles = selectedMultiPhotoRoles.map(\.rawValue).sorted()
        profile.lutIdentifier = selectedLUTIdentifier
        profile.lutIntensity = lutIntensity
        profile.regionalLUT = regionalLUTPreference
        let defaults = UserDefaults.standard
        let key = profile.customLayoutKey
        profile.customLayoutEnabled = (defaults.stringArray(forKey: "camera.preview.custom.enabled") ?? []).contains(key)
        profile.customRectangles = defaults.data(forKey: "camera.preview.custom.rectangles")
            .flatMap { try? JSONDecoder().decode([String: CGRect].self, from: $0) }?
            .filter { $0.key.hasPrefix(key + ".") } ?? [:]
        profile.customOrder = (defaults.dictionary(forKey: "camera.preview.custom.order") as? [String: [String]])?[key] ?? []
        profile.multiPhotoRoleOrder = defaults.stringArray(forKey: "camera.multiPhoto.roleOrder") ?? []
        do { try CameraModeSettingsStore.shared.save(profile) }
        catch { CameraDiagnostics.shared.record(error: error, event: "mode_settings_json_save_failed") }
    }

    private func restoreModeProfileExtras(_ profile: CameraModeSettingsProfile) {
        restoringModePreferences = true
        defer { restoringModePreferences = false }
        sensorRotations = Dictionary(uniqueKeysWithValues: profile.sensorRotations.compactMap {
            guard let role = MultiCameraRole(rawValue: $0.key) else { return nil }
            return (role, $0.value)
        })
        multiPhotoResolutions = Dictionary(uniqueKeysWithValues: profile.photoResolutions.compactMap {
            guard let role = MultiCameraRole(rawValue: $0.key) else { return nil }
            return (role, $0.value)
        })
        orientationLock = profile.orientationLock
        dualPaneRotations = Dictionary(uniqueKeysWithValues: profile.dualPaneRotations.compactMap {
            guard let pane = MultiCamPreviewPane(rawValue: $0.key) else { return nil }
            return (pane, $0.value)
        })
        dualPreviewConfiguration = profile.dualPreview
        dualAspectPreviewConfiguration = profile.dualAspect
        multiCameraLayout = profile.multiCameraLayout
        let layout = MultiPhotoPreviewLayout(rawValue: profile.multiPhotoLayout) ?? .rearThree
        multiPhotoPreviewLayout = [.grid2x2, .heroPlusThree].contains(layout) ? .rearThree : layout
        let allowed = Set(MultiPhotoProductionResultPolicy.allowedRoles)
        let selected = Set(profile.selectedPhotoRoles.compactMap(MultiCameraRole.init(rawValue:))).intersection(allowed)
        if !selected.isEmpty, !ProcessInfo.processInfo.arguments.contains("-ShotGuideSelectAllMultiPhotoRoles") { selectedMultiPhotoRoles = selected }
        let defaults = UserDefaults.standard
        let key = profile.customLayoutKey
        var enabled = Set(defaults.stringArray(forKey: "camera.preview.custom.enabled") ?? [])
        if profile.customLayoutEnabled { enabled.insert(key) } else { enabled.remove(key) }
        defaults.set(Array(enabled), forKey: "camera.preview.custom.enabled")
        var rectangles = defaults.data(forKey: "camera.preview.custom.rectangles")
            .flatMap { try? JSONDecoder().decode([String: CGRect].self, from: $0) } ?? [:]
        rectangles = rectangles.filter { !$0.key.hasPrefix(key + ".") }
            .merging(profile.customRectangles) { _, restored in restored }
        defaults.set(try? JSONEncoder().encode(rectangles), forKey: "camera.preview.custom.rectangles")
        var order = defaults.dictionary(forKey: "camera.preview.custom.order") as? [String: [String]] ?? [:]
        order[key] = profile.customOrder
        defaults.set(order, forKey: "camera.preview.custom.order")
        if profile.settings.mode == .multiPhoto {
            defaults.set(profile.multiPhotoRoleOrder, forKey: "camera.multiPhoto.roleOrder")
        }
        selectedLUTIdentifier = profile.lutIdentifier
        lutIntensity = profile.lutIntensity
        if let data = try? JSONEncoder().encode(profile.regionalLUT) {
            UserDefaults.standard.set(data, forKey: "camera.lut.regions.\(profile.settings.mode.rawValue)")
        }
    }

    static func loadSettings(defaults: UserDefaults = .standard) -> ShotGuideCaptureSettings {
        var settings = ShotGuideCaptureSettings.default
        settings.creatorSingleSensor = defaults.object(forKey: "camera.creator.singleSensor") == nil
            ? nil : defaults.bool(forKey: "camera.creator.singleSensor")
        settings.multiCamProcessingModeBeforeHorizon = defaults.string(forKey: "camera.video.processingModeBeforeHorizon")
            .flatMap(MultiCamProcessingMode.init(rawValue:))
        settings.videoStabilizationChoice = defaults.string(forKey: "camera.video.stabilizationChoice")
            .flatMap(VideoStabilizationChoice.init(rawValue:))
        if let mode = defaults.string(forKey: "camera.mode").flatMap(CameraMode.init(rawValue:)) {
            settings.mode = Self.migratingRemovedCameraMode(mode)
        }
        settings.depthMonitorEnabled = defaults.bool(forKey: "camera.depthMonitor")
        if let position = defaults.string(forKey: "camera.position").flatMap(CameraLensPosition.init(rawValue:)) {
            settings.position = position
        }
        let gridSelection = CameraGridSelectionMigration.resolve(
            overlaySlotRawValue: (defaults.object(forKey: "camera.overlayGridSlot") as? NSNumber)?.intValue,
            presetRawValue: defaults.string(forKey: "camera.gridPreset"),
            legacyEnabled: defaults.object(forKey: "camera.grid") as? Bool,
            nByNDimension: (defaults.object(forKey: "camera.grid.dimension") as? NSNumber)?.intValue
        )
        settings.gridPreset = gridSelection.preset
        settings.overlayGridSlot = gridSelection.overlaySlot
        settings.nByNGridDimension = gridSelection.nByNDimension
        settings.levelEnabled = defaults.object(forKey: "camera.level") as? Bool ?? settings.levelEnabled
        if defaults.object(forKey: "camera.hdr") != nil {
            settings.hdrEnabled = defaults.bool(forKey: "camera.hdr")
        }
        settings.livePhotoEnabled = defaults.object(forKey: "camera.livePhoto") as? Bool ?? settings.livePhotoEnabled
        settings.mirrorFrontCamera = defaults.object(forKey: "camera.mirrorFront") as? Bool ?? settings.mirrorFrontCamera
        settings.focusExposureLocked = defaults.object(forKey: "camera.focusExposureLocked") as? Bool ?? settings.focusExposureLocked
        // MACAUT1008: legacy macro preference is no longer read; capture is automatic.
        settings.portraitLightingEffect = defaults.string(forKey: "camera.portrait.lighting.effect").flatMap(PortraitLightingEffect.init(rawValue:)) ?? .natural
        settings.portraitLightingIntensity = min(max((defaults.object(forKey: "camera.portrait.lighting.intensity") as? NSNumber)?.floatValue ?? 1, 0), 1)
        settings.simulatedAperture = (defaults.object(forKey: "camera.cinematic.aperture") as? NSNumber)?.floatValue
            ?? settings.simulatedAperture
        if let focusBehavior = defaults.string(forKey: "camera.cinematic.focusBehavior")
            .flatMap(CaptureCinematicFocusBehavior.init(rawValue:)) {
            settings.cinematicFocusBehavior = focusBehavior
        }
        if let exposureMode = defaults.string(forKey: "camera.pro.exposureMode")
            .flatMap(CaptureExposureControlMode.init(rawValue:)) {
            settings.exposureControlMode = exposureMode
        }
        settings.manualISO = (defaults.object(forKey: "camera.pro.iso") as? NSNumber)?.floatValue
            ?? settings.manualISO
        settings.manualExposureDurationSeconds = (defaults.object(forKey: "camera.pro.shutter") as? NSNumber)?.doubleValue
            ?? settings.manualExposureDurationSeconds
        if let focusMode = defaults.string(forKey: "camera.pro.focusMode")
            .flatMap(CaptureFocusControlMode.init(rawValue:)) {
            settings.focusControlMode = focusMode
        }
        settings.manualFocusPosition = (defaults.object(forKey: "camera.pro.focusPosition") as? NSNumber)?.floatValue
            ?? settings.manualFocusPosition
        if let whiteBalanceMode = defaults.string(forKey: "camera.pro.whiteBalanceMode")
            .flatMap(CaptureWhiteBalanceControlMode.init(rawValue:)) {
            settings.whiteBalanceControlMode = whiteBalanceMode
        }
        settings.whiteBalanceTemperature = (defaults.object(forKey: "camera.pro.temperature") as? NSNumber)?.floatValue
            ?? settings.whiteBalanceTemperature
        settings.whiteBalanceTint = (defaults.object(forKey: "camera.pro.tint") as? NSNumber)?.floatValue
            ?? settings.whiteBalanceTint
        [
            "camera.pro.histogram",
            "camera.pro.zebra",
            "camera.pro.focusPeaking",
            "camera.pro.waveform",
            "camera.pro.rgbParade",
            "camera.pro.vectorscope"
        ].forEach { defaults.removeObject(forKey: $0) }
        settings.frontScreenLightEnabled = defaults.object(forKey: "camera.frontScreenLight") as? Bool
            ?? settings.frontScreenLightEnabled
        if let resolution = defaults.string(forKey: "camera.photo.resolution")
            .flatMap(CapturePhotoResolution.init(rawValue:)) {
            settings.photoResolution = resolution
        }
        if let policy = defaults.string(forKey: "camera.video.performancePolicy")
            .flatMap(VideoPerformancePolicy.init(rawValue:)) {
            settings.videoPerformancePolicy = policy
        }
        if let quality = defaults.string(forKey: "camera.video.encodingQuality")
            .flatMap(VideoEncodingQualityFloor.init(rawValue:)) {
            settings.videoEncodingQuality = quality
        }
        if let topology = defaults.string(forKey: "camera.video.encoderTopology")
            .flatMap(DualEncoderTopology.init(rawValue:)) {
            settings.dualEncoderTopology = topology
        }
        if let processingMode = defaults.string(forKey: "camera.video.multiCamProcessingMode")
            .flatMap(MultiCamProcessingMode.init(rawValue:)) {
            settings.multiCamProcessingMode = processingMode
        }
        if let resolution = defaults.string(forKey: "camera.video.resolution")
            .flatMap(CaptureVideoResolution.init(rawValue:)) {
            settings.videoResolution = resolution.isAutomatic ? .hd1080 : resolution
        }
        if defaults.object(forKey: "camera.video.frameRate") != nil {
            settings.frameRate = defaults.double(forKey: "camera.video.frameRate")
        }
        if let resolution = defaults.string(forKey: "camera.video.dual.front.resolution")
            .flatMap(CaptureVideoResolution.init(rawValue:)) {
            settings.dualFrontVideoResolution = resolution
        }
        settings.dualFrontFrameRate = (defaults.object(forKey: "camera.video.dual.front.frameRate") as? NSNumber)?.doubleValue
            ?? settings.dualFrontFrameRate
        if let resolution = defaults.string(forKey: "camera.video.dual.back.resolution")
            .flatMap(CaptureVideoResolution.init(rawValue:)) {
            settings.dualBackVideoResolution = resolution
        }
        settings.dualBackFrameRate = (defaults.object(forKey: "camera.video.dual.back.frameRate") as? NSNumber)?.doubleValue
            ?? settings.dualBackFrameRate
        settings.dualFrontLensID = defaults.string(forKey: "camera.video.dual.front.lensID")
        settings.dualBackLensID = defaults.string(forKey: "camera.video.dual.back.lensID")
        let storedInterval = defaults.double(forKey: "camera.timeLapse.interval")
        if defaults.object(forKey: "camera.timeLapse.interval") != nil,
           [0, 0.5, 1, 2, 5, 10, 30].contains(storedInterval) {
            // 0.5 was the old Time Lapse default, before interval capture was
            // folded into Video. It was never an explicit Video menu choice.
            settings.timeLapseIntervalSeconds = storedInterval == 0.5 && settings.mode != .timeLapse
                ? 0 : storedInterval
        }
        settings.videoCaptureFraming = defaults.string(forKey: "camera.video.captureFraming")
            .flatMap(VideoCaptureFraming.init(rawValue:)) ?? .automatic
        settings.locationTaggingEnabled = defaults.object(
            forKey: "camera.metadata.locationTagging"
        ) as? Bool ?? false
        if let storedRideHUD = defaults.object(forKey: "camera.rideHUD.enabled") as? Bool {
            settings.rideHUDEnabled = storedRideHUD
        } else {
            settings.rideHUDEnabled = settings.locationTaggingEnabled
        }
        if let style = defaults.string(forKey: "camera.rideHUD.style")
            .flatMap(RideHUDStyle.init(rawValue:)) {
            settings.rideHUDStyle = style
        }
        if let policy = defaults.string(forKey: "camera.rideHUD.derivedOutput")
            .flatMap(RideHUDDerivedOutputPolicy.init(rawValue:)) {
            settings.rideHUDDerivedOutput = policy
        }
        let needsOriginalFirstMigration = !defaults.bool(forKey: "camera.output.originalFirst2701")
        if needsOriginalFirstMigration,
           shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) {
            defaults.set(CaptureOutputStoragePolicy.originalAndProcessed.rawValue, forKey: "camera.output.storagePolicy")
            defaults.set(true, forKey: "camera.output.originalFirst2701")
        }
        if needsOriginalFirstMigration {
            settings.outputStoragePolicy = .originalAndProcessed
        } else if let policy = defaults.string(forKey: "camera.output.storagePolicy")
            .flatMap(CaptureOutputStoragePolicy.init(rawValue:)) {
            settings.outputStoragePolicy = policy
        }
        settings.savePerRouteWAV = defaults.object(
            forKey: "camera.audio.savePerRouteWAV"
        ) as? Bool ?? false
        if defaults.object(forKey: "camera.audio.enhancedMicrophoneEnabled") != nil {
            settings.enhancedMicrophoneEnabled = defaults.bool(
                forKey: "camera.audio.enhancedMicrophoneEnabled"
            )
        }
        // HZDFLT2701: Horizon Lock is opt-in for each fresh app launch.
        // Read the previous activation only to restore the processing mode it
        // temporarily forced. No observer ever receives an enabled launch value.
        settings.horizonLockMode = defaults.string(forKey: "camera.video.horizonLockMode")
            .flatMap(HorizonLockMode.init(rawValue:)) ?? .off
        settings.resetHorizonForLaunch()
        settings.aspectRatio = .fourByThree
        // Save to Photos and location tagging are no longer user-toggleable
        // (removed from Advanced Settings): captures always save to the album
        // and always carry a location tag.
        settings.saveToPhotos = true
        settings.locationTaggingEnabled = true
        // Enhanced microphone is now a per-mode top-bar toggle again, so the
        // persisted user value is honored rather than forced on.
        settings.enforceAudioPolicy()
        defaults.removeObject(forKey: "camera.video.includeAudio")
        defaults.removeObject(forKey: "camera.includeAudio")
        return settingsByEnforcingHorizonLockHDRCompatibility(settings)
    }

    // RESUME1007: inject launch arguments for isolated preference tests; production retains its guard.
    static func saveSettings(
        _ settings: ShotGuideCaptureSettings,
        defaults: UserDefaults = .standard,
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) {
        guard shouldPersistCapturePreferences(arguments: arguments) else { return }
        defaults.removeObject(forKey: "camera.video.includeAudio")
        defaults.removeObject(forKey: "camera.includeAudio")
        defaults.set(settings.creatorSingleSensor, forKey: "camera.creator.singleSensor")
        defaults.set(settings.mode.rawValue, forKey: "camera.mode")
        defaults.set(settings.position.rawValue, forKey: "camera.position")
        defaults.set(settings.depthMonitorEnabled, forKey: "camera.depthMonitor")
        defaults.set(settings.videoStabilizationChoice?.rawValue, forKey: "camera.video.stabilizationChoice")
        defaults.set(settings.multiCamProcessingModeBeforeHorizon?.rawValue, forKey: "camera.video.processingModeBeforeHorizon")
        defaults.set(settings.gridEnabled, forKey: "camera.grid")
        defaults.set(settings.gridPreset.rawValue, forKey: "camera.gridPreset")
        if let overlayGridSlot = settings.overlayGridSlot {
            defaults.set(overlayGridSlot.rawValue, forKey: "camera.overlayGridSlot")
        } else {
            defaults.removeObject(forKey: "camera.overlayGridSlot")
        }
        if let nByNGridDimension = settings.resolvedNByNGridDimension {
            defaults.set(nByNGridDimension, forKey: "camera.grid.dimension")
        } else {
            defaults.removeObject(forKey: "camera.grid.dimension")
        }
        defaults.set(settings.levelEnabled, forKey: "camera.level")
        defaults.set(settings.hdrEnabled, forKey: "camera.hdr")
        defaults.set(settings.livePhotoEnabled, forKey: "camera.livePhoto")
        defaults.set(settings.mirrorFrontCamera, forKey: "camera.mirrorFront")
        defaults.set(settings.focusExposureLocked, forKey: "camera.focusExposureLocked")
        defaults.set(settings.portraitLightingEffect.rawValue, forKey: "camera.portrait.lighting.effect")
        defaults.set(settings.portraitLightingIntensity, forKey: "camera.portrait.lighting.intensity")
        defaults.set(settings.simulatedAperture, forKey: "camera.cinematic.aperture")
        defaults.set(settings.cinematicFocusBehavior.rawValue, forKey: "camera.cinematic.focusBehavior")
        defaults.set(settings.exposureControlMode.rawValue, forKey: "camera.pro.exposureMode")
        defaults.set(settings.manualISO, forKey: "camera.pro.iso")
        defaults.set(settings.manualExposureDurationSeconds, forKey: "camera.pro.shutter")
        defaults.set(settings.focusControlMode.rawValue, forKey: "camera.pro.focusMode")
        defaults.set(settings.manualFocusPosition, forKey: "camera.pro.focusPosition")
        defaults.set(settings.whiteBalanceControlMode.rawValue, forKey: "camera.pro.whiteBalanceMode")
        defaults.set(settings.whiteBalanceTemperature, forKey: "camera.pro.temperature")
        defaults.set(settings.whiteBalanceTint, forKey: "camera.pro.tint")
        defaults.set(settings.frontScreenLightEnabled, forKey: "camera.frontScreenLight")
        defaults.set(settings.photoResolution.rawValue, forKey: "camera.photo.resolution")
        defaults.set(settings.videoPerformancePolicy.rawValue, forKey: "camera.video.performancePolicy")
        defaults.set(settings.videoEncodingQuality.rawValue, forKey: "camera.video.encodingQuality")
        defaults.set(settings.dualEncoderTopology.rawValue, forKey: "camera.video.encoderTopology")
        defaults.set(settings.multiCamProcessingMode.rawValue, forKey: "camera.video.multiCamProcessingMode")
        defaults.set(settings.videoResolution.rawValue, forKey: "camera.video.resolution")
        defaults.set(settings.frameRate, forKey: "camera.video.frameRate")
        defaults.set(settings.dualFrontVideoResolution.rawValue, forKey: "camera.video.dual.front.resolution")
        defaults.set(settings.dualFrontFrameRate, forKey: "camera.video.dual.front.frameRate")
        defaults.set(settings.dualBackVideoResolution.rawValue, forKey: "camera.video.dual.back.resolution")
        defaults.set(settings.dualBackFrameRate, forKey: "camera.video.dual.back.frameRate")
        defaults.set(settings.dualFrontLensID, forKey: "camera.video.dual.front.lensID")
        if let dualBackLensID = settings.dualBackLensID {
            defaults.set(dualBackLensID, forKey: "camera.video.dual.back.lensID")
        } else {
            defaults.removeObject(forKey: "camera.video.dual.back.lensID")
        }
        defaults.set(settings.timeLapseIntervalSeconds, forKey: "camera.timeLapse.interval")
        defaults.set(settings.videoCaptureFraming.rawValue, forKey: "camera.video.captureFraming")
        defaults.set(
            settings.locationTaggingEnabled,
            forKey: "camera.metadata.locationTagging"
        )
        defaults.set(settings.rideHUDEnabled, forKey: "camera.rideHUD.enabled")
        defaults.set(settings.rideHUDStyle.rawValue, forKey: "camera.rideHUD.style")
        defaults.set(
            settings.rideHUDDerivedOutput.rawValue,
            forKey: "camera.rideHUD.derivedOutput"
        )
        defaults.set(
            settings.outputStoragePolicy.rawValue,
            forKey: "camera.output.storagePolicy"
        )
        defaults.set(
            settings.savePerRouteWAV,
            forKey: "camera.audio.savePerRouteWAV"
        )
        defaults.set(settings.enhancedMicrophoneEnabled, forKey: "camera.audio.enhancedMicrophoneEnabled")
        defaults.set(settings.horizonLockMode.rawValue, forKey: "camera.video.horizonLockMode")
        defaults.removeObject(forKey: "camera.aspectRatio")
    }

    private static let modeVideoFormatMemoryKey = "camera.video.modeFormats"

    /// Per-(mode, camera position, lens) key for the format memory so each
    /// mode AND each camera remembers its own resolution/frame-rate instead of
    /// carrying one value across camera swaps.
    private static func modeCameraMemoryKey(for settings: ShotGuideCaptureSettings) -> String {
        modeCameraMemoryKey(
            mode: settings.mode,
            position: settings.position,
            lensID: settings.lensID
        )
    }

    private static func modeCameraMemoryKey(
        mode: CameraMode,
        position: CameraLensPosition,
        lensID: String?
    ) -> String {
        "\(mode.rawValue)|\(position.rawValue)|\(lensID ?? "auto")"
    }

    nonisolated static func preferredDefaultVideoFormat(
        in capability: CaptureCapability,
        hdrEnabled: Bool = false
    ) -> (lensID: String, resolution: CaptureVideoResolution, frameRate: Double)? {
        guard let lens = capability.lenses.first(where: {
            $0.position == .back && $0.kind == .wide && !$0.isVirtualDevice
                && abs($0.nativeZoomFactor - 1) < 0.01
        }), let format = capability.formats.filter({
            $0.deviceID == lens.id && $0.maximumFrameRate.isFinite && $0.maximumFrameRate > 0
                && $0.supportsStandardVideoColor(hdrEnabled: hdrEnabled)
        }).max(by: {
            let aPixels = Int64($0.width) * Int64($0.height)
            let bPixels = Int64($1.width) * Int64($1.height)
            return aPixels == bPixels
                ? $0.maximumFrameRate < $1.maximumFrameRate
                : aPixels < bPixels
        }) else { return nil }
        return (lens.id, CaptureVideoResolution(width: format.width, height: format.height),
                format.maximumFrameRate)
    }

    private func highestResolutionFormat(
        for position: CameraLensPosition,
        lensID: String?
    ) -> CameraFormat? {
        capability.formats
            .filter { format in
                format.position.rawValue == position.rawValue
                    && (lensID == nil || format.deviceID == lensID)
                    && format.supportsStandardVideoColor(hdrEnabled: settings.hdrEnabled)
            }
            .max { a, b in
                let aPixels = Int64(a.width) * Int64(a.height)
                let bPixels = Int64(b.width) * Int64(b.height)
                return aPixels == bPixels
                    ? a.maximumFrameRate < b.maximumFrameRate
                    : aPixels < bPixels
            }
    }

    private static func loadModeVideoFormatMemory(
        defaults: UserDefaults = .standard
    ) -> [String: CameraModeVideoFormatMemory] {
        guard let data = defaults.data(forKey: modeVideoFormatMemoryKey),
              let memory = try? JSONDecoder().decode(
                  [String: CameraModeVideoFormatMemory].self,
                  from: data
              ) else { return [:] }
        return memory
    }

    private static func saveModeVideoFormatMemory(
        _ memory: [String: CameraModeVideoFormatMemory],
        defaults: UserDefaults = .standard
    ) {
        guard shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) else { return }
        guard let data = try? JSONEncoder().encode(memory) else { return }
        defaults.set(data, forKey: modeVideoFormatMemoryKey)
    }

    private static func loadDualPreviewConfiguration(
        defaults: UserDefaults = .standard
    ) -> MultiCamPreviewConfiguration {
        guard let data = defaults.data(forKey: "camera.multicam.previewConfiguration"),
              let configuration = try? JSONDecoder().decode(
                MultiCamPreviewConfiguration.self,
                from: data
              ) else { return .backMain }
        return configuration
    }

    private static func saveDualPreviewConfiguration(
        _ configuration: MultiCamPreviewConfiguration,
        defaults: UserDefaults = .standard
    ) {
        // MAPNEO1002: real-camera UI fixtures must not persist preview settings.
        guard shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) else { return }
        guard let data = try? JSONEncoder().encode(configuration) else { return }
        defaults.set(data, forKey: "camera.multicam.previewConfiguration")
    }

    private static func loadDualAspectPreviewConfiguration(
        defaults: UserDefaults = .standard
    ) -> DualAspectPreviewConfiguration {
        guard let data = defaults.data(forKey: "camera.dualAspect.previewConfiguration"),
              let configuration = try? JSONDecoder().decode(
                DualAspectPreviewConfiguration.self,
                from: data
              ) else {
            return DualAspectPreviewConfiguration(
                verticalResolution: .automatic, horizontalResolution: .automatic,
                verticalFrameRate: 0, horizontalFrameRate: 0
            )
        }
        var restored = configuration
        if restored.verticalOrientation == .landscapeRight,
           restored.horizontalOrientation == .portraitUpsideDown,
           defaults.string(forKey: "camera.multicam.rotation.front") == nil,
           defaults.string(forKey: "camera.multicam.rotation.back") == nil {
            restored.verticalOrientation = .portrait
            restored.horizontalOrientation = .landscapeRight
        }
        return restored
    }

    private static func saveDualAspectPreviewConfiguration(
        _ configuration: DualAspectPreviewConfiguration,
        defaults: UserDefaults = .standard
    ) {
        // MAPNEO1002: real-camera UI fixtures must not persist preview settings.
        guard shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) else { return }
        guard let data = try? JSONEncoder().encode(configuration) else { return }
        defaults.set(data, forKey: "camera.dualAspect.previewConfiguration")
    }

#if targetEnvironment(simulator)
    private static func simulatorAudioLevelMeterSnapshots(
        enhanced: Bool = false
    ) -> [AudioWaveformSnapshot] {
        let routes = enhanced
            ? [("enhanced.front", "Front"), ("enhanced.back", "Rear"), ("enhanced.omni", "Omni")]
            // MICNAM1003: match live route labels without changing route identifiers.
            : [("front", "Front"), ("back", "Rear"), ("unused", "Aux")]
        return [
            AudioWaveformSnapshot(
                routeID: routes[0].0,
                label: routes[0].1,
                samples: Array(repeating: 0.12, count: 48),
                rmsDecibels: -18,
                peakDecibels: -8,
                peakHoldDecibels: -4,
                isClipping: false,
                isShared: false,
                presentationTime: 0,
                updateSequence: 1
            ),
            AudioWaveformSnapshot(
                routeID: routes[1].0,
                label: routes[1].1,
                samples: Array(repeating: 0.07, count: 48),
                rmsDecibels: -24,
                peakDecibels: -14,
                peakHoldDecibels: -10,
                isClipping: false,
                isShared: false,
                presentationTime: 0,
                updateSequence: 1
            ),
            AudioWaveformSnapshot(
                routeID: routes[2].0,
                label: routes[2].1,
                samples: Array(repeating: 0.03, count: 48),
                rmsDecibels: -32,
                peakDecibels: -22,
                peakHoldDecibels: -18,
                isClipping: false,
                isShared: false,
                presentationTime: 0,
                updateSequence: 1
            )
        ]
    }

#endif
}

private struct StoredMultiPhotoManifest: Encodable {
    let schemaVersion = 5
    let take: MultiPhotoTake
    let captureManifest: MultiPhotoCaptureManifest
    let photoLibraryIdentifiers: [String: String]
    let photoLibraryFailures: [String: String]
    let outputStoragePolicy: CaptureOutputStoragePolicy
    let captureMetadata: CaptureMetadataSnapshot?
    let savedAt: Date
}

struct StoredMultiPhotoStagingManifest: Codable, Sendable {
    static let maximumRecoveryAttempts = 3

    let schemaVersion: Int
    let take: MultiPhotoTake
    let phaseTimings: [MultiPhotoPhaseTiming]
    let assetFiles: [String: String]
    let lutConfiguration: MultiPhotoLUTConfiguration
    let outputFormat: MultiPhotoOutputFormat
    let saveToPhotos: Bool
    let outputStoragePolicy: CaptureOutputStoragePolicy
    let compositionRequest: MultiPhotoCompositionRequest?
    let photoLibraryIdentifiers: [String: String]
    let photoLibraryFailures: [String: String]
    let capturedAt: Date
    let metadataSnapshot: CaptureMetadataSnapshot?
    let recoveryAttemptCount: Int
    let lastRecoveryAttemptAt: Date?

    var hasReachedRecoveryAttemptLimit: Bool {
        recoveryAttemptCount >= Self.maximumRecoveryAttempts
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, take, phaseTimings, assetFiles, lutConfiguration
        case outputFormat, saveToPhotos, outputStoragePolicy, photoLibraryIdentifiers
        case compositionRequest
        case photoLibraryFailures, capturedAt, metadataSnapshot
        case recoveryAttemptCount, lastRecoveryAttemptAt
    }

    init(
        take: MultiPhotoTake,
        phaseTimings: [MultiPhotoPhaseTiming],
        assetFiles: [String: String],
        lutConfiguration: MultiPhotoLUTConfiguration,
        outputFormat: MultiPhotoOutputFormat,
        saveToPhotos: Bool,
        outputStoragePolicy: CaptureOutputStoragePolicy,
        compositionRequest: MultiPhotoCompositionRequest? = nil,
        photoLibraryIdentifiers: [String: String],
        photoLibraryFailures: [String: String],
        capturedAt: Date,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        recoveryAttemptCount: Int = 0,
        lastRecoveryAttemptAt: Date? = nil
    ) {
        schemaVersion = 7
        self.take = take
        self.phaseTimings = phaseTimings
        self.assetFiles = assetFiles
        self.lutConfiguration = lutConfiguration
        self.outputFormat = outputFormat
        self.saveToPhotos = saveToPhotos
        self.outputStoragePolicy = outputStoragePolicy
        self.compositionRequest = compositionRequest
        self.photoLibraryIdentifiers = photoLibraryIdentifiers
        self.photoLibraryFailures = photoLibraryFailures
        self.capturedAt = capturedAt
        self.metadataSnapshot = metadataSnapshot
        self.recoveryAttemptCount = max(0, recoveryAttemptCount)
        self.lastRecoveryAttemptAt = lastRecoveryAttemptAt
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        take = try values.decode(MultiPhotoTake.self, forKey: .take)
        phaseTimings = try values.decodeIfPresent(
            [MultiPhotoPhaseTiming].self,
            forKey: .phaseTimings
        ) ?? []
        assetFiles = try values.decode([String: String].self, forKey: .assetFiles)
        lutConfiguration = try values.decodeIfPresent(
            MultiPhotoLUTConfiguration.self,
            forKey: .lutConfiguration
        ) ?? .init()
        outputFormat = try values.decodeIfPresent(
            MultiPhotoOutputFormat.self,
            forKey: .outputFormat
        ) ?? .heif
        saveToPhotos = try values.decodeIfPresent(Bool.self, forKey: .saveToPhotos) ?? true
        let decodedOutputStoragePolicy = try values.decodeIfPresent(
            CaptureOutputStoragePolicy.self,
            forKey: .outputStoragePolicy
        ) ?? .processedOnly
        outputStoragePolicy = schemaVersion >= 4
            ? decodedOutputStoragePolicy
            : .processedOnly
        compositionRequest = try values.decodeIfPresent(
            MultiPhotoCompositionRequest.self,
            forKey: .compositionRequest
        )
        photoLibraryIdentifiers = try values.decodeIfPresent(
            [String: String].self,
            forKey: .photoLibraryIdentifiers
        ) ?? [:]
        photoLibraryFailures = try values.decodeIfPresent(
            [String: String].self,
            forKey: .photoLibraryFailures
        ) ?? [:]
        capturedAt = try values.decodeIfPresent(Date.self, forKey: .capturedAt) ?? .distantPast
        metadataSnapshot = try values.decodeIfPresent(
            CaptureMetadataSnapshot.self,
            forKey: .metadataSnapshot
        )
        recoveryAttemptCount = max(
            0,
            try values.decodeIfPresent(Int.self, forKey: .recoveryAttemptCount) ?? 0
        )
        lastRecoveryAttemptAt = try values.decodeIfPresent(
            Date.self,
            forKey: .lastRecoveryAttemptAt
        )
    }

    func updatingPhotoLibraryState(
        identifiers: [String: String],
        failures: [String: String]
    ) -> StoredMultiPhotoStagingManifest {
        StoredMultiPhotoStagingManifest(
            take: take,
            phaseTimings: phaseTimings,
            assetFiles: assetFiles,
            lutConfiguration: lutConfiguration,
            outputFormat: outputFormat,
            saveToPhotos: saveToPhotos,
            outputStoragePolicy: outputStoragePolicy,
            compositionRequest: compositionRequest,
            photoLibraryIdentifiers: identifiers,
            photoLibraryFailures: failures,
            capturedAt: capturedAt,
            metadataSnapshot: metadataSnapshot,
            recoveryAttemptCount: recoveryAttemptCount,
            lastRecoveryAttemptAt: lastRecoveryAttemptAt
        )
    }

    func recordingRecoveryAttempt(at date: Date) -> StoredMultiPhotoStagingManifest {
        StoredMultiPhotoStagingManifest(
            take: take,
            phaseTimings: phaseTimings,
            assetFiles: assetFiles,
            lutConfiguration: lutConfiguration,
            outputFormat: outputFormat,
            saveToPhotos: saveToPhotos,
            outputStoragePolicy: outputStoragePolicy,
            compositionRequest: compositionRequest,
            photoLibraryIdentifiers: photoLibraryIdentifiers,
            photoLibraryFailures: photoLibraryFailures,
            capturedAt: capturedAt,
            metadataSnapshot: metadataSnapshot,
            recoveryAttemptCount: recoveryAttemptCount + 1,
            lastRecoveryAttemptAt: date
        )
    }
}

private struct RecoveredMultiPhotoJob: Sendable {
    let staged: MultiPhotoStagedResult
    let lutConfiguration: MultiPhotoLUTConfiguration
    let outputFormat: MultiPhotoOutputFormat
    let saveToPhotos: Bool
    let outputStoragePolicy: CaptureOutputStoragePolicy
    let compositionRequest: MultiPhotoCompositionRequest?
    let photoLibraryIdentifiers: [String: String]
    let photoLibraryFailures: [String: String]
    let metadataSnapshot: CaptureMetadataSnapshot?
    let directory: URL
}

private struct MultiPhotoLibrarySaveSummary {
    let identifiers: [String: String]
    let failures: [String: String]
    let expectedCount: Int

    static let empty = MultiPhotoLibrarySaveSummary(
        identifiers: [:],
        failures: [:],
        expectedCount: 0
    )
}

private extension Array where Element == CameraMode {
    mutating func insert(_ element: CameraMode, after anchor: CameraMode) {
        guard let index = firstIndex(of: anchor) else {
            append(element)
            return
        }
        insert(element, at: index + 1)
    }
}

/// Keeps the camera's recent thumbnail synchronized with the device Photos
/// library without changing the capture service's save path.
private final class RecentPhotoLibrarySync: NSObject, PHPhotoLibraryChangeObserver {
    private let imageManager = PHCachingImageManager()
    private let thumbnailCache = NSCache<NSString, UIImage>()
    private var refreshTask: Task<Void, Never>?
    private var latestAssetIdentifier: String?

    var onThumbnail: (@MainActor (UIImage?) -> Void)?
    private var isStarted = false

    func start() {
        guard !isStarted else { return }
        isStarted = true
        PHPhotoLibrary.shared().register(self)
        refresh()
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false
        refreshTask?.cancel()
        refreshTask = nil
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    func refresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self, await requestReadAuthorization() else { return }
            await loadLatestThumbnail()
        }
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor [weak self] in
            self?.refresh()
        }
    }

    private func requestReadAuthorization() async -> Bool {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if current == .authorized || current == .limited { return true }
        guard current == .notDetermined else { return false }
        let status = await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
        return status == .authorized || status == .limited
    }

    private func loadLatestThumbnail() async {
        // BOOTSPD001: Photos fetch can synchronously warm its database. Keep
        // that IO off the main actor while the first preview is being attached.
        let asset = await Task.detached(priority: .utility) {
            let options = PHFetchOptions()
            options.fetchLimit = 1
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.predicate = NSPredicate(
                format: "mediaType == %d OR mediaType == %d",
                PHAssetMediaType.image.rawValue,
                PHAssetMediaType.video.rawValue
            )
            return PHAsset.fetchAssets(with: options).firstObject
        }.value
        guard !Task.isCancelled, let asset else { return }
        if latestAssetIdentifier == asset.localIdentifier { return }

        if let cached = thumbnailCache.object(forKey: asset.localIdentifier as NSString) {
            publish(cached, for: asset.localIdentifier)
            return
        }

        let requestOptions = PHImageRequestOptions()
        requestOptions.deliveryMode = .highQualityFormat
        requestOptions.resizeMode = .fast
        // Local-only: the album-button thumbnail must never pull from iCloud.
        // The just-recorded clip is already local; older offloaded assets simply
        // show no thumbnail rather than triggering a background download.
        requestOptions.isNetworkAccessAllowed = false
        requestOptions.isSynchronous = false
        imageManager.requestImage(
            for: asset,
            targetSize: CGSize(width: 144, height: 144),
            contentMode: .aspectFill,
            options: requestOptions
        ) { [weak self] image, info in
            guard let image,
                  (info?[PHImageCancelledKey] as? Bool) != true,
                  info?[PHImageErrorKey] == nil else { return }
            Task { @MainActor [weak self] in
                self?.publish(image, for: asset.localIdentifier)
            }
        }
    }

    private func publish(_ image: UIImage, for identifier: String) {
        latestAssetIdentifier = identifier
        thumbnailCache.setObject(image, forKey: identifier as NSString)
        let callback = onThumbnail
        Task { @MainActor in
            callback?(image)
        }
    }

}

struct RideCoordinate: Equatable, Sendable {
    let latitude: Double
    let longitude: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

struct RideLocationSnapshot: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
    let speedMetersPerSecond: Double?
    let altitude: Double?
    let horizontalAccuracy: Double
    let verticalAccuracy: Double?
    let courseDegrees: Double?
    let isFullAccuracy: Bool
    let timestamp: Date
    var headingDegrees: Double? = nil

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var speedKilometersPerHour: Double? {
        speedMetersPerSecond.map { max(0, $0) * 3.6 }
    }
}

@MainActor
final class CameraLevelMonitor: ObservableObject {
    // MODSPD2901: continuous motion values are plain stored properties; the
    // motion handler publishes ONE objectWillChange per sample, and only when a
    // value moved enough to be visible, instead of ~9 publisher fires at 30 Hz.
    private(set) var angle: Angle = .zero
    private(set) var yaw: Double = 0
    @Published private(set) var isAvailable = false
    private(set) var hasDeviceMotionSample = false
    // BUBHAP1003: plain freshness metadata stops haptics if motion delivery stalls.
    private(set) var lastSampleUptime: TimeInterval?
    private(set) var userAccelerationG: Double = 0
    /// Gravity components used to drive the bubble level. `bubbleX` is the
    /// left/right roll component (gravity.x), `bubbleY` the front/back pitch
    /// component (gravity.z). Both ~0 when the phone is held perfectly upright
    /// (portrait) or flat-level, moving toward ±1 as it tilts. Range clamped by
    /// the view to the bubble's full-scale angle.
    private(set) var levelGravity = SIMD3<Double>(0, -1, 0)
    private(set) var bubbleX: Double = 0
    private(set) var bubbleY: Double = 0
    @Published private(set) var isBubbleCentered = false
    /// Device roll in radians using the same convention as the video Horizon
    /// Lock pipeline (`atan2(-gx, -gy)`): 0 when the phone is upright, positive
    /// as it tilts. Used to level a still photo at capture time (PHZLOCK91E).
    /// nil when gravity is too close to flat to derive a reliable roll.
    private(set) var gravityRollRadians: Double?
    private var motionPublicationGate = MotionHUDPublicationGate()

    /// Three-stage horizon alignment relative to the nearest cardinal
    /// (0 / ±90 / 180), so it works in portrait AND landscape:
    ///   off      — tilt beyond ~2° (indicator yellow)
    ///   aligned  — within ~2° (indicator green): level enough, full-res save
    ///   precise  — within 0.5° (indicator blue): dead-on level
    /// Hysteresis on each boundary prevents colour flicker on hand shake.
    enum LevelAlignment { case off, aligned, precise }
    @Published private(set) var alignment: LevelAlignment = .off
    /// Kept for existing callers: true for aligned OR precise (green/blue),
    /// which is the "level enough → save full resolution" condition.
    var isLevel: Bool { alignment != .off }
    // Green (aligned) band: engage ≤2°, release >3°.
    private static let alignedEngageDegrees = 2.0
    private static let alignedReleaseDegrees = 3.0
    // Blue (precise) band: engage ≤0.5°, release >0.9°.
    private static let preciseEngageDegrees = 0.5
    private static let preciseReleaseDegrees = 0.9

    private let motionManager = CMMotionManager()
    static func bubbleIsCentered(x: Double, y: Double, wasCentered: Bool) -> Bool {
        guard x.isFinite, y.isFinite else { return false }
        let threshold = sin((wasCentered ? preciseReleaseDegrees : preciseEngageDegrees) * .pi / 180)
        return abs(x) <= threshold && abs(y) <= threshold
    }

    private func updateIsLevel(rollDegrees: Double) {
        // Distance to the nearest cardinal multiple of 90°.
        let mod = rollDegrees.truncatingRemainder(dividingBy: 90)
        let distance = min(abs(mod), 90 - abs(mod))
        // Resolve the aligned (green) band with hysteresis first.
        var aligned = alignment != .off
        if aligned {
            if distance > Self.alignedReleaseDegrees { aligned = false }
        } else {
            if distance <= Self.alignedEngageDegrees { aligned = true }
        }
        guard aligned else {
            if alignment != .off { alignment = .off }
            return
        }
        // Within the green band — decide precise (blue) with its own hysteresis.
        let wasPrecise = alignment == .precise
        let precise: Bool
        if wasPrecise {
            precise = distance <= Self.preciseReleaseDegrees
        } else {
            precise = distance <= Self.preciseEngageDegrees
        }
        let next: LevelAlignment = precise ? .precise : .aligned
        if alignment != next { alignment = next }
    }

    func start() {
        guard motionManager.isDeviceMotionAvailable else {
            isAvailable = false
            hasDeviceMotionSample = false
            lastSampleUptime = nil
            gravityRollRadians = nil
            return
        }
        guard !motionManager.isDeviceMotionActive else {
            isAvailable = true
            return
        }
        isAvailable = true
        hasDeviceMotionSample = false
        lastSampleUptime = nil
        gravityRollRadians = nil
        motionManager.deviceMotionUpdateInterval = 1.0 / 30.0
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let gravity = motion.gravity
            let acceleration = motion.userAcceleration
            // ONE roll signal for everything: the crosshair rotation, the
            // green/blue level judgment, AND the photo/preview levelling all use
            // this same value, so they cannot disagree (the earlier bug: the
            // crosshair used atan2(gx,-gy) but levelling used atan2(-gx,-gy),
            // opposite x sign, so the cross read level while the frame was not).
            let rawRoll = atan2(gravity.x, -gravity.y)
            // Bubble, screen-relative in every orientation:
            //  X (screen left/right) = roll residual vs nearest cardinal, so it
            //    is the on-screen left/right tilt in portrait AND landscape.
            //  Y (screen up/down) = pitch = gravity.z (camera pointing up/down),
            //    which is the same physical meaning whichever way the phone is
            //    rolled, so it needs no orientation remap.
            let quarter = Double.pi / 2
            let bubbleResidual = rawRoll - (rawRoll / quarter).rounded() * quarter
            let nextBubbleX = sin(bubbleResidual)
            // Need enough horizontal gravity projection for a stable roll; below
            // that the phone is near-flat and atan2 is noise.
            let projection = sqrt(gravity.x * gravity.x + gravity.y * gravity.y)
            let nextRoll: Double?
            if projection >= 0.25 {
                // Levelling roll: residual tilt relative to the nearest cardinal
                // using atan2(-gx,-gy) — this is the sign the on-device-verified
                // level photo used (door/floor came out level). A later attempt
                // to "unify" this with the crosshair's atan2(gx,-gy) FLIPPED the
                // x sign and regressed both preview and saved photo, so it is
                // restored here. The bubble indicator reads raw gravity.x
                // independently, so this does not affect it.
                let levelRoll = atan2(-gravity.x, -gravity.y)
                nextRoll = levelRoll - (levelRoll / quarter).rounded() * quarter
            } else {
                nextRoll = nil
            }
            let nextAcceleration = sqrt(
                acceleration.x * acceleration.x
                    + acceleration.y * acceleration.y
                    + acceleration.z * acceleration.z
            )
            let visibleChange = motionPublicationGate.shouldPublish(.init(
                roll: rawRoll, bubbleX: nextBubbleX, bubbleY: gravity.z,
                hasLevelRoll: nextRoll != nil, acceleration: nextAcceleration
            ), at: ProcessInfo.processInfo.systemUptime)
            if visibleChange { objectWillChange.send() }
            hasDeviceMotionSample = true
            lastSampleUptime = ProcessInfo.processInfo.systemUptime
            levelGravity = SIMD3<Double>(gravity.x, gravity.y, gravity.z)
            angle = .radians(rawRoll)
            yaw = motion.attitude.yaw
            bubbleX = nextBubbleX
            bubbleY = gravity.z
            gravityRollRadians = nextRoll
            userAccelerationG = nextAcceleration
            updateIsLevel(rollDegrees: rawRoll * 180 / .pi)
            let centered = Self.bubbleIsCentered(
                x: nextBubbleX, y: gravity.z, wasCentered: isBubbleCentered
            )
            if isBubbleCentered != centered { isBubbleCentered = centered }
        }
    }

    func stop() {
        motionManager.stopDeviceMotionUpdates()
        motionPublicationGate = MotionHUDPublicationGate()
        objectWillChange.send()
        isAvailable = false
        hasDeviceMotionSample = false
        lastSampleUptime = nil
        userAccelerationG = 0
        gravityRollRadians = nil
        alignment = .off
        bubbleX = 0
        bubbleY = 0
        isBubbleCentered = false
    }
}

// IP11OPT001: deterministic real-camera actions, opt-in only. No preferences persist.
extension CameraCaptureController {
    func startPerformanceProbeIfRequested() {
        guard CameraPerformanceProbe.enabled, performanceTask == nil else { return }
        if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestRecordingRepeat") {
            #if SHOTGUIDE_RECORDING_ACCEPTANCE
            performanceTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await CameraRecordingRepeatProbe(
                    camera: self, recordingEpoch: { self.recordingEpoch },
                    publish: { self.performanceReadbackValue = $0 }
                ).run()
            }
            #else
            // An unavailable specialized probe must never fall through to a
            // different capture plan in distribution or unconfigured builds.
            performanceReadbackValue = "state=unsupported;request=REC11T1004;reason=recording_acceptance_not_compiled"
            #endif
            return
        }
        performanceTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let wasBatteryMonitoringEnabled = UIDevice.current.isBatteryMonitoringEnabled
            UIDevice.current.isBatteryMonitoringEnabled = true
            defer { UIDevice.current.isBatteryMonitoringEnabled = wasBatteryMonitoringEnabled }
            let horizonOnly = ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestPerformanceHorizonOnly")
            let recordingOnly = horizonOnly || ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestPerformanceVideoOnly")
            let launchOnly = ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestPerformanceLaunchOnly")
            // MODBEN1002: opt-in timing only; production mode selection is unchanged.
            let modesOnly = ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestModeBenchmark")
            var plannedModeTransitions = 20
            let multiCamHorizonReadback = ProcessInfo.processInfo.arguments.contains(
                "-ShotGuideUITestPerformanceMultiCamHorizon"
            )
            let probe = CameraPerformanceProbe.shared
            let runID = UUID().uuidString
            let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("\(multiCamHorizonReadback ? "MCHZN27001" : "IP11OPT001")/\(runID)", isDirectory: true)
            let requestID = multiCamHorizonReadback ? "MCHZN27001" : "IP11OPT001"
            var rows: [[String: String]] = []
            @MainActor func save(_ status: String, error: String? = nil, phase: String? = nil) {
                var environment = CameraPerformanceProbe.environment()
                environment["battery_state"] = String(UIDevice.current.batteryState.rawValue)
                environment["battery_level"] = String(UIDevice.current.batteryLevel)
                environment["build_configuration"] = Bundle.main.object(forInfoDictionaryKey: "ShotGuideBuildConfiguration") as? String ?? "unavailable"
                let modeGraphRows = rows.filter { $0["metric"] == "mode_graph_ready" }
                let lensGraphRows = rows.filter { $0["metric"] == "lens_graph_ready" }
                func stableKey(_ row: [String: String]) -> String? {
                    guard let iteration = row["iteration"] else { return nil }
                    if row["metric"] == "mode_stable_preview", let target = row["target"] {
                        return "mode:\(iteration):\(target)"
                    }
                    if row["metric"] == "lens_stable_preview", let lens = row["requested_lens_id"] {
                        return "lens:\(iteration):\(lens)"
                    }
                    return nil
                }
                let stableKeys = Set(rows.compactMap(stableKey))
                let requiredStableKeys = Set((modeGraphRows + lensGraphRows).compactMap { row -> String? in
                    if modesOnly, row["fresh_preview_route"] != "existing_sensor_sample_route" { return nil }
                    guard let iteration = row["iteration"] else { return nil }
                    if row["metric"] == "mode_graph_ready", let target = row["target"] {
                        return "mode:\(iteration):\(target)"
                    }
                    if row["metric"] == "lens_graph_ready", let lens = row["requested_lens_id"] {
                        return "lens:\(iteration):\(lens)"
                    }
                    return nil
                })
                let routesAccounted = (modeGraphRows + lensGraphRows).allSatisfy {
                    $0["fresh_preview_route"] == "existing_sensor_sample_route"
                        || $0["fresh_preview_route"] == "unavailable_no_existing_sensor_sample_route"
                }
                let stableRowsValid = rows.filter {
                    $0["metric"] == "mode_stable_preview" || $0["metric"] == "lens_stable_preview"
                }.allSatisfy {
                    $0["fresh_preview_window_valid"] == "true"
                        && $0["fresh_preview_frames_per_driver"] == "3"
                }
                let originalSaveRows = rows.filter { $0["metric"] == "record_stop_to_originals_saved" }
                let expectedStableCount = modesOnly ? modeGraphRows.filter {
                    $0["fresh_preview_route"] == "existing_sensor_sample_route"
                }.count : (!launchOnly && !recordingOnly && !multiCamHorizonReadback ? 40 : 0)
                let measurementValidity: [String: Any] = [
                    "mode_graph_ready_count": modeGraphRows.count,
                    "lens_graph_ready_count": lensGraphRows.count,
                    "original_save_stage_count": originalSaveRows.count,
                    "mode_graph_readiness_complete": modeGraphRows.count == plannedModeTransitions,
                    "planned_mode_transitions": plannedModeTransitions,
                    "lens_graph_readiness_complete": lensGraphRows.count == 20,
                    "original_save_stage_complete": originalSaveRows.count == 5,
                    "mode_lens_graph_metrics_are_stable_preview": false,
                    "fresh_preview_routes_accounted": routesAccounted,
                    "fresh_preview_required_count": expectedStableCount,
                    "fresh_preview_supported_route_count": (modeGraphRows + lensGraphRows).filter {
                        $0["fresh_preview_route"] == "existing_sensor_sample_route"
                    }.count,
                    "fresh_preview_measured_count": stableKeys.intersection(requiredStableKeys).count,
                    "fresh_preview_complete": routesAccounted
                        && requiredStableKeys.count == expectedStableCount
                        && requiredStableKeys.isSubset(of: stableKeys)
                        && stableRowsValid
                ]
                var report: [String: Any] = ["request_id": requestID, "run_id": runID,
                    "artifact_directory": directory.path,
                    "status": status, "measurements": rows, "environment": environment,
                    "settings": String(describing: self.settings), "resource_plan": self.resourceAllocationPlanReadbackValue,
                    "scenario": modesOnly ? "mode_pair_matrix" : (multiCamHorizonReadback ? "multicam_horizon_photos_readback"
                        : (launchOnly ? "launch_only"
                            : (horizonOnly ? "horizon_video_diagnostic"
                                : (recordingOnly ? "video_diagnostic" : "full_camera_matrix")))),
                    "measurement_validity": measurementValidity,
                    "phase": phase ?? rows.last?["metric"] ?? "starting",
                    "capture_state": ["busy": self.isBusy, "recording": self.isRecording,
                        "transitioning": self.isModeTransitioning, "active_session": self.hasActiveCaptureSession],
                    "native_preview_routes": probe.multiCameraPreviewReadback.merging([
                        "single_layer_is_previewing": probe.nativePreviewing
                    ]) { _, new in new },
                    "saved_asset_count": probe.savedCount, "capture_readback": self.captureReliabilityReadbackValue]
                if let error { report["error"] = error }
                if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                    try? data.write(to: directory.appendingPathComponent("measurements.json"), options: .atomic)
                    if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestStabilizationPairStrength") {
                        try? data.write(to: directory.deletingLastPathComponent().appendingPathComponent("pair-latest.json"), options: .atomic)
                    }
                    self.performanceReadbackValue = "state=\(status);run=\(runID);report=" + String(data: data, encoding: .utf8)!
                }
            }
            @MainActor func wait(_ label: String, timeout: Double = 40, until predicate: @MainActor () -> Bool) async throws {
                let deadline = ProcessInfo.processInfo.systemUptime + timeout
                var nextReadback = ProcessInfo.processInfo.systemUptime + 5
                while !predicate() {
                    try Task.checkCancellation()
                    if ProcessInfo.processInfo.systemUptime >= nextReadback {
                        save("running", phase: label)
                        nextReadback = ProcessInfo.processInfo.systemUptime + 5
                    }
                    if ProcessInfo.processInfo.systemUptime >= deadline {
                        throw NSError(domain: "IP11OPT001.timeout.\(label)", code: 1,
                            userInfo: [NSLocalizedDescriptionKey: "\(label): \(self.lastError ?? "no app error")"])
                    }
                    try await Task.sleep(for: .milliseconds(20))
                }
            }
            @MainActor func ready() -> Bool { self.accessState == .ready && !self.isBusy && !self.isModeTransitioning && self.hasActiveCaptureSession }
            @MainActor func nativePreviewReady() -> Bool {
                self.activeCaptureGraph == .multiCam
                    ? probe.validMultiCameraPreviewing
                    : probe.validPreviewing
            }
            @MainActor func activeVideoInputReadback() async -> [String: String] {
                if settings.mode == .dualAspect,
                   dualAspectPreviewConfiguration.lensConfiguration.usesIndependentLenses {
                    let applied = dualAspectLensSupport.appliedConfiguration
                    return [
                        "active_input_route": "dual_aspect_independent",
                        "actual_active_video_device_id": applied?.verticalLensID ?? "unavailable",
                        "actual_vertical_camera_id": applied?.verticalLensID ?? "unavailable",
                        "actual_horizontal_camera_id": applied?.horizontalLensID ?? "unavailable",
                        "actual_front_camera_id": "not_applicable",
                        "actual_back_camera_id": "not_applicable"
                    ]
                }
                if settings.mode == .multiPhoto {
                    return ["active_input_route": "multi_photo",
                        "actual_active_video_device_id": "not_single_camera",
                        "actual_front_camera_id": "not_applicable",
                        "actual_back_camera_id": "not_applicable"]
                }
                if settings.usesMultiCamSession {
                    let ids = await multiCamService.currentInputDeviceIDs()
                    return [
                        "active_input_route": "multicam",
                        "actual_active_video_device_id": "front=\(ids["front"] ?? "unavailable"),back=\(ids["back"] ?? "unavailable")",
                        "actual_front_camera_id": ids["front"] ?? "unavailable",
                        "actual_back_camera_id": ids["back"] ?? "unavailable"
                    ]
                }
                let id = capability.activeVideoDeviceID ?? "unavailable"
                return [
                    "active_input_route": "single_camera",
                    "actual_active_video_device_id": id,
                    "actual_front_camera_id": "not_applicable",
                    "actual_back_camera_id": "not_applicable"
                ]
            }
            @MainActor func add(
                _ name: String,
                _ start: Double,
                fields: [String: String] = [:],
                elapsedMilliseconds: Double? = nil
            ) {
                var row = fields
                row["metric"] = name
                row["milliseconds"] = String(elapsedMilliseconds
                    ?? (ProcessInfo.processInfo.systemUptime - start) * 1_000)
                row["mode"] = self.settings.mode.rawValue
                row["requested_format"] = String(describing: self.settings.videoResolution) + "@" + String(self.settings.frameRate)
                row["format"] = self.capability.activeVideoResolution.map { String(describing: $0) } ?? "unavailable"
                row["format"]! += "@" + (self.capability.activeVideoFrameRate.map { String($0) } ?? "unavailable")
                row["horizon"] = String(self.settings.horizonLockMode.isEnabled)
                row["thermal"] = String(ProcessInfo.processInfo.thermalState.rawValue)
                rows.append(row)
                save("running")
            }
            @MainActor func frameProgressSnapshot() -> [ObjectIdentifier: CameraSensorDriver.FrameProgress] {
                var snapshot: [ObjectIdentifier: CameraSensorDriver.FrameProgress] = [:]
                for driver in [sensorDriver, dualFrontSensorDriver, dualBackSensorDriver,
                               dualAspectLensService.verticalSensorDriver,
                               dualAspectLensService.horizontalSensorDriver] {
                    snapshot[ObjectIdentifier(driver)] = driver.frameProgress()
                }
                return snapshot
            }
            @MainActor func frameDrivers(for configuration: ShotGuideCaptureSettings) async throws -> [CameraSensorDriver]? {
                // NAT18T1003: read the settled policy actually applied to the
                // drivers. Source-mode LUT/profile state can predict a sample
                // route that the target's native-only preview does not use.
                // Cache generation/sessionActive describe driver preparation,
                // which can precede a warm lease or cold ready publication.
                // Validate the current capture owner's generation and the
                // applied target flags instead of treating cache age as readiness.
                let owner = await captureSessionCoordinator.snapshot()
                let expectedGeneration = CaptureGeneration(rawValue: UInt64(max(0, lifecycleGeneration)))
                let independent = configuration.mode == .dualAspect
                    && dualAspectPreviewConfiguration.lensConfiguration.usesIndependentLenses
                guard let policy = appliedPreviewFrameDeliveryPolicy,
                      policy.mode == configuration.mode,
                      owner.plan?.generation == expectedGeneration,
                      policy.singleEnabled == singlePreviewFrameDeliveryRequired(for: configuration),
                      policy.multiCamEnabled == multiCamPreviewFrameDeliveryRequired(for: configuration),
                      policy.dualAspectIndependent == independent,
                      hasActiveCaptureSession else {
                    throw NSError(domain: "IP11OPT001.previewPolicyNotApplied", code: 1,
                        userInfo: [NSLocalizedDescriptionKey:
                            "Applied target preview flags and current capture-owner generation must match."])
                }
                if configuration.usesMultiCamSession {
                    guard policy.multiCamEnabled else { return nil }
                    return [dualFrontSensorDriver, dualBackSensorDriver]
                }
                switch configuration.mode {
                case .dualAspect:
                    if policy.dualAspectIndependent {
                        return [dualAspectLensService.verticalSensorDriver,
                                dualAspectLensService.horizontalSensorDriver]
                    }
                    guard policy.singleEnabled else { return nil }
                    return [sensorDriver]
                case .multiPhoto:
                    // MultiPhoto uses a separate still-preview route; this
                    // sample-buffer probe does not alter or instrument it.
                    return nil
                default:
                    guard policy.singleEnabled else { return nil }
                    return [sensorDriver]
                }
            }
            @MainActor func previewPolicyFields() -> [String: String] {
                guard let policy = appliedPreviewFrameDeliveryPolicy else { return [:] }
                return ["preview_policy_mode": policy.mode.rawValue,
                        "preview_policy_generation": String(policy.lifecycleGeneration),
                        "preview_current_capture_generation": String(lifecycleGeneration),
                        "preview_policy_session_active": String(policy.sessionActive),
                        "preview_current_session_active": String(hasActiveCaptureSession),
                        "preview_policy_single_enabled": String(policy.singleEnabled),
                        "preview_policy_multicam_enabled": String(policy.multiCamEnabled),
                        "preview_policy_independent_enabled": String(policy.dualAspectIndependent)]
            }
            @MainActor func frameBaselines(
                for drivers: [CameraSensorDriver]?,
                from snapshot: [ObjectIdentifier: CameraSensorDriver.FrameProgress]
            ) throws -> [CameraSensorDriver.FrameProgress] {
                try (drivers ?? []).map { driver in
                    guard let baseline = snapshot[ObjectIdentifier(driver)] else {
                        throw NSError(domain: "IP11OPT001.previewDriverIdentityChanged", code: 1)
                    }
                    return baseline
                }
            }
            @MainActor func waitForStablePreviewWindow(
                drivers: [CameraSensorDriver],
                baselines: [CameraSensorDriver.FrameProgress],
                startedAt: Double,
                graphReadyAt: Double,
                expectedFPS: Double?,
                timeout: Double = 3
            ) async throws -> [String: String] {
                guard !drivers.isEmpty, drivers.count == baselines.count else {
                    throw NSError(domain: "IP11OPT001.invalidPreviewRoute", code: 1)
                }
                let deadline = ProcessInfo.processInfo.systemUptime + timeout
                let intervalLimit = max(0.5, 5 / max(expectedFPS ?? 30, 1))
                while ProcessInfo.processInfo.systemUptime < deadline {
                    try Task.checkCancellation()
                    let windows = zip(drivers, baselines).map { pair in
                        pair.0.frameProgressWindow(after: pair.1, limit: 256).filter {
                            ($0.deliveryUptime ?? -.infinity) >= graphReadyAt
                        }
                    }
                    let now = ProcessInfo.processInfo.systemUptime
                    let stable = windows.allSatisfy { window in
                        guard window.count >= 3 else { return false }
                        let lastThree = Array(window.suffix(3))
                        for pair in zip(lastThree, lastThree.dropFirst()) {
                            guard pair.0.sequence + 1 == pair.1.sequence,
                                  pair.0.generation == pair.1.generation,
                                  let left = pair.0.presentationTimestamp,
                                  let right = pair.1.presentationTimestamp,
                                  left.isNumeric, right.isNumeric,
                                  right.seconds > left.seconds,
                                  right.seconds - left.seconds <= intervalLimit,
                                  let leftUptime = pair.0.deliveryUptime,
                                  let rightUptime = pair.1.deliveryUptime,
                                  rightUptime > leftUptime,
                                  rightUptime - leftUptime <= intervalLimit else { return false }
                        }
                        guard let last = lastThree.last?.deliveryUptime else { return false }
                        return now - last <= intervalLimit
                    }
                    if stable {
                        let firstDelivery = windows.compactMap { $0.first?.deliveryUptime }.max()!
                        let stableWindowStart = windows.compactMap { $0.suffix(3).first?.deliveryUptime }.max()!
                        let thirdDelivery = windows.compactMap { $0.suffix(3).last?.deliveryUptime }.max()!
                        let maximumPTSInterval = windows.flatMap { window in
                            zip(window.suffix(3), window.suffix(3).dropFirst()).compactMap { pair in
                                guard let leftPTS = pair.0.presentationTimestamp?.seconds,
                                      let rightPTS = pair.1.presentationTimestamp?.seconds else { return nil }
                                return rightPTS - leftPTS
                            }
                        }.max() ?? 0
                        return [
                            "fresh_preview_evidence": "measured_existing_route",
                            "fresh_preview_driver_count": String(drivers.count),
                            "fresh_preview_frames_per_driver": "3",
                            "fresh_preview_window_valid": "true",
                            "fresh_preview_boundary": "after_graph_ready",
                            "fresh_preview_graph_ready_ms": String((graphReadyAt - startedAt) * 1_000),
                            "fresh_preview_first_frame_ms": String((firstDelivery - startedAt) * 1_000),
                            "fresh_preview_stable_window_start_ms": String((stableWindowStart - startedAt) * 1_000),
                            "fresh_preview_stable_window_ms": String((thirdDelivery - startedAt) * 1_000),
                            "fresh_preview_max_pts_gap_seconds": String(maximumPTSInterval)
                        ]
                    }
                    try await Task.sleep(for: .milliseconds(25))
                }
                throw NSError(domain: "IP11OPT001.freshPreviewTimeout", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Existing preview route did not deliver three stable post-transition frames."])
            }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                performanceReadbackValue = "state=running;run=\(runID)"
                let began = probe.appStartUptime
                try await wait("initial_preview", timeout: 60) { ready() && nativePreviewReady() }
                add("camera_start_to_valid_preview", began, fields: [
                    "preview_evidence": activeCaptureGraph == .multiCam
                        ? "native_front_and_back_preview_layer_kvo"
                        : (probe.nativePreviewing ? "native_single_preview_layer_kvo" : "processed_preview_callback"),
                    "multicam_front_layer_is_previewing": String(probe.multiCameraPreviewReadback["multicam_front_layer_is_previewing"] ?? false),
                    "multicam_back_layer_is_previewing": String(probe.multiCameraPreviewReadback["multicam_back_layer_is_previewing"] ?? false)
                ])
                try await wait("built_in_luts", timeout: 60) { self.availableLUTs.count >= 6 }
                add("launch_to_lut_ready", began)
                if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestPerformanceLaunchOnly") {
                    save("completed")
                    return
                }
                if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestActionHighMatchedArm") {
                    try await runActionHighMotionComparisonProbe()
                    return
                }
                if multiCamHorizonReadback {
                    // Keep the readback focused on sensor originals and the
                    // Horizon outputs. A restored creative LUT would create
                    // additional per-sensor derivative variants and make the
                    // required Photos resource roles ambiguous.
                    selectLUT("identity")
                    setMultiCameraLayout(.pictureInPicture)
                    try await wait("multicam_pip_mode", timeout: 90) {
                        ready() && self.settings.mode == .dualCapture
                            && self.multiCameraLayout == .pictureInPicture
                    }

                    var baseline = settings
                    baseline.horizonLockMode = .off
                    baseline.multiCamProcessingMode = .hardwareOnly
                    baseline.outputStoragePolicy = .originalAndProcessed
                    baseline.shakeStabilizationStrength = .off
                    baseline.videoStabilizationChoice = nil
                    baseline.stabilization = .off
                    baseline.hdrEnabled = false
                    baseline.timeLapseIntervalSeconds = 0
                    applySettings(baseline)
                    try await wait("multicam_hw_only_baseline", timeout: 60) {
                        ready() && self.settings.mode == .dualCapture
                            && self.settings.multiCamProcessingMode == .hardwareOnly
                            && !self.settings.horizonLockMode.isEnabled
                    }

                    var horizonSettings = settings
                    horizonSettings.horizonLockMode = .lock360
                    horizonSettings.shakeStabilizationStrength = .off
                    horizonSettings.videoStabilizationChoice = nil
                    horizonSettings.stabilization = .off
                    applySettings(horizonSettings)
                    try await wait("multicam_horizon_preflight", timeout: 90) {
                        ready() && self.settings.horizonLockMode == .lock360
                            && self.settings.multiCamProcessingMode == .softwareAndHardware
                            && self.horizonLockPreflightTask == nil
                    }

                    let readinessStart = ProcessInfo.processInfo.systemUptime
                    let readinessDeadline = readinessStart + 45
                    var motionReadiness = await multiCamService.horizonLockReadiness()
                    while (motionReadiness[.front] != .ready || motionReadiness[.back] != .ready),
                          ProcessInfo.processInfo.systemUptime < readinessDeadline {
                        try Task.checkCancellation()
                        try await Task.sleep(for: .milliseconds(250))
                        motionReadiness = await multiCamService.horizonLockReadiness()
                    }
                    guard motionReadiness[.front] == .ready,
                          motionReadiness[.back] == .ready else {
                        throw NSError(domain: "MCHZN27001.motionNotReady", code: 1,
                            userInfo: [NSLocalizedDescriptionKey: "MultiCam Horizon motion readiness: \(motionReadiness)"])
                    }
                    add("multicam_horizon_ready", readinessStart, fields: [
                        "horizon_mode": settings.horizonLockMode.rawValue,
                        "processing_mode": settings.multiCamProcessingMode.rawValue,
                        "storage_policy": settings.outputStoragePolicy.rawValue,
                        "native_front_preview_layer_is_previewing": String(
                            probe.multiCameraPreviewReadback["multicam_front_layer_is_previewing"] ?? false
                        ),
                        "native_back_preview_layer_is_previewing": String(
                            probe.multiCameraPreviewReadback["multicam_back_layer_is_previewing"] ?? false
                        ),
                        "front_motion_readiness": motionReadiness[.front]?.rawValue ?? "missing",
                        "back_motion_readiness": motionReadiness[.back]?.rawValue ?? "missing",
                        "pip_mode": dualPreviewConfiguration.mode.rawValue
                    ])

                    let initialAssetCount = probe.savedCount
                    let recordingStart = ProcessInfo.processInfo.systemUptime
                    capture()
                    try await wait("multicam_recording_started", timeout: 45) {
                        self.isRecording && self.settings.mode == .dualCapture
                    }
                    let capturedEpoch = recordingEpoch
                    try await Task.sleep(for: .seconds(10))
                    guard isRecording, recordingEpoch == capturedEpoch else {
                        throw NSError(domain: "MCHZN27001.recordingEndedEarly", code: 1)
                    }
                    let recordingStop = ProcessInfo.processInfo.systemUptime
                    capture()
                    try await wait("multicam_sensor_outputs_saved", timeout: 240) {
                        guard !self.isRecording, ready(),
                              let jobID = self.recentResult?.metadata["processingJobID"] else {
                            return false
                        }
                        return self.captureReliabilityReadbackValue.contains("originalSavedToPhotos=true")
                            && probe.hasCompletedVideoJob(jobID)
                    }
                    guard let rawJobID = recentResult?.metadata["processingJobID"],
                          let jobID = UUID(uuidString: rawJobID) else {
                        throw NSError(domain: "MCHZN27001.missingJobID", code: 1)
                    }
                    add("multicam_record_stop_to_sensor_outputs", recordingStop, fields: [
                        "job_id": rawJobID,
                        "originals_saved": String(captureReliabilityReadbackValue.contains("originalSavedToPhotos=true")),
                        "individual_outputs_saved": "true",
                        "asset_count": String(probe.savedCount)
                    ])

                    // Foreground opt-in readback explicitly advances the same
                    // deferred job through its idle composition stage.
                    _ = try await DeferredCaptureProcessing.shared.processIdle(jobID: jobID)
                    try await wait("multicam_pip_output_saved", timeout: 240) {
                        probe.hasCompletedIdleVideoJob(rawJobID)
                    }
                    let assets = try await probe.exportSavedAssets(to: directory, expectsAudio: true)
                    func assetEnding(_ suffix: String) -> [String: String]? {
                        assets.first { $0["original_filename"]?.hasSuffix(suffix) == true }
                    }
                    let roles: [(String, String)] = [
                        ("raw_back", "-back.mov"),
                        ("raw_front", "-front.mov"),
                        ("corrected_back", "-back-horizon.mov"),
                        ("corrected_front", "-front-horizon.mov"),
                        ("corrected_pip", "-pip.mov")
                    ]
                    var roleRows: [String: [String: String]] = [:]
                    for (role, suffix) in roles {
                        guard let row = assetEnding(suffix) else {
                            throw NSError(domain: "MCHZN27001.missingAsset.\(role)", code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "Missing Photos resource ending in \(suffix); rows=\(assets)"])
                        }
                        let decodedFrames = Int(row["decoded_frames"] ?? "") ?? -1
                        let nonblackFrames = Int(row["nonblack_frames_sampled_luma"] ?? "") ?? -1
                        let verifiedLeadingGapFrames = Int(row["verified_leading_gap_decoded_frames"] ?? "") ?? -1
                        let encodedSamples = Int(row["compressed_samples"] ?? "") ?? -1
                        let frameDuration = 1 / (Double(row["fps"] ?? "") ?? 0)
                        let videoPTSQuantum = Double(row["encoded_video_output_pts_quantum_seconds"] ?? "") ?? .infinity
                        let audioPTSQuantum = Double(row["audio_output_pts_quantum_seconds"] ?? "") ?? .infinity
                        let avStartSkew = Double(row["audio_video_first_sample_skew_seconds"] ?? "")
                        let gapStatus = row["leading_gap_status"] ?? "missing"
                        let verifiedGapCount = gapStatus == "none"
                            ? verifiedLeadingGapFrames == 0
                            : (gapStatus == "verified" && verifiedLeadingGapFrames == 1)
                        let audioStartIsSynchronized = frameDuration.isFinite && frameDuration > 0
                            && videoPTSQuantum.isFinite && videoPTSQuantum > 0
                            && audioPTSQuantum.isFinite && audioPTSQuantum > 0
                            && avStartSkew?.isFinite == true
                            && abs(avStartSkew ?? .infinity)
                                <= frameDuration + max(videoPTSQuantum, audioPTSQuantum) + 0.0001
                        guard row["pts_regressions"] == "0",
                              verifiedGapCount,
                              row["decoded_encoded_output_pts_match"] == "true",
                              row["compressed_multi_sample_buffers"] == "0",
                              decodedFrames > 0,
                              nonblackFrames + verifiedLeadingGapFrames == decodedFrames,
                              encodedSamples + verifiedLeadingGapFrames == decodedFrames,
                              audioStartIsSynchronized,
                              (Int(row["audio_samples"] ?? "0") ?? 0) > 0,
                              (Int(row["width"] ?? "0") ?? 0) > 0,
                              (Int(row["height"] ?? "0") ?? 0) > 0 else {
                            throw NSError(domain: "MCHZN27001.invalidAsset.\(role)", code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "Invalid Photos readback for \(role): \(row)"])
                        }
                        roleRows[role] = row
                    }
                    guard assets.count >= 5,
                          let rawBack = roleRows["raw_back"], let correctedBack = roleRows["corrected_back"],
                          let rawFront = roleRows["raw_front"], let correctedFront = roleRows["corrected_front"] else {
                        throw NSError(domain: "MCHZN27001.incompleteAssetSet", code: 1)
                    }
                    for (raw, corrected, role) in [
                        (rawBack, correctedBack, "back"), (rawFront, correctedFront, "front")
                    ] {
                        let rawWidth = Int(raw["width"] ?? "0") ?? 0
                        let rawHeight = Int(raw["height"] ?? "0") ?? 0
                        let correctedWidth = Int(corrected["width"] ?? "0") ?? 0
                        let correctedHeight = Int(corrected["height"] ?? "0") ?? 0
                        guard correctedWidth <= rawWidth, correctedHeight <= rawHeight,
                              correctedWidth < rawWidth || correctedHeight < rawHeight else {
                            throw NSError(domain: "MCHZN27001.correctedRasterNotCropped.\(role)", code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "Raw/corrected dimensions for \(role): \(rawWidth)x\(rawHeight) -> \(correctedWidth)x\(correctedHeight)"])
                        }
                    }
                    rows.append(contentsOf: assets.map { $0.merging(["metric": "saved_asset"]) { _, new in new } })
                    let captureMetadata = recentResult?.metadata ?? [:]
                    let pathFields = [
                        "raw_back_path": captureMetadata["backVideoURL"] ?? "unavailable",
                        "raw_front_path": captureMetadata["frontVideoURL"] ?? "unavailable",
                        "corrected_back_path": captureMetadata["backHorizonVideoURL"] ?? "unavailable",
                        "corrected_front_path": captureMetadata["frontHorizonVideoURL"] ?? "unavailable",
                        "sync_manifest_path": captureMetadata["multicamSyncManifestPath"] ?? "unavailable",
                        "back_corrected_offset_seconds": captureMetadata["backHorizonStartOffsetSeconds"] ?? "unavailable",
                        "front_corrected_offset_seconds": captureMetadata["frontHorizonStartOffsetSeconds"] ?? "unavailable",
                        "horizon_output_errors": captureMetadata["horizonOutputErrors"].flatMap {
                            $0.isEmpty ? nil : $0
                        } ?? "none",
                        "asset_count": String(assets.count),
                        "expected_roles": roles.map(\.0).joined(separator: ","),
                        "minimum_initial_asset_count": String(initialAssetCount)
                    ]
                    add("multicam_horizon_photos_readback", recordingStart, fields: pathFields)
                    try probe.exportProcessDiagnostics(to: directory)
                    save("completed")
                    return
                }
                if recordingOnly, !horizonOnly,
                   ProcessInfo.processInfo.arguments.contains("-camera.video.frameRate") {
                    // Apply the explicit test format after launch defaults have
                    // resolved. The saved track remains the actual-format proof.
                    var requested = settings
                    requested.frameRate = UserDefaults.standard.double(forKey: "camera.video.frameRate")
                    if let raw = UserDefaults.standard.string(forKey: "camera.video.resolution"),
                       let resolution = CaptureVideoResolution(rawValue: raw) {
                        requested.videoResolution = resolution
                    }
                    applySettings(requested)
                    try await wait("explicit_test_format") {
                        ready() && self.settings.frameRate == requested.frameRate
                            && self.settings.videoResolution == requested.videoResolution
                    }
                }
                if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestPerformanceStabilization") {
                    let arguments = ProcessInfo.processInfo.arguments
                    let physicalShake = arguments.contains("-ShotGuideUITestPerformanceStabilizationPhysical")
                    let selectedChoice: VideoStabilizationChoice?
                    if let index = arguments.firstIndex(of: "-ShotGuideUITestStabilizationChoice") {
                        guard arguments.indices.contains(index + 1),
                              let choice = VideoStabilizationChoice(rawValue: arguments[index + 1]) else {
                            throw NSError(domain: "ACTION2701.invalidChoice", code: 1)
                        }
                        selectedChoice = choice
                    } else { selectedChoice = nil }
                    let pairStrengthIndex = arguments.firstIndex(of: "-ShotGuideUITestStabilizationPairStrength")
                    var pairStrength: ShakeStabilizationStrength?
                    var pairStart: TimeInterval?
                    if let index = pairStrengthIndex {
                        guard physicalShake, index + 1 < arguments.count,
                              let strength = ShakeStabilizationStrength(rawValue: arguments[index + 1]),
                              strength == .off || strength == .high,
                              let startIndex = arguments.firstIndex(of: "-ShotGuideUITestStabilizationPairStart"),
                              startIndex + 1 < arguments.count,
                              let start = Double(arguments[startIndex + 1]), start.isFinite else {
                            throw NSError(domain: "STABPAIR01.invalidArguments", code: 1)
                        }
                        pairStrength = strength
                        pairStart = start
                    }
                    setMode(.video)
                    try await wait("stabilization_video") { ready() && self.settings.mode == .video }
                    var baseline = settings
                    baseline.horizonLockMode = .off
                    baseline.shakeStabilizationStrength = .off
                    baseline.videoStabilizationChoice = nil
                    baseline.stabilization = physicalShake ? .off : .auto
                    baseline.enhancedMicrophoneEnabled = false
                    baseline.timeLapseIntervalSeconds = 0
                    baseline.videoResolution = .hd1080
                    baseline.frameRate = 30
                    if pairStrength != nil || selectedChoice != nil {
                        guard let wide = availableLenses.first(where: { $0.position == .back && $0.kind == .wide && !$0.isVirtualDevice }) else {
                            throw NSError(domain: "STABPAIR01.physicalWideUnavailable", code: 1)
                        }
                        baseline.lensID = wide.id
                        baseline.position = .back
                        baseline.zoomFactor = wide.minimumZoomFactor
                    }
                    applySettings(baseline)
                    try await wait("stabilization_baseline") { ready() && self.settings.horizonLockMode == .off }
                    for horizon in (physicalShake || selectedChoice != nil ? [false] : [false, true]) {
                        var mode = settings
                        mode.horizonLockMode = horizon ? .lock360 : .off
                        applySettings(mode)
                        try await wait("stabilization_horizon") {
                            ready() && self.horizonLockPreflightTask == nil
                                && self.settings.horizonLockMode.isEnabled == horizon
                        }
                        let strengths: [ShakeStabilizationStrength] = selectedChoice.map { _ in [.off] } ?? pairStrength.map { [$0] }
                            ?? (physicalShake ? [.off, .high] : ShakeStabilizationStrength.allCases)
                        for strength in strengths {
                            var requested = settings
                            requested.shakeStabilizationStrength = strength
                            requested.videoStabilizationChoice = selectedChoice
                            applySettings(requested)
                            try await wait("stabilization_strength") {
                                ready() && self.horizonLockPreflightTask == nil
                                    && self.settings.shakeStabilizationStrength == strength
                                    && (selectedChoice == nil || self.settings.videoStabilizationChoice == selectedChoice)
                            }
                            try await Task.sleep(for: .seconds(2))
                            var fields = await captureService.stabilizationProbeReadback()
                            fields["requested_strength"] = strength.rawValue
                            fields["requested_choice"] = selectedChoice?.rawValue ?? "legacy"
                            add("stabilization_preview", ProcessInfo.processInfo.systemUptime, fields: fields)
                            let countBefore = probe.savedCount
                            if let pairStart {
                                fields["scheduled_start_epoch"] = String(pairStart)
                                save("running", phase: "pair_ready_" + strength.rawValue)
                                try await wait("pair_ready_" + strength.rawValue, timeout: 180) {
                                    Date().timeIntervalSince1970 >= pairStart
                                }
                                guard Date().timeIntervalSince1970 - pairStart < 1,
                                      ready(), !isRecording else {
                                    throw NSError(domain: "STABPAIR01.startWindowMissed", code: 1)
                                }
                            } else if physicalShake {
                                publishDiagnosticsStatus("Shake test \(strength.rawValue): recording starts in 15 seconds.")
                                save("running", phase: "physical_prepare_" + strength.rawValue)
                                try await Task.sleep(for: .seconds(15))
                            }
                            capture()
                            try await wait("stabilization_recording") { self.isRecording }
                            let epoch = recordingEpoch
                            let observedStart = Date().timeIntervalSince1970
                            if let pairStart {
                                add("paired_recording_started", ProcessInfo.processInfo.systemUptime,
                                    fields: ["scheduled_start_epoch": String(pairStart),
                                             "recording_observed_epoch": String(observedStart),
                                             "requested_strength": strength.rawValue])
                            }
                            save("running", phase: "physical_recording_" + strength.rawValue)
                            try await Task.sleep(for: .seconds(pairStart != nil ? 60 : (physicalShake ? 15 : (selectedChoice != nil ? 10 : 3))))
                            guard isRecording, recordingEpoch == epoch else {
                                throw NSError(domain: "STAB270001.recordingEndedEarly", code: 1)
                            }
                            fields = await captureService.stabilizationProbeReadback()
                            fields["requested_strength"] = strength.rawValue
                            fields["requested_choice"] = selectedChoice?.rawValue ?? "legacy"
                            fields["physical_comparison"] = String(physicalShake)
                            if physicalShake || selectedChoice != nil {
                                // STBAUT1011: legacy strength probes now exercise the
                                // same unified Off/On behavior as the visible control.
                                let enabled = selectedChoice.map { $0.unified != .off } ?? strength.isEnabled
                                let expectedActive = enabled ? (fields["movie_active"] ?? "unavailable") : "0"
                                if enabled, !["1", "6"].contains(expectedActive) {
                                    capture()
                                    throw NSError(domain: "STBAUT1011.unexpectedAutoMode", code: 1)
                                }
                                guard fields["movie_recording"] == "true", fields["movie_active"] == expectedActive else {
                                    capture()
                                    throw NSError(domain: "STAB270001.unexpectedActiveStabilization", code: 1,
                                        userInfo: [NSLocalizedDescriptionKey: String(describing: fields)])
                                }
                            }
                            add("stabilization_recording", ProcessInfo.processInfo.systemUptime, fields: fields)
                            capture()
                            try await wait("stabilization_saved", timeout: 180) {
                                !self.isRecording && ready() && probe.savedCount > countBefore
                                    && self.captureReliabilityReadbackValue.contains("originalSavedToPhotos=true")
                            }
                            add("stabilization_saved", ProcessInfo.processInfo.systemUptime,
                                fields: ["requested_strength": strength.rawValue, "readback": captureReliabilityReadbackValue])
                        }
                    }
                    let assets = try await probe.exportSavedAssets(to: directory, expectsAudio: settings.includeAudio)
                    guard assets.count >= (pairStrength != nil || selectedChoice != nil ? 1 : (physicalShake ? 2 : 8)) else { throw NSError(domain: "STAB270001.insufficientSavedAssets", code: 1) }
                    rows.append(contentsOf: assets.map { $0.merging(["metric": "saved_asset"]) { _, new in new } })
                    try probe.exportProcessDiagnostics(to: directory)
                    save("completed")
                    return
                }
                if !recordingOnly {
                    let modes = availableModes.filter { Self.isEnabledProductMode($0) && (modesOnly || $0 != .photo) }
                    guard !modes.isEmpty else { throw NSError(domain: "IP11OPT001.noModes", code: 1) }
                    let modePairs = modesOnly
                        ? CaptureModeBenchmarkPlan.directedPairs(modes: modes, repetitions: 3) : []
                    if modesOnly { plannedModeTransitions = modePairs.count }
                    for index in 0..<plannedModeTransitions {
                        if modesOnly {
                            let source = modePairs[index].source
                            setMode(source)
                            try await wait("source_\(source.rawValue)") { ready() && self.settings.mode == source }
                        }
                        let sourceMode = settings.mode
                        let requested = modesOnly ? modePairs[index].target
                            : (index.isMultiple(of: 2) ? modes[(index / 2) % modes.count] : .photo)
                        let target = requested == .dualCapture ? multiCameraLayout.engineMode : requested
                        let frameSnapshot = frameProgressSnapshot()
                        let start = ProcessInfo.processInfo.systemUptime
                        setMode(target)
                        try await wait("mode_\(target.rawValue)") { ready() && self.settings.mode == target }
                        let graphReadyAt = ProcessInfo.processInfo.systemUptime
                        guard settings.mode == target else {
                            throw NSError(domain: "IP11OPT001.modeFallback", code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "Requested \(target.rawValue), applied \(settings.mode.rawValue)"])
                        }
                        let drivers = try await frameDrivers(for: settings)
                        let baselines = try frameBaselines(for: drivers, from: frameSnapshot)
                        let inputReadback = await activeVideoInputReadback()
                        let activeLensID = inputReadback["actual_active_video_device_id"] ?? "unavailable"
                        let requestedLensID = settings.mode == .dualAspect
                            ? dualAspectPreviewConfiguration.lensConfiguration.verticalLensID : settings.lensID
                        let lensMatches = settings.usesMultiCamSession || settings.mode == .multiPhoto
                            || requestedLensID == nil || activeLensID == requestedLensID
                        if !modesOnly, !lensMatches, let selectedLensID = requestedLensID {
                            throw NSError(domain: "IP11OPT001.modeLensFallback", code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "Mode \(target.rawValue) requested lens \(selectedLensID), active input is \(activeLensID)"])
                        }
                        var fields = inputReadback.merging([
                            "iteration": String(index),
                            "target": target.rawValue,
                            "source": sourceMode.rawValue,
                            "resolved_mode": settings.mode.rawValue,
                            "measurement_boundary": "graph_ready",
                            "requested_lens_id": requestedLensID ?? "automatic",
                            "lens_matches": String(lensMatches),
                            "thermal_state": String(ProcessInfo.processInfo.thermalState.rawValue),
                            "fresh_preview_route": drivers == nil
                                ? "unavailable_no_existing_sensor_sample_route"
                                : "existing_sensor_sample_route"
                        ]) { _, new in new }
                        fields.merge(previewPolicyFields()) { _, new in new }
                        add("mode_graph_ready", start, fields: fields,
                            elapsedMilliseconds: (graphReadyAt - start) * 1_000)
                        if let drivers {
                            let windowFields = try await waitForStablePreviewWindow(
                                drivers: drivers,
                                baselines: baselines,
                                startedAt: start,
                                graphReadyAt: graphReadyAt,
                                expectedFPS: capability.activeVideoFrameRate ?? settings.frameRate
                            )
                            fields.merge(windowFields) { _, new in new }
                            fields["iteration"] = String(index)
                            fields["target"] = target.rawValue
                            fields["actual_active_video_device_id"] = activeLensID
                            add("mode_stable_preview", start, fields: fields,
                                elapsedMilliseconds: Double(windowFields["fresh_preview_stable_window_ms"] ?? ""))
                        }
                    }
                    if modesOnly {
                        // MODBEN1002: exercise latest-request wins while the first
                        // hardware transition is still running, outside timed pairs.
                        let bursts: [[CameraMode]] = [
                            [.dualCapture, .photo, .dualAspect],
                            [.photo, .dualAspect, .video],
                            [.dualCapture, .video, .photo]
                        ]
                        for round in 0..<3 {
                            for requests in bursts where requests.allSatisfy({ modes.contains($0) }) {
                                let final = requests[2]
                                let start = ProcessInfo.processInfo.systemUptime
                                for request in requests { setMode(request) }
                                try await wait("burst_\(final.rawValue)") {
                                    ready() && self.settings.mode == final
                                }
                                let expectedLens = final == .dualAspect
                                    ? dualAspectPreviewConfiguration.lensConfiguration.verticalLensID : settings.lensID
                                let input = await activeVideoInputReadback()
                                let matches = expectedLens == nil
                                    || input["actual_active_video_device_id"] == expectedLens
                                add("mode_request_burst", start, fields: input.merging([
                                    "iteration": String(round), "target": final.rawValue,
                                    "resolved_mode": settings.mode.rawValue, "lens_matches": String(matches),
                                    "requests": requests.map(\.rawValue).joined(separator: ",")
                                ]) { _, new in new })
                            }
                        }
                        try probe.exportProcessDiagnostics(to: directory)
                        save("completed")
                        return
                    }
                    let lenses = availableLenses.filter { !$0.isVirtualDevice }
                    guard lenses.count >= 2 else { throw NSError(domain: "IP11OPT001.insufficientLenses", code: 1) }
                    let initialLensIndex = lenses.firstIndex(where: { $0.id == settings.lensID }) ?? -1
                    for index in 0..<20 {
                        let lens = lenses[(initialLensIndex + index + 1) % lenses.count]
                        var updated = settings
                        updated.lensID = lens.id
                        updated.zoomFactor = lens.minimumZoomFactor
                        let frameSnapshot = frameProgressSnapshot()
                        let start = ProcessInfo.processInfo.systemUptime
                        applySettings(updated)
                        try await wait("lens") { ready() && self.settings.lensID == lens.id }
                        let graphReadyAt = ProcessInfo.processInfo.systemUptime
                        let drivers = try await frameDrivers(for: settings)
                        let baselines = try frameBaselines(for: drivers, from: frameSnapshot)
                        let inputReadback = await activeVideoInputReadback()
                        let activeLensID = settings.usesMultiCamSession
                            ? inputReadback["actual_back_camera_id"] ?? "unavailable"
                            : inputReadback["actual_active_video_device_id"] ?? "unavailable"
                        guard activeLensID == lens.id else {
                            throw NSError(domain: "IP11OPT001.lensFallback", code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "Requested lens \(lens.id), active input is \(activeLensID)"])
                        }
                        var fields = inputReadback.merging([
                            "iteration": String(index),
                            "lens": lens.kind.rawValue,
                            "requested_lens_id": lens.id,
                            "measurement_boundary": "graph_ready",
                            "fresh_preview_route": drivers == nil
                                ? "unavailable_no_existing_sensor_sample_route"
                                : "existing_sensor_sample_route"
                        ]) { _, new in new }
                        fields.merge(previewPolicyFields()) { _, new in new }
                        fields["actual_active_video_device_id"] = activeLensID
                        add("lens_graph_ready", start, fields: fields,
                            elapsedMilliseconds: (graphReadyAt - start) * 1_000)
                        if let drivers {
                            let windowFields = try await waitForStablePreviewWindow(
                                drivers: drivers,
                                baselines: baselines,
                                startedAt: start,
                                graphReadyAt: graphReadyAt,
                                expectedFPS: capability.activeVideoFrameRate ?? settings.frameRate
                            )
                            fields.merge(windowFields) { _, new in new }
                            fields["iteration"] = String(index)
                            fields["lens"] = lens.kind.rawValue
                            fields["requested_lens_id"] = lens.id
                            fields["actual_active_video_device_id"] = activeLensID
                            add("lens_stable_preview", start, fields: fields,
                                elapsedMilliseconds: Double(windowFields["fresh_preview_stable_window_ms"] ?? ""))
                        }
                    }
                    for horizon in [false, true] {
                        setMode(.video)
                        try await wait("video") { ready() && self.settings.mode == .video }
                        var updated = settings
                        updated.horizonLockMode = horizon ? .lock360 : .off
                        applySettings(updated)
                        try await wait("horizon") { ready() && self.settings.horizonLockMode.isEnabled == horizon }
                        let before = CameraPerformanceProbe.environment()
                        let start = ProcessInfo.processInfo.systemUptime
                        probe.beginFrames(expectedFPS: self.capability.activeVideoFrameRate)
                        try await Task.sleep(for: .seconds(60))
                        var fields = probe.endFrames(expectedFPS: self.capability.activeVideoFrameRate)
                        let after = CameraPerformanceProbe.environment()
                        fields["cpu_seconds"] = String((Double(after["cpu_seconds"]!) ?? 0) - (Double(before["cpu_seconds"]!) ?? 0))
                        fields["peak_rss_bytes"] = after["peak_rss_bytes"]
                        fields["horizon"] = String(horizon)
                        add("preview_60s", start, fields: fields)
                    }
                    setMode(.photo)
                    try await wait("photo") { ready() && self.settings.mode == .photo }
                    for index in 0..<10 {
                        let oldCount = probe.savedCount
                        let start = ProcessInfo.processInfo.systemUptime
                        capture()
                        try await wait("photo_saved", timeout: 180) { ready() && probe.savedCount > oldCount && self.captureReliabilityReadbackValue.contains("savedToPhotos=true") }
                        add("photo_to_library", start, fields: ["iteration": String(index)])
                    }
                }
                setMode(.video)
                try await wait("video") { ready() && self.settings.mode == .video }
                for index in 0..<(recordingOnly ? 1 : 5) {
                    var updated = settings
                    updated.horizonLockMode = horizonOnly || !index.isMultiple(of: 2) ? .lock360 : .off
                    applySettings(updated)
                    try await wait("recording_ready") { ready() && self.settings.horizonLockMode == updated.horizonLockMode }
                    let physicalRotation = ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestPerformancePhysicalRotation")
                    if physicalRotation {
                        publishDiagnosticsStatus("Rotation test: hold upright. Recording starts in 10 seconds.")
                        try await Task.sleep(for: .seconds(10))
                    }
                    let oldCount = probe.savedCount
                    let start = ProcessInfo.processInfo.systemUptime
                    capture()
                    try await wait("recording_started") { self.isRecording }
                    let measuredRecordingEpoch = recordingEpoch
                    add("record_start", start, fields: ["iteration": String(index)])
                    if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestPerformanceRuntimeReset") {
                        try await Task.sleep(for: .seconds(2))
                        let interruptedSession = previewSession
                        let interruptedSettings = settings
                        let resetStart = ProcessInfo.processInfo.systemUptime
                        NotificationCenter.default.post(name: AVCaptureSession.runtimeErrorNotification,
                            object: interruptedSession, userInfo: [AVCaptureSessionErrorKey:
                                NSError(domain: AVFoundationErrorDomain, code: AVError.mediaServicesWereReset.rawValue)])
                        try await wait("runtime_reset_recovered", timeout: 60) {
                            !self.isRecording && ready() && self.previewSession !== interruptedSession
                                && probe.savedCount > oldCount
                        }
                        guard settings.mode == interruptedSettings.mode,
                              settings.videoResolution == interruptedSettings.videoResolution,
                              settings.frameRate == interruptedSettings.frameRate,
                              settings.horizonLockMode == interruptedSettings.horizonLockMode else {
                            throw NSError(domain: "RECOV27002.changedSettings", code: 1)
                        }
                        add("runtime_reset_recovered", resetStart, fields: ["fresh_session": "true",
                            "recording": String(isRecording), "settings_preserved": "true"])
                        break
                    }
                    try await Task.sleep(for: .seconds(physicalRotation ? 30 : 10))
                    guard isRecording, recordingEpoch == measuredRecordingEpoch else {
                        throw NSError(domain: "IP11OPT001.recordingEndedEarly", code: 1)
                    }
                    let stop = ProcessInfo.processInfo.systemUptime
                    capture()
                    guard settings.outputStoragePolicy == .originalAndProcessed else {
                        throw NSError(domain: "IP11OPT001.originalSaveUnavailable", code: 1,
                            userInfo: [NSLocalizedDescriptionKey: "Original Photos latency requires originalAndProcessed storage policy; applied \(settings.outputStoragePolicy.rawValue)."])
                    }
                    try await wait("video_originals_saved", timeout: 180) {
                        guard !self.isRecording, ready(),
                              let jobID = self.recentResult?.metadata["processingJobID"] else { return false }
                        return probe.hasCompletedOriginalVideoJob(jobID)
                    }
                    guard let originalJobID = recentResult?.metadata["processingJobID"] else {
                        throw NSError(domain: "IP11OPT001.missingOriginalJobID", code: 1)
                    }
                    let originalIdentifiers = probe.originalVideoIdentifiers(for: originalJobID)
                    guard !originalIdentifiers.isEmpty else {
                        throw NSError(domain: "IP11OPT001.missingOriginalAssetIDs", code: 1)
                    }
                    add("record_stop_to_originals_saved", stop, fields: [
                        "iteration": String(index),
                        "stage": "originals_saved_before_priority_processing",
                        "storage_policy": settings.outputStoragePolicy.rawValue,
                        "processing_job_id": originalJobID,
                        "original_asset_ids": originalIdentifiers.joined(separator: ","),
                        "readback": captureReliabilityReadbackValue
                    ])
                    if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestPerformanceWaitForProcessing"),
                       let jobID = self.recentResult?.metadata["processingJobID"] {
                        try await wait("video_processed", timeout: 180) { probe.hasCompletedVideoJob(jobID) }
                        add("record_stop_to_priority_processed_library", stop, fields: [
                            "iteration": String(index),
                            "stage": "priority_processed_assets_saved",
                            "processing_job_id": jobID
                        ])
                    }
                }
                let assets = try await probe.exportSavedAssets(to: directory,
                    expectsAudio: !(recordingOnly && self.settings.timeLapseIntervalSeconds > 0))
                guard assets.count >= (recordingOnly ? 1 : 15) else { throw NSError(domain: "IP11OPT001.insufficientSavedAssets", code: 1) }
                rows.append(contentsOf: assets.map { $0.merging(["metric": "saved_asset"]) { _, new in new } })
                save("completed")
            } catch {
                save("failed", error: String(describing: error))
                try? probe.exportProcessDiagnostics(to: directory)
            }
        }
    }
}

/// Test-only CoreMotion sampling; samples never feed capture or preview behavior.
private final class ActionHighMotionSampleCapture: @unchecked Sendable {
    struct Sample: Codable, Sendable {
        let callbackUptime: Double
        let coreMotionTimestamp: Double
        let rotationRate: [Double]
        let userAcceleration: [Double]
        let attitude: [Double]
    }

    private let manager = CMMotionManager()
    private let queue: OperationQueue = {
        let value = OperationQueue()
        value.name = "ShotGuide.ACTION2701.motion"
        value.maxConcurrentOperationCount = 1
        value.qualityOfService = .userInitiated
        return value
    }()
    private let lock = NSLock()
    private var samples: [Sample] = []
    private var callbackError: String?
    private let capacity = 6_500

    func start() throws {
        guard manager.isDeviceMotionAvailable else {
            throw NSError(domain: "ACTION2701.motionUnavailable", code: 1)
        }
        manager.deviceMotionUpdateInterval = 0.01
        manager.startDeviceMotionUpdates(to: queue) { [weak self] motion, error in
            guard let self else { return }
            if let error {
                self.lock.lock()
                if self.callbackError == nil { self.callbackError = String(describing: error) }
                self.lock.unlock()
                return
            }
            guard let motion else { return }
            let rate = motion.rotationRate
            let acceleration = motion.userAcceleration
            let attitude = motion.attitude
            let sample = Sample(
                callbackUptime: ProcessInfo.processInfo.systemUptime,
                coreMotionTimestamp: motion.timestamp,
                rotationRate: [rate.x, rate.y, rate.z],
                userAcceleration: [acceleration.x, acceleration.y, acceleration.z],
                attitude: [attitude.roll, attitude.pitch, attitude.yaw]
            )
            self.lock.lock()
            if self.samples.count < self.capacity { self.samples.append(sample) }
            self.lock.unlock()
        }
    }

    func stop() -> (samples: [Sample], error: String?) {
        manager.stopDeviceMotionUpdates()
        lock.lock()
        defer { lock.unlock() }
        return (samples, callbackError)
    }
}

extension CameraCaptureController {
    /// Runs one arm of the four-run matched Action/High physical comparison.
    /// CameraPerformanceProbe dispatches this only for an explicit UI-test arm.
    @MainActor
    func runActionHighMotionComparisonProbe() async {
        let arguments = ProcessInfo.processInfo.arguments
        guard let armIndex = arguments.firstIndex(of: "-ShotGuideUITestActionHighMatchedArm"),
              arguments.indices.contains(armIndex + 1) else { return }
        let arm = arguments[armIndex + 1]
        guard ["high1", "action1", "action2", "high2"].contains(arm) else {
            performanceReadbackValue = "state=failed;error=invalid_matched_arm_\(arm)"
            return
        }
        let choice: VideoStabilizationChoice = arm.hasPrefix("action") ? .action : .high
        let expectedMode = choice == .action ? "5" : "3"
        let runID = UUID().uuidString
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ACTION2701/Matched/\(arm)-\(runID)", isDirectory: true)
        let probe = CameraPerformanceProbe.shared
        var rows: [[String: String]] = []
        var report: [String: Any] = [
            "request_id": "ACTION2701-MATCHED",
            "run_id": runID,
            "arm": arm,
            "choice": choice.rawValue,
            "expected_mode": expectedMode,
            "artifact_directory": directory.path,
            "status": "running",
            "measurements": rows,
            "environment": CameraPerformanceProbe.environment()
        ]

        func publish(_ status: String, error: String? = nil, phase: String? = nil) {
            report["status"] = status
            report["phase"] = phase ?? rows.last?["metric"] ?? "starting"
            report["measurements"] = rows
            report["settings"] = String(describing: settings)
            report["capture_state"] = [
                "busy": isBusy,
                "recording": isRecording,
                "transitioning": isModeTransitioning,
                "active_session": hasActiveCaptureSession
            ]
            report["saved_asset_count"] = probe.savedCount
            report["capture_readback"] = captureReliabilityReadbackValue
            if let error { report["error"] = error }
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: directory.appendingPathComponent("measurements.json"), options: .atomic)
                performanceReadbackValue = "state=\(status);run=\(runID);report=" + (String(data: data, encoding: .utf8) ?? "{}")
            }
        }

        @MainActor func wait(
            _ name: String,
            timeout: TimeInterval = 90,
            until predicate: @MainActor () -> Bool
        ) async throws {
            let deadline = ProcessInfo.processInfo.systemUptime + timeout
            var nextStatus = ProcessInfo.processInfo.systemUptime + 5
            while !predicate() {
                try Task.checkCancellation()
                let now = ProcessInfo.processInfo.systemUptime
                if now >= nextStatus {
                    publish("running", phase: name)
                    nextStatus = now + 5
                }
                guard now < deadline else {
                    throw NSError(domain: "ACTION2701.timeout.\(name)", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for \(name); lastError=\(lastError ?? "none")"])
                }
                try await Task.sleep(for: .milliseconds(50))
            }
        }

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            performanceReadbackValue = "state=running;run=\(runID)"
            try await wait("initial_ready", timeout: 60) {
                accessState == .ready && !isBusy && !isModeTransitioning && hasActiveCaptureSession
            }
            if settings.mode != .video {
                setMode(.video)
                try await wait("video_mode") {
                    accessState == .ready && !isBusy && !isModeTransitioning && settings.mode == .video
                }
            }
            guard let wide = availableLenses.first(where: {
                $0.position == .back && $0.kind == .wide && !$0.isVirtualDevice
            }) else {
                throw NSError(domain: "ACTION2701.physicalWideUnavailable", code: 1)
            }

            var baseline = settings
            baseline.mode = .video
            baseline.position = .back
            baseline.lensID = wide.id
            baseline.zoomFactor = wide.minimumZoomFactor
            baseline.horizonLockMode = .off
            baseline.enhancedMicrophoneEnabled = false
            baseline.timeLapseIntervalSeconds = 0
            baseline.hdrEnabled = false
            baseline.videoCodec = .hevc
            baseline.videoCaptureFraming = .automatic
            baseline.shakeStabilizationStrength = .off
            baseline.videoStabilizationChoice = nil
            baseline.stabilization = .off
            applySettings(baseline)
            try await wait("common_baseline") {
                accessState == .ready && !isBusy && !isModeTransitioning
                    && settings.mode == .video && settings.position == .back
                    && settings.lensID == wide.id && !settings.horizonLockMode.isEnabled
            }

            var highSettings = baseline
            highSettings.videoStabilizationChoice = .high
            var actionSettings = baseline
            actionSettings.videoStabilizationChoice = .action
            let highOptions = VideoCombinationFormatPolicy.options(settings: highSettings, capability: capability)
            let actionOptions = VideoCombinationFormatPolicy.options(settings: actionSettings, capability: capability)
            let actionKeys = Set(actionOptions.map { "\($0.width)x\($0.height)@\($0.frameRate)" })
            guard let commonOption = highOptions.first(where: {
                actionKeys.contains("\($0.width)x\($0.height)@\($0.frameRate)")
            }) else {
                throw NSError(domain: "ACTION2701.noCommonModeFormat", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "High and Action have no common supported format/FPS on the physical wide camera."])
            }
            let formatFields = [
                "common_physical_lens_id": wide.id,
                "common_requested_width": String(commonOption.width),
                "common_requested_height": String(commonOption.height),
                "common_requested_fps": String(commonOption.frameRate),
                "format_selection_policy": "highest_common_resolution_then_fps"
            ]

            var requested = settings
            requested.shakeStabilizationStrength = .off
            requested.videoStabilizationChoice = choice
            applySettings(requested)
            try await wait("choice_applied") {
                accessState == .ready && !isBusy && !isModeTransitioning
                    && settings.effectiveVideoStabilizationChoice == choice
            }

            // Pin the intersection after choice-driven max selection. A
            // resolution/FPS-only change does not run the max selector again.
            requested = settings
            requested.videoResolution = commonOption.resolution
            requested.frameRate = commonOption.frameRate
            applySettings(requested)
            try await wait("common_format_pinned") {
                accessState == .ready && !isBusy && !isModeTransitioning
                    && settings.videoResolution == commonOption.resolution
                    && abs(settings.frameRate - commonOption.frameRate) < 0.01
            }
            var previewReadback = await captureService.stabilizationProbeReadback()
            previewReadback.merge(formatFields) { _, new in new }
            previewReadback["requested_choice"] = choice.rawValue
            previewReadback["requested_strength"] = "off"
            rows.append(["metric": "matched_preview_readback"].merging(previewReadback) { _, new in new })
            publish("running", phase: "matched_preview_readback")

            publishDiagnosticsStatus("Matched \(choice.rawValue.uppercased()): repeat the same handheld path from 00:10 to 00:40. Recording starts in 15 seconds and lasts 60 seconds.")
            try await Task.sleep(for: .seconds(15))
            let oldAssetCount = probe.savedCount
            let motion = ActionHighMotionSampleCapture()
            try motion.start()
            defer { _ = motion.stop() }
            let captureRequestUptime = ProcessInfo.processInfo.systemUptime
            capture()
            try await wait("recording_started", timeout: 45) { isRecording }
            let activeRecordingEpoch = recordingEpoch
            let recordingStartUptime = ProcessInfo.processInfo.systemUptime
            let recordingStartThermalState = ProcessInfo.processInfo.thermalState.rawValue
            let readbackDeadline = ProcessInfo.processInfo.systemUptime + 2
            var startFields = await captureService.stabilizationProbeReadback()
            while ProcessInfo.processInfo.systemUptime < readbackDeadline,
                  startFields["movie_recording"] != "true"
                    || startFields["movie_supported"] != "true"
                    || startFields["movie_preferred"] != expectedMode
                    || startFields["movie_active"] != expectedMode
                    || startFields["device_format"] != "\(commonOption.width)x\(commonOption.height)"
                    || Double(startFields["device_fps"] ?? "").map({ abs($0 - commonOption.frameRate) < 0.5 }) != true {
                try await Task.sleep(for: .milliseconds(100))
                startFields = await captureService.stabilizationProbeReadback()
            }
            var startRow = formatFields
            startRow.merge(startFields) { _, new in new }
            startRow["metric"] = "matched_recording_start"
            startRow["choice"] = choice.rawValue
            startRow["recording_epoch"] = String(activeRecordingEpoch)
            startRow["capture_request_uptime"] = String(captureRequestUptime)
            startRow["recording_start_observed_uptime"] = String(recordingStartUptime)
            startRow["recording_start_thermal_state"] = String(recordingStartThermalState)
            startRow["requested_active_mode"] = expectedMode
            let actualFPS = Double(startFields["device_fps"] ?? "")
            guard startFields["movie_recording"] == "true",
                  startFields["movie_supported"] == "true",
                  startFields["movie_preferred"] == expectedMode,
                  startFields["movie_active"] == expectedMode,
                  startFields["device_format"] == "\(commonOption.width)x\(commonOption.height)",
                  actualFPS.map({ abs($0 - commonOption.frameRate) < 0.5 }) == true else {
                capture()
                _ = motion.stop()
                throw NSError(domain: "ACTION2701.actualFormatOrModeMismatch", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Matched output readback mismatch: \(startRow)"])
            }
            rows.append(startRow)
            publish("running", phase: "matched_recording_started")
            try await Task.sleep(for: .seconds(60))
            guard isRecording, recordingEpoch == activeRecordingEpoch else {
                _ = motion.stop()
                throw NSError(domain: "ACTION2701.recordingEndedEarly", code: 1)
            }
            let stopRequestUptime = ProcessInfo.processInfo.systemUptime
            capture()
            try await wait("recording_stopped", timeout: 60) { !isRecording }
            let recordingStopObservedUptime = ProcessInfo.processInfo.systemUptime
            let recordingStopThermalState = ProcessInfo.processInfo.thermalState.rawValue
            let motionResult = motion.stop()
            let motionURL = directory.appendingPathComponent("motion-samples.json")
            try JSONEncoder().encode(motionResult.samples).write(to: motionURL, options: .atomic)
            try await wait("originals_saved", timeout: 90) {
                probe.savedCount > oldAssetCount
                    && captureReliabilityReadbackValue.contains("originalSavedToPhotos=true")
            }
            rows.append([
                "metric": "matched_photo_save",
                "saved_count": String(probe.savedCount),
                "stop_to_original_saved_seconds": String(ProcessInfo.processInfo.systemUptime - recordingStopObservedUptime)
            ])
            guard motionResult.error == nil else {
                throw NSError(domain: "ACTION2701.motionSamplingFailed", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: motionResult.error ?? "Motion sampling failed."])
            }
            let motionStart = recordingStartUptime + 10
            let motionEnd = recordingStartUptime + 40
            let window = motionResult.samples.filter {
                $0.callbackUptime >= motionStart && $0.callbackUptime <= motionEnd
            }
            guard window.count >= 1_000 else {
                throw NSError(domain: "ACTION2701.insufficientMotionSamples", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Only \(window.count) CoreMotion samples cover the 00:10–00:40 movement window."])
            }
            let angularMagnitudes = window.map {
                sqrt($0.rotationRate.reduce(0) { $0 + $1 * $1 })
            }
            let accelerationMagnitudes = window.map {
                sqrt($0.userAcceleration.reduce(0) { $0 + $1 * $1 })
            }
            let angularRMS = sqrt(angularMagnitudes.reduce(0) { $0 + $1 * $1 } / Double(angularMagnitudes.count))
            let accelerationRMS = sqrt(accelerationMagnitudes.reduce(0) { $0 + $1 * $1 } / Double(accelerationMagnitudes.count))
            var angularIntegral = 0.0
            for index in 1..<window.count {
                let dt = window[index].callbackUptime - window[index - 1].callbackUptime
                if dt.isFinite, dt > 0, dt < 0.1 {
                    angularIntegral += (angularMagnitudes[index] + angularMagnitudes[index - 1]) * 0.5 * dt
                }
            }
            rows.append([
                "metric": "matched_motion_window",
                "window_start_uptime": String(motionStart),
                "window_end_uptime": String(motionEnd),
                "sample_count": String(window.count),
                "sample_file": motionURL.lastPathComponent,
                "gyro_angular_rate_rms_rad_per_sec": String(angularRMS),
                "gyro_angular_path_rad": String(angularIntegral),
                "user_acceleration_rms_g": String(accelerationRMS),
                "recording_start_observed_uptime": String(recordingStartUptime),
                "stop_request_uptime": String(stopRequestUptime),
                "recording_stop_observed_uptime": String(recordingStopObservedUptime),
                "recording_start_thermal_state": String(recordingStartThermalState),
                "recording_stop_thermal_state": String(recordingStopThermalState),
                "core_motion_to_uptime_offset_start_s": window.first.map {
                    String($0.callbackUptime - $0.coreMotionTimestamp)
                } ?? "unavailable",
                "core_motion_to_uptime_offset_end_s": window.last.map {
                    String($0.callbackUptime - $0.coreMotionTimestamp)
                } ?? "unavailable",
                "format_fov_degrees": startFields["device_format_fov_degrees"] ?? "unavailable",
                "format_fov_source": startFields["device_format_fov_source"] ?? "unavailable",
                "effective_action_crop_fov_readback": "unavailable_from_AVFoundation"
            ])
            var recordingReadback = await captureService.stabilizationProbeReadback()
            recordingReadback.merge(formatFields) { _, new in new }
            recordingReadback["requested_choice"] = choice.rawValue
            recordingReadback["requested_strength"] = "off"
            recordingReadback["requested_active_mode"] = expectedMode
            recordingReadback["recording_start_thermal_state"] = String(recordingStartThermalState)
            recordingReadback["recording_stop_thermal_state"] = String(recordingStopThermalState)
            rows.append(["metric": "matched_recording_end"].merging(recordingReadback) { _, new in new })
            guard recordingStopThermalState == recordingStartThermalState else {
                throw NSError(domain: "ACTION2701.thermalStateChanged", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Thermal state changed during recording (\(recordingStartThermalState) to \(recordingStopThermalState)); cool and rerun this arm."])
            }
            let assets = try await probe.exportSavedAssets(to: directory, expectsAudio: true)
            guard let asset = assets.first(where: { $0["source"] == "PhotoKit_original_resource" }),
                  (Double(asset["duration"] ?? "") ?? 0) >= 59,
                  asset["pts_regressions"] == "0",
                  asset["decoded_frames"] == asset["nonblack_frames_sampled_luma"],
                  (Int(asset["audio_samples"] ?? "0") ?? 0) > 0 else {
                throw NSError(domain: "ACTION2701.invalidPhotoKitOriginal", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "PhotoKit readback did not contain a valid 60-second original: \(assets)"])
            }
            rows.append(["metric": "saved_asset", "arm": arm].merging(asset) { _, new in new })
            try probe.exportProcessDiagnostics(to: directory)
            publish("completed", phase: "matched_photos_readback")
        } catch {
            if isRecording { capture() }
            publish("failed", error: String(describing: error), phase: "matched_failure")
            try? probe.exportProcessDiagnostics(to: directory)
        }
    }
}
