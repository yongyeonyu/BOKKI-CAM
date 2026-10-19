@preconcurrency import AVFoundation
import CoreMedia
import Foundation

// RFC0181006: native movie callbacks; CameraCaptureService owns start/stop completion.
final class MovieRecordingDelegate: NSObject, AVCaptureFileOutputRecordingDelegate {
    private let didStart: (CMTime) -> Void
    private let didFinish: (URL?, Error?) -> Void

    init(
        didStart: @escaping (CMTime) -> Void,
        didFinish: @escaping (URL?, Error?) -> Void
    ) {
        self.didStart = didStart
        self.didFinish = didFinish
        super.init()
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didStartRecordingTo outputFileURL: URL,
        startPTS: CMTime,
        from connections: [AVCaptureConnection]
    ) {
        didStart(startPTS)
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        // CAPERR1019: AVFoundation can report an error for a movie it nevertheless finished
        // and made playable (for example when storage fills up or a limit is reached).
        // That take is valid footage, so it must not be treated as a failure and deleted.
        if let error, Self.reportsSuccessfullyFinishedRecording(error) {
            CameraDiagnostics.shared.record("movie_recording_finished_despite_error", fields: [
                "error_domain": (error as NSError).domain,
                "error_code": String((error as NSError).code)
            ])
            didFinish(outputFileURL, nil)
            return
        }
        didFinish(outputFileURL, error)
    }

    /// True when the error's userInfo says the recording was finished successfully.
    nonisolated static func reportsSuccessfullyFinishedRecording(_ error: Error) -> Bool {
        (error as NSError).userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true
    }
}
