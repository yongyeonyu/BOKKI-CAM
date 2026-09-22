import CameraCore
import XCTest
@testable import MultiPhotoModeRuntime

final class MultiPhotoModeRuntimeTests: XCTestCase {
#if os(iOS) || os(tvOS) || os(visionOS) || targetEnvironment(macCatalyst)
    func testStartupInitializesRearThreeBeforeFront() {
        XCTAssertEqual(
            MultiPhotoCaptureService.startupInitializationOrder(
                rearRoles: [.backTelephoto, .backUltraWide, .backWide],
                frontAvailable: true
            ),
            [.backUltraWide, .backWide, .backTelephoto, .front]
        )
    }

    func testStartupDoesNotInventUnavailableFrontCamera() {
        XCTAssertEqual(
            MultiPhotoCaptureService.startupInitializationOrder(
                rearRoles: [.backUltraWide, .front, .backWide],
                frontAvailable: false
            ),
            [.backUltraWide, .backWide]
        )
    }

    func testClearHandlersReleasesEveryControllerCallback() {
        let service = MultiPhotoCaptureService()
        service.eventHandler = { _, _ in }
        service.previewFrameHandler = { _, _, _ in }
        service.previewCompositionFrameHandler = { _, _, _, _ in }
        service.previewPixelFrameHandler = { _, _ in }
        service.previewPlanHandler = { _, _ in }
        service.focusStateHandler = { _ in }

        service.clearHandlers()

        XCTAssertNil(service.eventHandler)
        XCTAssertNil(service.previewFrameHandler)
        XCTAssertNil(service.previewCompositionFrameHandler)
        XCTAssertNil(service.previewPixelFrameHandler)
        XCTAssertNil(service.previewPlanHandler)
        XCTAssertNil(service.focusStateHandler)
    }
#endif
}
