import XCTest
@testable import CaptureEngine

final class SingleCameraGraphPlanTests: XCTestCase {
    private func request(
        lens: String = "wide",
        format: String = "4032x3024@30",
        outputs: Set<EngineOutput> = [.preview, .photo],
        stopped: Bool = false
    ) -> SingleCameraGraphRequest {
        SingleCameraGraphRequest(lensID: lens, formatKey: format, outputs: outputs, requiresStoppedRunning: stopped)
    }

    func testARCHHW1031FirstStartHasNoCurrentGraph() {
        XCTAssertEqual(SingleCameraGraphPlanner.change(from: nil, to: request()), .start)
    }

    func testARCHHW1031IdenticalRequestChangesNothing() {
        XCTAssertEqual(SingleCameraGraphPlanner.change(from: request(), to: request()), .unchanged)
    }

    func testARCHHW1031OnlyTheDifferingOutputsAreAddedOrRemoved() {
        let before = request(outputs: [.preview, .photo])
        let after = request(outputs: [.preview, .movieFile, .videoData])
        XCTAssertEqual(
            SingleCameraGraphPlanner.change(from: before, to: after),
            .reconfigure(add: [.movieFile, .videoData], remove: [.photo], formatChanged: false)
        )
    }

    func testARCHHW1031FormatChangeIsAReconfigureNotAStop() {
        XCTAssertEqual(
            SingleCameraGraphPlanner.change(from: request(format: "4032x3024@30"), to: request(format: "1920x1080@60")),
            .reconfigure(add: [], remove: [], formatChanged: true)
        )
    }

    func testARCHHW1031LensChangeRebuildsTheInputWithoutStoppingPlainGraphs() {
        XCTAssertEqual(
            SingleCameraGraphPlanner.change(from: request(lens: "wide"), to: request(lens: "tele")),
            .rebuildInput(stopsRunning: false)
        )
    }

    func testARCHHW1031HorizonTransitionStopsTheSession() {
        XCTAssertEqual(
            SingleCameraGraphPlanner.change(from: request(stopped: false), to: request(stopped: true)),
            .rebuildInput(stopsRunning: true)
        )
        XCTAssertEqual(
            SingleCameraGraphPlanner.change(from: request(lens: "wide", stopped: false), to: request(lens: "tele", stopped: true)),
            .rebuildInput(stopsRunning: true)
        )
    }

    func testARCHHW1031HorizonFamilyToFamilyKeepsNoStop() {
        XCTAssertEqual(
            SingleCameraGraphPlanner.change(from: request(stopped: true), to: request(outputs: [.preview], stopped: true)),
            .reconfigure(add: [], remove: [.photo], formatChanged: false)
        )
    }
}
