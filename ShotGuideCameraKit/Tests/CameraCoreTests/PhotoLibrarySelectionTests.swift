import CameraCore
import XCTest

final class PhotoLibrarySelectionTests: XCTestCase {
    func testFinishedDerivativeReplacesTheOriginalPreference() {
        XCTAssertEqual(PhotoLibraryPaging.preferredCaptureAssetID(
            processedIdentifiers: nil, originalIdentifiers: "original"), "original")
        XCTAssertEqual(PhotoLibraryPaging.preferredCaptureAssetID(
            processedIdentifiers: "graded;second", originalIdentifiers: "original"), "graded")
    }

    func testEmptyProcessedIdentifiersRetainTheOriginal() {
        XCTAssertEqual(PhotoLibraryPaging.preferredCaptureAssetID(
            processedIdentifiers: " ; ", originalIdentifiers: " original;second"), "original")
        XCTAssertNil(PhotoLibraryPaging.preferredCaptureAssetID(
            processedIdentifiers: nil, originalIdentifiers: nil))
    }

    func testInsertionOfTheDerivativeMovesFromOriginalToProcessed() {
        // Original opens at row zero. The inserted derivative is row zero and
        // moves the original to row one; retaining only the original ID was the bug.
        XCTAssertEqual(PhotoLibraryPaging.selection(preferredIndex: 0, preservedIndex: nil,
            currentIndex: 0, count: 3, followsRecentCapture: true), 0)
        XCTAssertEqual(PhotoLibraryPaging.selection(preferredIndex: 0, preservedIndex: 1,
            currentIndex: 0, count: 4, followsRecentCapture: true), 0)
    }

    func testUserBrowsingKeepsItsAssetWhenTheDerivativeArrives() {
        XCTAssertEqual(PhotoLibraryPaging.selection(preferredIndex: 0, preservedIndex: 3,
            currentIndex: 2, count: 5, followsRecentCapture: false), 3)
    }

    func testUnavailablePreferredAssetPreservesTheDisplayedAsset() {
        XCTAssertEqual(PhotoLibraryPaging.selection(preferredIndex: nil, preservedIndex: 2,
            currentIndex: 1, count: 4, followsRecentCapture: true), 2)
        XCTAssertEqual(PhotoLibraryPaging.selection(preferredIndex: 8, preservedIndex: 2,
            currentIndex: 1, count: 4, followsRecentCapture: true), 2)
    }

    func testRemovedAssetAndEmptyLibraryKeepSelectionInBounds() {
        XCTAssertEqual(PhotoLibraryPaging.selection(preferredIndex: nil, preservedIndex: nil,
            currentIndex: 8, count: 2, followsRecentCapture: true), 1)
        XCTAssertEqual(PhotoLibraryPaging.selection(preferredIndex: 0, preservedIndex: 0,
            currentIndex: 0, count: 0, followsRecentCapture: true), 0)
    }
}
