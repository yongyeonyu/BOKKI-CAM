@preconcurrency import AVFoundation
import AudioToolbox
import AVFoundation
import CameraContracts
import CameraPreviewKit
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CameraOrientationResolution
import enum CameraCore.MultiPhotoFocusPointMapper
import struct CameraCore.OverlayVectorDocument
import struct CameraCore.LatestPendingAnalysisWork
import enum CameraCore.HorizonLockMode
import enum CameraCore.HorizonLockGeometry
import enum CameraCore.VideoFramingGeometry
import CameraMediaProcessing
import CameraUI
import CoreImage
import CoreVideo
import LUTKit
import MetalKit
import SwiftUI
import UIKit
import Vision
import CameraQualityRender

// RFC0131006: keep LUT/Metal frame consumption, rendering and teardown together.
/// Single-camera LUT preview. The custom renderer applies the controller's
/// source-to-display rotation before the LUT; the video-data connection owns
/// front-camera mirroring.
struct LUTCameraPreview: UIViewRepresentable {
    let sensorDriver: CameraSensorDriver
    let item: CameraLUTItem?
    let portraitLighting: PortraitLightingEffect
    let portraitLightingIntensity: Double
    let portraitMode: Bool
    let intensity: Double
    let adaptiveLook: Bool
    let usesVideoColorProfile: Bool
    let rotationAngle: CGFloat
    let usesHorizonLevelRotation: Bool
    let mirrored: Bool
    let backgroundOnly: Bool
    let regionalLUT: RegionLUTSnapshot?
    /// APRALL2801: non-nil enables software depth-of-field blur in the preview
    /// using the person/background mask; the value is the requested f-number.
    let softwareApertureFNumber: Double?
    let fillsBounds: Bool
    let coordinateConverter: CameraPreviewCoordinateConverter?
    let onRendererFailure: (() -> Void)?
    /// LIGHTVID1114: the Light effect a Video take would record, drawn on the viewfinder; nil draws none.
    let lightEffect: CameraLightEffect?
    /// Clockwise turn from the picture on screen to the take as it is watched.
    let lightTurnDegrees: Int

    init(
        sensorDriver: CameraSensorDriver,
        item: CameraLUTItem?,
        portraitLighting: PortraitLightingEffect = .natural,
        portraitLightingIntensity: Double = 1,
        portraitMode: Bool = false,
        intensity: Double,
        adaptiveLook: Bool = false,
        usesVideoColorProfile: Bool = true,
        rotationAngle: CGFloat,
        usesHorizonLevelRotation: Bool = true,
        mirrored: Bool,
        backgroundOnly: Bool = false,
        regionalLUT: RegionLUTSnapshot? = nil,
        softwareApertureFNumber: Double? = nil,
        fillsBounds: Bool = true,
        coordinateConverter: CameraPreviewCoordinateConverter? = nil,
        onRendererFailure: (() -> Void)? = nil,
        lightEffect: CameraLightEffect? = nil,
        lightTurnDegrees: Int = 0
    ) {
        self.lightEffect = lightEffect
        self.lightTurnDegrees = lightTurnDegrees
        self.sensorDriver = sensorDriver
        self.portraitLighting = portraitLighting
        self.portraitLightingIntensity = portraitLightingIntensity
        self.portraitMode = portraitMode
        self.item = item
        self.intensity = intensity
        self.adaptiveLook = adaptiveLook
        self.usesVideoColorProfile = usesVideoColorProfile
        self.rotationAngle = rotationAngle
        self.usesHorizonLevelRotation = usesHorizonLevelRotation
        self.mirrored = mirrored
        self.backgroundOnly = backgroundOnly
        self.regionalLUT = regionalLUT
        self.softwareApertureFNumber = softwareApertureFNumber
        self.fillsBounds = fillsBounds
        self.coordinateConverter = coordinateConverter
        self.onRendererFailure = onRendererFailure
    }

    func makeUIView(context: Context) -> LUTCameraPreviewView {
        let view = LUTCameraPreviewView(frame: .zero)
        apply(to: view)
        return view
    }

    func updateUIView(_ uiView: LUTCameraPreviewView, context: Context) {
        apply(to: uiView)
    }

    /// REVTOP1027: make and update push the same state, so they share one body.
    private func apply(to view: LUTCameraPreviewView) {
        view.configure(
            sensorDriver: sensorDriver,
            item: item,
            portraitLighting: portraitLighting,
            portraitLightingIntensity: portraitLightingIntensity,
            portraitMode: portraitMode,
            intensity: intensity,
            adaptiveLook: adaptiveLook,
            usesVideoColorProfile: usesVideoColorProfile,
            rotationAngle: rotationAngle,
            usesHorizonLevelRotation: usesHorizonLevelRotation,
            mirrored: mirrored,
            backgroundOnly: backgroundOnly,
            regionalLUT: regionalLUT,
            softwareApertureFNumber: softwareApertureFNumber,
            fillsBounds: fillsBounds,
            onRendererFailure: onRendererFailure
        )
        view.setLightEffect(lightEffect, turnDegrees: lightTurnDegrees)
        view.setCoordinateConverter(coordinateConverter)
        coordinateConverter?.attach(view)
    }

    static func dismantleUIView(_ uiView: LUTCameraPreviewView, coordinator: ()) {
        uiView.disconnect()
    }
}

final class LUTCameraPreviewView: UIView, MTKViewDelegate {
    /// REVTOP1027: every field is an immutable value (`CIImage` is immutable), so the frame
    /// can cross to the segmentation queue.
    private struct SegmentationFrame: @unchecked Sendable {
        let source: CIImage
        let timestamp: CMTime
        let sequence: UInt64
        let rotationAngle: CGFloat
        let mirrored: Bool
        let colorPlan: CameraPreviewDisplayColorPlan
        let inputUptime: TimeInterval
        let maximumAnalysisDimension: CGFloat
        let requiresPerson: Bool
        let requiresColorMask: Bool
        let requiresApertureMask: Bool
        let normalizedDepth: CVPixelBuffer?
    }

    private struct SegmentationSample {
        let frame: SegmentationFrame
        let backgroundMask: CIImage
        let apertureBackgroundMask: CIImage?
        let source: String
    }

    private var portraitLighting: PortraitLightingEffect = .natural
    private var portraitLightingIntensity: Double = 1
    private var portraitMode = false
    /// PORDEPTH1030: the latest depth plane with its orientation. It is reused until the next
    /// depth frame, so the depth blur no longer flips on and off with each segmentation sample.
    private let portraitDepthLock = NSLock()
    /// HWPATH-H6: this preview's person-segmentation requests, reused frame to frame.
    private let personSegmentation = CameraPersonSegmentationSession()
    private let faceRegionTracker = CameraFaceRegionTracker(interval: 0.15)   // LUTFACE1101
    private var portraitDepthCache: (buffer: CVPixelBuffer, rotation: CGFloat, mirrored: Bool, uptime: TimeInterval)?
    /// PORHEAT1030e: the last depth-blurred frame, reused on the frames skipped at a serious state.
    private var lastPortraitBlurred: CIImage?
    private var portraitBlurCounter = 0
    private var lastPortraitPreviewState: String?
    private let lightingStatusLabel = UILabel()
    /// The delivered colour profile and its resolved source colour space only
    /// change with the buffer format, so both are resolved once per format.
    /// Reading them costs three `CVBufferCopyAttachment` calls per frame.
    private struct CachedColorSetup {
        let width: Int
        let height: Int
        let pixelFormat: OSType
        let profile: CameraVideoColorProfile
        let sourceColorSpace: CGColorSpace?

        func matches(width: Int, height: Int, pixelFormat: OSType) -> Bool {
            self.width == width && self.height == height && self.pixelFormat == pixelFormat
        }
    }

    private var usesVideoColorProfile = true
    private var latestColorProfile = CameraVideoColorProfile.resolve(
        colorPrimaries: nil, transferFunction: nil, yCbCrMatrix: nil
    )
    private var cachedColorSetup: CachedColorSetup?
    private var latestDisplayColorPlan = CameraPreviewDisplayColorPlan(
        colorContract: .displayP3SDR,
        toneMapHDRInput: false,
        usesExtendedDynamicRangeContent: false
    )
    private var displaySupportsExtendedDynamicRangeContent = false
    private var displaysHDR = false
    private let hdrColorSpace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
    private let renderLock = NSLock()
    private let segmentationQueue = DispatchQueue(
        label: "com.taption.shotguide.cinematic-segmentation",
        qos: .userInitiated
    )
    private let metalView: MTKView
    private let context: CIContext?
    private let commandQueue: MTLCommandQueue?
    private weak var sensorDriver: CameraSensorDriver?
    private var liveFrameHandlerID: UUID?
    private var latestImage: CIImage?
    private var latestPixelBuffer: CVPixelBuffer?
    /// LITE1103: main thread only. The look for the viewfinder, one bake per look, intensity and sensor state.
    private struct ViewfinderLUTKey: Equatable {
        var look: String
        var intensity: Double
        var sensor: [Int]
        var drawable: CGSize
    }
    private var viewfinderGrader: (key: ViewfinderLUTKey, grader: LiveLUTMetalGrader)?
    /// SOKCHOVF1204: a two-table look's division at its working size, kept for a few frames (`viewfinderSplitDivision`).
    /// Only the render touches it, and one render runs at a time (`renderInFlight`).
    private var splitMask: (mask: CIImage, look: String, canvas: CGRect, drawnUptime: TimeInterval, uses: Int)?
    /// LIGHTVID1114: draws the Light effect over the finished viewfinder picture. Guarded by `renderLock`.
    private var lightRenderer: LiveLightTrailRenderer?
    private var lightRendererKey: (effect: CameraLightEffect, turn: Int)?
    /// CINEMA1122: the cinema techniques the viewfinder shows, drawn on the camera frame before the look so the
    /// picture matches the take (the take's renderer is a separate object). Touched on the frame queue only, except
    /// `cinemaStack`, which `renderLock` guards.
    private var cinemaStack: CameraCinemaStack?
    private var cinemaRenderer: LiveCinemaFrameRenderer?
    private var cinemaRendererKey: (stack: CameraCinemaStack, turn: Int)?
    private var cinemaPool: CVPixelBufferPool?
    private var cinemaPoolSignature = ""
    private let cinemaQueue = DispatchQueue(label: "shotguide.viewfinder.cinema", qos: .userInitiated)
    private let cinemaState = NSLock()
    private var cinemaBusy = false
    private var cinemaOutput: CVPixelBuffer?
    private var viewfinderGraderBuilding: ViewfinderLUTKey?
    private var viewfinderGraderBuiltUptime = 0.0
    private var latestOrientation: CameraOrientationResolution?
    private var item: CameraLUTItem?
    private var preparedCubeData: CameraPreparedLUTCube?
    private var intensity: Double = 1
    private var adaptiveLook = false
    private var rotationAngle: CGFloat = 0
    private var usesHorizonLevelRotation = true
    private var mirrored = false
    private var backgroundOnly = false
    private var regionalLUT: RegionLUTSnapshot?
    /// APRALL2801: requested f-number for the software depth-of-field preview,
    /// and whether it currently produces a visible blur.
    private var softwareApertureFNumber: Double?
    private var softwareApertureActive = false
    private var preparedPersonCubeData: CameraPreparedLUTCube?
    private var preparedBackgroundCubeData: CameraPreparedLUTCube?
    private var latestSegmentationSample: SegmentationSample?
    private var latestBackgroundMaskSource = "unavailable"
    private var latestValidDisplayImage: CIImage?
    private var segmentationWork = LatestPendingAnalysisWork<SegmentationFrame>()
    private var segmentationGeneration: UInt64 = 0
    private var liveFrameGeneration: UInt64 = 0
    private var fillsBounds = false
    private var displayRequestPending = false
    private var renderInFlight = false
    private var redrawAfterFlight = false
    private var reportedFirstFrame = false
    private var onRendererFailure: (() -> Void)?
    private weak var coordinateConverter: CameraPreviewCoordinateConverter?
    private var rendererFailureReported = false
    private var receivedFrameCount = 0
    private var acceptedFrameCount = 0
    private var submittedFrameCount = 0
    private var completedFrameCount = 0
    private var droppedFrameCount = 0
    private var drawableNilCount = 0
    private var commandBufferErrorCount = 0
    private var consecutiveRenderFailures = 0
    /// LOGFILM1122: lowers the viewfinder's glow and grain when the phone is hot or the viewfinder falls behind.
    private var effectGuard = PreviewEffectLoadGuard()
    private var effectGuardSeenDrops = 0
    private var firstRenderFailureUptime: TimeInterval?
    private var lastInputTimestamp: CMTime?
    private var lastInputUptime = ProcessInfo.processInfo.systemUptime
    private var nextEligibleInputUptime: TimeInterval?
    private var lastRenderCompletionUptime = ProcessInfo.processInfo.systemUptime
    private var latestImageUptime = ProcessInfo.processInfo.systemUptime
    private var inFlightInputUptime: TimeInterval?
    private var inFlightEncodeDurationMs: Double?
    private var lastInputToCompletionDurationMs: Double?
    private var lastGPUExecutionDurationMs: Double?
    private var lastEncodeDurationMs: Double?
    private var maximumInputToCompletionDurationMs = 0.0
    private var processingCadence = CameraPreviewProcessingCadence.resolve(
        thermalState: .nominal,
        lowPowerMode: false
    )
    /// Thermal state and low-power mode are polled at most twice a second
    /// instead of on every delivered frame and every draw. Reading them is a
    /// Darwin notification round trip, and the resolved cadence cannot change
    /// faster than the policy refresh anyway.
    private let cadenceLock = NSLock()
    private var cadenceResolvedUptime: TimeInterval = 0
    private var cachedResolvedCadence: CameraPreviewProcessingCadence?
    private static let cadenceRefreshInterval: TimeInterval = 0.5
    private var watchdogTimer: Timer?
    // OMNMX1015A: A suspended camera is not a stalled sensor.
    private var activityObservers: [NSObjectProtocol] = []
    private var previewSuspended = false
    private var lastHeartbeatUptime = ProcessInfo.processInfo.systemUptime
    private let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)
        ?? CGColorSpaceCreateDeviceRGB()

    override init(frame: CGRect) {
        // HWPATH-H3: shared device and realtime context; the command queue stays per view.
        let device = CameraGPUResources.shared?.device
        metalView = MTKView(frame: frame, device: device)
        context = device.map { _ in CameraGPUResources.context(.realtime) }
        commandQueue = CameraGPUResources.shared?.makeCommandQueue(label: "LUTCameraPreview")
        super.init(frame: frame)
        backgroundColor = .black
        metalView.backgroundColor = .black
        metalView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        metalView.framebufferOnly = false
        // Core Image already encodes Display P3; an sRGB target would encode it again.
        metalView.colorPixelFormat = .bgra8Unorm
        (metalView.layer as? CAMetalLayer)?.colorspace = colorSpace
        metalView.enableSetNeedsDisplay = true
        metalView.isPaused = true
        metalView.autoResizeDrawable = false
        metalView.delegate = self
        addSubview(metalView)
        for name in [UIApplication.willResignActiveNotification, UIApplication.didBecomeActiveNotification] {
            activityObservers.append(NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updatePreviewActivity(forceSuspended: name == UIApplication.willResignActiveNotification)
                }
            })
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updatePreviewActivity()
        let supportsEDR = (window?.windowScene?.screen.potentialEDRHeadroom ?? 1) > 1
        renderLock.lock()
        let changed = displaySupportsExtendedDynamicRangeContent != supportsEDR
        displaySupportsExtendedDynamicRangeContent = supportsEDR
        if changed {
            latestImage = nil
            latestPixelBuffer = nil
        }
        renderLock.unlock()
        if changed { metalView.setNeedsDisplay() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// LIGHTVID1114: the effect and the turn from the screen's picture to the take as watched.
    func setLightEffect(_ effect: CameraLightEffect?, turnDegrees: Int) {
        renderLock.lock()
        defer { renderLock.unlock() }
        cinemaStack = effect?.cinemaStack
        if let key = lightRendererKey, key.effect == effect, key.turn == turnDegrees { return }
        guard let effect else {
            lightRenderer = nil
            lightRendererKey = nil
            return
        }
        lightRenderer = LiveLightTrailRenderer(effect: effect, displayRotationDegrees: Double(turnDegrees))
        lightRendererKey = (effect, turnDegrees)
    }

    /// Encodes the Light effect over the picture already drawn on `target`, before it is presented.
    private func encodeLight(on target: MTLTexture, commandBuffer: MTLCommandBuffer) {
        renderLock.lock()
        let light = lightRenderer
        renderLock.unlock()
        _ = light?.encodeViewfinder(target: target, commandBuffer: commandBuffer)
    }

    func setCoordinateConverter(_ converter: CameraPreviewCoordinateConverter?) {
        coordinateConverter = converter
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        metalView.frame = bounds
        metalView.setNeedsDisplay()
    }

    func configure(
        sensorDriver: CameraSensorDriver,
        item: CameraLUTItem?,
        portraitLighting: PortraitLightingEffect = .natural,
        portraitLightingIntensity: Double = 1,
        portraitMode: Bool = false,
        intensity: Double,
        adaptiveLook: Bool = false,
        usesVideoColorProfile: Bool = true,
        rotationAngle: CGFloat = 0,
        usesHorizonLevelRotation: Bool = true,
        mirrored: Bool = false,
        backgroundOnly: Bool = false,
        regionalLUT: RegionLUTSnapshot? = nil,
        softwareApertureFNumber: Double? = nil,
        fillsBounds: Bool = false,
        onRendererFailure: (() -> Void)? = nil
    ) {
        if lightingStatusLabel.superview == nil {
            lightingStatusLabel.textColor = .white
            lightingStatusLabel.font = .preferredFont(forTextStyle: .caption1)
            lightingStatusLabel.backgroundColor = UIColor.black.withAlphaComponent(0.6)
            lightingStatusLabel.translatesAutoresizingMaskIntoConstraints = false
            lightingStatusLabel.accessibilityIdentifier = "shotguide.portrait.lighting.status"
            addSubview(lightingStatusLabel)
            NSLayoutConstraint.activate([lightingStatusLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
                lightingStatusLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)])
        }
        renderLock.lock()
        let driverChanged = self.sensorDriver !== sensorDriver
        let itemChanged = self.adaptiveLook != adaptiveLook || self.item?.id != item?.id || (item != nil && preparedCubeData == nil)
        let transformChanged = self.rotationAngle != rotationAngle
            || self.usesHorizonLevelRotation != usesHorizonLevelRotation
            || self.mirrored != mirrored
        let regionalChanged = self.regionalLUT != regionalLUT
        let lightingChanged = self.portraitLighting != portraitLighting
            || self.portraitLightingIntensity != portraitLightingIntensity
            || self.portraitMode != portraitMode
        let scopeChanged = self.backgroundOnly != backgroundOnly
        // APRALL2801: the software blur reuses the person/background mask, so it
        // must trigger segmentation just like the regional/background LUT paths.
        let newSoftwareApertureActive = softwareApertureFNumber
            .map { portraitMode ? $0.isFinite && $0 >= 1.4 && $0 < 16
                : SoftwareApertureRenderer.hasEffect(fNumber: $0) } ?? false
        let softwareApertureChanged = self.softwareApertureActive != newSoftwareApertureActive
            || self.softwareApertureFNumber != softwareApertureFNumber
        let maskRequirementChanged = scopeChanged
            || (self.regionalLUT?.hasEffect == true) != (regionalLUT?.hasEffect == true)
            || self.softwareApertureActive != newSoftwareApertureActive
            || (self.portraitLighting != .natural && self.portraitLightingIntensity > 0)
                != (portraitLighting != .natural && portraitLightingIntensity > 0)
            || self.portraitMode != portraitMode
        let clampedIntensity = min(max(intensity, 0), 1)
        let intensityChanged = self.intensity != clampedIntensity
        let fillChanged = self.fillsBounds != fillsBounds
        let colorProfileChanged = self.usesVideoColorProfile != usesVideoColorProfile
        self.usesVideoColorProfile = usesVideoColorProfile
        let visualConfigurationChanged = itemChanged
            || transformChanged
            || scopeChanged
            || regionalChanged
            || intensityChanged
            || fillChanged
            || colorProfileChanged
            || softwareApertureChanged
            || lightingChanged

        self.portraitLighting = portraitLighting
        self.portraitLightingIntensity = portraitLightingIntensity
        self.portraitMode = portraitMode
        self.item = item
        if itemChanged {
            preparedCubeData = item.flatMap { CameraLUTRenderer.prepareCubeData(for: $0) }
        }
        let cubeByteCount = preparedCubeData?.rgbaFloatData.count ?? 0
        self.intensity = clampedIntensity
        self.adaptiveLook = adaptiveLook
        self.rotationAngle = rotationAngle
        self.usesHorizonLevelRotation = usesHorizonLevelRotation
        self.mirrored = mirrored
        self.backgroundOnly = backgroundOnly
        self.regionalLUT = regionalLUT
        self.softwareApertureFNumber = softwareApertureFNumber
        self.softwareApertureActive = newSoftwareApertureActive
        if regionalChanged {
            preparedPersonCubeData = regionalLUT?.person.flatMap {
                CameraLUTRenderer.prepareCubeData(for: CameraLUTItem(cube: $0))
            }
            preparedBackgroundCubeData = regionalLUT?.background.flatMap {
                CameraLUTRenderer.prepareCubeData(for: CameraLUTItem(cube: $0))
            }
        }
        if maskRequirementChanged || transformChanged || driverChanged || colorProfileChanged {
            segmentationGeneration &+= 1
            latestSegmentationSample = nil
            segmentationWork.discardPending()
            latestBackgroundMaskSource = "unavailable"
            // RVWAP1015A: invalidation cannot release a still-running Vision worker.
            if transformChanged { latestValidDisplayImage = nil }
        }
        if colorProfileChanged {
            latestImage = nil
            latestPixelBuffer = nil
            latestValidDisplayImage = nil
            cachedColorSetup = nil
        }
        if driverChanged {
            liveFrameGeneration &+= 1
            latestImage = nil
            latestPixelBuffer = nil
            latestValidDisplayImage = nil
            cachedColorSetup = nil
            acceptedFrameCount = 0
            latestImageUptime = ProcessInfo.processInfo.systemUptime
            nextEligibleInputUptime = nil
        }
        self.fillsBounds = fillsBounds
        self.onRendererFailure = onRendererFailure
        if itemChanged {
            rendererFailureReported = false
            consecutiveRenderFailures = 0
            firstRenderFailureUptime = nil
            lastInputUptime = ProcessInfo.processInfo.systemUptime
            lastRenderCompletionUptime = ProcessInfo.processInfo.systemUptime
            lastInputToCompletionDurationMs = nil
            lastGPUExecutionDurationMs = nil
            lastEncodeDurationMs = nil
            maximumInputToCompletionDurationMs = 0
        }
        renderLock.unlock()
        if visualConfigurationChanged {
            CameraDiagnostics.shared.record("lut_preview_configuration_changed", fields: [
                "lut": item?.id ?? "none",
                "cube_bytes": String(cubeByteCount),
                "intensity": String(format: "%.3f", clampedIntensity),
                "renderer_rotation_angle": String(describing: rotationAngle),
                "renderer_mirrored": String(mirrored),
                "lut_scope": backgroundOnly ? "depth_background" : "full_frame",
                "fills_bounds": String(fillsBounds)
            ])
        }
        if driverChanged {
            removeLiveFrameHandler()
            renderLock.lock()
            self.sensorDriver = sensorDriver
            let generation = liveFrameGeneration
            reportedFirstFrame = false
            renderLock.unlock()
            let sourceDriver = sensorDriver
            // Latest source, pending segmentation, completed segmentation,
            // last valid display and the active GPU request can outlive history.
            let handlerID = sourceDriver.addLiveFrameHandler(retainedBufferAllowance: 5) { [weak self, weak sourceDriver] pixelBuffer, timestamp in
                guard let sourceDriver else { return }
                self?.receive(
                    pixelBuffer,
                    timestamp: timestamp,
                    from: sourceDriver,
                    generation: generation
                )
            }
            renderLock.lock()
            let registrationAccepted = liveFrameGeneration == generation && self.sensorDriver === sourceDriver
            if registrationAccepted { liveFrameHandlerID = handlerID }
            renderLock.unlock()
            if !registrationAccepted { sourceDriver.removeLiveFrameHandler(handlerID) }
        }
        startWatchdogIfNeeded()
        if visualConfigurationChanged || driverChanged {
            metalView.setNeedsDisplay()
        }
    }

    func disconnect() {
        coordinateConverter?.detach(self)
        coordinateConverter = nil
        watchdogTimer?.invalidate()
        watchdogTimer = nil
        renderLock.lock()
        liveFrameGeneration &+= 1
        renderLock.unlock()
        removeLiveFrameHandler()
        renderLock.lock()
        sensorDriver = nil
        segmentationGeneration &+= 1
        cachedColorSetup = nil
        latestImage = nil
        latestPixelBuffer = nil
        latestSegmentationSample = nil
        segmentationWork.discardPending()
        latestBackgroundMaskSource = "unavailable"
        // RVWAP1015A: keep the physical worker reserved through disconnect.
        acceptedFrameCount = 0
        nextEligibleInputUptime = nil
        preparedCubeData = nil
        displayRequestPending = false
        redrawAfterFlight = false
        onRendererFailure = nil
        renderLock.unlock()
    }

    deinit {
        watchdogTimer?.invalidate()
        activityObservers.forEach(NotificationCenter.default.removeObserver)
        removeLiveFrameHandler()
    }

    private func removeLiveFrameHandler() {
        renderLock.lock()
        let handlerID = liveFrameHandlerID
        let driver = sensorDriver
        liveFrameHandlerID = nil
        renderLock.unlock()
        guard let handlerID else { return }
        driver?.removeLiveFrameHandler(handlerID)
    }

    func captureDevicePoint(fromLayerPoint point: CGPoint) -> CGPoint? {
        renderLock.lock()
        let source = latestImage
        let orientation = latestOrientation
        let driver = sensorDriver
        let fallbackRotation = rotationAngle
        let fallbackMirrored = mirrored
        let fillsBounds = fillsBounds
        let viewBounds = metalView.bounds
        let drawableSize = metalView.drawableSize
        renderLock.unlock()

        guard let source,
              viewBounds.width > 0,
              viewBounds.height > 0 else { return nil }
        let localPoint = metalView.convert(point, from: self)
        guard viewBounds.contains(localPoint) else { return nil }

        // Keep this inverse in lockstep with draw(in:): the LUT is applied
        // after orientation, then the oriented image is scaled and centered
        // into the drawable using aspect fill or aspect fit.
        let rotation = orientation.map { CGFloat($0.previewRotationDegrees) } ?? fallbackRotation
        let mirrored = orientation?.mirror ?? fallbackMirrored
        let oriented = Self.orientedImage(
            source,
            rotationAngle: rotation,
            mirrored: mirrored
        )
        let destinationSize = CGSize(
            width: drawableSize.width > 0 ? drawableSize.width : viewBounds.width,
            height: drawableSize.height > 0 ? drawableSize.height : viewBounds.height
        )
        let sourceExtent = oriented.extent
        let scaleX = destinationSize.width / max(sourceExtent.width, 1)
        let scaleY = destinationSize.height / max(sourceExtent.height, 1)
        let scale = fillsBounds ? max(scaleX, scaleY) : min(scaleX, scaleY)
        let scaledSize = CGSize(
            width: sourceExtent.width * scale,
            height: sourceExtent.height * scale
        )
        let imageRect = CGRect(
            x: (destinationSize.width - scaledSize.width) / 2,
            y: (destinationSize.height - scaledSize.height) / 2,
            width: scaledSize.width,
            height: scaledSize.height
        )
        let drawablePoint = CGPoint(
            x: localPoint.x / viewBounds.width * destinationSize.width,
            y: localPoint.y / viewBounds.height * destinationSize.height
        )
        guard fillsBounds || imageRect.contains(drawablePoint) else { return nil }
        let displayPoint = CGPoint(
            x: (drawablePoint.x - imageRect.minX) / max(imageRect.width, 1),
            y: (drawablePoint.y - imageRect.minY) / max(imageRect.height, 1)
        )
        return CameraSensorDriver.deviceFocusPoint(
            fromDisplayPoint: displayPoint,
            renderedOrientation: orientation,
            targetOrientation: driver?.previewOrientationTargetSnapshot,
            fallbackRotation: fallbackRotation,
            fallbackMirrored: fallbackMirrored
        )
    }

    /// CINEMA1122: the frame with the cinema techniques drawn, or the frame itself when none is on. The draw runs on its
    /// own queue so the camera callback (which also writes the take's frames) is never held up by it: one frame is drawn
    /// at a time, the viewfinder shows the latest finished one (a few frames behind), and a frame that arrives while one
    /// is being drawn is shown as it came. A first version drew inline and pushed the take past 33 ms a frame.
    private func cinemaFrame(_ source: CVPixelBuffer, from sourceDriver: CameraSensorDriver) -> CVPixelBuffer {
        renderLock.lock()
        let stack = cinemaStack
        renderLock.unlock()
        guard let stack, !stack.isEmpty else {
            cinemaState.lock()
            cinemaOutput = nil
            cinemaState.unlock()
            return source
        }
        let turn = Int(((sourceDriver.orientationResolutionSnapshot?.previewRotationDegrees ?? 0)
            .truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360))
        cinemaState.lock()
        let ready = cinemaOutput.flatMap {
            CVPixelBufferGetWidth($0) == CVPixelBufferGetWidth(source) && CVPixelBufferGetHeight($0) == CVPixelBufferGetHeight(source)
                && CVPixelBufferGetPixelFormatType($0) == CVPixelBufferGetPixelFormatType(source) ? $0 : nil
        }
        let start = !cinemaBusy
        if start { cinemaBusy = true }
        cinemaState.unlock()
        if start {
            cinemaQueue.async { [weak self] in
                guard let self else { return }
                let drawn = self.drawCinema(source, stack: stack, turn: turn)
                self.cinemaState.lock()
                self.cinemaOutput = drawn
                self.cinemaBusy = false
                self.cinemaState.unlock()
            }
        }
        return ready ?? source
    }

    /// On `cinemaQueue` only.
    private func drawCinema(_ source: CVPixelBuffer, stack: CameraCinemaStack, turn: Int) -> CVPixelBuffer? {
        if cinemaRendererKey?.stack != stack || cinemaRendererKey?.turn != turn {
            let override = Self.effectGuardThermalOverride
            cinemaRenderer = LiveCinemaFrameRenderer(
                stack: stack, displayRotationDegrees: Double(turn),
                thermalState: { override ?? ProcessInfo.processInfo.thermalState })
            cinemaRendererKey = (stack, turn)
        }
        guard let renderer = cinemaRenderer else { return nil }
        let width = CVPixelBufferGetWidth(source), height = CVPixelBufferGetHeight(source)
        let format = CVPixelBufferGetPixelFormatType(source)
        let signature = "\(width)x\(height):\(format)"
        if cinemaPoolSignature != signature {
            var created: CVPixelBufferPool?
            CVPixelBufferPoolCreate(kCFAllocatorDefault, [kCVPixelBufferPoolMinimumBufferCountKey as String: 3] as CFDictionary,
                [kCVPixelBufferPixelFormatTypeKey as String: format, kCVPixelBufferWidthKey as String: width,
                 kCVPixelBufferHeightKey as String: height, kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary,
                &created)
            cinemaPool = created
            cinemaPoolSignature = signature
        }
        var destination: CVPixelBuffer?
        guard let cinemaPool,
              CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(
                kCFAllocatorDefault, cinemaPool, [kCVPixelBufferPoolAllocationThresholdKey: 6] as CFDictionary, &destination)
                == kCVReturnSuccess, let destination else { return nil }
        CVBufferPropagateAttachments(source, destination)
        return renderer.render(source: source, destination: destination) ? destination : nil
    }

    private func receive(
        _ capturedBuffer: CVPixelBuffer,
        timestamp: CMTime,
        from sourceDriver: CameraSensorDriver,
        generation: UInt64
    ) {
        let pixelBuffer = cinemaFrame(capturedBuffer, from: sourceDriver)
        let now = ProcessInfo.processInfo.systemUptime
        let cadence = resolvedCadence(at: now)
        renderLock.lock()
        guard !previewSuspended, liveFrameGeneration == generation, sensorDriver === sourceDriver else {
            renderLock.unlock()
            return
        }
        receivedFrameCount += 1
        lastInputTimestamp = timestamp
        lastInputUptime = now
        if processingCadence != cadence {
            processingCadence = cadence
            nextEligibleInputUptime = nil
        }
        guard cadence.acceptsFrame(
            at: now,
            nextEligibleUptime: &nextEligibleInputUptime
        ) else {
            droppedFrameCount += 1
            renderLock.unlock()
            recordHeartbeatIfNeeded()
            return
        }
        acceptedFrameCount += 1
        let frameOrientation = sourceDriver.orientationResolutionSnapshot
        if latestOrientation?.orientationEpoch != frameOrientation?.orientationEpoch {
            segmentationGeneration &+= 1
            latestSegmentationSample = nil
            segmentationWork.discardPending()
            // RVWAP1015A: invalidation cannot release a still-running Vision worker.
        }
        latestOrientation = frameOrientation
        let colorSetup = resolvedColorSetup(for: pixelBuffer)
        latestColorProfile = colorSetup.profile
        let colorPlan = CameraPreviewDisplayColorPlan.resolve(
            profile: colorSetup.profile,
            usesVideoColorProfile: usesVideoColorProfile,
            supportsExtendedDynamicRangeContent: displaySupportsExtendedDynamicRangeContent
        )
        latestDisplayColorPlan = colorPlan
        let previewImage = CameraPreviewDisplayColorPlan.previewImage(
            from: pixelBuffer,
            sourceColorSpace: colorSetup.sourceColorSpace,
            toneMapHDRInput: colorPlan.toneMapHDRInput
        )
        latestImage = previewImage
        latestPixelBuffer = pixelBuffer
        latestImageUptime = now
        let requiresRegionalMask = regionalLUT?.hasEffect == true
        let requiresMask = backgroundOnly || requiresRegionalMask || softwareApertureActive
            || (portraitLighting != .natural && portraitLightingIntensity > 0)
        let segmentationFrame = SegmentationFrame(
            source: previewImage,
            timestamp: timestamp,
            sequence: UInt64(acceptedFrameCount),
            rotationAngle: frameOrientation.map { CGFloat($0.previewRotationDegrees) } ?? rotationAngle,
            mirrored: frameOrientation?.mirror ?? mirrored,
            colorPlan: colorPlan,
            inputUptime: now,
            maximumAnalysisDimension: cadence.maximumSegmentationDimension,
            requiresPerson: portraitMode,
            requiresColorMask: backgroundOnly || requiresRegionalMask || portraitMode,
            requiresApertureMask: softwareApertureActive && !portraitMode,
            // OFFBLUR1030: Portrait needs the depth plane for Apple's depth blur as well.
            normalizedDepth: requiresMask
                ? sourceDriver.currentDepthFrame(matching: timestamp)?.pixelBuffer : nil
        )
        if portraitMode, let depth = segmentationFrame.normalizedDepth {
            portraitDepthLock.lock()
            portraitDepthCache = (depth, segmentationFrame.rotationAngle, segmentationFrame.mirrored, now)
            portraitDepthLock.unlock()
        }
        let segmentationGeneration = self.segmentationGeneration
        var segmentationFrameToSchedule: SegmentationFrame?
        var changedMaskSource: String?
        if requiresMask {
            // PORMAT1003: a normalized depth plane (including invalid zero
            // samples) is not a person silhouette. Portrait uses semantic Vision
            // masks; generic LUT/aperture previews keep their existing depth path.
            // PHAPQ01010: aperture mask validation renders pixels only on the segmentation worker.
            if !segmentationFrame.requiresApertureMask, let depth = segmentationFrame.normalizedDepth,
               let sample = Self.depthSegmentationSample(
                   frame: segmentationFrame,
                   normalizedDepth: depth
               ) {
                if (latestSegmentationSample?.frame.sequence ?? 0) <= sample.frame.sequence {
                    if latestBackgroundMaskSource != sample.source {
                        changedMaskSource = sample.source
                    }
                    latestSegmentationSample = sample
                    latestBackgroundMaskSource = sample.source
                    segmentationWork.discardPending()
                }
            } else if cadence.samplesSegmentation(frameIndex: acceptedFrameCount),
                      !portraitMode || (acceptedFrameCount % Self.portraitSegmentationStride == 1
                                        && !PortraitBench.effectsOff) {
                // PORHEAT1030b: in Portrait the person mask is re-run every few frames and reused
                // in between (the latest sample stays fresh for 0.75 s), which cuts the per-frame
                // Vision work that kept the phone hot.
                segmentationFrameToSchedule = segmentationWork.offer(segmentationFrame)
            }
        }
        let requestsDisplay: Bool
        if renderInFlight {
            droppedFrameCount += 1
            redrawAfterFlight = true
            requestsDisplay = false
        } else if displayRequestPending {
            droppedFrameCount += 1
            requestsDisplay = false
        } else {
            displayRequestPending = true
            requestsDisplay = true
        }
        renderLock.unlock()
        if let changedMaskSource {
            CameraDiagnostics.shared.record("lut_preview_background_mask_source", fields: [
                "source": changedMaskSource
            ])
        }
        scheduleSegmentation(frame: segmentationFrameToSchedule, generation: segmentationGeneration)
        recordHeartbeatIfNeeded()
        guard requestsDisplay else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.renderLock.lock()
            self.displayRequestPending = false
            self.renderLock.unlock()
            self.metalView.setNeedsDisplay()
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        view.setNeedsDisplay()
    }

    func draw(in view: MTKView) {
        renderLock.lock()
        guard !previewSuspended else {
            renderLock.unlock()
            return
        }
        guard !renderInFlight else {
            redrawAfterFlight = true
            renderLock.unlock()
            return
        }
        renderInFlight = true
        let item = item
        let preparedCubeData = preparedCubeData
        let regionalLUT = regionalLUT
        let preparedPersonCubeData = preparedPersonCubeData
        let preparedBackgroundCubeData = preparedBackgroundCubeData
        let intensity = intensity
        let adaptiveLook = adaptiveLook
        let adaptiveVideo = usesVideoColorProfile
        let fillsBounds = fillsBounds
        let backgroundOnly = backgroundOnly
        let softwareApertureActive = softwareApertureActive
        let softwareApertureFNumber = softwareApertureFNumber
        let portraitMode = portraitMode
        let portraitLighting = portraitLighting
        let portraitLightingIntensity = portraitLightingIntensity
        let requiresMask = backgroundOnly || regionalLUT?.hasEffect == true || softwareApertureActive
            || (portraitLighting != .natural && portraitLightingIntensity > 0)
        let segmentationSample = requiresMask ? latestSegmentationSample.flatMap {
            ProcessInfo.processInfo.systemUptime - $0.frame.inputUptime <= 0.75 ? $0 : nil
        } : nil
        let source = segmentationSample?.frame.source ?? latestImage
        let rotationAngle = segmentationSample?.frame.rotationAngle
            ?? latestOrientation.map { CGFloat($0.previewRotationDegrees) }
            ?? self.rotationAngle
        let mirrored = segmentationSample?.frame.mirrored ?? latestOrientation?.mirror ?? self.mirrored
        let backgroundMask = segmentationSample?.backgroundMask
        let apertureBackgroundMask = segmentationSample?.apertureBackgroundMask
        let previousValidDisplayImage = latestValidDisplayImage
        let sourceInputUptime = segmentationSample?.frame.inputUptime ?? latestImageUptime
        let renderStartedUptime = ProcessInfo.processInfo.systemUptime
        let colorPlan = segmentationSample?.frame.colorPlan ?? latestDisplayColorPlan
        let colorContract = colorPlan.colorContract
        inFlightInputUptime = sourceInputUptime
        renderLock.unlock()
        // ICLOG27001: session/orientation transitions can request a draw before
        // the first source arrives. Do not acquire a drawable or GPU command
        // buffer for an empty frame; retain the existing stall recovery budget.
        guard let source else {
            noteRenderFailure(reason: "source_pending", missingResources: "source")
            finishRender(commandBuffer: nil)
            return
        }
        let isHDR = colorPlan.usesExtendedDynamicRangeContent
        let renderColorSpace = CameraPreviewDisplayColorPlan.renderColorSpace(
            for: colorPlan,
            displayColorSpace: colorSpace,
            hdrColorSpace: hdrColorSpace
        )
        let metalLayer = view.layer as? CAMetalLayer
        if displaysHDR != isHDR || metalLayer?.colorspace?.name != renderColorSpace.name {
            displaysHDR = isHDR
            view.colorPixelFormat = isHDR ? .rgba16Float : .bgra8Unorm
            metalLayer?.colorspace = renderColorSpace
            metalLayer?.wantsExtendedDynamicRangeContent = isHDR
        }
        let cadence = resolvedCadence(at: ProcessInfo.processInfo.systemUptime)
        let drawableSize = cadence.drawableSize(bounds: view.bounds.size, scale: view.contentScaleFactor)
        if view.drawableSize != drawableSize { view.drawableSize = drawableSize }
        let drawable = view.currentDrawable
        let commandBuffer = commandQueue?.makeCommandBuffer()
        guard let context,
              let commandBuffer,
              let drawable,
              view.drawableSize.width > 0,
              view.drawableSize.height > 0 else {
            let missing = [
                context == nil ? "ci_context" : nil,
                commandBuffer == nil ? "command_buffer" : nil,
                drawable == nil ? "drawable" : nil,
                view.drawableSize.width <= 0 || view.drawableSize.height <= 0 ? "drawable_size" : nil
            ].compactMap { $0 }.joined(separator: ",")
            noteRenderFailure(
                reason: drawable == nil ? "drawable_nil" : "render_resources_unavailable",
                missingResources: missing
            )
            finishRender(commandBuffer: nil)
            return
        }
        // FIRSTGAP1209: the kept Sokcho mask still holds the camera frame it came from; drop it once another
        // look (or none) is drawn, since the fast path below never reaches `viewfinderSplitDivision`.
        if splitMask != nil, !(item.map { CameraLUTSplit.isSplit($0.id) } ?? false) { splitMask = nil }
        if !requiresMask, !portraitMode, regionalLUT == nil, !isHDR, !colorPlan.toneMapHDRInput,
           !adaptiveLook, let item, drawViewfinderLUT(item: item, intensity: intensity, rotationAngle: rotationAngle, mirrored: mirrored,
                                       fillsBounds: fillsBounds, drawable: drawable, commandBuffer: commandBuffer,
                                       inputUptime: sourceInputUptime, startedUptime: renderStartedUptime) {
            return
        }
        var oriented = Self.orientedImage(source, rotationAngle: rotationAngle, mirrored: mirrored)
        if !portraitMode, portraitLighting != .natural, portraitLightingIntensity > 0 {
            if let backgroundMask {
                let result = PortraitLightingRenderer.render(image: oriented, effect: portraitLighting,
                    intensity: portraitLightingIntensity, personMask: backgroundMask.applyingFilter("CIColorInvert"))
                oriented = result.image
                lightingStatusLabel.text = result.status.unavailableReason == nil ? nil : "Portrait lighting unavailable"
            } else { lightingStatusLabel.text = "Portrait lighting: person not detected" }
        } else { lightingStatusLabel.text = nil }

        let preparingDisplayImage = Self.displayImageWhilePreparing(
            previousValidDisplayImage: previousValidDisplayImage,
            extent: oriented.extent
        )
        var preparingLUT = false
        var filtered: CIImage
        if let regionalLUT {
            if regionalLUT.hasEffect {
                if let backgroundMask,
                   let regionalImage = CameraRegionalLUTRenderer.render(
                        source: oriented,
                        snapshot: regionalLUT,
                        personMask: CameraMaskCompositor.normalizedMask(
                            backgroundMask,
                            to: oriented.extent
                        ).applyingFilter("CIColorInvert"),
                        colorContract: colorContract,
                        preparedPersonCubeData: preparedPersonCubeData,
                        preparedBackgroundCubeData: preparedBackgroundCubeData
                   ) {
                    filtered = regionalImage
                } else {
                    preparingLUT = true
                    filtered = preparingDisplayImage
                }
            } else {
                filtered = oriented
            }
        } else if let item {
            // LITE1103: the look renders at the size on screen, not at the sensor's 12 MP. Finishes scale with
            // the canvas; styles work on neighbouring pixels and keep the size their saved file has.
            if !requiresMask, !portraitMode, CameraLUTFinish.finish(forIdentifier: item.id)?.stylize == nil {
                let fit = view.drawableSize
                let scaleX = fit.width / max(oriented.extent.width, 1)
                let scaleY = fit.height / max(oriented.extent.height, 1)
                let shrink = fillsBounds ? max(scaleX, scaleY) : min(scaleX, scaleY)
                if shrink < 0.98 { oriented = oriented.transformed(by: CGAffineTransform(scaleX: shrink, y: shrink)) }
            }
            // LUTFACE1101: faces come from a background detector a few times a second.
            let faces = !CameraFaceGuardEnabled.for(item) ? []
                : CameraFaceGuardEnabled.measuredFaces.isEmpty ? faceRegionTracker.latestFaces(updatingWith: oriented)
                : CameraFaceGuardEnabled.measuredFaces
            if let lutImage = CameraLUTRenderer.filteredImage(
                oriented,
                item: item,
                intensity: intensity,
                colorContract: colorContract,
                preparedCubeData: preparedCubeData,
                faces: faces,
                faceColors: faces.isEmpty ? nil : faceRegionTracker.latestColors,
                sensor: CameraLUTSensorState.shared.current,   // SENSLUT1101: live gain and white balance
                recipeTable: .whenReady,   // LITE1103
                division: backgroundOnly ? .off   // LUTSOKCHO1130: the background mask divides it
                    : viewfinderSplitDivision(for: oriented, item: item, uptime: sourceInputUptime),
                adaptiveLook: adaptiveLook, adaptiveVideo: adaptiveVideo
            ) {
                if backgroundOnly {
                    if let backgroundMask,
                       let blended = CameraMaskCompositor.blendedImage(
                            source: oriented,
                            filtered: lutImage,
                            backgroundMask: backgroundMask
                       ) {
                        filtered = blended
                    } else {
                        preparingLUT = true
                        filtered = preparingDisplayImage
                    }
                } else {
                    filtered = lutImage
                }
            } else {
                preparingLUT = true
                filtered = preparingDisplayImage
            }
        } else {
            filtered = oriented
        }
        // APRALL2801: software depth-of-field. Blur the background region of the
        // already-graded image using the same segmentation mask the LUT paths
        // use. Skipped while the LUT mask is still preparing so the blur never
        // runs against a placeholder frame.
        if portraitMode {
            let state: String
            var portraitEffectsMask: CIImage?
            // PORHEAT1030e: at a serious thermal state the depth blur runs on every other frame and
            // the previous result is reused in between, so the preview keeps going with the blur on.
            // ADJ1030: the live preview no longer blurs. It outlines the recognised person; the depth of
            // field is applied to the captured still (adjustable right after the shot).
            if PortraitBench.effectsOff {
                state = "bench_effects_off"
                lightingStatusLabel.text = nil
            } else if !preparingLUT, let backgroundMask, requiresMask {
                let drawable = view.drawableSize
                let fill = max(drawable.width / max(filtered.extent.width, 1),
                               drawable.height / max(filtered.extent.height, 1))
                var outlineSource = backgroundMask
                if drawable.width > 0, drawable.height > 0, fill < 0.98 {
                    let shrink = CGAffineTransform(scaleX: fill, y: fill)
                    filtered = filtered.transformed(by: shrink)
                    outlineSource = backgroundMask.transformed(by: shrink)
                }
                // Morphological gradient of the person matte = a thin band along its edge.
                let radius = max(1.5, filtered.extent.width / 320)
                let band = outlineSource
                    .applyingFilter("CIMorphologyGradient", parameters: [kCIInputRadiusKey: radius])
                    .cropped(to: filtered.extent)
                let line = CIImage(color: CIColor(red: 1, green: 0.85, blue: 0.2)).cropped(to: filtered.extent)
                filtered = line.applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputBackgroundImageKey: filtered,
                    kCIInputMaskImageKey: band
                ]).cropped(to: filtered.extent)
                state = "subject_outline"
                lightingStatusLabel.text = String(localized: "Portrait · subject outlined")
            } else if requiresMask {
                state = "subject_pending"
                lightingStatusLabel.text = String(localized: "Portrait · finding subject")
            } else {
                state = "effects_off"
                lightingStatusLabel.text = nil
            }
            PortraitBenchRecorder.shared.noteState(state)
            if lastPortraitPreviewState != state {
                lastPortraitPreviewState = state
                CameraDiagnostics.shared.record("portrait_preview_effects_state", fields: [
                    "state": state, "mask": segmentationSample?.source ?? "unavailable",
                    "aperture": softwareApertureFNumber.map { String(format: "f/%.1f", $0) } ?? "off",
                    "lighting": portraitLighting.rawValue,
                    "effects_extent": "\(Int(filtered.extent.width))x\(Int(filtered.extent.height))"
                ])
            }
        } else if !preparingLUT, softwareApertureActive, let fNumber = softwareApertureFNumber,
                  let apertureBackgroundMask,
                  let blurred = SoftwareApertureRenderer.blurredBackground(
                      source: filtered, backgroundMask: apertureBackgroundMask, fNumber: fNumber
                  ) {
            filtered = blurred
        }
        // PHAPQ01010: keep color-region masks independent of the aperture subject mask.
        if !portraitMode && softwareApertureActive && !preparingLUT {
            lightingStatusLabel.text = apertureBackgroundMask == nil
                ? String(localized: "SW · finding subject") : nil
        }
        if preparingLUT {
            lightingStatusLabel.text = "LUT mask: preparing"
        } else {
            renderLock.lock()
            latestValidDisplayImage = filtered
            renderLock.unlock()
        }
        let destination = CGRect(origin: .zero, size: view.drawableSize)
        let scaleX = destination.width / max(filtered.extent.width, 1)
        let scaleY = destination.height / max(filtered.extent.height, 1)
        let scale = fillsBounds ? max(scaleX, scaleY) : min(scaleX, scaleY)
        let scaled = filtered.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let translated = scaled.transformed(by: CGAffineTransform(
            translationX: destination.midX - scaled.extent.midX,
            y: destination.midY - scaled.extent.midY
        ))
        // Aspect fill already covers the whole drawable, so compositing over a
        // full-screen black image only added a second full-resolution pass.
        // Aspect fit still needs the letterbox.
        let letterboxed = translated.extent.insetBy(dx: -0.5, dy: -0.5).contains(destination)
            ? translated
            : translated.composited(over: CIImage(color: .black).cropped(to: destination))
        let encodeStartUptime = ProcessInfo.processInfo.systemUptime
        context.render(
            letterboxed,
            to: drawable.texture,
            commandBuffer: commandBuffer,
            bounds: destination,
            colorSpace: renderColorSpace
        )
        let encodeDurationMs = (ProcessInfo.processInfo.systemUptime - encodeStartUptime) * 1_000
        if CameraPerformanceProbe.enabled {
            let probe = CameraPerformanceProbe.shared
            probe.recordLatency(.previewQueueWait, milliseconds: (renderStartedUptime - sourceInputUptime) * 1_000)
            probe.recordLatency(.previewEncode, milliseconds: encodeDurationMs)
            probe.observePresentation(of: drawable, inputUptime: sourceInputUptime)
        }
        renderLock.lock()
        inFlightEncodeDurationMs = encodeDurationMs
        renderLock.unlock()
        encodeLight(on: drawable.texture, commandBuffer: commandBuffer)
        commandBuffer.present(drawable)
        renderLock.lock()
        submittedFrameCount += 1
        renderLock.unlock()
        commandBuffer.addCompletedHandler { [weak self] commandBuffer in
            self?.finishRender(commandBuffer: commandBuffer)
        }
        commandBuffer.commit()
        recordHeartbeatIfNeeded()
    }

    /// `-camera.preview.effectGuardThermal 0...3` reads the guard as if the phone were that hot (probe runs).
    private static let effectGuardThermalOverride: ProcessInfo.ThermalState? =
        CameraDebugDefaults.integer("camera.preview.effectGuardThermal")
            .flatMap(ProcessInfo.ThermalState.init(rawValue:))

    /// LITE1103: a whole-frame look draws through the live grader's lattice instead of a Core Image graph per
    /// frame. False falls through to Core Image: styles and Seoul's glow need neighbouring pixels, and a new look
    /// or intensity shows through Core Image until its bake is ready. A sensor change keeps the last bake meanwhile.
    private func drawViewfinderLUT(item: CameraLUTItem, intensity: Double, rotationAngle: CGFloat, mirrored: Bool,
                                   fillsBounds: Bool, drawable: CAMetalDrawable, commandBuffer: MTLCommandBuffer,
                                   inputUptime: TimeInterval, startedUptime: TimeInterval) -> Bool {
        let degrees = Double(rotationAngle)
        guard LiveLUTPolicy.viewfinderAllowed, !item.isIdentity, intensity > 0, item.cube.descriptor.dimension == .threeD,
              degrees.truncatingRemainder(dividingBy: 90) == 0,
              CameraLUTFaceGuard.softGlow(forIdentifier: item.id) == nil,
              !CameraLUTSplit.isSplit(item.id),   // LUTSOKCHO1130: its division needs the whole frame
              CameraLUTFinish.finish(forIdentifier: item.id)?.stylize == nil else { return false }
        renderLock.lock()
        let buffer = latestPixelBuffer
        let drops = droppedFrameCount
        renderLock.unlock()
        guard let buffer else { return false }
        let sensorState = CameraLUTSensorState.shared.current
        // A change the look can show: the adaptation runs from ISO 400 to 3200 and from 2800 to 9000 K.
        var sensor = [-1, -1]
        if let iso = sensorState?.iso { sensor[0] = Int((log2(min(max(iso, 400), 3200) / 400) * 3).rounded()) }
        if let kelvin = sensorState?.colorTemperature { sensor[1] = Int((min(max(kelvin, 2800), 9000) / 300).rounded()) }
        let key = ViewfinderLUTKey(look: item.id, intensity: intensity, sensor: sensor,
                                   drawable: CGSize(width: drawable.texture.width, height: drawable.texture.height))
        let now = ProcessInfo.processInfo.systemUptime
        if viewfinderGrader?.key != key, viewfinderGraderBuilding == nil,
           viewfinderGrader?.key.look != item.id || viewfinderGrader?.key.intensity != intensity
            || viewfinderGrader?.key.drawable != key.drawable || now - viewfinderGraderBuiltUptime >= 3 {
            viewfinderGraderBuilding = key
            let drawableSize = key.drawable
            Task.detached(priority: .userInitiated) { [weak self] in
                let start = ProcessInfo.processInfo.systemUptime
                let grader = LiveLUTMetalGrader(item: item, intensity: intensity, sensor: sensorState)
                let ready = grader?.prepareViewfinder(source: buffer, drawable: drawableSize) == true
                CameraDiagnostics.shared.record("lut_viewfinder_grader_prepared", fields: [
                    "look": item.id, "ok": String(ready),
                    "bake_ms": String(Int((ProcessInfo.processInfo.systemUptime - start) * 1000))])
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.viewfinderGraderBuilding = nil
                    self.viewfinderGraderBuiltUptime = ProcessInfo.processInfo.systemUptime
                    if ready, let grader { self.viewfinderGrader = (key, grader) }
                }
            }
        }
        guard let current = viewfinderGrader, current.key.look == item.id, current.key.intensity == intensity,
              current.key.drawable == key.drawable, current.grader.viewfinderIsPrepared(for: buffer) else { return false }
        let faces = CameraFaceGuardEnabled.measuredFaces.isEmpty ? current.grader.liveFaces(in: buffer)
            : CameraFaceGuardEnabled.measuredFaces
        // LOGFILM1122: the viewfinder's own grader; the take's grader is another object and keeps every effect.
        let thermal = Self.effectGuardThermalOverride ?? ProcessInfo.processInfo.thermalState
        let effects = effectGuard.record(dropped: drops > effectGuardSeenDrops, thermalState: thermal)
        effectGuardSeenDrops = drops
        if effects != current.grader.viewfinderEffects {
            CameraDiagnostics.shared.record("preview_effect_level_changed", fields: [
                "look": item.id, "from": String(describing: current.grader.viewfinderEffects), "to": String(describing: effects),
                "thermal_state": String(thermal.rawValue), "dropped_frames": String(drops)])
            current.grader.viewfinderEffects = effects
        }
        guard let keepAlive = current.grader.encodeViewfinder(
            source: buffer, target: drawable.texture, commandBuffer: commandBuffer, rotationDegrees: degrees,
            mirrored: mirrored, fillsBounds: fillsBounds, faces: faces, faceColors: current.grader.liveFaceColors) else { return false }
        if CameraPerformanceProbe.enabled {
            let probe = CameraPerformanceProbe.shared
            probe.recordLatency(.previewQueueWait, milliseconds: (startedUptime - inputUptime) * 1_000)
            probe.recordLatency(.previewEncode, milliseconds: (ProcessInfo.processInfo.systemUptime - startedUptime) * 1_000)
            probe.observePresentation(of: drawable, inputUptime: inputUptime)
        }
        renderLock.lock()
        inFlightEncodeDurationMs = 0
        submittedFrameCount += 1
        renderLock.unlock()
        encodeLight(on: drawable.texture, commandBuffer: commandBuffer)
        commandBuffer.present(drawable)
        commandBuffer.addCompletedHandler { [weak self] commandBuffer in
            withExtendedLifetime(keepAlive) { self?.finishRender(commandBuffer: commandBuffer) }
        }
        commandBuffer.commit()
        recordHeartbeatIfNeeded()
        return true
    }

    /// SOKCHOVF1204: on iPhone 11 Pro Sokcho drew 22–27 fps with the GPU 18–22 ms per frame (Berlin 30 fps, about
    /// 3 ms), and the division by focus and darkness was more than half of that. The picture moves little between
    /// frames, so the viewfinder draws the division at its working size once every third frame (or after 0.15 s) and
    /// lays the kept one over the frames between, the way Portrait reruns its person mask. Saved photos still divide
    /// every picture themselves. Any other look keeps `.automatic`, which does nothing for it.
    private static let splitMaskReuses = 2
    private static let splitMaskMaxAge: TimeInterval = 0.15

    private func viewfinderSplitDivision(for image: CIImage, item: CameraLUTItem,
                                         uptime: TimeInterval) -> CameraLUTDivision {
        guard CameraLUTSplit.isSplit(item.id) else {
            splitMask = nil
            return .automatic
        }
        let canvas = image.extent
        if var kept = splitMask, kept.look == item.id, kept.canvas == canvas, kept.uses < Self.splitMaskReuses,
           uptime - kept.drawnUptime >= 0, uptime - kept.drawnUptime < Self.splitMaskMaxAge {
            kept.uses += 1
            splitMask = kept
            return .mask(kept.mask)
        }
        guard !canvas.isInfinite, !canvas.isEmpty, let mask = CameraLUTSplit.mask(for: image, canvas: canvas) else {
            splitMask = nil
            return .automatic
        }
        // Brought back to its working size and marked as an intermediate Core Image keeps (the realtime context does
        // not keep intermediates by itself): the frames between draw the kept picture instead of the division's
        // blurs. A kept picture Core Image has let go is drawn again, the same as before.
        let k = min(1, CameraLUTSplit.workSide / max(canvas.width, canvas.height))
        let size = CGSize(width: max(1, (canvas.width * k).rounded(.down)), height: max(1, (canvas.height * k).rounded(.down)))
        let small = mask
            .transformed(by: CGAffineTransform(translationX: -canvas.minX, y: -canvas.minY))
            .transformed(by: CGAffineTransform(scaleX: size.width / canvas.width, y: size.height / canvas.height))
            .cropped(to: CGRect(origin: .zero, size: size))
            .insertingIntermediate(cache: true)
        splitMask = (small, item.id, canvas, uptime, 0)
        return .mask(small)
    }

    /// Must be called with `renderLock` held: the cache is written from the
    /// capture queue and cleared from the main thread when the driver or the
    /// colour basis changes.
    private func resolvedColorSetup(for pixelBuffer: CVPixelBuffer) -> CachedColorSetup {
        // Compared as three integers: building a signature string here allocated
        // on every delivered frame just to answer "same format as last time?".
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let pixelFormat = CVPixelBufferGetPixelFormatType(pixelBuffer)
        if let cachedColorSetup, cachedColorSetup.matches(
            width: width,
            height: height,
            pixelFormat: pixelFormat
        ) {
            return cachedColorSetup
        }
        let profile = CameraVideoColorProfile.read(from: pixelBuffer)
        let setup = CachedColorSetup(
            width: width,
            height: height,
            pixelFormat: pixelFormat,
            profile: profile,
            sourceColorSpace: CameraVideoColorProfile.sourceColorSpace(
                for: pixelBuffer,
                profile: profile
            )
        )
        cachedColorSetup = setup
        return setup
    }

    private func resolvedCadence(at uptime: TimeInterval) -> CameraPreviewProcessingCadence {
        cadenceLock.lock()
        if uptime - cadenceResolvedUptime < Self.cadenceRefreshInterval {
            if let cached = cachedResolvedCadence {
                cadenceLock.unlock()
                return cached
            }
        }
        cadenceResolvedUptime = uptime
        cadenceLock.unlock()
        let processInfo = ProcessInfo.processInfo
        let base = CameraPreviewProcessingCadence.resolve(
            thermalState: processInfo.thermalState,
            lowPowerMode: processInfo.isLowPowerModeEnabled
        )
        // PORHEAT1030c/d: Portrait previews at up to 30 fps (the platform's own ceiling).
        let resolved = portraitMode ? base.limitingFramesPerSecond(PortraitBench.fpsCap ?? 24) : base
        cadenceLock.lock()
        cachedResolvedCadence = resolved
        cadenceLock.unlock()
        return resolved
    }

    /// PORHEAT1030b: Portrait re-runs the person mask every third frame.
    private static let portraitSegmentationStride = 3

    private func scheduleSegmentation(
        frame: SegmentationFrame?,
        generation: UInt64
    ) {
        guard let frame else { return }
        segmentationQueue.async { [weak self] in
            guard let self else { return }
            // RVWAP1015A: all exits (including stale generation/suspension) release
            // the physical worker and take only the latest pending frame.
            defer {
                let next = self.renderLock.withLock { () -> (SegmentationFrame?, UInt64) in
                    if self.previewSuspended { self.segmentationWork.discardPending() }
                    let frame = self.segmentationWork.complete()
                    return (frame, self.segmentationGeneration)
                }
                self.scheduleSegmentation(frame: next.0, generation: next.1)
            }
            // OMNMX1015A: Do not run queued Vision work after suspension or
            // after the frame's orientation/configuration has been replaced.
            let current = self.renderLock.withLock {
                !self.previewSuspended && self.segmentationGeneration == generation
            }
            guard current else { return }
            let depthSample = frame.normalizedDepth.flatMap {
                Self.depthSegmentationSample(frame: frame, normalizedDepth: $0)
            }
            let oriented = Self.orientedImage(
                frame.source,
                rotationAngle: frame.rotationAngle,
                mirrored: frame.mirrored
            )
            let analysisImage = CameraPersonMaskRenderer.analysisImage(
                oriented,
                maximumDimension: frame.maximumAnalysisDimension
            )
            let colorMask = depthSample?.backgroundMask ?? (frame.requiresColorMask ? (try? CameraPersonMaskRenderer.backgroundMask(
                for: analysisImage,
                quality: CameraPersonMaskQualityPolicy.quality(for: frame.requiresPerson ? .portraitPreview : .livePreview),
                requiresPerson: frame.requiresPerson,
                feathersEdges: !frame.requiresPerson,
                session: self.personSegmentation
            )).map { CameraMaskCompositor.normalizedMask($0, to: oriented.extent) } : nil)
            let apertureMask = depthSample?.apertureBackgroundMask ?? (frame.requiresApertureMask ? (try? CameraSubjectMaskRenderer.backgroundMask(
                for: analysisImage,
                maximumDimension: frame.maximumAnalysisDimension
            )).map { CameraMaskCompositor.normalizedMask($0, to: oriented.extent) } : nil)
            let mask = colorMask ?? apertureMask
            var didPublish = false
            var sourceChanged = false
            self.renderLock.lock()
            guard self.segmentationGeneration == generation,
                  self.backgroundOnly || self.regionalLUT?.hasEffect == true
                    || self.softwareApertureActive
                    || (self.portraitLighting != .natural && self.portraitLightingIntensity > 0) else {
                self.renderLock.unlock()
                return
            }
            if let mask,
               (self.latestSegmentationSample?.frame.sequence ?? 0) <= frame.sequence {
                let sample = SegmentationSample(
                    frame: frame,
                    backgroundMask: mask,
                    apertureBackgroundMask: apertureMask,
                    source: depthSample?.source ?? (colorMask == nil ? "vision_foreground_instances" : "vision_person_segmentation")
                )
                sourceChanged = self.latestBackgroundMaskSource != sample.source
                self.latestSegmentationSample = sample
                self.latestBackgroundMaskSource = sample.source
                didPublish = true
            }
            if mask == nil, (frame.requiresPerson || frame.requiresApertureMask),
               (self.latestSegmentationSample?.frame.sequence ?? 0) <= frame.sequence {
                self.latestSegmentationSample = nil
                self.latestBackgroundMaskSource = "unavailable"
                didPublish = true
            }
            self.renderLock.unlock()
            if sourceChanged {
                CameraDiagnostics.shared.record("lut_preview_background_mask_source", fields: [
                    "source": depthSample?.source ?? (colorMask == nil ? "vision_foreground_instances" : "vision_person_segmentation")
                ])
            }
            if didPublish {
                DispatchQueue.main.async { [weak self] in
                    self?.metalView.setNeedsDisplay()
                }
            }
        }
    }

    private static func depthSegmentationSample(
        frame: SegmentationFrame,
        normalizedDepth: CVPixelBuffer
    ) -> SegmentationSample? {
        let oriented = orientedImage(
            frame.source,
            rotationAngle: frame.rotationAngle,
            mirrored: frame.mirrored
        )
        let orientedDepth = orientedImage(
            CIImage(cvPixelBuffer: normalizedDepth),
            rotationAngle: frame.rotationAngle,
            mirrored: frame.mirrored
        )
        guard let mask = CameraMaskCompositor.depthBackgroundMask(
            orientedDepth,
            threshold: 0.5,
            isDisparity: false,
            to: oriented.extent
        ) else { return nil }
        let apertureMask = frame.requiresApertureMask
            ? CameraSubjectMaskRenderer.validatedBackgroundMask(mask) : nil
        // PHAPQ01010: invalid depth needs a semantic subject mask, not full-frame blur.
        if frame.requiresApertureMask && apertureMask == nil { return nil }
        return SegmentationSample(
            frame: frame,
            backgroundMask: mask,
            apertureBackgroundMask: apertureMask,
            source: "avdepthdata_preview"
        )
    }

    static func orientedImage(
        _ image: CIImage,
        rotationAngle: CGFloat,
        mirrored: Bool
    ) -> CIImage {
        var output = image
        let normalizedDegrees = rotationAngle.truncatingRemainder(dividingBy: 360)
        if normalizedDegrees != 0 {
            // AVCapture angles are clockwise; Core Image uses a Y-up coordinate system.
            output = output.transformed(by: CGAffineTransform(
                rotationAngle: -normalizedDegrees * .pi / 180
            ))
        }
        output = output.transformed(by: CGAffineTransform(
            translationX: -output.extent.minX,
            y: -output.extent.minY
        ))
        if mirrored {
            output = output.transformed(by: CGAffineTransform(
                a: -1,
                b: 0,
                c: 0,
                d: 1,
                tx: output.extent.width,
                ty: 0
            ))
        }
        return output
    }

    static func displayImageWhilePreparing(
        previousValidDisplayImage: CIImage?,
        extent: CGRect
    ) -> CIImage {
        previousValidDisplayImage ?? CIImage(color: .black).cropped(to: extent)
    }

    private func finishRender(commandBuffer: MTLCommandBuffer?) {
        renderLock.lock()
        let completionUptime = ProcessInfo.processInfo.systemUptime
        let completedInputUptime = inFlightInputUptime
        renderInFlight = false
        if let commandBuffer, commandBuffer.status == .completed {
            completedFrameCount += 1
            lastRenderCompletionUptime = completionUptime
            if let inputUptime = inFlightInputUptime {
                let durationMs = max(0, completionUptime - inputUptime) * 1_000
                lastInputToCompletionDurationMs = durationMs
                maximumInputToCompletionDurationMs = max(
                    maximumInputToCompletionDurationMs,
                    durationMs
                )
            }
            if commandBuffer.gpuEndTime > commandBuffer.gpuStartTime {
                lastGPUExecutionDurationMs = (
                    commandBuffer.gpuEndTime - commandBuffer.gpuStartTime
                ) * 1_000
            }
            lastEncodeDurationMs = inFlightEncodeDurationMs
            PortraitBenchRecorder.shared.noteFrame(gpuMs: lastGPUExecutionDurationMs,
                                                   endToEndMs: lastInputToCompletionDurationMs)
            consecutiveRenderFailures = 0
            firstRenderFailureUptime = nil
            // CODEREV1107 G4-5: a healthy frame clears the fallback latch so a later fault still reports.
            rendererFailureReported = false
        } else if commandBuffer != nil {
            commandBufferErrorCount += 1
        }
        inFlightInputUptime = nil
        inFlightEncodeDurationMs = nil
        let shouldReportFirstFrame = !reportedFirstFrame && commandBuffer?.status == .completed
        if shouldReportFirstFrame { reportedFirstFrame = true }
        let shouldRedraw = redrawAfterFlight && latestImage != nil
        let suspended = previewSuspended
        redrawAfterFlight = false
        let firstFrameFields = shouldReportFirstFrame
            ? [
                "lut": item?.id ?? "none",
                "intensity": String(intensity),
                "width": String(Int(metalView.drawableSize.width)),
                "height": String(Int(metalView.drawableSize.height))
            ]
            : nil
        renderLock.unlock()
        // OMNMX1015A: Release completed GPU work, then stop diagnostics/redraw
        // for an intentionally inactive preview.
        guard !suspended else { return }
        if commandBuffer?.status == .completed, CameraPerformanceProbe.enabled {
            let probe = CameraPerformanceProbe.shared
            probe.processedPreviewCompleted()
            if let completedInputUptime {
                probe.recordLatency(.previewInputToGPUCompletion,
                    milliseconds: (completionUptime - completedInputUptime) * 1_000)
            }
            if let commandBuffer, commandBuffer.gpuEndTime > commandBuffer.gpuStartTime {
                probe.recordLatency(.previewGPU,
                    milliseconds: (commandBuffer.gpuEndTime - commandBuffer.gpuStartTime) * 1_000)
            }
        }
        if let firstFrameFields {
            CameraDiagnostics.shared.record("lut_preview_first_frame", fields: firstFrameFields)
        }
        if commandBuffer != nil, commandBuffer?.status != .completed {
            noteRenderFailure(reason: "command_buffer_failed")
        }
        recordHeartbeatIfNeeded()
        guard shouldRedraw else { return }
        DispatchQueue.main.async { [weak self] in
            self?.metalView.setNeedsDisplay()
        }
    }

    private func startWatchdogIfNeeded() {
        guard watchdogTimer == nil, window != nil,
              UIApplication.shared.applicationState == .active else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.checkRendererLiveness()
        }
        watchdogTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func updatePreviewActivity(forceSuspended: Bool = false) {
        let suspended = forceSuspended || window == nil || UIApplication.shared.applicationState != .active
        renderLock.lock()
        let changed = previewSuspended != suspended
        previewSuspended = suspended
        if changed {
            segmentationGeneration &+= 1
            segmentationWork.discardPending()
            latestSegmentationSample = nil
            // RVWAP1015A: invalidation cannot release a still-running Vision worker.
            latestImage = nil
            latestPixelBuffer = nil
            consecutiveRenderFailures = 0
            firstRenderFailureUptime = nil
            rendererFailureReported = false
            receivedFrameCount = 0
            redrawAfterFlight = false
            displayRequestPending = false
        }
        let configured = sensorDriver != nil
        renderLock.unlock()
        if suspended {
            watchdogTimer?.invalidate()
            watchdogTimer = nil
        } else if configured {
            startWatchdogIfNeeded()
        }
    }

    private func checkRendererLiveness() {
        guard window != nil, UIApplication.shared.applicationState == .active else {
            updatePreviewActivity()
            return
        }
        renderLock.lock()
        let now = ProcessInfo.processInfo.systemUptime
        let hasReceivedFrame = receivedFrameCount > 0
        let inputAge = now - lastInputUptime
        let renderAge = now - lastRenderCompletionUptime
        let inFlight = renderInFlight
        renderLock.unlock()

        guard hasReceivedFrame else { return }
        if inputAge >= 1 {
            noteRenderFailure(reason: "sensor_frame_stalled")
        } else if inFlight && renderAge >= 0.75 {
            noteRenderFailure(reason: "gpu_completion_timeout")
        }
        recordHeartbeatIfNeeded()
    }

    private func noteRenderFailure(reason: String, missingResources: String? = nil) {
        renderLock.lock()
        let now = ProcessInfo.processInfo.systemUptime
        consecutiveRenderFailures += 1
        if firstRenderFailureUptime == nil { firstRenderFailureUptime = now }
        let shouldFallback = !rendererFailureReported
            && consecutiveRenderFailures >= 3
            && now - (firstRenderFailureUptime ?? now) >= 0.5
        if reason == "drawable_nil" { drawableNilCount += 1 }
        let failureCount = consecutiveRenderFailures
        let currentDrawableNilCount = drawableNilCount
        let currentCommandBufferErrorCount = commandBufferErrorCount
        let fallback = shouldFallback ? onRendererFailure : nil
        if shouldFallback { rendererFailureReported = true }
        renderLock.unlock()
        if failureCount == 1 || failureCount == 3 || shouldFallback || failureCount.isMultiple(of: 30) {
            let event = reason == "source_pending" && !shouldFallback
                ? "lut_preview_waiting_for_source" : "lut_preview_render_failure"
            CameraDiagnostics.shared.record(event, fields: [
                "reason": reason,
                "missing_resources": missingResources ?? "none",
                "consecutive_failures": String(failureCount),
                "drawable_nil_count": String(currentDrawableNilCount),
                "command_buffer_error_count": String(currentCommandBufferErrorCount)
            ])
        }
        if let fallback {
            CameraDiagnostics.shared.record("lut_preview_native_fallback_requested", fields: [
                "reason": reason,
                "failure_count": String(failureCount)
            ])
            DispatchQueue.main.async { fallback() }
        }
    }

    private func recordHeartbeatIfNeeded() {
        renderLock.lock()
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastHeartbeatUptime >= 1 else {
            renderLock.unlock()
            return
        }
        lastHeartbeatUptime = now
        let copyMetrics = sensorDriver?.copyMetricsSnapshot()
        let fields: [String: String] = [
            "driver": sensorDriver?.frameDiagnosticLabel ?? "disconnected",
            "lut_color_basis": usesVideoColorProfile ? "recorded_video" : "display_p3_photo",
            "source_color_primaries": latestColorProfile.colorPrimaries,
            "source_transfer_function": latestColorProfile.transferFunction,
            "source_color_range": latestColorProfile.colorContract.input.range.rawValue,
            "received_frames": String(receivedFrameCount),
            "driver_input_frames": String(copyMetrics?.inputFrames ?? 0),
            "driver_delivered_frames": String(copyMetrics?.deliveredFrames ?? 0),
            "copy_cadence_skipped_frames": String(copyMetrics?.cadenceSkippedFrames ?? 0),
            "copy_allocation_failures": String(copyMetrics?.allocationFailures ?? 0),
            "copy_plane_failures": String(copyMetrics?.pixelCopyFailures ?? 0),
            "stale_driver_frames": String(copyMetrics?.staleFrames ?? 0),
            "accepted_frames": String(acceptedFrameCount),
            "submitted_frames": String(submittedFrameCount),
            "completed_frames": String(completedFrameCount),
            "dropped_frames": String(droppedFrameCount),
            "in_flight": String(renderInFlight),
            "drawable_nil_count": String(drawableNilCount),
            "command_buffer_error_count": String(commandBufferErrorCount),
            "consecutive_render_failures": String(consecutiveRenderFailures),
            "input_age_ms": String(format: "%.1f", max(0, now - lastInputUptime) * 1_000),
            "render_completion_age_ms": String(format: "%.1f", max(0, now - lastRenderCompletionUptime) * 1_000),
            "last_pts_seconds": lastInputTimestamp.map { String(CMTimeGetSeconds($0)) } ?? "unknown",
            "processing_fps_cap": String(format: "%.0f", processingCadence.maximumFramesPerSecond),
            "analysis_stride": String(processingCadence.analysisSampleStride),
            "segmentation_stride": String(processingCadence.segmentationSampleStride),
            "renderer_fallback_reported": String(rendererFailureReported),
            "thermal_state": String(describing: ProcessInfo.processInfo.thermalState),
            "last_input_to_completion_ms": lastInputToCompletionDurationMs.map {
                String(format: "%.2f", $0)
            } ?? "unknown",
            "max_input_to_completion_ms": String(
                format: "%.2f",
                maximumInputToCompletionDurationMs
            ),
            "last_gpu_execution_ms": lastGPUExecutionDurationMs.map {
                String(format: "%.2f", $0)
            } ?? "unknown",
            "last_encode_ms": lastEncodeDurationMs.map {
                String(format: "%.2f", $0)
            } ?? "unknown",
            // HZDIAG: what the preview is actually drawing — the applied cardinal
            // rotation and the delivered image size — so we can tell whether the
            // baked-in Horizon Lock roll is being shown or overwritten.
            "applied_preview_rotation": latestOrientation.map {
                String(format: "%.1f", $0.previewRotationDegrees)
            } ?? String(format: "%.1f", Double(rotationAngle)),
            "orientation_epoch": latestOrientation.map { String($0.orientationEpoch) } ?? "none",
            "image_extent": latestImage.map {
                "\(Int($0.extent.width))x\(Int($0.extent.height))"
            } ?? "none"
        ]
        renderLock.unlock()
        CameraDiagnostics.shared.record("lut_preview_heartbeat", fields: fields)
    }
}
