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

// RFTOP1019A: moved out of CameraCaptureController.swift unchanged.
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
