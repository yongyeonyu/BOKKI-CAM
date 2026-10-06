import Foundation
import CameraCore
import XCTest
@testable import ShotGuide

final class RideHUDRecordingOutputTests: XCTestCase {
    func testHUDSAV1005ActivationAddsSavedHUDAndKeepsCaptureQuality() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .dualCapture
        settings.rideHUDDerivedOutput = .originalsOnly
        let resolution = settings.videoResolution
        let frameRate = settings.frameRate
        let codec = settings.videoCodec
        let storage = settings.outputStoragePolicy
        settings.setRideHUDEnabledForRecording(true)
        XCTAssertTrue(settings.rideHUDEnabled)
        XCTAssertEqual(settings.rideHUDDerivedOutput, .synchronizedHUD)
        XCTAssertEqual(settings.videoResolution, resolution)
        XCTAssertEqual(settings.frameRate, frameRate)
        XCTAssertEqual(settings.videoCodec, codec)
        XCTAssertEqual(settings.outputStoragePolicy, storage)
        settings.setRideHUDEnabledForRecording(false)
        XCTAssertFalse(settings.rideHUDEnabled)
        XCTAssertEqual(settings.rideHUDDerivedOutput, .synchronizedHUD)
        XCTAssertEqual(ShotGuideCaptureSettings.default.rideHUDDerivedOutput, .synchronizedHUD)
    }

    func testHUDSAV1005LegacyModeProfileCannotRestorePreviewOnlyDefault() throws {
        let suite = "HUDSAV1005-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .dualCapture
        settings.rideHUDEnabled = true
        settings.rideHUDDerivedOutput = .originalsOnly
        let profile = CameraModeSettingsProfile(settings: settings)
        let data = try JSONEncoder().encode(profile)
        var restored = try JSONDecoder().decode(CameraModeSettingsProfile.self, from: data).settings
        restored.restoreRideHUDRecordingOutputPreference(defaults: defaults)
        XCTAssertTrue(restored.rideHUDEnabled)
        XCTAssertEqual(restored.rideHUDDerivedOutput, .synchronizedHUD)
        XCTAssertEqual(restored.videoResolution, settings.videoResolution)
        XCTAssertEqual(restored.dualFrontFrameRate, settings.dualFrontFrameRate)
        XCTAssertEqual(restored.dualBackFrameRate, settings.dualBackFrameRate)
        XCTAssertEqual(restored.videoCodec, settings.videoCodec)
        XCTAssertFalse(defaults.bool(forKey: RideHUDRecordingOutputPreferences.explicitSelectionKey(for: .dualCapture)))
    }

    func testHUDSAV1005ExplicitPreviewOnlyChoiceIsScopedAndTestWritesAreSuppressed() throws {
        let suite = "HUDSAV1005-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        RideHUDRecordingOutputPreferences.recordExplicitSelection(for: .dualCapture,
            defaults: defaults, persists: false)
        XCTAssertFalse(defaults.bool(forKey: RideHUDRecordingOutputPreferences.explicitSelectionKey(for: .dualCapture)))
        RideHUDRecordingOutputPreferences.recordExplicitSelection(for: .dualCapture,
            defaults: defaults, persists: true)
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .dualCapture
        settings.rideHUDEnabled = true
        settings.rideHUDDerivedOutput = .originalsOnly
        settings.restoreRideHUDRecordingOutputPreference(defaults: defaults)
        XCTAssertEqual(settings.rideHUDDerivedOutput, .originalsOnly)
        settings.mode = .dualAspect
        settings.restoreRideHUDRecordingOutputPreference(defaults: defaults)
        XCTAssertEqual(settings.rideHUDDerivedOutput, .synchronizedHUD)
        settings.rideHUDEnabled = false
        settings.rideHUDDerivedOutput = .originalsOnly
        settings.restoreRideHUDRecordingOutputPreference(defaults: defaults)
        XCTAssertEqual(settings.rideHUDDerivedOutput, .originalsOnly)
    }

}
