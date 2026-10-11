import CameraCore
import XCTest

final class PhotoLibraryLoadPhaseTests: XCTestCase {
    func testLocalPreparationProgressCannotAnnounceAnICloudDownload() {
        for progress in [0, 0.25, 1, Double.nan] {
            XCTAssertEqual(PhotoLibraryLoadPhase.requestProgress(progress, networkAllowed: false), .preparing)
        }
        XCTAssertEqual(PhotoLibraryLoadPhase.requestProgress(0.25, networkAllowed: true),
                       .downloading(progress: 0.25))
    }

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

    func testRVWFIX1006ProgressKeepsRequestAlivePastItsOriginalDeadline() {
        var activity = PhotoLibraryRequestActivity(startedAt: 100)
        activity.recordProgress(0.75, at: 114)
        XCTAssertEqual(activity.remainingTime(at: 116, timeout: 15), 13)
        XCTAssertEqual(activity.remainingTime(at: 128.5, timeout: 15), 0.5)
        XCTAssertEqual(activity.remainingTime(at: 129, timeout: 15), 0)
    }

    func testRVWFIX1006RepeatedOrRegressingProgressDoesNotHideAStall() {
        var activity = PhotoLibraryRequestActivity(startedAt: 100)
        activity.recordProgress(0.5, at: 104)
        activity.recordProgress(0.5, at: 110)
        activity.recordProgress(0.25, at: 113)
        XCTAssertEqual(activity.lastActivity, 104)
        XCTAssertEqual(activity.remainingTime(at: 119, timeout: 15), 0)
    }

    func testRVWFIX1006InvalidProgressAndClockDoNotExtendActivity() {
        var activity = PhotoLibraryRequestActivity(startedAt: 100)
        for progress in [Double.nan, .infinity, -0.1, 1.1, 0] {
            activity.recordProgress(progress, at: 110)
        }
        activity.recordProgress(0.5, at: .infinity)
        activity.recordProgress(0.5, at: 99)
        XCTAssertEqual(activity.lastActivity, 100)
        XCTAssertEqual(activity.remainingTime(at: 115, timeout: 15), 0)
    }

    func testRVWFIX1006LaterProgressAndReplacementHaveIndependentDeadlines() {
        var first = PhotoLibraryRequestActivity(startedAt: 100)
        first.recordProgress(0.1, at: 110)
        first.recordProgress(0.9, at: 124)
        XCTAssertEqual(first.remainingTime(at: 126, timeout: 15), 13)
        let replacement = PhotoLibraryRequestActivity(startedAt: 126)
        XCTAssertEqual(replacement.remainingTime(at: 126, timeout: 15), 15)
        XCTAssertEqual(replacement.remainingTime(at: 141, timeout: 15), 0)
    }
}
