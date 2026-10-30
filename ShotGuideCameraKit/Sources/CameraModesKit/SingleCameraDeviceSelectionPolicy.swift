import CameraContracts

// LIBDEV1028A: which camera device a single-camera session uses, as a pure decision.
//
// The rules used to live inside `CameraCaptureService.resolveDevice`, where they could only be
// exercised on a phone. Four device bugs of 2026-10-28 (front Portrait on the Ultra Wide, 2x
// clamped on the LiDAR depth camera, ...) were all wrong answers from these rules. The app now
// describes the discovered devices with plain values, asks this policy, and maps the answer back
// to an `AVCaptureDevice`. Format questions that need AVFoundation (does the LiDAR camera have a
// variable-aperture depth format, the exact requested video format) stay in the app and are
// asked lazily through closures, only when a rule reaches them.
//
// Slow motion and Cinematic are not decided here: both pick a device by its format inventory.

/// The kind of a discovered capture device, mirroring `AVCaptureDevice.DeviceType`.
public enum CameraDeviceKind: String, Equatable, Sendable {
    case wide
    case ultraWide
    case telephoto
    case trueDepth
    case lidarDepth
    case dualWide
    case dual
    case triple
    case other
}

/// One discovered device on the requested side, described without AVFoundation.
public struct CameraDeviceCandidate: Equatable, Sendable {
    public let id: String
    public let kind: CameraDeviceKind
    public let isVirtual: Bool
    /// `displayVideoZoomFactorMultiplier`: hardware zoom 1.0 of this device as the user sees it.
    public let displayZoomMultiplier: Double
    /// `minAvailableVideoZoomFactor` in hardware units.
    public let minimumHardwareZoom: Double

    public init(
        id: String,
        kind: CameraDeviceKind,
        isVirtual: Bool,
        displayZoomMultiplier: Double = 1,
        minimumHardwareZoom: Double = 1
    ) {
        self.id = id
        self.kind = kind
        self.isVirtual = isVirtual
        self.displayZoomMultiplier = displayZoomMultiplier
        self.minimumHardwareZoom = minimumHardwareZoom
    }

    /// The smallest zoom the user can reach on this device (0.5 for an ultra wide).
    public var minimumDisplayZoom: Double { minimumHardwareZoom * displayZoomMultiplier }
}

/// The settings that decide the device.
public struct SingleCameraDeviceRequest: Equatable, Sendable {
    public var mode: CameraMode
    public var isFront: Bool
    public var lensID: String?
    /// Display zoom (1.0 = wide).
    public var zoomFactor: Double
    public var depthMonitorEnabled: Bool
    public var usesMultiCamSession: Bool
    /// The session records like Video (Video, or single-sensor Creator).
    public var singleCameraModeIsVideo: Bool

    public init(
        mode: CameraMode,
        isFront: Bool,
        lensID: String?,
        zoomFactor: Double,
        depthMonitorEnabled: Bool = false,
        usesMultiCamSession: Bool = false,
        singleCameraModeIsVideo: Bool = false
    ) {
        self.mode = mode
        self.isFront = isFront
        self.lensID = lensID
        self.zoomFactor = zoomFactor
        self.depthMonitorEnabled = depthMonitorEnabled
        self.usesMultiCamSession = usesMultiCamSession
        self.singleCameraModeIsVideo = singleCameraModeIsVideo
    }
}

public enum SingleCameraDeviceDecision: Equatable, Sendable {
    public enum Reason: String, Equatable, Sendable {
        /// Front Portrait needs TrueDepth depth; a saved front lens is ignored.
        case portraitFrontTrueDepth = "portrait_front_truedepth"
        /// Back Portrait at the wide framing on the LiDAR camera, for its variable aperture.
        case portraitBackLiDARAperture = "portrait_back_lidar_aperture"
        /// Depth monitor on, below 2x: the LiDAR camera is the wide lens with depth.
        case depthMonitorLiDAR = "depth_monitor_lidar"
        /// Back Photo with no fixed physical lens: the physical lens that covers the zoom.
        case photoBackLensForZoom = "photo_back_lens_for_zoom"
        /// The lens the user selected.
        case selectedLens = "selected_lens"
        case frontDefault = "front_default"
        case backDefault = "back_default"
    }

    case device(id: String, reason: Reason)
    /// Video with no lens chosen: the app first tries a device that has the exact requested
    /// format (`automaticVideoDevice`), then uses `defaultID`.
    case automaticVideo(defaultID: String, reason: Reason)
    case none

    public var deviceID: String? {
        switch self {
        case .device(let id, _), .automaticVideo(let id, _): id
        case .none: nil
        }
    }
}

public enum SingleCameraDeviceSelectionPolicy {
    /// The LiDAR depth camera's zoom stops at 1x, so it serves only framings below 2x.
    /// DPTMON1030: tried 3.95 so 2x kept the monitor, but the LiDAR substitute then took over the
    /// session and 2x could not be selected at all (photo and video). The monitor stays 1x-only.
    public static let lidarZoomLimit = 1.95

    /// True when a zoom change moves across the LiDAR camera's range while the depth monitor
    /// decides the device, so the session must swap devices instead of zooming in place.
    public static func zoomChangeSwapsDepthMonitorDevice(
        from previousZoom: Double,
        to updatedZoom: Double,
        request: SingleCameraDeviceRequest
    ) -> Bool {
        request.depthMonitorEnabled && !request.usesMultiCamSession && !request.isFront
            && (previousZoom < lidarZoomLimit) != (updatedZoom < lidarZoomLimit)
    }

    /// Whether the depth monitor's LiDAR substitution applies to this request at all
    /// (before asking whether the LiDAR camera exists or has the requested video format).
    public static func depthMonitorSubstitutionApplies(
        _ request: SingleCameraDeviceRequest,
        candidates: [CameraDeviceCandidate]
    ) -> Bool {
        guard request.depthMonitorEnabled, !request.isFront, !request.usesMultiCamSession,
              request.mode.isPhotoMode || request.mode.requiresVideoRecording,
              ![.cinematic, .spatialVideo, .slowMotion, .pano, .portrait].contains(request.mode),
              request.zoomFactor < lidarZoomLimit else { return false }
        // An explicit ultra wide or telephoto lens is kept; the LiDAR camera is the wide lens.
        guard let selected = selectedCandidate(request, in: candidates) else { return true }
        return selected.isVirtual || selected.kind == .wide
    }

    /// The device for a single-camera request (not Slow motion or Cinematic).
    ///
    /// - Parameters:
    ///   - candidates: devices discovered on the requested side, LiDAR camera excluded.
    ///   - portraitLiDARWithVariableAperture: the LiDAR camera's id when it has a depth format
    ///     with a variable aperture; asked only for back Portrait at the wide framing.
    ///   - depthMonitorLiDAR: the LiDAR camera's id; `requiresExactVideoFormat` is true for
    ///     video modes, which use it only when it offers the requested format.
    public static func decide(
        _ request: SingleCameraDeviceRequest,
        candidates: [CameraDeviceCandidate],
        portraitLiDARWithVariableAperture: () -> String? = { nil },
        depthMonitorLiDAR: (_ requiresExactVideoFormat: Bool) -> String? = { _ in nil }
    ) -> SingleCameraDeviceDecision {
        let selected = selectedCandidate(request, in: candidates)

        if request.mode == .portrait, request.isFront,
           let trueDepth = candidates.first(where: { $0.kind == .trueDepth }) {
            return .device(id: trueDepth.id, reason: .portraitFrontTrueDepth)
        }
        if request.mode == .portrait, !request.isFront,
           selected.map({ $0.isVirtual || $0.kind == .wide }) ?? true,
           request.zoomFactor < lidarZoomLimit,
           let lidar = portraitLiDARWithVariableAperture() {
            return .device(id: lidar, reason: .portraitBackLiDARAperture)
        }
        if depthMonitorSubstitutionApplies(request, candidates: candidates),
           let lidar = depthMonitorLiDAR(!request.mode.isPhotoMode) {
            return .device(id: lidar, reason: .depthMonitorLiDAR)
        }
        if request.mode == .photo, !request.isFront,
           request.lensID == nil || selected?.isVirtual == true {
            let physical = candidates
                .filter { !$0.isVirtual && [.wide, .ultraWide, .telephoto].contains($0.kind) }
                .sorted { $0.displayZoomMultiplier < $1.displayZoomMultiplier }
            if let lens = physical.last(where: { $0.minimumDisplayZoom <= request.zoomFactor + 0.01 })
                ?? physical.first {
                return .device(id: lens.id, reason: .photoBackLensForZoom)
            }
        }
        if let selected {
            return .device(id: selected.id, reason: .selectedLens)
        }
        let preferred: [CameraDeviceKind] = request.isFront
            ? [.trueDepth, .wide]
            : [.triple, .dualWide, .dual, .wide]
        let reason: SingleCameraDeviceDecision.Reason = request.isFront ? .frontDefault : .backDefault
        guard let fallback = preferred.lazy.compactMap({ kind in candidates.first { $0.kind == kind } }).first
            ?? candidates.first else { return .none }
        if request.lensID == nil, request.singleCameraModeIsVideo {
            return .automaticVideo(defaultID: fallback.id, reason: reason)
        }
        return .device(id: fallback.id, reason: reason)
    }

    private static func selectedCandidate(
        _ request: SingleCameraDeviceRequest,
        in candidates: [CameraDeviceCandidate]
    ) -> CameraDeviceCandidate? {
        request.lensID.flatMap { id in candidates.first { $0.id == id } }
    }
}
