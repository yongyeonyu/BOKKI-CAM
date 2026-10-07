import CameraSessionRuntime
import Observation
import Synchronization
import XCTest

// RFC0161006: exercise real lifecycle slots, Observation, cancellation and drain.
final class CaptureLifecycleTaskCoordinatorTests: XCTestCase, @unchecked Sendable {
    @MainActor
    func testGenerationAndShutdownRemainObservableWhileStartupStaysIgnored() async {
        let coordinator = CaptureLifecycleTaskCoordinator()
        let generationChanges = LifecycleTaskProbe()
        let shutdownChanges = LifecycleTaskProbe()
        let startupChanges = LifecycleTaskProbe()
        withObservationTracking {
            _ = coordinator.generation
        } onChange: {
            generationChanges.append(1)
        }
        withObservationTracking {
            _ = coordinator.shutdownTask
        } onChange: {
            shutdownChanges.append(1)
        }
        withObservationTracking {
            _ = coordinator.pendingStartupTask
        } onChange: {
            startupChanges.append(1)
        }
        let startup = Task {}
        let shutdown = Task {}
        coordinator.installStartup(startup)
        XCTAssertEqual(generationChanges.values, [])
        XCTAssertEqual(shutdownChanges.values, [])
        XCTAssertEqual(startupChanges.values, [])

        coordinator.generation = 41
        coordinator.shutdownTask = shutdown

        XCTAssertEqual(coordinator.generation, 41)
        XCTAssertEqual(generationChanges.values, [1])
        XCTAssertEqual(shutdownChanges.values, [1])
        XCTAssertEqual(startupChanges.values, [])
        XCTAssertFalse(startup.isCancelled)
        XCTAssertFalse(shutdown.isCancelled)
        coordinator.installStartup(nil)
        coordinator.shutdownTask = nil
        await startup.value
        await shutdown.value
    }

    @MainActor
    func testDetachedRepeatedStartupCancellationKeepsSlotsAndAllowsHandlerSnapshotRead() async {
        let coordinator = CaptureLifecycleTaskCoordinator()
        let startupGate = LifecycleTaskSuspensionGate()
        let shutdownGate = LifecycleTaskSuspensionGate()
        let startupCancellation = LifecycleTaskProbe()
        let shutdownCancellation = LifecycleTaskProbe()
        let startup = Task {
            await withTaskCancellationHandler {
                await startupGate.suspend()
            } onCancel: {
                startupCancellation.append(coordinator.pendingStartupTask != nil ? 1 : 0)
            }
        }
        let shutdown = Task {
            await withTaskCancellationHandler {
                await shutdownGate.suspend()
            } onCancel: {
                shutdownCancellation.append(1)
            }
        }
        coordinator.installStartup(startup)
        coordinator.shutdownTask = shutdown
        await startupGate.waitUntilSuspended()
        await shutdownGate.waitUntilSuspended()
        coordinator.generation = 28
        XCTAssertFalse(startup.isCancelled)
        XCTAssertFalse(shutdown.isCancelled)

        await Task.detached { coordinator.cancelStartup() }.value
        coordinator.cancelStartup()

        XCTAssertTrue(startup.isCancelled)
        XCTAssertFalse(shutdown.isCancelled)
        XCTAssertNotNil(coordinator.pendingStartupTask)
        XCTAssertNotNil(coordinator.shutdownTask)
        XCTAssertEqual(coordinator.generation, 28)
        XCTAssertEqual(startupCancellation.values, [1])
        XCTAssertEqual(shutdownCancellation.values, [])
        coordinator.installStartup(nil)
        coordinator.shutdownTask = nil
        await startupGate.resume()
        await shutdownGate.resume()
        await startup.value
        await shutdown.value
    }

    @MainActor
    func testStartupReplacementKeepsGenerationAndDoesNotCancelPreviousHandle() async {
        let coordinator = CaptureLifecycleTaskCoordinator()
        coordinator.generation = 17
        let previousGate = LifecycleTaskSuspensionGate()
        let replacementGate = LifecycleTaskSuspensionGate()
        let previous = Task { await previousGate.suspend() }
        let replacement = Task { await replacementGate.suspend() }
        coordinator.installStartup(previous)
        await previousGate.waitUntilSuspended()
        coordinator.installStartup(replacement)
        await replacementGate.waitUntilSuspended()

        XCTAssertEqual(coordinator.generation, 17)
        XCTAssertFalse(previous.isCancelled)
        XCTAssertFalse(replacement.isCancelled)
        coordinator.cancelStartup()
        XCTAssertFalse(previous.isCancelled)
        XCTAssertTrue(replacement.isCancelled)
        coordinator.installStartup(nil)
        await previousGate.resume()
        await replacementGate.resume()
        await previous.value
        await replacement.value
    }

    @MainActor
    func testClearingStartupKeepsUncancelledSnapshotAvailableForDrain() async throws {
        let coordinator = CaptureLifecycleTaskCoordinator()
        coordinator.generation = 9
        let gate = LifecycleTaskSuspensionGate()
        let startup = Task { await gate.suspend() }
        coordinator.installStartup(startup)
        await gate.waitUntilSuspended()
        let snapshot = try XCTUnwrap(coordinator.pendingStartupTask)

        coordinator.installStartup(nil)

        XCTAssertNil(coordinator.pendingStartupTask)
        XCTAssertFalse(startup.isCancelled)
        XCTAssertEqual(coordinator.generation, 9)
        let drained = LifecycleTaskProbe()
        let waiter = Task {
            await snapshot.value
            drained.append(1)
        }
        XCTAssertEqual(drained.values, [])
        await gate.resume()
        await waiter.value
        await startup.value
        XCTAssertEqual(drained.values, [1])
    }

    @MainActor
    func testShutdownSnapshotContinuesItsOrderedDrainAfterReplacementAndClearing() async throws {
        let coordinator = CaptureLifecycleTaskCoordinator()
        coordinator.generation = 3
        let gate = LifecycleTaskSuspensionGate()
        let completionOrder = LifecycleTaskProbe()
        let previous = Task {
            await gate.suspend()
            completionOrder.append(1)
        }
        coordinator.shutdownTask = previous
        await gate.waitUntilSuspended()
        let previousSnapshot = try XCTUnwrap(coordinator.shutdownTask)
        let replacement = Task {
            await previousSnapshot.value
            completionOrder.append(2)
        }
        coordinator.shutdownTask = replacement
        let replacementSnapshot = try XCTUnwrap(coordinator.shutdownTask)
        coordinator.shutdownTask = nil

        XCTAssertFalse(previous.isCancelled)
        XCTAssertFalse(replacement.isCancelled)
        XCTAssertEqual(coordinator.generation, 3)
        XCTAssertEqual(completionOrder.values, [])
        await gate.resume()
        await replacementSnapshot.value
        await previous.value
        XCTAssertEqual(completionOrder.values, [1, 2])
    }

    @MainActor
    func testReleasingCoordinatorCancelsStartupAndLetsShutdownComplete() async {
        var coordinator: CaptureLifecycleTaskCoordinator? = CaptureLifecycleTaskCoordinator()
        weak let weakCoordinator = coordinator
        let startupGate = LifecycleTaskSuspensionGate()
        let shutdownGate = LifecycleTaskSuspensionGate()
        let startupCancellation = LifecycleTaskProbe()
        let shutdownCancellation = LifecycleTaskProbe()
        let startup = Task {
            await withTaskCancellationHandler {
                await startupGate.suspend()
            } onCancel: {
                startupCancellation.append(1)
            }
        }
        let shutdown = Task {
            await withTaskCancellationHandler {
                await shutdownGate.suspend()
            } onCancel: {
                shutdownCancellation.append(1)
            }
        }
        coordinator?.installStartup(startup)
        coordinator?.shutdownTask = shutdown
        await startupGate.waitUntilSuspended()
        await shutdownGate.waitUntilSuspended()

        coordinator = nil

        XCTAssertNil(weakCoordinator)
        XCTAssertTrue(startup.isCancelled)
        XCTAssertFalse(shutdown.isCancelled)
        XCTAssertEqual(startupCancellation.values, [1])
        XCTAssertEqual(shutdownCancellation.values, [])
        await startupGate.resume()
        await shutdownGate.resume()
        await startup.value
        await shutdown.value
        XCTAssertEqual(shutdownCancellation.values, [])
    }

    @MainActor
    func testCompletedStartupReleasesCoordinatorRetainedByItsOperation() async throws {
        var coordinator: CaptureLifecycleTaskCoordinator? = CaptureLifecycleTaskCoordinator()
        weak let weakCoordinator = coordinator
        let gate = LifecycleTaskSuspensionGate()
        let completed = LifecycleTaskProbe()
        let task: Task<Void, Never>
        do {
            let retained = try XCTUnwrap(coordinator)
            task = Task {
                await gate.suspend()
                retained.installStartup(nil)
                completed.append(1)
            }
        }
        coordinator?.installStartup(task)
        await gate.waitUntilSuspended()
        coordinator = nil
        XCTAssertNotNil(weakCoordinator)

        await gate.resume()
        await task.value

        XCTAssertEqual(completed.values, [1])
        XCTAssertNil(weakCoordinator)
    }
}

private final class LifecycleTaskProbe: Sendable {
    private let storage = Mutex<[Int]>([])

    func append(_ value: Int) {
        storage.withLock { $0.append(value) }
    }

    var values: [Int] {
        storage.withLock { $0 }
    }
}

private actor LifecycleTaskSuspensionGate {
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
