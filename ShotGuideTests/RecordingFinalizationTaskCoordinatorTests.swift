import CameraSessionRuntime
import Observation
import Synchronization
import XCTest

// RFC0171006: real Task handles and Observation; the generic ID uses its actual
// public contract without a UIKit substitute or a mirrored controller algorithm.
final class RecordingFinalizationTaskCoordinatorTests: XCTestCase, @unchecked Sendable {
    @MainActor
    func testPendingTaskAndBackgroundIdentifierRemainObservable() async {
        let coordinator = RecordingFinalizationTaskCoordinator(invalidBackgroundTaskIdentifier: -1)
        let taskChanges = FinalizationTaskProbe()
        let leaseChanges = FinalizationTaskProbe()
        withObservationTracking {
            _ = coordinator.pendingTask
        } onChange: { taskChanges.append(1) }
        withObservationTracking {
            _ = coordinator.backgroundTaskIdentifier
        } onChange: { leaseChanges.append(1) }
        let task = Task {}
        coordinator.pendingTask = task
        coordinator.beginBackgroundTask { 42 }
        XCTAssertEqual(taskChanges.values, [1])
        XCTAssertEqual(leaseChanges.values, [1])
        XCTAssertEqual(coordinator.backgroundTaskIdentifier, 42)
        let cleared = FinalizationTaskProbe()
        withObservationTracking {
            _ = coordinator.pendingTask
        } onChange: { cleared.append(1) }
        coordinator.pendingTask = nil
        XCTAssertEqual(cleared.values, [1])
        XCTAssertFalse(task.isCancelled)
        coordinator.endBackgroundTask { XCTAssertEqual($0, 42) }
        await task.value
    }

    @MainActor
    func testRepeatedBeginAndEndInvokePlatformClosuresOnlyOnce() {
        let coordinator = RecordingFinalizationTaskCoordinator(invalidBackgroundTaskIdentifier: -1)
        var trace: [Int] = []
        coordinator.endBackgroundTask { trace.append($0) }
        coordinator.beginBackgroundTask { trace.append(1); return 41 }
        coordinator.beginBackgroundTask { trace.append(2); return 42 }
        XCTAssertEqual(trace, [1])
        XCTAssertEqual(coordinator.backgroundTaskIdentifier, 41)
        coordinator.endBackgroundTask { trace.append($0) }
        coordinator.endBackgroundTask { trace.append($0) }
        XCTAssertEqual(trace, [1, 41])
        XCTAssertEqual(coordinator.backgroundTaskIdentifier, -1)
    }

    @MainActor
    func testInvalidRegistrationCanBeRetriedAndDoesNotEndAnInvalidLease() {
        let coordinator = RecordingFinalizationTaskCoordinator(invalidBackgroundTaskIdentifier: -1)
        var trace: [Int] = []
        coordinator.beginBackgroundTask { trace.append(1); return -1 }
        coordinator.endBackgroundTask { trace.append($0) }
        coordinator.beginBackgroundTask { trace.append(2); return 7 }
        coordinator.endBackgroundTask { trace.append($0) }
        XCTAssertEqual(trace, [1, 2, 7])
        XCTAssertEqual(coordinator.backgroundTaskIdentifier, -1)
    }

    @MainActor
    func testEndInvalidatesBeforeReentrantPlatformCallbackAndPreservesNewLease() {
        let coordinator = RecordingFinalizationTaskCoordinator(invalidBackgroundTaskIdentifier: -1)
        var ended: [Int] = []
        coordinator.beginBackgroundTask { 9 }
        coordinator.endBackgroundTask { identifier in
            XCTAssertEqual(coordinator.backgroundTaskIdentifier, -1)
            ended.append(identifier)
            coordinator.beginBackgroundTask { 10 }
        }
        XCTAssertEqual(coordinator.backgroundTaskIdentifier, 10)
        coordinator.endBackgroundTask { ended.append($0) }
        XCTAssertEqual(ended, [9, 10])
        XCTAssertEqual(coordinator.backgroundTaskIdentifier, -1)
    }

    @MainActor
    func testReplacementAndNilKeepPreviousSnapshotsDrainingWithoutCancellation() async {
        let coordinator = RecordingFinalizationTaskCoordinator(invalidBackgroundTaskIdentifier: -1)
        let previousGate = FinalizationTaskSuspensionGate()
        let replacementGate = FinalizationTaskSuspensionGate()
        let finished = FinalizationTaskProbe()
        let previous = Task { await previousGate.suspend(); finished.append(1) }
        let replacement = Task { await replacementGate.suspend(); finished.append(2) }
        coordinator.pendingTask = previous
        await previousGate.waitUntilSuspended()
        let shutdownSnapshot = coordinator.pendingTask
        coordinator.pendingTask = replacement
        await replacementGate.waitUntilSuspended()
        let replacementSnapshot = coordinator.pendingTask
        coordinator.pendingTask = nil
        XCTAssertFalse(previous.isCancelled)
        XCTAssertFalse(replacement.isCancelled)
        XCTAssertNil(coordinator.pendingTask)
        XCTAssertEqual(finished.values, [])
        await previousGate.resume()
        await shutdownSnapshot?.value
        XCTAssertEqual(finished.values, [1])
        await replacementGate.resume()
        await replacementSnapshot?.value
        XCTAssertEqual(finished.values, [1, 2])
    }

    @MainActor
    func testOwnerDeinitDoesNotCancelOutstandingFinalization() async throws {
        var coordinator: RecordingFinalizationTaskCoordinator<Int>? =
            RecordingFinalizationTaskCoordinator(invalidBackgroundTaskIdentifier: -1)
        weak let weakCoordinator = coordinator
        let gate = FinalizationTaskSuspensionGate()
        let cancellation = FinalizationTaskProbe()
        let finished = FinalizationTaskProbe()
        let task = Task {
            await withTaskCancellationHandler {
                await gate.suspend()
                finished.append(1)
            } onCancel: { cancellation.append(1) }
        }
        coordinator?.pendingTask = task
        coordinator?.beginBackgroundTask { 12 }
        await gate.waitUntilSuspended()
        let shutdownSnapshot = try XCTUnwrap(coordinator?.pendingTask)
        coordinator = nil
        XCTAssertNil(weakCoordinator)
        XCTAssertFalse(task.isCancelled)
        XCTAssertEqual(cancellation.values, [])
        await gate.resume()
        await shutdownSnapshot.value
        XCTAssertEqual(finished.values, [1])
        XCTAssertEqual(cancellation.values, [])
    }

    @MainActor
    func testTaskRetainsOwnerUntilItsCallerClearsThePendingSlot() async throws {
        var coordinator: RecordingFinalizationTaskCoordinator<Int>? =
            RecordingFinalizationTaskCoordinator(invalidBackgroundTaskIdentifier: -1)
        weak let weakCoordinator = coordinator
        let gate = FinalizationTaskSuspensionGate()
        let finished = FinalizationTaskProbe()
        let task: Task<Void, Never>
        do {
            let retained = try XCTUnwrap(coordinator)
            task = Task {
                await gate.suspend()
                retained.pendingTask = nil
                finished.append(1)
            }
        }
        coordinator?.pendingTask = task
        await gate.waitUntilSuspended()
        coordinator = nil
        XCTAssertNotNil(weakCoordinator)
        await gate.resume()
        await task.value
        XCTAssertEqual(finished.values, [1])
        XCTAssertNil(weakCoordinator)
    }
}

private final class FinalizationTaskProbe: Sendable {
    private let storage = Mutex<[Int]>([])
    func append(_ value: Int) { storage.withLock { $0.append(value) } }
    var values: [Int] { storage.withLock { $0 } }
}

private actor FinalizationTaskSuspensionGate {
    private var suspended = false
    private var operation: CheckedContinuation<Void, Never>?
    private var readiness: CheckedContinuation<Void, Never>?
    func suspend() async {
        await withCheckedContinuation { continuation in
            operation = continuation
            suspended = true
            readiness?.resume()
            readiness = nil
        }
    }
    func waitUntilSuspended() async {
        guard !suspended else { return }
        await withCheckedContinuation { readiness = $0 }
    }
    func resume() {
        operation?.resume()
        operation = nil
    }
}
