import MultiPhotoModeKit
import XCTest

final class MultiPhotoTakeResultPolicyTests: XCTestCase {
    private func identifiers(
        publishesOriginals: Bool, processedOnly: Bool,
        originals: [String: String] = ["wide": "o-wide", "tele": "o-tele"],
        derivativeKeys: [String] = [], derivatives: [String: String] = [:],
        compositionKeys: [String] = [], compositions: [String: String] = [:]
    ) -> [String] {
        MultiPhotoTakeResultPolicy.finalPhotoLibraryIdentifiers(
            publishesOriginalsToPhotos: publishesOriginals, isProcessedOnly: processedOnly,
            originalKeys: ["wide", "tele"], originalIdentifiers: originals,
            expectedDerivativeKeys: derivativeKeys, derivativeIdentifiers: derivatives,
            expectedCompositionKeys: compositionKeys, compositionIdentifiers: compositions)
    }

    // MPOUT1112: all four are the take's results, the composite first.
    func testCompositeTakeNamesTheCompositeThenEveryRolePhoto() {
        XCTAssertEqual(
            identifiers(
                publishesOriginals: false, processedOnly: true,
                derivativeKeys: ["wide", "tele", "ultra"],
                derivatives: ["wide": "d-wide", "tele": "d-tele", "ultra": "d-ultra"],
                compositionKeys: ["composition"], compositions: ["composition": "c"]),
            ["c", "d-wide", "d-tele", "d-ultra"])
    }

    func testBeforeTheCompositeExistsTheRolePhotosAlone() {
        XCTAssertEqual(
            identifiers(
                publishesOriginals: false, processedOnly: true,
                derivativeKeys: ["wide", "tele"], derivatives: ["wide": "d-wide", "tele": "d-tele"],
                compositionKeys: ["composition"]),
            ["d-wide", "d-tele"])
    }

    func testARolePhotoThatFailedToSaveIsMissingNotHidden() {
        XCTAssertEqual(
            identifiers(
                publishesOriginals: false, processedOnly: true,
                derivativeKeys: ["wide", "tele"], derivatives: ["wide": "d-wide"],
                compositionKeys: ["composition"], compositions: ["composition": "c"]),
            ["c", "d-wide"])
    }

    func testCompositeIsNotNamedWhenOriginalsArePublished() {
        // The composite branch is only for takes that do not publish originals.
        XCTAssertEqual(
            identifiers(
                publishesOriginals: true, processedOnly: false,
                derivativeKeys: ["wide"], derivatives: ["wide": "d-wide"],
                compositionKeys: ["composition"], compositions: ["composition": "c"]),
            ["d-wide"])
    }

    func testDerivativesWinOverOriginalsInExpectedKeyOrder() {
        XCTAssertEqual(
            identifiers(
                publishesOriginals: true, processedOnly: false,
                derivativeKeys: ["tele", "wide"], derivatives: ["wide": "d-wide", "tele": "d-tele"]),
            ["d-tele", "d-wide"])
    }

    func testOriginalsAreTheResultsOnlyWhenPublishedAndNothingIsDerived() {
        XCTAssertEqual(identifiers(publishesOriginals: true, processedOnly: false), ["o-wide", "o-tele"])
        XCTAssertEqual(
            identifiers(publishesOriginals: true, processedOnly: false, originals: ["tele": "o-tele"]), ["o-tele"])
        // Derivatives expected but not saved yet, originals published: the originals stand in.
        XCTAssertEqual(
            identifiers(publishesOriginals: true, processedOnly: false, derivativeKeys: ["wide"]),
            ["o-wide", "o-tele"])
    }

    func testProcessedOnlyOrUnpublishedOriginalsNeverNameOriginals() {
        XCTAssertEqual(identifiers(publishesOriginals: true, processedOnly: true), [])
        XCTAssertEqual(identifiers(publishesOriginals: false, processedOnly: false), [])
        XCTAssertEqual(identifiers(publishesOriginals: false, processedOnly: true, derivativeKeys: ["wide"]), [])
    }
}
