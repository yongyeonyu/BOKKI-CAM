import XCTest
@testable import CameraSessionRuntime

final class DeferredStartPolicyTests: XCTestCase {
    func testNativePreviewUsesImmediateOutputsWhenManualStartIsSupported() {
        let decision = DeferredStartPolicy.resolve(
            hasVideoDataConsumer: false,
            manualDeferredStartSupported: true
        )

        XCTAssertFalse(decision.automaticallyRunsDeferredStart)
        XCTAssertTrue(decision.manualDeferredStartSupported)
        XCTAssertTrue(decision.deferredOutputs.isEmpty)
        XCTAssertFalse(decision.defers(.photo))
        XCTAssertFalse(decision.defers(.videoData))
    }

    func testFrameConsumerPreservesDeferredCaptureOutputs() {
        let decision = DeferredStartPolicy.resolve(
            hasVideoDataConsumer: true,
            manualDeferredStartSupported: true
        )

        XCTAssertTrue(decision.automaticallyRunsDeferredStart)
        XCTAssertEqual(
            decision.deferredOutputs,
            [.photo, .movie, .metadata, .audio]
        )
        XCTAssertFalse(decision.defers(.videoData))
        XCTAssertFalse(decision.defers(.depthData))
    }

    func testNativePreviewKeepsAutomaticStartWhenManualStartIsUnsupported() {
        let decision = DeferredStartPolicy.resolve(
            hasVideoDataConsumer: false,
            manualDeferredStartSupported: false
        )

        XCTAssertTrue(decision.automaticallyRunsDeferredStart)
        XCTAssertTrue(decision.deferredOutputs.isEmpty)
    }
}
