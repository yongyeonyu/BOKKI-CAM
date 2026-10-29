import XCTest
@testable import MultiCameraRecordingPolicy

/// MCRES1029B: Automatic Multi Camera resolution is capped at 1080p on iPhone 11-class phones.
final class MultiCameraAutomaticResolutionPolicyTests: XCTestCase {
    func testIPhone11FamilyAndOlderAreCappedAt1080p() {
        for identifier in ["iPhone12,3", "iPhone12,1", "iPhone12,8", "iPhone11,8", "iPhone10,3", "iPhone9,1"] {
            XCTAssertEqual(MultiCameraAutomaticResolutionPolicy.automaticLimit(machineIdentifier: identifier),
                           MultiCameraAutomaticResolutionPolicy.legacyPhoneLimit, identifier)
        }
    }

    func testTheLimitIs1080p30() {
        XCTAssertEqual(MultiCameraAutomaticResolutionPolicy.legacyPhoneLimit,
                       .init(width: 1920, height: 1080, frameRate: 30))
    }

    func testNewerPhonesAndOtherDevicesKeepTheirAutomaticChoice() {
        for identifier in ["iPhone13,2", "iPhone16,2", "iPhone19,7", "iPad14,6", "arm64", ""] {
            XCTAssertNil(MultiCameraAutomaticResolutionPolicy.automaticLimit(machineIdentifier: identifier), identifier)
        }
    }
}
