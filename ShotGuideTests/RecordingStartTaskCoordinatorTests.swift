import CameraSessionRuntime
import Synchronization
import XCTest

// RFC0151006: real Task lifetime and graph-independent recording-start ownership.
final class RecordingStartTaskCoordinatorTests: XCTestCase, @unchecked Sendable {
    @MainActor
    func testCurrentCompletionClearsTaskAndIdentityWithoutCancellation() async {
        let coordinator = RecordingStartTaskCoordinator()
        let identity = coordinator.begin()
        let gate = RecordingStartSuspensionGate()
        let task = Task { await gate.suspend() }
        coordinator.install(task)
        await gate.waitUntilSuspended()

        XCTAssertTrue(coordinator.finish(identity))

        XCTAssertNil(coordinator.pendingTask)
        XCTAssertFalse(coordinator.owns(identity))
        XCTAssertFalse(task.isCancelled)
        XCTAssertFalse(coordinator.finish(identity))
        await gate.resume()
        await task.value
    }

    @MainActor
    func testCancelledStartKeepsOwnershipUntilItsTerminalCleanup() async {
        let coordinator = RecordingStartTaskCoordinator()
        let identity = coordinator.begin()
        let gate = RecordingStartSuspensionGate()
        let cancellation = RecordingStartProbe()
        let completion = RecordingStartProbe()
        let task = Task {
            defer { completion.append(coordinator.finish(identity)) }
            await withTaskCancellationHandler {
                await gate.suspend()
            } onCancel: {
                cancellation.append(coordinator.pendingTask != nil)
            }
        }
        coordinator.install(task)
        await gate.waitUntilSuspended()

        coordinator.cancel()

        XCTAssertTrue(task.isCancelled)
        XCTAssertNotNil(coordinator.pendingTask)
        XCTAssertTrue(coordinator.owns(identity))
        XCTAssertEqual(cancellation.values, [true])
        XCTAssertEqual(completion.values, [])
        await gate.resume()
        await task.value
        XCTAssertEqual(completion.values, [true])
        XCTAssertNil(coordinator.pendingTask)
        XCTAssertFalse(coordinator.owns(identity))
    }

    @MainActor
    func testCancelledLateCompletionCannotReleaseReplacementAfterSlotInvalidation() async {
        let coordinator = RecordingStartTaskCoordinator()
        let oldIdentity = coordinator.begin()
        let oldGate = RecordingStartSuspensionGate()
        let completion = RecordingStartProbe()
        let oldTask = Task {
            await oldGate.suspend()
            completion.append(coordinator.finish(oldIdentity))
        }
        coordinator.install(oldTask)
        await oldGate.waitUntilSuspended()
        coordinator.cancel()
        coordinator.install(nil)

        let replacementIdentity = coordinator.begin()
        let replacementGate = RecordingStartSuspensionGate()
        let replacement = Task { await replacementGate.suspend() }
        coordinator.install(replacement)
        await replacementGate.waitUntilSuspended()
        await oldGate.resume()
        await oldTask.value

        XCTAssertEqual(completion.values, [false])
        XCTAssertTrue(oldTask.isCancelled)
        XCTAssertFalse(replacement.isCancelled)
        XCTAssertNotNil(coordinator.pendingTask)
        XCTAssertTrue(coordinator.owns(replacementIdentity))
        XCTAssertTrue(coordinator.finish(replacementIdentity))
        await replacementGate.resume()
        await replacement.value
    }

    @MainActor
    func testNilInstallationInvalidatesWithoutCancellingAndRetainedSnapshotCanDrain() async throws {
        let coordinator = RecordingStartTaskCoordinator()
        let identity = coordinator.begin()
        let gate = RecordingStartSuspensionGate()
        let task = Task { await gate.suspend() }
        coordinator.install(task)
        await gate.waitUntilSuspended()
        let snapshot = try XCTUnwrap(coordinator.pendingTask)

        coordinator.install(nil)

        XCTAssertNil(coordinator.pendingTask)
        XCTAssertFalse(coordinator.owns(identity))
        XCTAssertFalse(task.isCancelled)
        let drained = RecordingStartProbe()
        let waiter = Task {
            await snapshot.value
            drained.append(true)
        }
        XCTAssertEqual(drained.values, [])
        await gate.resume()
        await waiter.value
        await task.value
        XCTAssertEqual(drained.values, [true])
    }

    @MainActor
    func testInstallingReplacementKeepsIssuedIdentityAndDoesNotCancelPreviousHandle() async {
        let coordinator = RecordingStartTaskCoordinator()
        let previousIdentity = coordinator.begin()
        let previousGate = RecordingStartSuspensionGate()
        let previous = Task { await previousGate.suspend() }
        coordinator.install(previous)
        await previousGate.waitUntilSuspended()
        let replacementIdentity = coordinator.begin()
        let replacementGate = RecordingStartSuspensionGate()
        let replacement = Task { await replacementGate.suspend() }
        coordinator.install(replacement)
        await replacementGate.waitUntilSuspended()

        XCTAssertFalse(coordinator.owns(previousIdentity))
        XCTAssertTrue(coordinator.owns(replacementIdentity))
        XCTAssertFalse(previous.isCancelled)
        XCTAssertFalse(replacement.isCancelled)
        coordinator.cancel()
        XCTAssertTrue(replacement.isCancelled)
        XCTAssertFalse(previous.isCancelled)
        XCTAssertTrue(coordinator.finish(replacementIdentity))
        await previousGate.resume()
        await replacementGate.resume()
        await previous.value
        await replacement.value
    }

    @MainActor
    func testDetachedRepeatedCancellationPreservesIdentityAndAllowsHandlerSlotRead() async {
        let coordinator = RecordingStartTaskCoordinator()
        let identity = coordinator.begin()
        let gate = RecordingStartSuspensionGate()
        let cancellation = RecordingStartProbe()
        let task = Task {
            await withTaskCancellationHandler {
                await gate.suspend()
            } onCancel: {
                cancellation.append(coordinator.pendingTask != nil)
            }
        }
        coordinator.install(task)
        await gate.waitUntilSuspended()

        await Task.detached { coordinator.cancel() }.value
        coordinator.cancel()

        XCTAssertTrue(task.isCancelled)
        XCTAssertNotNil(coordinator.pendingTask)
        XCTAssertTrue(coordinator.owns(identity))
        XCTAssertEqual(cancellation.values, [true])
        XCTAssertTrue(coordinator.finish(identity))
        await gate.resume()
        await task.value
    }

    @MainActor
    func testReleasingCoordinatorCancelsItsRemainingTask() async {
        var coordinator: RecordingStartTaskCoordinator? = RecordingStartTaskCoordinator()
        weak let weakCoordinator = coordinator
        let gate = RecordingStartSuspensionGate()
        let cancellation = RecordingStartProbe()
        let task = Task {
            await withTaskCancellationHandler {
                await gate.suspend()
            } onCancel: {
                cancellation.append(true)
            }
        }
        coordinator?.install(task)
        await gate.waitUntilSuspended()

        coordinator = nil

        XCTAssertNil(weakCoordinator)
        XCTAssertTrue(task.isCancelled)
        XCTAssertEqual(cancellation.values, [true])
        await gate.resume()
        await task.value
    }

    @MainActor
    func testFinishingTaskReleasesCoordinatorRetainedByItsOperation() async throws {
        var coordinator: RecordingStartTaskCoordinator? = RecordingStartTaskCoordinator()
        weak let weakCoordinator = coordinator
        let identity = try XCTUnwrap(coordinator).begin()
        let gate = RecordingStartSuspensionGate()
        let completion = RecordingStartProbe()
        let task: Task<Void, Never>
        do {
            let retained = try XCTUnwrap(coordinator)
            task = Task {
                await gate.suspend()
                completion.append(retained.finish(identity))
            }
        }
        coordinator?.install(task)
        await gate.waitUntilSuspended()
        coordinator = nil
        XCTAssertNotNil(weakCoordinator)

        await gate.resume()
        await task.value

        XCTAssertEqual(completion.values, [true])
        XCTAssertNil(weakCoordinator)
    }
}

private final class RecordingStartProbe: Sendable {
    private let storage = Mutex<[Bool]>([])

    func append(_ value: Bool) {
        storage.withLock { $0.append(value) }
    }

    var values: [Bool] {
        storage.withLock { $0 }
    }
}

private actor RecordingStartSuspensionGate {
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
