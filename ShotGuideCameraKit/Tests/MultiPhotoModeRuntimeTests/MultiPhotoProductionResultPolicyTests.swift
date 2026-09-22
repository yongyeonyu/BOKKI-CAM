import CameraCore
import MultiPhotoModeRuntime
import XCTest

final class MultiPhotoProductionResultPolicyTests: XCTestCase {
    func testProductionRoleOrderRemainsRearWideThenTelephotoSequence() {
        XCTAssertEqual(
            MultiPhotoProductionResultPolicy.allowedRoles,
            [.backUltraWide, .backWide, .backTelephoto]
        )
    }

    func testAcceptsRequestedSubsetWhenCapturedRolesMatch() {
        XCTAssertTrue(MultiPhotoProductionResultPolicy.accepts(
            requestedRoles: [.backWide, .backTelephoto],
            capturedRoles: [.backTelephoto, .backWide]
        ))
    }

    func testAcceptsAllProductionRolesWhenCaptureOrderDiffers() {
        XCTAssertTrue(MultiPhotoProductionResultPolicy.accepts(
            requestedRoles: MultiPhotoProductionResultPolicy.allowedRoles,
            capturedRoles: [.backTelephoto, .backUltraWide, .backWide]
        ))
    }

    func testRejectsFrontRoleOutsideProductionWhitelist() {
        XCTAssertFalse(MultiPhotoProductionResultPolicy.accepts(
            requestedRoles: [.backWide, .front],
            capturedRoles: [.backWide, .front]
        ))
    }

    func testRejectsMissingOrUnexpectedCapturedRoles() {
        XCTAssertFalse(MultiPhotoProductionResultPolicy.accepts(
            requestedRoles: [.backUltraWide, .backWide],
            capturedRoles: [.backUltraWide]
        ))
        XCTAssertFalse(MultiPhotoProductionResultPolicy.accepts(
            requestedRoles: [.backWide],
            capturedRoles: [.backWide, .backTelephoto]
        ))
    }

    func testRejectsDuplicateRequestedOrCapturedRoles() {
        XCTAssertFalse(MultiPhotoProductionResultPolicy.accepts(
            requestedRoles: [.backWide, .backWide],
            capturedRoles: [.backWide, .backWide]
        ))
        XCTAssertFalse(MultiPhotoProductionResultPolicy.accepts(
            requestedRoles: [.backWide, .backTelephoto],
            capturedRoles: [.backWide, .backWide]
        ))
    }

    func testRejectsEmptyRequest() {
        XCTAssertFalse(MultiPhotoProductionResultPolicy.accepts(
            requestedRoles: [],
            capturedRoles: []
        ))
    }
}
