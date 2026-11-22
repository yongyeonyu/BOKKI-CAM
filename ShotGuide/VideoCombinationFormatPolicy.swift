import os
import AVFoundation
import CameraCore
import CameraContracts
import CameraUI
import CoreGraphics
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import Foundation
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

    /// CODEREV1107 G5-15: the offered option closest to a chosen format: the nearest raster by pixel
    /// count, then the nearest frame rate. Prefers the chosen aspect ratio.
    static func nearestOption(
        to resolution: CaptureVideoResolution, frameRate: Double, aspect: CameraAspectRatio,
        in options: [DualCaptureVideoOption]
    ) -> DualCaptureVideoOption? {
        let native = options.filter { isNativeAspect(width: $0.width, height: $0.height, aspect: aspect) }
        let pool = native.isEmpty ? options : native
        let target = Int64(resolution.width) * Int64(resolution.height)
        return pool.min {
            let l = abs(Int64($0.width) * Int64($0.height) - target), r = abs(Int64($1.width) * Int64($1.height) - target)
            if l != r { return l < r }
            return abs($0.frameRate - frameRate) < abs($1.frameRate - frameRate)
        }
    }

    static func options(settings: ShotGuideCaptureSettings, capability: CaptureCapability) -> [DualCaptureVideoOption] {
        guard let deviceID = settings.lensID ?? capability.activeVideoDeviceID else { return [] }
        return collectOptions(settings: settings, formats: capability.formats, deviceID: deviceID)
    }

    /// UIFMT1020B/C: every combination the real camera sensors of this side offer, read from the stored
    /// sensor catalog (single-lens sensors only; the combined multi-lens cameras are never listed).
    static func unionOptions(
        settings: ShotGuideCaptureSettings, capability: CaptureCapability,
        store: SensorCatalogStore = .shared
    ) -> [DualCaptureVideoOption] {
        collectOptions(settings: settings, formats: physicalSensorFormats(
            capability: capability, position: settings.position, store: store), deviceID: nil)
    }

    /// Formats of the real single-lens sensors at `position`: the stored catalog when it has them, otherwise
    /// the live discovery filtered to single-lens sensors.
    static func physicalSensorFormats(
        capability: CaptureCapability, position: CameraLensPosition, store: SensorCatalogStore = .shared
    ) -> [CameraFormat] {
        let ids = Set(capability.lenses.filter { !$0.isVirtualDevice && $0.position == position }.map(\.id))
        let stored = store.formats(sensorIDs: ids).filter { $0.position == position }
        if !stored.isEmpty { return stored }
        return capability.formats.filter { ids.contains($0.deviceID) && $0.position == position }
    }

    /// The lens to switch to so that the combination can be recorded, or nil when the current lens
    /// already supports it (or no lens does).
    static func lensSupporting(
        resolution: CaptureVideoResolution, frameRate: Double,
        settings: ShotGuideCaptureSettings, capability: CaptureCapability,
        store: SensorCatalogStore = .shared
    ) -> CameraLens? {
        func matches(_ option: DualCaptureVideoOption) -> Bool {
            option.resolution.width == resolution.width && option.resolution.height == resolution.height
                && Int(option.frameRate.rounded()) == Int(frameRate.rounded())
        }
        let currentID = settings.lensID ?? capability.activeVideoDeviceID
        if let currentID,
           collectOptions(settings: settings, formats: capability.formats, deviceID: currentID).contains(where: matches) {
            return nil
        }
        let physical = physicalSensorFormats(capability: capability, position: settings.position, store: store)
        let candidates = capability.lenses.filter { lens in
            !lens.isVirtualDevice && lens.position == settings.position
                && collectOptions(settings: settings, formats: physical, deviceID: lens.id).contains(where: matches)
        }
        return candidates.min {
            abs($0.minimumZoomFactor - 1) < abs($1.minimumZoomFactor - 1)
        }
    }

    private static func collectOptions(
        settings: ShotGuideCaptureSettings, formats: [CameraFormat], deviceID: String?
    ) -> [DualCaptureVideoOption] {
        // ACTMODE1024: Action no longer empties the list (its `#unavailable`
        // branch and the 720p/240 fps relaxations were dead). Action + Horizon
        // is reported by the control instead of hiding every resolution.
        let stabilization = stabilizationMode(for: settings)
        var result = Set<DualCaptureVideoOption>()
        for format in formats where (deviceID == nil || format.deviceID == deviceID) && format.position == settings.position {
            guard format.supportsStandardVideoColor(hdrEnabled: settings.hdrEnabled),
                  stabilization.map({ format.supportedStabilizationModes.contains($0.rawValue) }) ?? true else { continue }
            let resolution = CaptureVideoResolution(width: format.width, height: format.height)
            guard resolution.atLeastHD720 else { continue }
            let rates = [24.0, 25, 30, 48, 50, 60, 120, 240, format.maximumFrameRate]
            for fps in rates where fps.isFinite && fps > 0 && fps <= 240.01
                && fps >= format.minimumFrameRate - 0.01 && fps <= format.maximumFrameRate + 0.01 {
                if settings.horizonLockMode.isEnabled,
                   HorizonLockHardwareBudgetPolicy.exceedsObservedBudget(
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

    /// True when the sensor format already has the aspect (orientation-independent, 1% tolerance).
    /// POLICYPKG1112: the comparison is `VideoFramingGeometry.isNativeAspect` (CameraCore).
    static func isNativeAspect(width: Int, height: Int, aspect: CameraAspectRatio) -> Bool {
        let landscapeRatio: Double?
        switch aspect {
        case .fourByThree: landscapeRatio = 4.0 / 3.0
        case .sixteenByNine, .nineBySixteen: landscapeRatio = 16.0 / 9.0
        case .oneByOne: landscapeRatio = nil
        }
        return VideoFramingGeometry.isNativeAspect(width: width, height: height, landscapeRatio: landscapeRatio)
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
    /// LOGFILM1122: no control in the app yet; `-camera.video.appleLog YES` (or the same defaults key).
    static var appleLogRequested: Bool { UserDefaults.standard.bool(forKey: "camera.video.appleLog") }

    /// `-camera.video.logLook baked` puts a look into a Log take's file; anything else keeps the Log original and
    /// shows the look on the viewfinder only.
    static var logLookBaked: Bool { UserDefaults.standard.string(forKey: "camera.video.logLook")?.lowercased() == "baked" }

    private static let activeLog = OSAllocatedUnfairLock(initialState: false)
    /// What the single camera was last set to: true while it delivers Apple Log.
    static var activeIsAppleLog: Bool {
        get { activeLog.withLock { $0 } }
        set { activeLog.withLock { $0 = newValue } }
    }

    /// Apple Log comes first when it is asked for and the format has it; otherwise the choice is as before.
    static func preferred(supported: [AVCaptureColorSpace], hdrEnabled: Bool, appleLog: Bool = false) -> AVCaptureColorSpace? {
        if appleLog, supported.contains(.appleLog) { return .appleLog }
        let preference: [AVCaptureColorSpace] = hdrEnabled
            ? [.HLG_BT2020, .P3_D65, .sRGB]
            : [.P3_D65, .sRGB]
        return preference.first(where: supported.contains)
    }
}
