import CameraContracts
import CameraModesKit
import XCTest

final class VideoLookPolicyTests: XCTestCase {
    private let plain = VideoLookTraits(hasEffect: true, isThreeDimensional: true, styleGradesLive: nil, isPhotoOnly: false)
    /// Grain or colour noise: a style the shader grades per pixel (VIDGRAIN1112).
    private let grain = VideoLookTraits(hasEffect: true, isThreeDimensional: true, styleGradesLive: true, isPhotoOnly: false)
    /// A style that smooths or draws (STYLIZE1102).
    private let painted = VideoLookTraits(hasEffect: true, isThreeDimensional: true, styleGradesLive: false, isPhotoOnly: false)
    private let photoOnly = VideoLookTraits(hasEffect: true, isThreeDimensional: true, styleGradesLive: nil, isPhotoOnly: true)
    private let photoOnlyPainted = VideoLookTraits(hasEffect: true, isThreeDimensional: true, styleGradesLive: false, isPhotoOnly: true)
    private let noEffect = VideoLookTraits(hasEffect: false, isThreeDimensional: true, styleGradesLive: nil, isPhotoOnly: false)
    private let oneD = VideoLookTraits(hasEffect: true, isThreeDimensional: false, styleGradesLive: nil, isPhotoOnly: false)

    private func take(
        _ mode: CameraMode = .video, singleSensorCreator: Bool = false, sharedDualAspect: Bool = false,
        device: Bool = true, composes: Bool = true, interval: Double = 0, proRes: Bool = false,
        hdr: Bool = false, intensity: Double = 1, horizon: Bool = false, regional: Bool = false, aperture: Bool = false
    ) -> VideoLookTake {
        VideoLookTake(
            mode: mode, isSingleSensorCreator: singleSensorCreator, dualAspectSharesOneSensor: sharedDualAspect,
            deviceAllowsLiveGrade: device, composesPiPInRealtime: composes, timeLapseIntervalSeconds: interval,
            isProRes: proRes, hdrEnabled: hdr, intensity: intensity, horizonLockEnabled: horizon,
            hasRegionalLUT: regional, hasSoftwareAperture: aperture)
    }

    // MARK: canGradeLive (VIDLIVE1112 / VIDGRAIN1112)

    func testCanGradeLiveTruthTable() {
        for hasEffect in [true, false] {
            for threeD in [true, false] {
                for style in [Bool?.none, true, false] {
                    for photo in [true, false] {
                        let look = VideoLookTraits(
                            hasEffect: hasEffect, isThreeDimensional: threeD, styleGradesLive: style, isPhotoOnly: photo)
                        XCTAssertEqual(
                            VideoLookPolicy.canGradeLive(look),
                            hasEffect && threeD && style != false && !photo, "\(look)")
                    }
                }
            }
        }
    }

    // MARK: gradesAfterTake (VIDSTYLE1112)

    func testOnlyAPaintedLookGradesAfterTheTake() {
        func after(_ look: VideoLookTraits, interval: Double = 0, proRes: Bool = false) -> Bool {
            VideoLookPolicy.gradesAfterTake(look, timeLapseIntervalSeconds: interval, isProRes: proRes)
        }
        XCTAssertTrue(after(painted))
        XCTAssertFalse(after(plain), "a look with no style grades live instead")
        XCTAssertFalse(after(grain), "a per-pixel style grades live instead")
        XCTAssertFalse(after(photoOnlyPainted), "a photo-only look is fixed to the frame")
        XCTAssertFalse(after(VideoLookTraits(hasEffect: false, isThreeDimensional: true, styleGradesLive: false, isPhotoOnly: false)))
        XCTAssertFalse(after(VideoLookTraits(hasEffect: true, isThreeDimensional: false, styleGradesLive: false, isPhotoOnly: false)))
        XCTAssertFalse(after(painted, interval: 1), "not Time-lapse")
        XCTAssertFalse(after(painted, proRes: true), "not ProRes")
        XCTAssertTrue(after(painted, interval: -1), "a negative interval is no Time-lapse")
    }

    func testWorksInVideoIsLiveOrAfterTheTake() {
        func works(_ look: VideoLookTraits, interval: Double = 0, proRes: Bool = false) -> Bool {
            VideoLookPolicy.worksInVideo(look, timeLapseIntervalSeconds: interval, isProRes: proRes)
        }
        XCTAssertTrue(works(plain))
        XCTAssertTrue(works(grain))
        XCTAssertTrue(works(painted))
        // The mark for a live look does not depend on the take's settings; a painted look's does.
        XCTAssertTrue(works(plain, interval: 1, proRes: true))
        XCTAssertFalse(works(painted, interval: 1))
        XCTAssertFalse(works(painted, proRes: true))
        XCTAssertFalse(works(photoOnly))
        XCTAssertFalse(works(photoOnlyPainted))
        XCTAssertFalse(works(noEffect))
        XCTAssertFalse(works(oneD))
    }

    // MARK: isSingleCameraLiveMode (DALIVE1107)

    func testSingleCameraLiveModeTruthTable() {
        for mode in [CameraMode.video, .dualAspect, .creator, .dualCapture, .cinematic, .slowMotion, .timeLapse] {
            for single in [true, false] {
                for shared in [true, false] {
                    XCTAssertEqual(
                        VideoLookPolicy.isSingleCameraLiveMode(
                            mode: mode, isSingleSensorCreator: single, dualAspectSharesOneSensor: shared),
                        mode == .video || single || (mode == .dualAspect && shared),
                        "\(mode.rawValue) single=\(single) shared=\(shared)")
                }
            }
        }
    }

    // MARK: gradesLive (SAVEHW1101)

    func testGradesLiveNeedsEveryCondition() {
        XCTAssertTrue(VideoLookPolicy.gradesLive(plain, take: take()))
        XCTAssertTrue(VideoLookPolicy.gradesLive(grain, take: take()))
        XCTAssertFalse(VideoLookPolicy.gradesLive(painted, take: take()))
        XCTAssertFalse(VideoLookPolicy.gradesLive(photoOnly, take: take()))
        XCTAssertFalse(VideoLookPolicy.gradesLive(noEffect, take: take()))
        XCTAssertFalse(VideoLookPolicy.gradesLive(oneD, take: take()))
        XCTAssertFalse(VideoLookPolicy.gradesLive(plain, take: take(device: false)), "HWGATE1105")
        XCTAssertFalse(VideoLookPolicy.gradesLive(plain, take: take(interval: 1)), "Time-lapse excluded")
        XCTAssertFalse(VideoLookPolicy.gradesLive(plain, take: take(proRes: true)), "ProRes excluded")
        XCTAssertFalse(VideoLookPolicy.gradesLive(plain, take: take(regional: true)))
        XCTAssertFalse(VideoLookPolicy.gradesLive(plain, take: take(aperture: true)))
        // Horizon is not this rule's condition; the session decides it separately.
        XCTAssertTrue(VideoLookPolicy.gradesLive(plain, take: take(horizon: true)))
        XCTAssertTrue(VideoLookPolicy.gradesLive(plain, take: take(composes: false)))
    }

    func testHDRNeedsTheFullLook() {
        XCTAssertTrue(VideoLookPolicy.gradesLive(plain, take: take(hdr: true, intensity: 1)))
        XCTAssertFalse(VideoLookPolicy.gradesLive(plain, take: take(hdr: true, intensity: 0.99)))
        XCTAssertFalse(VideoLookPolicy.gradesLive(plain, take: take(hdr: true, intensity: 0)))
        XCTAssertTrue(VideoLookPolicy.gradesLive(plain, take: take(hdr: false, intensity: 0.5)))
    }

    // MARK: multiCameraGradesLive (MULTILUT1103)

    func testMultiCameraNeedsRealtimeCompositionAndNoHorizon() {
        func multi(
            _ look: VideoLookTraits, composes: Bool = true, horizon: Bool = false,
            regional: Bool = false, aperture: Bool = false
        ) -> Bool {
            VideoLookPolicy.multiCameraGradesLive(
                look, composesPiPInRealtime: composes, horizonLockEnabled: horizon,
                hasRegionalLUT: regional, hasSoftwareAperture: aperture)
        }
        XCTAssertTrue(multi(plain))
        XCTAssertTrue(multi(grain))
        XCTAssertFalse(multi(plain, composes: false))
        XCTAssertFalse(multi(plain, horizon: true))
        XCTAssertFalse(multi(plain, regional: true))
        XCTAssertFalse(multi(plain, aperture: true))
        XCTAssertFalse(multi(painted))
        XCTAssertFalse(multi(photoOnly))
        XCTAssertFalse(multi(noEffect))
        XCTAssertFalse(multi(oneD))
    }

    // MARK: applies (VIDLIVE1112)

    func testPlainVideoAppliesALiveLookOrAPaintedLookAfterTheTake() {
        XCTAssertTrue(VideoLookPolicy.applies(plain, take: take(.video)))
        XCTAssertTrue(VideoLookPolicy.applies(painted, take: take(.video)), "VIDSTYLE1112")
        XCTAssertFalse(VideoLookPolicy.applies(photoOnly, take: take(.video)))
        XCTAssertFalse(VideoLookPolicy.applies(photoOnlyPainted, take: take(.video)))
        XCTAssertFalse(VideoLookPolicy.applies(plain, take: take(.video, proRes: true)))
        XCTAssertFalse(VideoLookPolicy.applies(painted, take: take(.video, proRes: true)))
        XCTAssertFalse(VideoLookPolicy.applies(plain, take: take(.video, interval: 2)))
        XCTAssertFalse(VideoLookPolicy.applies(painted, take: take(.video, interval: 2)))
        XCTAssertFalse(VideoLookPolicy.applies(plain, take: take(.video, device: false)))
        XCTAssertFalse(VideoLookPolicy.applies(plain, take: take(.video, hdr: true, intensity: 0.5)))
        XCTAssertFalse(VideoLookPolicy.applies(plain, take: take(.video, regional: true)))
        XCTAssertFalse(VideoLookPolicy.applies(plain, take: take(.video, aperture: true)))
        // A painted look is graded after the take, so the live-only conditions do not block it.
        XCTAssertTrue(VideoLookPolicy.applies(painted, take: take(.video, device: false, hdr: true, intensity: 0.5)))
        XCTAssertTrue(VideoLookPolicy.applies(painted, take: take(.video, regional: true, aperture: true)))
    }

    func testPaintedLookAfterTheTakeIsPlainVideoOnly() {
        // DALIVE1107: one-lens Dual Aspect and a Creator single sensor grade live, but have no after-take grade.
        XCTAssertTrue(VideoLookPolicy.applies(plain, take: take(.dualAspect, sharedDualAspect: true)))
        XCTAssertFalse(VideoLookPolicy.applies(painted, take: take(.dualAspect, sharedDualAspect: true)))
        XCTAssertTrue(VideoLookPolicy.applies(plain, take: take(.creator, singleSensorCreator: true)))
        XCTAssertFalse(VideoLookPolicy.applies(painted, take: take(.creator, singleSensorCreator: true)))
        // A single-sensor take does not need realtime composition.
        XCTAssertTrue(VideoLookPolicy.applies(plain, take: take(.creator, singleSensorCreator: true, composes: false)))
    }

    func testMultiCameraAppliesOnlyWhereThePhoneComposesLive() {
        for mode in [CameraMode.dualCapture, .creator] {
            XCTAssertTrue(VideoLookPolicy.applies(plain, take: take(mode)), mode.rawValue)
            XCTAssertFalse(VideoLookPolicy.applies(plain, take: take(mode, composes: false)), mode.rawValue)
            XCTAssertFalse(VideoLookPolicy.applies(plain, take: take(mode, horizon: true)), mode.rawValue)
            XCTAssertFalse(VideoLookPolicy.applies(plain, take: take(mode, regional: true)), mode.rawValue)
            XCTAssertFalse(VideoLookPolicy.applies(plain, take: take(mode, aperture: true)), mode.rawValue)
            XCTAssertFalse(VideoLookPolicy.applies(painted, take: take(mode)), mode.rawValue)
            XCTAssertFalse(VideoLookPolicy.applies(photoOnly, take: take(mode)), mode.rawValue)
            // The single-camera conditions (device frame-rate gate, ProRes, HDR intensity) are not Multi Camera's.
            XCTAssertTrue(
                VideoLookPolicy.applies(plain, take: take(mode, device: false, proRes: true, hdr: true, intensity: 0.5)),
                mode.rawValue)
        }
    }

    func testCinematicAndTwoLensDualAspectNeverApplyALook() {
        for mode in [CameraMode.cinematic, .dualAspect, .slowMotion, .timeLapse] {
            for look in [plain, grain, painted] {
                XCTAssertFalse(VideoLookPolicy.applies(look, take: take(mode)), "\(mode.rawValue) \(look)")
            }
        }
    }
}

/// LOGFILM1122
final class VideoLogLookPolicyTests: XCTestCase {
    private func logTake(baked: Bool, proRes: Bool = true, mode: CameraMode = .video) -> VideoLookTake {
    VideoLookTake(
        mode: mode, isSingleSensorCreator: false, dualAspectSharesOneSensor: false, deviceAllowsLiveGrade: true,
        composesPiPInRealtime: true, timeLapseIntervalSeconds: 0, isProRes: proRes, hdrEnabled: false, intensity: 1,
        horizonLockEnabled: false, hasRegionalLUT: false, hasSoftwareAperture: false,
        sourceIsLog: true, logLookBaked: baked)
}

    private let plainLook = VideoLookTraits(hasEffect: true, isThreeDimensional: true, styleGradesLive: nil, isPhotoOnly: false)
    private let paintedLook = VideoLookTraits(hasEffect: true, isThreeDimensional: true, styleGradesLive: false, isPhotoOnly: false)

func testALogOriginalShowsTheLookAndNeverGradesTheFile() {
    let take = logTake(baked: false)
    XCTAssertTrue(VideoLookPolicy.applies(plainLook, take: take))
    XCTAssertTrue(VideoLookPolicy.monitorsLog(plainLook, take: take))
    // ProRes or not, the file is the camera's Log picture.
    XCTAssertFalse(VideoLookPolicy.gradesLive(plainLook, take: take))
    XCTAssertFalse(VideoLookPolicy.gradesLive(plainLook, take: logTake(baked: false, proRes: false)))
    // A look that needs neighbouring pixels cannot be monitored, and is not graded after a Log take either.
    XCTAssertFalse(VideoLookPolicy.applies(paintedLook, take: take))
}

func testABakedLogLookFollowsTheLiveGradeRules() {
    XCTAssertTrue(VideoLookPolicy.gradesLive(plainLook, take: logTake(baked: true, proRes: false)))
    XCTAssertTrue(VideoLookPolicy.applies(plainLook, take: logTake(baked: true, proRes: false)))
    // LOGLIVE1124: Apple Log is ProRes 4:2:2, and a baked look is graded live on it.
    XCTAssertTrue(VideoLookPolicy.gradesLive(plainLook, take: logTake(baked: true, proRes: true)))
    XCTAssertTrue(VideoLookPolicy.applies(plainLook, take: logTake(baked: true, proRes: true)))
    // A look that needs neighbouring pixels still cannot be graded live, so it does not apply.
    XCTAssertFalse(VideoLookPolicy.applies(paintedLook, take: logTake(baked: true, proRes: true)))
    XCTAssertFalse(VideoLookPolicy.monitorsLog(plainLook, take: logTake(baked: true)))
}

func testLogLooksAreAPlainVideoFeature() {
    XCTAssertFalse(VideoLookPolicy.applies(plainLook, take: logTake(baked: false, mode: .dualCapture)))
    var lapse = logTake(baked: false)
    lapse.timeLapseIntervalSeconds = 2
    XCTAssertFalse(VideoLookPolicy.applies(plainLook, take: lapse))
}
}
