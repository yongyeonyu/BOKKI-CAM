import enum CameraCore.RecordingPhotoLibraryPolicy
import enum CameraCore.RecordingControlPhase
import enum CameraCore.RecordingCaptureActionPolicy
import enum CameraCore.AppScreenRecordingPolicy
import enum CameraCore.CaptureLUTPublicationPolicy
import enum CameraCore.RideHUDMapCameraPolicy
import enum CameraCore.RideHUDMapOrientation
@preconcurrency import AVFoundation
import struct CameraCore.PhotoQRCodePayload
import struct CameraCore.RecordingElapsedClock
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
import StillModes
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

// REFSPLIT1112: the controller's state and model types, moved out of CameraCaptureController.swift unchanged.

enum CameraAccessState: Equatable {
    case checking
    case ready
    case restricted
    case denied
    case unavailable
}

/// UXSTA1024K: what the camera surface tells the user while the session is failing to start.
///
/// Before this, a start failure changed nothing on screen until the Photo fallback resolved,
/// which could take 15s or more. `preparing` is published on the FIRST failure so the user sees
/// the reason within the 1.5s budget; `failed` is published when the 6s retry budget is spent
/// and carries the same reason string that goes into the diagnostics log.
enum CameraStartStatus: Equatable {
    case idle
    case preparing(CameraStartFailureReason)
    case failed(CameraStartFailureReason)
}

/// The reason vocabulary shared by the screen and `camera_start_status_published`.
enum CameraStartFailureReason: String, Equatable {
    case sessionInterrupted = "session_interrupted"
    case unavailable = "camera_unavailable"
    /// FIX26-1028 (#26): the start is still running; nothing has failed yet.
    case slowStart = "slow_start"

    /// Localisation key for the sentence shown on screen.
    var messageKey: String {
        switch self {
        case .sessionInterrupted: return "camera.start.reason.interrupted"
        case .unavailable: return "camera.start.reason.unavailable"
        case .slowStart: return "camera.start.reason.slow"
        }
    }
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
        guard LaunchArguments.contains(arguments, .uiTestSoak),
              let optionIndex = LaunchArguments.index(in: arguments, .uiTestSoakProfile),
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



struct SensorRAWReview {
    let image: UIImage
    let nativeWidth: Int
    let nativeHeight: Int
    let capturedAt: Date
}

struct StoredMultiPhotoManifest: Encodable {
    let schemaVersion = 5
    let take: MultiPhotoTake
    let captureManifest: MultiPhotoCaptureManifest
    let photoLibraryIdentifiers: [String: String]
    let photoLibraryFailures: [String: String]
    let outputStoragePolicy: CaptureOutputStoragePolicy
    let captureMetadata: CaptureMetadataSnapshot?
    let savedAt: Date
}





extension Notification.Name {
    /// NOTICE1030: object is the message string; `CameraCaptureController` shows it in the top pill.
    static let cameraUserNotice = Notification.Name("shotguide.camera.userNotice")
}

enum CameraUserNotice {
    static func post(_ message: String) {
        NotificationCenter.default.post(name: .cameraUserNotice, object: message)
    }
}

/// MPMEM1123: set when a 4 GB phone's held Multi Photo take has finished processing.
@MainActor
final class MultiPhotoHoldFlag {
    var finished = false
}

/// EDGE1101: ends a UIKit background task exactly once, whether the work finishes or the system expires it.
final class MultiPhotoBackgroundTaskBox: @unchecked Sendable {
    var identifier: UIBackgroundTaskIdentifier = .invalid

    func end() {
        guard identifier != .invalid else { return }
        let ending = identifier
        identifier = .invalid
        Task { @MainActor in UIApplication.shared.endBackgroundTask(ending) }
    }
}

/// SHUTFREE1101: whether a photo's shutter was released at its exposure (main actor only).
@MainActor
final class ShutterRelease {
    var released = false
}
