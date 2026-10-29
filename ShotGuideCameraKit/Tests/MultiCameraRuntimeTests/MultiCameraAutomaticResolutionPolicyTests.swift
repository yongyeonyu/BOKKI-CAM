import XCTest
@testable import MultiCameraRecordingPolicy

/// MCRES1029B/D: Automatic Multi Camera resolution on iPhone 11-class phones is 4K30 on the
/// back sensor and 1080p30 on the front; newer phones keep their automatic choice.
final class MultiCameraAutomaticResolutionPolicyTests: XCTestCase {
    func testIPhone11FamilyAndOlderGetTheLegacyLimits() {
        for identifier in ["iPhone12,3", "iPhone12,1", "iPhone12,8", "iPhone11,8", "iPhone10,3", "iPhone9,1"] {
            XCTAssertEqual(MultiCameraAutomaticResolutionPolicy.automaticLimits(machineIdentifier: identifier),
                           MultiCameraAutomaticResolutionPolicy.legacyPhoneLimits, identifier)
        }
    }

    func testTheLimitsAreBack4K30AndFront1080p30() {
        let limits = MultiCameraAutomaticResolutionPolicy.legacyPhoneLimits
        XCTAssertEqual(limits.back, .init(width: 3840, height: 2160, frameRate: 30))
        XCTAssertEqual(limits.front, .init(width: 1920, height: 1080, frameRate: 30))
    }

    func testNewerPhonesAndOtherDevicesKeepTheirAutomaticChoice() {
        for identifier in ["iPhone13,2", "iPhone16,2", "iPhone19,7", "iPad14,6", "arm64", ""] {
            XCTAssertNil(MultiCameraAutomaticResolutionPolicy.automaticLimits(machineIdentifier: identifier), identifier)
        }
    }
}
