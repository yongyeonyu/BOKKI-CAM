import DeviceHealthKit
import CameraContracts
import CameraMediaProcessing
import Foundation
import LUTKit
import XCTest
import UIKit
@testable import ShotGuide

final class DeferredCaptureProcessingTests: XCTestCase {
    func testPIPBG1003ACompositionJournalKeepsLayoutQualityAndLegacyDefaults() throws {
        let directory = URL(fileURLWithPath: "/captures/pip-bg")
        var configuration = MultiCamPreviewConfiguration.backMain
        let samples = [PiPVideoLayoutSample(mediaSeconds: 0, configuration: configuration)]
        let job = DeferredCaptureJob(directory: directory, originalVideoURLs: [directory.appendingPathComponent("back.mov"), directory.appendingPathComponent("front.mov")],
            backgroundCompositionEnabled: false, pipLayoutTimeline: samples,
            realtimeCompositionURL: directory.appendingPathComponent("live.mov"), compositionVideoBitRate: 12_000_000,
            realtimeCompositionHostStartSeconds: 100.25,
            finalMixHostStartSeconds: 100.30,
            pipConfiguration: configuration)
        let encoded = try JSONEncoder().encode(job)
        let restored = try JSONDecoder().decode(DeferredCaptureJob.self, from: encoded)
        XCTAssertFalse(restored.backgroundCompositionEnabled)
        XCTAssertEqual(restored.compositionVideoBitRate, 12_000_000)
        XCTAssertEqual(restored.realtimeCompositionURL, job.realtimeCompositionURL)
        XCTAssertEqual(restored.realtimeCompositionHostStartSeconds, 100.25)
        XCTAssertEqual(restored.finalMixHostStartSeconds, 100.30)
        XCTAssertEqual(restored.pipLayoutTimeline.count, 1)
        configuration.pipMask = .circle
        XCTAssertEqual(PiPVideoLayoutSample.configuration(at: 0, samples: restored.pipLayoutTimeline, fallback: configuration).pipMask, job.pipConfiguration?.pipMask)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        for key in ["backgroundCompositionEnabled", "pipLayoutTimeline", "realtimeCompositionURL", "compositionVideoBitRate", "realtimeCompositionHostStartSeconds", "finalMixHostStartSeconds"] { object.removeValue(forKey: key) }
        let legacy = try JSONDecoder().decode(DeferredCaptureJob.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(legacy.backgroundCompositionEnabled)
        XCTAssertTrue(legacy.pipLayoutTimeline.isEmpty)
        XCTAssertNil(legacy.realtimeCompositionURL)
        XCTAssertNil(legacy.compositionVideoBitRate)
        XCTAssertNil(legacy.realtimeCompositionHostStartSeconds)
        XCTAssertNil(legacy.finalMixHostStartSeconds)
    }

    func testLUTFST1011PublicationIntentRoundTripsAndLegacyDefaultsToOriginals() throws {
        let directory = URL(fileURLWithPath: "/captures/final-only")
        let source = directory.appendingPathComponent("source.mov")
        let job = DeferredCaptureJob(
            directory: directory,
            originalVideoURLs: [source],
            publishOriginalToPhotos: false
        )
        let data = try JSONEncoder().encode(job)
        let restored = try JSONDecoder().decode(DeferredCaptureJob.self, from: data)
        XCTAssertEqual(restored.publishOriginalToPhotos, false)
        XCTAssertFalse(restored.publishesOriginalsToPhotos)

        var legacyObject = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacyObject.removeValue(forKey: "publishOriginalToPhotos")
        let legacy = try JSONDecoder().decode(
            DeferredCaptureJob.self,
            from: JSONSerialization.data(withJSONObject: legacyObject)
        )
        XCTAssertNil(legacy.publishOriginalToPhotos)
        XCTAssertTrue(legacy.publishesOriginalsToPhotos)
    }

    func testLUTFST1011FinalOnlySourceSaveKeepsLocalCaptureAndDoesNotPromotePolicy() async throws {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let directory = support.appendingPathComponent(
            "ShotGuide/LUTFST1011-video-\(UUID().uuidString)", isDirectory: true
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.mov")
        let sourceBytes = Data("local raw capture".utf8)
        try sourceBytes.write(to: source)
        let job = DeferredCaptureJob(
            directory: directory,
            originalVideoURLs: [source],
            storagePolicy: .processedOnly,
            publishOriginalToPhotos: false
        )
        try await DeferredCaptureProcessing.shared.enqueue(job)

        let identifiers = try await DeferredCaptureProcessing.shared.saveOriginals(jobID: job.id)
        XCTAssertTrue(identifiers.isEmpty)
        XCTAssertEqual(try Data(contentsOf: source), sourceBytes)

        let journalURL = directory.appendingPathComponent("deferred-processing.json")
        let stored = try JSONDecoder().decode(DeferredCaptureJob.self, from: Data(contentsOf: journalURL))
        XCTAssertEqual(stored.storagePolicy, .processedOnly)
        XCTAssertEqual(stored.publishOriginalToPhotos, false)
        XCTAssertTrue(stored.photoIdentifiers.isEmpty)
    }

    // REVIEW1117-SAVE Q3: a saved original or final the user later deleted in Photos is done, not pending; it must
    // not be saved again at every launch (PHOTODEL1116 does the same for photos).
    func testREVIEW1117VideoDeletedInPhotosIsNotSavedAgain() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("REVIEW1117-video-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.mov")
        try Data("a recorded take".utf8).write(to: source)
        let job = DeferredCaptureJob(
            directory: directory, originalVideoURLs: [source], storagePolicy: .originalAndProcessed,
            photoIdentifiers: [source.path: "deleted-by-user"]
        )
        await DeferredCaptureProcessing.shared.setAssetExistsOverride { _ in false }
        defer { Task { await DeferredCaptureProcessing.shared.setAssetExistsOverride(nil) } }
        let updates = try await DeferredCaptureProcessing.shared.saveArtifacts(
            [source], kind: .video, job: job, naming: .original)
        XCTAssertEqual(updates[source.path], "deleted-by-user")
    }

    // SPEED11130 S5: a stage that took its job before the Photos transaction must not write a stage that
    // checkpointed meanwhile back out of the journal when it records the new identifiers.
    func testSPEED11130PhotoIdentifierCheckpointKeepsProgressSavedDuringTheTransaction() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SPEED11130-S5-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.mov")
        try Data("a recorded take".utf8).write(to: source)
        let processing = DeferredCaptureProcessing.shared
        // Stage A reads the job, then waits on Photos.
        let snapshot = DeferredCaptureJob(directory: directory, originalVideoURLs: [source],
                                          storagePolicy: .originalAndProcessed)
        try await processing.writeJournal(snapshot)
        // Stage B checkpoints its render meanwhile.
        let rendered = directory.appendingPathComponent("DeferredOutputs/video.0.final.mov")
        var progressed = snapshot
        progressed.completedOutputs["video.0.final"] = rendered
        progressed.photoIdentifiers["/other/output.mov"] = "saved-by-stage-b"
        try await processing.writeJournal(progressed)
        // Stage A records its identifier from the old snapshot.
        await processing.persistPhotoUpdates([source.path: "saved-by-stage-a"], into: snapshot)
        let journal = try await processing.loadJob(at: directory.appendingPathComponent("deferred-processing.json"))
        XCTAssertEqual(journal.photoIdentifiers[source.path], "saved-by-stage-a")
        XCTAssertEqual(journal.photoIdentifiers["/other/output.mov"], "saved-by-stage-b")
        XCTAssertEqual(journal.completedOutputs["video.0.final"], rendered)
    }

    // REVIEW1130 S5: the stage callers that record a save (`saveFinalTargets`, `saveInputStage`) took their job
    // before the Photos save; what another writer put in the journal meanwhile (here the map preparation and a
    // second stage's checkpoint) stays, and each caller adds only its own identifier and output.
    func testREVIEW1130StageSaveCheckpointsKeepJournalProgressWrittenDuringTheSave() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("REVIEW1130-S5-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.mov")
        let final = directory.appendingPathComponent("final.mov")
        let legacy = directory.appendingPathComponent("legacy.mov")
        for url in [source, final, legacy] { try Data("a recorded take".utf8).write(to: url) }
        let processing = DeferredCaptureProcessing.shared
        // Identifiers the take already has, so neither save reaches Photos.
        let snapshot = DeferredCaptureJob(directory: directory, originalVideoURLs: [source],
                                          storagePolicy: .originalAndProcessed,
                                          photoIdentifiers: [final.path: "final-asset", legacy.path: "legacy-asset"])
        try await processing.writeJournal(snapshot)
        var progressed = snapshot
        progressed.mapCacheState = .ready
        progressed.completedOutputs["audio.finalMix"] = directory.appendingPathComponent("mix.mov")
        progressed.photoIdentifiers[source.path] = "original-asset"
        try await processing.writeJournal(progressed)

        let afterFinal = try await processing.saveFinalTargets(
            [DeferredCaptureProcessing.VideoTarget(key: "video.0", url: final)], job: snapshot)
        let afterInput = try await processing.saveInputStage(legacy, key: "legacy.video.0", kind: .video, job: snapshot)
        let journal = try await processing.loadJob(at: directory.appendingPathComponent("deferred-processing.json"))
        for job in [afterInput, journal] {
            XCTAssertEqual(job.mapCacheState, .ready)
            XCTAssertNotNil(job.completedOutputs["audio.finalMix"])
            XCTAssertEqual(job.photoIdentifiers[source.path], "original-asset")
            XCTAssertEqual(job.photoIdentifiers[final.path], "final-asset")
            XCTAssertEqual(job.completedOutputs["video.0.final"], final)
            XCTAssertEqual(job.completedOutputs["legacy.video.0"], legacy)
        }
        XCTAssertEqual(afterFinal.mapCacheState, .ready)
        XCTAssertEqual(afterFinal.completedOutputs["video.0.final"], final)
    }

    func testLUTFST1011FinalOnlyWithoutRenderableLUTCannotPublishRawSource() async throws {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let directory = support.appendingPathComponent(
            "ShotGuide/LUTFST1011-no-lut-\(UUID().uuidString)", isDirectory: true
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.mov")
        let sourceBytes = Data("local raw capture".utf8)
        try sourceBytes.write(to: source)
        let job = DeferredCaptureJob(
            directory: directory,
            originalVideoURLs: [source],
            storagePolicy: .processedOnly,
            publishOriginalToPhotos: false
        )
        try await DeferredCaptureProcessing.shared.enqueue(job)

        do {
            _ = try await DeferredCaptureProcessing.shared.processPriority(jobID: job.id)
            XCTFail("A Processed-only job whose source cannot be processed must not complete")
        } catch {
            // OUTDEF1102 (1903d9a): a Processed take with no look is processed like any other, so it is no longer
            // rejected for a missing LUT; this unreadable source fails further on, and nothing is published.
            XCTAssertFalse(String(describing: error).contains("selected LUT"))
        }

        let stored = try JSONDecoder().decode(
            DeferredCaptureJob.self,
            from: Data(contentsOf: directory.appendingPathComponent("deferred-processing.json"))
        )
        XCTAssertFalse(stored.priorityCompleted)
        XCTAssertTrue(stored.photoIdentifiers.isEmpty)
        XCTAssertEqual(try Data(contentsOf: source), sourceBytes)
    }
    func testRESOPT1002ResourcePlanUsesCoresMemoryAndCaptureState() {
        let mib = UInt64(1_024 * 1_024)
        func plan(_ snapshot: ResourceSnapshot, recording: Bool = false, foreground: Bool = true) -> MediaProcessingResourcePlan {
            .resolve(snapshot: snapshot, inputCount: 2, estimatedMemoryPerExport: 256 * mib,
                     isForeground: foreground, isRecording: recording, hasGPU: true)
        }
        let nominal = ResourceSnapshot(activeProcessorCount: 8, availableMemoryBytes: 2_048 * mib, hardwareEncoderCount: 2)
        XCTAssertEqual(plan(nominal).maximumConcurrentVideoExports, 2)
        XCTAssertTrue(plan(nominal).usesGPU)
        XCTAssertEqual(plan(nominal, recording: true).maximumConcurrentVideoExports, 1)
        XCTAssertFalse(plan(nominal, recording: true).usesGPU)
        XCTAssertFalse(plan(nominal, foreground: false).usesGPU)
        for snapshot in [
            ResourceSnapshot(activeProcessorCount: 1, availableMemoryBytes: 2_048 * mib, hardwareEncoderCount: 2),
            ResourceSnapshot(activeProcessorCount: 8, availableMemoryBytes: 512 * mib, hardwareEncoderCount: 2),
            ResourceSnapshot(activeProcessorCount: 8, memoryPressure: .warning, availableMemoryBytes: 2_048 * mib, hardwareEncoderCount: 2),
            ResourceSnapshot(activeProcessorCount: 8, lowPowerMode: true, availableMemoryBytes: 2_048 * mib, hardwareEncoderCount: 2),
            ResourceSnapshot(activeProcessorCount: 8, thermalState: .fair, availableMemoryBytes: 2_048 * mib, hardwareEncoderCount: 2),
            ResourceSnapshot(activeProcessorCount: 8, hardwareCost: 0.9, availableMemoryBytes: 2_048 * mib, hardwareEncoderCount: 2),
            ResourceSnapshot(activeProcessorCount: 8, availableMemoryBytes: 0, hardwareEncoderCount: 2)
        ] { XCTAssertEqual(plan(snapshot).maximumConcurrentVideoExports, 1) }
        XCTAssertTrue(plan(ResourceSnapshot(thermalState: .serious, availableMemoryBytes: 2_048 * mib)).usesGPU)
        XCTAssertFalse(plan(ResourceSnapshot(thermalState: .critical, availableMemoryBytes: 2_048 * mib)).usesGPU)
        XCTAssertTrue(plan(ResourceSnapshot(activeProcessorCount: 8, thermalState: .fair,
                                           availableMemoryBytes: 2_048 * mib, hardwareEncoderCount: 2)).usesGPU)
    }

    func testRESOPT1002RecordingActivityTracksOwnersIndependently() {
        let activity = CameraProcessingActivity()
        let first = NSObject(), second = NSObject()
        activity.setRecording(true, owner: ObjectIdentifier(first))
        activity.setRecording(true, owner: ObjectIdentifier(second))
        activity.setRecording(false, owner: ObjectIdentifier(first))
        XCTAssertTrue(activity.isRecording)
        activity.setRecording(false, owner: ObjectIdentifier(second))
        XCTAssertFalse(activity.isRecording)
    }

    func testQPAUSE1031StillShutterHoldsProcessingUntilHoldExpires() {
        final class Clock: @unchecked Sendable { var now: TimeInterval = 100 }
        let clock = Clock()
        let activity = CameraProcessingActivity(clock: { clock.now })
        XCTAssertFalse(activity.isCaptureActive)
        activity.noteStillCapture(holdSeconds: 2)
        XCTAssertTrue(activity.isCaptureActive)
        XCTAssertFalse(activity.isRecording)
        clock.now = 101.5
        activity.noteStillCapture(holdSeconds: 2)
        clock.now = 103
        XCTAssertTrue(activity.isCaptureActive, "a later shutter extends the hold")
        clock.now = 103.6
        XCTAssertFalse(activity.isCaptureActive)
        let owner = NSObject()
        activity.setRecording(true, owner: ObjectIdentifier(owner))
        XCTAssertTrue(activity.isCaptureActive)
        activity.setRecording(false, owner: ObjectIdentifier(owner))
        XCTAssertFalse(activity.isCaptureActive)
    }

    func testCRAUTO1002ForegroundIntentSurvivesJournalAndLegacyDefaultsToIdle() throws {
        let directory = URL(fileURLWithPath: "/creator-take")
        let job = DeferredCaptureJob(directory: directory,
            originalVideoURLs: [directory.appendingPathComponent("back.mov"), directory.appendingPathComponent("front.mov")],
            completesCompositionInForeground: true,
            pipConfiguration: MultiCamPreviewConfiguration(mode: .pictureInPicture))
        let encoded = try JSONEncoder().encode(job)
        let restored = try JSONDecoder().decode(DeferredCaptureJob.self, from: encoded)
        XCTAssertTrue(restored.completesCompositionInForeground)
        XCTAssertEqual(restored.pipConfiguration?.mode, .pictureInPicture)
        XCTAssertEqual(restored.originalVideoURLs, job.originalVideoURLs)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacy.removeValue(forKey: "completesCompositionInForeground")
        let migrated = try JSONDecoder().decode(DeferredCaptureJob.self,
            from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertFalse(migrated.completesCompositionInForeground)
        XCTAssertEqual(migrated.pipConfiguration?.mode, .pictureInPicture)
    }

    func testHKDEL1002ALegacyHUDJobDecodesWithoutReencodingHeartRate() throws {
        let original = URL(fileURLWithPath: "/preserved-take/original.mov")
        let state = RideTelemetryState(timestamp: Date(), latitude: 37, longitude: 127,
            speedMetersPerSecond: 5, altitudeMeters: 21, horizontalAccuracy: 3, courseDegrees: 180,
            distanceMeters: 1620, gradePercent: 3, elapsedSeconds: 10)
        var timeline = RideTelemetryTimeline()
        timeline.append(.init(hostTimeSeconds: 100, state: state))
        let hud = DeferredCaptureHUD(style: .dashboard, measurementSystem: .metric, timeline: timeline,
            commonStartSeconds: 100, layout: .init(normalizedX: 0.7, normalizedY: 0.4, scale: 1, opacity: 1))
        let job = DeferredCaptureJob(directory: original.deletingLastPathComponent(),
            originalVideoURLs: [original], hud: hud)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(job)) as? [String: Any])
        var hudJSON = try XCTUnwrap(json["hud"] as? [String: Any])
        var timelineJSON = try XCTUnwrap(hudJSON["timeline"] as? [String: Any])
        var samples = try XCTUnwrap(timelineJSON["samples"] as? [[String: Any]])
        var stateJSON = try XCTUnwrap(samples[0]["state"] as? [String: Any])
        stateJSON["heartRateBPM"] = 142
        samples[0]["state"] = stateJSON
        timelineJSON["samples"] = samples
        hudJSON["timeline"] = timelineJSON
        json["hud"] = hudJSON
        let legacy = try JSONSerialization.data(withJSONObject: json)

        let restored = try JSONDecoder().decode(DeferredCaptureJob.self, from: legacy)
        XCTAssertEqual(restored.id, job.id)
        XCTAssertEqual(restored.originalVideoURLs, [original])
        XCTAssertEqual(restored.hud?.timeline.samples.first?.state, state)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(restored), as: UTF8.self).contains("heartRateBPM"))
    }

    func testHKDEL1002AHUDJournalRemainsExcludedBeforeWriteAndAfterReplacement() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appendingPathComponent("original.mov")
        let originalData = Data("preserved original".utf8)
        try originalData.write(to: original)
        let state = RideTelemetryState(timestamp: Date(), latitude: 0, longitude: 0,
            speedMetersPerSecond: 5, altitudeMeters: 0, horizontalAccuracy: 3, courseDegrees: 0,
            distanceMeters: 0, gradePercent: 0, elapsedSeconds: 0)
        var timeline = RideTelemetryTimeline()
        timeline.append(.init(hostTimeSeconds: 100, state: state))
        let hud = DeferredCaptureHUD(style: .dashboard, measurementSystem: .metric, timeline: timeline,
            commonStartSeconds: 100, layout: .init(normalizedX: 0.7, normalizedY: 0.4, scale: 1, opacity: 1))
        let journal = directory.appendingPathComponent("deferred-processing.json")
        let job = DeferredCaptureJob(directory: directory, originalVideoURLs: [original], hud: hud)
        let data = try JSONEncoder().encode(job)
        // New directories must be excluded before the first sensitive byte is written.
        try DeferredCaptureProcessing.excludeHUDDataFromBackup(directory: directory, hud: hud)
        XCTAssertEqual(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        for _ in 0..<2 {
            try data.write(to: journal, options: .atomic)
            // Also exercises migration of a pre-existing journal and atomic replacement.
            try DeferredCaptureProcessing.excludeHUDDataFromBackup(directory: directory, hud: hud)
            let freshURL = URL(fileURLWithPath: journal.path)
            XCTAssertEqual(try freshURL.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
            XCTAssertEqual(try Data(contentsOf: journal), data)
        }
        XCTAssertEqual(try Data(contentsOf: original), originalData)
    }

    // REVIEW1130 (HKDEL1002A): writing a HUD take's first journal into a new folder leaves both the folder and the
    // journal excluded from backup (the folder is excluded right after it is created, before the write).
    func testREVIEW1130FirstHUDJournalWriteExcludesFolderAndJournal() async throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("REVIEW1130-HUD-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: parent) }
        let directory = parent.appendingPathComponent("take", isDirectory: true)
        let state = RideTelemetryState(timestamp: Date(), latitude: 0, longitude: 0,
            speedMetersPerSecond: 5, altitudeMeters: 0, horizontalAccuracy: 3, courseDegrees: 0,
            distanceMeters: 0, gradePercent: 0, elapsedSeconds: 0)
        var timeline = RideTelemetryTimeline()
        timeline.append(.init(hostTimeSeconds: 100, state: state))
        let hud = DeferredCaptureHUD(style: .dashboard, measurementSystem: .metric, timeline: timeline,
            commonStartSeconds: 100, layout: .init(normalizedX: 0.7, normalizedY: 0.4, scale: 1, opacity: 1))
        let job = DeferredCaptureJob(directory: directory,
                                     originalVideoURLs: [directory.appendingPathComponent("original.mov")], hud: hud)
        try await DeferredCaptureProcessing.shared.writeJournal(job)
        let journal = URL(fileURLWithPath: directory.appendingPathComponent("deferred-processing.json").path)
        XCTAssertEqual(try URL(fileURLWithPath: directory.path).resourceValues(forKeys: [.isExcludedFromBackupKey])
            .isExcludedFromBackup, true)
        XCTAssertEqual(try journal.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    func testHKBKP3001ANonHUDCaptureKeepsBackupPolicy() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let before = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        try DeferredCaptureProcessing.excludeHUDDataFromBackup(directory: directory, hud: nil)
        XCTAssertEqual(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, before)
    }

    func testAIRREC2801JournalRelocatesIndependentAudioAndPreservesFailure() throws {
        let old = URL(fileURLWithPath: "/old/Library/Application Support/ShotGuide/DualCaptures/take")
        let current = URL(fileURLWithPath: "/new/Library/Application Support/ShotGuide/DualCaptures/take")
        let segment = AirPodsAudioJournal.Segment(fileURL: old.appendingPathComponent("microphone-inputs/track-0-segment-0.caf"),
            hostStartSeconds: 123, frameCount: 48000, sampleRate: 48000, inputUID: "builtin")
        let plan = AirPodsMovieAudioPlan(take: .init(mode: .dualRoute,
            tracks: [.init(role: .iPhone, inputUID: "builtin", segments: [segment])],
            failure: "AirPods disconnected"), videoHostStartSeconds: 123)
        let job = DeferredCaptureJob(directory: old,
            originalVideoURLs: [old.appendingPathComponent("original.mov")], airPodsAudioPlan: plan)
        let encoded = try JSONEncoder().encode(job)
        let rebased = try DeferredCaptureProcessing.rebasedJournalData(encoded,
            storedDirectory: old, actualDirectory: current)
        let decoded = try JSONDecoder().decode(DeferredCaptureJob.self, from: rebased)
        XCTAssertEqual(decoded.airPodsAudioPlan?.take.tracks.first?.segments.first?.fileURL,
            current.appendingPathComponent("microphone-inputs/track-0-segment-0.caf"))
        XCTAssertEqual(decoded.airPodsAudioPlan?.videoHostStartSeconds, 123)
        XCTAssertEqual(decoded.airPodsAudioPlan?.take.failure, "AirPods disconnected")
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacy.removeValue(forKey: "airPodsAudioPlan")
        let legacyJob = try JSONDecoder().decode(DeferredCaptureJob.self,
            from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertNil(legacyJob.airPodsAudioPlan)
    }

    func testQUEUE27001ContainerRelocationPreservesPhotosIdentifiersAndCheckpoints() throws {
        let old = URL(fileURLWithPath: "/old-container/Library/Application Support/ShotGuide/DualCaptures/take")
        let current = URL(fileURLWithPath: "/new-container/Library/Application Support/ShotGuide/DualCaptures/take")
        let source = old.appendingPathComponent("source.mov")
        let output = old.appendingPathComponent("DeferredOutputs/video.0.denoise.mov")
        let vertical = old.appendingPathComponent("DeferredOutputs/dual.vertical.mov")
        let horizontal = old.appendingPathComponent("DeferredOutputs/dual.horizontal.mov")
        var independentConfiguration = DualAspectPreviewConfiguration()
        independentConfiguration.lensConfiguration.sourcePolicy = .independentSensors
        let job = DeferredCaptureJob(directory: old, originalVideoURLs: [source], denoise: true,
            independentDualAspectConfiguration: independentConfiguration,
            independentDualAspectSourcesAreNative: true,
            completedOutputs: [
                "video.0.denoise": output,
                "dual.independent.vertical.final": vertical,
                "dual.independent.horizontal.final": horizontal
            ], photoIdentifiers: [source.path: "already-in-photos"])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(job)
        let relocated = try DeferredCaptureProcessing.rebasedJournalData(data, storedDirectory: old, actualDirectory: current)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let result = try decoder.decode(DeferredCaptureJob.self, from: relocated)
        XCTAssertEqual(result.id, job.id)
        XCTAssertEqual(result.directory.standardizedFileURL, current.standardizedFileURL)
        XCTAssertEqual(result.originalVideoURLs, [current.appendingPathComponent("source.mov")])
        XCTAssertEqual(result.photoIdentifiers[current.appendingPathComponent("source.mov").path], "already-in-photos")
        XCTAssertEqual(result.completedOutputs["video.0.denoise"], current.appendingPathComponent("DeferredOutputs/video.0.denoise.mov"))
        XCTAssertEqual(result.completedOutputs["dual.independent.vertical.final"], current.appendingPathComponent("DeferredOutputs/dual.vertical.mov"))
        XCTAssertTrue(result.independentDualAspectSourcesAreNative)
        XCTAssertTrue(result.independentDualAspectPriorityOutputsAreComplete)
        XCTAssertFalse(result.idleCompositionRequired,
                       "Relocation must retain priority crop completion and must not repeat the crop in the idle stage.")
        XCTAssertEqual(try DeferredCaptureProcessing.rebasedJournalData(relocated,
            storedDirectory: current, actualDirectory: current), relocated)
    }

    func testQUEUE27001RelocationDoesNotRewriteDifferentTakeOrExternalReferences() throws {
        let old = URL(fileURLWithPath: "/old/Library/Application Support/ShotGuide/DualCaptures/take")
        let current = URL(fileURLWithPath: "/new/Library/Application Support/ShotGuide/DualCaptures/take")
        let data = try JSONSerialization.data(withJSONObject: [
            "external": "file:///private/var/mobile/Containers/Shared/AppGroup/group/original.mov",
            "unrelated": "/old-other/path", "source": old.appendingPathComponent("source.mov").absoluteString
        ])
        let restored = try DeferredCaptureProcessing.rebasedJournalData(data, storedDirectory: old, actualDirectory: current)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: restored) as? [String: String])
        XCTAssertEqual(object["external"], "file:///private/var/mobile/Containers/Shared/AppGroup/group/original.mov")
        XCTAssertEqual(object["unrelated"], "/old-other/path")
        XCTAssertEqual(try DeferredCaptureProcessing.rebasedJournalData(data, storedDirectory: old,
            actualDirectory: current.deletingLastPathComponent().appendingPathComponent("different-take")), data)
    }

    func testCorrectedVideoInputsRoundTripAndRemainSeparateFromOriginals() throws {
        let directory = URL(fileURLWithPath: "/captures/take-corrected", isDirectory: true)
        let originals = ["back.mov", "front.mov"].map { directory.appendingPathComponent($0) }
        let corrected = ["back-horizon.mov", "front-horizon.mov"].map {
            directory.appendingPathComponent($0)
        }
        let job = DeferredCaptureJob(
            directory: directory,
            originalVideoURLs: originals,
            correctedVideoURLs: corrected,
            storagePolicy: .processedOnly
        )
        let data = try JSONEncoder().encode(job)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((object["correctedVideoURLs"] as? [String])?.count, 2)

        let decoded = try JSONDecoder().decode(DeferredCaptureJob.self, from: data)
        XCTAssertEqual(decoded.originalVideoURLs, originals)
        XCTAssertEqual(decoded.correctedVideoURLs, corrected)
        XCTAssertEqual(decoded.processingVideoURLs, corrected, "Derivatives consume the corrected [back, front] inputs.")
        XCTAssertEqual(decoded.storagePolicy, .processedOnly)
    }

    func testLegacyIndependentDualAspectJournalKeepsItsIdleCropRecoveryPath() throws {
        let directory = URL(fileURLWithPath: "/captures/take-legacy-dual-aspect", isDirectory: true)
        let originals = ["back.mov", "front.mov"].map { directory.appendingPathComponent($0) }
        let oldVertical = directory.appendingPathComponent("DeferredOutputs/video-0-final.mov")
        let oldHorizontal = directory.appendingPathComponent("DeferredOutputs/video-1-final.mov")
        var configuration = DualAspectPreviewConfiguration()
        configuration.lensConfiguration.sourcePolicy = .independentSensors
        let job = DeferredCaptureJob(
            directory: directory,
            originalVideoURLs: originals,
            independentDualAspectConfiguration: configuration,
            completedOutputs: [
                "video.0.final": oldHorizontal,
                "video.1.final": oldVertical
            ],
            priorityCompleted: true,
            idleCompleted: false
        )
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(job)) as? [String: Any])
        object.removeValue(forKey: "independentDualAspectSourcesAreNative")
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let restored = try JSONDecoder().decode(DeferredCaptureJob.self, from: legacyData)

        XCTAssertFalse(restored.independentDualAspectSourcesAreNative)
        XCTAssertFalse(restored.independentDualAspectPriorityOutputsAreComplete)
        XCTAssertTrue(restored.idleCompositionRequired,
                      "Old jobs must keep their pre-existing idle crop recovery until retired.")
        XCTAssertEqual(restored.completedOutputs["video.0.final"], oldHorizontal)
        XCTAssertEqual(restored.originalVideoURLs, originals)
    }

    func testNativeIndependentDualAspectPriorityOutputsSkipASecondCropInIdle() throws {
        let directory = URL(fileURLWithPath: "/captures/take-native-dual-aspect", isDirectory: true)
        let originals = ["back.mov", "front.mov"].map { directory.appendingPathComponent($0) }
        var configuration = DualAspectPreviewConfiguration()
        configuration.lensConfiguration.sourcePolicy = .independentSensors
        let job = DeferredCaptureJob(
            directory: directory,
            originalVideoURLs: originals,
            storagePolicy: .originalAndProcessed,
            independentDualAspectConfiguration: configuration,
            independentDualAspectSourcesAreNative: true,
            completedOutputs: [
                "dual.independent.vertical.final": directory.appendingPathComponent("vertical.mov"),
                "dual.independent.horizontal.final": directory.appendingPathComponent("horizontal.mov")
            ],
            photoIdentifiers: [
                originals[0].path: "native-back",
                originals[1].path: "native-front",
                directory.appendingPathComponent("vertical.mov").path: "processed-vertical",
                directory.appendingPathComponent("horizontal.mov").path: "processed-horizontal"
            ],
            priorityCompleted: true,
            idleCompleted: false
        )

        XCTAssertTrue(job.independentDualAspectPriorityOutputsAreComplete)
        XCTAssertFalse(job.idleCompositionRequired)
        let restored = try JSONDecoder().decode(DeferredCaptureJob.self, from: JSONEncoder().encode(job))
        XCTAssertTrue(restored.independentDualAspectSourcesAreNative)
        XCTAssertEqual(restored.photoIdentifiers[originals[0].path], "native-back")
        XCTAssertEqual(restored.photoIdentifiers[originals[1].path], "native-front")
        XCTAssertEqual(restored.photoIdentifiers[directory.appendingPathComponent("vertical.mov").path], "processed-vertical")
        XCTAssertEqual(restored.photoIdentifiers[directory.appendingPathComponent("horizontal.mov").path], "processed-horizontal")
        XCTAssertFalse(restored.idleCompositionRequired)
    }

    func testPartialNativeIndependentDualAspectCheckpointNeverCountsAsCropComplete() {
        let directory = URL(fileURLWithPath: "/captures/take-native-dual-aspect-partial", isDirectory: true)
        let originals = ["back.mov", "front.mov"].map { directory.appendingPathComponent($0) }
        var configuration = DualAspectPreviewConfiguration()
        configuration.lensConfiguration.sourcePolicy = .independentSensors
        let job = DeferredCaptureJob(
            directory: directory,
            originalVideoURLs: originals,
            independentDualAspectConfiguration: configuration,
            independentDualAspectSourcesAreNative: true,
            completedOutputs: [
                "dual.independent.vertical.final": directory.appendingPathComponent("vertical.mov"),
                "video.0.final": originals[0],
                "video.1.final": originals[1]
            ],
            priorityCompleted: true,
            idleCompleted: false
        )

        XCTAssertFalse(job.independentDualAspectPriorityOutputsAreComplete)
        XCTAssertTrue(job.idleCompositionRequired)
        XCTAssertEqual(job.originalVideoURLs, originals,
                       "A sensor original cannot substitute for the missing horizontal crop output.")
    }

    func testLegacyJournalWithoutCorrectionFieldsDecodesAndRelocatesCorrectionFieldsWhenPresent() throws {
        let old = URL(fileURLWithPath: "/old/Library/Application Support/ShotGuide/DualCaptures/take")
        let current = URL(fileURLWithPath: "/new/Library/Application Support/ShotGuide/DualCaptures/take")
        let originals = ["back.mov", "front.mov"].map { old.appendingPathComponent($0) }
        let corrected = ["back-horizon.mov", "front-horizon.mov"].map {
            old.appendingPathComponent($0)
        }
        let job = DeferredCaptureJob(
            directory: old,
            originalVideoURLs: originals,
            correctedVideoURLs: corrected,
            correctionFailureReason: "front correction failed"
        )
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(job)) as? [String: Any])
        object.removeValue(forKey: "correctedVideoURLs")
        object.removeValue(forKey: "correctionFailureReason")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let oldJob = try JSONDecoder().decode(DeferredCaptureJob.self, from: legacy)
        XCTAssertNil(oldJob.correctedVideoURLs)
        XCTAssertNil(oldJob.correctionFailureReason)
        XCTAssertEqual(oldJob.processingVideoURLs, oldJob.originalVideoURLs)

        let fullData = try JSONEncoder().encode(job)
        let relocated = try DeferredCaptureProcessing.rebasedJournalData(
            fullData, storedDirectory: old, actualDirectory: current
        )
        let relocatedJob = try JSONDecoder().decode(DeferredCaptureJob.self, from: relocated)
        XCTAssertEqual(relocatedJob.originalVideoURLs, originals.map { current.appendingPathComponent($0.lastPathComponent) })
        XCTAssertEqual(relocatedJob.correctedVideoURLs, corrected.map { current.appendingPathComponent($0.lastPathComponent) })
        XCTAssertEqual(relocatedJob.correctionFailureReason, "front correction failed")
    }

    func testSAVE270001PendingOriginalFailurePreservesSourceAndProcessingState() async throws {
        let root = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )
        let directory = root.appendingPathComponent("ShotGuide/IPHFIX914A-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("original.mov")
        // Deliberately invalid: promoting pending work must preserve its source
        // and checkpoints if Photos refuses it.
        try Data("retained source".utf8).write(to: source)
        let job = DeferredCaptureJob(
            directory: directory, originalVideoURLs: [source],
            storagePolicy: .processedOnly, denoise: true
        )
        try await DeferredCaptureProcessing.shared.enqueue(job)
        for _ in 0..<2 {
            do {
                _ = try await DeferredCaptureProcessing.shared.saveOriginals(jobID: job.id)
                XCTFail("Invalid movie must not be reported as saved")
            } catch { /* Permission or invalid-media errors both retain the job. */ }
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let stored = try decoder.decode(DeferredCaptureJob.self, from: Data(
            contentsOf: directory.appendingPathComponent("deferred-processing.json")
        ))
        XCTAssertEqual(stored.storagePolicy, .originalAndProcessed)
        XCTAssertFalse(stored.priorityCompleted)
        XCTAssertFalse(stored.idleCompleted)
        XCTAssertTrue(stored.photoIdentifiers.isEmpty)
        XCTAssertTrue(stored.completedOutputs.isEmpty)
        XCTAssertEqual(try Data(contentsOf: source), Data("retained source".utf8))
    }

    func testTMPEX913APriorityUsesCPUOnlyRendererInBackground() {
        XCTAssertTrue(
            DeferredCaptureProcessing.usesSoftwareRendererForPriority(
                applicationState: .background
            )
        )
        XCTAssertFalse(
            DeferredCaptureProcessing.usesSoftwareRendererForPriority(
                applicationState: .active
            )
        )
        XCTAssertTrue(
            DeferredCaptureProcessing.usesSoftwareRendererForPriority(
                applicationState: .inactive
            )
        )
    }

    @MainActor
    func testCAMTUNE913PhotoEnqueuePersistsOriginalAndLUTDespiteCancellation() async throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).jpegData(
            withCompressionQuality: 1
        ) { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let cube = LUTCatalog.identity3D(size: 2)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await DeferredPhotoProcessing.shared.enqueueSinglePhoto(
                nativeResult: CaptureResult(kind: .photo, data: image, mode: .photo),
                lutCube: cube, intensity: 0.73, codec: .jpeg,
                backgroundOnly: false, metadataSnapshot: nil
            )
        }
        let takeID = try await task.value
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: false
        )
        let directory = support.appendingPathComponent("ShotGuide/DeferredPhotos/\(takeID)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(contentsOf: directory.appendingPathComponent("manifest.json"))
        ) as? [String: Any])
        let originals = try XCTUnwrap(manifest["originalFiles"] as? [String: String])
        let originalPath = try XCTUnwrap(originals["original"])
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(originalPath)), image)
        let lutPath = try XCTUnwrap(manifest["lutFile"] as? String)
        let storedCube = try JSONDecoder().decode(
            CompactCubeLUT.self, from: Data(contentsOf: directory.appendingPathComponent(lutPath))
        ).cube
        XCTAssertEqual(storedCube.values, cube.values)
        XCTAssertEqual(manifest["standardIntensity"] as? Double, 0.73)
        XCTAssertEqual(manifest["stage"] as? String, "originalsPersisted")
        XCTAssertEqual((manifest["derivativeFiles"] as? [String: String])?.count, 0)
        XCTAssertEqual((manifest["originalPhotoLibraryIdentifiers"] as? [String: String])?.count, 0)
    }

    func testCAMTUNE913JobRoundTripPreservesCaptureSettingsAndSourceOrder() throws {
        let directory = URL(fileURLWithPath: "/captures/take-913", isDirectory: true)
        let originals = ["back.mov", "front.mov"].map { directory.appendingPathComponent($0) }
        let cube = LUTCatalog.identity3D(size: 2)
        let job = DeferredCaptureJob(
            directory: directory,
            originalVideoURLs: originals,
            metadataSnapshot: nil,
            audioPlan: nil,
            lutCube: cube,
            lutIntensity: 0.73,
            pipConfiguration: nil,
            hud: nil,
            denoise: true,
            dualAspectPlan: nil,
            lutBackgroundOnly: true,
            independentDualAspectConfiguration: nil,
            slowMotion: true
        )
        let decoded = try JSONDecoder().decode(
            DeferredCaptureJob.self,
            from: JSONEncoder().encode(job)
        )
        XCTAssertEqual(decoded.id, job.id)
        XCTAssertEqual(decoded.originalVideoURLs, originals)
        XCTAssertEqual(decoded.directory, directory)
        XCTAssertEqual(decoded.lutIntensity, 0.73)
        XCTAssertEqual(decoded.lutCube?.values, cube.values)
        XCTAssertTrue(decoded.denoise)
        XCTAssertTrue(decoded.lutBackgroundOnly)
        XCTAssertTrue(decoded.slowMotion)
    }

    func testTMPEX913ANewVideoJobPersistsProcessedOnlyByDefault() throws {
        let job = DeferredCaptureJob(
            directory: URL(fileURLWithPath: "/captures/take-new", isDirectory: true),
            originalVideoURLs: [URL(fileURLWithPath: "/captures/take-new/video.mov")]
        )

        let data = try JSONEncoder().encode(job)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        XCTAssertEqual(object["storagePolicy"] as? String, "processedOnly")
        XCTAssertEqual(
            try JSONDecoder().decode(DeferredCaptureJob.self, from: data).storagePolicy,
            .processedOnly
        )
    }

    func testTMPEX913ALegacyJobWithoutStoragePolicyPreservesOriginals() throws {
        let job = DeferredCaptureJob(
            directory: URL(fileURLWithPath: "/captures/take-legacy", isDirectory: true),
            originalVideoURLs: [URL(fileURLWithPath: "/captures/take-legacy/video.mov")],
            lutBackgroundOnly: true,
            slowMotion: true,
            timeLapse: true
        )
        let encoded = try JSONEncoder().encode(job)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        object.removeValue(forKey: "storagePolicy")
        object.removeValue(forKey: "lutScope")
        object.removeValue(forKey: "timeLapse")
        object.removeValue(forKey: "priorityCompleted")
        object.removeValue(forKey: "idleCompleted")
        object.removeValue(forKey: "correctedVideoOffsetsFromCommonStart")
        object.removeValue(forKey: "correctedPiPCommonStartOffsetSeconds")
        let legacyData = try JSONSerialization.data(withJSONObject: object)

        let decoded = try JSONDecoder().decode(DeferredCaptureJob.self, from: legacyData)
        XCTAssertEqual(decoded.storagePolicy, .originalAndProcessed)
        XCTAssertTrue(decoded.lutBackgroundOnly)
        XCTAssertTrue(decoded.slowMotion)
        XCTAssertFalse(decoded.timeLapse)
        XCTAssertFalse(decoded.priorityCompleted)
        XCTAssertFalse(decoded.idleCompleted)
        XCTAssertNil(decoded.correctedVideoOffsetsFromCommonStart)
        XCTAssertNil(decoded.correctedPiPCommonStartOffsetSeconds)
    }

    func testCorrectedTimelineOffsetsAndPiPOriginPersistAcrossJournalRelocation() throws {
        let oldDirectory = URL(fileURLWithPath:
            "/old/Library/Application Support/ShotGuide/DualCaptures/take", isDirectory: true)
        let newDirectory = URL(fileURLWithPath:
            "/new/Library/Application Support/ShotGuide/DualCaptures/take", isDirectory: true)
        let original = oldDirectory.appendingPathComponent("back.mov")
        let originalFront = oldDirectory.appendingPathComponent("front.mov")
        let corrected = oldDirectory.appendingPathComponent("corrected-back.mov")
        let correctedFront = oldDirectory.appendingPathComponent("corrected-front.mov")
        let job = DeferredCaptureJob(
            directory: oldDirectory,
            originalVideoURLs: [original, originalFront],
            correctedVideoURLs: [corrected, correctedFront],
            correctedVideoOffsetsFromCommonStart: [-0.2, 0.4],
            correctedPiPCommonStartOffsetSeconds: 0.4
        )

        let decoded = try JSONDecoder().decode(
            DeferredCaptureJob.self,
            from: JSONEncoder().encode(job)
        )
        let relocatedData = try DeferredCaptureProcessing.rebasedJournalData(
            JSONEncoder().encode(decoded),
            storedDirectory: oldDirectory,
            actualDirectory: newDirectory
        )
        let relocated = try JSONDecoder().decode(DeferredCaptureJob.self, from: relocatedData)

        XCTAssertEqual(relocated.correctedVideoOffsetsFromCommonStart, [-0.2, 0.4])
        XCTAssertEqual(relocated.correctedPiPCommonStartOffsetSeconds, 0.4)
        XCTAssertEqual(
            relocated.correctedVideoURLs,
            [
                newDirectory.appendingPathComponent("corrected-back.mov"),
                newDirectory.appendingPathComponent("corrected-front.mov")
            ]
        )
    }

    func testTMPEX913ARegionalLUTSnapshotRoundTripAndEffectContract() throws {
        let cube = LUTCatalog.identity3D(size: 2, identifier: "person-test")
        let regional = RegionLUTSnapshot(
            person: cube,
            personIntensity: 0.72,
            background: nil,
            backgroundIntensity: 1
        )
        let job = DeferredCaptureJob(
            directory: URL(fileURLWithPath: "/captures/take-regional", isDirectory: true),
            originalVideoURLs: [URL(fileURLWithPath: "/captures/take-regional/video.mov")],
            lutCube: LUTCatalog.identity3D(size: 2),
            lutIntensity: 0,
            regionalLUT: regional,
            lutScope: .person,
            slowMotion: true,
            timeLapse: false
        )

        let decoded = try JSONDecoder().decode(
            DeferredCaptureJob.self,
            from: JSONEncoder().encode(job)
        )
        XCTAssertEqual(decoded.regionalLUT, regional)
        XCTAssertTrue(decoded.regionalLUT?.hasEffect == true)
        XCTAssertEqual(decoded.lutScope, .person)
        XCTAssertTrue(decoded.slowMotion)
        XCTAssertFalse(decoded.timeLapse)
    }

    func testTMPEX913APrioritySensorContractKeepsRetimeAndDenoiseOutOfIdle() {
        let job = DeferredCaptureJob(
            directory: URL(fileURLWithPath: "/captures/take-priority", isDirectory: true),
            originalVideoURLs: [URL(fileURLWithPath: "/captures/take-priority/video.mov")],
            denoise: true,
            slowMotion: true,
            timeLapse: false
        )

        XCTAssertTrue(job.priorityRetimeRequired)
        XCTAssertTrue(job.priorityDenoiseRequired)
        XCTAssertFalse(job.idleCompositionRequired)

        let timeLapseJob = DeferredCaptureJob(
            directory: job.directory,
            originalVideoURLs: job.originalVideoURLs,
            denoise: false,
            slowMotion: true,
            timeLapse: true
        )
        XCTAssertFalse(timeLapseJob.priorityRetimeRequired)
        XCTAssertFalse(timeLapseJob.priorityDenoiseRequired)

        let dualAspectPlan = PendingDualAspectProcessingPlan(
            sourceURL: job.originalVideoURLs[0],
            configuration: DualAspectPreviewConfiguration(),
            rotationTimeline: nil,
            commonEpoch: 0,
            appliedConfiguration: nil,
            lutIdentifier: nil,
            lutIntensity: 0,
            outputStoragePolicy: .processedOnly
        )
        let dualAspectJob = DeferredCaptureJob(
            directory: job.directory,
            originalVideoURLs: job.originalVideoURLs,
            dualAspectPlan: dualAspectPlan
        )
        XCTAssertTrue(dualAspectJob.idleCompositionRequired)

        let multiCamJob = DeferredCaptureJob(
            directory: job.directory,
            originalVideoURLs: [
                job.originalVideoURLs[0],
                job.directory.appendingPathComponent("front.mov")
            ],
            pipConfiguration: .backMain
        )
        XCTAssertTrue(multiCamJob.idleCompositionRequired)
    }

    func testTMPEX913APriorityFinalURLsAndCompletionStateRoundTrip() throws {
        let directory = URL(fileURLWithPath: "/captures/take-final", isDirectory: true)
        let finalURL = directory.appendingPathComponent("DeferredOutputs/video-0-final.mov")
        let job = DeferredCaptureJob(
            directory: directory,
            originalVideoURLs: [directory.appendingPathComponent("source.mov")],
            completedOutputs: ["video.0.final": finalURL],
            photoIdentifiers: [finalURL.path: "asset-final"],
            priorityCompleted: true,
            idleCompleted: false
        )

        let decoded = try JSONDecoder().decode(
            DeferredCaptureJob.self,
            from: JSONEncoder().encode(job)
        )
        XCTAssertEqual(decoded.completedOutputs["video.0.final"], finalURL)
        XCTAssertEqual(decoded.photoIdentifiers[finalURL.path], "asset-final")
        XCTAssertTrue(decoded.priorityCompleted)
        XCTAssertFalse(decoded.idleCompleted)
    }

    func testCAMTUNE913PhotosFilenameIsStableAndSeparatesSameNamedTakes() {
        let first = URL(fileURLWithPath: "/captures/take-a/front.mov")
        let second = URL(fileURLWithPath: "/captures/take-b/front.mov")
        let filename = CameraCaptureController.photoLibraryOriginalFilename(for: first)
        XCTAssertEqual(filename, CameraCaptureController.photoLibraryOriginalFilename(for: first))
        XCTAssertNotEqual(filename, CameraCaptureController.photoLibraryOriginalFilename(for: second))
        XCTAssertTrue(filename.hasSuffix("front.mov"))
        XCTAssertNotEqual(filename, first.lastPathComponent)
    }
}
