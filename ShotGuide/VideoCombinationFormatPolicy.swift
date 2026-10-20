import AVFoundation
import CameraCore
import CameraContracts
import CameraHardwareKit
import CameraInteractionKit
import CameraMediaProcessing
import CameraModesKit
import CameraUI
import CoreGraphics
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import Foundation
import StillModes
import VideoModes
import ImageIO

/// One capability contract for the Video picker and combination defaults.
enum VideoCombinationFormatPolicy {
    static func actionHorizonLockStatus(for settings: ShotGuideCaptureSettings) -> ActionHorizonLockStatus {
        guard VideoModeStabilizationPolicy.supportsUserChoice(for: settings.mode),
              settings.effectiveVideoStabilizationChoice == .action else { return .available }
        return VideoModeStabilizationPolicy.actionHorizonLockStatus(
            horizonLockEnabled: settings.horizonLockMode.isEnabled
        )
    }

    static func stabilizationMode(for settings: ShotGuideCaptureSettings) -> AVCaptureVideoStabilizationMode? {
        switch VideoModeStabilizationPolicy.movieOutputPreference(
            for: settings.singleCameraMode, horizonLockEnabled: settings.horizonLockMode.isEnabled,
            shakeStrength: settings.shakeStabilizationStrength, fallback: settings.stabilization,
            choice: settings.effectiveVideoStabilizationChoice
        ) {
        case .off: return nil
        case .automatic: return nil
        case .standard: return .standard
        case .cinematic: return .cinematic
        case .cinematicExtended: return .cinematicExtended
        case .cinematicExtendedEnhanced:
            if #available(iOS 18.0, *) { return .cinematicExtendedEnhanced }
            return nil
        case .previewOptimized, .lowLatency:
            return nil // ACTLAT1006: preview modes must not select recording formats.
        }
    }

    static func shouldSelectMaximum(previous: ShotGuideCaptureSettings, updated: ShotGuideCaptureSettings) -> Bool {
        updated.mode == .video && (previous.mode != .video
            || previous.position != updated.position || previous.lensID != updated.lensID
            || previous.horizonLockMode != updated.horizonLockMode
            // STBAUT1011: toggling unified EIS resolves against the selected
            // format; it must not reset the user's resolution or frame rate.
            || previous.hdrEnabled != updated.hdrEnabled)
    }

    static func options(settings: ShotGuideCaptureSettings, capability: CaptureCapability) -> [DualCaptureVideoOption] {
        guard let deviceID = settings.lensID ?? capability.activeVideoDeviceID else { return [] }
        return collectOptions(settings: settings, capability: capability, deviceID: deviceID)
    }

    /// UIFMT1020B: every combination the phone offers for the current camera side, across all of its
    /// lenses (a combined multi-lens camera exposes fewer formats than a single lens, e.g. 4K 120).
    static func unionOptions(settings: ShotGuideCaptureSettings, capability: CaptureCapability) -> [DualCaptureVideoOption] {
        collectOptions(settings: settings, capability: capability, deviceID: nil)
    }

    /// The lens to switch to so that the combination can be recorded, or nil when the current lens
    /// already supports it (or no lens does).
    static func lensSupporting(
        resolution: CaptureVideoResolution, frameRate: Double,
        settings: ShotGuideCaptureSettings, capability: CaptureCapability
    ) -> CameraLens? {
        func offers(_ deviceID: String?) -> Bool {
            collectOptions(settings: settings, capability: capability, deviceID: deviceID).contains {
                $0.resolution.width == resolution.width && $0.resolution.height == resolution.height
                    && Int($0.frameRate.rounded()) == Int(frameRate.rounded())
            }
        }
        if offers(settings.lensID ?? capability.activeVideoDeviceID) { return nil }
        let candidates = capability.lenses.filter { $0.position == settings.position && offers($0.id) }
        let preferred = candidates.sorted {
            if $0.isVirtualDevice != $1.isVirtualDevice { return !$0.isVirtualDevice }
            return abs($0.minimumZoomFactor - 1) < abs($1.minimumZoomFactor - 1)
        }
        return preferred.first
    }

    private static func collectOptions(
        settings: ShotGuideCaptureSettings, capability: CaptureCapability, deviceID: String?
    ) -> [DualCaptureVideoOption] {
        guard actionHorizonLockStatus(for: settings) == .available else { return [] }
        if settings.singleCameraMode == .video, settings.effectiveVideoStabilizationChoice == .action,
           #unavailable(iOS 18.0) { return [] }
        let stabilization = stabilizationMode(for: settings)
        let isAction = settings.singleCameraMode == .video && settings.effectiveVideoStabilizationChoice == .action
        var result = Set<DualCaptureVideoOption>()
        for format in capability.formats where (deviceID == nil || format.deviceID == deviceID) && format.position == settings.position {
            guard format.supportsStandardVideoColor(hdrEnabled: settings.hdrEnabled),
                  stabilization.map({ format.supportedStabilizationModes.contains($0.rawValue) }) ?? true else { continue }
            let resolution = CaptureVideoResolution(width: format.width, height: format.height)
            guard isAction || resolution.atLeastHD720 else { continue }
            let rates = [24.0, 25, 30, 48, 50, 60, 120, 240, format.maximumFrameRate]
            for fps in rates where fps.isFinite && fps > 0 && (isAction || fps <= 240.01)
                && fps >= format.minimumFrameRate - 0.01 && fps <= format.maximumFrameRate + 0.01 {
                if settings.horizonLockMode.isEnabled,
                   CameraCaptureService.exceedsObservedHorizonLockHardwareBudget(
                    width: format.width, height: format.height, frameRate: fps) { continue }
                let option = DualCaptureVideoOption(resolution: resolution, frameRate: fps,
                                                    width: format.width, height: format.height)
                result.insert(option)
            }
        }
        // UIFMT1020A: every format is listed for every aspect ratio; a non-native aspect is cropped after recording.
        return result.sorted {
            let lhs = Int64($0.width) * Int64($0.height)
            let rhs = Int64($1.width) * Int64($1.height)
            if lhs != rhs { return lhs > rhs }
            if $0.frameRate != $1.frameRate { return $0.frameRate > $1.frameRate }
            return $0.width > $1.width
        }
    }

    static func selectedPhysicalSensorID(settings: ShotGuideCaptureSettings, capability: CaptureCapability) -> String? {
        let physical = capability.lenses.filter { !$0.isVirtualDevice && $0.position == settings.position }
        if let requested = settings.lensID, physical.contains(where: { $0.id == requested }) { return requested }
        if let observed = capability.zoomReadback.activeLensID,
           physical.contains(where: { $0.id == observed }) { return observed }
        if let observedName = capability.zoomReadback.activeLensName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !observedName.isEmpty,
           let observed = physical.first(where: {
               $0.localizedName.localizedCaseInsensitiveCompare(observedName) == .orderedSame
           }) {
            return observed.id
        }
        if let observedKind = capability.zoomReadback.activeLensKind {
            let matches = physical.filter { $0.kind == observedKind }
            if matches.count == 1, let observed = matches.first { return observed.id }
        }
        return physical.first(where: { $0.id == capability.activeVideoDeviceID })?.id
    }
}

enum CameraCaptureColorSpacePolicy {
    static func preferred(supported: [AVCaptureColorSpace], hdrEnabled: Bool) -> AVCaptureColorSpace? {
        let preference: [AVCaptureColorSpace] = hdrEnabled
            ? [.HLG_BT2020, .P3_D65, .sRGB]
            : [.P3_D65, .sRGB]
        return preference.first(where: supported.contains)
    }
}
