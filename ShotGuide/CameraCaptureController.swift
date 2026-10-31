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
            return .unavailable("Both the portrait and landscape lenses must be selected.")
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
                ? "A shared sensor must apply the same physical lens to portrait and landscape."
                : !activeLensMatchesSelection
                ? "The selected physical lens was not applied to the shared sensor."
                : appliedResolution == nil
                ? "The applied format of the shared sensor could not be read."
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
        if let outcome = await captureEngineV2BindPreview(reference) { return outcome }  // ENGV2HOOK01
        return await captureService.updatePreviewBinding(reference)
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
    /// UXSTA1024K: shown on the camera surface while a start failure is being retried or has
    /// exhausted its budget. `idle` means there is nothing to say.
    private(set) var startStatus: CameraStartStatus = .idle
    /// True while the full-screen start-failure surface is showing. A modal alert must not be
    /// layered on top of it: the alert repeats the same sentence and makes its Retry button
    /// unreachable (XCUITest reported `Computed hit point {-1, -1}` because of the alert).
    var isStartFailureSurfaced: Bool {
        if case .failed = startStatus { return true }
        return false
    }
    /// Time already spent inside the retry budget for the current start attempt.
    @ObservationIgnored private var startRetrySpent: Duration = .zero
    /// First instant of the current start failure, used to prove the 6s budget in the log.
    @ObservationIgnored private var startFailureBeganAt: ContinuousClock.Instant?
    /// Instant of the `camera_start_requested` row. The plan judges "the user sees a state within
    /// 1.5s" from the request, so every publish reports its distance from this instant; without it
    /// only the distance from the first failure is known and the criterion cannot be checked.
    @ObservationIgnored private var startRequestedAt: ContinuousClock.Instant?
    /// UXSTA1024K test hook: `-ShotGuideUITestCameraStartFailureSeconds <n>` keeps start attempts
    /// failing with `cameraUnavailable` for n seconds, including the Photo fallback, so the retry
    /// window, the banner and the retry button can be measured on a real device without trying to
    /// steal the camera from another app. Nil means the argument was not read yet.
    @ObservationIgnored private var forcedStartFailureDeadline: ContinuousClock.Instant?
    @ObservationIgnored private var forcedStartFailureConfigured = false
    // MDMUIX1001: UI availability is independent of camera/capture readiness.
    var isCameraUIOnly: Bool { accessState == .restricted || accessState == .denied }
    var cameraUIOnlyReadbackValue: String {
        // REVTOP1027 (C7): read in a SwiftUI body on main, so it must not touch the session
        // lock. The graph the controller built is the running state it asked for.
        let running = accessState == .ready
        return "access=\(accessState);graph=\(activeCaptureGraph.rawValue)"
            + ";single_running=\(running && activeCaptureGraph == .single)"
            + ";multi_running=\(running && activeCaptureGraph == .multiCam)"
    }
    private(set) var isModeTransitioning = false {
        didSet { scheduleDeferredCameraControlIfReady() }
    }
    private(set) var capability = CaptureCapability.unavailable {
        // UIFMT1020C: survey the real sensors once (and again only after a device / iOS change).
        didSet { SensorCatalogStore.shared.surveyIfNeeded(capability) }
    }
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

    var settings: ShotGuideCaptureSettings {
        didSet { SaveFormatConverter.update(from: settings) }
    }
    private(set) var isRecording = false {
        didSet {
            CameraProcessingActivity.shared.setRecording(isRecording || recordingStartTask != nil, owner: ObjectIdentifier(self))
            scheduleDeferredCameraControlIfReady()
        }
    }
    private(set) var isRecordingPaused = false
    private(set) var isQuickTake = false
    private(set) var recordingDuration: TimeInterval = 0
    /// UXOPT03: 표시 시간은 틱 누적이 아니라 시계에서 계산한다.
    /// 타이머 주기는 표시 갱신 주기일 뿐이며, 틱이 유실되어도 값이 뒤처지지 않는다.
    private var recordingElapsedClock = RecordingElapsedClock()
    private(set) var isBusy = false {
        didSet {
            scheduleDeferredCameraControlIfReady()
            if !isBusy {
                showScreenRecordingRecoveryIfReady()
                // PHSAVE1025: a Photos commit can finish while the next shutter
                // is already running. Publishing then would flip the readback to
                // "completed" mid-capture, so it is applied once the shutter is
                // free again.
                if pendingReadbackRefresh, let result = recentResult {
                    pendingReadbackRefresh = false
                    updateCaptureReliabilityReadback(for: result)
                }
            }
        }
    }
    private(set) var countdown: Int?
    private(set) var resourceHealth = CameraResourceHealth.unavailable
    private(set) var resourceHistory: [CameraResourceHistorySample] = []
    private(set) var recentThumbnail: UIImage?
    private(set) var recentResult: CaptureResult?
    /// PHSAVE1025: how many Photos transactions are still outstanding. The
    /// shutter is free while this is non-zero — that is the point of the
    /// decoupling, so the UI must be able to say "saving" without claiming the
    /// photo is lost.
    private(set) var pendingPhotoSaveCount = 0
    private(set) var lastPhotoSaveFailed = false
    private var pendingReadbackRefresh = false
    private(set) var sensorRAWReview: SensorRAWReview?
    private(set) var portraitDepthReview: PortraitDepthReview?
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

    private(set) var thermalWarningMessage: String?
    private(set) var diagnosticsExportStatus: String?
    @ObservationIgnored private var statusToken = 0
    @ObservationIgnored private var sharedSoftwareApertureEnabled = false
    @ObservationIgnored private var photoIntervalTask: Task<Void, Never>?
    @ObservationIgnored private var photoIntervalBypass = false
    private(set) var isPhotoIntervalRunning = false
    @ObservationIgnored private var userNoticeObserver: NSObjectProtocol?
    @ObservationIgnored private var lastThermalNoticeState = "nominal"
    @ObservationIgnored private var lastAirPodsRouteConnected: Bool?
    private(set) var diagnosticsShareURL: URL?
    private(set) var locationTaggingStatus = "Location tag off"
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

    /// LUTPIPE1031 (user: "비디오에 적용된 파이프라인 적용"): Photo uses Video's whole-frame LUT (same selection,
    /// same preview renderer), so one LUT looks the same in both. Only Cinematic keeps the person/background split.
    var supportsRegionalLUT: Bool {
        settings.mode == .cinematic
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
    var dualSensorSelectionGeneration = 0
    var pendingMultiCameraRestore: (settings: ShotGuideCaptureSettings, aspect: DualAspectPreviewConfiguration)?
    var multiCameraConfigurationNotice: String?
    var dualPaneRotations: [MultiCamPreviewPane: CameraSensorRotation] = [:]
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
    var dualAspectLensSupport = DualAspectLensSupportReport.unavailable(
        "Both the portrait and landscape lenses must be selected."
    )
    var activeDualPane: MultiCamPreviewPane = .back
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
    @ObservationIgnored private var liveQRCodeTask: Task<Void, Never>?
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

    var displayedAudioWaveforms: [AudioWaveformSnapshot] {
        // MICWGT2901: every input feeding the take gets its own card: the iPhone
        // track (live only while the dual-route take runs) and AirPods.
        return audioWaveforms + [iPhoneTrackMicrophone, airPodsMicrophone].compactMap { $0 }
    }

    /// AIRWGT2801: left-docked AirPods microphone card, shown while a Bluetooth
    /// microphone is connected. Level is live only during a take (the AirPods
    /// track recorder owns the Bluetooth input); otherwise it reads "Ready".
    private(set) var airPodsMicrophone: AudioWaveformSnapshot?
    @ObservationIgnored private var airPodsRouteObserver: NSObjectProtocol?
    // ACTMODE1024: heat debounce for the Action stabilization rung.
    @ObservationIgnored private var stabilizationThermalObserver: NSObjectProtocol?
    @ObservationIgnored private var stabilizationThermalGuard = VideoStabilizationThermalGuard()
    /// ACTMODE1024: `thermalStateDidChangeNotification` fires at most twice on
    /// the way up (serious, critical), but the guard needs three consecutive hot
    /// samples. This cadence is what makes the guard reachable at all.
    @ObservationIgnored private var stabilizationThermalTimer: Timer?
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


    /// NOTICE1030: AirPods joining or leaving the audio route is announced once per change.
    private func noteAirPodsRouteChange() {
        let route = AVAudioSession.sharedInstance().currentRoute
        let ports = route.inputs + route.outputs
        let connected = ports.contains { port in
            [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains(port.portType)
                && port.portName.localizedCaseInsensitiveContains("AirPods")
        }
        defer { lastAirPodsRouteConnected = connected }
        guard let previous = lastAirPodsRouteConnected, previous != connected else { return }
        publishDiagnosticsStatus(connected ? "AirPods connected" : "AirPods disconnected")
    }

    /// ACTMODE1024: map device heat onto the stabilization rung. The notification
    /// gives an immediate reaction; the 2 s cadence is what lets the three-sample
    /// debounce and the 10 s restore window actually be reached.
    private func startStabilizationThermalMonitoring() {
        refreshStabilizationThermalBand()
        guard stabilizationThermalObserver == nil else { return }
        stabilizationThermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshStabilizationThermalBand() }
        }
        stabilizationThermalTimer?.invalidate()
        stabilizationThermalTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshStabilizationThermalBand() }
        }
    }

    private func refreshStabilizationThermalBand() {
        let observed: VideoStabilizationThermalBand =
            switch ProcessInfo.processInfo.thermalState {
            case .serious, .critical: .hot
            default: .nominal
            }
        guard stabilizationThermalGuard.observe(
            observed, at: ProcessInfo.processInfo.systemUptime
        ) else { return }
        // The capture service is its own actor; hop instead of blocking the UI.
        let band = stabilizationThermalGuard.band
        Task { await self.captureService.setStabilizationThermalBand(band) }
    }

    private func startAirPodsMicrophoneMonitoring() {
        refreshAirPodsMicrophone()
        guard airPodsRouteObserver == nil else { return }
        airPodsRouteObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAirPodsMicrophone()
                self?.noteAirPodsRouteChange()
            }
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
    var performanceReadbackValue = "state=idle"
    var performanceTask: Task<Void, Never>?

    var audioWaveformInputReadiness: AudioWaveformInputReadiness {
        if !audioWaveforms.isEmpty { return .live }
        return microphoneReadiness.overallReadiness == .ready ? .routePrepared : .preparing
    }

    // AWSTAT1029: the waveform widget's displayed state, in the log. Transitions are recorded as
    // `audio_waveform_widget_state`; a widget still waiting a few seconds after the camera is
    // ready records `audio_waveform_no_samples` once, with the audio pipeline facts.
    private var lastLoggedAudioWaveformWidgetState: String?
    private var audioWaveformNoSampleCheck: Task<Void, Never>?

    private var audioWaveformWidgetDisplayState: String {
        switch audioWaveformInputReadiness {
        case .live: "live:\(audioWaveforms.count)"
        case .routePrepared: "waiting_for_signal"
        case .preparing: "preparing"
        }
    }

    private func recordAudioWaveformWidgetState(reason: String, force: Bool = false) {
        let state = audioWaveformWidgetDisplayState
        guard force || state != lastLoggedAudioWaveformWidgetState else { return }
        lastLoggedAudioWaveformWidgetState = state
        let mode = settings.mode
        let readiness = microphoneReadiness.readbackValue
        let graph = activeCaptureGraph.rawValue
        Task { [captureService] in
            var fields = await captureService.audioWaveformPipelineFacts()
            fields["state"] = state
            fields["reason"] = reason
            fields["mode"] = mode.rawValue
            fields["graph"] = graph
            fields["microphone_readiness"] = readiness
            CameraDiagnostics.shared.record("audio_waveform_widget_state", fields: fields)
        }
    }

    private func scheduleAudioWaveformNoSampleCheck(generation: Int) {
        audioWaveformNoSampleCheck?.cancel()
        guard settings.singleCameraMode == .video || settings.mode == .cinematic || settings.usesMultiCamSession else { return }
        audioWaveformNoSampleCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let self, self.lifecycleGeneration == generation,
                  self.audioWaveforms.isEmpty else { return }
            let mode = self.settings.mode
            let readiness = self.microphoneReadiness.readbackValue
            var fields = await self.captureService.audioWaveformPipelineFacts()
            fields["state"] = self.audioWaveformWidgetDisplayState
            fields["mode"] = mode.rawValue
            fields["microphone_readiness"] = readiness
            fields["seconds_since_ready"] = "4"
            CameraDiagnostics.shared.record("audio_waveform_no_samples", fields: fields)
        }
    }

    @ObservationIgnored lazy var captureService = CameraCaptureService(
        previewOrientationDriver: sensorDriver,
        portraitLockedPreviewCanvas: UIDevice.current.userInterfaceIdiom == .phone
    )
    let multiCamService = MultiCamCaptureService()
    let dualAspectLensService = DualAspectLensCaptureService()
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
    var horizonLockPreflightTask: Task<Void, Never>?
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
    var lifecycleGeneration: Int {
        get { lifecycleTasks.generation }
        set { lifecycleTasks.generation = newValue }
    }
    private var previewFrameDeliveryControlRevision: UInt64 = 0
    var appliedPreviewFrameDeliveryPolicy: PreviewFrameDeliveryPolicySignature?
    private var previewFrameDeliveryPolicyRequestedCount: UInt64 = 0
    private var previewFrameDeliveryPolicyAppliedCount: UInt64 = 0
    private var previewFrameDeliveryPolicyNoOpCount: UInt64 = 0
    var recordingEpoch: UInt64 = 0
    private var latestInterfaceOrientation: CameraInterfaceOrientation?
    private var lastValidInterfaceOrientation: CameraInterfaceOrientation = .portrait
    private var hasValidPhysicalDeviceOrientation = false
    var appliedPhysicalDeviceOrientation = CameraPhysicalOrientation.portrait
    private var orientationEpoch: UInt64 = 0
    private(set) var processedPreviewRaster: CGSize = .zero
    private(set) var horizonLockActivationOrientation: CameraInterfaceOrientation?
    private var requestedHorizonActivationOrientation: CameraInterfaceOrientation?
    private var recordingOrientationState: CameraOrientationState?
    var recordingPhysicalOrientation: CameraPhysicalOrientation?
    private var recordingDualAspectRotationSamples: [DualAspectRecordingOrientationSample] = []
    private var recordingDualAspectSourceStartPTS: CMTime?
    var recordingDualAspectConfiguration: DualAspectPreviewConfiguration?
    var recordingDualAspectAppliedConfiguration: DualAspectCaptureReadback?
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
    var dualAspectPresentationTask: Task<Void, Never>?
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

    var dualAspectConfigurationMutationBlocked: Bool {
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
            // PHSAVE1025: `completed` means the asset is in Photos. While the
            // commit is still outstanding the readback says `saving`, so a
            // caller that waits for `completed` cannot read a stale
            // `savedToPhotos=false`. The shutter is already free either way.
            let saveState = result.pendingSave == nil ? "completed" : "saving"
            captureReliabilityReadbackValue = [
                "state=\(saveState)",
                "kind=photo",
                "mode=\(result.mode.rawValue)",
                "savedToPhotos=\(result.savedToPhotos)",
                "pendingPhotoSaves=\(pendingPhotoSaveCount)",
                "lastPhotoSaveFailed=\(lastPhotoSaveFailed)",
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
            // UIMIN1017A: the still aspect is a global preference, so a per-mode
            // profile (which may predate this setting) must not overwrite the value
            // `loadSettings` just read.
            let globalPhotoAspect = loadedSettings.photoAspectRatio
            loadedSettings = profile.settings
            loadedSettings.photoAspectRatio = globalPhotoAspect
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
        // UIFMT1020D: once after this update, forget the remembered per-mode formats so every mode starts
        // from the largest-resolution / highest-frame-rate default; later choices are remembered again.
        var resetsFormatDefaults = false
        if Self.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments),
           UserDefaults.standard.integer(forKey: "camera.formatDefaultsVersion") < 2 {
            modeVideoFormatMemory = [:]
            Self.saveModeVideoFormatMemory([:])
            UserDefaults.standard.set(2, forKey: "camera.formatDefaultsVersion")
            resetsFormatDefaults = true
        }
        // Applied after `loadSettings` because it collapses an automatic
        // resolution to 1080p, which is not the device maximum.
        if !restoresModeJSON || (CameraModeSettingsStore.shared.lastProfile == nil
            && UserDefaults.standard.object(forKey: "camera.mode") == nil) {
            settings.applyLaunchDefaults { capability.supports($0) }
        }
        // MAXFMT1026A: every launch starts each camera at maximum resolution and
        // maximum frame rate, not just the first one. `loadSettings` and any
        // restored mode profile both collapse `.automatic` to 1080p, so a second
        // launch used to come back at 1080p30. The restored mode is kept; only
        // the format sentinels are re-applied.
        settings.applyMaximumFormatDefaults()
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
            // The reset starts Video on the rear camera; a user whose Video was on the front camera stays there.
            needsInitialVideoDefaults = resetsFormatDefaults && settings.position == .back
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
        if settings.mode == .creator { enforceCreatorPreviewLayout() }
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
        // FIX26-1028 (#13): the multi-photo session feeds the same depth monitor store.
        let depthDriver = sensorDriver
        multiPhotoCaptureService.depthDataHandler = { depth, timestamp in
            depthDriver.ingestDepth(depth, timestamp: timestamp)
        }
        multiPhotoCaptureService.eventHandler = { [weak self] event, fields in
            CameraDiagnostics.shared.record("multi_photo_service_" + event, fields: fields)
            if event == "depth_output_configured" {
                DepthMonitorStore.shared.publishConfigured(
                    format: "\(fields["width"] ?? "?")x\(fields["height"] ?? "?")")
            } else if event == "depth_output_unavailable" {
                DepthMonitorStore.shared.publishUnavailable(fields["reason"])
            }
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
        // HZSYNC1031: every preview frame levels itself by the roll at its own capture time.
        let previewRoll = levelMonitor.previewRoll
        for driver in [sensorDriver, multiCamService.frontSensorDriver] {
            driver.addLiveFrameHandler { @Sendable _, timestamp in
                previewRoll.frameCaptured(atHostSeconds: timestamp.seconds)
            }
        }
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
        startUserNoticeObserver()
        startStabilizationThermalMonitoring()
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
        liveQRCodeTask?.cancel()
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
        if let airPodsRouteObserver { NotificationCenter.default.removeObserver(airPodsRouteObserver) }
        if let stabilizationThermalObserver {
            NotificationCenter.default.removeObserver(stabilizationThermalObserver)
            // ACTMODE1024: clear the token, or the next session's start guard
            // returns early and no monitoring is ever registered again.
            self.stabilizationThermalObserver = nil
        }
        stabilizationThermalTimer?.invalidate()
        stabilizationThermalTimer = nil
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

    /// PORMRG1030: Portrait is no longer a tab. It is reached from Photo's aperture panel
    /// (`setPortraitEffects`), so the mode rail lists every enabled mode except Portrait.
    var availableModes: [CameraMode] {
        capability.availableModes.filter { Self.isEnabledProductMode($0) && $0 != .portrait }
    }

    var portraitEffectsAvailable: Bool {
        capability.availableModes.contains(.portrait)
    }

    func setPortraitEffects(_ enabled: Bool) {
        setMode(enabled ? .portrait : .photo)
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

    /// LUTICON1031: red, green and blue swatches passed through the LUT the current mode applies (the
    /// person LUT, else the background LUT, in Cinematic's regional mode), mixed by its intensity, so the
    /// top-bar icon previews the filter's colour. nil when no LUT is active.
    var lutIconSwatches: [(red: Double, green: Double, blue: Double)]? {
        guard let (cube, intensity) = lutIconSource else { return nil }
        let amount = min(max(intensity.isFinite ? intensity : 1, 0), 1)
        let sources: [(Double, Double, Double)] = [(0.85, 0.16, 0.14), (0.18, 0.72, 0.22), (0.16, 0.32, 0.86)]
        return sources.map { source in
            let graded = cube.sample(red: source.0, green: source.1, blue: source.2)
            return (source.0 + (graded.red - source.0) * amount,
                    source.1 + (graded.green - source.1) * amount,
                    source.2 + (graded.blue - source.2) * amount)
        }
    }

    /// LUTFLAG1031: the flag of the city the active built-in LUT is named after; nil for imported LUTs.
    var lutIconFlag: String? {
        lutIconSource.flatMap { CameraLUTLibrary.flag(forIdentifier: $0.cube.descriptor.identifier) }
    }

    /// The LUT the current mode actually applies (Cinematic regional: person, else background).
    private var lutIconSource: (cube: CubeLUT, intensity: Double)? {
        if let regional = activeRegionalLUT, regional.personIntensity > 0, let person = regional.person {
            return (person, regional.personIntensity)
        }
        if let regional = activeRegionalLUT, let background = regional.background {
            return (background, regional.backgroundIntensity)
        }
        if let item = activePreviewLUT {
            return (item.cube, supportsRegionalLUT ? regionalLUTPreference.allIntensity : lutIntensity)
        }
        return nil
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

    /// LUTSTYLE1026: one place for the LUT gate, so the delivery decision and the
    /// `lut_preview_deferred` diagnostic cannot drift apart.
    private func lutPreviewFramesRequired(for configuration: ShotGuideCaptureSettings) -> Bool {
        VideoModeStabilizationPolicy.lutPreviewFramesRequired(
            lutRequiresFrames: selectedLUTRequiresPreviewFrames,
            sharesHighRateMovieData: configuration.sharesHighRateMovieData,
            intent: configuration.effectiveVideoStabilizationIntent
        )
    }

    func singlePreviewFrameDeliveryRequired(for configuration: ShotGuideCaptureSettings) -> Bool {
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
        // ACTIONNATIVE1027: with the action lookahead active the viewfinder stays on the native
        // layer, so analysis overlays must not re-open the frame tap either. The LUT already
        // follows this rule through `lutPreviewFramesRequired`.
        let actionPreviewNative = VideoModeStabilizationPolicy.previewInheritsRecordingLookahead(
            sharesHighRateMovieData: configuration.sharesHighRateMovieData,
            intent: configuration.effectiveVideoStabilizationIntent)
        return SingleCameraPreviewFrameDeliveryPolicy.requiresSoftwarePreviewFrames(
            mode: configuration.isSingleSensorCreator ? .video : configuration.mode,
            dualAspectUsesIndependentLenses:
                dualAspectPreviewConfiguration.lensConfiguration.usesIndependentLenses,
            horizonLockEnabled: configuration.horizonLockMode.isEnabled,
            lutRequiresFrames: lutPreviewFramesRequired(for: configuration),
            qualityLabEnabled: qualityLabEnabled,
            analysisOverlaysEnabled: analysisEnabled,
            portraitLightingEnabled: portraitLightingEnabled,
            softwareApertureEnabled: apertureEnabled,
            stabilizedVideoPreviewEnabled: configuration.stabilizedSingleCameraPreviewEnabled,
            actionPreviewNative: actionPreviewNative
        )
    }

    // PIPSC1015A: a screen-recording take explicitly selects the software preview
    // surface. Persisted HW-only preference and normal native capture stay intact.
    var dualPreviewProcessingMode: MultiCamProcessingMode {
        recordingUsesScreenCapture ? .softwareAndHardware : settings.multiCamProcessingMode
    }

    func multiCamPreviewFrameDeliveryRequired(for configuration: ShotGuideCaptureSettings) -> Bool {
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
        // LAT6025: without these two fields the preview-lag fix cannot be proven from a
        // log. `preview_source` names the surface the viewfinder is actually showing, and
        // `stabilization_preview_tap_suppressed` separates "the tap stopped because the
        // recording looks ahead" from "the tap stopped because nothing needed frames".
        let stabilizationPreviewTapSuppressed =
            !configuration.usesMultiCamSession
                && VideoModeStabilizationPolicy.previewInheritsRecordingLookahead(
                    sharesHighRateMovieData: configuration.sharesHighRateMovieData,
                    intent: configuration.effectiveVideoStabilizationIntent)
        // LUTSTYLE1026: the LUT asked for preview frames and the lookahead rule took them
        // back. Recorded on its own so "LUT on, preview deferred" is never mistaken for
        // "LUT off" when reading a run.
        let lutPreviewDeferred = selectedLUTRequiresPreviewFrames
            && !lutPreviewFramesRequired(for: configuration)
        let previewSource = configuration.usesMultiCamSession
            ? (multiCamEnabled ? "data_output" : "native_layer")
            : (singleEnabled ? "data_output" : "native_layer")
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
                "preview_source": previewSource,
                "stabilization_preview_tap_suppressed": String(stabilizationPreviewTapSuppressed),
                "lut_preview_deferred": String(lutPreviewDeferred),
                "reason": "same_signature",
                "requested_count": String(previewFrameDeliveryPolicyRequestedCount),
                "applied_count": String(previewFrameDeliveryPolicyAppliedCount),
                "no_op_count": String(previewFrameDeliveryPolicyNoOpCount)
            ])
            return
        }
        sensorDriver.setFrameCopyPolicy(singleCopyPolicy)
        sensorDriver.setFrameCopyRateCap(configuration.mode == .portrait ? 24 : nil)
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
            "preview_source": previewSource,
            "stabilization_preview_tap_suppressed": String(stabilizationPreviewTapSuppressed),
            "lut_preview_deferred": String(lutPreviewDeferred),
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
        if !isLifecycleActive {
            runtimeRecoveryAttempts = 0
            hasAttemptedSafeModeFallback = false
            lifecycleTasks.startupRetryAttempts = 0
        }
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
        if !isLifecycleActive {
            runtimeRecoveryAttempts = 0
            hasAttemptedSafeModeFallback = false
            lifecycleTasks.startupRetryAttempts = 0
        }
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
        captureEngineV2Stop()  // ENGV2HOOK01
        stopPhotoInterval(reason: "background")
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
        lifecycleTasks.cancelStartupRetry()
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
        captureEngineV2Stop()  // ENGV2HOOK01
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
        lifecycleTasks.cancelStartupRetry()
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

    /// QUELOG1031: one diagnostics event per processing-queue item (video and photo), with the full
    /// failure reason, stage, planned operations and source count, so a failed job can be read from
    /// the exported log alone.
    nonisolated static func recordProcessingQueueSnapshot() async {
        let video = await DeferredCaptureProcessing.shared.queueSnapshot()
        let photo = await DeferredPhotoProcessing.shared.queueSnapshot()
        CameraDiagnostics.shared.record("processing_queue_snapshot", fields: [
            "video_items": String(video.count),
            "photo_items": String(photo.count),
            "failed_items": String((video + photo).filter { $0.reason != nil && !$0.completed }.count)
        ])
        for item in video + photo {
            CameraDiagnostics.shared.record("processing_queue_item", fields: [
                "id": item.id,
                "kind": item.kind,
                "captured_at": ISO8601DateFormatter().string(from: item.capturedAt),
                "stage": item.stage,
                "completed": String(item.completed),
                "can_retry": String(item.canRetry),
                "originals_saved": String(item.originalsSaved),
                "reason": item.reason ?? "none",
                "detail": item.processingDetail ?? "none",
                "operations": item.operations.map { $0.kind.rawValue + ($0.value.map { "=" + $0 } ?? "") }
                    .joined(separator: ","),
                "sources": String(item.sourceCount),
                "output_format": item.outputFormat ?? "none",
                "storage_policy": item.storagePolicy.map { String(describing: $0) } ?? "none",
                "saves_to_photos": String(item.savesToPhotos)
            ])
        }
    }

    func exportDiagnostics() {
        diagnosticsExportStatus = "Preparing diagnostic logs."
        CameraDiagnostics.shared.record("diagnostics_export_requested", fields: [
            "mode": settings.mode.rawValue,
            "access_state": String(describing: accessState)
        ])
        Task { [weak self] in
            guard let self else { return }
            // QUELOG1031: the queue list shows failures the log never carried. Write every item, with
            // its full reason and planned steps, into the log before it is packaged.
            await Self.recordProcessingQueueSnapshot()
            do {
                let packageURL = try CameraDiagnostics.shared.makePackage()
                do {
                    let result = try await Task.detached(priority: .utility) {
                        try ShotGuideDiagnosticsICloudExporter.export(packageURL: packageURL)
                    }.value
                    diagnosticsShareURL = nil
                    publishDiagnosticsStatus("The BOKKI CAM diagnostic logs were saved to iCloud Drive. Syncing now.")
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
                    publishDiagnosticsStatus("iCloud Drive is not available, so the local share sheet was opened.")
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
           !Self.audioWaveformsMatchVideoCamera(snapshots, position: settings.position) {
            audioWaveforms = []
            return
        }
        guard !snapshots.isEmpty else {
            let shouldRetainDuringTransition = Self.shouldRetainAudioWaveforms(
                duringModeTransition: isModeTransitioning,
                targetMode: settings.mode,
                hasDisplayedWaveforms: !audioWaveforms.isEmpty
            )
            let shouldRetainForActiveVideoPresentation = isLifecycleActive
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
            audioWaveformNoSampleCheck?.cancel()
            recordAudioWaveformWidgetState(reason: "first_sample")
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
        state.shotGuideName
    }

    func setMode(_ mode: CameraMode) {
        guard Self.isEnabledProductMode(mode) else { return }
        if mode != .photo { stopPhotoInterval(reason: "mode_changed") }
        if startupTask != nil, accessState != .ready {
            deferCameraControl(.mode(mode))
            return
        }
        let resolvedMode = mode == .dualCapture ? multiCameraLayout.engineMode : mode
        // PORFIX1030: the rail no longer lists Portrait, but the "Portrait effects" toggle still enters it.
        let isPortraitEffectsEntry = resolvedMode == .portrait && portraitEffectsAvailable
        if isCameraUIOnly {
            guard availableModes.contains(resolvedMode) || isPortraitEffectsEntry else { return }
            var updated = settings
            updated.mode = resolvedMode
            applySettings(updated, requiresReconfiguration: false)
            return
        }
        invalidateHorizonLockPreflight()
        let isRequestedModeAvailable = availableModes.contains(resolvedMode) || isPortraitEffectsEntry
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
        if resolvedMode == .creator { enforceCreatorPreviewLayout() }
        persistModeProfile()
        pendingModeProfile = nil
        clearPendingLaunchRecovery()
        if modePreferencesEnabled, let profile = CameraModeSettingsStore.shared.profile(for: resolvedMode) {
            pendingModeProfile = profile
            var restored = profile.settings
            // UIMIN1017A: the still aspect is global. A profile saved while 4:3 was
            // forced would otherwise undo the user's choice on every mode switch.
            restored.photoAspectRatio = settings.photoAspectRatio
            carryTopBarSettings(from: settings, into: &restored)
            // TOPSHR1031: the carried LUT wins over a RAW choice stored with the target mode.
            if restored.photoCodec == .raw, selectedLUTIdentifier != "identity" {
                restored.photoCodec = capability.photoQuality.supportsHEIF ? .heif : .jpeg
            }
            restored.backgroundCompositionEnabled = CameraModeSettingsStore.backgroundCompositionEnabled
            restored.horizonLockCaptureOrientation = nil
            restored.enforceAudioPolicy()
            restored.restoreRideHUDRecordingOutputPreference()
            // FMT1031: a carried lens/zoom can leave a single-camera video mode without a concrete
            // format. The sensor menu then read "—" and the LiDAR substitute (which needs an exact
            // format) never started. Pick the highest format of the lens the mode will run on.
            if restored.mode.requiresVideoRecording, !restored.usesMultiCamSession,
               restored.videoResolution.isAutomatic || restored.videoResolution.width <= 0 {
                applyHighestVideoFormat(&restored)
            }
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
        // MODEGLOBAL1031: the six analysis tools are a top-bar choice, so they stay on across modes.
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        if ProcessInfo.processInfo.arguments.contains("-ShotGuideDebugZebra") { updated.zebraEnabled = true }
        #endif
        if resolvedMode != .cinematic { cinematicSubjectStore.subjects = [] }
        let selection = CameraModePolicyRegistry.standard.settingsBySelecting(
            resolvedMode,
            from: updated.contractSettings
        )
        updated.applyModeSelection(selection)
        pinDefaultLensIfNeeded(&updated)
        if resolvedMode == .video, needsInitialVideoDefaults,
           let selection = Self.preferredDefaultVideoFormat(in: capability, hdrEnabled: updated.hdrEnabled, aspect: updated.aspectRatio) {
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
            applyHighestVideoFormat(&updated)
        }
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

    /// MODEGLOBAL1031: what the top bar sets is one choice for every mode, not one per mode. The per-mode
    /// profile keeps everything else (formats, effects), but these values follow the user across modes.
    /// Values a mode cannot use are ignored by that mode's own pipeline (for example analysis tools in
    /// the multi-sensor modes, or Action stabilization outside video).
    private func carryTopBarSettings(from current: ShotGuideCaptureSettings, into target: inout ShotGuideCaptureSettings) {
        target.histogramEnabled = current.histogramEnabled
        target.zebraEnabled = current.zebraEnabled
        target.focusPeakingEnabled = current.focusPeakingEnabled
        target.waveformEnabled = current.waveformEnabled
        target.rgbParadeEnabled = current.rgbParadeEnabled
        target.vectorscopeEnabled = current.vectorscopeEnabled
        target.timerDuration = current.timerDuration
        target.levelEnabled = current.levelEnabled
        target.depthMonitorEnabled = current.depthMonitorEnabled
        target.microphoneMode = current.microphoneMode
        target.gridPreset = current.gridPreset
        target.overlayGridSlot = current.overlayGridSlot
        target.nByNGridDimension = current.nByNGridDimension
        target.overlayShowsGrid = current.overlayShowsGrid
        target.overlayShowsPhoto = current.overlayShowsPhoto
        // APRCARRY1031: the software depth-of-field blur needs a person mask the multi-sensor modes
        // do not produce, so their jobs failed ("LUT rendering or its mask was not available").
        // The choice is remembered across them and is off while a multi-sensor mode is active.
        if !current.usesMultiCamSession { sharedSoftwareApertureEnabled = current.softwareApertureEnabled }
        target.softwareApertureEnabled = target.usesMultiCamSession ? false : sharedSoftwareApertureEnabled
        target.simulatedAperture = current.simulatedAperture
        target.focusControlMode = current.focusControlMode
        target.manualFocusPosition = current.manualFocusPosition
        target.whiteBalanceControlMode = current.whiteBalanceControlMode
        target.whiteBalanceTemperature = current.whiteBalanceTemperature
        target.whiteBalanceTint = current.whiteBalanceTint
        target.videoStabilizationChoice = current.videoStabilizationChoice
        // TOPSHR1031: every top-bar control is one setting for all modes — exposure, shutter,
        // flash/torch and Live Photo too (the LUT is carried in `restoreModeProfileExtras`).
        target.exposureBias = current.exposureBias
        target.exposureControlMode = current.exposureControlMode
        target.manualISO = current.manualISO
        target.manualExposureDurationSeconds = current.manualExposureDurationSeconds
        target.flashMode = current.flashMode
        target.torchLevel = current.torchLevel
        target.livePhotoEnabled = current.livePhotoEnabled && target.mode != .multiPhoto
            && !(target.mode.isPhotoMode && current.horizonLockMode.isEnabled)
        // Lens and zoom move together, and only between single-sensor modes.
        if !current.usesMultiCamSession, !target.usesMultiCamSession {
            target.position = current.position
            target.lensID = current.lensID
            target.zoomFactor = current.zoomFactor
        }
        // Horizon is carried only when the target mode allows it with its own video options.
        var withHorizon = target
        withHorizon.horizonLockMode = current.horizonLockMode
        if case .unsupported = VideoCombinationFormatPolicy.actionHorizonLockStatus(for: withHorizon) {
            return
        }
        target.horizonLockMode = current.horizonLockMode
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
        pinDefaultLensIfNeeded(&updated)
        // ACTZEB1031: Action stabilization on the back camera feeds the analysis tools stale frames,
        // so the zebra and its siblings stood still. Until that path is fixed they are switched off
        // while Action is on (the front camera is fine and keeps them).
        if updated.position == .back, !updated.usesMultiCamSession,
           VideoModeStabilizationPolicy.supportsUserChoice(for: updated.mode),
           updated.effectiveVideoStabilizationIntent == .action,
           updated.histogramEnabled || updated.zebraEnabled || updated.focusPeakingEnabled
            || updated.waveformEnabled || updated.rgbParadeEnabled || updated.vectorscopeEnabled {
            updated.histogramEnabled = false
            updated.zebraEnabled = false
            updated.focusPeakingEnabled = false
            updated.waveformEnabled = false
            updated.rgbParadeEnabled = false
            updated.vectorscopeEnabled = false
            publishDiagnosticsStatus("Analysis tools are off while Action mode is on")
        }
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
                // UIFMT1020B: a lens-only change (zoom preset, or a format that needs another lens)
                // keeps the chosen resolution and frame rate when the new lens records them.
                let lensOnlyChange = settings.mode == updated.mode && settings.position == updated.position
                    && settings.horizonLockMode == updated.horizonLockMode
                    && settings.hdrEnabled == updated.hdrEnabled
                guard selectMaximumCombinationFormat(&resolved, keepingValidSelection: lensOnlyChange) else { return }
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
            if Self.needsDefaultVideoFormat(resolved) {
                applyHighestVideoFormat(&resolved)
            }
            applyValidatedSettings(resolved, retryMultiCamFormat: retryMultiCamFormat)
        }
    }

    /// FIX26-1028: the sensor menu lists physical lenses only, so a nil `lensID` rendered "—"
    /// (the capture side was on the virtual or TrueDepth device). Single-camera modes start on
    /// this side's 1x wide lens; portrait on the front keeps the TrueDepth device, which is the
    /// same wide sensor with the depth the mode needs.
    func defaultPhysicalLensID(position: CameraLensPosition, mode: CameraMode) -> String? {
        let physical = capability.lenses.filter { $0.position == position && !$0.isVirtualDevice }
        // Portrait on the front needs the TrueDepth device, which is virtual on iPhone 18 Pro Max
        // (device check 2026-10-28: pinning "Front Ultra Wide" delivered no depth). Leave the lens
        // unpinned so the capture side keeps TrueDepth; the menu shows the wide lens for it.
        if position == .front, mode == .portrait { return nil }
        // Cinematic only runs on a device that has cinematic formats; on this phone the front
        // ones sit on the ultra wide, so that lens is the honest default there.
        if mode == .cinematic, let cinematicLens = physical.first(where: { lens in
            capability.formats.contains { $0.deviceID == lens.id && $0.supportsCinematicVideo }
        }) {
            return cinematicLens.id
        }
        let wide = physical.filter { $0.kind == .wide }
        return (wide.first { abs($0.nativeZoomFactor - 1) < 0.01 } ?? wide.first
            ?? physical.first { $0.kind == .trueDepth })?.id
    }

    func cinematicLensNeedsReplacement(_ settings: ShotGuideCaptureSettings) -> Bool {
        guard settings.mode == .cinematic, !settings.usesMultiCamSession else { return false }
        return SensorMenuPolicy.cinematicLensNeedsReplacement(
            lensID: settings.lensID,
            sideLensIDs: capability.lenses.filter { $0.position == settings.position && !$0.isVirtualDevice }.map(\.id),
            cinematicCapable: Set(capability.formats.filter(\.supportsCinematicVideo).map(\.deviceID)))
    }

    private static func pinsDefaultLens(_ settings: ShotGuideCaptureSettings) -> Bool {
        !settings.usesMultiCamSession && settings.mode != .multiPhoto && settings.mode != .dualAspect
    }

    func pinDefaultLensIfNeeded(_ candidate: inout ShotGuideCaptureSettings) {
        // SNSMNU1028A: a saved Cinematic lens without cinematic formats (front Wide, back Ultra
        // Wide or Telephoto on iPhone 18 Pro Max) is replaced by the lens that has them.
        let replacesCinematicLens = cinematicLensNeedsReplacement(candidate)
        if replacesCinematicLens { candidate.lensID = nil }
        guard candidate.lensID == nil, Self.pinsDefaultLens(candidate) else { return }
        defer {
            if replacesCinematicLens, let lens = capability.lenses.first(where: { $0.id == candidate.lensID }) {
                candidate.zoomFactor = LensStripPolicy.zoom(forLens: lens.lensStripLens)
            }
        }
        // Back photo chooses its lens from the zoom (`resolveDevice`), so pinch zoom reaches the
        // telephoto; a pinned lens would freeze that. The menu already reads the observed lens.
        if candidate.mode == .photo, candidate.position == .back { return }
        candidate.lensID = defaultPhysicalLensID(position: candidate.position, mode: candidate.mode)
    }

    /// FIX26-1028 (#2, #15 single): `applyMaximumFormatDefaults` leaves the automatic
    /// sentinels, and only Video resolved them. The other video modes resolve here.
    private static func needsDefaultVideoFormat(_ settings: ShotGuideCaptureSettings) -> Bool {
        settings.mode.requiresVideoRecording && settings.mode != .video && !settings.usesMultiCamSession
            && (settings.videoResolution.isAutomatic || !(settings.frameRate > 0))
    }

    private func applyHighestVideoFormat(_ candidate: inout ShotGuideCaptureSettings) {
        guard let best = highestResolutionFormat(
            for: candidate.position, lensID: candidate.lensID, mode: candidate.mode
        ) else { return }
        candidate.videoResolution = CaptureVideoResolution(width: best.width, height: best.height)
        let maximum = candidate.mode == .cinematic
            ? (best.cinematicMaximumFrameRate ?? best.maximumFrameRate)
            : best.maximumFrameRate
        candidate.frameRate = VideoModeSelectionPolicy.resolvedFrameRate(
            for: candidate.mode, requestedFrameRate: maximum
        )
        CameraDiagnostics.shared.record("video_format_default_selected", fields: [
            "mode": candidate.mode.rawValue,
            "lens": candidate.lensID ?? "automatic",
            "resolution": candidate.videoResolution.rawValue,
            "frame_rate": String(candidate.frameRate)
        ])
    }

    private func selectMaximumCombinationFormat(
        _ candidate: inout ShotGuideCaptureSettings, keepingValidSelection: Bool = false
    ) -> Bool {
        var options = VideoCombinationFormatPolicy.options(settings: candidate, capability: capability)
        if keepingValidSelection, !candidate.videoResolution.isAutomatic, options.contains(where: {
            $0.resolution.width == candidate.videoResolution.width
                && $0.resolution.height == candidate.videoResolution.height
                && Int($0.frameRate.rounded()) == Int(candidate.frameRate.rounded())
                // A raster without the chosen aspect would need the post-record crop; pick a native one instead.
                && VideoCombinationFormatPolicy.isNativeAspect(width: $0.width, height: $0.height, aspect: candidate.aspectRatio)
        }) {
            return true
        }
        // A virtual camera may not expose a MultiCam format. Keep the currently
        // observed physical sensor instead of borrowing another lens's formats.
        if options.isEmpty, candidate.lensID == nil,
           let physicalID = VideoCombinationFormatPolicy.selectedPhysicalSensorID(settings: candidate, capability: capability) {
            candidate.lensID = physicalID
            options = VideoCombinationFormatPolicy.options(settings: candidate, capability: capability)
        }
        // UIFMT1020D: the default is the largest raster that already has the chosen aspect ratio (no
        // post-record crop), then the highest frame rate that raster supports.
        let nativeOptions = options.filter {
            VideoCombinationFormatPolicy.isNativeAspect(width: $0.width, height: $0.height, aspect: candidate.aspectRatio)
        }
        guard let maximum = nativeOptions.first ?? options.first else {
            CameraDiagnostics.shared.record("video_combination_selection_failed", fields: [
                "request_id": "VIDENT2701", "from_mode": settings.mode.rawValue,
                "requested_lens": candidate.lensID ?? "automatic",
                "active_device": capability.activeVideoDeviceID ?? "unavailable",
                "position": candidate.position.rawValue, "format_count": String(capability.formats.count),
                "horizon": candidate.horizonLockMode.rawValue,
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
        guard !isRecording || (updated.effectiveMicrophoneMode == settings.effectiveMicrophoneMode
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
            // FIX26-1028 (zoom): with the depth monitor on, back photo/video below 2x runs on the
            // LiDAR depth camera, whose zoom tops out at 1x. Crossing 2x must swap the device,
            // otherwise 2x stayed clamped at 1x.
            || SingleCameraDeviceSelectionPolicy.zoomChangeSwapsDepthMonitorDevice(
                from: previous.zoomFactor, to: updated.zoomFactor,
                request: CameraCaptureService.deviceSelectionRequest(for: updated))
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
            // MICAUTO1019: Auto/All reconfigures the audio input only, never the video format.
            || previous.effectiveMicrophoneMode != updated.effectiveMicrophoneMode
            || previous.horizonLockMode != updated.horizonLockMode
            // The Horizon processors are built with the crop angle, so a changed angle rebuilds them.
            || (updated.horizonLockMode.isEnabled && !updated.mode.isPhotoMode
                && previous.videoFixedCropDegrees != updated.videoFixedCropDegrees)
            // LIDAR1024T: the depth monitor is not an overlay switch — with it on, the session is
            // built on the LiDAR depth camera instead of the plain back camera
            // (`depthMonitorDeviceSubstitute`). Toggling it without rebuilding the graph left the
            // session on the wide-angle device, whose active photo format has no depth formats,
            // so no depth frame could ever arrive until a lens change forced a rebuild.
            || previous.depthMonitorEnabled != updated.depthMonitorEnabled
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
        pinDefaultLensIfNeeded(&updated)
        updated.zoomFactor = 1
        // MAXFMT1026A: the camera being switched to starts at its own maximum
        // still raster. `.megapixels48` is the largest raster the app knows, and
        // `SingleCameraSettingsReconciliationPolicy` replaces it with the highest
        // one the new sensor actually advertises. Without this the front
        // camera's 12MP pick survived the flip back and the rear camera stayed at
        // 12MP instead of 48MP. The video sentinels are re-applied for the same
        // reason: the sensor that just became active has never been configured.
        updated.photoResolution = .megapixels48
        updated.applyMaximumFormatDefaults()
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

    /// FIX26-1028 (#17): Creator offers PiP and Single Sensor only, so a Speaker or Equal Split
    /// layout saved earlier (or by another mode) is folded back to PiP when Creator is entered.
    func enforceCreatorPreviewLayout() {
        guard dualPreviewConfiguration.mode == .speaker || dualPreviewConfiguration.mode == .equalSplit else { return }
        setDualPreviewMode(.pictureInPicture)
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
            fields["error"] ?? "Cycling the multi-camera preview failed."
        )
        publishError(error)
        recoverCameraGraph(after: error, source: "multi_photo_service_\(event)")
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
                CameraDiagnostics.shared.record("exposure_bias_cancelled")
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
        // INTERVAL1031: with an interval set, the Photo shutter starts a still every N seconds;
        // pressing it again stops. The loop's own shots skip this check.
        if !photoIntervalBypass {
            if isPhotoIntervalRunning {
                stopPhotoInterval(reason: "shutter")
                return
            }
            if settings.mode == .photo, settings.photoIntervalSeconds > 0 {
                startPhotoInterval(source: source)
                return
            }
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
        // QPAUSE1031: queued processing pauses around each shutter and resumes on its own.
        if !settings.mode.requiresVideoRecording { CameraProcessingActivity.shared.noteStillCapture() }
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
                dualAspectLensSupport.reason ?? "The selected lens combination cannot be used."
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

    // MARK: Interval photos (INTERVAL1031)

    private func startPhotoInterval(source: String) {
        let seconds = settings.photoIntervalSeconds
        guard seconds > 0, photoIntervalTask == nil else { return }
        isPhotoIntervalRunning = true
        publishDiagnosticsStatus("Interval photos every \(Int(seconds.rounded())) s. Press the shutter to stop.")
        CameraDiagnostics.shared.record("photo_interval_started", fields: [
            "interval_seconds": String(seconds), "source": source
        ])
        photoIntervalTask = Task { [weak self] in
            var shots = 0
            while !Task.isCancelled {
                guard let self else { return }
                if settings.mode != .photo || settings.photoIntervalSeconds <= 0 {
                    finishPhotoInterval(shots: shots, reason: "settings_changed")
                    return
                }
                if accessState == .ready, !isBusy, !isModeTransitioning {
                    photoIntervalBypass = true
                    capture(source: "photo_interval")
                    photoIntervalBypass = false
                    shots += 1
                }
                let wait = max(1, settings.photoIntervalSeconds)
                try? await Task.sleep(for: .seconds(wait))
            }
            await self?.finishPhotoInterval(shots: shots, reason: "stopped")
        }
    }

    func stopPhotoInterval(reason: String) {
        guard photoIntervalTask != nil else { return }
        photoIntervalTask?.cancel()
        photoIntervalTask = nil
        isPhotoIntervalRunning = false
        CameraDiagnostics.shared.record("photo_interval_stopped", fields: ["reason": reason])
        publishDiagnosticsStatus("Interval photos stopped")
    }

    private func finishPhotoInterval(shots: Int, reason: String) {
        photoIntervalTask = nil
        guard isPhotoIntervalRunning else { return }
        isPhotoIntervalRunning = false
        CameraDiagnostics.shared.record("photo_interval_finished", fields: [
            "shots": String(shots), "reason": reason
        ])
        publishDiagnosticsStatus("Interval photos stopped · \(shots) shots")
    }

    /// ADJ1030: after a Portrait still with depth, offer the depth-of-field adjustment screen.
    private func presentPortraitDepthReview(
        nativeResult: CaptureResult,
        settings: ShotGuideCaptureSettings,
        codec: CapturePhotoCodec,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) {
        guard settings.mode == .portrait, codec != .raw,
              let payload = nativeResult.photoPayload,
              let depth = payload.depthData,
              nativeResult.metadata["shotguideHorizonLevelledDegrees"] == nil else { return }
        let formats: Set<OSType> = [kCVPixelFormatType_DisparityFloat16, kCVPixelFormatType_DisparityFloat32]
        portraitDepthReview = PortraitDepthReview(
            imageData: nativeResult.data ?? payload.imageData,
            depthData: depth,
            portraitEffectsMatte: payload.portraitEffectsMatte,
            depthIsDisparity: nativeResult.metadata["depthDataPixelFormat"].flatMap(UInt32.init).map(formats.contains) ?? false,
            initialFNumber: settings.portraitEffects.effectiveApertureFNumber ?? 2.8,
            codec: codec,
            metadataSnapshot: metadataSnapshot
        )
    }

    func dismissPortraitDepthReview() {
        portraitDepthReview = nil
    }

    func capturePhoto() {
        guard accessState == .ready, !isBusy, !isModeTransitioning else {
            rejectCapture(for: settings.mode, reason: "photo_gate_not_ready")
            return
        }
        recentVideoThumbnailTask?.cancel()
        recentVideoThumbnailTask = nil
        // PHSAVE1025: the shutter is held from this instant until `isBusy`
        // clears. Measuring from the Photos commit alone cannot say how long
        // the user was actually blocked, so the window starts here.
        let shutterStartedAt = ProcessInfo.processInfo.systemUptime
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
                // TFIX1026A: Apple's deferred delivery returns a proxy that Photos
                // later swaps for the system's own render, so a capture that bakes
                // a LUT, a regional LUT, a software aperture, portrait lighting, an
                // aspect crop or horizon levelling must not use it. Set before the
                // capture, because the plan is applied when the session is
                // (re)configured inside it.
                let bakesEffects = photoBakesEffects(
                    lut: selectedPhotoLUT,
                    regionalHasEffect: regionalLUTSnapshot?.hasEffect == true,
                    softwareApertureFNumber: softwareApertureFNumber,
                    portraitRenderingRequired: portraitRenderingRequired,
                    settings: request
                )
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
                    defersPortraitEffects: defersPhotoEffects && request.mode == .portrait,
                    // PHSAVE1025: the shutter waits for the durable staging write
                    // only. The Photos transaction is committed below, after
                    // `isBusy` clears, so the next shot is not blocked by it.
                    deferPhotoSave: true,
                    bakesEffects: bakesEffects
                )
                var result = nativeResult
                // TFIX1026A: a proxy can never carry app-baked pixels — Photos
                // replaces it with the system's own render. The session switch is
                // supposed to make this impossible; if it still happens the switch
                // did not take, so leave a trail instead of publishing an ungraded
                // photo with no explanation.
                if bakesEffects, nativeResult.metadata["resourceType"] == "photoProxy" {
                    CameraDiagnostics.shared.record("photo_deferred_proxy_despite_baked_effects", fields: [
                        "mode": request.mode.rawValue,
                        "codec": request.photoCodec.rawValue,
                        "photo_pixels": String(request.photoResolution.pixelCount),
                        "has_lut": String(selectedPhotoLUT != nil),
                        "regional_lut": String(regionalLUTSnapshot?.hasEffect == true),
                        "software_aperture": String(softwareApertureFNumber != nil),
                        "portrait_rendering": String(portraitRenderingRequired),
                        "aspect_ratio": request.aspectRatio.rawValue,
                        "horizon_lock": String(request.horizonLockMode.isEnabled)
                    ])
                }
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
                        ]) { _, new in new }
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
                presentPortraitDepthReview(
                    nativeResult: nativeResult, settings: captureSettings,
                    codec: request.photoCodec, metadataSnapshot: metadataSnapshot
                )
                if let data = result.data {
                    // PHSAVE1025: decode a thumbnail, not the full frame.
                    // `UIImage(data:)` deferred a full-resolution decode to the
                    // first draw, so the thumbnail appeared late on large stills
                    // even though the assignment itself was instant.
                    recentThumbnail = makeCaptureThumbnail(data)
                }
                scheduleSensorRAWReview(for: result, codec: request.photoCodec)
                // PHSAVE1025: start the commit before publishing the readback so
                // `pendingPhotoSaves` already reflects this capture.
                if let handle = result.pendingSave {
                    commitPhotoSaveInBackground(handle)
                }
                updateCaptureReliabilityReadback(for: result)
                if result.pendingSave == nil {
                    photoLibrarySync.refresh()
                    if result.savedToPhotos { publishDiagnosticsStatus("Photo saved") }
                }
                recordQualitySampleIfEnabled()
                // PHSAVE1025: `saved` is the decisive field. When it is true the
                // Photos commit ran *inside* the shutter window; when it is
                // false the asset was staged only and committed later.
                CameraDiagnostics.shared.record("photo_shutter_to_shutter_free", fields: [
                    "milliseconds": String((ProcessInfo.processInfo.systemUptime - shutterStartedAt) * 1_000),
                    "mode": request.mode.rawValue,
                    "codec": request.photoCodec.rawValue,
                    "deferred_effects": String(defersPhotoEffects),
                    "saved": String(result.savedToPhotos),
                    "thermal_state": String(describing: ProcessInfo.processInfo.thermalState)
                ])
            } catch is CancellationError {
                return
            } catch {
                guard captureTaskCoordinator.generation == captureGeneration else { return }
                setCaptureReliabilityFailure(for: settings.mode)
                publishError(error)
            }
        })
    }

    /// PHSAVE1025: downsample instead of handing the full-resolution payload to
    /// `UIImage`. ProRAW and other formats that cannot produce a thumbnail fall
    /// back to the previous behaviour rather than losing the thumbnail entirely.
    private func makeCaptureThumbnail(_ data: Data, maximumPixelSize: Int = 320) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return UIImage(data: data)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: image)
    }

    /// PHSAVE1025: commit the staged payload after the shutter is released.
    ///
    /// The importer serializes concurrent commits, so a burst leaves several of
    /// these in flight without touching the capture session. Failure is a
    /// delayed save, not a lost photo: the payload and its journal are on disk
    /// and `resumeAuthorizedPhotoLibraryRecovery` picks them up on activation.
    private func commitPhotoSaveInBackground(_ handle: PhotoSaveHandle) {
        pendingPhotoSaveCount += 1
        Task { [weak self] in
            guard let self else { return }
            defer { pendingPhotoSaveCount = max(0, pendingPhotoSaveCount - 1) }
            do {
                let identifier = try await captureService.commitPhotoSave(handle)
                guard !Task.isCancelled else { return }
                lastPhotoSaveFailed = false
                markPhotoSaveCompleted(identifier: identifier, handle: handle)
                publishDiagnosticsStatus("Photo saved")
            } catch is CancellationError {
                return
            } catch {
                CameraDiagnostics.shared.record(
                    error: error, event: "photo_save_commit_failed",
                    fields: ["id": handle.id, "retry": "1"]
                )
                // One bounded retry: a transient Photos error must not leave the
                // user with an asset that only appears on the next app launch.
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                if let identifier = try? await captureService.commitPhotoSave(handle) {
                    lastPhotoSaveFailed = false
                    markPhotoSaveCompleted(identifier: identifier, handle: handle)
                } else {
                    lastPhotoSaveFailed = true
                    publishDiagnosticsStatus("Photo could not be saved. It will retry.")
                    CameraDiagnostics.shared.record(
                        error: error, event: "photo_save_commit_failed",
                        fields: ["id": handle.id, "retry": "exhausted"]
                    )
                }
            }
        }
    }

    /// The asset is now in Photos. `savedToPhotos=true` is published only here,
    /// so probes that wait for it still measure "shutter → asset confirmed".
    private func markPhotoSaveCompleted(identifier: String, handle: PhotoSaveHandle) {
        guard var result = recentResult, result.pendingSave == handle else {
            photoLibrarySync.refresh()
            return
        }
        var metadata = result.metadata
        metadata["photoLibraryIdentifier"] = identifier
        result = CaptureResult(
            kind: result.kind,
            data: result.data,
            fileURL: result.fileURL,
            pairedVideoURL: result.pairedVideoURL,
            mode: result.mode,
            capturedAt: result.capturedAt,
            metadata: metadata,
            photoPayload: result.photoPayload,
            savedToPhotos: true,
            pendingSave: nil
        )
        recentResult = result
        if isBusy {
            pendingReadbackRefresh = true
        } else {
            updateCaptureReliabilityReadback(for: result)
        }
        photoLibrarySync.refresh()
        CameraDiagnostics.shared.record("photo_save_committed", fields: [
            "id": handle.id, "asset_identifier": identifier,
            "pending_saves": String(pendingPhotoSaveCount)
        ])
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
                selectedPlan.reason ?? "The selected camera capture combination could not be configured."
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
                    horizonFixedCropRadians: settings.horizonLockMode.isEnabled && settings.photoCodec != .raw
                        ? settings.horizonFixedCropAngle.radians : nil,
                    horizonOutputIsHEIF: settings.photoCodec != .jpeg
                )
                guard MultiPhotoProductionResultPolicy.accepts(
                    requestedRoles: captureRoles,
                    capturedRoles: staged.take.assets.map(\.role)
                ) else {
                    throw CaptureError.captureFailed("The rear multi-photo capture result does not match the requested camera configuration.")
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
            service.depthMonitorEnabled = settings.depthMonitorEnabled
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
                    throw CaptureError.saveFailed("There is no multi-photo original data.")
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
        priorityProcessingTasks[taskID] = Task(priority: .utility) { [weak self] in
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
        priorityProcessingTasks[taskID] = Task(priority: .utility) { [weak self] in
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
            throw CaptureError.saveFailed("Photos permission is required. The captured originals are kept safely in the app.")
        }
    }

    private func validateMultiPhotoCapture(generation: Int) throws {
        try Task.checkCancellation()
        guard isLifecycleActive,
              lifecycleGeneration == generation,
              settings.mode == .multiPhoto else {
            throw CancellationError()
        }
    }

    func toggleRecordingPause() {
        guard isRecording, !isBusy, !settings.usesMultiCamSession, settings.mode != .timeLapse else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                if isRecordingPaused {
                    try await captureService.resumeRecording()
                    isRecordingPaused = false
                    // UXOPT03: 재개는 누적을 이어간다(00:00으로 돌아가지 않는다).
                    recordingElapsedClock.resume(at: ProcessInfo.processInfo.systemUptime)
                    startRecordingTimer()
                    if AirPodsTrackRecorder.shared.isActive { try AirPodsTrackRecorder.shared.resume() }
                } else {
                    try await captureService.pauseRecording()
                    isRecordingPaused = true
                    // UXOPT03: 정지 구간은 누적에서 제외한다.
                    recordingElapsedClock.pause(at: ProcessInfo.processInfo.systemUptime)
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
            publishError(CaptureError.unsupported("Photos during recording are not supported in the current mode."))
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
                // TFIX1026A: a still taken mid-recording is a still. The recording
                // session was configured with this same answer when the take
                // started, so a LUT selected before the take is already safe; this
                // keeps the state honest if the effect set changed mid-take, which
                // cannot rebuild the session without interrupting the video.
                let bakesEffects = photoBakesEffects(
                    lut: colorEffect.item,
                    regionalHasEffect: regionalLUT?.hasEffect == true,
                    softwareApertureFNumber: activeSoftwareApertureFNumber,
                    portraitRenderingRequired: false,
                    settings: settings
                )
                let native = try await captureService.capturePhotoWhileRecording(
                    saveToPhotos: colorEffect.item == nil ? nil : false,
                    metadataSnapshot: metadataSnapshot,
                    bakesEffects: bakesEffects
                )
                if bakesEffects, native.metadata["resourceType"] == "photoProxy" {
                    // The session could not be rebuilt mid-take, so the switch may
                    // not have taken. Leave a trail: this still is a proxy and the
                    // LUT below would be discarded by Photos.
                    CameraDiagnostics.shared.record("photo_proxy_during_recording_with_baked_effects", fields: [
                        "mode": mode.rawValue,
                        "codec": codec.rawValue,
                        "has_lut": String(colorEffect.item != nil),
                        "regional_lut": String(regionalLUT?.hasEffect == true)
                    ])
                }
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
                    throw CaptureError.captureFailed("There is no photo original from the recording.")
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
                // TFIX1026B: a burst frame is a still, so it owes the same grading
                // as the shutter. Burst used to save the native frames untouched,
                // so a selected LUT silently did nothing here — the same "the LUT
                // was skipped" report as the 24MP path, with a different cause.
                let colorEffectSnapshot = currentLUTSelectionSnapshot(
                    allowsCreativeEffect: captureSettings.photoCodec != .raw
                )
                let regionalLUTSnapshot = activeRegionalLUT
                let softwareApertureFNumber = activeSoftwareApertureFNumber
                var portraitEffects = captureSettings.mode == .portrait
                    && captureSettings.photoCodec != .raw && !captureSettings.livePhotoEnabled
                    ? captureSettings.portraitEffects : nil
                // APRPOR1017C: with a physical variable aperture the saved photo
                // keeps the lens bokeh; only Portrait Lighting is rendered.
                if capability.hardwareApertureStatus.isSupported {
                    portraitEffects?.backgroundBlurEnabled = false
                }
                let portraitRenderingRequired = portraitEffects?.requiresRendering(
                    lighting: captureSettings.portraitLightingEffect,
                    intensity: Double(captureSettings.portraitLightingIntensity)
                ) == true
                let originalPublicationIntent = colorEffectSnapshot.originalPublicationIntent(
                    regionalHasEffect: regionalLUTSnapshot?.hasEffect == true
                )
                let gradesBurstFrames = captureSettings.photoCodec != .raw
                    && (colorEffectSnapshot.item != nil
                        || regionalLUTSnapshot?.hasEffect == true
                        || softwareApertureFNumber != nil
                        || portraitRenderingRequired)
                var burstSettings = captureSettings
                // LUTFST1011: the graded frame is the published one, so the native
                // frames are not published here — the job decides with the same
                // publication intent the single path uses.
                if gradesBurstFrames, captureSettings.saveToPhotos {
                    burstSettings.saveToPhotos = false
                }
                let metadataSnapshot = captureMetadataSnapshot(
                    mediaFields: ["captureType": "burst"]
                )
                let results = try await captureService.captureBurst(
                    settings: burstSettings,
                    count: count,
                    metadataSnapshot: metadataSnapshot,
                    // TFIX1026A: a burst whose frames will be graded in the queue
                    // must not take Apple's deferred proxy either — the job would
                    // render placeholder pixels. A plain burst keeps its native
                    // frames, so it stays outside the switch.
                    bakesEffects: gradesBurstFrames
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
                            ? "The RAW burst composite HEIF could not be encoded."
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
                if gradesBurstFrames, !results.isEmpty {
                    // TFIX1026B: hand every frame to the same queue the shutter
                    // uses, so a burst is graded, cropped and lit exactly like a
                    // single shot instead of being published untouched.
                    let lutCube = colorEffectSnapshot.item?.cube ?? LUTCatalog.identity3D(size: 17)
                    var lastTakeID: String?
                    for frame in results {
                        let takeID = try await DeferredPhotoProcessing.shared.enqueueSinglePhoto(
                            nativeResult: frame,
                            lutCube: lutCube,
                            intensity: colorEffectSnapshot.intensity,
                            codec: captureSettings.photoCodec,
                            backgroundOnly: regionalLUTSnapshot != nil,
                            metadataSnapshot: metadataSnapshot,
                            regionalLUT: regionalLUTSnapshot,
                            storagePolicy: originalPublicationIntent == false
                                ? .processedOnly : captureSettings.outputStoragePolicy,
                            publishOriginalToPhotos: originalPublicationIntent,
                            saveToPhotos: captureSettings.saveToPhotos,
                            softwareApertureFNumber: softwareApertureFNumber,
                            portraitEffects: portraitEffects,
                            portraitLightingEffect: portraitEffects != nil
                                ? captureSettings.portraitLightingEffect : nil,
                            portraitLightingIntensity: portraitEffects != nil
                                ? Double(captureSettings.portraitLightingIntensity) : nil
                        )
                        lastTakeID = takeID
                        schedulePriorityPhotoProcessing(takeID: takeID)
                    }
                    if let lastTakeID, let native = results.last {
                        selectedResult = CaptureResult(
                            kind: native.kind,
                            mode: native.mode,
                            capturedAt: native.capturedAt,
                            metadata: native.metadata.merging([
                                "processingState": "processing_lut",
                                "processingJobID": lastTakeID,
                                "burstFrameCount": String(results.count),
                                // nil means "no LUT at all", i.e. the natives are
                                // the only output — same reading as the single path.
                                "nativeOriginalPreserved": String(originalPublicationIntent ?? true)
                            ]) { _, new in new }
                        )
                        // The queued result carries no pixels; keep the last
                        // captured frame on screen so the burst does not blank the
                        // thumbnail while it processes.
                        if let data = native.data { recentThumbnail = UIImage(data: data) }
                    }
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
            publishError(CaptureError.unsupported("Apple ProRAW is available in Photo mode on supported iPhone Pro models."))
            return
        }
        selectedLUTIdentifier = "identity"
        var updated = settings
        updated.photoCodec = .raw
        updated.livePhotoEnabled = false
        // UIMIN1017A: stills read `photoAspectRatio` now, and every still crop path
        // already skips RAW, so RAW is aspect-agnostic — a 16:9 choice stays in
        // place and simply is not applied until the user leaves RAW. This line is
        // left as it was so the video aspect keeps its previous behaviour here.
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
        if captureEngineV2ClaimsStart(publishCapability: { [weak self] in self?.capability = $0 }) { return }  // ENGV2HOOK01
        CameraLaunchJournal.markActive()
        if !isModeTransitioning { activeCaptureGraph = .none }
        // UXSTA1024K: only the first request of a failure window starts the clock. Retries reuse
        // it, otherwise the "≤6s to the retry button" number would reset every 500ms.
        if startFailureBeganAt == nil { startRequestedAt = ContinuousClock.now }
        CameraDiagnostics.shared.record("camera_start_requested", fields: [
            "mode": settings.mode.rawValue,
            "position": settings.position.rawValue,
            "operation_id": transitionOperation.map { String($0.id) } ?? "lifecycle",
            "resources_already_reset": String(resourcesAlreadyReset)
        ])
        // UXSTA1024K: the first failure is only known after the readiness grace, which can take
        // seconds. If the session is still not ready shortly after the request, say so — the
        // plan's budget for the first visible state is 1.5s from the user's point of view.
        startStatusWatchdog(generation: generation)
        // UXSTA1024K test hook: fail deterministically so the 6s window can be measured on a
        // real device without trying to steal the camera from another app.
        if forcedStartFailureActive() {
            CameraDiagnostics.shared.record("camera_start_forced_failure", fields: [
                "mode": settings.mode.rawValue
            ])
            startupTask = Task { [weak self] in
                guard let self else { return }
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled, lifecycleGeneration == generation else { return }
                startupTask = nil
                await recoverFromStartFailure(CaptureError.cameraUnavailable, generation: generation)
            }
            return
        }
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
                        audioWaveforms = Self.simulatorAudioLevelMeterSnapshots()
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
                    if let selection = Self.preferredDefaultVideoFormat(in: capability, hdrEnabled: settings.hdrEnabled, aspect: settings.aspectRatio) {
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
                            "stabilization_choice": settings.effectiveVideoStabilizationChoice.rawValue,
                            "lens_kind": "wide",
                            "zoom": "1"
                        ])
                    }
                }
                // FIX26-1028: a launch into any single-camera mode pins the default lens and,
                // outside Video, resolves the automatic format sentinels before the graph starts.
                let videoNeedsFormat = settings.mode == .video && !settings.usesMultiCamSession
                    && (settings.videoResolution.isAutomatic || !(settings.frameRate > 0))
                if Self.pinsDefaultLens(settings),
                   settings.lensID == nil || Self.needsDefaultVideoFormat(settings) || videoNeedsFormat
                    || cinematicLensNeedsReplacement(settings) {
                    if capability.formats.isEmpty {
                        capability = try await discoverAuthorizedCapabilities()
                        guard isLifecycleActive, lifecycleGeneration == generation else { return }
                    }
                    var launchSettings = settings
                    pinDefaultLensIfNeeded(&launchSettings)
                    if Self.needsDefaultVideoFormat(launchSettings) {
                        applyHighestVideoFormat(&launchSettings)
                    } else if videoNeedsFormat {
                        // FIX26-1028 (#6): a front video launch left the sentinels, so the menu read "—".
                        _ = selectMaximumCombinationFormat(&launchSettings)
                    }
                    if launchSettings != settings {
                        settings = launchSettings
                        Self.saveSettings(settings)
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
                                ?? "The three rear camera capture combination cannot be configured on this device."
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
                    service.depthMonitorEnabled = settings.depthMonitorEnabled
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
                        publishError(CaptureError.unsupported(report.reason ?? "The selected lens combination cannot be used."))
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
                            dualReport.reason ?? "The front and back camera combination of this device does not support MultiCam."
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
                if !availableModes.contains(settings.mode), !(settings.mode == .portrait && portraitEffectsAvailable) {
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
                // SENSINIT1021: a running session the system interrupted draws black; give it the start grace.
                // UXSTA1024K: a retried attempt may only wait for what is left of the 6s budget.
                ready = await waitForRunningUninterruptedSession(
                    previewSession,
                    timeout: retryReadinessTimeout
                )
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
                // REVTOP1027 (C6): the multi-camera actor may still be inside startRunning(),
                // which holds the lock `isRunning` takes. Read it off main, bounded.
                ready = await Self.sessionStateSnapshot(dualPreviewSession, timeout: .seconds(2))?.running ?? false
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
        lifecycleTasks.startupRetryAttempts = 0
        let completedGraphRecovery = isGraphRecoveryInProgress
        isGraphRecoveryInProgress = false
        isModeTransitioning = false
        if completedGraphRecovery { isBusy = false }
        accessState = .ready
        // UXSTA1024K: a start that succeeded ends the failure window and clears the banner.
        clearStartStatus()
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
        recordAudioWaveformWidgetState(reason: "camera_start_ready", force: true)
        scheduleAudioWaveformNoSampleCheck(generation: generation)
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

    // SENSINIT1021: native-preview readiness. `isRunning` alone accepts a session that the
    // system interrupted (app not yet active, camera held by another client), which draws black.
    private func waitForRunningUninterruptedSession(
        _ session: AVCaptureSession,
        timeout: Duration = SingleCameraStartReadinessPolicy.interruptionGrace
    ) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        var state = await sessionReadiness(session)
        while state != .running, clock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: SingleCameraStartReadinessPolicy.pollInterval)
            state = await sessionReadiness(session)
        }
        if state == .running { return true }
        if Task.isCancelled { return false }
        CameraDiagnostics.shared.record("camera_native_preview_readiness_timeout", fields: [
            "state": state.rawValue,
            "session_running": String(state == .running),
            "session_interrupted": String(state == .interrupted)
        ])
        return false
    }

    /// HANG1026B: `isRunning` and `isInterrupted` take the session's internal
    /// lock, which the capture actor holds for the whole of `startRunning()`.
    /// Reading them from the main actor froze the UI for the length of a start,
    /// and iOS kills an app whose main thread stops answering for five seconds
    /// (0x8BADF00D on 2026-10-26). Read them on a utility queue instead.
    private func sessionReadiness(
        _ session: AVCaptureSession
    ) async -> SingleCameraSessionStartState {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: SingleCameraStartReadinessPolicy.classify(
                    sessionRunning: session.isRunning,
                    sessionInterrupted: session.isInterrupted
                ))
            }
        }
    }

    /// REVTOP1027: the same off-main read for status text and diagnostics, but bounded. A
    /// wedged `startRunning()` can hold the session lock indefinitely, so this gives up after
    /// `timeout` and returns nil ("unknown") rather than parking its caller behind the start.
    nonisolated private static func sessionStateSnapshot(
        _ session: AVCaptureSession,
        timeout: Duration = .milliseconds(250)
    ) async -> (running: Bool, interrupted: Bool)? {
        await withCheckedContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            let finish: @Sendable ((running: Bool, interrupted: Bool)?) -> Void = { value in
                let first = resumed.withLock { done -> Bool in
                    defer { done = true }
                    return !done
                }
                if first { continuation.resume(returning: value) }
            }
            DispatchQueue.global(qos: .utility).async {
                finish((session.isRunning, session.isInterrupted))
            }
            let milliseconds = Int(timeout / .milliseconds(1))
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(milliseconds)) {
                finish(nil)
            }
        }
    }

    /// REVTOP1027: logs a session notification with its running/interrupted state without
    /// reading that state on main. The event is recorded once the bounded read returns.
    private static func recordSessionNotification(
        _ event: String,
        fields: [String: String],
        session: AVCaptureSession?
    ) {
        guard let session else {
            CameraDiagnostics.shared.record(event, fields: fields)
            return
        }
        Task.detached(priority: .utility) {
            let state = await sessionStateSnapshot(session)
            CameraDiagnostics.shared.record(
                event,
                fields: fields.merging(sessionStateFields(state)) { $1 }
            )
        }
    }

    nonisolated private static func sessionStateFields(
        _ state: (running: Bool, interrupted: Bool)?
    ) -> [String: String] {
        [
            "session_running": state.map { String($0.running) } ?? "unknown",
            "session_interrupted": state.map { String($0.interrupted) } ?? "unknown"
        ]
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

        // SENSINIT1021: a start that failed while the session was interrupted (the app was
        // not yet active, or another client held the camera) is retried with the same
        // settings before anything falls back to Photo or shows "No camera is available."
        // UXSTA1024K: the retry window is bounded by CaptureStartRetryPolicy.totalLimit (6s)
        // and the user is told why on the first failure, not after the window closes.
        if case CaptureError.cameraUnavailable = error {
            let sessionState = await Self.sessionStateSnapshot(previewSession)
            guard isLifecycleActive, lifecycleGeneration == generation else { return }
            let reason = Self.startFailureReason(sessionState)
            let now = ContinuousClock.now
            let beganAt: ContinuousClock.Instant
            if let existing = startFailureBeganAt {
                beganAt = existing
            } else {
                beganAt = now
                startFailureBeganAt = now
                startRetrySpent = .zero
                // Published before any sleep so the surface changes inside the 1.5s budget.
                publishStartStatus(.preparing(reason), elapsed: .zero)
            }
            let spent = now - beganAt
            startRetrySpent = spent

            let attempt = lifecycleTasks.startupRetryAttempts + 1
            if let delay = CaptureStartRetryPolicy.delay(forAttempt: attempt, spent: spent) {
                lifecycleTasks.startupRetryAttempts = attempt
                CameraDiagnostics.shared.record("camera_start_retry_scheduled", fields: [
                    "attempt": String(attempt),
                    "delay_ms": String(Int(delay / .milliseconds(1))),
                    "spent_ms": String(Int(spent / .milliseconds(1))),
                    "remaining_ms": String(Int(CaptureStartRetryPolicy.remaining(spent: spent) / .milliseconds(1))),
                    "mode": settings.mode.rawValue
                ].merging(Self.sessionStateFields(sessionState)) { $1 })
                await resetAllCaptureResources(reason: "startup_retry")
                guard isLifecycleActive, lifecycleGeneration == generation else { return }
                startupTask = nil
                isBusy = false
                isModeTransitioning = false
                isGraphRecoveryInProgress = false
                let retryGeneration = lifecycleGeneration
                lifecycleTasks.cancelStartupRetry()
                lifecycleTasks.startupRetryTask = Task { [weak self] in
                    try? await Task.sleep(for: delay)
                    guard let self, !Task.isCancelled else { return }
                    lifecycleTasks.startupRetryTask = nil
                    // A scene activation may already have restarted the camera; never double-start.
                    guard isLifecycleActive, lifecycleGeneration == retryGeneration,
                          startupTask == nil, !hasActiveCaptureSession else {
                        CameraDiagnostics.shared.record("camera_start_retry_skipped", fields: [
                            "attempt": String(attempt),
                            "lifecycle_active": String(isLifecycleActive),
                            "generation_changed": String(lifecycleGeneration != retryGeneration),
                            "startup_pending": String(startupTask != nil),
                            "session_active": String(hasActiveCaptureSession)
                        ])
                        return
                    }
                    CameraDiagnostics.shared.record("camera_start_retry_started", fields: [
                        "attempt": String(attempt),
                        "mode": settings.mode.rawValue
                    ])
                    startCapture(resourcesAlreadyReset: true)
                }
                return
            }
            CameraDiagnostics.shared.record("camera_start_retry_exhausted", fields: [
                "attempts": String(lifecycleTasks.startupRetryAttempts),
                "spent_ms": String(Int(spent / .milliseconds(1))),
                "limit_ms": String(Int(CaptureStartRetryPolicy.totalLimit / .milliseconds(1))),
                "reason": reason.rawValue,
                "mode": settings.mode.rawValue
            ])
            publishStartStatus(.failed(reason), elapsed: spent)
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
            // UXSTA1024K test hook: the fallback must fail too, otherwise it succeeds and the
            // `.failed` state (and its retry button) never appears.
            if forcedStartFailureActive() { throw CaptureError.cameraUnavailable }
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
                    "\(requestedSettings.mode.title) could not be started, so Photo mode was restored. You can try again."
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
            // UXSTA1024K: when the full-screen surface already states the reason and offers Retry,
            // a modal alert would repeat the same sentence and block that button. The alert is
            // still used for every other failure, which has no inline surface of its own.
            if case .failed = startStatus {
                let reason = Self.startFailureReason(await Self.sessionStateSnapshot(previewSession))
                CameraDiagnostics.shared.record("camera_start_alert_suppressed", fields: [
                    "reason": reason.rawValue,
                    "mode": settings.mode.rawValue
                ])
            } else {
                publishError(error)
            }
            CameraDiagnostics.shared.record(error: error, event: "camera_start_fallback_to_photo_failed")
        }
    }

    /// UXSTA1024K test hook. The launch argument is read once and turned into a deadline, so the
    /// same window covers the retry attempts AND the Photo fallback; a counter would let the
    /// fallback succeed and hide the state this hook exists to measure.
    private func forcedStartFailureActive() -> Bool {
        if !forcedStartFailureConfigured {
            forcedStartFailureConfigured = true
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "-ShotGuideUITestCameraStartFailureSeconds"),
               arguments.indices.contains(index + 1),
               let seconds = Double(arguments[index + 1]), seconds > 0 {
                forcedStartFailureDeadline = ContinuousClock.now.advanced(by: .seconds(seconds))
            }
        }
        guard let deadline = forcedStartFailureDeadline else { return false }
        return ContinuousClock.now < deadline
    }

    /// UXSTA1024K: publishes "preparing" when a start has not become ready quickly.    ///
    /// A normal launch is ready in ~0.54s on iPhone 11 Pro, so the threshold sits above that and
    /// the banner does not flash on healthy starts. When it does fire, it starts the retry budget
    /// too: the budget is measured from the user's point of view, not from the first error.
    private func startStatusWatchdog(generation: Int) {
        guard startStatus == .idle else { return }
        let requestedAt = ContinuousClock.now
        Task { [weak self] in
            // FIX26-1028 (#26): a cold start on iPhone 18 Pro Max measured 1.13–1.16 s
            // (`camera_start_status_published since_request_ms`), so the 1.1 s watchdog fired on
            // healthy launches and, because the session lock made the state read time out,
            // showed "The camera did not start. Another app may be using it." for a camera that
            // was starting fine. The banner now waits 3 s (a cinematic cold start measured 2.5 s)
            // and says only that the start is slow; the failure sentences are reserved for an
            // actual failure.
            try? await Task.sleep(for: .milliseconds(3_000))
            guard let self, !Task.isCancelled else { return }
            guard lifecycleGeneration == generation,
                  startupTask != nil,
                  accessState != .ready,
                  startStatus == .idle else { return }
            let reason = CameraStartFailureReason.slowStart
            guard lifecycleGeneration == generation,
                  startupTask != nil,
                  accessState != .ready,
                  startStatus == .idle else { return }
            if startFailureBeganAt == nil {
                startFailureBeganAt = requestedAt
                startRetrySpent = .zero
            }
            publishStartStatus(
                .preparing(reason),
                elapsed: ContinuousClock.now - requestedAt
            )
        }
    }

    /// UXSTA1024K: which sentence the surface shows for the current failure.
    ///
    /// Only two cases are observable here. "Another app is using the camera" arrives as a
    /// session interruption, so it is reported as `sessionInterrupted` rather than guessed.
    /// REVTOP1027: takes a snapshot from `sessionStateSnapshot` instead of reading the session
    /// on main. An unknown state (timed-out read) is reported as `.unavailable`.
    private static func startFailureReason(
        _ state: (running: Bool, interrupted: Bool)?
    ) -> CameraStartFailureReason {
        state?.interrupted == true ? .sessionInterrupted : .unavailable
    }

    private func publishStartStatus(_ status: CameraStartStatus, elapsed: Duration) {
        startStatus = status
        let reason: String
        switch status {
        case .idle: reason = "idle"
        case .preparing(let value), .failed(let value): reason = value.rawValue
        }
        CameraDiagnostics.shared.record("camera_start_status_published", fields: [
            "state": {
                if case .preparing = status { return "preparing" }
                if case .failed = status { return "failed" }
                return "idle"
            }(),
            "reason": reason,
            // The screen and the log must say the same thing; the message key is the join.
            "message_key": {
                switch status {
                case .preparing(let value), .failed(let value): return value.messageKey
                case .idle: return "none"
                }
            }(),
            "elapsed_ms": String(Int(elapsed / .milliseconds(1))),
            // Distance from `camera_start_requested`: this is the number the 1.5s criterion uses.
            "since_request_ms": startRequestedAt.map {
                String(Int((ContinuousClock.now - $0) / .milliseconds(1)))
            } ?? "none",
            "budget_ms": String(Int(CaptureStartRetryPolicy.totalLimit / .milliseconds(1))),
            "mode": settings.mode.rawValue
        ])
    }

    /// Clears the banner and the retry budget. Called once a start actually succeeds.
    // ENGV2HOOK01: CaptureEngine (-CaptureEngineV2) finished a start or mode change.
    func captureEngineV2PublishReady(mode: CameraMode, fields: [String: String]) {
        singlePreviewGeneration &+= 1
        activeCaptureGraph = .single
        hasActiveCaptureSession = true
        isModeTransitioning = false
        hasCompletedInitialCameraCheck = true
        accessState = .ready
        clearStartStatus()
        var ready = fields
        ready["graph"] = ActiveCaptureGraph.single.rawValue
        ready["mode"] = mode.rawValue
        ready["engine"] = "v2"
        CameraDiagnostics.shared.record("camera_start_ready", fields: ready)
    }

    private func clearStartStatus() {
        guard startStatus != .idle || startFailureBeganAt != nil else { return }
        startStatus = .idle
        startFailureBeganAt = nil
        startRetrySpent = .zero
        lifecycleTasks.startupRetryAttempts = 0
    }

    private func resetStartFailureBudget() {
        if startStatus != .idle {
            startStatus = .idle
            CameraDiagnostics.shared.record("camera_start_status_cleared", fields: [
                "mode": settings.mode.rawValue
            ])
        }
        startFailureBeganAt = nil
        startRetrySpent = .zero
    }

    /// Readiness wait for the current attempt, never longer than the retry budget allows.
    private var retryReadinessTimeout: Duration {
        guard let beganAt = startFailureBeganAt else {
            return SingleCameraStartReadinessPolicy.interruptionGrace
        }
        let spent = ContinuousClock.now - beganAt
        return CaptureStartRetryPolicy.grace(
            remaining: CaptureStartRetryPolicy.remaining(spent: spent)
        )
    }

    func retryCameraStart() {
        runtimeRecoveryAttempts = 0
        hasAttemptedSafeModeFallback = false
        lifecycleTasks.startupRetryAttempts = 0
        lifecycleTasks.cancelStartupRetry()
        resetStartFailureBudget()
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

    func applySettings(_ updated: ShotGuideCaptureSettings, requiresReconfiguration: Bool) {
        guard Self.isEnabledProductMode(updated.mode) else { return }
        if requiresReconfiguration, startupTask != nil, accessState != .ready {
            deferCameraControl(.settings(updated))
            return
        }
        invalidateHorizonLockPreflight()
        var updated = updated.enforcingAudioPolicy()
        guard !(isBusy && requiresReconfiguration) else { return }
        if let profile = pendingModeProfile, profile.settings.mode == updated.mode {
            pendingModeProfile = nil
            restoreModeProfileExtras(profile, keepsLUT: true)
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
        if captureEngineV2ClaimsSettings(updated, requiresReconfiguration: requiresReconfiguration) { settings = updated; return }  // ENGV2HOOK01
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
        if previousSettings.effectiveMicrophoneMode != updated.effectiveMicrophoneMode {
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
        // FIX26-1028 (#9, #10, #15): the automatic sentinels were never written back, so the
        // front and PiP menus showed "—". The negotiated format is what runs, so it is the value.
        var resolvedSettings = settings
        if resolvedSettings.dualFrontVideoResolution.isAutomatic || !(resolvedSettings.dualFrontFrameRate > 0) {
            resolvedSettings.dualFrontVideoResolution = applied.applied.resolution(for: .front)
            resolvedSettings.dualFrontFrameRate = applied.applied.frameRate(for: .front)
        }
        if resolvedSettings.dualBackVideoResolution.isAutomatic || !(resolvedSettings.dualBackFrameRate > 0) {
            resolvedSettings.dualBackVideoResolution = applied.applied.resolution(for: .back)
            resolvedSettings.dualBackFrameRate = applied.applied.frameRate(for: .back)
        }
        if resolvedSettings != settings {
            settings = resolvedSettings
            Self.saveSettings(settings)
        }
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
            throw CaptureError.captureFailed("The dual recording has no actual format or media readback.")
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
                "Dual recording device readback failed: \(failures.joined(separator: ", "))"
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
            if requestedSettings != nil { isQuickTake = false }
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
            if requestedSettings != nil { isQuickTake = false }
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
        // TFIX1026A: the take configures the still pipeline too, because a photo
        // can be taken while it runs. Deciding this before the session transaction
        // is what keeps that still out of Apple's deferred delivery.
        let recordingBakesEffects = photoBakesEffects(
            lut: colorEffectSnapshot.item,
            regionalHasEffect: recordingRegionalLUTSnapshot?.hasEffect == true,
            softwareApertureFNumber: activeSoftwareApertureFNumber,
            portraitRenderingRequired: false,
            settings: captureSettings
        )
        let shouldDeferVideoSave = captureSettings.saveToPhotos
        if shouldDeferVideoSave { captureSettings.saveToPhotos = false }
        if captureSettings.videoCodec == .av1Experimental {
            captureSettings.videoCodec = .hevc
            CameraDiagnostics.shared.record("av1_preflight_fallback", fields: [
                "reason": "software_encoder_runtime_unavailable",
                "fallback": "hevc"
            ])
            publishDiagnosticsStatus("The AV1 encoder is not available, so HEVC was used before recording.")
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
                // MODEGLOBAL1031: the timer is a top-bar choice for every mode, so a recording waits
                // for it too. The shutter pressed during the countdown cancels the start.
                if captureSettings.timerDuration > 0, requestedSettings == nil {
                    for remaining in stride(from: Int(captureSettings.timerDuration), through: 1, by: -1) {
                        try Task.checkCancellation()
                        countdown = remaining
                        try await Task.sleep(for: .seconds(1))
                    }
                    countdown = nil
                    try Task.checkCancellation()
                    guard isLifecycleActive, lifecycleGeneration == generation else {
                        throw CancellationError()
                    }
                }
                try await captureSessionCoordinator.reserveRecordingStart(
                    generation: sessionGeneration
                )
                _ = usesScreenCapture ? false
                    : try await prepareAirPodsRecording(settings: captureSettings)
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
                        savePerRouteWAV: captureSettings.savePerRouteWAV,
                        hasPostOnlyEffects: activeSoftwareApertureFNumber != nil || recordingRegionalLUTSnapshot != nil)
                } else if usesIndependentDualAspect {
                    guard dualAspectLensCaptureEnabled else {
                        throw CaptureError.unsupported(
                            dualAspectLensSupport.reason ?? "The selected lens combination cannot be used."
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
                        // PIPJSON1029: originals + layout sidecar now; the composite is a queued job.
                        realtimePiPRequest: PiPRecordingPolicy.composesInRealtime ? recordingCompositionSession.map { session in
                            RealtimeMultiCameraPiPRecordingRequest(state: session.state,
                                admissionFailure: (captureSettings.horizonLockMode.isEnabled || colorEffectSnapshot.item != nil
                                    || self.recordingRegionalLUTSnapshot != nil || self.activeSoftwareApertureFNumber != nil
                                    || AirPodsTrackRecorder.shared.isActive) ? "Effects or external audio require synchronized deferred composition" : nil,
                                screenCaptureRegion: PiPScreenCaptureSurfaceStore.shared.snapshot())
                        } : nil
                    )
                } else {
                    await captureService.setVideoFrameSink(
                        previewFramesRequired ? sensorDriver : nil,
                        generation: CaptureGeneration(rawValue: UInt64(max(0, generation)))
                    )
                    try await captureService.startRecording(
                        settings: captureSettings,
                        metadataSnapshot: metadataSnapshot,
                        bakesEffects: recordingBakesEffects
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
                countdown = nil
                isRecording = true
                isRecordingPaused = false
                isBusy = false
                recordingDuration = 0
                // UXOPT03: 표시 시간의 기준점. 이후 값은 시계에서 계산한다.
                recordingElapsedClock.reset(at: ProcessInfo.processInfo.systemUptime)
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
                    countdown = nil
                    if requestedSettings != nil { isQuickTake = false }
                }
                if recordingStartCoordinator.owns(startIdentity) {
                    clearRecordingStartSnapshots()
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
                    countdown = nil
                    if requestedSettings != nil { isQuickTake = false }
                    setCaptureReliabilityFailure(for: captureSettings.mode)
                    publishError(error)
                }
                if requestedReliabilitySoakProfile != nil {
                    reliabilitySoakFinalResultValue = "fail:recording_start"
                }
                if recordingStartCoordinator.owns(startIdentity) {
                    clearRecordingStartSnapshots()
                }
            }
        }
        recordingStartTask = task
    }

    /// REVTOP1027: drops every per-take snapshot captured for a start that did not become a
    /// recording. Shared by the cancelled and failed start paths so the two cannot drift.
    private func clearRecordingStartSnapshots() {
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
                            throw CaptureError.saveFailed("There is no recording original file.")
                        }
                        let staged = try await stageSingleVideoForDeferredSave(source, moveSource: true)
                        directory = staged.directory
                        captureFields = native.metadata
                        if let message = native.metadata["cinematicHorizonError"] {
                            publishDiagnosticsStatus("Cinematic original preserved. Horizon copy failed: " + message)
                            correctionFailureReason = message
                        }
                        originals = [staged.url]
                        if native.mode == .cinematic || native.metadata["horizonOriginalCompanion"] == "true",
                           let derivative = native.pairedVideoURL {
                            let destination = staged.directory.appendingPathComponent(
                                native.mode == .cinematic ? "cinematic-horizon.mov" : "horizon.mov")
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
                    let airPodsAudioPlan = await finishAirPodsRecording()
                    // REVTOP1027 (decided 2026-10-27): voice isolation follows the enhanced built-in
                    // microphone automatically. Takes whose audio is replaced later (AirPods or a
                    // mixed audio plan) are left alone so the isolated track is not overwritten.
                    let enhancedMicrophoneRoute = await captureService.usesEnhancedMicrophoneRoute()
                    // VOICEOPT1031 (user): Voice Clear runs only when a microphone was chosen in the top
                    // bar (the yellow, non-Auto state). In Auto the enhanced pair may still be the route,
                    // but the take is saved without the extra voice-isolated copy.
                    let voiceIsolation = recordingMode == .video && !recordingUsesMultiCam
                        && settings.includeAudio && airPodsAudioPlan == nil && audioPlan == nil
                        && settings.effectiveMicrophoneMode != .auto
                        && enhancedMicrophoneRoute && VoiceIsolationProcessor.isAvailable
                    let job = DeferredCaptureJob(
                        directory: directory, originalVideoURLs: originals,
                        correctedVideoURLs: correctedVideoURLs,
                        correctedVideoOffsetsFromCommonStart: correctedVideoOffsetsFromCommonStart,
                        correctionFailureReason: correctionFailureReason,
                        metadataSnapshot: metadataSnapshot,
                        airPodsAudioPlan: airPodsAudioPlan,
                        audioPlan: audioPlan,
                        lutCube: colorEffectSnapshot.item?.cube,
                        lutIntensity: colorEffectSnapshot.intensity,
                        softwareApertureFNumber: activeSoftwareApertureFNumber,
                        // CINSAVE1031 (user: "Cinematic만 원본 저장"): Cinematic keeps and publishes its native
                        // original next to the processed copy even with a LUT; other modes keep LUTFST1011.
                        storagePolicy: recordingMode == .cinematic ? .originalAndProcessed
                            : colorEffectSnapshot.originalPublicationIntent(regionalHasEffect: regionalLUTSnapshot?.hasEffect == true) == false
                                ? .processedOnly : outputStoragePolicySnapshot,
                        publishOriginalToPhotos: recordingMode == .cinematic ? true
                            : colorEffectSnapshot.originalPublicationIntent(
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
                            && recordingMode != .dualAspect && recordingMode != .timeLapse && recordingMode != .cinematic,
                        voiceIsolation: voiceIsolation,
                        dualAspectPlan: sharedPlan,
                        lutBackgroundOnly: regionalLUTSnapshot != nil,
                        independentDualAspectConfiguration: usesIndependentDualAspect
                            ? dualAspectConfigurationSnapshot : nil,
                        independentDualAspectSourcesAreNative: usesIndependentDualAspect,
                        slowMotion: recordingMode == .slowMotion,
                        timeLapse: recordingMode == .timeLapse
                    )
                    // PIPJSON1029: the layout record lives next to the originals before the job
                    // that renders from it is queued.
                    if let pipConfiguration = job.pipConfiguration {
                        let sidecar = PiPLayoutSidecar(
                            version: PiPLayoutSidecar.currentVersion, createdAt: Date(), mode: recordingMode.rawValue,
                            commonStartSeconds: commonStartSeconds, originals: originals.map(\.lastPathComponent),
                            configuration: pipConfiguration, samples: job.pipLayoutTimeline, hudIncluded: job.hud != nil)
                        do {
                            let url = try sidecar.write(to: directory)
                            CameraDiagnostics.shared.record("pip_layout_sidecar_written", fields: [
                                "job_id": job.id.uuidString, "samples": String(sidecar.samples.count),
                                "file": url.lastPathComponent, "realtime_composite": String(realtimeCompositionURL != nil)
                            ])
                        } catch {
                            CameraDiagnostics.shared.record(error: error, event: "pip_layout_sidecar_write_failed")
                        }
                    }
                    try await DeferredCaptureProcessing.shared.enqueue(job)
                    // CRTSAV1005: log the concrete take plan, without changing
                    // selected effects or rewriting an existing queue journal.
                    CameraDiagnostics.shared.record("single_video_save_plan", fields: [
                        "mode": recordingMode.rawValue,
                        "single_creator": String(recordingMode == .creator && !recordingUsesMultiCam),
                        "automatic_denoise_copy": String(job.denoise),
                        "voice_isolation": String(job.voiceIsolation),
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
                        throw CaptureError.captureFailed("There is no Dual Aspect recording settings snapshot.")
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
                            "The audio derivatives did not complete: \(audioOutputFailures.keys.sorted().joined(separator: ","))"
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
                    result = try await captureService.stopRecording()
                    backendRecordingStopped = true
                    if let sourceURL = result.fileURL { stagingFiles.insert(sourceURL) }
                    if !prioritizeDurableSave,
                       recordingMode != .timeLapse,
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
                                        "There is no Dual Aspect recording settings snapshot."
                                    )
                                }
                                let staged = try await stageSingleVideoForDeferredSave(sourceURL)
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
                                let staged = try await stageSingleVideoForDeferredSave(sourceURL)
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
                                throw CaptureError.captureFailed("There is no Dual Aspect recording settings snapshot.")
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
                                let stagedDerivative = try await stageSingleVideoForDeferredSave(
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
                    result = result.replacing(
                        fileURL: .some(primary),
                        pairedVideoURL: .some(paired),
                        metadata: result.metadata.merging(["audioSources": plan.take.tracks.map { $0.role.rawValue }.joined(separator: ",")]) { _, new in new }
                    )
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
                            throw CaptureError.captureFailed("The soak capture staging could not be removed.")
                        }
                    }
                    if removed {
                        result = captureResultWithoutLocalMedia(result)
                    }
                }
                if requestedReliabilitySoakProfile != nil,
                   soakFields["result"] != "pass" {
                    throw CaptureError.captureFailed("There is no soak media readback completion value.")
                }
                recentResult = result
                if !prioritizeDurableSave { scheduleRecentVideoThumbnail(for: result) }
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
                guard let self else { return }
                // UXOPT03: 틱을 세지 않고 시계를 읽는다. 틱이 유실되어도 표시가 뒤처지지 않는다.
                recordingDuration = recordingElapsedClock.elapsed(at: ProcessInfo.processInfo.systemUptime)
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
                        displayLines: fileLines + ["This recording was generated synthetically."]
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
            throw CaptureError.saveFailed("The ShotGuide MultiCam album could not be created.")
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

    /// TFIX1026A: one place that answers "does this still bake pixels?", so the
    /// shutter, the photo-during-recording path and the session a recording is
    /// configured with all agree. Apple's deferred delivery replaces the capture
    /// with the system's own render, so a baking capture must not use it — the
    /// 24MP raster is the only one inside that pixel window, which is why only
    /// one resolution came back ungraded.
    private func photoBakesEffects(
        lut: CameraLUTItem?,
        regionalHasEffect: Bool,
        softwareApertureFNumber: Double?,
        portraitRenderingRequired: Bool,
        settings: ShotGuideCaptureSettings
    ) -> Bool {
        let portraitRatio = Double(
            CameraCaptureService.portraitTargetLongShortRatio(settings.photoResolution)
        )
        return StillPhotoBakedEffectPolicy.requiresBakedEffects(.init(
            hasCreativeLUT: lut != nil,
            regionalLUTHasEffect: regionalHasEffect,
            softwareApertureActive: softwareApertureFNumber != nil,
            portraitRenderingRequired: portraitRenderingRequired,
            usesProcessedPhoto: settings.photoCodec != .raw,
            cropsPhotoAspect: settings.mode == .photo
                && settings.photoAspectRatio != .fourByThree,
            portraitCropsAspect: settings.mode == .portrait
                && StillPhotoBakedEffectPolicy.portraitCropsAspect(longShortRatio: portraitRatio),
            horizonLockEnabled: settings.horizonLockMode.isEnabled && settings.mode.isPhotoMode
        ))
    }

    private func captureMetadataSnapshot(
        capturedAt: Date = Date(),
        mediaFields: [String: String] = [:]
    ) -> CaptureMetadataSnapshot {
        let commonFields = [
            "mode": settings.mode.rawValue,
            // FILENAME1031: lets the saved-photo name say the still was levelled.
            "horizon": settings.horizonLockMode.isEnabled && settings.photoCodec != .raw ? "1" : "0",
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

    /// REVTOP1027: a 4K take can be several GB, and `copyItem` of it on the main actor stalls
    /// the UI long enough for the watchdog. The file work runs off main; callers await it.
    private func stageSingleVideoForDeferredSave(
        _ sourceURL: URL,
        moveSource: Bool = false
    ) async throws -> (url: URL, directory: URL) {
        let root = try dualCaptureStagingRoot()
        return try await Task.detached(priority: .userInitiated) {
            let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let stableURL = directory.appendingPathComponent(sourceURL.lastPathComponent)
            if moveSource {
                try FileManager.default.moveItem(at: sourceURL, to: stableURL)
            } else {
                try FileManager.default.copyItem(at: sourceURL, to: stableURL)
            }
            return (url: stableURL, directory: directory)
        }.value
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
            throw CaptureError.saveFailed("There is no original for Photos saving or audio processing.")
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
            let error = CaptureError.saveFailed("There is no Photos permission.")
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
                                "The Photos save result for the media could not be verified."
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
            throw CaptureError.saveFailed("There is no Photos permission.")
        }
        var identifiers: [String] = []
        var mutationError: Error?
        var savedURLs: [URL] = []
        for url in urls { savedURLs.append(await SaveFormatConverter.videoForSaving(url)) }
        defer {
            for (saved, original) in zip(savedURLs, urls) where saved != original {
                try? FileManager.default.removeItem(at: saved)
            }
        }
        try await PHPhotoLibrary.shared().performChanges {
            for url in savedURLs {
                let request = PHAssetCreationRequest.forAsset()
                request.creationDate = metadataSnapshot?.capturedAt
                request.location = metadataSnapshot?.photoLibraryLocation
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = url.lastPathComponent
                options.shouldMoveFile = false
                request.addResource(with: .video, fileURL: url, options: options)
                guard let placeholder = request.placeholderForCreatedAsset else {
                    mutationError = CaptureError.saveFailed("The video asset identifier could not be created.")
                    return
                }
                identifiers.append(placeholder.localIdentifier)
            }
        }
        if let mutationError { throw mutationError }
        let readback = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        guard readback.count == identifiers.count else {
            throw CaptureError.saveFailed("The Photos save result for the video could not be verified.")
        }
        CameraPerformanceProbe.shared.saved(identifiers)
        return identifiers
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
        return result.replacing(
            fileURL: .some(nil),
            pairedVideoURL: .some(nil),
            metadata: metadata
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

    func publishError(_ error: Error) {
        let description = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        CameraDiagnostics.shared.record(error: error, event: "camera_error_presented", fields: [
            "mode": settings.mode.rawValue,
            "position": settings.position.rawValue,
            "access_state": String(describing: accessState)
        ])
        let diagnosticID = String(CameraDiagnostics.shared.sessionIdentifier.prefix(8))
        lastError = "\(description)\nDiagnostic ID: \(diagnosticID)"
    }

    /// NOTICE1030: every short user-facing status (hot device, AirPods, saved, failed, background
    /// work) uses this one top-centre pill: it shows for 2 seconds, then fades out.
    func publishDiagnosticsStatus(_ message: String) {
        diagnosticsExportStatus = message
        statusToken &+= 1
        let token = statusToken
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, statusToken == token else { return }
            diagnosticsExportStatus = nil
        }
    }

    /// Notices raised from outside the controller (the background processor, services) arrive here.
    func startUserNoticeObserver() {
        guard userNoticeObserver == nil else { return }
        userNoticeObserver = NotificationCenter.default.addObserver(
            forName: .cameraUserNotice, object: nil, queue: .main
        ) { [weak self] note in
            guard let message = note.object as? String else { return }
            Task { @MainActor [weak self] in self?.publishDiagnosticsStatus(message) }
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
                    let fields = [
                        "session": self?.sessionName(for: notification.object) ?? "unknown",
                        "reason": reason,
                        "is_current": String(isCurrent)
                    ]
                    // REVTOP1027: the session state is read off main and logged when it arrives,
                    // so the finalize/cancel below never waits behind a session restart.
                    Self.recordSessionNotification(
                        "capture_session_interrupted",
                        fields: fields,
                        session: notification.object as? AVCaptureSession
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
                    let fields = [
                        "session": self.sessionName(for: notification.object),
                        "finalization_in_flight": String(self.recordingFinalizeTask != nil)
                    ]
                    Self.recordSessionNotification(
                        "capture_session_interruption_ended",
                        fields: fields,
                        session: notification.object as? AVCaptureSession
                    )
                    self.stopStrayCaptureSession(notification.object, trigger: "interruption_ended")
                    guard self.isLifecycleActive else { return }
                    if self.recordingFinalizeTask != nil {
                        self.interruptionRecoveryPending = true
                        CameraDiagnostics.shared.record(
                            "capture_session_interruption_recovery_deferred",
                            fields: ["reason": "recording_finalization"]
                        )
                        return
                    }
                    // FIX26-1028 (#26): a start that gave up while the session was interrupted
                    // (`camera_start_retry_exhausted reason=session_interrupted`) left "Camera did
                    // not start" with a Retry button on screen even though the interruption that
                    // caused it has just ended. Retry on the user's behalf.
                    if case .failed(let reason) = self.startStatus, reason == .sessionInterrupted {
                        CameraDiagnostics.shared.record("camera_start_retry_after_interruption", fields: [
                            "mode": self.settings.mode.rawValue
                        ])
                        self.retryCameraStart()
                        return
                    }
                    self.resumePreview()
                }
            },
            notifications.addObserver(
                forName: AVCaptureSession.didStartRunningNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                Task { @MainActor [weak self] in
                    self?.stopStrayCaptureSession(notification.object, trigger: "did_start_running")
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
        if health.thermalState != lastThermalNoticeState {
            let previous = lastThermalNoticeState
            lastThermalNoticeState = health.thermalState
            switch health.thermalState {
            case "serious": publishDiagnosticsStatus("Device is hot. Performance may be reduced.")
            case "nominal" where previous == "serious" || previous == "critical":
                publishDiagnosticsStatus("Device has cooled down")
            default: break
            }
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

    /// FIX26-1028 ("Camera did not start"): diagnostics on iPhone 18 Pro Max showed an
    /// untracked session of this app ("unknown": a retired graph) resuming when an interruption
    /// ended and holding the camera. The current session was then interrupted with reason 3
    /// (video device in use by another client), its start timed out, the retry built yet another
    /// session, and the cycle ran until "Camera did not start" / AVError -11800 (-12780).
    /// No untracked session may run: stop it as soon as it starts or resumes. Dual Aspect owns a
    /// session this controller does not name, so it is left alone while that graph is active.
    private func stopStrayCaptureSession(_ object: Any?, trigger: String) {
        guard let session = object as? AVCaptureSession,
              sessionName(for: session) == "unknown",
              activeCaptureGraph != .dualAspect else { return }
        nonisolated(unsafe) let stray = session
        Task { @MainActor [weak self] in
            // Let a graph hand-over finish naming its new session before judging it stray.
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, self.sessionName(for: stray) == "unknown",
                  self.activeCaptureGraph != .dualAspect, !self.isModeTransitioning else { return }
            // A wedged session can block on its own lock; never touch it on the main actor.
            DispatchQueue.global(qos: .userInitiated).async {
                let inputs = stray.inputs.compactMap { ($0 as? AVCaptureDeviceInput)?.device.deviceType.rawValue }
                let wasRunning = stray.isRunning
                if wasRunning || stray.isInterrupted { stray.stopRunning() }
                CameraDiagnostics.shared.record("stray_capture_session_stopped", fields: [
                    "trigger": trigger,
                    "was_running": String(wasRunning),
                    "inputs": inputs.isEmpty ? "none" : inputs.joined(separator: ","),
                    "family": stray is AVCaptureMultiCamSession ? "multi" : "single"
                ])
            }
        }
    }

    private func sessionName(for object: Any?) -> String {
        if let session = object as? AVCaptureSession {
            if session === multiPhotoCaptureService.session { return "multi_photo" }
            if session === dualPreviewSession { return "multicam" }
            if session === previewSession { return "single" }
            if CaptureEngineV2Host.shared.engine.owns(session) { return "engine_v2" }  // ENGV2HOOK01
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
        if settings.mode == .multiPhoto || settings.mode == .creator { return [:] }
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

    /// ACTFMT1027: the video aspect is chosen from the Aspect Ratio row stills already use.
    /// Choosing it also moves to the largest raster that has that aspect natively, so 16:9
    /// records 16:9 sensor pixels instead of a crop of the 4:3 raster.
    func setVideoAspectRatio(_ aspect: CameraAspectRatio) {
        guard settings.mode == .video, !settings.usesMultiCamSession, !isRecording, !isBusy,
              !isModeTransitioning, recordingStartTask == nil, recordingFinalizeTask == nil else { return }
        var updated = settings
        updated.aspectRatio = aspect
        if let deviceID = capability.activeVideoDeviceID {
            let pixels: (CameraFormat) -> Int64 = { Int64($0.width) * Int64($0.height) }
            let native = capability.formats.filter {
                $0.deviceID == deviceID && $0.maximumFrameRate.isFinite && $0.maximumFrameRate > 0
                    && $0.supportsStandardVideoColor(hdrEnabled: updated.hdrEnabled)
                    && VideoCombinationFormatPolicy.isNativeAspect(width: $0.width, height: $0.height, aspect: aspect)
            }
            if let best = native.max(by: {
                pixels($0) == pixels($1) ? $0.maximumFrameRate < $1.maximumFrameRate : pixels($0) < pixels($1)
            }) {
                updated.videoResolution = CaptureVideoResolution(width: best.width, height: best.height)
                if updated.frameRate <= 0 || updated.frameRate > best.maximumFrameRate {
                    updated.frameRate = best.maximumFrameRate
                }
            }
        }
        Self.saveVideoAspectRatio(aspect)
        CameraDiagnostics.shared.record("video_aspect_ratio_selected", fields: [
            "aspect": aspect.rawValue,
            "resolution": updated.videoResolution.rawValue,
            "frame_rate": String(updated.frameRate)
        ])
        applySettings(updated)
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
        // FIX26-1028 (#12, #18): Multi Photo and Creator have no rotation menu; a value saved
        // earlier in another mode must not keep steering them.
        guard settings.mode != .multiPhoto, settings.mode != .creator else { return .automatic }
        return sensorRotations[role] ?? .automatic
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

    func dualPaneRotation(for pane: MultiCamPreviewPane) -> CameraSensorRotation {
        guard settings.mode != .creator else { return .automatic }
        return dualPaneRotations[pane] ?? sensorRotation(for: dualSensorRole(for: pane))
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

    func sensorRole(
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

    private func restoreModeProfileExtras(_ profile: CameraModeSettingsProfile, keepsLUT: Bool = false) {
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
        // TOPSHR1031: on a mode switch the LUT (a top-bar choice) stays as it is.
        if !keepsLUT {
            selectedLUTIdentifier = profile.lutIdentifier
            lutIntensity = profile.lutIntensity
        }
        if let data = try? JSONEncoder().encode(profile.regionalLUT) {
            UserDefaults.standard.set(data, forKey: "camera.lut.regions.\(profile.settings.mode.rawValue)")
        }
    }


    private func highestResolutionFormat(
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


#if targetEnvironment(simulator)
    private static func simulatorAudioLevelMeterSnapshots(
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





extension Notification.Name {
    /// NOTICE1030: object is the message string; `CameraCaptureController` shows it in the top pill.
    static let cameraUserNotice = Notification.Name("shotguide.camera.userNotice")
}

enum CameraUserNotice {
    static func post(_ message: String) {
        NotificationCenter.default.post(name: .cameraUserNotice, object: message)
    }
}
