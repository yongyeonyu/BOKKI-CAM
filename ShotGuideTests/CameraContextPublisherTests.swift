import XCTest
@testable import ShotGuide

final class CameraContextPublisherTests: XCTestCase {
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
    func testABurstOfCameraChangesKeepsTheNewestValuesInFewerWrites() async {
        let storage = FakeContextStorage()
        let publisher = makePublisher(storage)
        let first = publisher.setCamera(position: "front", mode: "video")
        let later = publisher.setCamera(position: "back", mode: "portrait")
        let results = [await first.value, await later.value]
        XCTAssertEqual(results, [true, true])
        let stored = await storage.stored
        XCTAssertEqual(stored?.cameraPosition, "back")
        XCTAssertEqual(stored?.mode, "portrait", "the newest camera values win")
        let writes = await storage.writes
        XCTAssertLessThan(writes, 2, "a burst is coalesced into fewer writes")
    }

    @MainActor
    func testAFailedWriteIsReportedAndWrittenWithTheNextChange() async {
        let storage = FakeContextStorage()
        await storage.failNext(1)
        let publisher = makePublisher(storage)
        let failed = await publisher.setCamera(position: "front", mode: "video").value
        XCTAssertFalse(failed, "the caller must not treat a failed write as published")
        let retried = await publisher.setCamera(position: "front", mode: "photo").value
        XCTAssertTrue(retried)
        let stored = await storage.stored
        XCTAssertEqual(stored?.cameraPosition, "front")
        XCTAssertEqual(stored?.mode, "photo")
    }

    func testAContextStoredByAnEarlierBuildStillDecodes() throws {
        let old = Data(#"{"cameraPosition":"front","mode":"video","accessAllowedUntil":0}"#.utf8)
        let context = try JSONDecoder().decode(ShotGuideCameraContext.self, from: old)
        XCTAssertEqual(context, ShotGuideCameraContext(cameraPosition: "front", mode: "video"))
    }
}
