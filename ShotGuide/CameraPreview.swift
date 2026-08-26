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

/// Two preview-only crops driven by one capture session. The saved derivatives
/// are produced from the same master frames after recording, so these panes do
/// not add a second sensor or encoder to the live graph.
struct DualAspectPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let gridEnabled: Bool

    func makeUIView(context: Context) -> DualAspectPreviewView {
        let view = DualAspectPreviewView(frame: .zero)
        view.configure(session: session, gridEnabled: gridEnabled)
        return view
    }

    func updateUIView(_ uiView: DualAspectPreviewView, context: Context) {
        uiView.configure(session: session, gridEnabled: gridEnabled)
    }
}

final class DualAspectPreviewView: UIView {
    private let verticalPane = AspectPreviewPane(title: "9:16", ratio: 9.0 / 16.0)
    private let horizontalPane = AspectPreviewPane(title: "16:9", ratio: 16.0 / 9.0)
    private weak var session: AVCaptureSession?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        addSubview(verticalPane)
        addSubview(horizontalPane)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .black
        addSubview(verticalPane)
        addSubview(horizontalPane)
    }

    func configure(session: AVCaptureSession, gridEnabled: Bool) {
        if self.session !== session {
            self.session = session
            verticalPane.previewLayer.session = session
            horizontalPane.previewLayer.session = session
        }
        verticalPane.gridEnabled = gridEnabled
        horizontalPane.gridEnabled = gridEnabled
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let spacing: CGFloat = 2
        if bounds.width >= bounds.height {
            let width = (bounds.width - spacing) / 2
            verticalPane.frame = CGRect(x: 0, y: 0, width: width, height: bounds.height)
            horizontalPane.frame = CGRect(x: width + spacing, y: 0, width: width, height: bounds.height)
        } else {
            let height = (bounds.height - spacing) / 2
            verticalPane.frame = CGRect(x: 0, y: 0, width: bounds.width, height: height)
            horizontalPane.frame = CGRect(x: 0, y: height + spacing, width: bounds.width, height: height)
        }
        verticalPane.setNeedsLayout()
        horizontalPane.setNeedsLayout()
    }

    private final class AspectPreviewPane: UIView {
        let previewLayer = AVCaptureVideoPreviewLayer()
        private let contentView = UIView()
        private let gridLayer = CAShapeLayer()
        private let titleLayer = CATextLayer()
        private let ratio: CGFloat
        var gridEnabled = false { didSet { gridLayer.isHidden = !gridEnabled } }

        init(title: String, ratio: CGFloat) {
            self.ratio = ratio
            super.init(frame: .zero)
            backgroundColor = .black
            contentView.clipsToBounds = true
            addSubview(contentView)
            previewLayer.videoGravity = .resizeAspectFill
            contentView.layer.addSublayer(previewLayer)
            gridLayer.fillColor = UIColor.clear.cgColor
            gridLayer.strokeColor = UIColor.white.withAlphaComponent(0.38).cgColor
            gridLayer.lineWidth = 0.5
            contentView.layer.addSublayer(gridLayer)
            titleLayer.string = title
            titleLayer.fontSize = 13
            titleLayer.alignmentMode = .center
            titleLayer.foregroundColor = UIColor.white.cgColor
            titleLayer.backgroundColor = UIColor.black.withAlphaComponent(0.55).cgColor
            titleLayer.contentsScale = traitCollection.displayScale
            layer.addSublayer(titleLayer)
            isAccessibilityElement = true
            accessibilityLabel = "\(title) 촬영 결과 미리보기"
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            let available = bounds.insetBy(dx: 2, dy: 2)
            var size = CGSize(width: available.width, height: available.width / ratio)
            if size.height > available.height {
                size = CGSize(width: available.height * ratio, height: available.height)
            }
            contentView.frame = CGRect(
                x: available.midX - size.width / 2,
                y: available.midY - size.height / 2,
                width: size.width,
                height: size.height
            ).integral
            previewLayer.frame = contentView.bounds
            updateRotation(previewLayer.connection)
            gridLayer.frame = contentView.bounds
            let path = UIBezierPath()
            for fraction in [CGFloat(1) / 3, CGFloat(2) / 3] {
                path.move(to: CGPoint(x: contentView.bounds.width * fraction, y: 0))
                path.addLine(to: CGPoint(x: contentView.bounds.width * fraction, y: contentView.bounds.height))
                path.move(to: CGPoint(x: 0, y: contentView.bounds.height * fraction))
                path.addLine(to: CGPoint(x: contentView.bounds.width, y: contentView.bounds.height * fraction))
            }
            gridLayer.path = path.cgPath
            titleLayer.frame = CGRect(x: 8, y: 8, width: 54, height: 22)
            titleLayer.cornerRadius = 11
        }

        private func updateRotation(_ connection: AVCaptureConnection?) {
            guard let connection else { return }
            let angle: CGFloat = switch UIDevice.current.orientation {
            case .landscapeLeft: 0
            case .landscapeRight: 180
            case .portraitUpsideDown: 270
            default: 90
            }
            if connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
        }
    }
}

/// The pane that currently owns the primary (large) preview area.
enum MultiCamPreviewPane: String, CaseIterable, Codable, Hashable, Sendable {
    case front
    case back

    var opposite: MultiCamPreviewPane {
        self == .front ? .back : .front
    }
}

/// The three presentation modes are deliberately independent from the
/// capture graph. A running AVCaptureMultiCamSession can therefore switch
/// between them without rebuilding or touching its inputs and outputs.
enum MultiCamPreviewLayoutMode: String, CaseIterable, Codable, Hashable, Sendable {
    case pictureInPicture
    case speaker
    case equalSplit
}

/// A normalized rectangle keeps a PiP position stable when the device rotates
/// or the preview is embedded in a different-sized view.
struct MultiCamPreviewNormalizedRect: Equatable, Codable, Sendable {
    var x: CGFloat
    var y: CGFloat
    var width: CGFloat
    var height: CGFloat

    static let defaultPiP = MultiCamPreviewNormalizedRect(
        x: 0.66,
        y: 0.04,
        width: 0.30,
        height: 0.24
    )

    func clamped(minimumSize: CGSize = CGSize(width: 0.16, height: 0.12)) -> Self {
        let width = min(max(width, minimumSize.width), 1)
        let height = min(max(height, minimumSize.height), 1)
        return Self(
            x: min(max(x, 0), 1 - width),
            y: min(max(y, 0), 1 - height),
            width: width,
            height: height
        )
    }

    func resolved(in bounds: CGRect) -> CGRect {
        let normalized = clamped()
        return CGRect(
            x: bounds.minX + bounds.width * normalized.x,
            y: bounds.minY + bounds.height * normalized.y,
            width: bounds.width * normalized.width,
            height: bounds.height * normalized.height
        )
    }

    init(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// Pure preview configuration. It is safe to retain this value in SwiftUI
/// state and pass a new value to `MultiCamPreview` without changing the
/// underlying AVCaptureMultiCamSession.
struct MultiCamPreviewConfiguration: Equatable, Codable, Sendable {
    var mode: MultiCamPreviewLayoutMode
    var mainPane: MultiCamPreviewPane
    var pipRect: MultiCamPreviewNormalizedRect
    var frontGridEnabled: Bool
    var backGridEnabled: Bool
    var pipCornerRadius: CGFloat
    var paneSpacing: CGFloat

    static let backMain = Self(
        mode: .pictureInPicture,
        mainPane: .back,
        pipRect: .defaultPiP,
        frontGridEnabled: true,
        backGridEnabled: true
    )

    static let frontMain = Self(
        mode: .pictureInPicture,
        mainPane: .front,
        pipRect: .defaultPiP,
        frontGridEnabled: true,
        backGridEnabled: true
    )

    init(
        mode: MultiCamPreviewLayoutMode = .pictureInPicture,
        mainPane: MultiCamPreviewPane = .back,
        pipRect: MultiCamPreviewNormalizedRect = .defaultPiP,
        frontGridEnabled: Bool = true,
        backGridEnabled: Bool = true,
        pipCornerRadius: CGFloat = 18,
        paneSpacing: CGFloat = 1
    ) {
        self.mode = mode
        self.mainPane = mainPane
        self.pipRect = pipRect.clamped()
        self.frontGridEnabled = frontGridEnabled
        self.backGridEnabled = backGridEnabled
        self.pipCornerRadius = max(0, pipCornerRadius)
        self.paneSpacing = max(0, paneSpacing)
    }

    init(legacy layout: DualCapturePreviewLayout, gridEnabled: Bool) {
        self.init(
            mode: .pictureInPicture,
            mainPane: layout == .frontMain ? .front : .back,
            frontGridEnabled: gridEnabled,
            backGridEnabled: gridEnabled
        )
    }
}

/// Preview-only compositor for a configured AVCaptureMultiCamSession. The
/// session owns the capture graph; this view only adds two preview connections
/// and lays them out. The default initializer remains source-compatible with
/// the original frontMain/backMain PiP API.
struct MultiCamPreview: UIViewRepresentable {
    let session: AVCaptureMultiCamSession
    let layout: DualCapturePreviewLayout
    let gridEnabled: Bool
    let configuration: MultiCamPreviewConfiguration
    let onActivePaneChanged: ((MultiCamPreviewPane) -> Void)?
    let onConfigurationChanged: ((MultiCamPreviewConfiguration) -> Void)?
    let onFocusRequested: ((MultiCamPreviewPane, CGPoint) -> Void)?

    init(
        session: AVCaptureMultiCamSession,
        layout: DualCapturePreviewLayout,
        gridEnabled: Bool
    ) {
        self.session = session
        self.layout = layout
        self.gridEnabled = gridEnabled
        self.configuration = MultiCamPreviewConfiguration(legacy: layout, gridEnabled: gridEnabled)
        self.onActivePaneChanged = nil
        self.onConfigurationChanged = nil
        self.onFocusRequested = nil
    }

    init(
        session: AVCaptureMultiCamSession,
        configuration: MultiCamPreviewConfiguration,
        onActivePaneChanged: ((MultiCamPreviewPane) -> Void)? = nil,
        onConfigurationChanged: ((MultiCamPreviewConfiguration) -> Void)? = nil,
        onFocusRequested: ((MultiCamPreviewPane, CGPoint) -> Void)? = nil
    ) {
        self.session = session
        self.layout = configuration.mainPane == .front ? .frontMain : .backMain
        self.gridEnabled = configuration.frontGridEnabled || configuration.backGridEnabled
        self.configuration = configuration
        self.onActivePaneChanged = onActivePaneChanged
        self.onConfigurationChanged = onConfigurationChanged
        self.onFocusRequested = onFocusRequested
    }

    func makeUIView(context: Context) -> MultiCamPreviewView {
        let view = MultiCamPreviewView(frame: .zero)
        view.onActivePaneChanged = onActivePaneChanged
        view.onConfigurationChanged = onConfigurationChanged
        view.onFocusRequested = onFocusRequested
        view.configure(session: session, configuration: configuration)
        return view
    }

    func updateUIView(_ uiView: MultiCamPreviewView, context: Context) {
        uiView.onActivePaneChanged = onActivePaneChanged
        uiView.onConfigurationChanged = onConfigurationChanged
        uiView.onFocusRequested = onFocusRequested
        uiView.configure(session: session, configuration: configuration)
    }
}

final class MultiCamPreviewView: UIView {
    private let frontLayer: AVCaptureVideoPreviewLayer
    private let backLayer: AVCaptureVideoPreviewLayer
    private weak var session: AVCaptureMultiCamSession?
    private var configuration = MultiCamPreviewConfiguration.backMain
    private var lastConfiguredConfiguration: MultiCamPreviewConfiguration?
    private(set) var activePane: MultiCamPreviewPane = .back
    var onActivePaneChanged: ((MultiCamPreviewPane) -> Void)?
    var onConfigurationChanged: ((MultiCamPreviewConfiguration) -> Void)?
    var onFocusRequested: ((MultiCamPreviewPane, CGPoint) -> Void)?
    private var focusPoints: [MultiCamPreviewPane: CGPoint] = [:]
    private var pipPanStartRect: MultiCamPreviewNormalizedRect?
    private var pipPinchStartRect: MultiCamPreviewNormalizedRect?
    private lazy var paneTapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handlePaneTap(_:)))
    private lazy var pipPanRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePiPPan(_:)))
    private lazy var pipPinchRecognizer = UIPinchGestureRecognizer(target: self, action: #selector(handlePiPPinch(_:)))

    override init(frame: CGRect) {
        frontLayer = AVCaptureVideoPreviewLayer()
        backLayer = AVCaptureVideoPreviewLayer()
        super.init(frame: frame)
        setupLayers()
        setupGestures()
    }

    required init?(coder: NSCoder) {
        frontLayer = AVCaptureVideoPreviewLayer()
        backLayer = AVCaptureVideoPreviewLayer()
        super.init(coder: coder)
        setupLayers()
        setupGestures()
    }

    func configure(
        session: AVCaptureMultiCamSession,
        layout: DualCapturePreviewLayout,
        gridEnabled: Bool
    ) {
        configure(
            session: session,
            configuration: MultiCamPreviewConfiguration(legacy: layout, gridEnabled: gridEnabled)
        )
    }

    func configure(
        session: AVCaptureMultiCamSession,
        configuration: MultiCamPreviewConfiguration
    ) {
        if self.session !== session {
            self.session = session
            connect(frontLayer, position: .front, to: session)
            connect(backLayer, position: .back, to: session)
        }
        if lastConfiguredConfiguration != configuration {
            self.configuration = configuration
            activePane = configuration.mainPane
            lastConfiguredConfiguration = configuration
        }
        frontLayerView.gridEnabled = self.configuration.frontGridEnabled
        backLayerView.gridEnabled = self.configuration.backGridEnabled
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let frames = paneFrames(in: bounds)
        frontLayerView.frame = frames[.front] ?? .zero
        backLayerView.frame = frames[.back] ?? .zero
        frontLayer.frame = frontLayerView.bounds
        backLayer.frame = backLayerView.bounds
        frontLayerView.layer.cornerRadius = configuration.mode == .pictureInPicture
            && configuration.mainPane == .back ? configuration.pipCornerRadius : 0
        backLayerView.layer.cornerRadius = configuration.mode == .pictureInPicture
            && configuration.mainPane == .front ? configuration.pipCornerRadius : 0
        if configuration.mode == .pictureInPicture {
            bringSubviewToFront(container(for: configuration.mainPane.opposite))
        }
        updateConnection(frontLayer)
        updateConnection(backLayer)
        frontLayerView.setFocusPoint(focusPoints[.front])
        backLayerView.setFocusPoint(focusPoints[.back])
        frontLayerView.isAccessibilityElement = true
        backLayerView.isAccessibilityElement = true
        frontLayerView.accessibilityLabel = "전면 카메라 미리보기"
        backLayerView.accessibilityLabel = "후면 카메라 미리보기"
        frontLayerView.accessibilityValue = activePane == .front ? "메인" : "보조"
        backLayerView.accessibilityValue = activePane == .back ? "메인" : "보조"
    }

    private lazy var frontLayerView = PreviewLayerContainer(layer: frontLayer)
    private lazy var backLayerView = PreviewLayerContainer(layer: backLayer)

    private func container(for pane: MultiCamPreviewPane) -> PreviewLayerContainer {
        pane == .front ? frontLayerView : backLayerView
    }

    private func setupGestures() {
        isUserInteractionEnabled = true
        addGestureRecognizer(paneTapRecognizer)
        addGestureRecognizer(pipPanRecognizer)
        addGestureRecognizer(pipPinchRecognizer)
        pipPanRecognizer.delegate = self
        pipPinchRecognizer.delegate = self
    }

    private func paneFrames(in bounds: CGRect) -> [MultiCamPreviewPane: CGRect] {
        guard !bounds.isEmpty else { return [.front: .zero, .back: .zero] }
        switch configuration.mode {
        case .pictureInPicture:
            let mainFrame = bounds
            let pipBounds = bounds.insetBy(dx: 12, dy: 12)
            let pipFrame = configuration.pipRect.resolved(in: pipBounds)
            return [
                configuration.mainPane: mainFrame,
                configuration.mainPane.opposite: pipFrame
            ]
        case .speaker:
            return splitFrames(in: bounds, mainFraction: 0.70)
        case .equalSplit:
            return splitFrames(in: bounds, mainFraction: 0.50)
        }
    }

    private func splitFrames(in bounds: CGRect, mainFraction: CGFloat) -> [MultiCamPreviewPane: CGRect] {
        let spacing = min(configuration.paneSpacing, min(bounds.width, bounds.height) / 8)
        let main = configuration.mainPane
        if bounds.width >= bounds.height {
            let mainWidth = max(0, (bounds.width - spacing) * mainFraction)
            let mainFrame = CGRect(x: bounds.minX, y: bounds.minY, width: mainWidth, height: bounds.height)
            let secondaryFrame = CGRect(
                x: mainFrame.maxX + spacing,
                y: bounds.minY,
                width: max(0, bounds.maxX - mainFrame.maxX - spacing),
                height: bounds.height
            )
            return [main: mainFrame, main.opposite: secondaryFrame]
        }

        let mainHeight = max(0, (bounds.height - spacing) * mainFraction)
        let mainFrame = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: mainHeight)
        let secondaryFrame = CGRect(
            x: bounds.minX,
            y: mainFrame.maxY + spacing,
            width: bounds.width,
            height: max(0, bounds.maxY - mainFrame.maxY - spacing)
        )
        return [main: mainFrame, main.opposite: secondaryFrame]
    }

    func setFocusPoint(_ point: CGPoint?, for pane: MultiCamPreviewPane) {
        if let point {
            focusPoints[pane] = CGPoint(
                x: min(max(point.x, 0), 1),
                y: min(max(point.y, 0), 1)
            )
        } else {
            focusPoints.removeValue(forKey: pane)
        }
        setNeedsLayout()
    }

    func focusPoint(for pane: MultiCamPreviewPane) -> CGPoint? {
        focusPoints[pane]
    }

    func setActivePane(_ pane: MultiCamPreviewPane) {
        guard activePane != pane else { return }
        activePane = pane
        setNeedsLayout()
        onActivePaneChanged?(pane)
    }

    func swapPanes() {
        var updated = configuration
        updated.mainPane = updated.mainPane.opposite
        configuration = updated
        setActivePane(updated.mainPane)
        onConfigurationChanged?(updated)
        setNeedsLayout()
    }

    @objc private func handlePaneTap(_ recognizer: UITapGestureRecognizer) {
        let location = recognizer.location(in: self)
        let frames = paneFrames(in: bounds)
        let pane: MultiCamPreviewPane?
        if configuration.mode == .pictureInPicture,
           frames[configuration.mainPane.opposite]?.contains(location) == true {
            pane = configuration.mainPane.opposite
        } else if frames[configuration.mainPane]?.contains(location) == true {
            pane = configuration.mainPane
        } else {
            pane = frames.first(where: { $0.value.contains(location) })?.key
        }
        guard let pane else { return }
        setActivePane(pane)
        let paneView = container(for: pane)
        let localPoint = convert(location, to: paneView)
        guard paneView.bounds.width > 0, paneView.bounds.height > 0 else { return }
        setFocusPoint(
            CGPoint(
                x: localPoint.x / paneView.bounds.width,
                y: localPoint.y / paneView.bounds.height
            ),
            for: pane
        )
        let layer = pane == .front ? frontLayer : backLayer
        onFocusRequested?(pane, layer.captureDevicePointConverted(fromLayerPoint: localPoint))
    }

    @objc private func handlePiPPan(_ recognizer: UIPanGestureRecognizer) {
        guard configuration.mode == .pictureInPicture else { return }
        let pipPane = configuration.mainPane.opposite
        switch recognizer.state {
        case .began:
            pipPanStartRect = configuration.pipRect
        case .changed:
            guard let start = pipPanStartRect, bounds.width > 0, bounds.height > 0 else { return }
            let translation = recognizer.translation(in: self)
            var updated = configuration
            updated.pipRect = MultiCamPreviewNormalizedRect(
                x: start.x + translation.x / bounds.width,
                y: start.y + translation.y / bounds.height,
                width: start.width,
                height: start.height
            ).clamped()
            configuration = updated
            setNeedsLayout()
            onConfigurationChanged?(updated)
        case .ended, .cancelled, .failed:
            pipPanStartRect = nil
            snapPiP()
        default:
            break
        }
        if recognizer.state == .began || recognizer.state == .changed {
            setActivePane(pipPane)
        }
    }

    @objc private func handlePiPPinch(_ recognizer: UIPinchGestureRecognizer) {
        guard configuration.mode == .pictureInPicture else { return }
        switch recognizer.state {
        case .began:
            pipPinchStartRect = configuration.pipRect
        case .changed:
            guard let start = pipPinchStartRect else { return }
            let scale = min(max(recognizer.scale, 0.55), 1.8)
            let width = min(max(start.width * scale, 0.16), 0.55)
            let height = min(max(start.height * scale, 0.12), 0.48)
            let centerX = start.x + start.width / 2
            let centerY = start.y + start.height / 2
            var updated = configuration
            updated.pipRect = MultiCamPreviewNormalizedRect(
                x: centerX - width / 2,
                y: centerY - height / 2,
                width: width,
                height: height
            ).clamped()
            configuration = updated
            setNeedsLayout()
            onConfigurationChanged?(updated)
        case .ended, .cancelled, .failed:
            pipPinchStartRect = nil
            snapPiP()
        default:
            break
        }
    }

    private func snapPiP() {
        guard configuration.mode == .pictureInPicture else { return }
        let rect = configuration.pipRect.clamped()
        let margin: CGFloat = 0.03
        let x = rect.x < 0.5 ? margin : 1 - rect.width - margin
        let y = rect.y < 0.5 ? margin : 1 - rect.height - margin
        var updated = configuration
        updated.pipRect = MultiCamPreviewNormalizedRect(
            x: x,
            y: y,
            width: rect.width,
            height: rect.height
        ).clamped()
        configuration = updated
        setNeedsLayout()
        onConfigurationChanged?(updated)
    }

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

    private func updateConnection(_ layer: AVCaptureVideoPreviewLayer) {
        guard let connection = layer.connection else { return }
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
    }

    private final class PreviewLayerContainer: UIView {
        private let gridLayer = CAShapeLayer()
        private let focusLayer = CAShapeLayer()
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
            focusLayer.fillColor = UIColor.clear.cgColor
            focusLayer.strokeColor = UIColor.systemYellow.cgColor
            focusLayer.lineWidth = 1.5
            focusLayer.isHidden = true
            self.layer.addSublayer(focusLayer)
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

        func setFocusPoint(_ normalizedPoint: CGPoint?) {
            guard let normalizedPoint, !bounds.isEmpty else {
                focusLayer.isHidden = true
                return
            }
            focusLayer.isHidden = false
            let point = CGPoint(
                x: bounds.width * min(max(normalizedPoint.x, 0), 1),
                y: bounds.height * min(max(normalizedPoint.y, 0), 1)
            )
            let size: CGFloat = min(42, max(24, min(bounds.width, bounds.height) * 0.12))
            focusLayer.frame = CGRect(
                x: point.x - size / 2,
                y: point.y - size / 2,
                width: size,
                height: size
            )
            focusLayer.path = UIBezierPath(roundedRect: focusLayer.bounds, cornerRadius: 3).cgPath
        }
    }
}

extension MultiCamPreviewView: UIGestureRecognizerDelegate {
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer === pipPanRecognizer && otherGestureRecognizer === pipPinchRecognizer
            || gestureRecognizer === pipPinchRecognizer && otherGestureRecognizer === pipPanRecognizer
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldReceive touch: UITouch
    ) -> Bool {
        guard configuration.mode == .pictureInPicture else {
            return gestureRecognizer === paneTapRecognizer
        }
        if gestureRecognizer === pipPanRecognizer || gestureRecognizer === pipPinchRecognizer {
            return paneFrames(in: bounds)[configuration.mainPane.opposite]?.contains(touch.location(in: self)) ?? false
        }
        return true
    }
}
