import AVFoundation
import SwiftUI
import UIKit

/// Receives the camera's native pixel buffers and exposes only the newest frame.
final class CameraSensorDriver: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let lock = NSLock()
    private var latestBuffer: CVPixelBuffer?
    private var recentBuffers: [CVPixelBuffer] = []
    private let recentBufferLimit = 6

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lock.lock()
        latestBuffer = pixelBuffer
        recentBuffers.append(pixelBuffer)
        if recentBuffers.count > recentBufferLimit {
            recentBuffers.removeFirst(recentBuffers.count - recentBufferLimit)
        }
        lock.unlock()
    }

    func currentPixelBuffer() -> CVPixelBuffer? {
        lock.lock()
        let pixelBuffer = latestBuffer
        lock.unlock()
        return pixelBuffer
    }

    func recentPixelBuffers(limit: Int = 6) -> [CVPixelBuffer] {
        lock.lock()
        let buffers = Array(recentBuffers.suffix(max(1, min(limit, recentBufferLimit))))
        lock.unlock()
        return buffers
    }
}

/// Displays the live capture session with AVFoundation's hardware-backed preview.
///
/// `CameraSensorDriver` remains attached to `AVCaptureVideoDataOutput` for the
/// panorama and quality-processing paths, but the user-facing preview is kept
/// on the session's native preview layer. That avoids a second render clock
/// getting out of sync with the movie output when the graph changes modes.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let mirrored: Bool

    init(
        session: AVCaptureSession,
        mirrored: Bool = false
    ) {
        self.session = session
        self.mirrored = mirrored
    }

    func makeUIView(context: Context) -> CameraPreviewView {
        let view = CameraPreviewView(frame: .zero)
        view.configure(session: session, mirrored: mirrored)
        return view
    }

    func updateUIView(_ uiView: CameraPreviewView, context: Context) {
        uiView.configure(session: session, mirrored: mirrored)
    }
}

final class CameraPreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    private var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }

    private var isMirrored = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        previewLayer.videoGravity = .resizeAspectFill
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .black
        previewLayer.videoGravity = .resizeAspectFill
    }

    func configure(session: AVCaptureSession, mirrored: Bool) {
        if previewLayer.session !== session {
            previewLayer.session = session
        }
        isMirrored = mirrored
        updateConnection()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer.frame = bounds
        updateConnection()
    }

    private func updateConnection() {
        guard let connection = previewLayer.connection else { return }
        let angle: CGFloat
        switch UIDevice.current.orientation {
        case .landscapeLeft:
            angle = 0
        case .landscapeRight:
            angle = 180
        case .portraitUpsideDown:
            angle = 270
        default:
            angle = 90
        }
        if connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = isMirrored
        }
    }
}
