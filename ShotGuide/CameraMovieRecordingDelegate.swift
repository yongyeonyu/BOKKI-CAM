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
        didFinish(outputFileURL, error)
    }
}
