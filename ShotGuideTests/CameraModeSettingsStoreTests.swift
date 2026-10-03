import Foundation
import XCTest
import CameraCore
@testable import ShotGuide

@MainActor
final class CameraModeSettingsStoreTests: XCTestCase {
    func testPORTRA1003OldPortraitProfileGetsDedicatedDefaults() throws {
        try withURL { url in
            try Data(#"{"version":1,"lastMode":"portrait","modes":{"portrait":{"settings":{"mode":"portrait","softwareApertureEnabled":false}}}}"#.utf8).write(to: url)
            let settings = try XCTUnwrap(CameraModeSettingsStore(url: url).lastProfile?.settings)
            XCTAssertFalse(settings.softwareApertureEnabled)
            XCTAssertTrue(settings.portraitEffects.backgroundBlurEnabled)
            XCTAssertEqual(settings.portraitEffects.effectiveApertureFNumber, 2.8)
            XCTAssertTrue(settings.portraitEffects.facePriorityEnabled)
        }
    }

    func testPORTRA1003PortraitPreferencesRemainSeparateFromPhotoOnRelaunch() throws {
        try withURL { url in
            let store = CameraModeSettingsStore(url: url)
            var portrait = ShotGuideCaptureSettings.default
            portrait.mode = .portrait
            portrait.portraitEffects.apertureFNumber = 1.8
            portrait.portraitEffects.compositionGuideEnabled = false
            portrait.portraitLightingEffect = .studio
            try store.save(CameraModeSettingsProfile(settings: portrait))
            var photo = ShotGuideCaptureSettings.default
            photo.mode = .photo
            photo.softwareApertureEnabled = false
            photo.simulatedAperture = 8
            try store.save(CameraModeSettingsProfile(settings: photo))
            let reopened = CameraModeSettingsStore(url: url)
            XCTAssertEqual(reopened.profile(for: .portrait)?.settings.portraitEffects.effectiveApertureFNumber, 1.8)
            XCTAssertEqual(reopened.profile(for: .portrait)?.settings.portraitEffects.compositionGuideEnabled, false)
            XCTAssertEqual(reopened.profile(for: .portrait)?.settings.portraitLightingEffect, .studio)
            XCTAssertEqual(reopened.profile(for: .photo)?.settings.simulatedAperture, 8)
            XCTAssertEqual(reopened.profile(for: .photo)?.settings.softwareApertureEnabled, false)
            XCTAssertEqual(reopened.profile(for: .photo)?.settings.portraitLightingEffect, .natural)
        }
    }

    func testCreatorSingleSensorProfileRestoresChosenPhysicalSensor() throws {
        try withURL { url in
            var settings = ShotGuideCaptureSettings.default
            settings.mode = .creator
            settings.creatorSingleSensor = true
            settings.position = .front
            settings.lensID = "physical-front"
            try CameraModeSettingsStore(url: url).save(CameraModeSettingsProfile(settings: settings))
            let restored = try XCTUnwrap(CameraModeSettingsStore(url: url).lastProfile?.settings)
            XCTAssertTrue(restored.isSingleSensorCreator)
            XCTAssertFalse(restored.usesMultiCamSession)
            XCTAssertEqual(restored.position, .front)
            XCTAssertEqual(restored.lensID, "physical-front")
        }
        try withURL { url in
            try Data(#"{"version":1,"lastMode":"creator","modes":{"creator":{"settings":{"mode":"creator"}}}}"#.utf8).write(to: url)
            let restored = try XCTUnwrap(CameraModeSettingsStore(url: url).lastProfile?.settings)
            XCTAssertFalse(restored.isSingleSensorCreator)
            XCTAssertTrue(restored.usesMultiCamSession)
        }
    }

    private func withURL(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try body(directory.appendingPathComponent("mode-settings.json"))
    }

    func testProfilesSurviveRelaunchAndRemainIndependent() throws {
        try withURL { url in
            let store = CameraModeSettingsStore(url: url)
            var photo = ShotGuideCaptureSettings.default
            photo.mode = .photo
            photo.lensID = "photo-sensor"
            photo.manualISO = 320
            photo.focusPoint = CGPoint(x: 0.2, y: 0.7)
            var profile = CameraModeSettingsProfile(settings: photo)
            profile.customLayoutEnabled = true
            profile.customOrder = ["backWide", "front"]
            try store.save(profile)
            var video = photo
            video.mode = .video
            video.lensID = "video-sensor"
            video.frameRate = 60
            video.mirrorFrontCamera = false
            try store.save(CameraModeSettingsProfile(settings: video))
            let reopened = CameraModeSettingsStore(url: url)
            XCTAssertNil(reopened.loadError)
            XCTAssertEqual(reopened.lastProfile?.settings.mode, .video)
            XCTAssertEqual(reopened.profile(for: .video)?.settings.frameRate, 60)
            XCTAssertEqual(reopened.profile(for: .photo)?.settings.mirrorFrontCamera, true,
                           "Selfies default to mirrored without a stored override")
            XCTAssertEqual(reopened.profile(for: .video)?.settings.mirrorFrontCamera, false,
                           "An explicit per-mode override survives relaunch")
            XCTAssertEqual(reopened.profile(for: .photo)?.settings.lensID, "photo-sensor")
            XCTAssertEqual(reopened.profile(for: .photo)?.settings.manualISO, 320)
            XCTAssertNil(reopened.profile(for: .photo)?.settings.focusPoint)
            XCTAssertEqual(reopened.profile(for: .photo)?.customOrder, profile.customOrder)
        }
    }

    func testMissingNewFieldsUseDefaults() throws {
        try withURL { url in
            let data = Data(#"{"version":1,"lastMode":"video","modes":{"video":{"settings":{"mode":"video","frameRate":60}}}}"#.utf8)
            try data.write(to: url)
            let store = CameraModeSettingsStore(url: url)
            XCTAssertNil(store.loadError)
            XCTAssertEqual(store.lastProfile?.settings.frameRate, 60)
            XCTAssertEqual(store.lastProfile?.settings.mirrorFrontCamera, true,
                           "Older profiles without a mirror field use the selfie default")
            XCTAssertEqual(store.lastProfile?.customLayoutEnabled, false)
            XCTAssertNil(store.lastProfile?.settings.videoStabilizationChoice,
                         "Legacy documents keep the nil migration sentinel")
            XCTAssertEqual(store.lastProfile?.settings.effectiveVideoStabilizationChoice, .auto,
                           "The old off strength plus auto fallback resolves to Auto")
        }
    }

    func testCanonicalVideoChoiceSurvivesSettingsStoreRoundTrip() throws {
        try withURL { url in
            var settings = ShotGuideCaptureSettings.default
            settings.mode = .video
            settings.videoStabilizationChoice = .action
            try CameraModeSettingsStore(url: url).save(CameraModeSettingsProfile(settings: settings))
            let reopened = CameraModeSettingsStore(url: url)
            XCTAssertNil(reopened.loadError)
            XCTAssertEqual(reopened.profile(for: .video)?.settings.videoStabilizationChoice, .action)
        }
    }

    func testHorizonProcessingRestorePreferencePersistsInModeProfileJSON() throws {
        try withURL { url in
            var settings = ShotGuideCaptureSettings.default
            settings.mode = .dualCapture
            settings.horizonLockMode = .lock360
            settings.multiCamProcessingMode = .softwareAndHardware
            settings.multiCamProcessingModeBeforeHorizon = .hardwareOnly
            try CameraModeSettingsStore(url: url).save(CameraModeSettingsProfile(settings: settings))

            let reopened = CameraModeSettingsStore(url: url)
            XCTAssertNil(reopened.loadError)
            let persisted = try XCTUnwrap(reopened.profile(for: .dualCapture)?.settings)
            XCTAssertEqual(persisted.multiCamProcessingMode, .softwareAndHardware)
            XCTAssertEqual(persisted.multiCamProcessingModeBeforeHorizon, .hardwareOnly)
            var restoredForLaunch = persisted
            restoredForLaunch.resetHorizonForLaunch()
            XCTAssertEqual(restoredForLaunch.multiCamProcessingMode, .hardwareOnly)
            XCTAssertEqual(restoredForLaunch.horizonLockMode, .off)
        }
    }

    func testPartialNestedProfileMergesDefaultsAndPreservesStoredValues() throws {
        try withURL { url in
            var profile = CameraModeSettingsProfile(settings: .default)
            profile.regionalLUT = RegionalLUTPreference()
            profile.customRectangles = [
                "front": CGRect(x: 0.25, y: 0.5, width: 0.4, height: 0.3)
            ]
            let encoded = try JSONEncoder().encode(CameraModeSettingsStore.Document(
                lastMode: CameraMode.photo.rawValue,
                modes: [CameraMode.photo.rawValue: profile]
            ))
            var root = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            var modes = try XCTUnwrap(root["modes"] as? [String: Any])
            var storedProfile = try XCTUnwrap(modes[CameraMode.photo.rawValue] as? [String: Any])
            var settings = try XCTUnwrap(storedProfile["settings"] as? [String: Any])
            settings["focusPoint"] = NSNull()
            storedProfile["settings"] = settings
            storedProfile["regionalLUT"] = [
                "usesRegions": false,
                "backgroundIdentifier": "stored-background",
                "backgroundIntensity": 0.35
            ]
            storedProfile["customOrder"] = ["front", "backWide"]
            modes[CameraMode.photo.rawValue] = storedProfile
            root["modes"] = modes
            try JSONSerialization.data(withJSONObject: root).write(to: url)

            let store = CameraModeSettingsStore(url: url)
            XCTAssertNil(store.loadError)
            let restored = try XCTUnwrap(store.profile(for: .photo))
            XCTAssertFalse(restored.regionalLUT.usesRegions)
            XCTAssertEqual(restored.regionalLUT.personIdentifier, "identity")
            XCTAssertEqual(restored.regionalLUT.backgroundIdentifier, "stored-background")
            XCTAssertEqual(restored.regionalLUT.personIntensity, 1)
            XCTAssertEqual(restored.regionalLUT.backgroundIntensity, 0.35)
            XCTAssertNil(restored.settings.focusPoint, "An explicit JSON null must stay null")
            XCTAssertEqual(restored.customOrder, ["front", "backWide"])
            XCTAssertEqual(restored.customRectangles["front"], CGRect(x: 0.25, y: 0.5, width: 0.4, height: 0.3))
        }
    }

    func testCorruptionIsPreservedBeforeReplacement() throws {
        try withURL { url in
            let broken = Data("broken".utf8)
            try broken.write(to: url)
            let store = CameraModeSettingsStore(url: url)
            XCTAssertNotNil(store.loadError)
            try store.save(CameraModeSettingsProfile(settings: .default))
            let copies = try FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("mode-settings.corrupt-") }
            XCTAssertEqual(copies.count, 1)
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(copies.first)), broken)
            XCTAssertNil(CameraModeSettingsStore(url: url).loadError)
        }
    }

    func testFutureSchemaIsNeverOverwritten() throws {
        try withURL { url in
            let data = Data(#"{"version":99,"modes":{}}"#.utf8)
            try data.write(to: url)
            let store = CameraModeSettingsStore(url: url)
            XCTAssertThrowsError(try store.save(CameraModeSettingsProfile(settings: .default)))
            XCTAssertEqual(try Data(contentsOf: url), data)
        }
    }
}
