import Foundation
import XCTest
import CameraCore
@testable import ShotGuide

final class CaptureProcessingQueueTests: XCTestCase {
    func testResourceWaitingJobsRemainEligibleForRecovery() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var waiting = queueItem("video:waiting", kind: "Video", time: 1)
        waiting.stage = "Waiting"
        let harness = QueueHarness(items: [waiting])
        let queue = makeQueue(orderURL: directory.appendingPathComponent("order.json"), harness: harness)
        let completed = await queue.runPending(mode: .background)
        let invocations = await harness.invocations()
        XCTAssertTrue(completed)
        XCTAssertEqual(invocations.map(\.id), [waiting.id])
    }

    func testMixedPhotoAndVideoJobsRunInPersistedOrder() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let orderURL = directory.appendingPathComponent("order.json")
        let harness = QueueHarness(items: [
            queueItem("photo:first", kind: "Photo", time: 1),
            queueItem("video:second", kind: "Video", time: 2),
            queueItem("photo:third", kind: "Photo", time: 3)
        ])
        let savedOrder = CaptureProcessingQueueOrder(orderedIDs: ["video:second", "photo:third", "photo:first"])
        try JSONEncoder().encode(savedOrder).write(to: orderURL)
        let queue = makeQueue(orderURL: orderURL, harness: harness)

        let completed = await queue.runPending(mode: .background)
        let invocations = await harness.invocations()
        XCTAssertTrue(completed)
        XCTAssertEqual(invocations.map(\.id), ["video:second", "photo:third", "photo:first"])
    }

    func testReorderSurvivesActorRecreationAndDrivesRunnerOrder() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let orderURL = directory.appendingPathComponent("order.json")
        let harness = QueueHarness(items: [
            queueItem("video:older", kind: "Video", time: 1),
            queueItem("photo:newer", kind: "Photo", time: 2)
        ])
        try await makeQueue(orderURL: orderURL, harness: harness).reorder(["photo:newer", "video:older"])

        let recreatedQueue = makeQueue(orderURL: orderURL, harness: harness)
        let completed = await recreatedQueue.runPending(mode: .background)
        let invocations = await harness.invocations()
        XCTAssertTrue(completed)
        XCTAssertEqual(invocations.map(\.id), ["photo:newer", "video:older"])
    }

    func testReorderDuringEncodeKeepsActiveSlotAndChangesNextJobs() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let harness = QueueHarness(
            items: [
                queueItem("video:active", kind: "Video", time: 1),
                queueItem("photo:b", kind: "Photo", time: 2),
                queueItem("photo:c", kind: "Photo", time: 3)
            ],
            blockedIDs: ["video:active"]
        )
        let queue = makeQueue(orderURL: directory.appendingPathComponent("order.json"), harness: harness)
        let worker = Task { await queue.runPending(mode: .background) }
        let firstStarted = await harness.waitForInvocationCount(1)
        XCTAssertTrue(firstStarted)

        try await queue.reorder(["photo:c", "photo:b", "video:active"])
        // RVWAP1015A: runner order alone did not expose a moved active slot,
        // since the worker had already picked it. Assert the persisted/readback order.
        let reordered = await queue.snapshot()
        XCTAssertEqual(reordered.map(\.id), ["video:active", "photo:c", "photo:b"])
        await harness.release("video:active")
        let completed = await worker.value
        let invocations = await harness.invocations()
        XCTAssertTrue(completed)
        XCTAssertEqual(invocations.map(\.id), ["video:active", "photo:c", "photo:b"])
    }

    func testRepeatedStartForActiveJobInvokesRunnerOnlyOnce() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let id = "photo:one"
        let harness = QueueHarness(items: [queueItem(id, kind: "Photo", time: 1)], blockedIDs: [id])
        let queue = makeQueue(orderURL: directory.appendingPathComponent("order.json"), harness: harness)
        let firstStart = Task { try await queue.start(id) }
        let firstStarted = await harness.waitForInvocationCount(1)
        XCTAssertTrue(firstStarted)

        let active = await queue.snapshot().first { $0.id == id }
        XCTAssertEqual(active?.canStart, false)
        XCTAssertEqual(active?.canDelete, false)
        try await queue.start(id)
        await harness.release(id)
        try await firstStart.value

        let invocations = await harness.invocations()
        XCTAssertEqual(invocations.map(\.id), [id])
    }

    func testManualSelectionWaitsForCurrentJobAndRunsNext() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let activeID = "video:active"
        let manualID = "photo:manual"
        let harness = QueueHarness(
            items: [queueItem(activeID, kind: "Video", time: 1), queueItem(manualID, kind: "Photo", time: 2)],
            blockedIDs: [activeID]
        )
        let queue = makeQueue(orderURL: directory.appendingPathComponent("order.json"), harness: harness)
        let backgroundWorker = Task { await queue.runPending(mode: .background) }
        let firstStarted = await harness.waitForInvocationCount(1)
        XCTAssertTrue(firstStarted)
        let manualStart = Task { try await queue.start(manualID) }

        var requestQueued = false
        for _ in 0..<100 {
            let items = await queue.snapshot()
            if items.first(where: { $0.id == manualID })?.stage == "Waiting for Current Job" {
                requestQueued = true
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(requestQueued)
        let beforeRelease = await harness.invocations()
        XCTAssertEqual(beforeRelease.map(\.id), [activeID])

        await harness.release(activeID)
        try await manualStart.value
        _ = await backgroundWorker.value
        let invocations = await harness.invocations()
        XCTAssertEqual(invocations.map(\.id), [activeID, manualID])
        XCTAssertEqual(invocations.map(\.mode), ["background", "manual"])
    }

    func testCancellationReleasesFutureProgressAndCorruptOrderIsPreserved() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let orderURL = directory.appendingPathComponent("order.json")
        let corruptData = Data("{broken".utf8)
        try corruptData.write(to: orderURL)
        let activeID = "photo:active"
        let harness = QueueHarness(
            items: [queueItem(activeID, kind: "Photo", time: 1), queueItem("video:next", kind: "Video", time: 2)],
            blockedIDs: [activeID]
        )
        let queue = makeQueue(orderURL: orderURL, harness: harness)

        do {
            try await queue.reorder(["video:next", activeID])
            XCTFail("A corrupt order file must reject reorder.")
        } catch { }
        XCTAssertEqual(try Data(contentsOf: orderURL), corruptData)

        let activeWorker = Task { await queue.runPending(mode: .background) }
        let firstStarted = await harness.waitForInvocationCount(1)
        XCTAssertTrue(firstStarted)
        let cancelledWorker = Task { await queue.runPending(mode: .background) }
        try await Task.sleep(for: .milliseconds(100))
        cancelledWorker.cancel()
        await harness.release(activeID)

        let cancelledResult = await cancelledWorker.value
        let activeResult = await activeWorker.value
        let invocations = await harness.invocations()
        XCTAssertFalse(cancelledResult)
        XCTAssertTrue(activeResult)
        XCTAssertEqual(invocations.map(\.id), [activeID, "video:next"])
        XCTAssertEqual(try Data(contentsOf: orderURL), corruptData)
    }

    private func makeQueue(orderURL: URL, harness: QueueHarness) -> CaptureProcessingQueue {
        CaptureProcessingQueue(
            orderURL: orderURL,
            inventory: { await harness.inventory() },
            runner: { item, mode in try await harness.run(item, mode: mode) }
        )
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CaptureProcessingQueueTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func queueItem(_ id: String, kind: String, time: TimeInterval) -> CaptureProcessingQueueItem {
        CaptureProcessingQueueItem(
            id: id, kind: kind, capturedAt: Date(timeIntervalSince1970: time), originalsSaved: true,
            stage: "Queued", reason: nil, canRetry: false, completed: false, canStart: true
        )
    }
}

private actor QueueHarness {
    private var items: [CaptureProcessingQueueItem]
    private let blockedIDs: Set<String>
    private var recorded: [QueueInvocation] = []
    private var gates: [String: CheckedContinuation<Bool, Never>] = [:]

    init(items: [CaptureProcessingQueueItem], blockedIDs: Set<String> = []) {
        self.items = items
        self.blockedIDs = blockedIDs
    }

    func inventory() -> [CaptureProcessingQueueItem] { items }

    func invocations() -> [QueueInvocation] { recorded }

    func run(_ item: CaptureProcessingQueueItem, mode: CaptureProcessingQueue.RunMode) async throws -> Bool {
        recorded.append(QueueInvocation(id: item.id, mode: mode))
        if blockedIDs.contains(item.id) {
            let succeeded = await withCheckedContinuation { gates[item.id] = $0 }
            if succeeded { items.removeAll { $0.id == item.id } }
            return succeeded
        }
        items.removeAll { $0.id == item.id }
        return true
    }

    func release(_ id: String) {
        gates.removeValue(forKey: id)?.resume(returning: true)
    }

    func waitForInvocationCount(_ count: Int) async -> Bool {
        for _ in 0..<200 {
            if recorded.count >= count { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }
}

private struct QueueInvocation: Sendable {
    let id: String
    let mode: String

    init(id: String, mode: CaptureProcessingQueue.RunMode) {
        self.id = id
        switch mode {
        case .background: self.mode = "background"
        case .manual: self.mode = "manual"
        case .priorityRecovery: self.mode = "priorityRecovery"
        case .automaticRetry: self.mode = "automaticRetry"
        }
    }
}
