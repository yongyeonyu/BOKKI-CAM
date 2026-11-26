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

// REFCTRL1112: methods of CameraCaptureController, moved out of CameraCaptureController.swift unchanged.

extension CameraCaptureController {
    func sceneInterfaceOrientation() -> CameraInterfaceOrientation? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive }
            ?? scenes.first { $0.activationState == .foregroundInactive }
            ?? scenes.first
        guard let scene else { return nil }
        return Self.cameraInterfaceOrientation(from: scene.effectiveGeometry.interfaceOrientation)
    }

    func deviceInterfaceOrientation() -> CameraInterfaceOrientation? {
        switch UIDevice.current.orientation {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeRight
        case .landscapeRight: return .landscapeLeft
        default: return nil
        }
    }

    static func cameraInterfaceOrientation(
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

    static func physicalOrientation(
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

    static func uiTestPhysicalOrientationOverride(
        arguments: [String]
    ) -> CameraPhysicalOrientation? {
        guard LaunchArguments.contains(arguments, .uiTestOrientation),
              let index = LaunchArguments.index(in: arguments, .uiTestPhysicalOrientation),
              arguments.indices.contains(index + 1) else { return nil }
        return CameraPhysicalOrientation(rawValue: arguments[index + 1])
    }

    static func cameraInterfaceOrientation(
        from orientation: CameraPhysicalOrientation
    ) -> CameraInterfaceOrientation {
        switch orientation {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeRight
        case .landscapeRight: return .landscapeLeft
        }
    }

    static func purgeUITestCaptureStagingIfRequested(arguments: [String]) {
        guard LaunchArguments.contains(arguments, .uiTestSoak),
              LaunchArguments.contains(arguments, .uiTestSkipPhotoSave),
              LaunchArguments.contains(arguments, .uiTestPurgeCaptureStaging),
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

    static func videoThumbnail(at url: URL) async -> UIImage? {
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

    static func sensorRotationDefaultsKey(for role: MultiCameraRole) -> String {
        "camera.sensor.rotation.\(role.rawValue)"
    }

    static func multiPhotoResolutionDefaultsKey(for role: MultiCameraRole) -> String {
        "camera.multiPhoto.resolution.\(role.rawValue)"
    }

    static func loadSensorRotations(
        defaults: UserDefaults = .standard
    ) -> [MultiCameraRole: CameraSensorRotation] {
        Dictionary(uniqueKeysWithValues: MultiCameraRole.allCases.compactMap { role in
            guard let rawValue = defaults.string(forKey: sensorRotationDefaultsKey(for: role)),
                  let rotation = CameraSensorRotation(rawValue: rawValue) else { return nil }
            return (role, rotation)
        })
    }

    static func loadMultiPhotoResolutions(
        defaults: UserDefaults = .standard
    ) -> [MultiCameraRole: CapturePhotoResolution] {
        Dictionary(uniqueKeysWithValues: MultiCameraRole.allCases.compactMap { role in
            guard let rawValue = defaults.string(forKey: multiPhotoResolutionDefaultsKey(for: role)),
                  let resolution = CapturePhotoResolution(rawValue: rawValue) else { return nil }
            return (role, resolution)
        })
    }

    func observeModePreferences() {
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

    func persistModeProfile() {
        guard modePreferencesEnabled, !restoringModePreferences else { return }
        // RECSESS1126: the saved profiles (and which one launches) stay the user's during a fallback.
        releaseRecoveryHold(unlessActiveFor: settings)
        guard recoveryHold == nil else { return }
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

    func restoreModeProfileExtras(_ profile: CameraModeSettingsProfile, keepsLUT: Bool = false) {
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
        if profile.settings.mode == .creator { enforceCreatorPreviewLayout() }
        var restoredAspect = profile.dualAspect
        // DALAND1108: a box saved as Auto keeps no turn (iPhone 18 kept 270° on the Horizontal box).
        if (dualPaneRotations[.front] ?? .automatic) == .automatic { restoredAspect.verticalOrientation = .portrait }
        if (dualPaneRotations[.back] ?? .automatic) == .automatic { restoredAspect.horizontalOrientation = .landscapeRight }
        dualAspectPreviewConfiguration = restoredAspect
        multiCameraLayout = profile.multiCameraLayout
        let layout = MultiPhotoPreviewLayout(rawValue: profile.multiPhotoLayout) ?? .rearThree
        multiPhotoPreviewLayout = [.grid2x2, .heroPlusThree].contains(layout) ? .rearThree : layout
        let allowed = Set(MultiPhotoProductionResultPolicy.allowedRoles)
        let selected = Set(profile.selectedPhotoRoles.compactMap(MultiCameraRole.init(rawValue:))).intersection(allowed)
        if !selected.isEmpty, !LaunchArguments.has(.selectAllMultiPhotoRoles) { selectedMultiPhotoRoles = selected }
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
        // TOPSHR1031: on a mode switch the LUT (a top-bar choice) stays as it is.
        if !keepsLUT {
            selectedLUTIdentifier = CameraLUTPresets.currentIdentifier(profile.lutIdentifier)   // LUTMERGE1103
            lutIntensity = profile.lutIntensity
        }
        if let data = try? JSONEncoder().encode(profile.regionalLUT) {
            UserDefaults.standard.set(data, forKey: "camera.lut.regions.\(profile.settings.mode.rawValue)")
        }
    }

    func highestResolutionFormat(
        for position: CameraLensPosition,
        lensID: String?,
        mode: CameraMode
    ) -> CameraFormat? {
        // FIX26-1028 (#2): cinematic formats sit on the virtual device, whichever
        // physical lens is pinned, and only the cinematic-capable ones count.
        let cinematic = mode == .cinematic
        let candidates = capability.formats
            .filter { format in
                format.position.rawValue == position.rawValue
                    && (cinematic ? format.supportsCinematicVideo : (lensID == nil || format.deviceID == lensID))
                    && (mode != .spatialVideo || format.supportsSpatialVideo)
                    && format.supportsStandardVideoColor(hdrEnabled: settings.hdrEnabled)
            }
        let native = candidates.filter {
            VideoCombinationFormatPolicy.isNativeAspect(width: $0.width, height: $0.height, aspect: settings.aspectRatio)
        }
        return (native.isEmpty ? candidates : native)
            .max { a, b in
                let aPixels = Int64(a.width) * Int64(a.height)
                let bPixels = Int64(b.width) * Int64(b.height)
                return aPixels == bPixels
                    ? a.maximumFrameRate < b.maximumFrameRate
                    : aPixels < bPixels
            }
    }

    static func simulatorAudioLevelMeterSnapshots(
        enhanced: Bool = false
    ) -> [AudioWaveformSnapshot] {
        let routes = enhanced
            ? [("enhanced.front", "Front"), ("enhanced.back", "Back"), ("enhanced.omni", "Omni")]
            // MICNAM1003: match live route labels without changing route identifiers.
            : [("front", "Front"), ("back", "Back"), ("unused", "Bottom")]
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
}
