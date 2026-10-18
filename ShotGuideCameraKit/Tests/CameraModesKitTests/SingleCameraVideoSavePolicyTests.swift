import XCTest
import CameraContracts
@testable import CameraModesKit

final class SingleCameraVideoSavePolicyTests: XCTestCase {
    func testTeleprompterOnlyCreatorDoesNotRequestAnOfflineNoiseCopy() {
        XCTAssertFalse(SingleCameraVideoSavePolicy.permitsAutomaticDenoiseCopy(
            mode: .creator, isSingleSensorCreator: true))
    }

    func testNoModeRequestsAnAutomaticDenoiseCopy() {
        // DNOFF1018A: the native movie is the only saved video in every mode.
        XCTAssertFalse(SingleCameraVideoSavePolicy.permitsAutomaticDenoiseCopy(
            mode: .creator, isSingleSensorCreator: false))
        for mode in [CameraMode.video, .slowMotion, .cinematic, .dualAspect, .dualCapture, .timeLapse] {
            for staleCreatorPreference in [true, false] {
                XCTAssertFalse(SingleCameraVideoSavePolicy.permitsAutomaticDenoiseCopy(
                    mode: mode, isSingleSensorCreator: staleCreatorPreference), mode.rawValue)
            }
        }
    }
}
