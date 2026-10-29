import CameraContracts
import XCTest
@testable import CameraModesKit

/// LIBDEV1028C: the single-camera microphone rules, checked without a phone.
final class SingleCameraAudioPolicyTests: XCTestCase {
    // MARK: Layout (FIX26-1028: Cinematic crashed on a stale Stereo tag)

    func testANonFOAInputAlwaysGetsUnknown() {
        for mode in CameraMode.allCases {
            XCTAssertEqual(SingleCameraAudioPolicy.layout(inputUsesFirstOrderAmbisonics: false, mode: mode), .unknown,
                           mode.rawValue)
        }
    }

    func testFOAIsStereoForCinematicAndAmbisonicsOtherwise() {
        XCTAssertEqual(SingleCameraAudioPolicy.layout(inputUsesFirstOrderAmbisonics: true, mode: .cinematic), .stereo)
        for mode in [CameraMode.photo, .portrait, .video, .timeLapse] {
            XCTAssertEqual(SingleCameraAudioPolicy.layout(inputUsesFirstOrderAmbisonics: true, mode: mode),
                           .firstOrderAmbisonics, mode.rawValue)
        }
    }

    // MARK: Input mode

    func testFOAOnlyOutsideVideoWithoutAirPodsAndWhenSupported() {
        XCTAssertTrue(SingleCameraAudioPolicy.inputWantsFirstOrderAmbisonics(
            singleCameraModeIsVideo: false, externalRouteActive: false, supported: true))
        XCTAssertFalse(SingleCameraAudioPolicy.inputWantsFirstOrderAmbisonics(
            singleCameraModeIsVideo: true, externalRouteActive: false, supported: true))
        XCTAssertFalse(SingleCameraAudioPolicy.inputWantsFirstOrderAmbisonics(
            singleCameraModeIsVideo: false, externalRouteActive: true, supported: true))
        XCTAssertFalse(SingleCameraAudioPolicy.inputWantsFirstOrderAmbisonics(
            singleCameraModeIsVideo: false, externalRouteActive: false, supported: false))
    }

    /// The Cinematic route refresh keeps FOA, so the layout it syncs before commit stays Stereo.
    func testCinematicRouteRefreshKeepsFOAAndStereo() {
        XCTAssertTrue(SingleCameraAudioPolicy.refreshesMicrophoneRoute(singleCameraModeIsVideo: false, mode: .cinematic))
        let foa = SingleCameraAudioPolicy.inputWantsFirstOrderAmbisonics(
            singleCameraModeIsVideo: false, externalRouteActive: false, supported: true)
        XCTAssertEqual(SingleCameraAudioPolicy.layout(inputUsesFirstOrderAmbisonics: foa, mode: .cinematic), .stereo)
    }

    // MARK: Movie audio under an external route (AIRPODS1028)

    func testTheMovieCarriesCaptureAudioOnlyWithoutAnExternalRoute() {
        XCTAssertTrue(SingleCameraAudioPolicy.movieCarriesCaptureAudio(includeAudio: true, externalRouteActive: false))
        XCTAssertFalse(SingleCameraAudioPolicy.movieCarriesCaptureAudio(includeAudio: true, externalRouteActive: true))
        XCTAssertFalse(SingleCameraAudioPolicy.movieCarriesCaptureAudio(includeAudio: false, externalRouteActive: false))
    }

    // MARK: Direction and route refresh

    func testDirectionAndRouteRefreshFollowTheRecordingKind() {
        XCTAssertTrue(SingleCameraAudioPolicy.appliesMicrophoneDirection(singleCameraModeIsVideo: true))
        XCTAssertFalse(SingleCameraAudioPolicy.appliesMicrophoneDirection(singleCameraModeIsVideo: false))
        XCTAssertTrue(SingleCameraAudioPolicy.refreshesMicrophoneRoute(singleCameraModeIsVideo: true, mode: .creator))
        XCTAssertFalse(SingleCameraAudioPolicy.refreshesMicrophoneRoute(singleCameraModeIsVideo: false, mode: .photo))
    }
}
