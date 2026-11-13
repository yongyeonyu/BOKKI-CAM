import CoreGraphics
import XCTest
@testable import CameraContracts

// MERGEPV1113
final class MultiPhotoMergePreviewPolicyTests: XCTestCase {
    private let rear: [MultiCameraRole] = [.backUltraWide, .backWide, .backTelephoto]

    func testMergeOnRunsOnlyWideAndUltraWideWhateverTheSelection() {
        let roles = MultiPhotoMergePreviewPolicy.effectiveRoles(
            mode: .wideExtended,
            allowedRoles: rear,
            selectedRoles: [.backTelephoto],
            availableRoles: Set(rear)
        )
        XCTAssertEqual(roles.previewRoles, [.backUltraWide, .backWide])
        XCTAssertEqual(roles.captureRoles, [.backUltraWide, .backWide])
        XCTAssertTrue(roles.lockedToMergePair)
        XCTAssertFalse(MultiPhotoMergePreviewPolicy.allowsSelectionToggle(in: roles))
    }

    func testMergeOffKeepsEveryPreviewLensAndTheUsersSelection() {
        let roles = MultiPhotoMergePreviewPolicy.effectiveRoles(
            mode: .off,
            allowedRoles: rear,
            selectedRoles: [.backTelephoto, .backUltraWide],
            availableRoles: Set(rear)
        )
        XCTAssertEqual(roles.previewRoles, rear)
        XCTAssertEqual(roles.captureRoles, [.backUltraWide, .backTelephoto])
        XCTAssertFalse(roles.lockedToMergePair)
        XCTAssertTrue(MultiPhotoMergePreviewPolicy.allowsSelectionToggle(in: roles))
    }

    func testMergeOnWithALensMissingBehavesAsOff() {
        for missing in [MultiCameraRole.backWide, .backUltraWide] {
            let roles = MultiPhotoMergePreviewPolicy.effectiveRoles(
                mode: .wideExtended,
                allowedRoles: rear,
                selectedRoles: [.backWide, .backTelephoto],
                availableRoles: Set(rear).subtracting([missing])
            )
            XCTAssertEqual(roles.previewRoles, rear)
            XCTAssertEqual(roles.captureRoles, [.backWide, .backTelephoto])
            XCTAssertFalse(roles.lockedToMergePair)
        }
    }

    func testMergeOnBeforeLensesAreKnownBehavesAsOff() {
        let roles = MultiPhotoMergePreviewPolicy.effectiveRoles(
            mode: .wideExtended, allowedRoles: rear, selectedRoles: Set(rear), availableRoles: []
        )
        XCTAssertFalse(roles.lockedToMergePair)
        XCTAssertEqual(roles.previewRoles, rear)
    }

    func testMergePairFollowsTheAllowedOrder() {
        let roles = MultiPhotoMergePreviewPolicy.effectiveRoles(
            mode: .wideExtended,
            allowedRoles: [.backTelephoto, .backWide, .backUltraWide],
            selectedRoles: [],
            availableRoles: Set(rear)
        )
        XCTAssertEqual(roles.captureRoles, [.backWide, .backUltraWide])
    }

    func testWideRectIsCentredAndSmallerByTheRatio() {
        // A letterboxed portrait picture inside a taller tile.
        let content = CGRect(x: 0, y: 100, width: 300, height: 400)
        let rect = MultiPhotoMergePreviewPolicy.wideRect(ultraWideContent: content, zoomRatio: 2)
        XCTAssertEqual(rect, CGRect(x: 75, y: 200, width: 150, height: 200))

        let measured = MultiPhotoMergePreviewPolicy.wideRect(ultraWideContent: content, zoomRatio: 1.93)
        XCTAssertEqual(measured.midX, content.midX, accuracy: 0.0001)
        XCTAssertEqual(measured.midY, content.midY, accuracy: 0.0001)
        XCTAssertEqual(measured.width, 300 / 1.93, accuracy: 0.0001)
        XCTAssertEqual(measured.height, 400 / 1.93, accuracy: 0.0001)
    }

    func testWideRectFallsBackToTheBaselineForAnUnusableRatio() {
        let content = CGRect(x: 0, y: 0, width: 400, height: 300)
        for ratio in [0, 1.0, 9, Double.nan, Double.infinity] {
            XCTAssertEqual(
                MultiPhotoMergePreviewPolicy.wideRect(ultraWideContent: content, zoomRatio: ratio),
                CGRect(x: 100, y: 75, width: 200, height: 150)
            )
        }
        XCTAssertEqual(
            MultiPhotoMergePreviewPolicy.wideRect(ultraWideContent: .zero, zoomRatio: 2), .zero
        )
    }

    func testWideRectKeepsTheLongSideWhenTheFeedsDifferInShape() {
        // Landscape: 4:3 ultra-wide feed, 16:9 wide feed. The width follows the ratio.
        let landscape = MultiPhotoMergePreviewPolicy.wideRect(
            ultraWideContent: CGRect(x: 0, y: 0, width: 400, height: 300),
            zoomRatio: 2,
            wideAspectRatio: 16.0 / 9.0
        )
        XCTAssertEqual(landscape.width, 200, accuracy: 0.0001)
        XCTAssertEqual(landscape.height, 112.5, accuracy: 0.0001)
        XCTAssertEqual(landscape.midX, 200, accuracy: 0.0001)
        XCTAssertEqual(landscape.midY, 150, accuracy: 0.0001)

        // Portrait: 9:16 ultra-wide feed, 3:4 wide feed. The height follows the ratio.
        let portrait = MultiPhotoMergePreviewPolicy.wideRect(
            ultraWideContent: CGRect(x: 10, y: 20, width: 180, height: 320),
            zoomRatio: 2,
            wideAspectRatio: 3.0 / 4.0
        )
        XCTAssertEqual(portrait.height, 160, accuracy: 0.0001)
        XCTAssertEqual(portrait.width, 120, accuracy: 0.0001)
        XCTAssertEqual(portrait.midX, 100, accuracy: 0.0001)
        XCTAssertEqual(portrait.midY, 180, accuracy: 0.0001)

        // Same shape: identical to the plain division.
        let same = MultiPhotoMergePreviewPolicy.wideRect(
            ultraWideContent: CGRect(x: 0, y: 100, width: 300, height: 400),
            zoomRatio: 2,
            wideAspectRatio: 0.75
        )
        XCTAssertEqual(same, CGRect(x: 75, y: 200, width: 150, height: 200))
    }

    func testUltraWidePointMapsIntoTheWidePictureOnlyWhereTheWideSees() throws {
        let content = CGRect(x: 0, y: 100, width: 300, height: 400)
        let wide = MultiPhotoMergePreviewPolicy.wideRect(ultraWideContent: content, zoomRatio: 2)
        let centre = try XCTUnwrap(MultiPhotoMergePreviewPolicy.widePoint(
            forUltraWidePoint: CGPoint(x: 0.5, y: 0.5), ultraWideContent: content, wideRect: wide
        ))
        XCTAssertEqual(centre.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(centre.y, 0.5, accuracy: 0.0001)
        let corner = try XCTUnwrap(MultiPhotoMergePreviewPolicy.widePoint(
            forUltraWidePoint: CGPoint(x: 0.25, y: 0.75), ultraWideContent: content, wideRect: wide
        ))
        XCTAssertEqual(corner.x, 0, accuracy: 0.0001)
        XCTAssertEqual(corner.y, 1, accuracy: 0.0001)
        XCTAssertNil(MultiPhotoMergePreviewPolicy.widePoint(
            forUltraWidePoint: CGPoint(x: 0.1, y: 0.5), ultraWideContent: content, wideRect: wide
        ))
        XCTAssertNil(MultiPhotoMergePreviewPolicy.widePoint(
            forUltraWidePoint: CGPoint(x: 0.5, y: 0.5), ultraWideContent: .zero, wideRect: wide
        ))
    }
}
