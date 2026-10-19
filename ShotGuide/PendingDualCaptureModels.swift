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

// RFTOP1019A: moved out of CameraCaptureController.swift; private types became internal.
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

struct DualCapturePhotoSaveSummary {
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

struct PreviewFrameDeliveryPolicySignature: Equatable {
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
