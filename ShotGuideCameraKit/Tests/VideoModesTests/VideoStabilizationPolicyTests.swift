import CameraContracts
import XCTest
@testable import VideoModes

final class VideoStabilizationPolicyTests: XCTestCase {
    func testMovieModesKeepCinematicStabilizationDefaults() {
        for mode in [CameraMode.cinematic, .spatialVideo] {
            XCTAssertEqual(
                VideoModeStabilizationPolicy.movieOutputPreference(
                    for: mode,
                    horizonLockEnabled: false,
                    shakeStrength: .off,
                    fallback: .off
                ),
                .cinematicExtended
            )
        }
    }

    func testHorizonLockTakesPrecedenceOverShakeStabilization() {
        XCTAssertEqual(
            VideoModeStabilizationPolicy.videoDataOutputPreference(
                for: .video,
                horizonLockEnabled: true,
                shakeStrength: .high,
                configured: .cinematic
            ),
            .off
        )
    }

    func testShakeStrengthMapsToHardwareModesForBothOutputs() {
        let expected: [(ShakeStabilizationStrength, VideoConnectionStabilizationPreference)] = [
            (.low, .standard),
            (.medium, .cinematic),
            (.high, .cinematicExtended)
        ]
        for (strength, preference) in expected {
            XCTAssertEqual(
                VideoModeStabilizationPolicy.movieOutputPreference(
                    for: .video,
                    horizonLockEnabled: false,
                    shakeStrength: strength,
                    fallback: .off
                ),
                preference
            )
            XCTAssertEqual(
                VideoModeStabilizationPolicy.videoDataOutputPreference(
                    for: .video,
                    horizonLockEnabled: false,
                    shakeStrength: strength,
                    configured: .off
                ),
                preference
            )
        }
    }

    func testConfiguredPreferenceIsKeptWhenModeOverridesAreInactive() {
        XCTAssertEqual(
            VideoModeStabilizationPolicy.videoDataOutputPreference(
                for: .timeLapse,
                horizonLockEnabled: false,
                shakeStrength: .off,
                configured: .auto
            ),
            .automatic
        )
        XCTAssertNil(
            VideoModeStabilizationPolicy.videoDataOutputPreference(
                for: .photo,
                horizonLockEnabled: false,
                shakeStrength: .off,
                configured: nil
            )
        )
    }

    func testCanonicalChoicesMapToExplicitConnectionModes() {
        let expected: [(VideoStabilizationChoice, VideoConnectionStabilizationPreference)] = [
            (.off, .off), (.auto, .automatic), (.low, .standard),
            (.medium, .cinematic), (.high, .cinematicExtended),
            (.action, .cinematicExtendedEnhanced)
        ]
        for (choice, preference) in expected {
            XCTAssertEqual(VideoModeStabilizationPolicy.preference(for: choice), preference)
            XCTAssertEqual(
                VideoModeStabilizationPolicy.movieOutputPreference(
                    for: .video, horizonLockEnabled: false, shakeStrength: .off,
                    fallback: .auto, choice: choice
                ), preference
            )
        }
        XCTAssertEqual(
            VideoModeStabilizationPolicy.movieOutputPreference(
                for: .cinematic, horizonLockEnabled: false, shakeStrength: .off,
                fallback: .off, choice: .action
            ), .cinematicExtended,
            "Action is a general Video choice and must not alter Cinematic mode."
        )
    }

    func testActionAndHorizonLockIsExplicitlyUnvalidated() {
        XCTAssertEqual(VideoModeStabilizationPolicy.actionHorizonLockStatus(horizonLockEnabled: false), .available)
        guard case let .unsupported(reason) = VideoModeStabilizationPolicy.actionHorizonLockStatus(horizonLockEnabled: true) else {
            return XCTFail("Action+Horizon must report unsupported until validated")
        }
        XCTAssertTrue(reason.localizedCaseInsensitiveContains("not been validated"))
        XCTAssertTrue(reason.localizedCaseInsensitiveContains("existing settings"))
    }

    func testHorizonLockOverridesEveryCanonicalHardwareChoice() {
        for choice in VideoStabilizationChoice.allCases {
            XCTAssertEqual(
                VideoModeStabilizationPolicy.movieOutputPreference(
                    for: .video, horizonLockEnabled: true, shakeStrength: .high,
                    fallback: .cinematic, choice: choice
                ), .off, "Movie output must stay off for Horizon Lock with \(choice)."
            )
            XCTAssertEqual(
                VideoModeStabilizationPolicy.videoDataOutputPreference(
                    for: .video, horizonLockEnabled: true, shakeStrength: .high,
                    configured: .cinematic, choice: choice
                ), .off, "Video data output must stay off for Horizon Lock with \(choice)."
            )
        }
    }
}
