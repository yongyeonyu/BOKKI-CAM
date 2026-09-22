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
#endif
}
