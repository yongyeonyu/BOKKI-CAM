import CameraContracts
import XCTest
@testable import VideoModes

final class HorizonLockHDRPolicyTests: XCTestCase {
    func testVideoHorizonLockDisablesHDR() {
        let resolution = HorizonLockHDRPolicy.resolve(
            mode: .video,
            horizonLockEnabled: true,
            hdrEnabled: true
        )

        XCTAssertFalse(resolution.hdrEnabled)
        XCTAssertTrue(resolution.didDisableHDR)
    }

    func testDisabledHorizonLockPreservesHDR() {
        let resolution = HorizonLockHDRPolicy.resolve(
            mode: .video,
            horizonLockEnabled: false,
            hdrEnabled: true
        )

        XCTAssertTrue(resolution.hdrEnabled)
        XCTAssertFalse(resolution.didDisableHDR)
    }

    func testPhotoHorizonLockPreservesHDR() {
        let resolution = HorizonLockHDRPolicy.resolve(
            mode: .photo,
            horizonLockEnabled: true,
            hdrEnabled: true
        )

        XCTAssertTrue(resolution.hdrEnabled)
        XCTAssertFalse(resolution.didDisableHDR)
    }
}
