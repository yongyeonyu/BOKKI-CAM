import Foundation
import XCTest
@testable import StillModes

final class FocusStackCaptureRuntimeTests: XCTestCase {
    // PHAPQ01010: a normal close-focus Photo performs exactly one native request.
    func testOrdinaryPhotoDoesNotBracketOrMoveFocus() async throws {
        var requests = 0
        let outcome = try await FocusStackCaptureRuntime.execute(
            plan: AdaptiveFocusStackPlanner.plan(nearSubject: true),
            originalFocusPosition: 0.88,
            captureNativeSingleFrame: { requests += 1; return 42 },
            setFocus: { _ in XCTFail("Ordinary Photo must preserve autofocus") },
            captureStackFrame: { XCTFail("Ordinary Photo must not bracket"); return 0 },
            restoreFocus: { XCTFail("No focus change needs restoring") },
            merge: { _ in XCTFail("No merge should run"); return Optional<Int>.none }
        )
        guard case .nativeSingleFrame(let frame) = outcome else { return XCTFail("Expected one frame") }
        XCTAssertEqual(frame, 42)
        XCTAssertEqual(requests, 1)
    }

    func testFocusPositionsAreClampedAndDeduplicatedBeforeSequentialCapture() async throws {
        var events: [String] = []
        var frameID = 0
        let plan = FocusStackPlan(
            frameCount: 3,
            focusOffsets: [0, 0.001, 0.006],
            maximumDuration: 0.24,
            requiresStableScene: true
        )

        let outcome = try await FocusStackCaptureRuntime.execute(
            plan: plan,
            originalFocusPosition: 0.997,
            captureNativeSingleFrame: { XCTFail("The stack should use multiple focus positions"); return 0 },
            setFocus: { position in events.append("focus:\(position)") },
            captureStackFrame: {
                frameID += 1
                events.append("capture:\(frameID)")
                return frameID
            },
            restoreFocus: { events.append("restore") },
            merge: { frames in
                events.append("merge")
                return frames.count
            }
        )

        guard case let .merged(nativeFrame, result, frames, positions) = outcome else {
            return XCTFail("Expected merged focus stack")
        }
        XCTAssertEqual(nativeFrame, 2)
        XCTAssertEqual(result, 2)
        XCTAssertEqual(frames, [1, 2])
        XCTAssertEqual(positions.count, 2)
        XCTAssertEqual(positions[0], 0.997, accuracy: 0.0001)
        XCTAssertEqual(positions[1], 1, accuracy: 0.0001)
        XCTAssertEqual(events.map { $0.hasPrefix("focus:") ? "focus" : $0 }, [
            "focus", "capture:1", "focus", "capture:2", "restore", "merge"
        ])
    }

    func testSingleDistinctClampedPositionUsesNativeCaptureWithoutChangingFocus() async throws {
        var focusChangeCount = 0
        var restoreCount = 0
        let plan = FocusStackPlan(
            frameCount: 3,
            focusOffsets: [0.1, 0.2, 0.3],
            maximumDuration: 0.24,
            requiresStableScene: true
        )

        let outcome = try await FocusStackCaptureRuntime.execute(
            plan: plan,
            originalFocusPosition: 0.9,
            captureNativeSingleFrame: { 7 },
            setFocus: { _ in focusChangeCount += 1 },
            captureStackFrame: { XCTFail("No stack frame should be captured"); return 0 },
            restoreFocus: { restoreCount += 1 },
            merge: { _ in XCTFail("No merge should be requested"); return nil as Int? }
        )

        guard case .nativeSingleFrame(7) = outcome else {
            return XCTFail("Expected native single frame")
        }
        XCTAssertEqual(focusChangeCount, 0)
        XCTAssertEqual(restoreCount, 0)
    }

    func testPartialCaptureFailureRestoresFocusAndReturnsFirstFrame() async throws {
        var captureCount = 0
        var restoreCount = 0
        let plan = makePlan()

        let outcome = try await FocusStackCaptureRuntime.execute(
            plan: plan,
            originalFocusPosition: 0.5,
            captureNativeSingleFrame: { XCTFail("Expected stack capture"); return 0 },
            setFocus: { _ in },
            captureStackFrame: {
                captureCount += 1
                if captureCount == 1 { return 11 }
                throw TestFailure.expected
            },
            restoreFocus: { restoreCount += 1 },
            merge: { _ in XCTFail("Partial captures must not merge"); return nil as Int? }
        )

        guard case let .fallback(frame, reason, positions) = outcome else {
            return XCTFail("Expected native-frame fallback")
        }
        XCTAssertEqual(frame, 11)
        XCTAssertEqual(reason, TestFailure.expected.localizedDescription)
        XCTAssertEqual(positions.count, 1)
        XCTAssertEqual(restoreCount, 1)
    }

    func testCancellationAfterOneFrameStillAttemptsRestoreBeforeFallback() async throws {
        let probe = FocusStackRuntimeProbe()
        let plan = makePlan()

        let operation = Task {
            try await FocusStackCaptureRuntime.execute(
                plan: plan,
                originalFocusPosition: 0.5,
                captureNativeSingleFrame: { 0 },
                setFocus: { _ in },
                captureStackFrame: {
                    await probe.recordCapture()
                    withUnsafeCurrentTask { $0?.cancel() }
                    return 23
                },
                restoreFocus: {
                    await probe.recordRestore(wasCancelled: Task.isCancelled)
                },
                merge: { _ in nil as Int? }
            )
        }

        let outcome = try await operation.value
        guard case let .fallback(frame, _, positions) = outcome else {
            return XCTFail("Expected first-frame fallback after cancellation")
        }
        XCTAssertEqual(frame, 23)
        XCTAssertEqual(positions.count, 1)
        let snapshot = await probe.snapshot()
        XCTAssertEqual(snapshot.captures, 1)
        XCTAssertEqual(snapshot.restores, 1)
        XCTAssertTrue(snapshot.restoreObservedCancellation)
    }

    func testFocusFailureBeforeFirstFrameRestoresThenThrows() async {
        var restoreCount = 0

        do {
            _ = try await FocusStackCaptureRuntime.execute(
                plan: makePlan(),
                originalFocusPosition: 0.5,
                captureNativeSingleFrame: { XCTFail("Expected stack capture"); return 0 },
                setFocus: { _ in throw TestFailure.expected },
                captureStackFrame: { 1 },
                restoreFocus: { restoreCount += 1 },
                merge: { _ in 1 as Int? }
            )
            XCTFail("Expected the focus error")
        } catch {
            XCTAssertEqual(error.localizedDescription, TestFailure.expected.localizedDescription)
        }
        XCTAssertEqual(restoreCount, 1)
    }

    func testMergeRejectionFallsBackToMiddleCapturedFrame() async throws {
        var frameID = 0
        var restoreCount = 0

        let outcome = try await FocusStackCaptureRuntime.execute(
            plan: makePlan(),
            originalFocusPosition: 0.5,
            captureNativeSingleFrame: { XCTFail("Expected stack capture"); return 0 },
            setFocus: { _ in },
            captureStackFrame: { frameID += 1; return frameID },
            restoreFocus: { restoreCount += 1 },
            merge: { _ in nil as Int? }
        )

        guard case let .fallback(frame, reason, positions) = outcome else {
            return XCTFail("Expected fallback after registration rejection")
        }
        XCTAssertEqual(frame, 2)
        XCTAssertEqual(reason, "registration_rejected")
        XCTAssertEqual(positions.count, 3)
        XCTAssertEqual(restoreCount, 1)
    }

    private func makePlan() -> FocusStackPlan {
        FocusStackPlan(
            frameCount: 3,
            focusOffsets: [-0.04, 0, 0.04],
            maximumDuration: 0.24,
            requiresStableScene: true
        )
    }
}

private enum TestFailure: Error, LocalizedError {
    case expected

    var errorDescription: String? { "expected focus-stack failure" }
}

private actor FocusStackRuntimeProbe {
    struct Snapshot: Sendable {
        let captures: Int
        let restores: Int
        let restoreObservedCancellation: Bool
    }

    private var captureCount = 0
    private var restoreCount = 0
    private var restoreObservedCancellation = false

    func recordCapture() {
        captureCount += 1
    }

    func recordRestore(wasCancelled: Bool) {
        restoreCount += 1
        restoreObservedCancellation = wasCancelled
    }

    func snapshot() -> Snapshot {
        Snapshot(
            captures: captureCount,
            restores: restoreCount,
            restoreObservedCancellation: restoreObservedCancellation
        )
    }
}
