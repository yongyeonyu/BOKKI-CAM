import CameraCore
import Foundation
import XCTest

// AUDIT1113 B1: a job that kills the process is parked after two deaths instead of running at every launch.
final class CaptureProcessingCrashGuardTests: XCTestCase {
    private let earlier = "launch-earlier"
    private let current = "launch-current"

    func testFreshJobRuns() {
        let result = CaptureProcessingCrashGuard.evaluate(CaptureProcessingAttemptRecord(), launchID: current)
        XCTAssertEqual(result.decision, .run)
        XCTAssertFalse(result.interruptedNow)
        XCTAssertEqual(result.record.interruptions, 0)
    }

    func testOneDeathStillRunsTheSecondDeathParks() {
        var record = CaptureProcessingCrashGuard.begin(CaptureProcessingAttemptRecord(), launchID: earlier)
        var result = CaptureProcessingCrashGuard.evaluate(record, launchID: current)
        XCTAssertTrue(result.interruptedNow)
        XCTAssertEqual(result.record.interruptions, 1)
        XCTAssertNil(result.record.inFlightLaunchID, "the stale marker is consumed")
        XCTAssertEqual(result.decision, .run)

        record = CaptureProcessingCrashGuard.begin(result.record, launchID: current)
        result = CaptureProcessingCrashGuard.evaluate(record, launchID: "launch-third")
        XCTAssertEqual(result.record.interruptions, CaptureProcessingCrashGuard.maximumInterruptedAttempts)
        XCTAssertEqual(result.decision, .park)
        XCTAssertEqual(result.record.attempts, 2)

        // Parking is sticky: later launches keep the job parked without counting again.
        let again = CaptureProcessingCrashGuard.evaluate(result.record, launchID: "launch-fourth")
        XCTAssertEqual(again.decision, .park)
        XCTAssertFalse(again.interruptedNow)
        XCTAssertEqual(again.record.interruptions, 2)
    }

    func testMarkerOfThisLaunchIsNotADeath() {
        let record = CaptureProcessingCrashGuard.begin(CaptureProcessingAttemptRecord(), launchID: current)
        let result = CaptureProcessingCrashGuard.evaluate(record, launchID: current)
        XCTAssertFalse(result.interruptedNow)
        XCTAssertEqual(result.record.interruptions, 0)
        XCTAssertEqual(result.decision, .run)
    }

    func testCaughtEndClearsTheMarker() {
        let started = CaptureProcessingCrashGuard.begin(CaptureProcessingAttemptRecord(), launchID: earlier)
        XCTAssertEqual(started.inFlightLaunchID, earlier)
        XCTAssertNotNil(started.startedAt)
        let finished = CaptureProcessingCrashGuard.finish(started)
        XCTAssertNil(finished.inFlightLaunchID)
        XCTAssertNil(finished.startedAt)
        XCTAssertEqual(CaptureProcessingCrashGuard.evaluate(finished, launchID: current).decision, .run)
        XCTAssertFalse(CaptureProcessingCrashGuard.evaluate(finished, launchID: current).interruptedNow)
    }

    func testManualRetryResetsTheCounter() {
        let parked = CaptureProcessingAttemptRecord(attempts: 5, interruptions: 2)
        XCTAssertTrue(CaptureProcessingCrashGuard.isParked(parked))
        let reset = CaptureProcessingCrashGuard.resetForManualRetry()
        XCTAssertFalse(CaptureProcessingCrashGuard.isParked(reset))
        XCTAssertEqual(reset, CaptureProcessingAttemptRecord())
        XCTAssertEqual(CaptureProcessingCrashGuard.evaluate(reset, launchID: current).decision, .run)
    }

    func testSidecarDecodesOldAndPartialFilesWithDefaults() throws {
        XCTAssertEqual(CaptureProcessingAttemptStore.decode(Data("{}".utf8)), CaptureProcessingAttemptRecord())
        let partial = try XCTUnwrap(CaptureProcessingAttemptStore.decode(Data(#"{"interruptions":1}"#.utf8)))
        XCTAssertEqual(partial.interruptions, 1)
        XCTAssertEqual(partial.attempts, 0)
        XCTAssertNil(partial.inFlightLaunchID)
        // A future field and a wrongly typed one do not make the record unreadable.
        let tolerant = try XCTUnwrap(CaptureProcessingAttemptStore.decode(
            Data(#"{"attempts":"x","interruptions":2,"futureField":true}"#.utf8)))
        XCTAssertEqual(tolerant.attempts, 0)
        XCTAssertTrue(CaptureProcessingCrashGuard.isParked(tolerant))
    }

    func testStoreRoundTripsAtomicallyAndMissingFileIsFresh() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AUDIT1113-B1-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertEqual(CaptureProcessingAttemptStore.read(in: directory), CaptureProcessingAttemptRecord(),
                       "a job written before AUDIT1113 has no sidecar")
        let started = CaptureProcessingCrashGuard.begin(CaptureProcessingAttemptRecord(), launchID: earlier,
                                                        now: Date(timeIntervalSince1970: 1_800_000_000))
        try CaptureProcessingAttemptStore.write(started, in: directory)
        XCTAssertEqual(CaptureProcessingAttemptStore.read(in: directory), started)
        try Data("garbage".utf8).write(to: CaptureProcessingAttemptStore.url(in: directory))
        XCTAssertEqual(CaptureProcessingAttemptStore.read(in: directory), CaptureProcessingAttemptRecord())
        CaptureProcessingAttemptStore.remove(in: directory)
        XCTAssertFalse(FileManager.default.fileExists(atPath: CaptureProcessingAttemptStore.url(in: directory).path))
    }
}
