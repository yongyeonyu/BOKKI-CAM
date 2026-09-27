import MultiCameraModeRuntime
import XCTest

final class MultiCameraHorizonRenderDispositionTests: XCTestCase {
    func testOnlyAnObservedRenderCanBeClassifiedAsCorrected() {
        XCTAssertEqual(
            MultiCameraHorizonRenderDisposition.resolve(didRender: true, motionIsStarting: false),
            .corrected
        )
        XCTAssertEqual(
            MultiCameraHorizonRenderDisposition.resolve(didRender: false, motionIsStarting: true),
            .pending
        )
        XCTAssertEqual(
            MultiCameraHorizonRenderDisposition.resolve(didRender: false, motionIsStarting: false),
            .failed
        )
        XCTAssertEqual(
            MultiCameraHorizonRenderDisposition.resolve(didRender: true, motionIsStarting: true),
            .corrected
        )
    }
}
