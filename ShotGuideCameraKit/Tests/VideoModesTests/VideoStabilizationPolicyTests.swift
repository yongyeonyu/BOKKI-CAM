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
}
