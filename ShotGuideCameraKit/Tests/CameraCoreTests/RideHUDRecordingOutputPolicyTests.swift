import XCTest
@testable import CameraCore

final class RideHUDRecordingOutputPolicyTests: XCTestCase {
    func testMissingAndLegacyDefaultsRestoreSynchronizedOutputWhenHUDIsActive() {
        XCTAssertEqual(RideHUDRecordingOutputPolicy.restored(
            nil, hudEnabled: true, explicitlySelected: false), .synchronizedHUD)
        XCTAssertEqual(RideHUDRecordingOutputPolicy.restored(
            .originalsOnly, hudEnabled: true, explicitlySelected: false), .synchronizedHUD)
        XCTAssertEqual(RideHUDRecordingOutputPolicy.restored(
            .synchronizedHUD, hudEnabled: true, explicitlySelected: false), .synchronizedHUD)
    }

    func testExplicitOptOutIsPreservedWhileHUDIsActive() {
        XCTAssertEqual(RideHUDRecordingOutputPolicy.restored(
            .originalsOnly, hudEnabled: true, explicitlySelected: true), .originalsOnly)
        XCTAssertEqual(RideHUDRecordingOutputPolicy.restored(
            .synchronizedHUD, hudEnabled: true, explicitlySelected: true), .synchronizedHUD)
    }

    func testDisabledHUDPreservesStoredChoice() {
        XCTAssertEqual(RideHUDRecordingOutputPolicy.restored(
            .originalsOnly, hudEnabled: false, explicitlySelected: false), .originalsOnly)
        XCTAssertEqual(RideHUDRecordingOutputPolicy.restored(
            .synchronizedHUD, hudEnabled: false, explicitlySelected: false), .synchronizedHUD)
        XCTAssertEqual(RideHUDRecordingOutputPolicy.restored(
            nil, hudEnabled: false, explicitlySelected: false), .synchronizedHUD)
    }

    func testEnablingHUDOptsIntoSynchronizedVideoAndDisablingPreservesChoice() {
        XCTAssertEqual(RideHUDRecordingOutputPolicy.originalsOnly.settingHUDEnabled(true), .synchronizedHUD)
        XCTAssertEqual(RideHUDRecordingOutputPolicy.synchronizedHUD.settingHUDEnabled(false), .synchronizedHUD)
        XCTAssertEqual(RideHUDRecordingOutputPolicy.originalsOnly.settingHUDEnabled(false), .originalsOnly)
    }

    func testLegacyRawValuesAndCodableRepresentationRemainStable() throws {
        XCTAssertEqual(RideHUDRecordingOutputPolicy.originalsOnly.rawValue, "originalsOnly")
        XCTAssertEqual(RideHUDRecordingOutputPolicy.synchronizedHUD.rawValue, "synchronizedHUD")
        XCTAssertEqual(RideHUDRecordingOutputPolicy.allCases, [.originalsOnly, .synchronizedHUD])

        for policy in RideHUDRecordingOutputPolicy.allCases {
            let encoded = try JSONEncoder().encode(policy)
            XCTAssertEqual(String(decoding: encoded, as: UTF8.self), "\"\(policy.rawValue)\"")
            XCTAssertEqual(try JSONDecoder().decode(RideHUDRecordingOutputPolicy.self, from: encoded), policy)
        }
    }
}
