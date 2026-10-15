import CameraContracts
import XCTest
@testable import CameraModesKit

final class CameraModePolicyRegistryTests: XCTestCase {
    func testStandardRegistryOwnsEveryModeExactlyOnce() {
        let descriptors = CameraModePolicyRegistry.standard.descriptors
        // Time lapse and slow motion remain internal capture pipelines, but the
        // product exposes them through Video controls rather than as modes.
        // SPTDEL2801: Spatial Video is no longer a selectable mode.
        let independentlySelectableModes = Set(CameraMode.allCases).subtracting([.timeLapse, .slowMotion, .spatialVideo, .pano])

        XCTAssertEqual(descriptors.map(\.mode).count, independentlySelectableModes.count)
        XCTAssertEqual(Set(descriptors.map(\.mode)), independentlySelectableModes)
        XCTAssertEqual(
            CameraModePolicyRegistry.standard.descriptor(for: .multiPhoto)?.group,
            .multiCamera
        )
        XCTAssertNil(CameraModePolicyRegistry.standard.descriptor(for: .pano))
    }

    func testRegistryRejectsDuplicateMode() {
        let descriptor = CameraModePolicyDescriptor(
            mode: .photo,
            group: .still,
            requirement: .camera
        )

        XCTAssertThrowsError(
            try CameraModePolicyRegistry(validating: [descriptor, descriptor])
        ) { error in
            XCTAssertEqual(error as? CameraModePolicyRegistryError, .duplicateMode(.photo))
        }
    }

    func testAvailableModesPreserveProductOrderAndCapabilityGates() {
        let capability = CaptureCapability(
            hasFrontCamera: true,
            supportsDepth: true,
            supportsSlowMotion: true,
            supportsMultiPhoto: true,
            supportsDualAspect: true,
            supportsCreator: true,
            supportsSpatialVideo: true
        )

        XCTAssertEqual(
            CameraModePolicyRegistry.standard.availableModes(for: capability),
            [
                .video,
                .multiPhoto,
                .dualAspect,
                .creator,
                .photo,
                .portrait
            ]
        )
        XCTAssertFalse(
            CameraModePolicyRegistry.standard.supports(.pano, capability: capability)
        )
        let noCamera = CaptureCapability(supportsPano: true)
        XCTAssertFalse(CameraModePolicyRegistry.standard.supports(.pano, capability: noCamera))
        XCTAssertEqual(CameraModePolicyRegistry.standard.availableModes(for: noCamera), [])
    }

    func testModeSelectionDefaultsPreserveCameraBehavior() {
        var current = CaptureSettings(mode: .video, frameRate: 240, videoCodec: .h264)
        current.position = .front
        current.aspectRatio = .sixteenByNine

        let slowMotion = CameraModePolicyRegistry.standard.settingsBySelecting(
            .slowMotion,
            from: current
        )
        XCTAssertEqual(slowMotion.mode, .slowMotion)
        XCTAssertEqual(slowMotion.width, 1_920)
        XCTAssertEqual(slowMotion.height, 1_080)
        XCTAssertEqual(slowMotion.frameRate, 240)
        XCTAssertTrue(slowMotion.includeAudio)

        let timeLapse = CameraModePolicyRegistry.standard.settingsBySelecting(
            .timeLapse,
            from: current
        )
        XCTAssertEqual(timeLapse.videoCodec, .hevc)
        XCTAssertEqual(timeLapse.frameRate, 30)
        XCTAssertFalse(timeLapse.includeAudio)

        let multiPhoto = CameraModePolicyRegistry.standard.settingsBySelecting(
            .multiPhoto,
            from: current
        )
        XCTAssertEqual(multiPhoto.position, .back)
        XCTAssertEqual(multiPhoto.aspectRatio, .fourByThree)
    }

    func testGraphPlanUsesGroupedModeFamilyPolicy() {
        var settings = CaptureSettings(mode: .creator, position: .front, lensID: "front")
        var plan = CameraModePolicyRegistry.standard.graphPlan(
            settings: settings,
            generation: CaptureGeneration(rawValue: 7),
            secondaryLensID: "back-wide",
            dualAspectUsesIndependentLenses: false
        )
        XCTAssertEqual(plan.signature.family, .multiCam)
        XCTAssertEqual(plan.signature.secondaryLensID, "back-wide")

        settings.mode = .dualAspect
        plan = CameraModePolicyRegistry.standard.graphPlan(
            settings: settings,
            generation: CaptureGeneration(rawValue: 8),
            secondaryLensID: "back-wide",
            dualAspectUsesIndependentLenses: true
        )
        XCTAssertEqual(plan.signature.family, .dualAspect)
        XCTAssertNil(plan.signature.secondaryLensID)

        settings.mode = .multiPhoto
        plan = CameraModePolicyRegistry.standard.graphPlan(
            settings: settings,
            generation: CaptureGeneration(rawValue: 9),
            secondaryLensID: nil,
            dualAspectUsesIndependentLenses: false
        )
        XCTAssertEqual(plan.signature.family, .multiPhoto)
    }

    func testSingleCameraGraphDescriptorPreservesBaselineOutputsForEveryMode() {
        for mode in CameraMode.allCases {
            let descriptor = SingleCameraGraphPolicy.descriptor(
                for: CaptureSettings(mode: mode, includeAudio: true),
                livePhotoEnabled: true,
                enhancedMicrophoneEnabled: false,
                horizonLockEnabled: false
            )

            XCTAssertEqual(descriptor.mode, mode)
            XCTAssertEqual(descriptor.photoOutput, mode != .cinematic, "\(mode)")
            XCTAssertEqual(
                descriptor.movieOutput,
                mode.requiresVideoRecording && mode != .timeLapse,
                "\(mode)"
            )
            XCTAssertFalse(descriptor.videoDataOutput, "\(mode)")
            XCTAssertEqual(descriptor.metadataOutput, mode == .cinematic, "\(mode)")
            XCTAssertEqual(
                descriptor.audioInput,
                mode.requiresVideoRecording ? mode != .timeLapse : true,
                "\(mode)"
            )
        }
    }

    func testSingleCameraGraphDescriptorAccountsForHorizonLockEnhancedAudioAndLivePhoto() {
        let enhanced = SingleCameraGraphPolicy.descriptor(
            for: CaptureSettings(mode: .video),
            livePhotoEnabled: false,
            enhancedMicrophoneEnabled: true,
            horizonLockEnabled: false
        )
        XCTAssertFalse(enhanced.movieOutput)
        XCTAssertTrue(enhanced.videoDataOutput)
        XCTAssertTrue(enhanced.audioInput)

        let horizonVideo = SingleCameraGraphPolicy.descriptor(
            for: CaptureSettings(mode: .video),
            livePhotoEnabled: false,
            enhancedMicrophoneEnabled: false,
            horizonLockEnabled: true
        )
        XCTAssertFalse(horizonVideo.movieOutput)
        XCTAssertTrue(horizonVideo.videoDataOutput)

        let horizonPhoto = SingleCameraGraphPolicy.descriptor(
            for: CaptureSettings(mode: .photo),
            livePhotoEnabled: false,
            enhancedMicrophoneEnabled: false,
            horizonLockEnabled: true
        )
        XCTAssertTrue(horizonPhoto.photoOutput)
        XCTAssertFalse(horizonPhoto.movieOutput)
        XCTAssertTrue(horizonPhoto.videoDataOutput)
        XCTAssertFalse(horizonPhoto.audioInput)

        let livePhoto = SingleCameraGraphPolicy.descriptor(
            for: CaptureSettings(mode: .photo),
            livePhotoEnabled: true,
            enhancedMicrophoneEnabled: false,
            horizonLockEnabled: false
        )
        XCTAssertTrue(livePhoto.audioInput)
    }
}

extension CameraModePolicyRegistryTests {
    func testCRTFX1015AAudioTopologyChangesStopWhileEquivalentGraphsStayWarm() {
        func graph(_ mode: CameraMode, audio: Bool = true, live: Bool = false,
                   shared: Bool = false) -> SingleCameraGraphDescriptor {
            var settings = CaptureSettings()
            settings.mode = mode
            settings.includeAudio = audio
            return SingleCameraGraphPolicy.descriptor(for: settings, livePhotoEnabled: live,
                enhancedMicrophoneEnabled: false, horizonLockEnabled: false, sharesMovieData: shared)
        }
        let photo = graph(.photo)
        // Single-sensor Creator is normalized to video by the app's adapter.
        let creator60 = graph(.video, shared: true)
        let video30 = graph(.video)
        for (from, to) in [(photo, creator60), (creator60, photo),
                           (video30, creator60), (creator60, video30),
                           (graph(.photo, live: true), creator60),
                           (graph(.cinematic), video30)] {
            XCTAssertTrue(SingleCameraGraphPolicy.requiresStoppedAudioTransition(from: from, to: to))
        }
        for (from, to) in [(photo, photo), (creator60, creator60), (video30, video30),
                           (graph(.photo), graph(.video, audio: false, shared: true))] {
            XCTAssertFalse(SingleCameraGraphPolicy.requiresStoppedAudioTransition(from: from, to: to))
        }
    }
}
