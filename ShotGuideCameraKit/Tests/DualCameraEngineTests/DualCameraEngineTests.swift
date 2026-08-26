import XCTest
import CameraCore
@testable import DualCameraEngine

final class DualCameraEngineTests: XCTestCase {
    func testDirectionalAudioPairsAndLeavesUnusedPorts() {
        let decision = AudioRoutingPlanner().plan(ports: [
            AudioInputPort(id: "front-mic", label: "Front", position: .front),
            AudioInputPort(id: "back-mic", label: "Back", position: .back),
            AudioInputPort(id: "top-mic", label: "Top")
        ])
        XCTAssertEqual(decision.frontPortID, "front-mic")
        XCTAssertEqual(decision.backPortID, "back-mic")
        XCTAssertEqual(decision.unusedPortIDs, ["top-mic"])
        XCTAssertFalse(decision.usesAggregateInput)
    }

    func testSynchronizerDetectsFirstFrameDrift() {
        let clock = CaptureClock(nanoseconds: 1_000_000_000)
        let manifest = SyncPlanner().manifest(captureID: "1", commonStart: clock, streamStarts: [
            (id: "front", kind: .video, first: clock, samples: 1),
            (id: "back", kind: .video, first: CaptureClock(nanoseconds: 1_000_500_000), samples: 1)
        ])
        XCTAssertTrue(SyncPlanner().firstFrameAligned(manifest))
        XCTAssertEqual(manifest.streams[1].firstPresentationTimestamp.nanoseconds, 1_000_500_000)
    }

    func testAudioFallsBackToAggregateWithoutDirectionalPorts() {
        let decision = AudioRoutingPlanner().plan(ports: [AudioInputPort(id: "aggregate", label: "Device")])
        XCTAssertTrue(decision.usesAggregateInput)
        XCTAssertEqual(decision.reason, "directional_ports_unavailable")
    }
}
