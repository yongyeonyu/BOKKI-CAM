import CameraCore
import Foundation
import XCTest
@testable import ShotGuide

// RFC0051006: Test durable IO directly without starting the shared processing queue.
final class DeferredCaptureJournalStoreTests: XCTestCase {
    private var fixture: URL!

    override func setUpWithError() throws {
        fixture = FileManager.default.temporaryDirectory
            .appendingPathComponent("RFC0051006-Journal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        fixture = fixture.standardizedFileURL
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: fixture)
    }

    func testWriteReadPreservesOriginalsCheckpointsAndFailureState() throws {
        let directory = fixture.appendingPathComponent("take", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appendingPathComponent("source.mov")
        let original = Data("preserved original".utf8)
        try original.write(to: source)
        let output = directory.appendingPathComponent("completed.mov")
        var job = DeferredCaptureJob(directory: directory, originalVideoURLs: [source, source],
            storagePolicy: .originalAndProcessed, denoise: true,
            completedOutputs: ["video.0.denoise.final": output],
            photoIdentifiers: [source.path: "verified-id"], priorityCompleted: true)
        job.lastError = "transient retry"
        job.blockedReason = "retained reason"
        let store = DeferredCaptureJournalStore(rootDirectory: fixture)
        for _ in 0..<2 { try store.writeJournal(job) }
        let result = try store.readJob(at: store.journalURL(for: job))
        XCTAssertNil(result.relocated)
        XCTAssertEqual(result.stored.id, job.id)
        XCTAssertEqual(result.stored.originalVideoURLs, [source])
        XCTAssertEqual(result.stored.completedOutputs, job.completedOutputs)
        XCTAssertEqual(result.stored.photoIdentifiers, job.photoIdentifiers)
        XCTAssertEqual(result.stored.storagePolicy, .originalAndProcessed)
        XCTAssertTrue(result.stored.priorityCompleted)
        XCTAssertEqual(result.stored.lastError, "transient retry")
        XCTAssertEqual(result.stored.blockedReason, "retained reason")
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    /// LUTLIVE1101: a take graded live keeps that fact across a journal round trip; older
    /// journals without the key read as not graded, so they are still graded once.
    func testLiveBakedLUTFlagRoundTripsAndDefaultsOff() throws {
        let directory = fixture.appendingPathComponent("live", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appendingPathComponent("source.mov")
        try Data("original".utf8).write(to: source)
        let store = DeferredCaptureJournalStore(rootDirectory: fixture)
        let baked = DeferredCaptureJob(directory: directory, originalVideoURLs: [source], lutBakedLive: true)
        try store.writeJournal(baked)
        XCTAssertTrue(try store.readJob(at: store.journalURL(for: baked)).stored.lutBakedLive)
        let plain = DeferredCaptureJob(directory: directory, originalVideoURLs: [source])
        try store.writeJournal(plain)
        let plainURL = store.journalURL(for: plain)
        XCTAssertFalse(try String(contentsOf: plainURL, encoding: .utf8).contains("lutBakedLive"))
        XCTAssertFalse(try store.readJob(at: plainURL).stored.lutBakedLive)
    }

    /// REALTIME1116: which single-camera takes keep rendering under the system task after the user leaves.
    func testREALTIME1116ContinuesAfterLeavingOnlyForTakesThatStillRender() {
        let directory = fixture.appendingPathComponent("continue", isDirectory: true)
        let source = directory.appendingPathComponent("source.mov")
        XCTAssertFalse(DeferredCaptureProcessing.continuesAfterLeaving(
            DeferredCaptureJob(directory: directory, originalVideoURLs: [source])))
        XCTAssertTrue(DeferredCaptureProcessing.continuesAfterLeaving(
            DeferredCaptureJob(directory: directory, originalVideoURLs: [source], voiceIsolation: true)))
        XCTAssertFalse(DeferredCaptureProcessing.continuesAfterLeaving(
            DeferredCaptureJob(directory: directory, originalVideoURLs: [source],
                               completesCompositionInForeground: true, voiceIsolation: true)))
        XCTAssertFalse(DeferredCaptureProcessing.continuesAfterLeaving(
            DeferredCaptureJob(directory: directory, originalVideoURLs: [source],
                               voiceIsolation: true, awaitsFinishApproval: true)))
    }

    func testReadRelocationPreservesStoredOldPathAndCurrentCheckpointKeys() throws {
        let suffix = "Library/Application Support/ShotGuide/DualCaptures/take"
        let old = fixture.appendingPathComponent("old").appendingPathComponent(suffix, isDirectory: true)
        let current = fixture.appendingPathComponent("current").appendingPathComponent(suffix, isDirectory: true)
        let source = old.appendingPathComponent("source.mov")
        let original = Data("original before relocation".utf8)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try original.write(to: source)
        let job = DeferredCaptureJob(directory: old, originalVideoURLs: [source],
            correctedVideoOffsetsFromCommonStart: [0.25], correctedPiPCommonStartOffsetSeconds: 0.5,
            completedOutputs: ["video.0.final": old.appendingPathComponent("output.mov")],
            photoIdentifiers: [source.path: "stored-id"])
        let store = DeferredCaptureJournalStore(rootDirectory: fixture)
        try store.writeJournal(job)
        try FileManager.default.createDirectory(at: current.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: old, to: current)
        let journal = current.appendingPathComponent("deferred-processing.json")
        let before = try Data(contentsOf: journal)
        let read = try store.readJob(at: journal)
        XCTAssertEqual(read.stored.directory, old)
        let relocated = try XCTUnwrap(read.relocated)
        XCTAssertEqual(relocated.id, job.id)
        XCTAssertEqual(relocated.originalVideoURLs, [current.appendingPathComponent("source.mov")])
        XCTAssertEqual(relocated.photoIdentifiers[current.appendingPathComponent("source.mov").path], "stored-id")
        XCTAssertEqual(relocated.completedOutputs["video.0.final"], current.appendingPathComponent("output.mov"))
        XCTAssertEqual(relocated.correctedVideoOffsetsFromCommonStart, [0.25])
        XCTAssertEqual(relocated.correctedPiPCommonStartOffsetSeconds, 0.5)
        XCTAssertEqual(try Data(contentsOf: journal), before, "Photos recovery still precedes persistence in the processing actor")
        XCTAssertEqual(try Data(contentsOf: current.appendingPathComponent("source.mov")), original)
    }

    func testJournalDiscoveryKeepsSortedDepthTwoBoundary() throws {
        let store = DeferredCaptureJournalStore(rootDirectory: fixture)
        let directories = [fixture!, fixture.appendingPathComponent("group"),
            fixture.appendingPathComponent("group/take"), fixture.appendingPathComponent("group/take/deeper")]
        for directory in directories {
            try store.writeJournal(DeferredCaptureJob(directory: directory,
                originalVideoURLs: [directory.appendingPathComponent("source.mov")]))
        }
        let found = store.journalURLs(named: "deferred-processing.json")
        XCTAssertEqual(found, found.sorted { $0.path < $1.path })
        // FileManager may return /private/tmp while the fixture uses its /tmp alias.
        let expected = directories.prefix(3).map {
            $0.appendingPathComponent("deferred-processing.json").standardizedFileURL
        }.sorted { $0.path < $1.path }
        XCTAssertEqual(found.map(\.standardizedFileURL).sorted { $0.path < $1.path }, expected)
        XCTAssertEqual(store.journalURLs(named: "missing.json"), [])
    }

    func testLegacyMigrationWritesBeforeRetirementAndKeepsRetiredCopy() throws {
        let directory = fixture.appendingPathComponent("take", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appendingPathComponent("original.mov")
        let audio = directory.appendingPathComponent("unused.wav")
        let original = Data("original".utf8)
        try original.write(to: source)
        let legacy = PendingDualCapturePhotoSave(videoURLs: [source], audioURLs: [audio], metadataSnapshot: nil,
            videoIdentifiers: [source.path: "video-id"], audioIdentifiers: [audio.path: "audio-id"])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(legacy)
        let journal = directory.appendingPathComponent("photo-library-pending.json")
        try data.write(to: journal)
        let priorRetired = journal.appendingPathExtension("migrated")
        let priorBytes = Data("previous retired evidence".utf8)
        try priorBytes.write(to: priorRetired)
        let store = DeferredCaptureJournalStore(rootDirectory: fixture)
        XCTAssertNil(store.existingNewJournal(forLegacyURL: journal))
        let migrated = try store.migrateLegacyJournal(at: journal)
        XCTAssertEqual(migrated.originalVideoURLs, [source])
        XCTAssertEqual(migrated.photoIdentifiers, [source.path: "video-id", audio.path: "audio-id"])
        XCTAssertEqual(migrated.completedOutputs["legacy.audio.0"], audio)
        XCTAssertEqual(migrated.legacyState?.derivedAudioURLs, [audio])
        XCTAssertEqual(migrated.storagePolicy, .originalAndProcessed)
        XCTAssertEqual(store.existingNewJournal(forLegacyURL: journal), store.journalURL(for: migrated))
        XCTAssertEqual(try Data(contentsOf: priorRetired), priorBytes)
        XCTAssertEqual(try Data(contentsOf: journal.appendingPathExtension("migrated-1")), data)
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testInvalidLegacyAndCorruptReadKeepExistingJournalBytes() throws {
        let store = DeferredCaptureJournalStore(rootDirectory: fixture)
        let journal = fixture.appendingPathComponent("photo-library-pending.json")
        let legacy = PendingDualCapturePhotoSave(videoURLs: [], metadataSnapshot: nil)
        let data = try JSONEncoder().encode(legacy)
        try data.write(to: journal)
        XCTAssertThrowsError(try store.migrateLegacyJournal(at: journal))
        XCTAssertEqual(try Data(contentsOf: journal), data)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.appendingPathComponent("deferred-processing.json").path))
        let corrupt = fixture.appendingPathComponent("corrupt.json")
        let invalid = Data("{invalid".utf8)
        try invalid.write(to: corrupt)
        XCTAssertThrowsError(try store.readJob(at: corrupt))
        XCTAssertEqual(try Data(contentsOf: corrupt), invalid)
    }
}
