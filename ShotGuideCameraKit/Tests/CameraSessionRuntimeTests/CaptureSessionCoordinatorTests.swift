import CameraContracts
import XCTest
@testable import CameraSessionRuntime

final class CaptureSessionCoordinatorTests: XCTestCase {
    func testColdStartPublishesOnlyAfterReadiness() async throws {
        let coordinator = CaptureSessionCoordinator()
        let plan = makePlan(family: .single, generation: 1, mode: .photo)

        try await coordinator.prepare(plan, stop: {})
        let value = try await coordinator.start(generation: plan.generation) { _ in "single" }

        XCTAssertEqual(value, "single")
        let startingSnapshot = await coordinator.snapshot()
        XCTAssertEqual(startingSnapshot.phase, .starting)
        try await coordinator.publish(makeReadiness(for: plan))
        let snapshot = await coordinator.snapshot()
        XCTAssertEqual(snapshot.phase, .ready)
        XCTAssertEqual(snapshot.plan, plan)
    }

    func testNewPrepareSupersedesInFlightStartAndStopsOldBackendFirst() async throws {
        let coordinator = CaptureSessionCoordinator()
        let latch = AsyncLatch()
        let stops = EventRecorder()
        let first = makePlan(family: .single, generation: 1, mode: .photo)
        let second = makePlan(family: .multiCam, generation: 2, mode: .dualCapture)
        try await coordinator.prepare(first, stop: { await stops.append("single") })

        let firstStart = Task {
            try await coordinator.start(generation: first.generation) { _ in
                await latch.wait()
                return "first"
            }
        }
        await waitUntil { await coordinator.snapshot().phase == .starting }
        let secondPrepare = Task {
            try await coordinator.prepare(second, stop: { await stops.append("multiCam") })
        }
        await waitUntil { await coordinator.snapshot().latestRequestID == 2 }
        await latch.open()

        do {
            _ = try await firstStart.value
            XCTFail("Superseded start must not publish a result")
        } catch let error as CaptureSessionCoordinatorError {
            XCTAssertEqual(error, .superseded(first.generation))
        }
        try await secondPrepare.value
        let stoppedFamilies = await stops.values()
        let secondSnapshot = await coordinator.snapshot()
        XCTAssertEqual(stoppedFamilies, ["single"])
        XCTAssertEqual(secondSnapshot.plan, second)
    }

    func testWarmReconfigureKeepsBackendAndRequiresNewReadiness() async throws {
        let coordinator = CaptureSessionCoordinator()
        let stops = EventRecorder()
        let first = makePlan(family: .single, generation: 1, mode: .photo, lensID: "wide")
        let second = makePlan(family: .single, generation: 2, mode: .video, lensID: "tele")
        try await makeReady(coordinator, plan: first, stops: stops)

        let value = try await coordinator.reconfigure(second) { _ in 42 }

        XCTAssertEqual(value, 42)
        let startingSnapshot = await coordinator.snapshot()
        let stoppedFamilies = await stops.values()
        XCTAssertEqual(startingSnapshot.phase, .starting)
        XCTAssertEqual(stoppedFamilies, [])
        try await coordinator.publish(makeReadiness(for: second))
        let readySnapshot = await coordinator.snapshot()
        XCTAssertEqual(readySnapshot.plan, second)
    }

    func testLatestWarmReconfigureRunsAfterSupersededOperationWithoutOverlap() async throws {
        let coordinator = CaptureSessionCoordinator()
        let latch = AsyncLatch()
        let events = EventRecorder()
        let first = makePlan(family: .single, generation: 1, mode: .photo)
        let second = makePlan(family: .single, generation: 2, mode: .video, lensID: "wide")
        let third = makePlan(family: .single, generation: 3, mode: .video, lensID: "tele")
        try await makeReady(coordinator, plan: first, stops: EventRecorder())

        let secondTask = Task {
            try await coordinator.reconfigure(second) { _ in
                await events.append("second_begin")
                await latch.wait()
                await events.append("second_end")
                return 2
            }
        }
        await waitUntil { await coordinator.snapshot().phase == .starting }
        let thirdTask = Task {
            try await coordinator.reconfigure(third) { _ in
                await events.append("third_begin")
                await events.append("third_end")
                return 3
            }
        }
        await waitUntil { await coordinator.snapshot().latestRequestID == 3 }
        secondTask.cancel()
        await latch.open()

        do {
            _ = try await secondTask.value
            XCTFail("Intermediate reconfigure must be superseded")
        } catch let error as CaptureSessionCoordinatorError {
            XCTAssertEqual(error, .superseded(second.generation))
        }
        let thirdValue = try await thirdTask.value
        XCTAssertEqual(thirdValue, 3)
        try await coordinator.publish(makeReadiness(for: third))
        let recordedEvents = await events.values()
        XCTAssertEqual(
            recordedEvents,
            ["second_begin", "second_end", "third_begin", "third_end"]
        )
    }

    func testSupersededLeaseStopsFormatWorkBeforeLatestPrepareRuns() async throws {
        let coordinator = CaptureSessionCoordinator()
        let firstCheckpointReached = AsyncLatch()
        let continueFirstOperation = AsyncLatch()
        let events = EventRecorder()
        let first = makePlan(family: .multiCam, generation: 1, mode: .dualCapture)
        let second = makePlan(family: .multiPhoto, generation: 2, mode: .multiPhoto)
        try await coordinator.prepare(first, stop: { await events.append("stop_multiCam") })

        let firstStart = Task {
            try await coordinator.start(generation: first.generation) { lease in
                await events.append("format_1")
                await firstCheckpointReached.open()
                await continueFirstOperation.wait()
                try await lease.checkpoint()
                await events.append("format_2")
                return true
            }
        }
        await firstCheckpointReached.wait()
        let secondPrepare = Task {
            try await coordinator.prepare(second, stop: { await events.append("stop_multiPhoto") })
        }
        await waitUntil { await coordinator.snapshot().latestRequestID == 2 }
        await continueFirstOperation.open()

        do {
            _ = try await firstStart.value
            XCTFail("Superseded format work must stop at its next lease checkpoint")
        } catch let error as CaptureSessionCoordinatorError {
            XCTAssertEqual(error, .superseded(first.generation))
        }
        try await secondPrepare.value
        let recordedEvents = await events.values()
        let finalSnapshot = await coordinator.snapshot()
        XCTAssertEqual(recordedEvents, ["format_1", "stop_multiCam"])
        XCTAssertEqual(finalSnapshot.plan, second)
    }

    func testIncompatibleReconfigureIsRejectedWithoutStoppingActiveGraph() async throws {
        let coordinator = CaptureSessionCoordinator()
        let stops = EventRecorder()
        let single = makePlan(family: .single, generation: 1, mode: .photo)
        let multi = makePlan(family: .multiCam, generation: 2, mode: .dualCapture)
        try await makeReady(coordinator, plan: single, stops: stops)

        do {
            _ = try await coordinator.reconfigure(multi) { _ in "invalid" }
            XCTFail("Cross-family warm reconfigure must fail")
        } catch let error as CaptureSessionCoordinatorError {
            XCTAssertEqual(error, .incompatibleReconfiguration(.single, .multiCam))
        }
        let snapshot = await coordinator.snapshot()
        let stoppedFamilies = await stops.values()
        XCTAssertEqual(snapshot.plan, single)
        XCTAssertEqual(snapshot.phase, .ready)
        XCTAssertEqual(stoppedFamilies, [])
    }

    func testRecordingBlocksGraphMutationUntilRecordingFinishes() async throws {
        let coordinator = CaptureSessionCoordinator()
        let stops = EventRecorder()
        let first = makePlan(family: .single, generation: 1, mode: .video)
        let second = makePlan(family: .single, generation: 2, mode: .video, lensID: "tele")
        try await makeReady(coordinator, plan: first, stops: stops)
        try await coordinator.markRecordingStarted(generation: first.generation)

        do {
            _ = try await coordinator.reconfigure(second) { _ in true }
            XCTFail("Reconfiguration during recording must fail")
        } catch let error as CaptureSessionCoordinatorError {
            XCTAssertEqual(error, .recordingInProgress(first.generation))
        }
        do {
            try await coordinator.stop()
            XCTFail("Non-forced stop during recording must fail")
        } catch let error as CaptureSessionCoordinatorError {
            XCTAssertEqual(error, .recordingInProgress(first.generation))
        }

        await coordinator.markRecordingFinished(generation: first.generation)
        try await coordinator.stop()
        let stoppedFamilies = await stops.values()
        let snapshot = await coordinator.snapshot()
        XCTAssertEqual(stoppedFamilies, ["single"])
        XCTAssertEqual(snapshot.phase, .idle)
    }

    func testNotReadyPublishDrainsBackendAndReturnsIdle() async throws {
        let coordinator = CaptureSessionCoordinator()
        let stops = EventRecorder()
        let plan = makePlan(family: .multiPhoto, generation: 1, mode: .multiPhoto)
        try await coordinator.prepare(plan, stop: { await stops.append("multiPhoto") })
        _ = try await coordinator.start(generation: plan.generation) { _ in true }
        let unavailable = CaptureReadiness(
            generation: plan.generation,
            mode: plan.settings.mode,
            camera: .ready,
            preview: .unavailable,
            microphone: .ready
        )

        do {
            try await coordinator.publish(unavailable)
            XCTFail("Unready preview must not be published")
        } catch let error as CaptureSessionCoordinatorError {
            XCTAssertEqual(error, .graphNotReady(plan.generation))
        }
        let stoppedFamilies = await stops.values()
        let snapshot = await coordinator.snapshot()
        XCTAssertEqual(stoppedFamilies, ["multiPhoto"])
        XCTAssertEqual(snapshot.phase, .idle)
    }

    func testFamilyTransitionOrderIsSingleMultiCamDualAspectMultiPhoto() async throws {
        let coordinator = CaptureSessionCoordinator()
        let stops = EventRecorder()
        let entries: [(CaptureGraphFamily, CameraMode, String)] = [
            (.single, .photo, "single"),
            (.multiCam, .dualCapture, "multiCam"),
            (.dualAspect, .dualAspect, "dualAspect"),
            (.multiPhoto, .multiPhoto, "multiPhoto")
        ]

        for (index, entry) in entries.enumerated() {
            let plan = makePlan(
                family: entry.0,
                generation: UInt64(index + 1),
                mode: entry.1
            )
            try await coordinator.prepare(plan, stop: { await stops.append(entry.2) })
            _ = try await coordinator.start(generation: plan.generation) { _ in entry.2 }
            try await coordinator.publish(makeReadiness(for: plan))
        }
        try await coordinator.stop()

        let stoppedFamilies = await stops.values()
        XCTAssertEqual(stoppedFamilies, entries.map(\.2))
    }

    func testTraceIsBoundedAndMonotonic() async throws {
        let coordinator = CaptureSessionCoordinator(traceLimit: 4)
        let plan = makePlan(family: .single, generation: 1, mode: .photo)
        try await coordinator.prepare(plan, stop: {})
        _ = try await coordinator.start(generation: plan.generation) { _ in true }
        try await coordinator.publish(makeReadiness(for: plan))
        try await coordinator.stop()

        let trace = await coordinator.traceEvents()
        XCTAssertEqual(trace.count, 4)
        XCTAssertEqual(trace.map(\.sequence), trace.map(\.sequence).sorted())
        XCTAssertEqual(trace.last?.command, .stopped)
    }

    private func makeReady(
        _ coordinator: CaptureSessionCoordinator,
        plan: CaptureGraphPlan,
        stops: EventRecorder
    ) async throws {
        let family = plan.signature.family.rawValue
        try await coordinator.prepare(plan, stop: { await stops.append(family) })
        _ = try await coordinator.start(generation: plan.generation) { _ in true }
        try await coordinator.publish(makeReadiness(for: plan))
    }

    private func makePlan(
        family: CaptureGraphFamily,
        generation: UInt64,
        mode: CameraMode,
        lensID: String? = nil
    ) -> CaptureGraphPlan {
        CaptureGraphPlan(
            generation: CaptureGeneration(rawValue: generation),
            signature: CaptureGraphSignature(
                family: family,
                primaryPosition: .back,
                primaryLensID: lensID,
                secondaryLensID: family == .multiCam ? "front" : nil
            ),
            settings: CaptureSettings(mode: mode, lensID: lensID)
        )
    }

    private func makeReadiness(for plan: CaptureGraphPlan) -> CaptureReadiness {
        CaptureReadiness(
            generation: plan.generation,
            mode: plan.settings.mode,
            camera: .ready,
            preview: .ready,
            microphone: .ready
        )
    }

    private func waitUntil(
        _ predicate: @escaping @Sendable () async -> Bool
    ) async {
        for _ in 0..<1_000 {
            if await predicate() { return }
            await Task.yield()
        }
        XCTFail("Timed out waiting for asynchronous state")
    }
}

private actor EventRecorder {
    private var events: [String] = []

    func append(_ event: String) {
        events.append(event)
    }

    func values() -> [String] {
        events
    }
}

private actor AsyncLatch {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func open() {
        isOpen = true
        let continuations = waiters
        waiters.removeAll()
        for continuation in continuations {
            continuation.resume()
        }
    }
}
