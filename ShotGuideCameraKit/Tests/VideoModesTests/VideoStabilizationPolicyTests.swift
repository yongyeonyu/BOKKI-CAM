import CameraContracts
import XCTest
@testable import VideoModes

final class VideoStabilizationPolicyTests: XCTestCase {
    func testCINLAT1006DormantVideoSettingsCannotDisableFastCinematicPreview() throws {
        do {
            for interval in [0.0, 1.0] {
                for horizon in [false, true] {
                    let carriesRecording = VideoModeStabilizationPolicy.videoDataOutputCarriesRecordingSamples(
                        for: .cinematic, horizonLockEnabled: horizon,
                        timeLapseIntervalSeconds: interval)
                    XCTAssertEqual(carriesRecording, horizon)
                    let requested = try XCTUnwrap(VideoModeStabilizationPolicy.videoDataOutputPreference(
                        for: .cinematic, horizonLockEnabled: horizon, shakeStrength: .high,
                        configured: nil, choice: .action))
                    XCTAssertEqual(VideoModeStabilizationPolicy.previewDataPreference(
                        recordingPreference: requested, carriesRecordingSamples: carriesRecording,
                        previewSized: false, supportsPreviewOptimized: true,
                        supportsLowLatency: true, supportsStandard: true), horizon ? .off : .lowLatency)
                    XCTAssertEqual(VideoModeStabilizationPolicy.videoDataOutputCarriesRecordingSamples(
                        for: .video, horizonLockEnabled: horizon,
                        timeLapseIntervalSeconds: interval),
                        horizon || interval > 0)
                    XCTAssertTrue(VideoModeStabilizationPolicy.videoDataOutputCarriesRecordingSamples(
                        for: .timeLapse, horizonLockEnabled: horizon,
                        timeLapseIntervalSeconds: interval))
                }
            }
        }
        for mode in [CameraMode.photo, .portrait, .slowMotion, .spatialVideo, .dualAspect] {
            XCTAssertFalse(VideoModeStabilizationPolicy.videoDataOutputCarriesRecordingSamples(
                for: mode, horizonLockEnabled: true,
                timeLapseIntervalSeconds: 1))
        }
    }

    // CINLAT1006: Cine must replace a previous Video connection's Auto/High
    // request even when the graph supplies no configured stabilization value.
    func testCINLAT1006CinematicColdAndWarmTransitionsChooseExplicitPreview() throws {
        let configuredValues: [CaptureStabilization?] = [nil, .off, .standard, .cinematic, .auto]
        for configured in configuredValues {
            for choice in VideoStabilizationChoice.allCases {
                let requested = try XCTUnwrap(VideoModeStabilizationPolicy.videoDataOutputPreference(
                    for: .cinematic, horizonLockEnabled: false, shakeStrength: .high,
                    configured: configured, choice: choice))
                XCTAssertEqual(requested, .cinematicExtended)
                XCTAssertEqual(VideoModeStabilizationPolicy.previewDataPreference(
                    recordingPreference: requested, carriesRecordingSamples: false,
                    previewSized: false, supportsPreviewOptimized: true,
                    supportsLowLatency: true, supportsStandard: true), .lowLatency)
                XCTAssertEqual(VideoModeStabilizationPolicy.previewDataPreference(
                    recordingPreference: requested, carriesRecordingSamples: false,
                    previewSized: false, supportsPreviewOptimized: true,
                    supportsLowLatency: false, supportsStandard: true), .standard)
                XCTAssertEqual(VideoModeStabilizationPolicy.previewDataPreference(
                    recordingPreference: requested, carriesRecordingSamples: false,
                    previewSized: true, supportsPreviewOptimized: true,
                    supportsLowLatency: true, supportsStandard: true), .previewOptimized)
                XCTAssertEqual(VideoModeStabilizationPolicy.movieOutputPreference(
                    for: .cinematic, horizonLockEnabled: false, shakeStrength: .high,
                    fallback: configured ?? .auto, choice: choice), .cinematicExtended)
            }
        }
    }

    func testCINLAT1006CinematicHorizonRetainsLevelingAndMoviePolicy() throws {
        for configured: CaptureStabilization? in [nil, .off, .cinematic, .auto] {
            let requested = try XCTUnwrap(VideoModeStabilizationPolicy.videoDataOutputPreference(
                for: .cinematic, horizonLockEnabled: true, shakeStrength: .high,
                configured: configured, choice: .action))
            XCTAssertEqual(requested, .off)
            XCTAssertEqual(VideoModeStabilizationPolicy.previewDataPreference(
                recordingPreference: requested, carriesRecordingSamples: true,
                previewSized: false, supportsPreviewOptimized: true,
                supportsLowLatency: true, supportsStandard: true), .off)
            XCTAssertEqual(VideoModeStabilizationPolicy.movieOutputPreference(
                for: .cinematic, horizonLockEnabled: true, shakeStrength: .high,
                fallback: configured ?? .auto, choice: .action), .cinematicExtended)
        }
    }

    func testCINLAT1006CinematicUnsupportedFastPreviewKeepsExplicitFallback() throws {
        let requested = try XCTUnwrap(VideoModeStabilizationPolicy.videoDataOutputPreference(
            for: .cinematic, horizonLockEnabled: false, shakeStrength: .off,
            configured: nil))
        XCTAssertEqual(VideoModeStabilizationPolicy.previewDataPreference(
            recordingPreference: requested, carriesRecordingSamples: false,
            previewSized: false, supportsPreviewOptimized: true,
            supportsLowLatency: false, supportsStandard: false), .cinematicExtended)
        XCTAssertEqual(VideoModeStabilizationPolicy.previewDataPreference(
            recordingPreference: requested, carriesRecordingSamples: true,
            previewSized: true, supportsPreviewOptimized: true,
            supportsLowLatency: true, supportsStandard: true), .cinematicExtended)
    }

    func testFastPreviewNeverChangesRecordingSamplesOrUnsupportedFormats() {
        for preference in [VideoConnectionStabilizationPreference.cinematicExtended,
                           .cinematicExtendedEnhanced] {
            XCTAssertEqual(VideoModeStabilizationPolicy.previewDataPreference(
                recordingPreference: preference, carriesRecordingSamples: true,
                previewSized: true, supportsPreviewOptimized: true, supportsLowLatency: true,
                supportsStandard: true), preference)
            XCTAssertEqual(VideoModeStabilizationPolicy.previewDataPreference(
                recordingPreference: preference, carriesRecordingSamples: false,
                previewSized: false, supportsPreviewOptimized: true, supportsLowLatency: true), .lowLatency)
            XCTAssertEqual(VideoModeStabilizationPolicy.previewDataPreference(
                recordingPreference: preference, carriesRecordingSamples: false,
                previewSized: true, supportsPreviewOptimized: true, supportsLowLatency: true), .previewOptimized)
            XCTAssertEqual(VideoModeStabilizationPolicy.previewDataPreference(
                recordingPreference: preference, carriesRecordingSamples: false,
                previewSized: false, supportsPreviewOptimized: true, supportsLowLatency: false), preference)
            XCTAssertEqual(VideoModeStabilizationPolicy.previewDataPreference(
                recordingPreference: preference, carriesRecordingSamples: false,
                previewSized: true, supportsPreviewOptimized: false, supportsLowLatency: false,
                supportsStandard: true), .standard)
        }
        for preference in [VideoConnectionStabilizationPreference.off, .standard,
                           .cinematic, .automatic] {
            XCTAssertEqual(VideoModeStabilizationPolicy.previewDataPreference(
                recordingPreference: preference, carriesRecordingSamples: false,
                previewSized: true, supportsPreviewOptimized: true, supportsLowLatency: true), preference)
        }
        XCTAssertEqual(VideoModeStabilizationPolicy.nativePreviewPreference(for: .cinematicExtendedEnhanced),
                       .previewOptimized)
    }

    func testStabilizedSinglePreviewHonorsSelectionMigrationAndHorizonPrecedence() {
        for choice in VideoStabilizationChoice.allCases {
            XCTAssertEqual(VideoModeStabilizationPolicy.requiresStabilizedSingleCameraPreview(
                for: .video, horizonLockEnabled: false, shakeStrength: .high,
                fallback: .auto, choice: choice
            ), choice != .off && choice != .action, "Off must win over a legacy High setting")
            XCTAssertFalse(VideoModeStabilizationPolicy.requiresStabilizedSingleCameraPreview(
                for: .video, horizonLockEnabled: true, shakeStrength: .high,
                fallback: .auto, choice: choice
            ), "The Horizon renderer owns its preview without hardware EIS")
        }
        XCTAssertTrue(VideoModeStabilizationPolicy.requiresStabilizedSingleCameraPreview(
            for: .video, horizonLockEnabled: false, shakeStrength: .off, fallback: .auto
        ), "Migrated Auto also needs stabilized frames")
        XCTAssertFalse(VideoModeStabilizationPolicy.requiresStabilizedSingleCameraPreview(
            for: .video, horizonLockEnabled: false, shakeStrength: .off, fallback: .off
        ))
        for mode in [CameraMode.photo, .portrait, .creator, .dualCapture, .cinematic] {
            XCTAssertFalse(VideoModeStabilizationPolicy.requiresStabilizedSingleCameraPreview(
                for: mode, horizonLockEnabled: false, shakeStrength: .high,
                fallback: .auto, choice: .action
            ), "Creator must be normalized to single Video before enabling this route")
        }
    }

    /// ACTLAT1025: Action keeps its recording algorithm but must not tap the preview stream.
    func testActionKeepsRecordingStabilizationWithoutThePreviewTap() {
        for mode in [CameraMode.video, .creator, .dualCapture] {
            XCTAssertEqual(VideoModeStabilizationPolicy.movieOutputPreference(
                for: mode, horizonLockEnabled: false, shakeStrength: .off,
                fallback: .auto, choice: .action
            ), .automatic, "\(mode) must still request recording stabilization for Action")
        }
        XCTAssertFalse(VideoModeStabilizationPolicy.requiresStabilizedSingleCameraPreview(
            for: .video, horizonLockEnabled: false, shakeStrength: .off,
            fallback: .auto, choice: .action
        ), "The Action viewfinder stays on the native layer")
        XCTAssertTrue(VideoModeStabilizationPolicy.requiresStabilizedSingleCameraPreview(
            for: .video, horizonLockEnabled: false, shakeStrength: .off,
            fallback: .auto, choice: .auto
        ), "Auto keeps the stabilized preview tap")
    }

    func testCreatorAndMultiCameraUseEverySelectedChoiceForBothOutputs() {
        for mode in [CameraMode.video, .creator, .dualCapture] {
            for choice in VideoStabilizationChoice.allCases {
                let expected = VideoModeStabilizationPolicy.preference(for: choice)
                XCTAssertEqual(VideoModeStabilizationPolicy.movieOutputPreference(
                    for: mode, horizonLockEnabled: false, shakeStrength: .off,
                    fallback: .off, choice: choice
                ), expected, "\(mode) must not discard \(choice) in favor of legacy Off")
                XCTAssertEqual(VideoModeStabilizationPolicy.videoDataOutputPreference(
                    for: mode, horizonLockEnabled: false, shakeStrength: .off,
                    configured: .off, choice: choice
                ), expected)
                XCTAssertEqual(VideoModeStabilizationPolicy.videoDataOutputPreference(
                    for: mode, horizonLockEnabled: true, shakeStrength: .high,
                    configured: .auto, choice: choice
                ), .off, "Keep the explicitly unvalidated Horizon hardware combination off")
            }
        }
        for mode in [CameraMode.photo, .portrait, .cinematic, .spatialVideo, .timeLapse] {
            XCTAssertFalse(VideoModeStabilizationPolicy.supportsUserChoice(for: mode))
        }
    }

    func testRequestedEnhancedModeCannotMasqueradeAsActiveStabilization() {
        let inactive = VideoStabilizationStatus(
            requested: .cinematicExtendedEnhanced, connectionSupported: true,
            formatSupported: true, preferredModeRawValue: 5, activeModeRawValue: 0
        )
        XCTAssertTrue(inactive.isSupported)
        XCTAssertFalse(inactive.isApplied, "A preferred request alone does not stabilize the video")
        XCTAssertTrue(VideoStabilizationStatus(
            requested: .cinematicExtendedEnhanced, connectionSupported: true,
            formatSupported: true, preferredModeRawValue: 5, activeModeRawValue: 5
        ).isApplied)
        XCTAssertFalse(VideoStabilizationStatus(
            requested: .cinematicExtendedEnhanced, connectionSupported: true,
            formatSupported: false, preferredModeRawValue: 5, activeModeRawValue: 5
        ).isApplied, "Unsupported formats must remain separately reported")
        for active in [1, 2, 3, 4, 5, 6] {
            XCTAssertTrue(VideoStabilizationStatus(
                requested: .automatic, connectionSupported: true, formatSupported: true,
                preferredModeRawValue: -1, activeModeRawValue: active
            ).isApplied)
        }
        XCTAssertFalse(VideoStabilizationStatus(
            requested: .automatic, connectionSupported: false, formatSupported: false,
            preferredModeRawValue: -1, activeModeRawValue: 0
        ).isApplied)
    }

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
            (.action, .automatic)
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
