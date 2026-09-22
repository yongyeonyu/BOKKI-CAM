import XCTest
@testable import MultiCameraModes

final class DualCaptureAudioStoragePlanTests: XCTestCase {
    func testSeparatesStagingFromExportedWAVs() {
        let movOnly = DualCaptureAudioStoragePlan.make(
            routeIDs: ["front", "back", "unused", "front", ""],
            assignedRouteIDs: ["front", "back", "missing", "front"],
            savePerRouteWAV: false
        )
        XCTAssertEqual(movOnly.routeIDs, ["front", "back", "unused"])
        XCTAssertEqual(movOnly.assignedRouteIDs, ["front", "back"])
        XCTAssertEqual(movOnly.unusedRouteIDs, ["unused"])
        XCTAssertEqual(movOnly.finalMixRouteIDs, ["front", "back", "unused"])
        XCTAssertEqual(movOnly.stagingWAVRouteIDs, ["unused"])
        XCTAssertTrue(movOnly.exportedWAVRouteIDs.isEmpty)

        let movAndWAV = DualCaptureAudioStoragePlan.make(
            routeIDs: ["front", "back", "unused"],
            assignedRouteIDs: ["front", "back"],
            savePerRouteWAV: true
        )
        XCTAssertEqual(movAndWAV.stagingWAVRouteIDs, ["front", "back", "unused"])
        XCTAssertEqual(movAndWAV.exportedWAVRouteIDs, ["front", "back", "unused"])
    }
}
