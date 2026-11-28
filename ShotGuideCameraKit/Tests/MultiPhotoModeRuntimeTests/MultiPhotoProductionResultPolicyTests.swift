import CameraCore
import MultiPhotoModeRuntime
import XCTest

final class MultiPhotoProductionResultPolicyTests: XCTestCase {
    func testFourGigabytePhonesHoldTheShutterUntilTheTakeIsProcessed() {
        // iPhone 11 Pro reports about 3.7 GiB; iPhone 18 Pro Max 12 GB.
        XCTAssertTrue(MultiPhotoProductionResultPolicy.holdsShutterUntilProcessed(physicalMemory: 3_972_000_000))
        XCTAssertTrue(MultiPhotoProductionResultPolicy.holdsShutterUntilProcessed(physicalMemory: 2_900_000_000))
        XCTAssertFalse(MultiPhotoProductionResultPolicy.holdsShutterUntilProcessed(physicalMemory: 5_700_000_000))
        XCTAssertFalse(MultiPhotoProductionResultPolicy.holdsShutterUntilProcessed(physicalMemory: 12_000_000_000))
        XCTAssertEqual(MultiPhotoProductionResultPolicy.cinemaStillLayerLongEdge(physicalMemory: 3_972_000_000), 2_016)
        XCTAssertNil(MultiPhotoProductionResultPolicy.cinemaStillLayerLongEdge(physicalMemory: 12_000_000_000))
    }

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
