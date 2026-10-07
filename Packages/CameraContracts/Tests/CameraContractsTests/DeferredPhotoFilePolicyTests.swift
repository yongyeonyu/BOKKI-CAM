import Foundation
import XCTest
@testable import CameraContracts

// RFC0061006: Keep take IDs, stored paths and LUT requests stable during file-store extraction.
final class DeferredPhotoFilePolicyTests: XCTestCase {
    func testTakeIdentifiersKeepASCIIWhitelist() {
        for value in ["take-001", "ABC_123.jpg", "0"] {
            XCTAssertTrue(DeferredPhotoFilePolicy.isValidTakeID(value), value)
        }
        for value in ["", "take 1", "a/b", "a\\b", "사진", "🎥", "a\n"] {
            XCTAssertFalse(DeferredPhotoFilePolicy.isValidTakeID(value), value)
        }
    }

    func testFilenameSanitizationKeepsExistingASCIIAndScalarReplacement() {
        XCTAssertEqual(DeferredPhotoFilePolicy.safeFilename("Take_1-2.jpg"), "Take_1-2.jpg")
        XCTAssertEqual(DeferredPhotoFilePolicy.safeFilename("x/한🎥"), "x___")
        XCTAssertEqual(DeferredPhotoFilePolicy.safeFilename("a b\\c"), "a_b_c")
        XCTAssertEqual(DeferredPhotoFilePolicy.safeFilename(""), "")
    }

    func testRelativePathsKeepNestedAndUnicodeFiles() {
        for value in ["originals/photo.heic", "auxiliary/paired.mov", "photo.jpg", "사진/파일 이름.heic", "a..b/c"] {
            XCTAssertTrue(DeferredPhotoFilePolicy.isValidRelativePath(value), value)
        }
    }

    func testRelativePathsRejectEscapesAndEmptyComponents() {
        for value in ["", "/photo.jpg", "~user/photo.jpg", "../photo.jpg", "originals/../photo.jpg", ".", "..", "./photo.jpg", "a//b", "a/", "a\\b"] {
            XCTAssertFalse(DeferredPhotoFilePolicy.isValidRelativePath(value), value)
        }
    }

    func testLUTRequestsRequireFinitePositiveIntensityAndNonidentityIdentifier() {
        let identifiers: [String?] = [nil, "", "identity"]
        for identifier in identifiers {
            XCTAssertFalse(DeferredPhotoFilePolicy.requestsLUT(intensity: 1, identifier: identifier))
        }
        for intensity in [Double.nan, .infinity, -.infinity, -1, 0] {
            XCTAssertFalse(DeferredPhotoFilePolicy.requestsLUT(intensity: intensity, identifier: "custom"))
        }
        XCTAssertTrue(DeferredPhotoFilePolicy.requestsLUT(intensity: 0.01, identifier: "custom"))
        XCTAssertTrue(DeferredPhotoFilePolicy.requestsLUT(intensity: 2, identifier: "custom"))
        XCTAssertTrue(DeferredPhotoFilePolicy.requestsLUT(intensity: 1, identifier: "Identity"))
    }

    func testConfigurationAndExplicitLUTRequestsAgree() {
        let configuration = MultiPhotoLUTConfiguration(identifier: "custom", intensity: 0.5)
        XCTAssertTrue(DeferredPhotoFilePolicy.requestsLUT(configuration))
        XCTAssertEqual(DeferredPhotoFilePolicy.requestsLUT(configuration),
            DeferredPhotoFilePolicy.requestsLUT(intensity: configuration.intensity, identifier: configuration.identifier))
    }
}
