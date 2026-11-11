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

    /// UIMIN1017A: the still aspect is the user's choice again, and it has to come
    /// back after a relaunch. It is stored per mode like the rest of the profile,
    /// so a 16:9 photo preference must not turn portrait into 16:9.
    func testUIMIN1017AStillAspectSurvivesRelaunchPerMode() throws {
        try withURL { url in
            let store = CameraModeSettingsStore(url: url)
            var photo = ShotGuideCaptureSettings.default
            photo.mode = .photo
            photo.photoAspectRatio = .sixteenByNine
            try store.save(CameraModeSettingsProfile(settings: photo))
            var portrait = ShotGuideCaptureSettings.default
            portrait.mode = .portrait
            portrait.photoAspectRatio = .oneByOne
            try store.save(CameraModeSettingsProfile(settings: portrait))

            let reopened = CameraModeSettingsStore(url: url)
            XCTAssertEqual(reopened.profile(for: .photo)?.settings.photoAspectRatio, .sixteenByNine)
            XCTAssertEqual(reopened.profile(for: .portrait)?.settings.photoAspectRatio, .oneByOne)
        }
    }

    /// The field did not exist when older profiles were written. Decoding one must
    /// land on 4:3 rather than fail, and the video aspect it did store must not be
    /// mistaken for the still aspect.
    func testUIMIN1017AProfileWrittenBeforeTheStillAspectExistedDecodesAsFourByThree() throws {
        try withURL { url in
            try Data(#"{"version":1,"lastMode":"photo","modes":{"photo":{"settings":{"mode":"photo","aspectRatio":"16:9"}}}}"#.utf8).write(to: url)
            let settings = try XCTUnwrap(CameraModeSettingsStore(url: url).lastProfile?.settings)
            XCTAssertEqual(settings.photoAspectRatio, .fourByThree)
            XCTAssertEqual(settings.aspectRatio, .sixteenByNine)
        }
    }

    /// Two owners, two fields. Horizon Lock rewrites `aspectRatio` to 4:3/1:1 for
    /// video; if stills shared it, the next video take would wipe the still choice.
    func testUIMIN1017AStillAspectAndVideoAspectAreIndependent() {
        var settings = ShotGuideCaptureSettings.default
        settings.aspectRatio = .sixteenByNine
        settings.photoAspectRatio = .oneByOne
        XCTAssertEqual(settings.aspectRatio, .sixteenByNine)
        XCTAssertEqual(settings.photoAspectRatio, .oneByOne)

        settings.aspectRatio = .fourByThree
        XCTAssertEqual(settings.photoAspectRatio, .oneByOne)
        settings.photoAspectRatio = .fourByThree
        XCTAssertEqual(settings.aspectRatio, .fourByThree)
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
            // `CameraModeSettingsStore` merges a newer default document into an older
            // one, so a key that is absent arrives with its merged default rather than
            // nil. The nil sentinel only survives when the document stores an explicit
            // null -- see the next test. Both resolve to the same stabilization intent,
            // so a merged `.auto` cannot silently drop stabilization for old documents.
            XCTAssertEqual(store.lastProfile?.settings.videoStabilizationChoice, .auto,
                           "An absent field takes the merged default")
            XCTAssertEqual(store.lastProfile?.settings.effectiveVideoStabilizationIntent, .on,
                           "The merged default must still keep stabilization on")
        }
    }

    func testExplicitNullKeepsTheStabilizationMigrationSentinel() throws {
        try withURL { url in
            let data = Data(#"{"version":1,"lastMode":"video","modes":{"video":{"settings":{"mode":"video","frameRate":60,"videoStabilizationChoice":null}}}}"#.utf8)
            try data.write(to: url)
            let store = CameraModeSettingsStore(url: url)
            XCTAssertNil(store.loadError)
            XCTAssertNil(store.lastProfile?.settings.videoStabilizationChoice,
                         "An explicitly stored null must survive the merge")
            XCTAssertEqual(store.lastProfile?.settings.effectiveVideoStabilizationIntent, .on,
                         "The legacy sentinel still keeps stabilization on")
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

    func testREVIEW1111OneUnreadableModeDoesNotResetTheOthers() throws {
        try withURL { url in
            let data = Data(#"{"version":1,"lastMode":"photo","modes":{"video":{"settings":{"mode":"video","frameRate":60}},"photo":{"settings":{"mode":"photo","videoCodec":"removedCodec"}},"gone":{"settings":{"mode":"gone"}}}}"#.utf8)
            try data.write(to: url)
            let store = CameraModeSettingsStore(url: url)
            XCTAssertNil(store.loadError)
            XCTAssertEqual(store.profile(for: .video)?.settings.frameRate, 60, "A readable mode keeps its settings")
            XCTAssertNil(store.profile(for: .photo))
            XCTAssertNil(store.lastProfile, "The last mode was the unreadable one")
            let copies = try FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("mode-settings.corrupt-") }
            XCTAssertEqual(copies.count, 1, "The file as it was is kept before a save rewrites it")
            try store.save(CameraModeSettingsProfile(settings: .default))
            XCTAssertEqual(CameraModeSettingsStore(url: url).profile(for: .video)?.settings.frameRate, 60)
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

/// DSTALE1025: 깊이가 끊긴 뒤에도 스토어가 마지막 프레임을 들고 있으면, 접근성 값이 그것을
/// 살아 있는 깊이로 보고한다(VERIFY1025의 초광각 거짓 통과와 같은 모양). 이용 불가를 알린 시점에
/// 프레임을 버리는지, 그리고 "요청하지 않음(nil)"은 프레임을 지우지 않는지 고정한다.
@MainActor
final class DepthMonitorStoreTests: XCTestCase {
    private func makeSnapshot(fps: Double) -> DepthMonitorSnapshot {
        DepthMonitorSnapshot(
            image: nil, width: 640, height: 480, quality: "high",
            minimumMeters: 0.3, medianMeters: 1.2, maximumMeters: 3.4,
            framesPerSecond: fps, updatedUptime: ProcessInfo.processInfo.systemUptime
        )
    }

    func testDSTALE1025UnavailableDropsTheLastFrame() async {
        let store = DepthMonitorStore()
        store.publish(makeSnapshot(fps: 25))
        await waitUntil { store.snapshot != nil }

        store.publishUnavailable("Back Camera has no depth sensor")
        await waitUntil { store.snapshot == nil }

        XCTAssertNil(store.snapshot, "이용 불가를 알린 뒤에는 마지막 프레임을 남기면 안 된다")
        XCTAssertEqual(store.unavailableReason, "Back Camera has no depth sensor")
    }

    func testDSTALE1025RequestingNoDepthKeepsTheFrame() async {
        let store = DepthMonitorStore()
        store.publish(makeSnapshot(fps: 30))
        await waitUntil { store.snapshot != nil }

        store.publishUnavailable(nil)
        await waitUntil { store.unavailableReason == nil }

        XCTAssertNotNil(store.snapshot, "요청하지 않음(nil)은 이용 불가가 아니므로 프레임을 지우지 않는다")
    }

    private func waitUntil(
        timeout: TimeInterval = 2,
        _ condition: @escaping @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("조건이 \(timeout)초 안에 성립하지 않았다")
    }
}
