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

/// Preview-only compositor for a configured AVCaptureMultiCamSession. The
/// session owns the capture graph; this view only adds two public preview
/// connections and places one feed in a picture-in-picture frame.
struct MultiCamPreview: UIViewRepresentable {
    let session: AVCaptureMultiCamSession
    let layout: DualCapturePreviewLayout
    let gridEnabled: Bool

    func makeUIView(context: Context) -> MultiCamPreviewView {
        let view = MultiCamPreviewView(frame: .zero)
        view.configure(session: session, layout: layout, gridEnabled: gridEnabled)
        return view
    }

    func updateUIView(_ uiView: MultiCamPreviewView, context: Context) {
        uiView.configure(session: session, layout: layout, gridEnabled: gridEnabled)
    }
}

final class MultiCamPreviewView: UIView {
    private let frontLayer: AVCaptureVideoPreviewLayer
    private let backLayer: AVCaptureVideoPreviewLayer
    private weak var session: AVCaptureMultiCamSession?
    private var layoutMode: DualCapturePreviewLayout = .frontMain

    override init(frame: CGRect) {
        frontLayer = AVCaptureVideoPreviewLayer()
        backLayer = AVCaptureVideoPreviewLayer()
        super.init(frame: frame)
        setupLayers()
    }

    required init?(coder: NSCoder) {
        frontLayer = AVCaptureVideoPreviewLayer()
        backLayer = AVCaptureVideoPreviewLayer()
        super.init(coder: coder)
        setupLayers()
    }

    func configure(
        session: AVCaptureMultiCamSession,
        layout: DualCapturePreviewLayout,
        gridEnabled: Bool
    ) {
        layoutMode = layout
        if self.session !== session {
            self.session = session
            connect(frontLayer, position: .front, to: session)
            connect(backLayer, position: .back, to: session)
        }
        frontLayerView.gridEnabled = gridEnabled
        backLayerView.gridEnabled = gridEnabled
        bringSubviewToFront(layout == .frontMain ? frontLayerView : backLayerView)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let pipSize = CGSize(width: bounds.width * 0.32, height: bounds.height * 0.24)
        let pipFrame = CGRect(
            x: bounds.maxX - pipSize.width - 16,
            y: bounds.minY + 16,
            width: pipSize.width,
            height: pipSize.height
        )
        frontLayerView.frame = layoutMode == .frontMain ? bounds : pipFrame
        backLayerView.frame = layoutMode == .backMain ? bounds : pipFrame
        frontLayer.frame = frontLayerView.bounds
        backLayer.frame = backLayerView.bounds
    }

    private lazy var frontLayerView = PreviewLayerContainer(layer: frontLayer)
    private lazy var backLayerView = PreviewLayerContainer(layer: backLayer)

    private func setupLayers() {
        backgroundColor = .black
        addSubview(backLayerView)
        addSubview(frontLayerView)
        frontLayerView.backgroundColor = .black
        backLayerView.backgroundColor = .black
    }

    private func connect(
        _ layer: AVCaptureVideoPreviewLayer,
        position: AVCaptureDevice.Position,
        to session: AVCaptureMultiCamSession
    ) {
        layer.videoGravity = .resizeAspectFill
        let input = session.inputs
            .compactMap { $0 as? AVCaptureDeviceInput }
            .first { $0.device.position == position }
        guard let port = input?.ports.first(where: { $0.mediaType == .video }) else { return }
        let connection = AVCaptureConnection(inputPort: port, videoPreviewLayer: layer)
        guard session.canAddConnection(connection) else { return }
        session.addConnection(connection)
    }

    private final class PreviewLayerContainer: UIView {
        private let gridLayer = CAShapeLayer()
        var gridEnabled = false {
            didSet { gridLayer.isHidden = !gridEnabled }
        }

        init(layer: AVCaptureVideoPreviewLayer) {
            super.init(frame: .zero)
            self.layer.addSublayer(layer)
            gridLayer.fillColor = UIColor.clear.cgColor
            gridLayer.strokeColor = UIColor.white.withAlphaComponent(0.36).cgColor
            gridLayer.lineWidth = 0.5
            gridLayer.isHidden = true
            self.layer.addSublayer(gridLayer)
            clipsToBounds = true
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            layer.sublayers?.first?.frame = bounds
            gridLayer.frame = bounds
            let path = UIBezierPath()
            for fraction in [CGFloat(1) / 3, CGFloat(2) / 3] {
                path.move(to: CGPoint(x: bounds.width * fraction, y: 0))
                path.addLine(to: CGPoint(x: bounds.width * fraction, y: bounds.height))
                path.move(to: CGPoint(x: 0, y: bounds.height * fraction))
                path.addLine(to: CGPoint(x: bounds.width, y: bounds.height * fraction))
            }
            gridLayer.path = path.cgPath
        }
    }
}
