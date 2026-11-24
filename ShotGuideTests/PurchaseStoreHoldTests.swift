import CameraContracts
import XCTest
@testable import ShotGuide

/// PAY1120: a take that is running when the trial ends is kept to its end; only the next start is blocked.
@MainActor
final class PurchaseStoreHoldTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeStore(now: @escaping () -> Date, running: @escaping () -> Bool) -> PurchaseStore {
        let trial = KeychainDateStore(service: "test.\(UUID().uuidString)", account: "trialStart")
        let floor = KeychainDateStore(service: "test.\(UUID().uuidString)", account: "clockFloor")
        trial.save(start)
        return PurchaseStore(clock: now, trialStore: trial, floorStore: floor, captureRunning: running,
                             honorsLaunchArguments: false)
    }

    func testRunningTakeHoldsTheCameraAfterTrialEndsAndReleasesWhenSaved() async {
        var now = start.addingTimeInterval(3 * 86_400)
        var running = true
        let store = makeStore(now: { now }, running: { running })
        await store.refreshEntitlements()
        XCTAssertTrue(store.allowsUse)
        XCTAssertTrue(store.keepsCameraOpen)

        now = start.addingTimeInterval(7 * 86_400 + 5)
        store.recompute()
        XCTAssertFalse(store.allowsUse, "a new start is refused at once")
        XCTAssertTrue(store.holdingForCapture)
        XCTAssertTrue(store.keepsCameraOpen, "the running take keeps its camera")

        running = false
        store.recompute()
        XCTAssertFalse(store.holdingForCapture)
        XCTAssertFalse(store.keepsCameraOpen, "the lock shows once the take is saved")
    }

    func testNoTakeMeansNoHold() async {
        let now = start.addingTimeInterval(8 * 86_400)
        let store = makeStore(now: { now }, running: { false })
        await store.refreshEntitlements()
        XCTAssertFalse(store.allowsUse)
        XCTAssertFalse(store.keepsCameraOpen)
    }

    func testLockScreenContextAllowsOnlyBeforeItsDate() {
        var context = ShotGuideCameraContext.default
        XCTAssertFalse(context.allowsCapture(at: start), "no date, no Lock Screen capture")
        context.accessAllowedUntil = start.addingTimeInterval(100)
        XCTAssertTrue(context.allowsCapture(at: start))
        XCTAssertFalse(context.allowsCapture(at: start.addingTimeInterval(100)))
        context.accessAllowedUntil = .distantFuture
        XCTAssertTrue(context.allowsCapture(at: start.addingTimeInterval(1_000_000_000)))
    }

    func testOldContextWithoutAccessDateStillDecodes() throws {
        let old = Data(#"{"cameraPosition":"back","mode":"photo"}"#.utf8)
        let context = try JSONDecoder().decode(ShotGuideCameraContext.self, from: old)
        XCTAssertNil(context.accessAllowedUntil)
        XCTAssertFalse(context.allowsCapture(at: start))
    }

    // MARK: RELREVIEW1124 - one writer for the app context

    private actor FakeContextStorage {
        var stored: ShotGuideCameraContext?
        var writes = 0
        var failuresLeft = 0
        func set(_ context: ShotGuideCameraContext?) { stored = context }
        func failNext(_ count: Int) { failuresLeft = count }
        func read() async -> ShotGuideCameraContext? {
            try? await Task.sleep(for: .milliseconds(20))   // a slow read is where the old read-modify-write lost updates
            return stored
        }
        func write(_ context: ShotGuideCameraContext) async throws {
            try await Task.sleep(for: .milliseconds(10))
            if failuresLeft > 0 { failuresLeft -= 1; throw CocoaError(.fileWriteUnknown) }
            stored = context
            writes += 1
        }
    }

    @MainActor
    private func makePublisher(_ storage: FakeContextStorage) -> ShotGuideCameraContextPublisher {
        ShotGuideCameraContextPublisher(store: .init(read: { await storage.read() }, write: { try await storage.write($0) }))
    }

    @MainActor
    func testAccessAndCameraChangesMadeTogetherBothSurvive() async {
        let storage = FakeContextStorage()
        let publisher = makePublisher(storage)
        let deadline = start.addingTimeInterval(500)
        let access = publisher.setAccess(until: deadline)
        let camera = publisher.setCamera(position: "front", mode: "video")
        let later = publisher.setCamera(position: "back", mode: "portrait")
        let results = [await access.value, await camera.value, await later.value]
        XCTAssertEqual(results, [true, true, true])
        let stored = await storage.stored
        XCTAssertEqual(stored?.accessAllowedUntil, deadline, "the purchase's date is not undone by a mode change")
        XCTAssertEqual(stored?.cameraPosition, "back")
        XCTAssertEqual(stored?.mode, "portrait", "the newest camera values win")
        let writes = await storage.writes
        XCTAssertLessThan(writes, 3, "a burst is coalesced into fewer writes")
    }

    @MainActor
    func testACameraChangeAfterAPurchaseKeepsTheUnlockedDate() async {
        let storage = FakeContextStorage()
        await storage.set(ShotGuideCameraContext(cameraPosition: "back", mode: "photo", accessAllowedUntil: start))
        let publisher = makePublisher(storage)
        _ = await publisher.setAccess(until: .distantFuture).value
        _ = await publisher.setCamera(position: "front", mode: "photo").value
        let stored = await storage.stored
        XCTAssertEqual(stored?.accessAllowedUntil, .distantFuture)
        XCTAssertEqual(stored?.cameraPosition, "front")
    }

    @MainActor
    func testAFailedWriteIsReportedAndRetriedWithEverythingOnTheNextChange() async {
        let storage = FakeContextStorage()
        await storage.failNext(1)
        let publisher = makePublisher(storage)
        let deadline = start.addingTimeInterval(500)
        let failed = await publisher.setAccess(until: deadline).value
        XCTAssertFalse(failed, "the caller must not treat a failed write as published")
        let retried = await publisher.setCamera(position: "front", mode: "photo").value
        XCTAssertTrue(retried)
        let stored = await storage.stored
        XCTAssertEqual(stored?.accessAllowedUntil, deadline, "the access date that failed is written with the next change")
        XCTAssertEqual(stored?.cameraPosition, "front")
    }
}
