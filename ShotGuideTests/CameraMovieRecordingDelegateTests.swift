import AVFoundation
import XCTest
@testable import ShotGuide

/// CAPERR1019: a movie output error that says the recording finished successfully
/// must not be reported as a failed take.
final class CameraMovieRecordingDelegateTests: XCTestCase {
    func testCAPERR1019ErrorMarkedSuccessfullyFinishedIsNotAFailure() {
        let finished = NSError(domain: AVFoundationErrorDomain, code: AVError.diskFull.rawValue,
                               userInfo: [AVErrorRecordingSuccessfullyFinishedKey: true])
        XCTAssertTrue(MovieRecordingDelegate.reportsSuccessfullyFinishedRecording(finished))
    }

    func testCAPERR1019ErrorWithoutTheFlagOrWithFalseStaysAFailure() {
        let unmarked = NSError(domain: AVFoundationErrorDomain, code: AVError.unknown.rawValue)
        let notFinished = NSError(domain: AVFoundationErrorDomain, code: AVError.diskFull.rawValue,
                                  userInfo: [AVErrorRecordingSuccessfullyFinishedKey: false])
        XCTAssertFalse(MovieRecordingDelegate.reportsSuccessfullyFinishedRecording(unmarked))
        XCTAssertFalse(MovieRecordingDelegate.reportsSuccessfullyFinishedRecording(notFinished))
    }

    func testCAPERR1019DelegateDeliversURLWithoutErrorWhenRecordingFinishedSuccessfully() {
        var deliveredError: Error?
        var deliveredURL: URL?
        let delegate = MovieRecordingDelegate(didStart: { _ in }, didFinish: { url, error in
            deliveredURL = url
            deliveredError = error
        })
        let url = URL(fileURLWithPath: "/tmp/CAPERR1019.mov")
        let error = NSError(domain: AVFoundationErrorDomain, code: AVError.maximumDurationReached.rawValue,
                            userInfo: [AVErrorRecordingSuccessfullyFinishedKey: true])
        delegate.fileOutput(AVCaptureMovieFileOutput(), didFinishRecordingTo: url, from: [], error: error)
        XCTAssertEqual(deliveredURL, url)
        XCTAssertNil(deliveredError)

        let failure = NSError(domain: AVFoundationErrorDomain, code: AVError.unknown.rawValue)
        delegate.fileOutput(AVCaptureMovieFileOutput(), didFinishRecordingTo: url, from: [], error: failure)
        XCTAssertNotNil(deliveredError)
    }
}
