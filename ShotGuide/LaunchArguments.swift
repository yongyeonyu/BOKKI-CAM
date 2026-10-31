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
    case debugMode
    case debugMultiRes
    case debugPNGSelfTest
    case debugPeaking
    case debugPortraitEffects
    case debugSaveMP4
    case debugSavePNG
    case debugSaveReset
    case debugScopes
    case debugTimerTrace
    case debugZebra
    case debugZoom
    case initialMode
    case selectAllMultiPhotoRoles
    case uiTestActionHighMatchedArm
    case uiTestAppPermissionReadback
    case uiTestAudioLevelMeters
    case uiTestCameraCapabilityProbe
    case uiTestCameraPosition
    case uiTestCameraRestricted
    case uiTestCameraStartFailureSeconds
    case uiTestCaptureReliability
    case uiTestCreatorPromptFrameEditing
    case uiTestDegradedMultiPhotoPreview
    case uiTestFakeAirPodsStereo
    case uiTestFakeLiveQR
    case uiTestForceScreenPiP
    case uiTestHUDLongPace
    case uiTestInjectSingleGraphFailure
    case uiTestManualProcessingQueue
    case uiTestModeBenchmark
    case uiTestModeTransitionDelay
    case uiTestMultiPhotoHorizonPhotosExport
    case uiTestMultiPhotoReliability
    case uiTestNoPreferencePersistence
    case uiTestOpenOverlayGridSlot
    case uiTestOrientation
    case uiTestOverlayGridPhotoFixture
    case uiTestPerformanceHorizonOnly
    case uiTestPerformanceLaunchOnly
    case uiTestPerformanceManualStart
    case uiTestPerformanceMultiCamHorizon
    case uiTestPerformancePhysicalRotation
    case uiTestPerformanceRuntimeReset
    case uiTestPerformanceStabilization
    case uiTestPerformanceStabilizationPhysical
    case uiTestPerformanceVideoOnly
    case uiTestPerformanceWaitForProcessing
    case uiTestPhysicalOrientation
    case uiTestPurgeCaptureStaging
    case uiTestRecordingRepeat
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
    case uiTestSkipPhotoSave
    case uiTestSoak
    case uiTestSoakProfile
    case uiTestStabilizationChoice
    case uiTestStabilizationPairStart
    case uiTestStabilizationPairStrength
    case uiTestVideoFormatMenus
    case uiTestVisualAuditStep

    var argument: String {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        switch self {
        case .cameraDemo: "-ShotGuideCameraDemo"
        case .controlsExpanded: "-ShotGuideControlsExpanded"
        case .debugAlbum: "-ShotGuideDebugAlbum"
        case .debugCarryTest: "-ShotGuideDebugCarryTest"
        case .debugFront: "-ShotGuideDebugFront"
        case .debugMode: "-ShotGuideDebugMode"
        case .debugMultiRes: "-ShotGuideDebugMultiRes"
        case .debugPNGSelfTest: "-ShotGuideDebugPNGSelfTest"
        case .debugPeaking: "-ShotGuideDebugPeaking"
        case .debugPortraitEffects: "-ShotGuideDebugPortraitEffects"
        case .debugSaveMP4: "-ShotGuideDebugSaveMP4"
        case .debugSavePNG: "-ShotGuideDebugSavePNG"
        case .debugSaveReset: "-ShotGuideDebugSaveReset"
        case .debugScopes: "-ShotGuideDebugScopes"
        case .debugTimerTrace: "-ShotGuideDebugTimerTrace"
        case .debugZebra: "-ShotGuideDebugZebra"
        case .debugZoom: "-ShotGuideDebugZoom"
        case .initialMode: "-ShotGuideInitialMode"
        case .selectAllMultiPhotoRoles: "-ShotGuideSelectAllMultiPhotoRoles"
        case .uiTestActionHighMatchedArm: "-ShotGuideUITestActionHighMatchedArm"
        case .uiTestAppPermissionReadback: "-ShotGuideUITestAppPermissionReadback"
        case .uiTestAudioLevelMeters: "-ShotGuideUITestAudioLevelMeters"
        case .uiTestCameraCapabilityProbe: "-ShotGuideUITestCameraCapabilityProbe"
        case .uiTestCameraPosition: "-ShotGuideUITestCameraPosition"
        case .uiTestCameraRestricted: "-ShotGuideUITestCameraRestricted"
        case .uiTestCameraStartFailureSeconds: "-ShotGuideUITestCameraStartFailureSeconds"
        case .uiTestCaptureReliability: "-ShotGuideUITestCaptureReliability"
        case .uiTestCreatorPromptFrameEditing: "-ShotGuideUITestCreatorPromptFrameEditing"
        case .uiTestDegradedMultiPhotoPreview: "-ShotGuideUITestDegradedMultiPhotoPreview"
        case .uiTestFakeAirPodsStereo: "-ShotGuideUITestFakeAirPodsStereo"
        case .uiTestFakeLiveQR: "-ShotGuideUITestFakeLiveQR"
        case .uiTestForceScreenPiP: "-ShotGuideUITestForceScreenPiP"
        case .uiTestHUDLongPace: "-ShotGuideUITestHUDLongPace"
        case .uiTestInjectSingleGraphFailure: "-ShotGuideUITestInjectSingleGraphFailure"
        case .uiTestManualProcessingQueue: "-ShotGuideUITestManualProcessingQueue"
        case .uiTestModeBenchmark: "-ShotGuideUITestModeBenchmark"
        case .uiTestModeTransitionDelay: "-ShotGuideUITestModeTransitionDelay"
        case .uiTestMultiPhotoHorizonPhotosExport: "-ShotGuideUITestMultiPhotoHorizonPhotosExport"
        case .uiTestMultiPhotoReliability: "-ShotGuideUITestMultiPhotoReliability"
        case .uiTestNoPreferencePersistence: "-ShotGuideUITestNoPreferencePersistence"
        case .uiTestOpenOverlayGridSlot: "-ShotGuideUITestOpenOverlayGridSlot"
        case .uiTestOrientation: "-ShotGuideUITestOrientation"
        case .uiTestOverlayGridPhotoFixture: "-ShotGuideUITestOverlayGridPhotoFixture"
        case .uiTestPerformanceHorizonOnly: "-ShotGuideUITestPerformanceHorizonOnly"
        case .uiTestPerformanceLaunchOnly: "-ShotGuideUITestPerformanceLaunchOnly"
        case .uiTestPerformanceManualStart: "-ShotGuideUITestPerformanceManualStart"
        case .uiTestPerformanceMultiCamHorizon: "-ShotGuideUITestPerformanceMultiCamHorizon"
        case .uiTestPerformancePhysicalRotation: "-ShotGuideUITestPerformancePhysicalRotation"
        case .uiTestPerformanceRuntimeReset: "-ShotGuideUITestPerformanceRuntimeReset"
        case .uiTestPerformanceStabilization: "-ShotGuideUITestPerformanceStabilization"
        case .uiTestPerformanceStabilizationPhysical: "-ShotGuideUITestPerformanceStabilizationPhysical"
        case .uiTestPerformanceVideoOnly: "-ShotGuideUITestPerformanceVideoOnly"
        case .uiTestPerformanceWaitForProcessing: "-ShotGuideUITestPerformanceWaitForProcessing"
        case .uiTestPhysicalOrientation: "-ShotGuideUITestPhysicalOrientation"
        case .uiTestPurgeCaptureStaging: "-ShotGuideUITestPurgeCaptureStaging"
        case .uiTestRecordingRepeat: "-ShotGuideUITestRecordingRepeat"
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
        case .uiTestSkipPhotoSave: "-ShotGuideUITestSkipPhotoSave"
        case .uiTestSoak: "-ShotGuideUITestSoak"
        case .uiTestSoakProfile: "-ShotGuideUITestSoakProfile"
        case .uiTestStabilizationChoice: "-ShotGuideUITestStabilizationChoice"
        case .uiTestStabilizationPairStart: "-ShotGuideUITestStabilizationPairStart"
        case .uiTestStabilizationPairStrength: "-ShotGuideUITestStabilizationPairStrength"
        case .uiTestVideoFormatMenus: "-ShotGuideUITestVideoFormatMenus"
        case .uiTestVisualAuditStep: "-ShotGuideUITestVisualAuditStep"
        }
        #else
        ""
        #endif
    }
}

enum LaunchArguments {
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
