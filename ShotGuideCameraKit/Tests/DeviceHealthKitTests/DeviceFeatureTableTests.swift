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

    func testLUTPIXEL1111OnlyEighteenProGradesPerPixel() {
        for model in ["iPhone19,2", "iPhone19,3", "iPhone19,7"] {
            XCTAssertTrue(DeviceFeatureTable.features(machineIdentifier: model).gradesFormulaPerPixel, model)
        }
        for model in ["iPhone12,3", "iPhone15,4", "iPhone16,2", "iPhone18,1", "iPhone18,4", "iPhone19,4", "iPad16,4", ""] {
            XCTAssertFalse(DeviceFeatureTable.features(machineIdentifier: model).gradesFormulaPerPixel, model)
        }
    }

    func testREALTIME1116VideoHUDIsLiveWhereLooksAre() {
        let a13 = DeviceFeatureTable.features(machineIdentifier: "iPhone12,3")
        XCTAssertTrue(a13.drawsVideoHUDLive(frameRate: 30))
        XCTAssertFalse(a13.drawsVideoHUDLive(frameRate: 60))   // about half the frames were late at 4K60
        XCTAssertFalse(a13.drawsVideoHUDLive(frameRate: 120))
        XCTAssertFalse(a13.drawsVideoHUDLive(frameRate: 0))
        XCTAssertTrue(DeviceFeatureTable.features(machineIdentifier: "iPhone19,2").drawsVideoHUDLive(frameRate: 60))
        for model in ["iPhone12,8", "iPad16,4", ""] {
            XCTAssertFalse(DeviceFeatureTable.features(machineIdentifier: model).drawsVideoHUDLive(frameRate: 30), model)
        }
    }

    func testREALTIME1116LiveVoiceClearOnEveryA13OrLaterIPhone() {
        for model in ["iPhone12,1", "iPhone12,3", "iPhone12,8", "iPhone15,4", "iPhone19,2", "iPhone19,7", "iPhone99,1"] {
            XCTAssertTrue(DeviceFeatureTable.features(machineIdentifier: model).isolatesVoiceLive, model)
        }
        for model in ["iPad16,4", ""] {
            XCTAssertFalse(DeviceFeatureTable.features(machineIdentifier: model).isolatesVoiceLive, model)
        }
    }

    func testHWGATE1105UnmeasuredStaysOff() {
        for model in ["iPhone12,8", "iPad16,4", "iPad19,1", ""] {
            XCTAssertEqual(DeviceFeatureTable.features(machineIdentifier: model).liveLUTMaxFrameRate, 0, model)
            XCTAssertFalse(DeviceFeatureTable.features(machineIdentifier: model).composesPiPInRealtime, model)
        }
    }

    /// UNLISTED1114: an iPhone newer than the table grades live up to 30 fps and does not compose while recording.
    func testUNLISTED1114AnUnlistedPhoneGradesLiveUpTo30() {
        for model in ["iPhone99,1", "iPhone20,3"] {
            let features = DeviceFeatureTable.features(machineIdentifier: model)
            XCTAssertTrue(features.allowsLiveLUT(frameRate: 30), model)
            XCTAssertFalse(features.allowsLiveLUT(frameRate: 60), model)
            XCTAssertFalse(features.composesPiPInRealtime, model)
            XCTAssertFalse(features.gradesFormulaPerPixel, model)
        }
    }

    func testHWGATE1105NewerPhonesStopAt30AndDoNotCompose() {
        for model in ["iPhone13,1", "iPhone15,4", "iPhone18,4", "iPhone18,1", "iPhone19,4"] {
            let features = DeviceFeatureTable.features(machineIdentifier: model)
            XCTAssertTrue(features.allowsLiveLUT(frameRate: 30), model)
            XCTAssertFalse(features.allowsLiveLUT(frameRate: 60), model)
        }
        // LIVECOMP1107: iPhone 15 Pro and later compose Multi Camera while recording; older ones and Duo do not.
        for model in ["iPhone16,1", "iPhone16,2", "iPhone17,1", "iPhone17,5", "iPhone18,1", "iPhone18,4"] {
            XCTAssertTrue(DeviceFeatureTable.features(machineIdentifier: model).composesPiPInRealtime, model)
        }
        for model in ["iPhone13,1", "iPhone15,4", "iPhone15,5", "iPhone19,4"] {
            XCTAssertFalse(DeviceFeatureTable.features(machineIdentifier: model).composesPiPInRealtime, model)
        }
    }

    // CINEMA60FPS1122: iPhone 14 Pro (A16) and later draw the video Light effect and cinema techniques at 60 fps.
    func testCINEMA60FPS1122VideoEffectFrameRateLimit() {
        for model in ["iPhone15,2", "iPhone15,3", "iPhone15,4", "iPhone16,1", "iPhone17,1", "iPhone17,5", "iPhone18,3",
                      "iPhone19,2", "iPhone19,3", "iPhone19,4", "iPhone19,7", "iPhone99,1"] {
            XCTAssertEqual(DeviceFeatureTable.features(machineIdentifier: model).videoEffectMaxFrameRate, 60, model)
        }
        for model in ["iPhone12,3", "iPhone12,8", "iPhone13,2", "iPhone14,2", "iPhone14,5", "iPhone14,7", "iPhone14,8",
                      "iPad13,4"] {
            XCTAssertEqual(DeviceFeatureTable.features(machineIdentifier: model).videoEffectMaxFrameRate, 30, model)
        }
    }

    // REALTIME1116: only A20 Pro finishes Multi Camera without asking; iPhone 11 Pro keeps the question.
    func testREALTIME1116AutoFinishOnlyOnA20Pro() {
        XCTAssertTrue(DeviceFeatureTable.features(machineIdentifier: "iPhone19,7").finishesMultiCameraWithoutAsking)
        XCTAssertTrue(DeviceFeatureTable.features(machineIdentifier: "iPhone19,2").finishesMultiCameraWithoutAsking)
        XCTAssertFalse(DeviceFeatureTable.features(machineIdentifier: "iPhone12,3").finishesMultiCameraWithoutAsking)
        XCTAssertFalse(DeviceFeatureTable.features(machineIdentifier: "iPhone17,1").finishesMultiCameraWithoutAsking)
        XCTAssertFalse(DeviceFeatureTable.features(machineIdentifier: "iPhone99,1").finishesMultiCameraWithoutAsking)
    }
}
