import DeviceHealthKit
import XCTest

final class DeviceFeatureTableTests: XCTestCase {
    func testHWGATE1105SameHardwareSharesFeatures() {
        for model in ["iPhone12,1", "iPhone12,3", "iPhone12,5"] {
            let features = DeviceFeatureTable.features(machineIdentifier: model)
            XCTAssertTrue(features.allowsLiveLUT(frameRate: 30, hasGlow: true))
            XCTAssertFalse(features.allowsLiveLUT(frameRate: 60, hasGlow: true))
            XCTAssertTrue(features.allowsLiveLUT(frameRate: 60))
            XCTAssertFalse(features.allowsLiveLUT(frameRate: 0))
            XCTAssertFalse(features.composesPiPInRealtime)
            XCTAssertFalse(features.allowsMultiCamHorizon)
            XCTAssertFalse(features.composesMultiPhoto)
        }
        XCTAssertFalse(DeviceFeatureTable.features(machineIdentifier: "iPhone12,8").allowsMultiCamHorizon)
        XCTAssertFalse(DeviceFeatureTable.features(machineIdentifier: "iPhone12,8").composesMultiPhoto)
        for model in ["iPhone19,2", "iPhone19,3", "iPhone19,7"] {
            let features = DeviceFeatureTable.features(machineIdentifier: model)
            XCTAssertTrue(features.allowsLiveLUT(frameRate: 60))
            XCTAssertTrue(features.composesPiPInRealtime)
            XCTAssertTrue(features.composesMultiPhoto)
        }
    }

    func testHWGATE1105UnmeasuredStaysOff() {
        for model in ["iPhone12,8", "iPad16,4", "iPad19,1", "iPhone99,1", ""] {
            XCTAssertEqual(DeviceFeatureTable.features(machineIdentifier: model).liveLUTMaxFrameRate, 0, model)
            XCTAssertFalse(DeviceFeatureTable.features(machineIdentifier: model).composesPiPInRealtime, model)
        }
    }

    func testHWGATE1105NewerPhonesStopAt30AndDoNotCompose() {
        for model in ["iPhone13,1", "iPhone18,4", "iPhone18,1", "iPhone19,4"] {
            let features = DeviceFeatureTable.features(machineIdentifier: model)
            XCTAssertTrue(features.allowsLiveLUT(frameRate: 30), model)
            XCTAssertFalse(features.allowsLiveLUT(frameRate: 60), model)
            XCTAssertFalse(features.composesPiPInRealtime, model)
        }
    }
}
