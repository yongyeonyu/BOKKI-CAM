@preconcurrency import AVFoundation
import Foundation

// RFC0201007: callback owner retained and configured by CameraCaptureService.
final class CinematicMetadataMonitor: NSObject, AVCaptureMetadataOutputObjectsDelegate {
    private let continuation: AsyncStream<[CinematicSubject]>.Continuation
    /// QRLIVE1018A: QR payload strings seen in the live preview (empty when none).
    private let qrContinuation: AsyncStream<[String]>.Continuation
    private let lock = NSLock()
    private var currentObjectIDs: Set<Int> = []
    private var lastUpdateUptime: TimeInterval = 0
    private var lastQRCodes: [String] = []

    init(continuation: AsyncStream<[CinematicSubject]>.Continuation,
         qrContinuation: AsyncStream<[String]>.Continuation) {
        self.continuation = continuation
        self.qrContinuation = qrContinuation
        super.init()
    }

    deinit {
        continuation.finish()
        qrContinuation.finish()
    }

    func contains(objectID: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return ProcessInfo.processInfo.systemUptime - lastUpdateUptime < 1
            && currentObjectIDs.contains(objectID)
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        let qrCodes = metadataObjects.compactMap { object -> String? in
            guard let code = object as? AVMetadataMachineReadableCodeObject, code.type == .qr,
                  let text = code.stringValue, !text.isEmpty else { return nil }
            return text
        }
        lock.lock()
        let qrChanged = qrCodes != lastQRCodes
        lastQRCodes = qrCodes
        lock.unlock()
        if qrChanged { qrContinuation.yield(qrCodes) }
        let subjects: [CinematicSubject] = metadataObjects.compactMap { object -> CinematicSubject? in
            guard object.objectID >= 0, !object.bounds.isEmpty else { return nil }
            let focusMode = switch object.cinematicVideoFocusMode {
            case .none: "none"
            case .strong: "strong"
            case .weak: "weak"
            @unknown default: "unknown"
            }
            return CinematicSubject(
                objectID: object.objectID,
                groupID: object.groupID,
                bounds: object.bounds,
                type: object.type.rawValue,
                focusMode: focusMode,
                isFixedFocus: object.isFixedFocus
            )
        }
        lock.lock()
        currentObjectIDs = Set(subjects.map { $0.objectID })
        lastUpdateUptime = ProcessInfo.processInfo.systemUptime
        lock.unlock()
        continuation.yield(subjects)
    }
}
