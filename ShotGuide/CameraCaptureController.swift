import CameraHardwareKit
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
import CameraLUTRender
import CameraMediaProcessing
import CameraPreviewKit
import CameraSessionRuntime
import SingleCameraModeRuntime
import StillModes
import enum CameraCore.CameraMode
import enum CameraCore.HorizonLockMode
import enum CameraCore.HorizonFixedCropAngle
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

/// Main-actor presentation model around the actor-isolated capture service.
/// Guide layers live only in SwiftUI and never enter this media pipeline.
@MainActor
@Observable
final class CameraCaptureController {

    let sensorDriver = CameraSensorDriver(bufferLimit: 6)
    let levelMonitor = CameraLevelMonitor()
    let previewCoordinateConverter = CameraPreviewCoordinateConverter()

    /// The session is exposed only for the hardware-backed preview layer.
    /// Session mutations remain serialized inside `CameraCaptureService`.
    var previewSession: AVCaptureSession { captureService.previewSessionIdentity }

    var dualPreviewSession: AVCaptureMultiCamSession { multiCamService.session }
    var dualPreviewService: MultiCamCaptureService { multiCamService }
    // APRAUT1007: bridge existing graph owners to the isolated aperture display.
    // TORCHDA1109: last successful torch reassert, so two relights of the same graph inside a second
    // (bind relight + 700 ms settle) leave one `torch_reasserted` line. Both calls still run; they are idempotent.
    @ObservationIgnored var lastTorchReassert: (graph: ActiveCaptureGraph, uptime: TimeInterval)?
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

    var accessState: CameraAccessState = .checking
    /// UXSTA1024K: shown on the camera surface while a start failure is being retried or has
    /// exhausted its budget. `idle` means there is nothing to say.
    var startStatus: CameraStartStatus = .idle
    /// True while the full-screen start-failure surface is showing. A modal alert must not be
    /// layered on top of it: the alert repeats the same sentence and makes its Retry button
    /// unreachable (XCUITest reported `Computed hit point {-1, -1}` because of the alert).
    var isStartFailureSurfaced: Bool {
        if case .failed = startStatus { return true }
        return false
    }
    /// REPRIV2-1112: request instant, failure-window start and retry budget of the current start.
    @ObservationIgnored var startAttemptClock = CameraStartAttemptClock()
    /// UXSTA1024K test hook: `-ShotGuideUITestCameraStartFailureSeconds <n>` keeps start attempts
    /// failing with `cameraUnavailable` for n seconds, including the Photo fallback, so the retry
    /// window, the banner and the retry button can be measured on a real device without trying to
    /// steal the camera from another app.
    @ObservationIgnored var forcedStartFailureHook = ForcedStartFailureHookState()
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
    var isModeTransitioning = false {
        didSet {
            scheduleDeferredCameraControlIfReady()
            // PHOTO48FIRST1126: the new session was built with whatever the last shot or take left.
            if oldValue, !isModeTransitioning { syncPhotoBakesEffects() }
        }
    }
    var capability = CaptureCapability.unavailable {
        // UIFMT1020C: survey the real sensors once (and again only after a device / iOS change).
        didSet {
            SensorCatalogStore.shared.surveyIfNeeded(capability)
            moveNaturalToWideIfLensLacksBayer()
        }
    }
    @ObservationIgnored let modePreferencesCoordinator = CameraModePreferencesCoordinator()
    var restoringModePreferences = false
    var pendingModeProfile: CameraModeSettingsProfile?
    var modePreferencesEnabled: Bool {
        !isCameraUIOnly
            && Self.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments)
            && !(LaunchArguments.hasAnyUITestArgument || LaunchArguments.has(.cameraDemo))
    }

    var settings: ShotGuideCaptureSettings {
        didSet {
            SaveFormatConverter.update(from: settings)
            if settings.ultraWideDistortionCorrectionEnabled != oldValue.ultraWideDistortionCorrectionEnabled {
                let enabled = settings.ultraWideDistortionCorrectionEnabled
                UltraWideGeometricCorrection.store(enabled)
                // The kept wide/ultra-wide reading belongs to one state; a live one replaces this within a second.
                multiPhotoDeviceLens = Self.loadStoredMultiPhotoDeviceLens(ultraWideCorrectionEnabled: enabled)
                // PAIDQA1120: the device is not touched here. Changing the correction on a running
                // session left the photo output configured for the other state ("Cannot Record");
                // `applyValidatedSettings` rebuilds the graph, which applies the stored value.
                CameraDiagnostics.shared.record("ultrawide_geometric_correction_requested", fields: [
                    "enabled": String(enabled)
                ])
            }
        }
    }
    var isRecording = false {
        didSet {
            // REVIEW1117-UI: a mode or settings change parked during the record countdown belongs to the
            // idle camera; it must not show in the mode rail during the take or fire after Stop.
            if isRecording { deferredCameraControl = nil }
            updateIdleTimer()
            CameraProcessingActivity.shared.setRecording(isRecording || recordingStartTask != nil, owner: ObjectIdentifier(self))
            scheduleDeferredCameraControlIfReady()
        }
    }
    var isRecordingPaused = false
    /// PAUSE1126: a second tap before the first change lands asked for the same change again and showed an error.
    @ObservationIgnored var recordingPauseChangeInFlight = false
    var isQuickTake = false
    /// REMAIN1120 B3: the running camera session was interrupted (a call, another app) and has not resumed.
    var isSessionInterrupted = false
    var recordingDuration: TimeInterval = 0
    /// UXOPT03: 표시 시간은 틱 누적이 아니라 시계에서 계산한다.
    /// 타이머 주기는 표시 갱신 주기일 뿐이며, 틱이 유실되어도 값이 뒤처지지 않는다.
    var recordingElapsedClock = RecordingElapsedClock()
    var isBusy = false {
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
    var countdown: Int?
    var resourceHealth = CameraResourceHealth.unavailable
    var resourceHistory: [CameraResourceHistorySample] = []
    var recentThumbnail: UIImage?
    var recentResult: CaptureResult? {
        didSet {
            // RELFIX1126: the album reads the saved asset, so the full capture payload (5–12 MB) is not
            // held until the next shot. Readback runs keep it to report the original's size.
            if recentResult?.photoPayload != nil, !captureReliabilityReadbackRequested {
                recentResult?.photoPayload = nil
            }
        }
    }
    /// PHSAVE1025: how many Photos transactions are still outstanding. The
    /// shutter is free while this is non-zero — that is the point of the
    /// decoupling, so the UI must be able to say "saving" without claiming the
    /// photo is lost.
    var pendingPhotoSaveCount = 0
    var lastPhotoSaveFailed = false
    var pendingReadbackRefresh = false
    var sensorRAWReview: SensorRAWReview?
    var portraitDepthReview: PortraitDepthReview?
    var screenRecordingRecovery: MultiCameraScreenRecovery?
    var presentsScreenRecordingRecovery = false
    var lastError: String?

    var thermalWarningMessage: String?
    /// FINISH1105: the take the app is asking about.
    var takeFinishPrompt: UUID?
    /// FINISH1105: a take is finishing; capture stays off and the camera is released.
    var isFinishingTake = false
    var takeFinishProgress: Double?
    var diagnosticsExportStatus: String?
    /// REPRIV2-1112: status-pill token, external notice observer, last announced heat and AirPods route.
    @ObservationIgnored var userNotices = CameraUserNoticeLedger()
    @ObservationIgnored var sharedSoftwareApertureEnabled = false
    /// REPRIV2-1112: the interval loop's task and its shutter bypass flag.
    @ObservationIgnored var photoIntervalLoop = PhotoIntervalLoopState()
    var isPhotoIntervalRunning = false {
        didSet { updateIdleTimer() }
    }
    /// INTRING1123: when the running interval began. The loop shoots on this grid and the shutter ring
    /// is drawn from it, so every shot lands where the ring is back at 12 o'clock.
    var photoIntervalStartedUptime: TimeInterval?

    /// PAIDQA1120: Auto-Lock sent the app to the background in the middle of an unattended take or
    /// interval run, which stopped it. The screen stays awake only while one of them is running.
    func updateIdleTimer() {
        let keepAwake = isRecording || isPhotoIntervalRunning
        guard UIApplication.shared.isIdleTimerDisabled != keepAwake else { return }
        UIApplication.shared.isIdleTimerDisabled = keepAwake
        CameraDiagnostics.shared.record("idle_timer_changed", fields: ["keeps_awake": String(keepAwake)])
    }
    private(set) var locationTaggingStatus = "Location tag off"
    var rideLocation: RideLocationSnapshot?
    var rideTrack: [RideCoordinate] = []
    var rideTelemetry: RideTelemetryState?
    private(set) var rideLocationAuthorization: CLAuthorizationStatus = .notDetermined
    /// Automatic enhancements are no longer a user-facing choice, so every
    /// write is normalized: a device that persisted `false` while the toggles
    /// still existed gets the current default instead of staying degraded.
    var processingOptions = CameraProcessingOptions() {
        didSet { processingOptions.applyAutomaticDefaults() }
    }
    var qualityLabEnabled = false
    var availableLUTs: [CameraLUTItem] = []
    var selectedLUTRegion: LUTEditingTarget = .background
    var regionalLUTRevision = 0
    var recordingRegionalLUTSnapshot: RegionLUTSnapshot?
    // PERF1011A1: acceptance LUT changes stay local to this controller and mode.
    private var transientRegionalLUTPreferences: [CameraMode: RegionalLUTPreference] = [:]

    /// LUTPIPE1031 (user: "비디오에 적용된 파이프라인 적용"): Photo uses Video's whole-frame LUT (same selection,
    /// same preview renderer), so one LUT looks the same in both.
    /// LUTNOREG1101 (user): Cinematic's person/background split is gone too; every mode uses the whole-frame LUT.
    /// The regional paths stay only so jobs saved before this change can still finish.
    var supportsRegionalLUT: Bool { false }

    var lutEditingTarget: LUTEditingTarget {
        guard supportsRegionalLUT, regionalLUTPreference.usesRegions else { return .all }
        return selectedLUTRegion == .all ? .background : selectedLUTRegion
    }

    var regionalLUTPreference: RegionalLUTPreference {
        get {
            if let value = transientRegionalLUTPreferences[settings.mode] {
                return value
            }
            if let data = UserDefaults.standard.data(forKey: "camera.lut.regions.\(settings.mode.rawValue)"),
               var value = try? JSONDecoder().decode(RegionalLUTPreference.self, from: data) {
                // LUTMERGE1103: a merged look's saved region gets the look it became.
                value.personIdentifier = CameraLUTPresets.currentIdentifier(value.personIdentifier)
                value.backgroundIdentifier = CameraLUTPresets.currentIdentifier(value.backgroundIdentifier)
                value.allIdentifier = CameraLUTPresets.currentIdentifier(value.allIdentifier)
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

    /// ACTEXCL1101: whether a colour look is in effect (single or regional).
    var lutIsActive: Bool { selectedLUTRequiresPreviewFrames }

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
    var lutPreviewRendererFailed = false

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
    var multiCameraLayout: MultiCameraLayout = .pictureInPicture {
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
    var dualPreviewGeneration = 0
    var dualPreviewCaptureGeneration: CaptureGeneration?
    var multiCamPreviewAttachAllowed = true
    /// Bumped when an async rotation application lands in the capture services
    /// so the camera screen re-reads rotation-dependent layout (was
    /// objectWillChange.send() before the @Observable migration).
    var orientationApplicationRevision = 0
    var singlePreviewGeneration = 0
    var availableDualVideoOptions: [DualCaptureVideoOption] = []
    var availableDualFrontVideoOptions: [DualCaptureVideoOption] = []
    var availableDualBackVideoOptions: [DualCaptureVideoOption] = []
    var availableDualBackCameraIDs: Set<String> = []
    var appliedDualVideoConfiguration: DualCaptureAppliedVideoConfiguration?
    var cameraOrientationState = CameraOrientationState(
        interfaceOrientation: .portrait,
        epoch: 0,
        isLocked: false
    )
    var physicalDeviceOrientation = CameraPhysicalOrientation.portrait
    var videoRotationAngle: CGFloat = 90
    var orientationLock: CameraOrientationLock =
        CameraOrientationLock(
            rawValue: UserDefaults.standard.string(forKey: "camera.orientation.lock") ?? ""
        ) ?? .automatic {
        didSet {
            UserDefaults.standard.set(orientationLock.rawValue, forKey: "camera.orientation.lock")
            updateVideoRotation()
        }
    }
    var sensorRotations: [MultiCameraRole: CameraSensorRotation] =
        CameraCaptureController.loadSensorRotations()
    var multiPhotoResolutions: [MultiCameraRole: CapturePhotoResolution] =
        CameraCaptureController.loadMultiPhotoResolutions()
    var multiPhotoSupportedResolutions: [MultiCameraRole: [CapturePhotoResolution]] = [:]
    /// FOCMNU2801: per-frame subject boxes live in their own store so ~30 Hz
    /// updates redraw only the subject overlay, not the whole camera screen
    /// (which rebuilt the top-bar Menus mid-tap and dropped selections).
    let cinematicSubjectStore = CinematicSubjectStore()
    /// QRLIVE1018A: QR codes currently visible in the photo-mode preview.
    private(set) var liveQRCodes: [PhotoQRCodePayload] = []
    /// CALIB1101 (user): the token from a BOKKI Chart QR code seen in the preview; the camera
    /// screen opens calibration and connects to that Checker, then clears it.
    var calibrationQRToken: String?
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
    // WIDEBIG1112: Multi Photo "Merge" choice; Off by default.
    var multiPhotoMergeMode: MultiPhotoMergeMode =
        (MultiPhotoMergeMode.isOffered
            ? MultiPhotoMergeMode(rawValue: UserDefaults.standard.string(forKey: "camera.multiPhoto.mergeMode") ?? "")
            : nil) ?? .off {
        didSet {
            guard Self.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) else { return }
            UserDefaults.standard.set(multiPhotoMergeMode.rawValue, forKey: "camera.multiPhoto.mergeMode")
        }
    }
    // MERGEADJ1113: the user's own lens alignment for Merge (preview and saved photo). A JSON string under
    // the same key as a launch argument sets it for a probe run.
    var multiPhotoMergeAdjustment: MultiPhotoMergeAdjustment = loadMultiPhotoMergeAdjustment() {
        didSet {
            guard multiPhotoMergeAdjustment != oldValue,
                  Self.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) else { return }
            UserDefaults.standard.set(
                multiPhotoMergeAdjustment.jsonString, forKey: MultiPhotoMergeAdjustment.defaultsKey
            )
        }
    }
    // DEVCAL1113: this phone's own lens values for Merge (size ratio, centre offset): the reading of the
    // running preview, or the last one stored until the first frame arrives. The preview and the merge
    // request both read this one value.
    var multiPhotoDeviceLens: MultiPhotoDeviceLensBase? = loadStoredMultiPhotoDeviceLens()
    /// The reading last logged (and stored) this session.
    @ObservationIgnored var multiPhotoDeviceLensLastRecorded: DeviceLensDefaults?
    /// MERGEADJ1113: the adjust panel is open over the merge preview.
    var isMultiPhotoMergeAdjusting = LaunchArguments.has(.uiTestMergeAdjustPanel)
    // GLOW1114: the "Light" setting for saved photos (Off / Glow / Starlight, each with its own values).
    // `-camera.photo.light.*` launch arguments set it for a run, like the other `camera.*` values.
    var photoLightEffect: CameraLightEffectSettings = loadPhotoLightEffect() {
        didSet {
            guard photoLightEffect != oldValue,
                  Self.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) else { return }
            photoLightEffect.save(to: .standard)
        }
    }
    // CINEMA1122: the cinema techniques for saved photos (Pro-Mist, halation, anamorphic, print, split diopter, and the
    // time effects that only a take can draw). One JSON value; `-camera.photo.cinema <json>` or
    // `-camera.photo.cinema.preset neoNoir` set it for a run.
    var photoCinema: CameraCinemaStack = loadPhotoCinema() {
        didSet {
            guard photoCinema != oldValue,
                  Self.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) else { return }
            Self.savePhotoCinema(photoCinema)
        }
    }
    /// GLOW1114: the Light panel is open inside the look picker.
    var isLightPanelOpen = LaunchArguments.has(.uiTestLightPanel)
    /// GLOW1114: the panel's still with the effect drawn; nil while the frame is being grabbed.
    var lightPanelStill: UIImage?
    /// GLOW1114: true while the panel waits for one preview frame from a preview that normally sends none.
    var lightPanelRequestsPreviewFrame = false
    @ObservationIgnored var lightPanelSource: CameraLightPanelSource?
    @ObservationIgnored var lightPanelGrabTask: Task<Void, Never>?
    @ObservationIgnored var lightPanelRendering = false
    @ObservationIgnored var lightPanelRenderRevision = 0
    @ObservationIgnored var multiPhotoMergeAdjustLogTask: Task<Void, Never>?
    var multiPhotoPlan: MultiPhotoCapturePlan?
    var multiPhotoPreviewPlan: MultiPhotoPreviewPlan?
    var multiPhotoPreparedResolutions: [MultiCameraRole: CGSize] = [:]
    var multiPhotoAppliedResolutions: [MultiCameraRole: CGSize] = [:]
    var multiPhotoThumbnails: [MultiCameraRole: UIImage] = [:]
    var multiPhotoCompositionPreviewImage: UIImage? = nil
    var multiPhotoCompositionPreviewState = "disabled"
    var multiPhotoAppliedPhotoDimensions: [MultiCameraRole: MultiPhotoDimensions] = [:]
    var multiPhotoPreviewGeneration = 0
    /// MERGEPV1113: preview restores running now; the Merge choice waits for them, because the capture
    /// service refuses a second preview preparation while one is under way.
    @ObservationIgnored var multiPhotoPreviewRestoresInFlight = 0
    var multiPhotoProgress: MultiPhotoWorkProgress?
    var selectedMultiPhotoRoles: Set<MultiCameraRole> = [
        .backUltraWide,
        .backWide,
        .backTelephoto
    ]
    var multiPhotoFocusStates: [MultiCameraRole: MultiPhotoFocusState] = [:]
    var multiPhotoCaptureReadbackValue = "state=idle"
    var multiPhotoHorizonAngleReadbackValue = "state=idle"
    var multiPhotoTransitionReadbackValue = "state=idle"
    var modeVideoFormatMemory: [String: CameraModeVideoFormatMemory] = [:]
    var needsInitialVideoDefaults = true
    var horizonUnlockedVideoFormat: (resolution: CaptureVideoResolution, frameRate: Double)?
    var sensorRegistryReadbackValue = "state=uninitialized"
    var sensorBufferPoolReadbackValue = "state=unprepared"
    var microphoneReadiness = MicrophoneReadinessReport.unavailable
    var dualHighCostPreviewEnabled = true
    var activeCaptureGraph: ActiveCaptureGraph = .none
    var recoveryModeAvailable: CameraMode?
    var audioWaveforms: [AudioWaveformSnapshot] = []
    @ObservationIgnored var audioWaveformCardsUptime = 0.0

    var displayedAudioWaveforms: [AudioWaveformSnapshot] {
        // MICWGT2901: every input feeding the take gets its own card: the iPhone
        // track (live only while the dual-route take runs) and AirPods.
        return audioWaveforms + [iPhoneTrackMicrophone, airPodsMicrophone].compactMap { $0 }
    }

    /// AIRWGT2801: left-docked AirPods microphone card, shown while a Bluetooth
    /// microphone is connected. Level is live only during a take (the AirPods
    /// track recorder owns the Bluetooth input); otherwise it reads "Ready".
    var airPodsMicrophone: AudioWaveformSnapshot?
    @ObservationIgnored var airPodsRouteObserver: NSObjectProtocol?
    @ObservationIgnored var airPodsStartInProgress = false
    // ACTMODE1024: heat debounce for the Action stabilization rung, with its observer and timer.
    @ObservationIgnored var stabilizationThermalWatch = StabilizationThermalWatch()
    var airPodsLevelSequence: UInt64 = 0
    /// MICWGT2901: iPhone built-in input of the dual-route AirPods take.
    var iPhoneTrackMicrophone: AudioWaveformSnapshot?
    var iPhoneTrackLevelSequence: UInt64 = 0

    var reliabilitySoakFinalResultValue = "pending"
    var reliabilitySoakWaveformValue = "pending"
    var captureReliabilityReadbackValue = "state=idle"

    /// SESRACE925 session-churn stress readback (opt-in device UI test only).
    /// Format: state=<running|done>;iterations=<n>;modeSwitches=<n>;flips=<n>;quarantine=<n>;alive=<true>
    var sessionChurnReadbackValue = "state=idle;iterations=0;modeRequests=0;flips=0;quarantine=0;alive=true"
    var sessionChurnTask: Task<Void, Never>?
    var performanceReadbackValue = "state=idle"
    var performanceTask: Task<Void, Never>?

    var audioWaveformInputReadiness: AudioWaveformInputReadiness {
        if !audioWaveforms.isEmpty { return .live }
        return microphoneReadiness.overallReadiness == .ready ? .routePrepared : .preparing
    }

    // AWSTAT1029: the waveform widget's displayed state, in the log. Transitions are recorded as
    // `audio_waveform_widget_state`; a widget still waiting a few seconds after the camera is
    // ready records `audio_waveform_no_samples` once, with the audio pipeline facts.
    var lastLoggedAudioWaveformWidgetState: String?
    var audioWaveformNoSampleCheck: Task<Void, Never>?

    var audioWaveformWidgetDisplayState: String {
        switch audioWaveformInputReadiness {
        case .live: "live:\(audioWaveforms.count)"
        case .routePrepared: "waiting_for_signal"
        case .preparing: "preparing"
        }
    }

    @ObservationIgnored lazy var captureService = CameraCaptureService(
        previewOrientationDriver: sensorDriver,
        portraitLockedPreviewCanvas: AppOrientationGate.fixesPortraitCanvas
    )
    let multiCamService = MultiCamCaptureService()
    let dualAspectLensService = DualAspectLensCaptureService()
    let captureSessionCoordinator = CaptureSessionCoordinator()
    let multiPhotoCaptureService: MultiPhotoCaptureService = {
        let service = MultiPhotoCaptureService()
        service.photoSubmissionGuard = { submit in
            var caught: NSError?
            if SGRunCatchingObjCException({ submit() }, &caught) { return nil }
            return caught ?? CaptureError.captureFailed("The photo request was rejected.")
        }
        return service
    }()
    let frameProcessor = CameraFrameProcessor()
    let rawBurstMerger = FocusStackMerger()
    let burstMerger = CameraBurstMerger()
    let qualityLab = CameraQualityLab()
    let dualAspectProcessor = DualAspectVideoProcessor()
    let pipVideoProcessor = DualCapturePiPVideoProcessor()
    let denoisedVideoProcessor = CameraDenoisedVideoProcessor()
    let lutLibrary = CameraLUTLibrary()
    let lutVideoProcessor = CameraLUTVideoProcessor()
    let rideHUDVideoProcessor = RideHUDVideoProcessor()
    let audioCompanionMovieProcessor = AudioCompanionMovieProcessor()
    let photoLibrarySync = RecentPhotoLibrarySync()
    let audioWaveformMeter = AudioWaveformMeter()
    let locationService = CameraLocationService()
    // RFC0161006: generation and startup/shutdown tasks share one lifecycle owner.
    @ObservationIgnored let lifecycleTasks = CaptureLifecycleTaskCoordinator()
    @ObservationIgnored var startupTask: Task<Void, Never>? {
        get { lifecycleTasks.pendingStartupTask }
        set { lifecycleTasks.installStartup(newValue) }
    }
    var horizonLockPreflightTask: Task<Void, Never>?
    @ObservationIgnored var horizonLockRuntimeRecoveryTask: Task<Void, Never>?
    var horizonLockPreflightGeneration: UInt64 = 0
    var shutdownTask: Task<Void, Never>? {
        get { lifecycleTasks.shutdownTask }
        set { lifecycleTasks.shutdownTask = newValue }
    }
    // RFC0141006: one task/generation owner for photo, multi-photo and burst.
    @ObservationIgnored let captureTaskCoordinator = CaptureTaskCoordinator()
    @ObservationIgnored var sensorRAWReviewTask: Task<Void, Never>?
    @ObservationIgnored var multiPhotoProcessingTask: Task<Void, Never>?
    var multiPhotoProcessingTaskIdentity: MultiPhotoProcessingIdentity?
    var activeMultiPhotoProcessingIdentity: MultiPhotoProcessingIdentity?
    var multiPhotoProcessingSequence: UInt64 = 0
    @ObservationIgnored var multiPhotoCompositionPreviewTask: Task<Void, Never>?
    @ObservationIgnored var simulatedApertureTask: Task<Void, Never>?
    var simulatedApertureUpdateGeneration: UInt64 = 0
    @ObservationIgnored var exposureTask: Task<Void, Never>?
    @ObservationIgnored var zoomTask: Task<Void, Never>?
    @ObservationIgnored private var cinematicSubjectTask: Task<Void, Never>?
    @ObservationIgnored var dualResourceMonitorTask: Task<Void, Never>?
    // RFC0151006: keep recording-start identity and pending Task under one owner.
    @ObservationIgnored let recordingStartCoordinator = RecordingStartTaskCoordinator()
    @ObservationIgnored var recordingStartTask: Task<Void, Never>? {
        get { recordingStartCoordinator.pendingTask }
        set {
            recordingStartCoordinator.install(newValue)
            CameraProcessingActivity.shared.setRecording(isRecording || recordingStartTask != nil, owner: ObjectIdentifier(self))
        }
    }
    // RFC0171006: one owner for observed finalization and its background lease.
    @ObservationIgnored let recordingFinalizationCoordinator =
        RecordingFinalizationTaskCoordinator<UIBackgroundTaskIdentifier>(invalidBackgroundTaskIdentifier: .invalid)
    var recordingFinalizeTask: Task<Void, Never>? {
        get { recordingFinalizationCoordinator.pendingTask }
        set {
            recordingFinalizationCoordinator.pendingTask = newValue
            if newValue == nil { showScreenRecordingRecoveryIfReady() }
        }
    }
    // RECSP1015A: phase is observable through the existing task owners.
    var pendingRecordingRestartSource: String?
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
    var recordingWantsPhotoLibrarySave = false
    /// AUDIT1113 (C3): the current take's microphone plan (silent when the microphone is declined).
    @ObservationIgnored var recordingAudioPlan: RecordingAudioPlan?
    var airPodsRecordingStatus: String?
    var completedAirPodsAudioPlan: AirPodsMovieAudioPlan?
    var airPodsOwningGraph: ActiveCaptureGraph = .none
    var interruptionRecoveryPending = false
    var recordingRuntimeRecoveryError: NSError?
    var photoDuringRecordingInFlight = false
    var lastThermalWarningState: String?
    @ObservationIgnored var pendingVideoSaveTask: Task<Void, Never>?
    @ObservationIgnored var recentVideoThumbnailTask: Task<Void, Never>?
    var priorityProcessingTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored var deferredControlTask: Task<Void, Never>?
    @ObservationIgnored var sensorShutdownBackgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    var sensorShutdownBackgroundTaskGeneration: UInt64 = 0
    @ObservationIgnored var recordingTimer: Timer?
    @ObservationIgnored var sessionObservers: [NSObjectProtocol] = []
    private var remoteCoordinator: CameraRemoteCoordinator?
    var isLifecycleActive = false
    @ObservationIgnored var deviceOrientationNotificationsActive = false
    var hasActiveCaptureSession = false
    var lifecycleGeneration: Int {
        get { lifecycleTasks.generation }
        set { lifecycleTasks.generation = newValue }
    }
    var previewFrameDeliveryControlRevision: UInt64 = 0
    var appliedPreviewFrameDeliveryPolicy: PreviewFrameDeliveryPolicySignature?
    var previewFrameDeliveryPolicyRequestedCount: UInt64 = 0
    /// ACTLUT1101: the Action-mode + LUT notice is shown once per time the pair is switched on.
    var actionLUTNoticeShown = false
    var previewFrameDeliveryPolicyAppliedCount: UInt64 = 0
    var previewFrameDeliveryPolicyNoOpCount: UInt64 = 0
    var recordingEpoch: UInt64 = 0
    var latestInterfaceOrientation: CameraInterfaceOrientation?
    var lastValidInterfaceOrientation: CameraInterfaceOrientation = .portrait
    var hasValidPhysicalDeviceOrientation = false
    var appliedPhysicalDeviceOrientation = CameraPhysicalOrientation.portrait
    var orientationEpoch: UInt64 = 0
    private(set) var processedPreviewRaster: CGSize = .zero
    var horizonLockActivationOrientation: CameraInterfaceOrientation?
    var requestedHorizonActivationOrientation: CameraInterfaceOrientation?
    var recordingOrientationState: CameraOrientationState?
    var recordingPhysicalOrientation: CameraPhysicalOrientation?
    var recordingDualAspectRotationSamples: [DualAspectRecordingOrientationSample] = []
    var recordingDualAspectSourceStartPTS: CMTime?
    var recordingDualAspectConfiguration: DualAspectPreviewConfiguration?
    var recordingDualAspectAppliedConfiguration: DualAspectCaptureReadback?
    var recordingDualPreviewConfiguration: MultiCamPreviewConfiguration?
    var recordingCommonEpoch: UInt64?
    var recordingCompositionSession: RecordingCompositionSession?
    @ObservationIgnored let multiCameraScreenRecording = MultiCameraScreenRecording()
    var recordingUsesScreenCapture = false {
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
    var captureOrientationState: CameraOrientationState?
    var pendingRecoverySettings: ShotGuideCaptureSettings?
    var runtimeRecoveryAttempts = 0
    // WHTSCR926B: after normal recovery is exhausted, try once more in a light
    // safe mode (Photo/back) before blanking the surface, so a low-end device
    // that cannot sustain the restored heavy mode (e.g. multiPhoto on A13) shows
    // a working native preview instead of a permanent white screen.
    var hasAttemptedSafeModeFallback = false
    var recoveryHold: CameraRecoveryHold?   // RECSESS1126
    var isGraphRecoveryInProgress = false
    var hasCompletedInitialCameraCheck = false
    var activeCaptureSignature: CaptureGraphSignature?
    var preparingCaptureGraph: ActiveCaptureGraph?
    var transitionCoordinator = CaptureTransitionCoordinator()
    var lastRideTrackLocation: CLLocation?
    var rideTelemetryReducer = RideTelemetryReducer()
    var recordingRideTelemetryTimeline = RideTelemetryTimeline()
    var isRecordingRideTelemetry = false
    var audioWaveformSeenRoles: Set<String> = []
    var audioWaveformTelemetryStartedUptime = 0.0
    var audioWaveformTelemetrySnapshotCount = 0
    var skipsPhotoSaveForUITesting: Bool {
        LaunchArguments.has(.uiTestSkipPhotoSave)
    }
    var usesRideHUDPreviewFixture: Bool {
        LaunchArguments.has(.uiTestRideHUDPreview)
    }
    enum DeferredCameraControl {
        case mode(CameraMode)
        case layout(MultiCameraLayout)
        case settings(ShotGuideCaptureSettings)
    }
    var dualAspectPresentationTask: Task<Void, Never>?
    var deferredCameraControl: DeferredCameraControl?
    /// VIDPROMPT1122: the Creator layout the next switch into Creator starts on (true = Single Sensor), set
    /// when the prompter is turned on from Video. Nil keeps the layout Creator was last left on.
    var pendingCreatorSingleSensor: Bool?

    var selectedMode: CameraMode {
        switch deferredCameraControl {
        case .mode(let mode): mode
        case .layout(let layout): layout.engineMode
        case .settings(let pending): pending.mode
        case nil: settings.mode
        }
    }
    var recordingLUTSnapshot: CameraLUTSelectionSnapshot?
    var recordingOutputStoragePolicySnapshot: CaptureOutputStoragePolicy?
    var recordingRideHUDStyleSnapshot: RideHUDStyle?
    var recordingRideHUDLayoutSnapshot: RideHUDVideoLayout?
    var recordingRideMeasurementSnapshot: RideMeasurementSystem?
    var recordingRideHUDDerivedOutputSnapshot: RideHUDDerivedOutputPolicy?
    private var latestMultiPhotoPreviewPlanSequence: UInt64 = 0
    var recordingMetadataSnapshot: CaptureMetadataSnapshot?
    struct MultiPhotoPreviewSample: Sendable {
        let data: Data
        let timestampNanoseconds: Int64
        let generation: UInt64
    }
    var latestMultiPhotoCompositionSamples: [MultiCameraRole: MultiPhotoPreviewSample] = [:]
    var latestMultiPhotoCompositionGenerationByRole: [MultiCameraRole: UInt64] = [:]
    var multiPhotoCompositionPreviewSequence: UInt64 = 0
    var lastMultiPhotoCompositionPreviewScheduledUptime: UInt64 = 0
    var multiPhotoCalibrationProfile: MultiPhotoCalibrationProfile?

    struct CameraLUTSelectionSnapshot: Equatable, Sendable {
        let identifier: String
        let intensity: Double
        let item: CameraLUTItem?

        var usesCreativeEffect: Bool { item?.isIdentity == false && intensity.isFinite && intensity > 0 }

        func originalPublicationIntent(hasProcessing: Bool, storagePolicy: CaptureOutputStoragePolicy) -> Bool? {
            CaptureLUTPublicationPolicy.originalPublicationIntent(
                hasNonIdentityLUT: item?.isIdentity == false,
                intensity: intensity, hasProcessing: hasProcessing, storagePolicy: storagePolicy)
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

    var dualAspectIndependentGraphActive: Bool {
        settings.mode == .dualAspect
            && dualAspectPreviewConfiguration.lensConfiguration.usesIndependentLenses
            && activeCaptureGraph == .dualAspect
            && dualAspectLensSupport.isSupported
    }

    var dualAspectConfigurationMutationBlocked: Bool {
        isRecording || recordingStartTask != nil || recordingFinalizeTask != nil
    }

    /// TWOLENS1114 (owner decision 11/14, audit D2): the rear lenses Multi Photo offers on this phone. A phone with
    /// ultra-wide and wide but no telephoto (iPhone 11, 12 to 17, Air, 16e) gets the two it has, so the mode and its
    /// Merge are not hidden. Three lenses, or a list not read yet, give the full list as before.
    var multiPhotoRoles: [MultiCameraRole] { multiPhotoRoles(in: capability) }

    func multiPhotoRoles(in capability: CaptureCapability) -> [MultiCameraRole] {
        let allowed = MultiPhotoProductionResultPolicy.allowedRoles
        let present = allowed.filter(multiPhotoAvailableRoles(in: capability).contains)
        return present.count >= 2 && present.count < allowed.count ? present : allowed
    }

    /// The rear lenses this phone has. `-ShotGuideUITestHideTelephoto` (acceptance builds only) leaves the telephoto
    /// out, to run the two-lens path on a three-lens phone.
    func multiPhotoAvailableRoles(in capability: CaptureCapability) -> Set<MultiCameraRole> {
        var roles = Set(capability.lenses.compactMap { lens -> MultiCameraRole? in
            guard !lens.isVirtualDevice, lens.position == .back else { return nil }
            switch lens.kind {
            case .ultraWide: return .backUltraWide
            case .wide: return .backWide
            case .telephoto: return .backTelephoto
            default: return nil
            }
        })
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestHideTelephoto") { roles.remove(.backTelephoto) }
        #endif
        return roles
    }

    /// MERGEPV1113: the lenses Multi Photo runs right now. While "Merge" is on and the phone has both
    /// lenses, that is wide + ultra-wide only; `selectedMultiPhotoRoles` is left as the user set it and
    /// applies again when Merge is turned off.
    var multiPhotoEffectiveRoles: MultiPhotoEffectiveRoles {
        multiPhotoEffectiveRoles(in: capability)
    }

    func multiPhotoEffectiveRoles(in capability: CaptureCapability) -> MultiPhotoEffectiveRoles {
        let availableRoles = multiPhotoAvailableRoles(in: capability)
        return MultiPhotoMergePreviewPolicy.effectiveRoles(
            mode: multiPhotoMergeMode,
            allowedRoles: multiPhotoRoles(in: capability),
            selectedRoles: selectedMultiPhotoRoles,
            availableRoles: availableRoles
        )
    }

    var multiPhotoCaptureRoles: [MultiCameraRole] { multiPhotoEffectiveRoles.captureRoles }

    /// MERGEPV1113: wide / ultra-wide size ratio for the merge preview; `nil` while the merge preview is off.
    var multiPhotoMergePreviewZoomRatio: Double? {
        guard multiPhotoEffectiveRoles.lockedToMergePair else { return nil }
        // DEVCAL1113: the phone's own reading first; the same value the merge request carries.
        guard let deviceLens = multiPhotoDeviceLens else {
            return WideExtendedCompositionPolicy.zoomRatio(calibration: multiPhotoCalibrationProfile)
        }
        return WideExtendedCompositionPolicy.zoomRatio(
            calibration: (multiPhotoCalibrationProfile ?? .baseline).withDeviceLens(deviceLens)
        )
    }

    /// DEVCAL1113: where the merge preview draws the wide: the user's adjustment, on top of the phone's
    /// own centre offset when `camera.multiPhoto.deviceCentreOffset` is on.
    var multiPhotoMergePreviewPlacementAdjustment: MultiPhotoMergeAdjustment {
        multiPhotoDeviceLens?.placement(adding: multiPhotoMergeAdjustment) ?? multiPhotoMergeAdjustment
    }

    /// The profile the wide + ultra-wide merge runs with.
    var multiPhotoMergeCalibrationProfile: MultiPhotoCalibrationProfile? {
        // DISTTABLE1112: lens values the device delivered since the profile was built.
        var profile = multiPhotoCalibrationProfile.map(multiPhotoCaptureService.applyingLiveLensDistortion(to:))
        // DEVCAL1113: the phone's own lens values travel with the profile as well.
        if let deviceLens = multiPhotoDeviceLens {
            profile = (profile ?? .baseline).withDeviceLens(deviceLens)
        }
        // MERGEADJ1113: the adjustment travels with the profile. A phone without the three-lens profile
        // merges on the baseline one, so the adjustment is put on that; untouched, nothing changes.
        guard !multiPhotoMergeAdjustment.isIdentity else { return profile }
        return (profile ?? .baseline).withMergeAdjustment(multiPhotoMergeAdjustment)
    }

    /// MERGEADJ1113: what the merge preview straightens the ultra-wide feed with: the lens table's values
    /// for this phone's ultra-wide as it is configured now, plus the user's k1 change. `nil` = nothing.
    var multiPhotoMergePreviewUltraWideDistortion: ResolvedLensDistortion? {
        guard multiPhotoEffectiveRoles.lockedToMergePair else { return nil }
        return multiPhotoMergeAdjustment.ultraWideDistortion(
            base: multiPhotoMergeUltraWideTableDistortion,
            photoWidth: multiPhotoResolution(for: .backUltraWide).width,
            photoHeight: multiPhotoResolution(for: .backUltraWide).height
        )
    }

    var multiPhotoMergeUltraWideTableDistortion: ResolvedLensDistortion? {
        multiPhotoCalibrationProfile
            .map(multiPhotoCaptureService.applyingLiveLensDistortion(to:))?
            .lensDistortion(for: .backUltraWide)
    }

    var preferredMultiPhotoCaptureRole: MultiCameraRole?

    var multiPhotoMaximumPhotoPixelCount: Int? {
        settings.photoResolution.pixelCount
    }

    var multiPhotoRequestedPhotoDimensions: MultiPhotoDimensions {
        MultiPhotoDimensions(
            width: settings.photoResolution.width,
            height: settings.photoResolution.height
        )
    }

    var multiPhotoCompositionRequest: MultiPhotoCompositionRequest? {
        // WIDEBIG1112: the wide + ultra-wide merge needs neither the per-device flag nor a measured
        // calibration, so it is decided before the three-lens rules below.
        let wideResolution = multiPhotoResolution(for: .backWide)
        if let merge = WideExtendedCompositionPolicy.request(
            mode: multiPhotoMergeMode,
            selectedRoles: multiPhotoCaptureRoles,
            wideDimensions: MultiPhotoDimensions(width: wideResolution.width, height: wideResolution.height),
            calibration: multiPhotoMergeCalibrationProfile
        ) {
            return merge
        }
        // PAIDQA1120 (owner decision 11/20): with Merge hidden (MERGEOFF1120) the three-lens composite
        // is off too. It still added a fourth photo, or left "Capture Again" in the queue, on phones
        // newer than the iPhone 11 family. It returns with the same switch.
        guard MultiPhotoMergeMode.isOffered else { return nil }
        // MPCOMP1106: no merge where the three shots can never land within 50 ms.
        guard LiveLUTPolicy.composesMultiPhoto, let calibration = multiPhotoCalibrationProfile else { return nil }
        // ONELENS1114 (iPhone 18 Pro Max, only Wide selected): the composite is made from the three rear lenses.
        // With fewer selected it was still asked for, the job stopped as blocked before its stills were finished,
        // and stayed in the queue as "Retrying (0/3)". No composite is asked for then.
        guard Set(multiPhotoCaptureRoles) == DeferredPhotoProcessing.requiredCompositionRoles else { return nil }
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
        let isDemo = LaunchArguments.has(.cameraDemo)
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
            && !(LaunchArguments.hasAnyUITestArgument || LaunchArguments.has(.cameraDemo))
        if restoresModeJSON, let profile = CameraModeSettingsStore.shared.lastProfile {
            // UIMIN1017A: the still aspect is a global preference, so a per-mode
            // profile (which may predate this setting) must not overwrite the value
            // `loadSettings` just read.
            let globalPhotoAspect = loadedSettings.photoAspectRatio
            let globalUltraWideCorrection = loadedSettings.ultraWideDistortionCorrectionEnabled
            loadedSettings = profile.settings
            loadedSettings.photoAspectRatio = globalPhotoAspect
            // UWGDC1119: likewise global; a profile written before this setting existed decodes it as "on".
            loadedSettings.ultraWideDistortionCorrectionEnabled = globalUltraWideCorrection
            loadedSettings.resetHorizonForLaunch()
            loadedSettings.enforceAudioPolicy()
        }
        loadedSettings.restoreRideHUDRecordingOutputPreference()
        let launchArguments = ProcessInfo.processInfo.arguments
        Self.purgeUITestCaptureStagingIfRequested(arguments: launchArguments)
        let testInitialMode = LaunchArguments.index(in: launchArguments, .initialMode).flatMap {
            launchArguments.indices.contains($0 + 1)
                ? CameraMode(rawValue: launchArguments[$0 + 1])
                : nil
        }
        let launchRecovery = CameraLaunchJournal.recoveryState(loadedSettings: loadedSettings)
        settings = launchRecovery.settings
        UltraWideGeometricCorrection.store(settings.ultraWideDistortionCorrectionEnabled)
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
        if LaunchArguments.contains(launchArguments, .uiTestNoPreferencePersistence) {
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
            // HZFULL1117: the device probe records with a chosen leveling angle (e.g. 180 = Full).
            // An argument value is a string, so it is read with `integer(forKey:)`, not `as? Int`.
            if launchArguments.contains("-camera.horizon.fixedCropAngle"),
               let angle = HorizonFixedCropAngle(
                    rawValue: UserDefaults.standard.integer(forKey: "camera.horizon.fixedCropAngle")) {
                settings.horizonFixedCropAngle = angle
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
        // REVPROBE1110: fixed start values for the flash-icon and overlay checks (MPFLASH1110, STABOVL1110).
        // Read only when preferences are not persisted, so a device's own settings are never rewritten.
        if !Self.shouldPersistCapturePreferences(arguments: launchArguments) {
            if let raw = LaunchArguments.value(after: .uiTestInitialFlashMode),
               let flash = CaptureFlashMode(rawValue: raw) {
                settings.flashMode = flash
            }
            if LaunchArguments.contains(launchArguments, .uiTestInitialHistogram) {
                settings.histogramEnabled = true
            }
        }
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
        if let index = LaunchArguments.index(in: launchArguments, .uiTestCameraPosition),
           launchArguments.indices.contains(index + 1),
           let position = CameraLensPosition(rawValue: launchArguments[index + 1]) {
            settings.position = position
            settings.lensID = nil
            settings.zoomFactor = 1
            needsInitialVideoDefaults = false
        }
        // FMTARG1110 (backlog: 1080p baseline / 4K60 argument not applied): the first Video start replaces the
        // format with the largest combination (UIFMT1020D) even after a probe put an explicit one in settings
        // (iPhone 11: hd1080 requested at 1.79 s, 4032x3024 selected at 2.21 s). An explicit probe format wins.
        if !Self.shouldPersistCapturePreferences(arguments: launchArguments),
           LaunchArguments.has(.uiTestRecordingResolution) || LaunchArguments.has(.uiTestRecordingFPS)
            || LaunchArguments.has(.uiTestVideoFormat) {
            needsInitialVideoDefaults = false
        }
        if LaunchArguments.contains(launchArguments, .uiTestRideHUDPreview) {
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
                recordingMetrics: LaunchArguments.contains(launchArguments, .uiTestHUDLongPace)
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
        if LaunchArguments.contains(launchArguments, .selectAllMultiPhotoRoles)
            || LaunchArguments.contains(launchArguments, .uiTestDistortionProbe) {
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
        if LaunchArguments.has(.uiTestFakeLiveQR) {
            liveQRCodes = PhotoQRCodePayload.unique(["https://www.apple.com"])
        }
        #endif
        liveQRCodeTask = Task { [weak self, stream = captureService.liveQRCodes] in
            for await codes in stream {
                guard let self, !Task.isCancelled else { return }
                #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
                if LaunchArguments.has(.uiTestFakeLiveQR) { continue }
                #endif
                // CALIB1101: a Checker QR starts calibration instead of showing the link chip.
                if settings.mode.isPhotoMode, calibrationQRToken == nil,
                   let token = codes.lazy.compactMap(CalibrationQRCode.token(in:)).first {
                    calibrationQRToken = token
                    CameraDiagnostics.shared.record("calibration_qr_detected")
                }
                let ordinary = codes.filter { CalibrationQRCode.token(in: $0) == nil }
                let next = settings.mode.isPhotoMode ? PhotoQRCodePayload.unique(ordinary) : []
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
                await self.captureService.setSystemEndedRecordingObserver { [weak self] in
                    Task { @MainActor [weak self] in
                        // SYSEND1114: leave recording the way a stop does; the stop reports what the system did.
                        guard let self, self.isRecording, self.recordingFinalizeTask == nil else { return }
                        CameraDiagnostics.shared.record("recording_ended_by_system_presented")
                        _ = self.stopRecording()
                    }
                }
                await self.multiCamService.setAudioWaveformMeter(self.audioWaveformMeter)
                await self.dualAspectLensService.setAudioWaveformMeter(self.audioWaveformMeter)
                self.availableLUTs = try await self.lutLibrary.load()
                self.selectedLUTIdentifier = CameraLUTPresets.currentIdentifier(self.selectedLUTIdentifier)   // LUTMERGE1103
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
        deferredControlTask?.cancel()
        recordingTimer?.invalidate()
        photoLibrarySync.stop()
        CoreMotionHorizonLockSource.cancelPrefetch()
        sessionObservers.forEach(NotificationCenter.default.removeObserver)
        if let airPodsRouteObserver { NotificationCenter.default.removeObserver(airPodsRouteObserver) }
        stabilizationThermalWatch.tearDown()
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

    /// PORMRG1030: Portrait is no longer a tab. It is reached from Photo's aperture panel
    /// (`setPortraitEffects`), so the mode rail lists every enabled mode except Portrait.
    var availableModes: [CameraMode] {
        capability.availableModes.filter { Self.isEnabledProductMode($0) && $0 != .portrait }
    }

    var portraitEffectsAvailable: Bool {
        capability.availableModes.contains(.portrait)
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
                ? availableLUTs.first { $0.id == value.allIdentifier && !$0.isIdentity && lookAppliesInCurrentMode($0.id) } : nil
        }
        guard selectedLUTIdentifier != "identity", lutIntensity > 0, lookAppliesInCurrentMode(selectedLUTIdentifier) else { return nil }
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

    var selectedLUTRequiresPreviewFrames: Bool {
        if supportsRegionalLUT {
            return regionalLUTPreference.requiresPreviewFrames
        }
        return Self.requiresLUTPreviewFrames(
            identifier: selectedLUTIdentifier,
            intensity: lutIntensity
        )
    }

    // PIPSC1015A: a screen-recording take explicitly selects the software preview
    // surface. Persisted HW-only preference and normal native capture stay intact.
    var dualPreviewProcessingMode: MultiCamProcessingMode {
        recordingUsesScreenCapture ? .softwareAndHardware : settings.multiCamProcessingMode
    }

    static var currentHostTimeSeconds: Double {
        CMClockGetTime(CMClockGetHostTimeClock()).seconds
    }

    #if SHOTGUIDE_RECORDING_ACCEPTANCE
    // REC11T1004: an opt-in physical test may release the hot camera while
    // keeping its acceptance task alive. Normal lifecycle stop still cancels it.
    func pauseRecordingAcceptancePreviewForThermalHeadroom() -> Bool {
        let arguments = ProcessInfo.processInfo.arguments
        guard LaunchArguments.contains(arguments, .uiTestRecordingRepeat),
              LaunchArguments.contains(arguments, .uiTestNoPreferencePersistence),
              !isRecording, !isBusy, !isModeTransitioning else { return false }
        stopCaptureSession(backgroundTaskGeneration: nil)
        return true
    }
    #endif

    // MARK: Interval photos (INTERVAL1031)

    /// Readiness wait for the current attempt, never longer than the retry budget allows.
    var retryReadinessTimeout: Duration {
        guard let beganAt = startAttemptClock.failureBeganAt else {
            return SingleCameraStartReadinessPolicy.interruptionGrace
        }
        let spent = ContinuousClock.now - beganAt
        return CaptureStartRetryPolicy.grace(
            remaining: CaptureStartRetryPolicy.remaining(spent: spent)
        )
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

    var requestedReliabilitySoakProfile: CameraReliabilitySoakProfile? {
        CameraReliabilitySoakProfile.requested(arguments: ProcessInfo.processInfo.arguments)
    }

    var captureReliabilityReadbackRequested: Bool {
        LaunchArguments.has(.uiTestCaptureReliability)
    }

    struct DualCaptureAudioRenderResult {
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

    /// LITE1103: device motion runs only for what reads it: the level, Horizon and the HUD's g-force.
    var levelMonitorNeeded: Bool {
        settings.levelEnabled || settings.horizonLockMode.isEnabled || settings.rideHUDEnabled
    }

    var levelHapticsAllowed: Bool {
        // BUBHAP1003: guide the bubble in recording modes too; microphone haptics are allowed by ShotGuideApp.
        !isBusy && !isModeTransitioning && !captureTaskCoordinator.hasTask
            && recordingStartTask == nil && recordingFinalizeTask == nil
    }

    var activeSensorRole: MultiCameraRole {
        sensorRole(for: settings.position, lensID: settings.lensID)
    }

    var multiPhotoPreviewCaptureResolutions: [MultiCameraRole: CGSize] {
        multiPhotoPreparedResolutions.merging(multiPhotoAppliedResolutions) { _, applied in applied }
    }

#if targetEnvironment(simulator)

#endif
}
