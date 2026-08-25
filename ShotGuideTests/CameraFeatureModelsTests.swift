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
        XCTAssertEqual(capability.photoQuality.maximumPhotoWidth * capability.photoQuality.maximumPhotoHeight, 48_762_432)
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
}
