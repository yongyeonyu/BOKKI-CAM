import CameraCore
import XCTest

// RFTOP1013A: the same policy tests run on the host and in the iOS test target.
final class CaptureProcessingRetryStateTests: XCTestCase {
    func testAutomaticRetriesHaveThreeReservedAttemptsAndIncreasingDelay() throws {
        var state = CaptureProcessingRetryState<String>()
        for (number, delay) in [(1, 2), (2, 4), (3, 6)] {
            let attempt = try XCTUnwrap(state.reserveAttempt(for: "take"))
            XCTAssertEqual(attempt.number, number)
            XCTAssertEqual(attempt.delaySeconds, delay)
            XCTAssertEqual(state.count(for: "take"), number)
        }
        XCTAssertFalse(state.canRetry("take"))
        XCTAssertNil(state.reserveAttempt(for: "take"))
        XCTAssertEqual(state.count(for: "take"), 3)
    }

    func testFailedTakeDoesNotConsumeAnotherTakesBudget() {
        var state = CaptureProcessingRetryState<String>()
        for _ in 0..<3 { _ = state.reserveAttempt(for: "failed") }
        XCTAssertEqual(state.reserveAttempt(for: "new")?.number, 1)
        XCTAssertEqual(state.count(for: "failed"), 3)
    }

    func testResetOnlyClearsTheDeletedTake() {
        var state = CaptureProcessingRetryState<String>()
        _ = state.reserveAttempt(for: "deleted")
        _ = state.reserveAttempt(for: "retained")
        state.reset("deleted")
        state.reset("absent")
        XCTAssertEqual(state.count(for: "deleted"), 0)
        XCTAssertEqual(state.count(for: "retained"), 1)
        XCTAssertEqual(state.reserveAttempt(for: "deleted")?.number, 1)
    }

    func testQueueDisplayKeepsTheExistingRetryLabels() {
        XCTAssertEqual(CaptureProcessingRetryState<String>.failureStage(after: 0), "Retrying (0/3)")
        XCTAssertEqual(CaptureProcessingRetryState<String>.failureStage(after: 2), "Retrying (2/3)")
        XCTAssertEqual(CaptureProcessingRetryState<String>.failureStage(after: 3), "Failed")
        XCTAssertEqual(CaptureProcessingRetryState<String>.failureStage(after: 4), "Failed")
        XCTAssertEqual(CaptureProcessingRetryState<String>.maximumAttempts,
                       CaptureProcessingRetryState<UUID>.maximumAttempts)
    }

    func testQueueInstancesOwnIndependentCounters() {
        var first = CaptureProcessingRetryState<String>()
        _ = first.reserveAttempt(for: "take")
        var second = first
        _ = second.reserveAttempt(for: "take")
        XCTAssertEqual(first.count(for: "take"), 1)
        XCTAssertEqual(second.count(for: "take"), 2)
    }
}

final class CaptureCompletionCacheTests: XCTestCase {
    func testCompletionReadbackEvictsTheOldestOfThirtyTwoTakes() {
        var cache = CaptureCompletionCache<Int, String>(capacity: 32)
        for id in 0..<33 { cache[id] = "result-\(id)" }
        XCTAssertEqual(cache.count, 32)
        XCTAssertNil(cache[0])
        XCTAssertEqual(cache[1], "result-1")
        XCTAssertEqual(cache[32], "result-32")
    }

    func testReplacementAndReadsDoNotPromoteOldResults() {
        var cache = CaptureCompletionCache<Int, String>(capacity: 2)
        cache[1] = "original"
        cache[2] = "second"
        cache[1] = "updated"
        XCTAssertEqual(cache[1], "updated")
        XCTAssertEqual(cache.count, 2)
        cache[3] = "third"
        XCTAssertNil(cache[1])
        XCTAssertEqual(cache[2], "second")
    }

    func testInvalidatedResultCanReenterWithoutAStaleOrderEntry() {
        var cache = CaptureCompletionCache<Int, String>(capacity: 2)
        cache[1] = "stale"
        cache[2] = "retained"
        cache[1] = nil
        cache[99] = nil
        cache[1] = "recovered"
        cache[3] = "new"
        XCTAssertNil(cache[2])
        XCTAssertEqual(cache[1], "recovered")
        XCTAssertEqual(cache[3], "new")
        XCTAssertEqual(cache.count, 2)
    }

    func testZeroCapacityDoesNotRetainReadbacks() {
        var cache = CaptureCompletionCache<Int, String>(capacity: 0)
        cache[1] = "unused"
        XCTAssertEqual(cache.count, 0)
        XCTAssertNil(cache[1])
    }

    func testEvictionAndInvalidationReleasePayloads() {
        final class Payload: Sendable {}
        var cache = CaptureCompletionCache<Int, Payload>(capacity: 1)
        weak var evicted: Payload?
        weak var invalidated: Payload?
        do {
            let value = Payload()
            evicted = value
            cache[1] = value
        }
        XCTAssertNotNil(evicted)
        do {
            let value = Payload()
            invalidated = value
            cache[2] = value
        }
        XCTAssertNil(evicted)
        XCTAssertNotNil(invalidated)
        cache[2] = nil
        XCTAssertNil(invalidated)
    }
}

final class VideoArrivalCadenceTests: XCTestCase {
    func testFirstFrameOnlyEstablishesTheTwoClockAnchors() {
        var cadence = VideoArrivalCadence()
        cadence.record(sourceSeconds: 20, hostSeconds: 100)
        XCTAssertEqual(cadence.host.count, 0)
        XCTAssertEqual(cadence.source.count, 0)
        XCTAssertNil(cadence.host.averageSeconds)
        XCTAssertNil(cadence.source.minimumSeconds)
        XCTAssertTrue(cadence.samples.isEmpty)
    }

    func testRegularSixtyFPSKeepsHostAndSourceStatisticsSeparate() throws {
        var cadence = VideoArrivalCadence()
        for frame in 0...60 {
            cadence.record(sourceSeconds: Double(frame) / 60, hostSeconds: 100 + Double(frame) / 60)
        }
        XCTAssertEqual(cadence.host.count, 60)
        XCTAssertEqual(cadence.source.count, 60)
        XCTAssertEqual(try XCTUnwrap(cadence.host.averageSeconds), 1 / 60.0, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(cadence.source.averageSeconds), 1 / 60.0, accuracy: 1e-12)
        XCTAssertEqual(cadence.sourceFastCount, 0)
        XCTAssertEqual(cadence.sourceSlowCount, 0)
    }

    func testBurstyDeliveryDoesNotBecomeASourceGap() throws {
        var cadence = VideoArrivalCadence()
        cadence.record(sourceSeconds: 0, hostSeconds: 100)
        cadence.record(sourceSeconds: 1 / 60.0, hostSeconds: 100.1)
        cadence.record(sourceSeconds: 2 / 60.0, hostSeconds: 100.1)
        XCTAssertEqual(cadence.host.minimumSeconds, 0)
        XCTAssertEqual(try XCTUnwrap(cadence.host.maximumSeconds), 0.1, accuracy: 1e-12)
        XCTAssertEqual(cadence.sourceSlowCount, 0)
        XCTAssertEqual(cadence.sourceFastCount, 0)
    }

    func testSourceGapAndDuplicateRetainTheirDiagnosticThresholds() {
        var cadence = VideoArrivalCadence()
        cadence.record(sourceSeconds: 0, hostSeconds: 0)
        cadence.record(sourceSeconds: 0.03, hostSeconds: 0.01)
        cadence.record(sourceSeconds: 0.03, hostSeconds: 0.02)
        XCTAssertEqual(cadence.sourceSlowCount, 1)
        XCTAssertEqual(cadence.sourceFastCount, 1)
        XCTAssertEqual(cadence.source.maximumSeconds, 0.03)
        XCTAssertEqual(cadence.source.minimumSeconds, 0)
    }

    func testSourceRegressionKeepsTheLastAcceptedSourceAnchor() throws {
        var cadence = VideoArrivalCadence()
        cadence.record(sourceSeconds: 1, hostSeconds: 10)
        cadence.record(sourceSeconds: 0.5, hostSeconds: 11)
        cadence.record(sourceSeconds: 1.25, hostSeconds: 12)
        XCTAssertEqual(cadence.host.count, 2)
        XCTAssertEqual(cadence.source.count, 1)
        XCTAssertEqual(try XCTUnwrap(cadence.source.averageSeconds), 0.25)
        XCTAssertEqual(cadence.samples.count, 1)
    }

    func testHostRegressionSkipsSourceUpdateAndReanchorsHost() {
        var cadence = VideoArrivalCadence()
        cadence.record(sourceSeconds: 1, hostSeconds: 10)
        cadence.record(sourceSeconds: 2, hostSeconds: 9)
        cadence.record(sourceSeconds: 3, hostSeconds: 11)
        XCTAssertEqual(cadence.host.count, 1)
        XCTAssertEqual(cadence.host.averageSeconds, 2)
        XCTAssertEqual(cadence.source.averageSeconds, 2)
    }

    func testLongRecordingRetainsOnlyTheFirstTenSamplePairs() throws {
        var cadence = VideoArrivalCadence()
        for frame in 0...100_000 {
            cadence.record(sourceSeconds: Double(frame) / 30, hostSeconds: Double(frame) / 30 + 10)
        }
        XCTAssertEqual(cadence.samples.count, 10)
        XCTAssertEqual(cadence.host.count, 100_000)
        XCTAssertEqual(cadence.source.count, 100_000)
        XCTAssertEqual(try XCTUnwrap(cadence.source.averageSeconds), 1 / 30.0, accuracy: 1e-12)
        XCTAssertEqual(cadence.sourceSlowCount, 100_000)
    }
}
