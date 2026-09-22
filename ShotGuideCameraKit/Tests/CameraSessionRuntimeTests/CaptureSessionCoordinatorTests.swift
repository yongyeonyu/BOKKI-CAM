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
        let readiness = makeReadiness(for: plan)
        let publication = try await coordinator.publish(readiness)
        let snapshot = await coordinator.snapshot()
        XCTAssertEqual(snapshot.phase, .ready)
        XCTAssertEqual(snapshot.plan, plan)
        XCTAssertEqual(publication, snapshot)
        XCTAssertTrue(snapshot.confirmsCurrentReadyPublication(
            publication,
            generation: plan.generation,
            mode: plan.settings.mode
        ))
        let supersededRequest = CaptureSessionSnapshot(
            phase: .ready,
            plan: plan,
            readiness: readiness,
            recordingGeneration: nil,
            latestRequestID: publication.latestRequestID + 1
        )
        XCTAssertFalse(supersededRequest.confirmsCurrentReadyPublication(
            publication,
            generation: plan.generation,
            mode: plan.settings.mode
        ))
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

    func testDirectCancellationDuringStartStopsOwnedGraphAndReturnsIdle() async throws {
        let coordinator = CaptureSessionCoordinator()
        let operationEntered = AsyncLatch()
        let releaseOperation = AsyncLatch()
        let stops = EventRecorder()
        let plan = makePlan(family: .multiCam, generation: 1, mode: .dualCapture)
        try await coordinator.prepare(plan, stop: { await stops.append("multiCam") })

        let start = Task {
            try await coordinator.start(generation: plan.generation) { _ in
                await operationEntered.open()
                await releaseOperation.wait()
                return "multiCam"
            }
        }
        await operationEntered.wait()
        await waitUntil { await coordinator.snapshot().phase == .starting }

        start.cancel()
        await releaseOperation.open()

        do {
            _ = try await start.value
            XCTFail("A cancelled graph start must not return successfully")
        } catch is CancellationError {
        }

        let snapshot = await coordinator.snapshot()
        let stoppedFamilies = await stops.values()
        let trace = await coordinator.traceEvents()
        XCTAssertEqual(snapshot.phase, .idle)
        XCTAssertNil(snapshot.plan)
        XCTAssertNil(snapshot.readiness)
        XCTAssertEqual(stoppedFamilies, ["multiCam"])

        let cancelledStart = trace.first {
            $0.command == .discarded && $0.detail == "start_cancelled"
        }
        let cancelledStop = trace.first {
            $0.command == .stopped && $0.detail == "start_cancelled"
        }
        XCTAssertNotNil(cancelledStart)
        XCTAssertNotNil(cancelledStop)
        if let cancelledStart, let cancelledStop {
            XCTAssertLessThan(cancelledStart.sequence, cancelledStop.sequence)
        }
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

    func testStaleReadinessCannotStopNewerReconfiguredGraph() async throws {
        let coordinator = CaptureSessionCoordinator()
        let stops = EventRecorder()
        let photo = makePlan(family: .single, generation: 1, mode: .photo)
        let video = makePlan(family: .single, generation: 2, mode: .video)
        try await makeReady(coordinator, plan: photo, stops: stops)
        _ = try await coordinator.reconfigure(video) { _ in true }

        do {
            try await coordinator.publish(makeReadiness(for: photo))
            XCTFail("Stale Photo readiness must not publish or stop Video")
        } catch let error as CaptureSessionCoordinatorError {
            XCTAssertEqual(error, .superseded(photo.generation))
        }

        let transitionSnapshot = await coordinator.snapshot()
        let transitionStops = await stops.values()
        XCTAssertEqual(transitionSnapshot.phase, .starting)
        XCTAssertEqual(transitionSnapshot.plan, video)
        XCTAssertTrue(transitionStops.isEmpty)

        try await coordinator.publish(makeReadiness(for: video))
        let readySnapshot = await coordinator.snapshot()
        XCTAssertEqual(readySnapshot.phase, .ready)
        XCTAssertEqual(readySnapshot.plan, video)
        XCTAssertEqual(readySnapshot.readiness?.generation, video.generation)
        XCTAssertEqual(readySnapshot.readiness?.mode, .video)
    }

    func testSameGenerationModeMismatchStopsOwnedGraph() async throws {
        let coordinator = CaptureSessionCoordinator()
        let stops = EventRecorder()
        let video = makePlan(family: .single, generation: 2, mode: .video)
        try await coordinator.prepare(video, stop: { await stops.append("single") })
        _ = try await coordinator.start(generation: video.generation) { _ in true }
        let wrongMode = CaptureReadiness(
            generation: video.generation,
            mode: .photo,
            camera: .ready,
            preview: .ready,
            microphone: .ready
        )

        do {
            try await coordinator.publish(wrongMode)
            XCTFail("A same-generation mode mismatch must drain the owned graph")
        } catch let error as CaptureSessionCoordinatorError {
            XCTAssertEqual(error, .readinessMismatch(video.generation))
        }

        let snapshot = await coordinator.snapshot()
        let stoppedFamilies = await stops.values()
        let trace = await coordinator.traceEvents()
        XCTAssertEqual(snapshot.phase, .idle)
        XCTAssertNil(snapshot.plan)
        XCTAssertEqual(stoppedFamilies, ["single"])
        XCTAssertTrue(trace.contains {
            $0.command == .failed
                && $0.detail.contains("readiness_mode_mismatch")
                && $0.detail.contains("expected=video")
                && $0.detail.contains("actual=photo")
        })
    }

    func testGraphOperationValidatesFamilyAndGeneration() async throws {
        let coordinator = CaptureSessionCoordinator()
        let plan = makePlan(family: .multiCam, generation: 1, mode: .dualCapture)
        try await makeReady(coordinator, plan: plan, stops: EventRecorder())

        do {
            _ = try await coordinator.performGraphOperation(
                expectedFamily: .single,
                generation: plan.generation
            ) { _ in true }
            XCTFail("Graph operation must reject a different graph family")
        } catch let error as CaptureSessionCoordinatorError {
            XCTAssertEqual(
                error,
                .graphFamilyMismatch(expected: .single, actual: .multiCam)
            )
        }

        let staleGeneration = CaptureGeneration(rawValue: 2)
        do {
            _ = try await coordinator.performGraphOperation(
                expectedFamily: .multiCam,
                generation: staleGeneration
            ) { _ in true }
            XCTFail("Graph operation must reject a stale generation")
        } catch let error as CaptureSessionCoordinatorError {
            XCTAssertEqual(
                error,
                .generationMismatch(expected: plan.generation, actual: staleGeneration)
            )
        }

        let result = try await coordinator.performGraphOperation(
            expectedFamily: .multiCam,
            generation: plan.generation
        ) { lease in
            try await lease.checkpoint()
            return true
        }
        XCTAssertTrue(result)
    }

    func testGraphOperationSerializesBeforeReconfiguration() async throws {
        let coordinator = CaptureSessionCoordinator()
        let entered = AsyncLatch()
        let release = AsyncLatch()
        let events = EventRecorder()
        let first = makePlan(family: .multiCam, generation: 1, mode: .dualCapture, lensID: "wide")
        let second = makePlan(family: .multiCam, generation: 2, mode: .dualCapture, lensID: "wide")
        try await makeReady(coordinator, plan: first, stops: EventRecorder())

        let graphOperation = Task {
            try await coordinator.performGraphOperation(
                expectedFamily: .multiCam,
                generation: first.generation
            ) { _ in
                await events.append("graph_begin")
                await entered.open()
                await release.wait()
                await events.append("graph_end")
                return true
            }
        }
        await entered.wait()

        let reconfigure = Task {
            try await coordinator.reconfigure(second) { _ in
                await events.append("reconfigure")
                return true
            }
        }
        await waitUntil { await coordinator.snapshot().latestRequestID == 2 }
        await release.open()

        let graphResult = try await graphOperation.value
        let reconfigureResult = try await reconfigure.value
        XCTAssertTrue(graphResult)
        XCTAssertTrue(reconfigureResult)
        let recordedEvents = await events.values()
        XCTAssertEqual(recordedEvents, ["graph_begin", "graph_end", "reconfigure"])
    }

    func testGraphOperationIsRejectedDuringRecording() async throws {
        let coordinator = CaptureSessionCoordinator()
        let plan = makePlan(family: .multiCam, generation: 1, mode: .dualCapture)
        try await makeReady(coordinator, plan: plan, stops: EventRecorder())
        try await coordinator.reserveRecordingStart(generation: plan.generation)
        try await coordinator.markRecordingStarted(generation: plan.generation)

        do {
            _ = try await coordinator.performGraphOperation(
                expectedFamily: .multiCam,
                generation: plan.generation
            ) { _ in true }
            XCTFail("Graph operation must be rejected during recording")
        } catch let error as CaptureSessionCoordinatorError {
            XCTAssertEqual(error, .recordingInProgress(plan.generation))
        }
    }

    func testRecordingCannotStartWithoutReservation() async throws {
        let coordinator = CaptureSessionCoordinator()
        let plan = makePlan(family: .single, generation: 1, mode: .video)
        try await makeReady(coordinator, plan: plan, stops: EventRecorder())

        do {
            try await coordinator.markRecordingStarted(generation: plan.generation)
            XCTFail("Recording must have a coordinator reservation")
        } catch let error as CaptureSessionCoordinatorError {
            XCTAssertEqual(error, .recordingStartNotReserved(plan.generation))
        }
    }

    func testCancelledRecordingStartDoesNotCommitCoordinatorState() async throws {
        let coordinator = CaptureSessionCoordinator()
        let plan = makePlan(family: .single, generation: 1, mode: .video)
        try await makeReady(coordinator, plan: plan, stops: EventRecorder())
        try await coordinator.reserveRecordingStart(generation: plan.generation)

        let entered = AsyncLatch()
        let continueCommit = AsyncLatch()
        let start = Task {
            await entered.open()
            await continueCommit.wait()
            try await coordinator.markRecordingStarted(generation: plan.generation)
        }
        await entered.wait()
        start.cancel()
        await continueCommit.open()

        do {
            try await start.value
            XCTFail("A cancelled recording start must not commit")
        } catch is CancellationError {
        }

        let snapshot = await coordinator.snapshot()
        let trace = await coordinator.traceEvents()
        XCTAssertNil(snapshot.recordingGeneration)
        XCTAssertFalse(trace.contains { $0.command == .recordingStarted })
    }

    func testForcedStopBetweenBackendStartAndCommitRejectsLateRecordingCommit() async throws {
        let coordinator = CaptureSessionCoordinator()
        let stops = EventRecorder()
        let plan = makePlan(family: .single, generation: 1, mode: .video)
        try await makeReady(coordinator, plan: plan, stops: stops)
        try await coordinator.reserveRecordingStart(generation: plan.generation)

        let backendStarted = AsyncLatch()
        let continueCommit = AsyncLatch()
        let start = Task {
            await backendStarted.open()
            await continueCommit.wait()
            try await coordinator.markRecordingStarted(generation: plan.generation)
        }
        await backendStarted.wait()

        try await coordinator.stop(force: true)
        await continueCommit.open()

        do {
            try await start.value
            XCTFail("A lifecycle stop must reject a late recording commit")
        } catch let error as CaptureSessionCoordinatorError {
            XCTAssertEqual(error, .recordingStartNotReserved(plan.generation))
        }

        let snapshot = await coordinator.snapshot()
        let trace = await coordinator.traceEvents()
        let stoppedFamilies = await stops.values()
        XCTAssertEqual(snapshot.phase, .idle)
        XCTAssertNil(snapshot.plan)
        XCTAssertNil(snapshot.recordingGeneration)
        XCTAssertEqual(stoppedFamilies, ["single"])
        XCTAssertFalse(trace.contains { $0.command == .recordingStarted })
    }

    func testRecordingReservationWaitsForInFlightGraphOperationAndBlocksMutations() async throws {
        let coordinator = CaptureSessionCoordinator()
        let operationEntered = AsyncLatch()
        let releaseOperation = AsyncLatch()
        let events = EventRecorder()
        let plan = makePlan(family: .multiCam, generation: 1, mode: .dualCapture)
        try await makeReady(coordinator, plan: plan, stops: EventRecorder())

        let graphOperation = Task {
            try await coordinator.performGraphOperation(
                expectedFamily: .multiCam,
                generation: plan.generation
            ) { _ in
                await events.append("graph_begin")
                await operationEntered.open()
                await releaseOperation.wait()
                await events.append("graph_end")
                return true
            }
        }
        await operationEntered.wait()

        let reservation = Task {
            try await coordinator.reserveRecordingStart(generation: plan.generation)
            await events.append("reservation_acquired")
        }
        await waitUntil {
            await coordinator.traceEvents().contains {
                $0.command == .recordingStartRequested
            }
        }
        let eventsWhileWaiting = await events.values()
        XCTAssertEqual(eventsWhileWaiting, ["graph_begin"])

        await releaseOperation.open()
        let graphResult = try await graphOperation.value
        XCTAssertTrue(graphResult)
        try await reservation.value
        let completedEvents = await events.values()
        XCTAssertEqual(completedEvents, ["graph_begin", "graph_end", "reservation_acquired"])
        let reservedSnapshot = await coordinator.snapshot()
        XCTAssertNil(reservedSnapshot.recordingGeneration)

        do {
            _ = try await coordinator.performGraphOperation(
                expectedFamily: .multiCam,
                generation: plan.generation
            ) { _ in true }
            XCTFail("Graph operation must be rejected while recording is reserved")
        } catch let error as CaptureSessionCoordinatorError {
            XCTAssertEqual(error, .recordingInProgress(plan.generation))
        }

        await coordinator.markRecordingFinished(generation: plan.generation)
        let operationAfterRelease = try await coordinator.performGraphOperation(
            expectedFamily: .multiCam,
            generation: plan.generation
        ) { _ in true }
        XCTAssertTrue(operationAfterRelease)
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
        try await coordinator.reserveRecordingStart(generation: first.generation)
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
