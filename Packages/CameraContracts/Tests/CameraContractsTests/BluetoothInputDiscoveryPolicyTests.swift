import CameraContracts
import XCTest

final class BluetoothInputDiscoveryPolicyTests: XCTestCase {
    func testBuiltInOnlyRecordingDoesNotChangeAudioSessionForDiscovery() {
        XCTAssertFalse(AudioRoutingPolicy.shouldDiscoverBluetoothInput(
            availableInputs: [.builtIn], activeInputs: [.builtIn], hasConnectedBluetoothOutput: false))
    }

    func testVisibleBluetoothInputCanRecordWithoutAnActiveBluetoothOutput() {
        for kind in [AudioInputKind.bluetoothHFP, .bluetoothLE] {
            XCTAssertTrue(AudioRoutingPolicy.shouldDiscoverBluetoothInput(
                availableInputs: [.builtIn, kind], activeInputs: [.builtIn], hasConnectedBluetoothOutput: false))
            XCTAssertTrue(AudioRoutingPolicy.shouldDiscoverBluetoothInput(
                availableInputs: [], activeInputs: [kind], hasConnectedBluetoothOutput: false))
        }
    }

    func testConnectedHeadphonesStillDiscoverInputHiddenByCaptureCategory() {
        XCTAssertTrue(AudioRoutingPolicy.shouldDiscoverBluetoothInput(
            availableInputs: [.builtIn], activeInputs: [.builtIn], hasConnectedBluetoothOutput: true))
    }
}
