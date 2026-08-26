import XCTest
@testable import ShotGuide

final class CameraFeatureModelsTests: XCTestCase {
    func testModeClassification() {
        XCTAssertTrue(CameraMode.photo.isPhotoMode)
        XCTAssertTrue(CameraMode.portrait.isPhotoMode)
        XCTAssertFalse(CameraMode.video.isPhotoMode)
        XCTAssertTrue(CameraMode.cinematic.requiresVideoRecording)
        XCTAssertTrue(CameraMode.slowMotion.requiresVideoRecording)
        XCTAssertTrue(CameraMode.timeLapse.requiresVideoRecording)
    }

    func testCapabilityGatesUnavailableModes() {
        var capability = CaptureCapability.unavailable
        XCTAssertEqual(capability.availableModes, [])

        capability.hasBackCamera = true
        capability.supportsSlowMotion = true
        capability.supportsDepth = true
        capability.supportsCinematic = true
        capability.supportsSpatialVideo = true
        XCTAssertEqual(
            capability.availableModes,
            [.timeLapse, .slowMotion, .cinematic, .video, .photo, .portrait, .spatialVideo]
        )
        XCTAssertFalse(capability.availableModes.contains(.pano))
        XCTAssertFalse(capability.availableModes.contains(.dualCapture))

        capability.supportsPano = true
        XCTAssertTrue(capability.availableModes.contains(.pano))
    }

    func testCaptureGraphsKeepMovieOutputOutOfPhotoModes() {
        var photoSettings = CaptureSettings.default
        photoSettings.mode = .photo
        photoSettings.livePhotoEnabled = true
        let photoGraph = CaptureGraphDescriptor.forSettings(photoSettings)
        XCTAssertTrue(photoGraph.photoOutput)
        XCTAssertTrue(photoGraph.videoDataOutput)
        XCTAssertFalse(photoGraph.movieOutput)
        XCTAssertTrue(photoGraph.audioInput)

        var videoSettings = photoSettings
        videoSettings.mode = .video
        let videoGraph = CaptureGraphDescriptor.forSettings(videoSettings)
        XCTAssertTrue(videoGraph.photoOutput)
        XCTAssertTrue(videoGraph.movieOutput)
        XCTAssertTrue(videoGraph.audioInput)
    }

    func testNativeCameraPolicyHidesShotGuideSurfaces() {
        let policy = CameraFeaturePolicy.nativeCameraParity
        XCTAssertFalse(policy.showsGuideOverlay)
        XCTAssertFalse(policy.showsGuideControls)
        XCTAssertFalse(policy.allowsGuideEditing)
        XCTAssertFalse(policy.showsQualityLab)
        XCTAssertFalse(policy.allowsDualCapture)
    }

    func testDefaultCaptureSettingsAreSafeAndPreviewOnly() {
        let settings = CaptureSettings.default
        XCTAssertEqual(settings.mode, .photo)
        XCTAssertEqual(settings.position, .back)
        XCTAssertEqual(settings.aspectRatio, .fourByThree)
        XCTAssertEqual(settings.photoCodec, .heif)
        XCTAssertTrue(settings.saveToPhotos)
        XCTAssertTrue(settings.autoMacroEnabled)
        XCTAssertFalse(settings.focusExposureLocked)
    }

    func testPhotoQualityCapabilitiesAreCapabilityGated() {
        var capability = CaptureCapability.unavailable
        XCTAssertFalse(capability.photoQuality.supportsHEIF)
        XCTAssertFalse(capability.photoQuality.supportsZeroShutterLag)
        XCTAssertEqual(capability.photoQuality.maximumPhotoWidth, 0)

        capability.photoQuality.supportsHEIF = true
        capability.photoQuality.supportsZeroShutterLag = true
        capability.photoQuality.supportsResponsiveCapture = true
        capability.photoQuality.supportsDeferredDelivery = true
        capability.photoQuality.supportsVirtualDeviceFusion = true
        capability.photoQuality.supportsContentAwareDistortionCorrection = true
        capability.photoQuality.maximumPhotoWidth = 8064
        capability.photoQuality.maximumPhotoHeight = 6048
        XCTAssertTrue(capability.photoQuality.supportsHEIF)
        XCTAssertTrue(capability.photoQuality.supportsResponsiveCapture)
        XCTAssertEqual(capability.photoQuality.maximumPhotoWidth * capability.photoQuality.maximumPhotoHeight, 48_771_072)
    }

    func testResultContainsMediaButNoGuidePayload() {
        let result = CaptureResult(
            kind: .photo,
            data: Data([0x01]),
            mode: .photo,
            metadata: ["codec": "heif"]
        )
        XCTAssertEqual(result.data, Data([0x01]))
        XCTAssertNil(result.metadata["guide"])
        XCTAssertNil(result.metadata["overlay"])
    }

    func testAdaptiveFocusStackPlannerUsesBoundedPlansAndNativeFallback() {
        let daylight = AdaptiveFocusStackPlanner.plan(nearSubject: true)
        XCTAssertEqual(daylight.frameCount, 3)
        XCTAssertEqual(daylight.focusOffsets.count, 3)
        XCTAssertTrue(daylight.requiresStableScene)
        XCTAssertFalse(daylight.usesNativeSingleFrame)

        let uncertain = AdaptiveFocusStackPlanner.plan(nearSubject: true, focusConfidence: 0.5)
        XCTAssertEqual(uncertain.frameCount, 5)

        let lowLight = AdaptiveFocusStackPlanner.plan(
            nearSubject: true,
            lowLight: true,
            focusConfidence: 0.2
        )
        XCTAssertEqual(lowLight.frameCount, 7)
        XCTAssertEqual(lowLight.focusOffsets.count, 7)

        let moving = AdaptiveFocusStackPlanner.plan(nearSubject: true, motionScore: 0.8)
        XCTAssertEqual(moving, .nativeSingleFrame)
        let distant = AdaptiveFocusStackPlanner.plan(nearSubject: false)
        XCTAssertEqual(distant, .nativeSingleFrame)
    }

    func testPhotoCapturePayloadPreservesNativeImageAndAuxiliaryValues() throws {
        let payload = PhotoCapturePayload(
            imageData: Data([1, 2, 3]),
            depthData: Data([4]),
            portraitEffectsMatte: Data([5]),
            calibrationData: Data([6]),
            timestampSeconds: 123.5,
            lensPosition: 0.42,
            focusStackPlan: .nativeSingleFrame
        )
        XCTAssertEqual(payload.imageData, Data([1, 2, 3]))
        XCTAssertEqual(payload.depthData, Data([4]))
        XCTAssertEqual(payload.portraitEffectsMatte, Data([5]))
        XCTAssertEqual(payload.calibrationData, Data([6]))
        XCTAssertEqual(payload.timestampSeconds, 123.5)
        XCTAssertEqual(payload.lensPosition, 0.42)
        XCTAssertTrue(payload.nativeOriginalPreserved)
    }

    func testDualCapturePolicyIsCapabilityAndCostGated() {
        let supported = DualCaptureSupportPolicy.evaluate(
            isMultiCamSupported: true,
            hasFrontCamera: true,
            hasBackCamera: true,
            canAddIndependentOutputs: true,
            supportsAudio: true,
            hardwareCost: 0.8,
            systemPressureCost: 0.4
        )
        XCTAssertTrue(supported.isSupported)
        XCTAssertTrue(supported.supportsIndependentVideoOutputs)
        XCTAssertNil(supported.reason)

        let overBudget = DualCaptureSupportPolicy.evaluate(
            isMultiCamSupported: true,
            hasFrontCamera: true,
            hasBackCamera: true,
            canAddIndependentOutputs: true,
            supportsAudio: true,
            hardwareCost: 1.01,
            systemPressureCost: 0
        )
        XCTAssertFalse(overBudget.isSupported)
    }

    func testDualCaptureManifestReportsNonNegativeOffsetsFromSharedEpoch() {
        let manifest = DualCaptureSyncManifest(
            commonStartSeconds: 4,
            frontFirstSampleSeconds: 4,
            backFirstSampleSeconds: 4.033,
            audioFirstSampleSeconds: 4,
            frontFrameCount: 2,
            backFrameCount: 2,
            audioSampleCount: 4,
            frontVideoURL: URL(fileURLWithPath: "/tmp/front.mov"),
            backVideoURL: URL(fileURLWithPath: "/tmp/back.mov"),
            audioURL: URL(fileURLWithPath: "/tmp/audio.m4a")
        )
        XCTAssertEqual(manifest.frontOffsetSeconds, 0, accuracy: 0.0001)
        XCTAssertEqual(manifest.backOffsetSeconds, 0.033, accuracy: 0.0001)
    }
}
