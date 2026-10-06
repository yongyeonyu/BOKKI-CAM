import CameraCore
import XCTest

final class PhotoLibraryLoadPhaseTests: XCTestCase {
    func testPreparingAndCloudOnlyAreNotDownloads() {
        XCTAssertTrue(PhotoLibraryLoadPhase.preparing.isLoading)
        XCTAssertFalse(PhotoLibraryLoadPhase.requiresDownload.isLoading)
        XCTAssertNotEqual(PhotoLibraryLoadPhase.preparing, .downloading(progress: nil))
    }

    func testInFlightAndLoadedReuseButRetryableFailuresDoNot() {
        for phase in [PhotoLibraryLoadPhase.preparing, .downloading(progress: 0.2), .loaded] {
            XCTAssertTrue(phase.canReuseRequest)
        }
        for phase in [PhotoLibraryLoadPhase.idle, .requiresDownload, .cancelled, .failed("local error")] {
            XCTAssertFalse(phase.canReuseRequest)
        }
    }

    func testOnlyValidDownloadProgressProducesAPercentage() {
        XCTAssertEqual(PhotoLibraryLoadPhase.downloadProgress(-0.1), .downloading(progress: 0))
        XCTAssertEqual(PhotoLibraryLoadPhase.downloadProgress(1.2), .downloading(progress: 1))
        XCTAssertEqual(PhotoLibraryLoadPhase.downloadProgress(.nan), .downloading(progress: nil))
    }
}
