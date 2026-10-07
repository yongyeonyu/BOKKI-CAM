@preconcurrency import AVFoundation
import AudioToolbox
import CameraContracts
import CameraModesKit
import CameraPreviewKit
import CameraSessionRuntime
import SingleCameraModeRuntime
import DualAspectModeRuntime
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CameraOrientationResolution
import enum CameraCore.MultiPhotoFocusPointMapper
import struct CameraCore.OverlayVectorDocument
import enum CameraCore.HorizonLockMode
import enum CameraCore.HorizonLockGeometry
import enum CameraCore.VideoFramingGeometry
import CameraOverlayKit
import CameraMediaProcessing
import CameraUI
import MultiCameraModes
import MultiCameraModeRuntime
import CoreImage
import CoreVideo
import LUTKit
import MetalKit
import SwiftUI
import UIKit
import Vision

// RFC0131006: keep analysis frame consumption, display layers and teardown together.
struct CameraAnalysisOverlay: UIViewRepresentable {
    let sensorDriver: CameraSensorDriver
    let visibleAspectRatio: CGFloat
    let rotationAngle: CGFloat
    let histogramEnabled: Bool
    let zebraEnabled: Bool
    let focusPeakingEnabled: Bool
    let waveformEnabled: Bool
    let rgbParadeEnabled: Bool
    let vectorscopeEnabled: Bool

    func makeUIView(context: Context) -> CameraAnalysisOverlayView {
        let view = CameraAnalysisOverlayView(frame: .zero)
        view.configure(
            sensorDriver: sensorDriver,
            visibleAspectRatio: visibleAspectRatio,
            rotationAngle: rotationAngle,
            histogramEnabled: histogramEnabled,
            zebraEnabled: zebraEnabled,
            focusPeakingEnabled: focusPeakingEnabled,
            waveformEnabled: waveformEnabled,
            rgbParadeEnabled: rgbParadeEnabled,
            vectorscopeEnabled: vectorscopeEnabled
        )
        return view
    }

    func updateUIView(_ uiView: CameraAnalysisOverlayView, context: Context) {
        uiView.configure(
            sensorDriver: sensorDriver,
            visibleAspectRatio: visibleAspectRatio,
            rotationAngle: rotationAngle,
            histogramEnabled: histogramEnabled,
            zebraEnabled: zebraEnabled,
            focusPeakingEnabled: focusPeakingEnabled,
            waveformEnabled: waveformEnabled,
            rgbParadeEnabled: rgbParadeEnabled,
            vectorscopeEnabled: vectorscopeEnabled
        )
    }

    static func dismantleUIView(_ uiView: CameraAnalysisOverlayView, coordinator: ()) {
        uiView.disconnect()
    }
}

final class CameraAnalysisOverlayView: UIView, MTKViewDelegate {
    private let stateLock = NSLock()
    private var visibleAspectRatio: CGFloat = 0.75
    private var rotationAngle: CGFloat = 90
    private var latestOrientation: CameraOrientationResolution?
    private let metalView: MTKView
    private let context: CIContext?
    private let commandQueue: MTLCommandQueue?
    private let histogramBackdrop = CAShapeLayer()
    private let histogramLayer = CAShapeLayer()
    private let waveformBackdrop = CAShapeLayer()
    private let waveformLayer = CAShapeLayer()
    private let paradeBackdrop = CAShapeLayer()
    private let redParadeLayer = CAShapeLayer()
    private let greenParadeLayer = CAShapeLayer()
    private let blueParadeLayer = CAShapeLayer()
    private let vectorscopeBackdrop = CAShapeLayer()
    private let vectorscopeLayer = CAShapeLayer()
    private weak var sensorDriver: CameraSensorDriver?
    private var liveFrameHandlerID: UUID?
    private var liveFrameGeneration: UInt64 = 0
    private var latestImage: CIImage?
    private var histogramEnabled = false
    private var zebraEnabled = false
    private var focusPeakingEnabled = false
    private var waveformEnabled = false
    private var rgbParadeEnabled = false
    private var vectorscopeEnabled = false
    private var acceptedFrameIndex = 0
    private var nextEligibleFrameUptime: TimeInterval?
    private var processingCadence = CameraPreviewProcessingCadence.resolve(
        thermalState: .nominal,
        lowPowerMode: false
    )
    private var displayRequestPending = false
    private var renderInFlight = false
    private var redrawAfterFlight = false
    private let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)
        ?? CGColorSpaceCreateDeviceRGB()

    override init(frame: CGRect) {
        let device = MTLCreateSystemDefaultDevice()
        metalView = MTKView(frame: frame, device: device)
        context = device.map { CIContext(mtlDevice: $0, options: [.cacheIntermediates: false]) }
        commandQueue = device?.makeCommandQueue()
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isOpaque = false
        backgroundColor = .clear
        metalView.isOpaque = false
        metalView.backgroundColor = .clear
        metalView.clearColor = MTLClearColorMake(0, 0, 0, 0)
        metalView.framebufferOnly = false
        metalView.colorPixelFormat = .bgra8Unorm_srgb
        metalView.enableSetNeedsDisplay = true
        metalView.isPaused = true
        metalView.autoResizeDrawable = false
        metalView.delegate = self
        addSubview(metalView)

        histogramBackdrop.fillColor = UIColor.black.withAlphaComponent(0.48).cgColor
        histogramBackdrop.strokeColor = UIColor.white.withAlphaComponent(0.24).cgColor
        histogramBackdrop.lineWidth = 1
        layer.addSublayer(histogramBackdrop)
        histogramLayer.fillColor = UIColor.clear.cgColor
        histogramLayer.strokeColor = UIColor.white.cgColor
        histogramLayer.lineWidth = 1.5
        histogramLayer.lineJoin = .round
        layer.addSublayer(histogramLayer)

        for backdrop in [waveformBackdrop, paradeBackdrop, vectorscopeBackdrop] {
            backdrop.fillColor = UIColor.black.withAlphaComponent(0.48).cgColor
            backdrop.strokeColor = UIColor.white.withAlphaComponent(0.24).cgColor
            backdrop.lineWidth = 1
            layer.addSublayer(backdrop)
        }
        waveformLayer.fillColor = UIColor.clear.cgColor
        waveformLayer.strokeColor = UIColor.cyan.cgColor
        waveformLayer.lineWidth = 1.2
        layer.addSublayer(waveformLayer)
        for (scopeLayer, color) in [
            (redParadeLayer, UIColor.systemRed),
            (greenParadeLayer, UIColor.systemGreen),
            (blueParadeLayer, UIColor.systemBlue)
        ] {
            scopeLayer.fillColor = UIColor.clear.cgColor
            scopeLayer.strokeColor = color.cgColor
            scopeLayer.lineWidth = 1
            layer.addSublayer(scopeLayer)
        }
        vectorscopeLayer.fillColor = UIColor.cyan.withAlphaComponent(0.75).cgColor
        vectorscopeLayer.strokeColor = UIColor.clear.cgColor
        layer.addSublayer(vectorscopeLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        metalView.frame = AVMakeRect(aspectRatio: CGSize(width: visibleAspectRatio, height: 1), insideRect: bounds)
        metalView.setNeedsDisplay()
        metalView.clipsToBounds = true
        let histogramFrame = CGRect(x: 18, y: 106, width: 144, height: 64)
        histogramBackdrop.frame = histogramFrame
        histogramBackdrop.path = UIBezierPath(
            roundedRect: histogramBackdrop.bounds,
            cornerRadius: 8
        ).cgPath
        histogramLayer.frame = histogramFrame.insetBy(dx: 6, dy: 6)
        var nextY = histogramEnabled ? histogramFrame.maxY + 8 : histogramFrame.minY
        nextY = layoutScope(
            backdrop: waveformBackdrop,
            contentLayers: [waveformLayer],
            enabled: waveformEnabled,
            y: nextY
        )
        nextY = layoutScope(
            backdrop: paradeBackdrop,
            contentLayers: [redParadeLayer, greenParadeLayer, blueParadeLayer],
            enabled: rgbParadeEnabled,
            y: nextY
        )
        _ = layoutScope(
            backdrop: vectorscopeBackdrop,
            contentLayers: [vectorscopeLayer],
            enabled: vectorscopeEnabled,
            y: nextY
        )
    }

    private func layoutScope(
        backdrop: CAShapeLayer,
        contentLayers: [CAShapeLayer],
        enabled: Bool,
        y: CGFloat
    ) -> CGFloat {
        backdrop.isHidden = !enabled
        contentLayers.forEach { $0.isHidden = !enabled }
        guard enabled else { return y }
        let frame = CGRect(x: 18, y: y, width: 144, height: 64)
        backdrop.frame = frame
        backdrop.path = UIBezierPath(roundedRect: backdrop.bounds, cornerRadius: 8).cgPath
        contentLayers.forEach { $0.frame = frame.insetBy(dx: 6, dy: 6) }
        return frame.maxY + 8
    }

    func configure(
        sensorDriver: CameraSensorDriver,
        visibleAspectRatio: CGFloat,
        rotationAngle: CGFloat,
        histogramEnabled: Bool,
        zebraEnabled: Bool,
        focusPeakingEnabled: Bool,
        waveformEnabled: Bool,
        rgbParadeEnabled: Bool,
        vectorscopeEnabled: Bool
    ) {
        stateLock.lock()
        let driverChanged = self.sensorDriver !== sensorDriver
        let geometryChanged = self.visibleAspectRatio != visibleAspectRatio || self.rotationAngle != rotationAngle
        self.visibleAspectRatio = visibleAspectRatio
        self.rotationAngle = rotationAngle
        let configurationChanged = geometryChanged || self.histogramEnabled != histogramEnabled
            || self.zebraEnabled != zebraEnabled
            || self.focusPeakingEnabled != focusPeakingEnabled
            || self.waveformEnabled != waveformEnabled
            || self.rgbParadeEnabled != rgbParadeEnabled
            || self.vectorscopeEnabled != vectorscopeEnabled
        self.histogramEnabled = histogramEnabled
        self.zebraEnabled = zebraEnabled
        self.focusPeakingEnabled = focusPeakingEnabled
        self.waveformEnabled = waveformEnabled
        self.rgbParadeEnabled = rgbParadeEnabled
        self.vectorscopeEnabled = vectorscopeEnabled
        if driverChanged || geometryChanged {
            latestOrientation = nil
            latestImage = nil
            acceptedFrameIndex = 0
            nextEligibleFrameUptime = nil
            displayRequestPending = false
        }
        if driverChanged {
            liveFrameGeneration &+= 1
        }
        stateLock.unlock()
        histogramBackdrop.isHidden = !histogramEnabled
        histogramLayer.isHidden = !histogramEnabled
        metalView.isHidden = !zebraEnabled && !focusPeakingEnabled
        setNeedsLayout()
        if driverChanged {
            removeLiveFrameHandler()
            stateLock.lock()
            self.sensorDriver = sensorDriver
            let generation = liveFrameGeneration
            stateLock.unlock()
            let sourceDriver = sensorDriver
            let handlerID = sourceDriver.addLiveFrameHandler(retainedBufferAllowance: 2) { [weak self, weak sourceDriver] pixelBuffer, timestamp in
                guard let sourceDriver else { return }
                self?.receive(
                    pixelBuffer,
                    timestamp: timestamp,
                    from: sourceDriver,
                    generation: generation
                )
            }
            stateLock.lock()
            let registrationAccepted = liveFrameGeneration == generation && self.sensorDriver === sourceDriver
            if registrationAccepted { liveFrameHandlerID = handlerID }
            stateLock.unlock()
            if !registrationAccepted { sourceDriver.removeLiveFrameHandler(handlerID) }
        }
        if configurationChanged || driverChanged {
            metalView.setNeedsDisplay()
        }
    }

    func disconnect() {
        stateLock.lock()
        liveFrameGeneration &+= 1
        stateLock.unlock()
        removeLiveFrameHandler()
        stateLock.lock()
        sensorDriver = nil
        latestImage = nil
        acceptedFrameIndex = 0
        nextEligibleFrameUptime = nil
        displayRequestPending = false
        redrawAfterFlight = false
        stateLock.unlock()
    }

    deinit {
        removeLiveFrameHandler()
    }

    private func removeLiveFrameHandler() {
        stateLock.lock()
        let handlerID = liveFrameHandlerID
        let driver = sensorDriver
        liveFrameHandlerID = nil
        stateLock.unlock()
        guard let handlerID else { return }
        driver?.removeLiveFrameHandler(handlerID)
    }

    private func receive(
        _ pixelBuffer: CVPixelBuffer,
        timestamp: CMTime,
        from sourceDriver: CameraSensorDriver,
        generation: UInt64
    ) {
        let processInfo = ProcessInfo.processInfo
        let cadence = CameraPreviewProcessingCadence.resolve(
            thermalState: processInfo.thermalState,
            lowPowerMode: processInfo.isLowPowerModeEnabled
        )
        let now = processInfo.systemUptime
        stateLock.lock()
        guard liveFrameGeneration == generation, sensorDriver === sourceDriver else {
            stateLock.unlock()
            return
        }
        if processingCadence != cadence {
            processingCadence = cadence
            nextEligibleFrameUptime = nil
        }
        guard cadence.acceptsFrame(
            at: now,
            nextEligibleUptime: &nextEligibleFrameUptime
        ) else {
            stateLock.unlock()
            return
        }
        acceptedFrameIndex += 1
        let shouldMeasureHistogram = histogramEnabled
            && acceptedFrameIndex.isMultiple(of: cadence.analysisSampleStride)
        let shouldMeasureScopes = (waveformEnabled || rgbParadeEnabled || vectorscopeEnabled)
            && acceptedFrameIndex.isMultiple(of: cadence.analysisSampleStride)
        let shouldDraw = zebraEnabled || focusPeakingEnabled
        if shouldDraw {
            latestOrientation = sourceDriver.orientationResolutionSnapshot
            latestImage = CIImage(cvPixelBuffer: pixelBuffer)
        }
        let shouldScheduleDisplay: Bool
        if shouldDraw, renderInFlight {
            redrawAfterFlight = true
            shouldScheduleDisplay = false
        } else {
            shouldScheduleDisplay = shouldDraw && !displayRequestPending
            if shouldScheduleDisplay { displayRequestPending = true }
        }
        stateLock.unlock()
        let histogram = shouldMeasureHistogram ? Self.luminanceHistogram(pixelBuffer) : nil
        let scopes = shouldMeasureScopes ? Self.scopeMeasurements(pixelBuffer) : nil
        guard histogram != nil || scopes != nil || shouldScheduleDisplay else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            stateLock.lock()
            let isCurrentDriver = liveFrameGeneration == generation && sensorDriver === sourceDriver
            if isCurrentDriver, shouldScheduleDisplay {
                displayRequestPending = false
            }
            stateLock.unlock()
            guard isCurrentDriver else { return }
            if let histogram { updateHistogram(histogram) }
            if let scopes { updateScopes(scopes) }
            if shouldScheduleDisplay {
                metalView.setNeedsDisplay()
            }
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        view.setNeedsDisplay()
    }

    func draw(in view: MTKView) {
        stateLock.lock()
        guard !renderInFlight else {
            redrawAfterFlight = true
            stateLock.unlock()
            return
        }
        let frameOrientation = latestOrientation
        let rawSource = frameOrientation?.orientationEpoch == sensorDriver?.orientationResolutionSnapshot?.orientationEpoch ? latestImage : nil
        let angle = frameOrientation.map { CGFloat($0.previewRotationDegrees) } ?? rotationAngle
        let mirror = frameOrientation?.mirror ?? false
        let zebraEnabled = zebraEnabled
        let focusPeakingEnabled = focusPeakingEnabled
        guard zebraEnabled || focusPeakingEnabled else {
            stateLock.unlock()
            return
        }
        renderInFlight = true
        stateLock.unlock()
        let cadence = CameraPreviewProcessingCadence.resolve(
            thermalState: ProcessInfo.processInfo.thermalState,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
        let drawableSize = cadence.drawableSize(bounds: view.bounds.size, scale: view.contentScaleFactor)
        if view.drawableSize != drawableSize { view.drawableSize = drawableSize }
        guard zebraEnabled || focusPeakingEnabled,
              let context,
              let commandQueue,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let drawable = view.currentDrawable else {
            finishRender()
            return
        }
        guard let rawSource else {
            let destination = CGRect(origin: .zero, size: view.drawableSize)
            context.render(CIImage(color: .clear).cropped(to: destination), to: drawable.texture,
                           commandBuffer: commandBuffer, bounds: destination, colorSpace: colorSpace)
            commandBuffer.present(drawable)
            commandBuffer.addCompletedHandler { [weak self] _ in
                self?.finishRender()
            }
            commandBuffer.commit()
            return
        }
        let source = LUTCameraPreviewView.orientedImage(rawSource, rotationAngle: angle, mirrored: mirror)
        var overlay = CIImage(color: .clear).cropped(to: source.extent)
        if zebraEnabled, let zebra = zebraImage(source) {
            overlay = zebra.composited(over: overlay)
        }
        if focusPeakingEnabled, let peaking = focusPeakingImage(source) {
            overlay = peaking.composited(over: overlay)
        }
        let destination = CGRect(origin: .zero, size: view.drawableSize)
        let scale = max(
            destination.width / max(overlay.extent.width, 1),
            destination.height / max(overlay.extent.height, 1)
        )
        let scaled = overlay.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let positioned = scaled.transformed(by: CGAffineTransform(
            translationX: destination.midX - scaled.extent.midX,
            y: destination.midY - scaled.extent.midY
        ))
        context.render(
            positioned,
            to: drawable.texture,
            commandBuffer: commandBuffer,
            bounds: destination,
            colorSpace: colorSpace
        )
        commandBuffer.present(drawable)
        commandBuffer.addCompletedHandler { [weak self] _ in
            self?.finishRender()
        }
        commandBuffer.commit()
    }

    private func finishRender() {
        stateLock.lock()
        renderInFlight = false
        let shouldRedraw = redrawAfterFlight && latestImage != nil && !displayRequestPending
        if shouldRedraw { displayRequestPending = true }
        redrawAfterFlight = false
        stateLock.unlock()
        guard shouldRedraw else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            self.displayRequestPending = false
            self.stateLock.unlock()
            self.metalView.setNeedsDisplay()
        }
    }

    private func zebraImage(_ source: CIImage) -> CIImage? {
        guard let threshold = CIFilter(name: "CIColorThreshold"),
              let stripes = CIFilter(name: "CIStripesGenerator"),
              let blend = CIFilter(name: "CIBlendWithMask") else { return nil }
        threshold.setValue(source, forKey: kCIInputImageKey)
        threshold.setValue(0.92, forKey: "inputThreshold")
        guard let thresholdImage = threshold.outputImage?.cropped(to: source.extent) else { return nil }
        let mask = thresholdImage.applyingFilter("CIMaskToAlpha")
        stripes.setValue(CIVector(x: source.extent.midX, y: source.extent.midY), forKey: "inputCenter")
        stripes.setValue(CIColor(red: 1, green: 0.88, blue: 0, alpha: 0.76), forKey: "inputColor0")
        stripes.setValue(CIColor.clear, forKey: "inputColor1")
        stripes.setValue(5, forKey: "inputWidth")
        stripes.setValue(1, forKey: "inputSharpness")
        guard let stripeImage = stripes.outputImage?.cropped(to: source.extent) else { return nil }
        blend.setValue(stripeImage, forKey: kCIInputImageKey)
        blend.setValue(CIImage(color: .clear).cropped(to: source.extent), forKey: kCIInputBackgroundImageKey)
        blend.setValue(mask, forKey: kCIInputMaskImageKey)
        return blend.outputImage?.cropped(to: source.extent)
    }

    private func focusPeakingImage(_ source: CIImage) -> CIImage? {
        guard let edges = CIFilter(name: "CIEdges"),
              let threshold = CIFilter(name: "CIColorThreshold"),
              let matrix = CIFilter(name: "CIColorMatrix") else { return nil }
        let denoised = source.applyingFilter("CINoiseReduction", parameters: [
            "inputNoiseLevel": 0.02,
            "inputSharpness": 0.35
        ])
        edges.setValue(denoised, forKey: kCIInputImageKey)
        edges.setValue(1.6, forKey: kCIInputIntensityKey)
        guard let edgeImage = edges.outputImage?.cropped(to: source.extent) else { return nil }
        threshold.setValue(edgeImage, forKey: kCIInputImageKey)
        threshold.setValue(0.28, forKey: "inputThreshold")
        guard let focusedEdges = threshold.outputImage?
            .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: 0.5])
            .cropped(to: source.extent) else { return nil }
        matrix.setValue(focusedEdges, forKey: kCIInputImageKey)
        matrix.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputRVector")
        matrix.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputGVector")
        matrix.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputBVector")
        matrix.setValue(CIVector(x: 1, y: 1, z: 1, w: 0), forKey: "inputAVector")
        matrix.setValue(CIVector(x: 1, y: 0.82, z: 0.08, w: 0), forKey: "inputBiasVector")
        return matrix.outputImage?.cropped(to: source.extent)
    }

    private func updateHistogram(_ histogram: [CGFloat]) {
        guard !histogram.isEmpty else { return }
        let path = UIBezierPath()
        for (index, value) in histogram.enumerated() {
            let x = histogramLayer.bounds.width * CGFloat(index) / CGFloat(max(histogram.count - 1, 1))
            let y = histogramLayer.bounds.height * (1 - min(max(value, 0), 1))
            if index == 0 { path.move(to: CGPoint(x: x, y: y)) }
            else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        histogramLayer.path = path.cgPath
    }

    private struct ScopeMeasurements {
        let waveform: [CGFloat]
        let red: [CGFloat]
        let green: [CGFloat]
        let blue: [CGFloat]
        let chromaPoints: [CGPoint]
    }

    private func updateScopes(_ scopes: ScopeMeasurements) {
        waveformLayer.path = Self.scopePath(
            values: scopes.waveform,
            bounds: waveformLayer.bounds,
            horizontalRange: 0...1
        ).cgPath
        redParadeLayer.path = Self.scopePath(
            values: scopes.red,
            bounds: redParadeLayer.bounds,
            horizontalRange: 0...(1.0 / 3.0)
        ).cgPath
        greenParadeLayer.path = Self.scopePath(
            values: scopes.green,
            bounds: greenParadeLayer.bounds,
            horizontalRange: (1.0 / 3.0)...(2.0 / 3.0)
        ).cgPath
        blueParadeLayer.path = Self.scopePath(
            values: scopes.blue,
            bounds: blueParadeLayer.bounds,
            horizontalRange: (2.0 / 3.0)...1
        ).cgPath
        let vectorPath = UIBezierPath()
        for point in scopes.chromaPoints {
            let center = CGPoint(
                x: point.x * vectorscopeLayer.bounds.width,
                y: point.y * vectorscopeLayer.bounds.height
            )
            vectorPath.append(UIBezierPath(
                ovalIn: CGRect(x: center.x - 0.75, y: center.y - 0.75, width: 1.5, height: 1.5)
            ))
        }
        vectorscopeLayer.path = vectorPath.cgPath
    }

    private static func scopePath(
        values: [CGFloat],
        bounds: CGRect,
        horizontalRange: ClosedRange<CGFloat>
    ) -> UIBezierPath {
        let path = UIBezierPath()
        guard !values.isEmpty else { return path }
        for (index, value) in values.enumerated() {
            let fraction = CGFloat(index) / CGFloat(max(values.count - 1, 1))
            let normalizedX = horizontalRange.lowerBound
                + fraction * (horizontalRange.upperBound - horizontalRange.lowerBound)
            let point = CGPoint(
                x: normalizedX * bounds.width,
                y: (1 - min(max(value, 0), 1)) * bounds.height
            )
            if index == 0 { path.move(to: point) }
            else { path.addLine(to: point) }
        }
        return path
    }

    private static func scopeMeasurements(_ pixelBuffer: CVPixelBuffer) -> ScopeMeasurements {
        let bins = 48
        var luma = [Double](repeating: 0, count: bins)
        var red = [Double](repeating: 0, count: bins)
        var green = [Double](repeating: 0, count: bins)
        var blue = [Double](repeating: 0, count: bins)
        var counts = [Int](repeating: 0, count: bins)
        var chromaPoints: [CGPoint] = []
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let isBiPlanar = CVPixelBufferIsPlanar(pixelBuffer)
            && CVPixelBufferGetPlaneCount(pixelBuffer) >= 2
        let width = isBiPlanar
            ? CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
            : CVPixelBufferGetWidth(pixelBuffer)
        let height = isBiPlanar
            ? CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
            : CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0 else {
            return ScopeMeasurements(waveform: [], red: [], green: [], blue: [], chromaPoints: [])
        }
        let stepX = max(1, width / 96)
        let stepY = max(1, height / 72)
        var sampleIndex = 0

        if isBiPlanar,
           let yBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0),
           let cbcrBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1) {
            let yBytes = yBase.assumingMemoryBound(to: UInt8.self)
            let cbcrBytes = cbcrBase.assumingMemoryBound(to: UInt8.self)
            let yRowBytes = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
            let cbcrRowBytes = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1)
            for y in stride(from: 0, to: height, by: stepY) {
                let yRow = yBytes.advanced(by: y * yRowBytes)
                let cbcrRow = cbcrBytes.advanced(by: min(y / 2, max(height / 2 - 1, 0)) * cbcrRowBytes)
                for x in stride(from: 0, to: width, by: stepX) {
                    let luminance = Double(yRow[x]) / 255
                    let chromaOffset = min((x / 2) * 2, max(cbcrRowBytes - 2, 0))
                    let cbValue = Double(cbcrRow[chromaOffset]) / 255
                    let crValue = Double(cbcrRow[chromaOffset + 1]) / 255
                    let cb = cbValue - 0.5
                    let cr = crValue - 0.5
                    let r = min(max(luminance + 1.5748 * cr, 0), 1)
                    let g = min(max(luminance - 0.1873 * cb - 0.4681 * cr, 0), 1)
                    let b = min(max(luminance + 1.8556 * cb, 0), 1)
                    accumulateScopeSample(
                        x: x,
                        width: width,
                        luminance: luminance,
                        redValue: r,
                        greenValue: g,
                        blueValue: b,
                        cb: cbValue,
                        cr: crValue,
                        sampleIndex: sampleIndex,
                        luma: &luma,
                        red: &red,
                        green: &green,
                        blue: &blue,
                        counts: &counts,
                        chromaPoints: &chromaPoints
                    )
                    sampleIndex += 1
                }
            }
        } else if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
            let bytes = base.assumingMemoryBound(to: UInt8.self)
            let rowBytes = CVPixelBufferGetBytesPerRow(pixelBuffer)
            for y in stride(from: 0, to: height, by: stepY) {
                let row = bytes.advanced(by: y * rowBytes)
                for x in stride(from: 0, to: width, by: stepX) {
                    let pixel = row.advanced(by: x * 4)
                    let b = Double(pixel[0]) / 255
                    let g = Double(pixel[1]) / 255
                    let r = Double(pixel[2]) / 255
                    let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    let cb = min(max(0.5 - 0.1146 * r - 0.3854 * g + 0.5 * b, 0), 1)
                    let cr = min(max(0.5 + 0.5 * r - 0.4542 * g - 0.0458 * b, 0), 1)
                    accumulateScopeSample(
                        x: x,
                        width: width,
                        luminance: luminance,
                        redValue: r,
                        greenValue: g,
                        blueValue: b,
                        cb: cb,
                        cr: cr,
                        sampleIndex: sampleIndex,
                        luma: &luma,
                        red: &red,
                        green: &green,
                        blue: &blue,
                        counts: &counts,
                        chromaPoints: &chromaPoints
                    )
                    sampleIndex += 1
                }
            }
        }

        func normalized(_ values: [Double]) -> [CGFloat] {
            values.enumerated().map { index, value in
                CGFloat(value / Double(max(counts[index], 1)))
            }
        }
        return ScopeMeasurements(
            waveform: normalized(luma),
            red: normalized(red),
            green: normalized(green),
            blue: normalized(blue),
            chromaPoints: chromaPoints
        )
    }

    private static func accumulateScopeSample(
        x: Int,
        width: Int,
        luminance: Double,
        redValue: Double,
        greenValue: Double,
        blueValue: Double,
        cb: Double,
        cr: Double,
        sampleIndex: Int,
        luma: inout [Double],
        red: inout [Double],
        green: inout [Double],
        blue: inout [Double],
        counts: inout [Int],
        chromaPoints: inout [CGPoint]
    ) {
        let bin = min(x * luma.count / max(width, 1), luma.count - 1)
        luma[bin] += luminance
        red[bin] += redValue
        green[bin] += greenValue
        blue[bin] += blueValue
        counts[bin] += 1
        if chromaPoints.count < 128, sampleIndex.isMultiple(of: 11) {
            chromaPoints.append(CGPoint(x: cb, y: 1 - cr))
        }
    }

    private static func luminanceHistogram(_ pixelBuffer: CVPixelBuffer) -> [CGFloat] {
        let bins = 64
        var histogram = [Int](repeating: 0, count: bins)
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let plane = CVPixelBufferIsPlanar(pixelBuffer) ? 0 : -1
        let width = plane == 0 ? CVPixelBufferGetWidthOfPlane(pixelBuffer, 0) : CVPixelBufferGetWidth(pixelBuffer)
        let height = plane == 0 ? CVPixelBufferGetHeightOfPlane(pixelBuffer, 0) : CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = plane == 0
            ? CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
            : CVPixelBufferGetBytesPerRow(pixelBuffer)
        let baseAddress = plane == 0
            ? CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0)
            : CVPixelBufferGetBaseAddress(pixelBuffer)
        guard let baseAddress, width > 0, height > 0 else { return [] }
        let stepX = max(1, width / 96)
        let stepY = max(1, height / 96)
        let bytes = baseAddress.assumingMemoryBound(to: UInt8.self)
        for y in stride(from: 0, to: height, by: stepY) {
            let row = bytes.advanced(by: y * bytesPerRow)
            for x in stride(from: 0, to: width, by: stepX) {
                let luminance: UInt8
                if plane == 0 {
                    luminance = row[x]
                } else {
                    let pixel = row.advanced(by: x * 4)
                    luminance = UInt8((Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2])) / 3)
                }
                histogram[min(Int(luminance) * bins / 256, bins - 1)] += 1
            }
        }
        let maximum = max(histogram.max() ?? 1, 1)
        return histogram.map { CGFloat($0) / CGFloat(maximum) }
    }
}
