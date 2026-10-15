import XCTest
import CameraQualityCore

final class ClearSceneSynchronizedMixerTests: XCTestCase {
    func testAllFourInputsContributeIncludingQuietAndIdenticalPorts() {
        let routes = [Float(0.4), 0.4, 0.001, -0.2].enumerated().map {
            ClearSceneAudioRouteBlock(routeID: "route-\($0.offset)", samples: [$0.element, -$0.element])
        }
        let result = ClearSceneSynchronizedMixer.process(routes)
        XCTAssertEqual(result.samples[0], 0.15025, accuracy: 0.000001)
        XCTAssertEqual(result.samples[1], -0.15025, accuracy: 0.000001)
        XCTAssertEqual(result.decision.inputRouteCount, 4)
        XCTAssertTrue(result.decision.droppedRouteIDs.isEmpty)
        XCTAssertTrue(result.decision.duplicateRouteIDs.isEmpty)
        XCTAssertFalse(result.decision.highConfidenceNoiseAttenuation)
    }

    func testSingleInputPreservesDCAndNoiseExactlyAcrossBlocks() {
        let samples: [Float] = [0.2, -0.1, 0.23, -0.12, 0.18, -0.09]
        let route = ClearSceneAudioRouteBlock(routeID: "omni", samples: samples)
        for _ in 0..<40 {
            XCTAssertEqual(ClearSceneSynchronizedMixer.process([route]).samples, samples)
        }
    }

    func testSameRouteIdentityIsNotCountedTwice() {
        let a = ClearSceneAudioRouteBlock(routeID: "front", samples: [0.4, 0.4])
        let b = ClearSceneAudioRouteBlock(routeID: "back", samples: [0.2, 0.2])
        let result = ClearSceneSynchronizedMixer.process([a, a, b])
        XCTAssertEqual(result.decision.inputRouteCount, 2)
        XCTAssertEqual(result.samples[0], 0.3, accuracy: 0.000001)
    }

    func testInvalidSamplesRemainFiniteAndAveragingDoesNotClip() {
        let result = ClearSceneSynchronizedMixer.process([
            .init(routeID: "a", samples: [.nan, .infinity, 2, -2]),
            .init(routeID: "b", samples: [1, -1, 1, -1])
        ])
        XCTAssertEqual(result.samples, [0.5, -0.5, 1, -1])
    }

    func testEmptyAndIncompleteFramesAreSafe() {
        XCTAssertTrue(ClearSceneSynchronizedMixer.process([]).samples.isEmpty)
        XCTAssertTrue(ClearSceneSynchronizedMixer.process([.init(routeID: "", samples: [1, 1])]).samples.isEmpty)
        let result = ClearSceneSynchronizedMixer.process([
            .init(routeID: "a", samples: [0.6, 0.4, 0.9]),
            .init(routeID: "b", samples: [0.2, 0.4, 0.8, 1])
        ])
        XCTAssertEqual(result.samples.count, 2)
        XCTAssertEqual(result.samples[0], 0.4, accuracy: 0.000001)
    }

    func testTimelineDelayIsAppliedBeforeMixWithoutMutatingStereo() {
        let delayed = ClearSceneFractionalDelay.apply([1, 0, 0, 1], fraction: 0.5)
        let result = ClearSceneSynchronizedMixer.process([
            .init(routeID: "delayed", samples: delayed),
            .init(routeID: "aligned", samples: [0, 1, 1, 0])
        ])
        XCTAssertEqual(result.samples, [0.25, 0.5, 0.75, 0.25])
    }
}
