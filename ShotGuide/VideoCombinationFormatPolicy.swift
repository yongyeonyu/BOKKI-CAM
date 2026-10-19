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
        guard actionHorizonLockStatus(for: settings) == .available else { return [] }
        if settings.singleCameraMode == .video, settings.effectiveVideoStabilizationChoice == .action,
           #unavailable(iOS 18.0) { return [] }
        guard let deviceID = settings.lensID ?? capability.activeVideoDeviceID else { return [] }
        let stabilization = stabilizationMode(for: settings)
        let isAction = settings.singleCameraMode == .video && settings.effectiveVideoStabilizationChoice == .action
        var result = Set<DualCaptureVideoOption>()
        var nativeAspectResult = Set<DualCaptureVideoOption>()
        for format in capability.formats where format.deviceID == deviceID && format.position == settings.position {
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
                if isNativeAspect(width: format.width, height: format.height, aspect: settings.aspectRatio) {
                    nativeAspectResult.insert(option)
                }
            }
        }
        // NATIVE43 (MODSW1015A): a 4:3 take must come from a native 4:3 sensor format, so no
        // post-record HEVC crop export is ever needed (≈3 s on 4K, plus a second encode).
        // Other aspect ratios keep the full format list (16:9 never crops; 1:1 is unchanged).
        if settings.singleCameraMode == .video, settings.aspectRatio == .fourByThree {
            result = nativeAspectResult
        }
        return result.sorted {
            let lhs = Int64($0.width) * Int64($0.height)
            let rhs = Int64($1.width) * Int64($1.height)
            if lhs != rhs { return lhs > rhs }
            if $0.frameRate != $1.frameRate { return $0.frameRate > $1.frameRate }
            return $0.width > $1.width
        }
    }

    /// True when the sensor format already has the aspect (orientation-independent, 1% tolerance).
    static func isNativeAspect(width: Int, height: Int, aspect: CameraAspectRatio) -> Bool {
        guard width > 0, height > 0 else { return false }
        let target: Double
        switch aspect {
        case .fourByThree: target = 4.0 / 3.0
        case .sixteenByNine, .nineBySixteen: target = 16.0 / 9.0
        case .oneByOne: return false
        }
        let ratio = Double(max(width, height)) / Double(min(width, height))
        return abs(ratio - target) < 0.01 * target
    }

    /// True when the active lens has at least one native 4:3 video format.
    static func supportsNativeFourByThree(settings: ShotGuideCaptureSettings, capability: CaptureCapability) -> Bool {
        guard let deviceID = settings.lensID ?? capability.activeVideoDeviceID else { return false }
        return capability.formats.contains {
            $0.deviceID == deviceID && $0.position == settings.position
                && $0.supportsStandardVideoColor(hdrEnabled: settings.hdrEnabled)
                && isNativeAspect(width: $0.width, height: $0.height, aspect: .fourByThree)
        }
    }

    /// NATIVE43: when 4:3 is selected for single-camera Video, a stored 16:9 raster is replaced by
    /// the best native 4:3 combination (most pixels, then the highest rate not above the request).
    /// Returns nil when nothing needs to change or no native 4:3 combination exists.
    static func nativeFourByThreeReplacement(
        for settings: ShotGuideCaptureSettings,
        capability: CaptureCapability
    ) -> (resolution: CaptureVideoResolution, frameRate: Double)? {
        guard settings.singleCameraMode == .video, !settings.usesMultiCamSession,
              settings.aspectRatio == .fourByThree, !settings.videoResolution.isAutomatic,
              !settings.horizonLockMode.isEnabled else { return nil }
        let options = options(settings: settings, capability: capability)
        guard !options.isEmpty else { return nil }
        let current = options.contains {
            max($0.width, $0.height) == max(settings.videoResolution.width, settings.videoResolution.height)
                && min($0.width, $0.height) == min(settings.videoResolution.width, settings.videoResolution.height)
                && Int($0.frameRate.rounded()) == Int(settings.frameRate.rounded())
        }
        if current { return nil }
        let best = options.max {
            let l = Int64($0.width) * Int64($0.height), r = Int64($1.width) * Int64($1.height)
            return l == r ? $0.frameRate < $1.frameRate : l < r
        }
        guard let best else { return nil }
        let sameRaster = options.filter { $0.width == best.width && $0.height == best.height }
        let rate = sameRaster.map(\.frameRate).filter { $0 <= settings.frameRate + 0.01 }.max()
            ?? sameRaster.map(\.frameRate).max() ?? best.frameRate
        return (best.resolution, rate)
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
