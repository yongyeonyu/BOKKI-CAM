@preconcurrency import AVFoundation
import AudioToolbox
import CameraContracts
import CameraPreviewKit
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CameraOrientationResolution
import enum CameraCore.MultiPhotoFocusPointMapper
import struct CameraCore.OverlayVectorDocument
import enum CameraCore.HorizonLockMode
import enum CameraCore.HorizonLockGeometry
import enum CameraCore.VideoFramingGeometry
import CameraUI
import CoreImage
import CoreVideo
import MetalKit
import SwiftUI
import UIKit
import Vision
import CameraQualityRender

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
    private var lastAnalysisUptime: TimeInterval = 0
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
        // HWPATH-H3: shared device and realtime context; the command queue stays per view.
        let device = CameraGPUResources.shared?.device
        metalView = MTKView(frame: frame, device: device)
        context = device.map { _ in CameraGPUResources.context(.realtime) }
        commandQueue = CameraGPUResources.shared?.makeCommandQueue(label: "CameraAnalysisOverlay")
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

    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        metalView.frame = AVMakeRect(aspectRatio: CGSize(width: visibleAspectRatio, height: 1), insideRect: bounds)
        metalView.setNeedsDisplay()
        metalView.clipsToBounds = true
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
        // SCOPES1030: the widgets redraw only ~8 times a second. Measuring and drawing every frame
        // starved the main thread, so dragging a widget lagged and left trails.
        let shouldMeasureAnalysis = (histogramEnabled || waveformEnabled || rgbParadeEnabled || vectorscopeEnabled)
            && acceptedFrameIndex.isMultiple(of: cadence.analysisSampleStride)
            && now - lastAnalysisUptime >= 0.125
        if shouldMeasureAnalysis { lastAnalysisUptime = now }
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
        // HWPATH-H2: measured synchronously in this callback from the frame itself (read-only lock,
        // ~12k sample points, no frame copy); only the small snapshot crosses to main.
        let analysis = shouldMeasureAnalysis ? AnalysisScopeMeasurer.measure(pixelBuffer, detail: AnalysisScopeStore.shared.detail) : nil
        guard analysis != nil || shouldScheduleDisplay else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            stateLock.lock()
            let isCurrentDriver = liveFrameGeneration == generation && sensorDriver === sourceDriver
            if isCurrentDriver, shouldScheduleDisplay {
                displayRequestPending = false
            }
            stateLock.unlock()
            guard isCurrentDriver else { return }
            if let analysis { AnalysisScopeStore.shared.snapshot = analysis }
            if shouldScheduleDisplay {
                metalView.setNeedsDisplay()
            }
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        view.setNeedsDisplay()
    }

    #if SHOTGUIDE_RECORDING_ACCEPTANCE
    private nonisolated(unsafe) static var lastZebLog = Date.distantPast
    /// ZEBFIT1030: devicectl console capture is unreliable here, so geometry goes to Documents/ZEBDBG.txt.
    static func zebLog(_ message: String) {
        guard Date().timeIntervalSince(lastZebLog) > 1 else { return }
        lastZebLog = Date()
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("ZEBDBG.txt")
        let line = "\(Date()) \(message)\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }
    #endif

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
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        if UserDefaults.standard.double(forKey: "ShotGuideDebugZebraThreshold") > 0 {
            Self.zebLog("enter zebra=\(zebraEnabled) raw=\(rawSource != nil) latestImage=\(latestImage != nil) epochMatch=\(frameOrientation?.orientationEpoch == sensorDriver?.orientationResolutionSnapshot?.orientationEpoch)")
        }
        #endif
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
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        if UserDefaults.standard.double(forKey: "ShotGuideDebugZebraThreshold") > 0 {
            Self.zebLog("view=\(view.bounds.size) frame=\(view.frame) parent=\(bounds.size) drawable=\(view.drawableSize) raw=\(rawSource.extent.size) oriented=\(source.extent.size) angle=\(angle) mirror=\(mirror) aspect=\(visibleAspectRatio) zebra=\(zebraEnabled)")
        }
        #endif
        var overlay = CIImage(color: .clear).cropped(to: source.extent)
        if zebraEnabled, let zebra = zebraImage(source) {
            overlay = zebra.composited(over: overlay)
        }
        if focusPeakingEnabled, let peaking = focusPeakingImage(source) {
            overlay = peaking.composited(over: overlay)
        }
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        if ProcessInfo.processInfo.arguments.contains("-ShotGuideDebugPeaking") {
            Self.zebLog("peaking enabled=\(focusPeakingEnabled) image=\(focusPeakingEnabled ? (focusPeakingImage(source) != nil) : false) source=\(source.extent.size) drawable=\(view.drawableSize)")
        }
        #endif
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
        var zebraThreshold = 0.86
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        // ZEBFIT1030: a devicectl check lowers the level so ordinary scenes produce stripes.
        let debugThreshold = UserDefaults.standard.double(forKey: "ShotGuideDebugZebraThreshold")
        if debugThreshold > 0 { zebraThreshold = debugThreshold }
        #endif
        threshold.setValue(zebraThreshold, forKey: "inputThreshold")
        guard let thresholdImage = threshold.outputImage?.cropped(to: source.extent) else { return nil }
        let mask = thresholdImage.applyingFilter("CIMaskToAlpha")
        // ZEBVIS1030: the frame is a full sensor raster that is scaled ~3x down to the screen, so
        // 5 px stripes became ~2 px and washed out. Size them at screen resolution, make them
        // diagonal, and alternate yellow with a dark stripe so they read on white lights too.
        let screenScale = min(1, 1_080 / max(min(source.extent.width, source.extent.height), 1))
        let center = CIVector(x: source.extent.midX, y: source.extent.midY)
        stripes.setValue(center, forKey: "inputCenter")
        stripes.setValue(CIColor(red: 1, green: 0.85, blue: 0, alpha: 0.7), forKey: "inputColor0")
        stripes.setValue(CIColor(red: 0, green: 0, blue: 0, alpha: 0.3), forKey: "inputColor1")
        stripes.setValue(3.5 / screenScale, forKey: "inputWidth")
        stripes.setValue(1, forKey: "inputSharpness")
        let diagonal = CGAffineTransform(translationX: source.extent.midX, y: source.extent.midY)
            .rotated(by: .pi / 4)
            .translatedBy(x: -source.extent.midX, y: -source.extent.midY)
        guard let stripeImage = stripes.outputImage?.transformed(by: diagonal).cropped(to: source.extent) else { return nil }
        blend.setValue(stripeImage, forKey: kCIInputImageKey)
        blend.setValue(CIImage(color: .clear).cropped(to: source.extent), forKey: kCIInputBackgroundImageKey)
        blend.setValue(mask, forKey: kCIInputMaskImageKey)
        return blend.outputImage?.cropped(to: source.extent)
    }

    private func focusPeakingImage(_ source: CIImage) -> CIImage? {
        guard let edges = CIFilter(name: "CIEdges"),
              let threshold = CIFilter(name: "CIColorThreshold"),
              let matrix = CIFilter(name: "CIColorMatrix") else { return nil }
        // FOCUSPK1030: the frame is a full sensor raster (3024 x 4032 on iPhone 18 Pro Max), where
        // neighbouring pixels differ by almost nothing, so no edge reached the threshold and the only
        // strong response was the image border (the jagged line along the bottom). Detect edges at
        // roughly screen resolution, clamp the border so it is not an edge, then scale the result back.
        let scale = min(1, 1_080 / max(min(source.extent.width, source.extent.height), 1))
        let working = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let workingExtent = working.extent
        let denoised = working.clampedToExtent().applyingFilter("CINoiseReduction", parameters: [
            "inputNoiseLevel": 0.02,
            "inputSharpness": 0.35
        ])
        edges.setValue(denoised, forKey: kCIInputImageKey)
        edges.setValue(3.0, forKey: kCIInputIntensityKey)
        guard let edgeImage = edges.outputImage?.cropped(to: workingExtent) else { return nil }
        threshold.setValue(edgeImage, forKey: kCIInputImageKey)
        threshold.setValue(0.22, forKey: "inputThreshold")
        guard let focusedEdges = threshold.outputImage?
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 1.5])
            .cropped(to: workingExtent) else { return nil }
        matrix.setValue(focusedEdges, forKey: kCIInputImageKey)
        matrix.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputRVector")
        matrix.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputGVector")
        matrix.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputBVector")
        matrix.setValue(CIVector(x: 1, y: 1, z: 1, w: 0), forKey: "inputAVector")
        matrix.setValue(CIVector(x: 1, y: 0.82, z: 0.08, w: 0), forKey: "inputBiasVector")
        return matrix.outputImage?
            .cropped(to: workingExtent)
            .transformed(by: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
            .cropped(to: source.extent)
    }
}

// MARK: - Analysis scopes (histogram, waveform, RGB parade, vectorscope)

/// SCOPES1030: the numbers behind the four analysis widgets, measured from the live frames.
struct AnalysisScopeSnapshot {
    var lumaBins: [Float] = []
    var redBins: [Float] = []
    var greenBins: [Float] = []
    var blueBins: [Float] = []
    /// Fraction of samples at or below 2% / at or above 98% luma.
    var clipLow: Float = 0
    var clipHigh: Float = 0
    var meanLuma: Float = 0
    var waveform: CGImage?
    var parade: [CGImage] = []
    var vectorscope: CGImage?
}

@Observable
final class AnalysisScopeStore: @unchecked Sendable {
    static let shared = AnalysisScopeStore()
    var snapshot: AnalysisScopeSnapshot?
    /// SCOPES1030: how finely the scopes are measured, 1...3. A widget the user enlarged asks for
    /// more samples, so a bigger widget shows more detail instead of the same pixels stretched.
    @ObservationIgnored nonisolated(unsafe) private(set) var detail = 1
    @ObservationIgnored private var scales: [AnalysisScopeKind: Double] = [:]
    func widgetScale(_ kind: AnalysisScopeKind, is scale: Double) {
        scales[kind] = scale
        let largest = scales.values.max() ?? 1
        detail = largest > 1.7 ? 3 : (largest > 1.15 ? 2 : 1)
    }
    func widgetRemoved(_ kind: AnalysisScopeKind) {
        scales[kind] = nil
        let largest = scales.values.max() ?? 1
        detail = largest > 1.7 ? 3 : (largest > 1.15 ? 2 : 1)
    }
}

enum AnalysisScopeMeasurer {
    static func measure(_ pixelBuffer: CVPixelBuffer, detail: Int = 1) -> AnalysisScopeSnapshot? {
        let detail = min(max(detail, 1), 3)
        let bins = 64 * min(detail, 2)
        let columns = 128 * detail
        let sampleRows = 96 * detail
        let levels = 64 * detail
        let vectorSize = 64 * detail
        // HWPATH-H2: reads the delivered buffer in place under a read-only lock; nothing is copied or retained.
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let isBiPlanar = CVPixelBufferIsPlanar(pixelBuffer) && CVPixelBufferGetPlaneCount(pixelBuffer) >= 2
        let width = isBiPlanar ? CVPixelBufferGetWidthOfPlane(pixelBuffer, 0) : CVPixelBufferGetWidth(pixelBuffer)
        let height = isBiPlanar ? CVPixelBufferGetHeightOfPlane(pixelBuffer, 0) : CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0 else { return nil }
        // HWPATH-H2: the sample columns are the same for every row, so resolve them once.
        let sampleXs = (0..<columns).map { min(width - 1, $0 * width / columns) }

        var hist = [[Int]](repeating: [Int](repeating: 0, count: bins), count: 4)
        var wave = [Int](repeating: 0, count: columns * levels)
        let paradeColumns = columns / 2
        var parade = [[Int]](repeating: [Int](repeating: 0, count: paradeColumns * levels), count: 3)
        var vector = [Int](repeating: 0, count: vectorSize * vectorSize)
        var total = 0, low = 0, high = 0
        var sum = 0.0

        func quantize(_ value: Double, _ count: Int) -> Int { min(max(Int(value * Double(count)), 0), count - 1) }
        func add(column: Int, y: Double, r: Double, g: Double, b: Double, cb: Double, cr: Double) {
            hist[0][quantize(y, bins)] += 1
            hist[1][quantize(r, bins)] += 1
            hist[2][quantize(g, bins)] += 1
            hist[3][quantize(b, bins)] += 1
            wave[column * levels + quantize(y, levels)] += 1
            let paradeColumn = column / 2
            parade[0][paradeColumn * levels + quantize(r, levels)] += 1
            parade[1][paradeColumn * levels + quantize(g, levels)] += 1
            parade[2][paradeColumn * levels + quantize(b, levels)] += 1
            vector[quantize(cb, vectorSize) * vectorSize + quantize(1 - cr, vectorSize)] += 1
            total += 1
            if y < 0.02 { low += 1 }
            if y > 0.98 { high += 1 }
            sum += y
        }

        if isBiPlanar,
           let yBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0),
           let cbcrBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1) {
            let yBytes = yBase.assumingMemoryBound(to: UInt8.self)
            let cbcrBytes = cbcrBase.assumingMemoryBound(to: UInt8.self)
            let yRowBytes = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
            let cbcrRowBytes = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1)
            for sy in 0..<sampleRows {
                let y = min(height - 1, sy * height / sampleRows)
                let yRow = yBytes.advanced(by: y * yRowBytes)
                let cbcrRow = cbcrBytes.advanced(by: min(y / 2, max(height / 2 - 1, 0)) * cbcrRowBytes)
                for sx in 0..<columns {
                    let x = sampleXs[sx]
                    let luma = Double(yRow[x]) / 255
                    let offset = min((x / 2) * 2, max(cbcrRowBytes - 2, 0))
                    let cbValue = Double(cbcrRow[offset]) / 255
                    let crValue = Double(cbcrRow[offset + 1]) / 255
                    let cb = cbValue - 0.5, cr = crValue - 0.5
                    add(column: sx, y: luma,
                        r: min(max(luma + 1.5748 * cr, 0), 1),
                        g: min(max(luma - 0.1873 * cb - 0.4681 * cr, 0), 1),
                        b: min(max(luma + 1.8556 * cb, 0), 1),
                        cb: cbValue, cr: crValue)
                }
            }
        } else if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
            let bytes = base.assumingMemoryBound(to: UInt8.self)
            let rowBytes = CVPixelBufferGetBytesPerRow(pixelBuffer)
            for sy in 0..<sampleRows {
                let y = min(height - 1, sy * height / sampleRows)
                let row = bytes.advanced(by: y * rowBytes)
                for sx in 0..<columns {
                    let x = sampleXs[sx]
                    let pixel = row.advanced(by: x * 4)
                    let b = Double(pixel[0]) / 255, g = Double(pixel[1]) / 255, r = Double(pixel[2]) / 255
                    let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    add(column: sx, y: luma, r: r, g: g, b: b,
                        cb: min(max(0.5 - 0.1146 * r - 0.3854 * g + 0.5 * b, 0), 1),
                        cr: min(max(0.5 + 0.5 * r - 0.4542 * g - 0.0458 * b, 0), 1))
                }
            }
        } else {
            return nil
        }
        guard total > 0 else { return nil }

        // Histograms: scale by the tallest interior bin so a spike at pure black/white
        // (clipping) does not flatten the rest of the curve; the clip markers report those.
        func normalized(_ counts: [Int]) -> [Float] {
            let interior = counts.dropFirst().dropLast().max() ?? 1
            let peak = Float(max(interior, 1)) * 1.15
            return counts.map { min(Float($0) / peak, 1) }
        }
        var snapshot = AnalysisScopeSnapshot()
        snapshot.lumaBins = normalized(hist[0])
        snapshot.redBins = normalized(hist[1])
        snapshot.greenBins = normalized(hist[2])
        snapshot.blueBins = normalized(hist[3])
        snapshot.clipLow = Float(low) / Float(total)
        snapshot.clipHigh = Float(high) / Float(total)
        snapshot.meanLuma = Float(sum / Double(total))
        snapshot.waveform = densityImage(wave, columns: columns, rows: levels, color: (0.55, 1, 0.65), flipRows: true)
        snapshot.parade = [
            densityImage(parade[0], columns: paradeColumns, rows: levels, color: (1, 0.3, 0.3), flipRows: true),
            densityImage(parade[1], columns: paradeColumns, rows: levels, color: (0.35, 1, 0.4), flipRows: true),
            densityImage(parade[2], columns: paradeColumns, rows: levels, color: (0.4, 0.55, 1), flipRows: true)
        ].compactMap { $0 }
        // The vectorscope index is x * size + yFromTop, so it is already column-major in image rows.
        snapshot.vectorscope = densityImage(vector, columns: vectorSize, rows: vectorSize,
                                            color: (0.6, 0.95, 1), flipRows: false)
        return snapshot
    }

    /// Turns a column-major count grid into a premultiplied RGBA image; brighter where denser.
    private static func densityImage(
        _ counts: [Int], columns: Int, rows: Int,
        color: (Double, Double, Double), flipRows: Bool
    ) -> CGImage? {
        let peak = Double(max(counts.max() ?? 1, 1))
        var pixels = [UInt8](repeating: 0, count: columns * rows * 4)
        for column in 0..<columns {
            for row in 0..<rows {
                let count = counts[column * rows + row]
                guard count > 0 else { continue }
                let intensity = min(1, pow(Double(count) / (peak * 0.4), 0.55))
                let imageRow = flipRows ? rows - 1 - row : row
                let offset = (imageRow * columns + column) * 4
                pixels[offset] = UInt8(color.0 * intensity * 255)
                pixels[offset + 1] = UInt8(color.1 * intensity * 255)
                pixels[offset + 2] = UInt8(color.2 * intensity * 255)
                pixels[offset + 3] = UInt8(intensity * 255)
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: columns * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }
}

enum AnalysisScopeKind: String, CaseIterable, Hashable {
    case histogram, waveform, parade, vectorscope

    var title: String {
        switch self {
        case .histogram: "HISTOGRAM"
        case .waveform: "WAVEFORM"
        case .parade: "RGB PARADE"
        case .vectorscope: "VECTORSCOPE"
        }
    }

    var baseSize: CGSize {
        switch self {
        case .histogram: CGSize(width: 176, height: 112)
        case .waveform, .parade: CGSize(width: 196, height: 124)
        case .vectorscope: CGSize(width: 148, height: 164)
        }
    }

    var defaultPosition: CGPoint {
        switch self {
        case .histogram: CGPoint(x: 0.26, y: 0.36)
        case .waveform: CGPoint(x: 0.72, y: 0.36)
        case .parade: CGPoint(x: 0.26, y: 0.52)
        case .vectorscope: CGPoint(x: 0.72, y: 0.54)
        }
    }
}

/// The enabled scope widgets. Each one drags and pinches on its own like the depth monitor, may
/// overlap the others, and the one touched last is drawn on top.
struct AnalysisScopeWidgets: View {
    let kinds: [AnalysisScopeKind]
    /// ROTWID1031: turns each widget with the device like the top-bar icons.
    var rotationDegrees: Double = 0
    /// Touch history, oldest first. The last entry is drawn on top; a single "front" value let the
    /// widget below it fall back to its list position and swap with the others.
    @State private var touchOrder: [AnalysisScopeKind] = []

    private func layer(for kind: AnalysisScopeKind) -> Double {
        Double(touchOrder.firstIndex(of: kind) ?? -1)
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                ForEach(kinds, id: \.self) { kind in
                    AnalysisScopeWidget(kind: kind, canvas: proxy.size, rotationDegrees: rotationDegrees) {
                        guard touchOrder.last != kind else { return }
                        touchOrder.removeAll { $0 == kind }
                        touchOrder.append(kind)
                    }
                    .zIndex(layer(for: kind))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}

private struct AnalysisScopeWidget: View {
    let kind: AnalysisScopeKind
    let canvas: CGSize
    let rotationDegrees: Double
    let onTouch: () -> Void
    @AppStorage private var normalizedX: Double
    @AppStorage private var normalizedY: Double
    @AppStorage private var scale: Double
    /// Live gesture state. Persisting every drag step wrote UserDefaults ~60 times a second, which
    /// re-evaluated every view that reads defaults; the value is committed once, when the touch ends.
    @GestureState private var dragTranslation: CGSize = .zero
    @GestureState private var pinch: CGFloat = 1

    init(kind: AnalysisScopeKind, canvas: CGSize, rotationDegrees: Double, onTouch: @escaping () -> Void) {
        self.kind = kind
        self.canvas = canvas
        self.rotationDegrees = rotationDegrees
        self.onTouch = onTouch
        _normalizedX = AppStorage(wrappedValue: Double(kind.defaultPosition.x), "camera.scope.\(kind.rawValue).x")
        _normalizedY = AppStorage(wrappedValue: Double(kind.defaultPosition.y), "camera.scope.\(kind.rawValue).y")
        _scale = AppStorage(wrappedValue: 1, "camera.scope.\(kind.rawValue).scale")
    }

    private var liveScale: Double { min(max(scale * Double(pinch), 0.6), 2.5) }

    /// WGSNAP1031: the dragged centre, pulled weakly onto the layout grid.
    private func snappedCenter(translation: CGSize, footprint: CGSize) -> CGPoint {
        let center = CGPoint(x: normalizedX * canvas.width + translation.width,
                             y: normalizedY * canvas.height + translation.height)
        guard translation != .zero else { return center }
        let frame = FloatingWidgetSnap.snapped(
            CGRect(x: center.x - footprint.width / 2, y: center.y - footprint.height / 2,
                   width: footprint.width, height: footprint.height),
            in: CGRect(origin: .zero, size: canvas))
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    var body: some View {
        let size = kind.baseSize
        let quarterTurn = Int(abs(rotationDegrees).rounded()) % 180 == 90
        let footprint = CGSize(width: (quarterTurn ? size.height : size.width) * liveScale,
                               height: (quarterTurn ? size.width : size.height) * liveScale)
        let center = snappedCenter(translation: dragTranslation, footprint: footprint)
        ScopeWidgetChrome(kind: kind)
            .frame(width: size.width, height: size.height)
            // Rasterised once per data update, so a drag only moves a finished layer.
            .drawingGroup()
            .scaleEffect(liveScale)
            .frame(width: size.width * liveScale, height: size.height * liveScale)
            .rotationEffect(.degrees(rotationDegrees))
            .frame(width: (quarterTurn ? size.height : size.width) * liveScale,
                   height: (quarterTurn ? size.width : size.height) * liveScale)
            .animation(.easeInOut(duration: 0.2), value: rotationDegrees)
            .contentShape(Rectangle())
            .gesture(
                // Global space: the view moves under the finger, so a local translation would
                // shrink as it follows and make the widget shudder.
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .updating($dragTranslation) { value, state, _ in state = value.translation }
                    .onChanged { _ in onTouch() }
                    .onEnded { value in
                        guard canvas.width > 0, canvas.height > 0 else { return }
                        let point = snappedCenter(translation: value.translation, footprint: footprint)
                        normalizedX = min(max(point.x / canvas.width, 0.05), 0.95)
                        normalizedY = min(max(point.y / canvas.height, 0.05), 0.95)
                    }
            )
            .simultaneousGesture(
                MagnificationGesture()
                    .updating($pinch) { value, state, _ in state = value }
                    .onChanged { _ in onTouch() }
                    .onEnded { value in scale = min(max(scale * Double(value), 0.6), 2.5) }
            )
            .onChange(of: liveScale, initial: true) { _, value in
                AnalysisScopeStore.shared.widgetScale(kind, is: value)
            }
            .onDisappear { AnalysisScopeStore.shared.widgetRemoved(kind) }
            .position(center)
            .accessibilityHint(Text("Drag to move. Pinch to resize."))
            .accessibilityIdentifier("shotguide.camera.scope.\(kind.rawValue)")
    }
}

private struct ScopeWidgetChrome: View {
    let kind: AnalysisScopeKind

    var body: some View {
        let snapshot = AnalysisScopeStore.shared.snapshot
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: BokkiRadius.sm)
                .fill(.black.opacity(0.66))
            RoundedRectangle(cornerRadius: BokkiRadius.sm)
                .stroke(.white.opacity(0.22), lineWidth: 1)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(kind.title).font(.system(size: 8, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                    Spacer(minLength: 4)
                    if kind == .histogram, let snapshot {
                        Text(String(format: "Avg %.0f%%", snapshot.meanLuma * 100))
                            .font(.system(size: 8).monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                    }
                }
                switch kind {
                case .histogram: HistogramScope(snapshot: snapshot)
                case .waveform: WaveformScope(image: snapshot?.waveform)
                case .parade: ParadeScope(images: snapshot?.parade ?? [])
                case .vectorscope: VectorscopeScope(image: snapshot?.vectorscope)
                }
            }
            .padding(6)
        }
    }
}

private struct HistogramScope: View {
    let snapshot: AnalysisScopeSnapshot?

    var body: some View {
        VStack(spacing: 2) {
            Canvas { context, size in
                let plot = CGRect(origin: .zero, size: size)
                for step in 0...4 {
                    var line = Path()
                    let x = plot.minX + plot.width * CGFloat(step) / 4
                    line.move(to: CGPoint(x: x, y: plot.minY)); line.addLine(to: CGPoint(x: x, y: plot.maxY))
                    context.stroke(line, with: .color(.white.opacity(step == 0 || step == 4 ? 0.3 : 0.14)), lineWidth: 0.5)
                }
                guard let snapshot, snapshot.lumaBins.count > 1 else { return }
                func curve(_ bins: [Float]) -> Path {
                    var path = Path()
                    for (index, value) in bins.enumerated() {
                        let point = CGPoint(
                            x: plot.minX + plot.width * CGFloat(index) / CGFloat(bins.count - 1),
                            y: plot.maxY - plot.height * CGFloat(value))
                        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    return path
                }
                var fill = curve(snapshot.lumaBins)
                fill.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY)); fill.addLine(to: CGPoint(x: plot.minX, y: plot.maxY))
                fill.closeSubpath()
                context.fill(fill, with: .color(.white.opacity(0.25)))
                context.stroke(curve(snapshot.lumaBins), with: .color(.white.opacity(0.85)), lineWidth: 1)
                context.blendMode = .plusLighter
                context.stroke(curve(snapshot.redBins), with: .color(Color(red: 1, green: 0.25, blue: 0.25).opacity(0.85)), lineWidth: 0.9)
                context.stroke(curve(snapshot.greenBins), with: .color(Color(red: 0.25, green: 1, blue: 0.35).opacity(0.85)), lineWidth: 0.9)
                context.stroke(curve(snapshot.blueBins), with: .color(Color(red: 0.35, green: 0.5, blue: 1).opacity(0.9)), lineWidth: 0.9)
                context.blendMode = .normal
                if snapshot.clipLow > 0.005 {
                    context.fill(Path(CGRect(x: plot.minX, y: plot.minY, width: 3, height: plot.height)), with: .color(.blue.opacity(0.9)))
                }
                if snapshot.clipHigh > 0.005 {
                    context.fill(Path(CGRect(x: plot.maxX - 3, y: plot.minY, width: 3, height: plot.height)), with: .color(.red.opacity(0.9)))
                }
            }
            HStack {
                Text(snapshot.map { String(format: "◀ %.1f%%", $0.clipLow * 100) } ?? "◀ –")
                Spacer()
                Text("0   64   128   192   255")
                Spacer()
                Text(snapshot.map { String(format: "%.1f%% ▶", $0.clipHigh * 100) } ?? "– ▶")
            }
            .font(.system(size: 7).monospacedDigit())
            .foregroundStyle(.white.opacity(0.6))
        }
    }
}

private struct ScopeGraticule: View {
    var labelsOnLeft = true
    var body: some View {
        Canvas { context, size in
            for (index, fraction) in [0.0, 0.25, 0.5, 0.75, 1.0].enumerated() {
                let y = size.height * (1 - CGFloat(fraction))
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y)); line.addLine(to: CGPoint(x: size.width, y: y))
                let edge = index == 0 || index == 4
                context.stroke(line, with: .color(.white.opacity(edge ? 0.38 : 0.16)),
                               style: StrokeStyle(lineWidth: 0.5, dash: edge ? [] : [2, 2]))
                context.draw(Text("\(Int(fraction * 100))").font(.system(size: 6)).foregroundColor(.white.opacity(0.55)),
                             at: CGPoint(x: 1, y: min(max(y, 4), size.height - 4)), anchor: .leading)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct WaveformScope: View {
    let image: CGImage?
    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
            if let image {
                Image(decorative: image, scale: 1).resizable().interpolation(.medium)
            }
            ScopeGraticule()
        }
    }
}

private struct ParadeScope: View {
    let images: [CGImage]
    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
            HStack(spacing: 0) {
                ForEach(Array(images.enumerated()), id: \.offset) { _, image in
                    Image(decorative: image, scale: 1).resizable().interpolation(.medium)
                }
            }
            ScopeGraticule()
            HStack {
                ForEach(Array(["R", "G", "B"].enumerated()), id: \.offset) { index, name in
                    Text(name).font(.system(size: 7, weight: .bold))
                        .foregroundStyle([Color.red, .green, .blue][index].opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 3)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

private struct VectorscopeScope: View {
    let image: CGImage?
    /// BT.709 chroma of the 100% colour bars, as (Cb, Cr) offsets from neutral.
    private static let targets: [(String, Double, Double, Color)] = [
        ("R", -0.1146, 0.5, .red), ("Mg", 0.3854, 0.4542, .pink), ("B", 0.5, -0.0458, .blue),
        ("Cy", 0.1146, -0.5, .cyan), ("G", -0.3854, -0.4542, .green), ("Yl", -0.5, 0.0458, .yellow)
    ]

    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.35))
            if let image {
                Image(decorative: image, scale: 1).resizable().interpolation(.medium)
                    .clipShape(Circle())
            }
            Canvas { context, size in
                let side = min(size.width, size.height)
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = side / 2
                for fraction in [0.25, 0.5, 0.75, 1.0] {
                    let ring = Path(ellipseIn: CGRect(x: center.x - radius * fraction, y: center.y - radius * fraction,
                                                      width: radius * 2 * fraction, height: radius * 2 * fraction))
                    context.stroke(ring, with: .color(.white.opacity(fraction == 1 ? 0.4 : 0.16)), lineWidth: 0.5)
                }
                var cross = Path()
                cross.move(to: CGPoint(x: center.x - radius, y: center.y)); cross.addLine(to: CGPoint(x: center.x + radius, y: center.y))
                cross.move(to: CGPoint(x: center.x, y: center.y - radius)); cross.addLine(to: CGPoint(x: center.x, y: center.y + radius))
                context.stroke(cross, with: .color(.white.opacity(0.16)), lineWidth: 0.5)
                // Skin-tone line: about 123 degrees counter-clockwise from the +Cb axis.
                var skin = Path()
                skin.move(to: center)
                skin.addLine(to: CGPoint(x: center.x + radius * CGFloat(cos(123 * Double.pi / 180)),
                                         y: center.y - radius * CGFloat(sin(123 * Double.pi / 180))))
                context.stroke(skin, with: .color(Color.orange.opacity(0.7)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 2]))
                for (name, cb, cr, color) in Self.targets {
                    let point = CGPoint(x: center.x + radius * CGFloat(cb) * 2, y: center.y - radius * CGFloat(cr) * 2)
                    context.stroke(Path(CGRect(x: point.x - 3.5, y: point.y - 3.5, width: 7, height: 7)),
                                   with: .color(color.opacity(0.9)), lineWidth: 0.8)
                    context.draw(Text(name).font(.system(size: 6, weight: .bold)).foregroundColor(color.opacity(0.9)),
                                 at: CGPoint(x: point.x + (point.x >= center.x ? -9 : 9),
                                             y: point.y + (point.y >= center.y ? -7 : 7)))
                }
            }
            .allowsHitTesting(false)
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
