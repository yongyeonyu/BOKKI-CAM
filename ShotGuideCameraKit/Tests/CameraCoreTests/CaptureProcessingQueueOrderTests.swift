import XCTest
@testable import CameraCore

final class CaptureProcessingQueueOrderTests: XCTestCase {
    func testResolveUsesStoredOrderAndAppendsNewIDsChronologically() {
        let order = CaptureProcessingQueueOrder(orderedIDs: ["video-2", "stale", "photo-1", "video-2"])

        XCTAssertEqual(
            order.resolve(chronologicalIDs: ["photo-1", "video-1", "video-2", "photo-2"]),
            ["video-2", "photo-1", "video-1", "photo-2"]
        )
    }

    func testSetOrderReordersPendingAndKeepsLockedIndices() {
        var order = CaptureProcessingQueueOrder(orderedIDs: ["photo-a", "video-a", "photo-b", "video-b"])

        XCTAssertTrue(order.setOrder(
            ["video-b", "photo-b", "photo-b", "unknown"],
            chronologicalIDs: ["photo-a", "video-a", "photo-b", "video-b"],
            lockedIDs: ["video-a", "video-b"]
        ))
        XCTAssertEqual(order.orderedIDs, ["photo-b", "video-a", "photo-a", "video-b"])
    }

    func testSetOrderPreservesOmittedPendingInCurrentRelativeOrderAndIgnoresNoOp() {
        var order = CaptureProcessingQueueOrder(orderedIDs: ["a", "b", "c", "d"])
        XCTAssertTrue(order.setOrder(["c"], chronologicalIDs: ["a", "b", "c", "d"]))
        XCTAssertEqual(order.orderedIDs, ["c", "a", "b", "d"])
        XCTAssertFalse(order.setOrder(["c", "a", "b", "d"], chronologicalIDs: ["a", "b", "c", "d"]))
    }

    func testResolveAddsAndRemovesCapturesAcrossInventoryChanges() {
        var order = CaptureProcessingQueueOrder(orderedIDs: ["b", "a", "removed"])
        XCTAssertEqual(order.resolve(chronologicalIDs: ["a", "b", "c"]), ["b", "a", "c"])
        XCTAssertEqual(order.resolve(chronologicalIDs: ["a", "c", "d"]), ["a", "c", "d"])
    }

    func testCodableRestoresOrder() throws {
        let original = CaptureProcessingQueueOrder(orderedIDs: ["video-3", "photo-1", "video-2"])

        let data = try JSONEncoder().encode(original)
        let restored = try JSONDecoder().decode(CaptureProcessingQueueOrder.self, from: data)

        XCTAssertEqual(restored, original)
        XCTAssertEqual(restored.resolve(chronologicalIDs: ["photo-1", "video-2", "video-3"]), ["video-3", "photo-1", "video-2"])
    }
}
