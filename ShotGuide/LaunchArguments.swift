// STRUCT1101: test-only launch arguments (`-ShotGuide…`) exist only in DEBUG and acceptance builds.
// In a plain Release build `has` is constant `false` and inlines away, so neither the checks nor the
// flag-name strings reach the shipping binary.
import Foundation

/// Every gated launch argument. The raw argument text exists only inside `#if`, so a Release binary
/// carries the case names (which the optimizer drops) but never the `-ShotGuide…` strings.
enum LaunchFlag {
    case cameraDemo
    case controlsExpanded
    case debugAlbum
    case debugCarryTest
    case debugFront
    case debugHorizon
    case debugMode
    case debugMultiRes
    case debugPNGSelfTest
    case debugPeaking
    case debugPortraitEffects
    case debugRoll
    case debugSaveMP4
    case debugSavePNG
    case debugSaveReset
    case debugScopes
    case debugTimerTrace
    case debugZebra
    case debugZoom
    case initialMode
    case portraitBench
    case portraitBenchMinutes
    case portraitPreviewDump
    case selectAllMultiPhotoRoles
    case uiTestActionHighMatchedArm
    case uiTestAppPermissionReadback
    case uiTestAudioLevelMeters
    case uiTestCameraCapabilityProbe
    case uiTestCameraPosition
    case uiTestCameraRestricted
    case uiTestCameraStartFailureSeconds
    case uiTestCaptureReliability
    case uiTestLUTShots
    case uiTestShutterBurst
    /// PHOTO48FIRST1126: with `-ShotGuideUITestLUTShots`, one still after a Video take graded with this look.
    case uiTestShotAfterTake
    case uiTestFirstShutterDelayMs
    case uiTestNoZeroShutterLag
    case uiTestVideoLUT
    case uiTestVideoSeconds
    case uiTestVideoFormat
    case uiTestLiveLUTParity
    case uiTestLiveLUTBakeStress
    case uiTestRecipeBench
    case uiTestTorchProbe
    case uiTestTorchProbeDualAspect
    case uiTestGridMenuProbe
    case uiTestDualAspectLensProbe
    case uiTestInitialFlashMode
    case uiTestInitialHistogram
    case uiTestRecipeChart
    case uiTestFakeFace
    case uiTestLitePreview
    case uiTestRecordDuringExport
    case uiTestLogTail
    case uiTestCreatorPromptFrameEditing
    case uiTestDegradedMultiPhotoPreview
    case uiTestFakeAirPodsStereo
    case uiTestFakeLiveQR
    case uiTestForceScreenPiP
    case uiTestForceDeferredPiP
    case uiTestHUDLongPace
    case uiTestHUDRecordingSave
    case uiTestInjectSingleGraphFailure
    case uiTestIsolatePendingWork
    case uiTestLongRunCleanupManifest
    case uiTestLongRunInspectOnly
    case uiTestLongRunPhotoCount
    case uiTestLongRunRecoverManifest
    case uiTestLongRunResumePhotoReport
    case uiTestManualProcessingQueue
    case uiTestMinimumFreeBytes
    case uiTestModeBenchmark
    case uiTestModeTransitionDelay
    case uiTestMultiPhotoHorizonPhotosExport
    case uiTestMultiPhotoReliability
    case uiTestNoPreferencePersistence
    case uiTestOpenOverlayGridSlot
    case uiTestOrientation
    case uiTestOverlayGridPhotoFixture
    case uiTestPerformance
    case uiTestFinishChoice
    case uiTestPerformanceHorizonOnly
    case uiTestPerformanceLaunchOnly
    case uiTestPerformanceManualStart
    case uiTestPerformanceMultiCamHorizon
    case uiTestPerformancePhysicalRotation
    case uiTestPerformanceRuntimeReset
    case uiTestPerformanceSoak
    case uiTestPerformanceStabilization
    case uiTestPerformanceStabilizationPhysical
    case uiTestPerformanceVideoOnly
    case uiTestPerformanceWaitForProcessing
    case uiTestPhysicalOrientation
    case uiTestMultiCameraLayout
    case uiTestMenuProbe
    /// MENUSWEEP1121: walks every mode and presses every control it finds (with `-ShotGuideUITestPerformance`).
    case uiTestMenuSweep
    /// MENUSWEEP1121: comma-separated scenario name prefixes to run (default: all).
    case uiTestMenuSweepScenarios
    case uiTestDistortionProbe
    case uiTestPhotoResolutionProbe
    case uiTestDistortionVariantProbe
    case uiTestMergeAdjustPanel
    case uiTestLightPanel
    case uiTestMergeAdjustZoom
    case uiTestMergeAdjustZoomCenter
    case uiTestPurgeCaptureStaging
    case uiTestRecordingAspect
    case uiTestRecordingBackResolution
    case uiTestRecordingColorEffect
    case uiTestRecordingLook
    case uiTestRecordingLookReadback
    case uiTestRecordingCreatorSingle
    case uiTestRecordingCycles
    case uiTestRecordingFPS
    case uiTestRecordingHDR
    case uiTestRecordingLens
    case uiTestUltraWideCorrectionToggle
    case uiTestRecordingLUTIntensity
    case uiTestRecordingTimeLapseInterval
    case uiTestRecordingLayout
    case uiTestRecordingDualFPS
    case uiTestRecordingVideoHUD
    case uiTestRecordingStabilization
    case uiTestRecordingCodec
    case uiTestRecordingMicrophone
    case uiTestPhotoCodec
    case uiTestPhotoResolution
    case uiTestNaturalPhoto
    case uiTestNaturalNoiseReduction
    case uiTestPhotoZoom
    case uiTestRecordingFrontResolution
    case uiTestRecordingLongRun
    case uiTestRecordingMode
    case uiTestRecordingNativeOutputOnly
    case uiTestRecordingOriginalsOnly
    case uiTestRecordingPreviewCadence
    case uiTestRecordingRealtimePiP
    case uiTestRecordingRecoverJob
    case uiTestRecordingRepeat
    case uiTestRecordingResolution
    case uiTestRecordingRotation
    case uiTestRecordingSeconds
    case uiTestRecordingSoftwarePreview
    case uiTestRecordingStartRecovery
    case uiTestRecordingWithoutHUD
    case uiTestResetOverlayGrid
    case uiTestResetRideHUDLayout
    case uiTestResourceCapability
    case uiTestRideHUDLayoutJSON
    case uiTestRideHUDPreview
    case uiTestRunToken
    case uiTestSensorBootstrap
    case uiTestSensorSelection
    case uiTestSessionChurn
    case uiTestSessionChurnIterations
    case uiTestShowResourceStatus
    case uiTestShutterOnly
    case uiTestSingleVideoSave
    case uiTestSkipPhotoSave
    case uiTestSoak
    case uiTestSoakDuration
    case uiTestSoakProfile
    case uiTestStabilizationChoice
    case uiTestStabilizationPairStart
    case uiTestStabilizationPairStrength
    case uiTestVideoFormatMenus
    case uiTestVisualAuditStep
    /// VOICEFOLLOW1116: Documents-relative audio file fed to the voice-following prompter instead of the mic.
    case uiTestVoiceFollowFile
    /// VOICEFOLLOW1116: recognizes as if the iPhone were set to this language (e.g. ko_KR).
    case uiTestVoiceFollowLocale

    var argument: String {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        switch self {
        case .cameraDemo: "-ShotGuideCameraDemo"
        case .controlsExpanded: "-ShotGuideControlsExpanded"
        case .debugAlbum: "-ShotGuideDebugAlbum"
        case .debugCarryTest: "-ShotGuideDebugCarryTest"
        case .debugFront: "-ShotGuideDebugFront"
        case .debugHorizon: "-ShotGuideDebugHorizon"
        case .debugMode: "-ShotGuideDebugMode"
        case .debugMultiRes: "-ShotGuideDebugMultiRes"
        case .debugPNGSelfTest: "-ShotGuideDebugPNGSelfTest"
        case .debugPeaking: "-ShotGuideDebugPeaking"
        case .debugPortraitEffects: "-ShotGuideDebugPortraitEffects"
        case .debugRoll: "-ShotGuideDebugRoll"
        case .debugSaveMP4: "-ShotGuideDebugSaveMP4"
        case .debugSavePNG: "-ShotGuideDebugSavePNG"
        case .debugSaveReset: "-ShotGuideDebugSaveReset"
        case .debugScopes: "-ShotGuideDebugScopes"
        case .debugTimerTrace: "-ShotGuideDebugTimerTrace"
        case .debugZebra: "-ShotGuideDebugZebra"
        case .debugZoom: "-ShotGuideDebugZoom"
        case .initialMode: "-ShotGuideInitialMode"
        case .portraitBench: "-ShotGuidePortraitBench"
        case .portraitBenchMinutes: "-ShotGuidePortraitBenchMinutes"
        case .portraitPreviewDump: "-ShotGuidePortraitPreviewDump"
        case .selectAllMultiPhotoRoles: "-ShotGuideSelectAllMultiPhotoRoles"
        case .uiTestActionHighMatchedArm: "-ShotGuideUITestActionHighMatchedArm"
        case .uiTestAppPermissionReadback: "-ShotGuideUITestAppPermissionReadback"
        case .uiTestAudioLevelMeters: "-ShotGuideUITestAudioLevelMeters"
        case .uiTestCameraCapabilityProbe: "-ShotGuideUITestCameraCapabilityProbe"
        case .uiTestCameraPosition: "-ShotGuideUITestCameraPosition"
        case .uiTestCameraRestricted: "-ShotGuideUITestCameraRestricted"
        case .uiTestCameraStartFailureSeconds: "-ShotGuideUITestCameraStartFailureSeconds"
        case .uiTestCaptureReliability: "-ShotGuideUITestCaptureReliability"
        case .uiTestLUTShots: "-ShotGuideUITestLUTShots"
        case .uiTestShutterBurst: "-ShotGuideUITestShutterBurst"
        case .uiTestShotAfterTake: "-ShotGuideUITestShotAfterTake"
        case .uiTestFirstShutterDelayMs: "-ShotGuideUITestFirstShutterDelayMs"
        case .uiTestNoZeroShutterLag: "-ShotGuideUITestNoZeroShutterLag"
        case .uiTestVideoLUT: "-ShotGuideUITestVideoLUT"
        case .uiTestVideoSeconds: "-ShotGuideUITestVideoSeconds"
        case .uiTestVideoFormat: "-ShotGuideUITestVideoFormat"
        case .uiTestLiveLUTParity: "-ShotGuideUITestLiveLUTParity"
        case .uiTestLiveLUTBakeStress: "-ShotGuideUITestLiveLUTBakeStress"
        case .uiTestRecipeBench: "-ShotGuideUITestRecipeBench"
        case .uiTestTorchProbe: "-ShotGuideUITestTorchProbe"
        case .uiTestTorchProbeDualAspect: "-ShotGuideUITestTorchProbeDualAspect"
        case .uiTestGridMenuProbe: "-ShotGuideUITestGridMenuProbe"
        case .uiTestDualAspectLensProbe: "-ShotGuideUITestDualAspectLensProbe"
        case .uiTestInitialFlashMode: "-ShotGuideUITestInitialFlashMode"
        case .uiTestInitialHistogram: "-ShotGuideUITestInitialHistogram"
        case .uiTestRecipeChart: "-ShotGuideUITestRecipeChart"
        case .uiTestFakeFace: "-ShotGuideUITestFakeFace"
        case .uiTestLitePreview: "-ShotGuideUITestLitePreview"
        case .uiTestRecordDuringExport: "-ShotGuideUITestRecordDuringExport"
        case .uiTestLogTail: "-ShotGuideUITestLogTail"
        case .uiTestCreatorPromptFrameEditing: "-ShotGuideUITestCreatorPromptFrameEditing"
        case .uiTestDegradedMultiPhotoPreview: "-ShotGuideUITestDegradedMultiPhotoPreview"
        case .uiTestFakeAirPodsStereo: "-ShotGuideUITestFakeAirPodsStereo"
        case .uiTestFakeLiveQR: "-ShotGuideUITestFakeLiveQR"
        case .uiTestForceScreenPiP: "-ShotGuideUITestForceScreenPiP"
        case .uiTestForceDeferredPiP: "-ShotGuideUITestForceDeferredPiP"
        case .uiTestHUDLongPace: "-ShotGuideUITestHUDLongPace"
        case .uiTestHUDRecordingSave: "-ShotGuideUITestHUDRecordingSave"
        case .uiTestInjectSingleGraphFailure: "-ShotGuideUITestInjectSingleGraphFailure"
        case .uiTestIsolatePendingWork: "-ShotGuideUITestIsolatePendingWork"
        case .uiTestLongRunCleanupManifest: "-ShotGuideUITestLongRunCleanupManifest"
        case .uiTestLongRunInspectOnly: "-ShotGuideUITestLongRunInspectOnly"
        case .uiTestLongRunPhotoCount: "-ShotGuideUITestLongRunPhotoCount"
        case .uiTestLongRunRecoverManifest: "-ShotGuideUITestLongRunRecoverManifest"
        case .uiTestLongRunResumePhotoReport: "-ShotGuideUITestLongRunResumePhotoReport"
        case .uiTestManualProcessingQueue: "-ShotGuideUITestManualProcessingQueue"
        case .uiTestMinimumFreeBytes: "-ShotGuideUITestMinimumFreeBytes"
        case .uiTestModeBenchmark: "-ShotGuideUITestModeBenchmark"
        case .uiTestModeTransitionDelay: "-ShotGuideUITestModeTransitionDelay"
        case .uiTestMultiPhotoHorizonPhotosExport: "-ShotGuideUITestMultiPhotoHorizonPhotosExport"
        case .uiTestMultiPhotoReliability: "-ShotGuideUITestMultiPhotoReliability"
        case .uiTestNoPreferencePersistence: "-ShotGuideUITestNoPreferencePersistence"
        case .uiTestOpenOverlayGridSlot: "-ShotGuideUITestOpenOverlayGridSlot"
        case .uiTestOrientation: "-ShotGuideUITestOrientation"
        case .uiTestOverlayGridPhotoFixture: "-ShotGuideUITestOverlayGridPhotoFixture"
        case .uiTestPerformance: "-ShotGuideUITestPerformance"
        case .uiTestFinishChoice: "-ShotGuideUITestFinishChoice"
        case .uiTestPerformanceHorizonOnly: "-ShotGuideUITestPerformanceHorizonOnly"
        case .uiTestPerformanceLaunchOnly: "-ShotGuideUITestPerformanceLaunchOnly"
        case .uiTestPerformanceManualStart: "-ShotGuideUITestPerformanceManualStart"
        case .uiTestPerformanceMultiCamHorizon: "-ShotGuideUITestPerformanceMultiCamHorizon"
        case .uiTestPerformancePhysicalRotation: "-ShotGuideUITestPerformancePhysicalRotation"
        case .uiTestPerformanceRuntimeReset: "-ShotGuideUITestPerformanceRuntimeReset"
        case .uiTestPerformanceSoak: "-ShotGuideUITestPerformanceSoak"
        case .uiTestPerformanceStabilization: "-ShotGuideUITestPerformanceStabilization"
        case .uiTestPerformanceStabilizationPhysical: "-ShotGuideUITestPerformanceStabilizationPhysical"
        case .uiTestPerformanceVideoOnly: "-ShotGuideUITestPerformanceVideoOnly"
        case .uiTestPerformanceWaitForProcessing: "-ShotGuideUITestPerformanceWaitForProcessing"
        case .uiTestPhysicalOrientation: "-ShotGuideUITestPhysicalOrientation"
        case .uiTestMultiCameraLayout: "-ShotGuideUITestMultiCameraLayout"
        case .uiTestMenuProbe: "-ShotGuideUITestMenuProbe"
        case .uiTestMenuSweep: "-ShotGuideUITestMenuSweep"
        case .uiTestMenuSweepScenarios: "-ShotGuideUITestMenuSweepScenarios"
        // DISTTABLE1112: lens distortion values per rear lens → Documents/DISTTABLE1112/distortion.json.
        case .uiTestDistortionProbe: "-ShotGuideUITestDistortionProbe"
        // PHOTORES1119: largest photo per rear lens, multi-camera vs virtual camera → Documents/PHOTORES1119/resolution.json.
        case .uiTestPhotoResolutionProbe: "-ShotGuideUITestPhotoResolutionProbe"
        // GDC1120: four ultra-wide photos (geometric / content-aware correction on and off) → Documents/GDC1120/.
        case .uiTestDistortionVariantProbe: "-ShotGuideUITestDistortionVariantProbe"
        // MERGEADJ1113: opens the merge adjust panel at launch, for screenshots without a tap.
        case .uiTestMergeAdjustPanel: "-ShotGuideUITestMergeAdjustPanel"
        // GLOW1114: opens the look picker with the Light panel shown, for screenshots without a tap.
        case .uiTestLightPanel: "-ShotGuideUITestLightPanel"
        // MERGEZOOM1113: `<scale>` and `<x,y>` (0…1 in the ultra-wide picture) for the merge preview zoom.
        case .uiTestMergeAdjustZoom: "-ShotGuideUITestMergeAdjustZoom"
        case .uiTestMergeAdjustZoomCenter: "-ShotGuideUITestMergeAdjustZoomCenter"
        case .uiTestPurgeCaptureStaging: "-ShotGuideUITestPurgeCaptureStaging"
        case .uiTestRecordingAspect: "-ShotGuideUITestRecordingAspect"
        case .uiTestRecordingBackResolution: "-ShotGuideUITestRecordingBackResolution"
        case .uiTestRecordingColorEffect: "-ShotGuideUITestRecordingColorEffect"
        case .uiTestRecordingLook: "-ShotGuideUITestRecordingLook"
        case .uiTestRecordingLookReadback: "-ShotGuideUITestRecordingLookReadback"
        case .uiTestRecordingCreatorSingle: "-ShotGuideUITestRecordingCreatorSingle"
        case .uiTestRecordingCycles: "-ShotGuideUITestRecordingCycles"
        case .uiTestRecordingFPS: "-ShotGuideUITestRecordingFPS"
        // ALL11BENCH1106: HDR, lens and look strength for the iPhone 11 coverage queue.
        case .uiTestRecordingHDR: "-ShotGuideUITestRecordingHDR"
        case .uiTestRecordingLens: "-ShotGuideUITestRecordingLens"
        case .uiTestUltraWideCorrectionToggle: "-ShotGuideUITestUltraWideCorrectionToggle"
        case .uiTestRecordingLUTIntensity: "-ShotGuideUITestRecordingLUTIntensity"
        case .uiTestRecordingTimeLapseInterval: "-ShotGuideUITestRecordingTimeLapseInterval"
        // IP18ALL1107: iPhone 18 coverage (layout, Multi Camera fps, stabilization, codec, mic, photo format).
        case .uiTestRecordingLayout: "-ShotGuideUITestRecordingLayout"
        case .uiTestRecordingDualFPS: "-ShotGuideUITestRecordingDualFPS"
        case .uiTestRecordingVideoHUD: "-ShotGuideUITestRecordingVideoHUD"
        case .uiTestRecordingStabilization: "-ShotGuideUITestRecordingStabilization"
        case .uiTestRecordingCodec: "-ShotGuideUITestRecordingCodec"
        case .uiTestRecordingMicrophone: "-ShotGuideUITestRecordingMicrophone"
        case .uiTestPhotoCodec: "-ShotGuideUITestPhotoCodec"
        case .uiTestPhotoResolution: "-ShotGuideUITestPhotoResolution"
        case .uiTestNaturalPhoto: "-ShotGuideUITestNaturalPhoto"
        case .uiTestNaturalNoiseReduction: "-ShotGuideUITestNaturalNoiseReduction"
        case .uiTestPhotoZoom: "-ShotGuideUITestPhotoZoom"
        case .uiTestRecordingFrontResolution: "-ShotGuideUITestRecordingFrontResolution"
        case .uiTestRecordingLongRun: "-ShotGuideUITestRecordingLongRun"
        case .uiTestRecordingMode: "-ShotGuideUITestRecordingMode"
        case .uiTestRecordingNativeOutputOnly: "-ShotGuideUITestRecordingNativeOutputOnly"
        case .uiTestRecordingOriginalsOnly: "-ShotGuideUITestRecordingOriginalsOnly"
        case .uiTestRecordingPreviewCadence: "-ShotGuideUITestRecordingPreviewCadence"
        case .uiTestRecordingRealtimePiP: "-ShotGuideUITestRecordingRealtimePiP"
        case .uiTestRecordingRecoverJob: "-ShotGuideUITestRecordingRecoverJob"
        case .uiTestRecordingRepeat: "-ShotGuideUITestRecordingRepeat"
        case .uiTestRecordingResolution: "-ShotGuideUITestRecordingResolution"
        case .uiTestRecordingRotation: "-ShotGuideUITestRecordingRotation"
        case .uiTestRecordingSeconds: "-ShotGuideUITestRecordingSeconds"
        case .uiTestRecordingSoftwarePreview: "-ShotGuideUITestRecordingSoftwarePreview"
        case .uiTestRecordingStartRecovery: "-ShotGuideUITestRecordingStartRecovery"
        case .uiTestRecordingWithoutHUD: "-ShotGuideUITestRecordingWithoutHUD"
        case .uiTestResetOverlayGrid: "-ShotGuideUITestResetOverlayGrid"
        case .uiTestResetRideHUDLayout: "-ShotGuideUITestResetRideHUDLayout"
        case .uiTestResourceCapability: "-ShotGuideUITestResourceCapability"
        case .uiTestRideHUDLayoutJSON: "-ShotGuideUITestRideHUDLayoutJSON"
        case .uiTestRideHUDPreview: "-ShotGuideUITestRideHUDPreview"
        case .uiTestRunToken: "-ShotGuideUITestRunToken"
        case .uiTestSensorBootstrap: "-ShotGuideUITestSensorBootstrap"
        case .uiTestSensorSelection: "-ShotGuideUITestSensorSelection"
        case .uiTestSessionChurn: "-ShotGuideUITestSessionChurn"
        case .uiTestSessionChurnIterations: "-ShotGuideUITestSessionChurnIterations"
        case .uiTestShowResourceStatus: "-ShotGuideUITestShowResourceStatus"
        case .uiTestShutterOnly: "-ShotGuideUITestShutterOnly"
        case .uiTestSingleVideoSave: "-ShotGuideUITestSingleVideoSave"
        case .uiTestSkipPhotoSave: "-ShotGuideUITestSkipPhotoSave"
        case .uiTestSoak: "-ShotGuideUITestSoak"
        case .uiTestSoakDuration: "-ShotGuideUITestSoakDuration"
        case .uiTestSoakProfile: "-ShotGuideUITestSoakProfile"
        case .uiTestStabilizationChoice: "-ShotGuideUITestStabilizationChoice"
        case .uiTestStabilizationPairStart: "-ShotGuideUITestStabilizationPairStart"
        case .uiTestStabilizationPairStrength: "-ShotGuideUITestStabilizationPairStrength"
        case .uiTestVideoFormatMenus: "-ShotGuideUITestVideoFormatMenus"
        case .uiTestVisualAuditStep: "-ShotGuideUITestVisualAuditStep"
        case .uiTestVoiceFollowFile: "-ShotGuideUITestVoiceFollowFile"
        case .uiTestVoiceFollowLocale: "-ShotGuideUITestVoiceFollowLocale"
        }
        #else
        ""
        #endif
    }
}

enum LaunchArguments {
    /// The physical Creator check can read only assets created during this isolated run.
    static var creatorFilterProbe: Bool {
        current.contains("-ShotGuideUITestCreatorFilter") && has(.uiTestIsolatePendingWork)
            && has(.uiTestNoPreferencePersistence)
    }

    #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
    static let isEnabled = true
    #else
    static let isEnabled = false
    #endif

    /// The raw process arguments in DEBUG/acceptance builds, empty in Release.
    static var current: [String] {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        ProcessInfo.processInfo.arguments
        #else
        []
        #endif
    }

    @inline(__always)
    static func has(_ flag: LaunchFlag) -> Bool {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        ProcessInfo.processInfo.arguments.contains(flag.argument)
        #else
        false
        #endif
    }

    /// The argument that follows `flag`, as `-flag value` pairs are passed by `xcrun devicectl`.
    @inline(__always)
    static func value(after flag: LaunchFlag) -> String? {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: flag.argument),
              arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
        #else
        nil
        #endif
    }

    /// True when any `-ShotGuideUITest…` argument is present.
    @inline(__always)
    static var hasAnyUITestArgument: Bool {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("-ShotGuideUITest") }
        #else
        false
        #endif
    }

    /// `contains` over an injected argument array (unit tests pass their own); constant `false` in Release.
    @inline(__always)
    static func contains(_ arguments: [String], _ flag: LaunchFlag) -> Bool {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        arguments.contains(flag.argument)
        #else
        false
        #endif
    }

    /// `firstIndex(of:)` over an injected argument array; constant `nil` in Release.
    @inline(__always)
    static func index(in arguments: [String], _ flag: LaunchFlag) -> Int? {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        arguments.firstIndex(of: flag.argument)
        #else
        nil
        #endif
    }
}

/// RELFIX1126: settings with no control in the app, set by launch argument in device checks. A Release
/// build ignores them.
enum CameraDebugDefaults {
    #if SHOTGUIDE_RECORDING_ACCEPTANCE
    static func string(_ key: String) -> String? { UserDefaults.standard.string(forKey: key) }
    static func bool(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }
    static func integer(_ key: String) -> Int? {
        UserDefaults.standard.object(forKey: key) == nil ? nil : UserDefaults.standard.integer(forKey: key)
    }
    #else
    static func string(_ key: String) -> String? { nil }
    static func bool(_ key: String) -> Bool { false }
    static func integer(_ key: String) -> Int? { nil }
    #endif
}
