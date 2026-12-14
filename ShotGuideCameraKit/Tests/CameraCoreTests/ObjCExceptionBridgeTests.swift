import CameraCore
import CoreVideo
import Foundation
import XCTest

final class ObjCExceptionBridgeTests: XCTestCase {
    func testRunCatchingObjCExceptionSucceedsWhenNoExceptionRaised() throws {
        var ran = false
        try runCatchingObjCException {
            ran = true
        }
        XCTAssertTrue(ran)
    }

    func testRunCatchingObjCExceptionConvertsNSExceptionToSwiftError() {
        XCTAssertThrowsError(try runCatchingObjCException {
            NSException(name: .invalidArgumentException, reason: "immutable HDR state", userInfo: nil).raise()
        }) { error in
            guard let bridgeError = error as? CameraObjCExceptionError else {
                return XCTFail("Expected CameraObjCExceptionError, got \(error)")
            }
            XCTAssertEqual(bridgeError.name, NSExceptionName.invalidArgumentException.rawValue)
            XCTAssertTrue(bridgeError.reason.contains("immutable HDR state"))
        }
    }

    func testPixelBufferPoolFactoryCreatesPoolAndRejectsInvalidSize() {
        let invalid = CameraPixelBufferPoolFactory.makePool(
            width: 0, height: 100, pixelFormat: kCVPixelFormatType_32BGRA
        )
        XCTAssertNil(invalid.pool)
        XCTAssertEqual(invalid.status, kCVReturnInvalidSize)

        let valid = CameraPixelBufferPoolFactory.makePool(
            width: 64, height: 64, pixelFormat: kCVPixelFormatType_32BGRA, minimumBufferCount: 2
        )
        XCTAssertEqual(valid.status, kCVReturnSuccess)
        XCTAssertNotNil(valid.pool)
    }
}
