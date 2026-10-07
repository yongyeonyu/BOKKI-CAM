import CameraSessionRuntime
import Observation
import Synchronization
import XCTest

// RFC0141006: exercise real Task cancellation, late completion and Observation.
final class CameraCaptureTaskCoordinatorTests: XCTestCase, @unchecked Sendable {
    @MainActor
    func testInvalidationCancelsBeforeClearingAndAllowsHandlerToReadSlot() async {
        let coordinator = CaptureTaskCoordinator()
        let gate = CaptureTaskSuspensionGate()
        let probe = CaptureTaskProbe()
        let task = Task {
            await withTaskCancellationHandler {
                await gate.suspend()
            } onCancel: {
                probe.append(coordinator.hasTask)
            }
        }
        coordinator.install(task)
        await gate.waitUntilSuspended()

        coordinator.invalidate()

        XCTAssertTrue(task.isCancelled)
        XCTAssertEqual(coordinator.generation, 1)
        XCTAssertFalse(coordinator.hasTask)
        XCTAssertEqual(probe.values, [true])
        await gate.resume()
        await task.value
    }

    @MainActor
    func testCancelledLateCompletionCannotClearReplacementTask() async {
        let coordinator = CaptureTaskCoordinator()
        let oldGeneration = coordinator.generation
        let oldGate = CaptureTaskSuspensionGate()
        let completion = CaptureTaskProbe()
        let oldTask = Task {
            await oldGate.suspend()
            completion.append(coordinator.finish(if: oldGeneration))
        }
        coordinator.install(oldTask)
        await oldGate.waitUntilSuspended()
        coordinator.invalidate()

        let replacementGate = CaptureTaskSuspensionGate()
        let replacement = Task { await replacementGate.suspend() }
        coordinator.install(replacement)
        await replacementGate.waitUntilSuspended()
        await oldGate.resume()
        await oldTask.value

        XCTAssertTrue(oldTask.isCancelled)
        XCTAssertEqual(completion.values, [false])
        XCTAssertEqual(coordinator.generation, 1)
        XCTAssertTrue(coordinator.hasTask)
        XCTAssertFalse(replacement.isCancelled)
        XCTAssertTrue(coordinator.finish(if: coordinator.generation))
        await replacementGate.resume()
        await replacement.value
    }

    @MainActor
    func testCurrentCompletionKeepsGenerationAndDoesNotCancelIncludingRepeatedCleanup() async {
        let coordinator = CaptureTaskCoordinator()
        let gate = CaptureTaskSuspensionGate()
        let task = Task { await gate.suspend() }
        coordinator.install(task)
        await gate.waitUntilSuspended()
        let generation = coordinator.generation

        XCTAssertTrue(coordinator.finish(if: generation))
        XCTAssertFalse(coordinator.hasTask)
        XCTAssertEqual(coordinator.generation, generation)
        XCTAssertFalse(task.isCancelled)
        XCTAssertTrue(coordinator.finish(if: generation))
        XCTAssertFalse(coordinator.finish(if: generation &+ 1))
        await gate.resume()
        await task.value
    }

    @MainActor
    func testDetachedCancellationPreservesSlotAndGeneration() async {
        let coordinator = CaptureTaskCoordinator()
        let gate = CaptureTaskSuspensionGate()
        let probe = CaptureTaskProbe()
        let task = Task {
            await withTaskCancellationHandler {
                await gate.suspend()
            } onCancel: {
                probe.append(coordinator.hasTask)
            }
        }
        coordinator.install(task)
        await gate.waitUntilSuspended()
        let generation = coordinator.generation

        await Task.detached { coordinator.cancel() }.value

        XCTAssertTrue(task.isCancelled)
        XCTAssertTrue(coordinator.hasTask)
        XCTAssertEqual(coordinator.generation, generation)
        XCTAssertEqual(probe.values, [true])
        XCTAssertTrue(coordinator.finish(if: generation))
        await gate.resume()
        await task.value
    }

    @MainActor
    func testInstallationKeepsGenerationAndDoesNotCancelPreviousHandle() async {
        let coordinator = CaptureTaskCoordinator()
        let previous = Task {}
        let replacement = Task {}
        coordinator.install(previous)
        coordinator.install(replacement)

        XCTAssertEqual(coordinator.generation, 0)
        XCTAssertTrue(coordinator.hasTask)
        XCTAssertFalse(previous.isCancelled)
        XCTAssertFalse(replacement.isCancelled)
        coordinator.cancel()
        XCTAssertTrue(replacement.isCancelled)
        XCTAssertFalse(previous.isCancelled)
        XCTAssertTrue(coordinator.finish(if: 0))
        await previous.value
        await replacement.value
    }

    @MainActor
    func testGenerationRemainsObservableWhileTaskSlotRemainsIgnored() async {
        let coordinator = CaptureTaskCoordinator()
        let generationChanges = CaptureTaskProbe()
        let slotChanges = CaptureTaskProbe()
        withObservationTracking {
            _ = coordinator.generation
        } onChange: {
            generationChanges.append(true)
        }
        withObservationTracking {
            _ = coordinator.hasTask
        } onChange: {
            slotChanges.append(true)
        }
        let task = Task {}
        coordinator.install(task)
        XCTAssertTrue(coordinator.finish(if: 0))
        XCTAssertEqual(generationChanges.values, [])
        XCTAssertEqual(slotChanges.values, [])

        coordinator.invalidate()

        XCTAssertEqual(generationChanges.values, [true])
        XCTAssertEqual(slotChanges.values, [])
        await task.value
    }

    @MainActor
    func testReleasingCoordinatorCancelsItsRemainingTask() async {
        var coordinator: CaptureTaskCoordinator? = CaptureTaskCoordinator()
        weak let weakCoordinator = coordinator
        let gate = CaptureTaskSuspensionGate()
        let probe = CaptureTaskProbe()
        let task = Task {
            await withTaskCancellationHandler {
                await gate.suspend()
            } onCancel: {
                probe.append(true)
            }
        }
        coordinator?.install(task)
        await gate.waitUntilSuspended()

        coordinator = nil

        XCTAssertNil(weakCoordinator)
        XCTAssertTrue(task.isCancelled)
        XCTAssertEqual(probe.values, [true])
        await gate.resume()
        await task.value
    }
}

private final class CaptureTaskProbe: Sendable {
    private let storage = Mutex<[Bool]>([])

    func append(_ value: Bool) {
        storage.withLock { $0.append(value) }
    }

    var values: [Bool] {
        storage.withLock { $0 }
    }
}

private actor CaptureTaskSuspensionGate {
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
