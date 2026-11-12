@preconcurrency import AVFoundation
import AudioToolbox
import CameraContracts
import CameraPreviewKit
import CameraSessionRuntime
import DualAspectModeRuntime
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CameraOrientationResolution
import enum CameraCore.MultiPhotoFocusPointMapper
import struct CameraCore.OverlayVectorDocument
import enum CameraCore.HorizonLockMode
import enum CameraCore.HorizonLeveling
import enum CameraCore.PhotoHorizonPreviewPolicy
import Combine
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
import CameraQualityRender

// REFSPLIT1112: the Multi Camera preview, moved out of CameraPreview.swift unchanged.

/// Preview-only compositor for a configured AVCaptureMultiCamSession. The
/// service owns all capture graph mutations; this view lays out the two previews.
struct MultiCamPreview: UIViewRepresentable {
    @EnvironmentObject private var customization: CameraPreviewCustomization
    /// HZPREV1031: with Horizon on the panes show the whole sensor frame; this rotates each one to level.
    var horizonLevelMonitor: HorizonPreviewRoll?
    /// nil = Auto fit (the crop follows the tilt).
    var horizonLevelFixedCropRadians: Double?

    var horizonLevelCropped = false

    func levelingPreview(monitor: HorizonPreviewRoll, fixedCropRadians: Double?, cropped: Bool) -> MultiCamPreview {
        var copy = self
        copy.horizonLevelMonitor = monitor
        copy.horizonLevelFixedCropRadians = fixedCropRadians
        copy.horizonLevelCropped = cropped
        return copy
    }
    let allowsCustomization: Bool
    let fillsPreviewBounds: Bool
    let automaticallyTilesPanes: Bool
    let session: AVCaptureMultiCamSession
    let captureSessionCoordinator: CaptureSessionCoordinator
    let captureGeneration: CaptureGeneration?
    let previewService: MultiCamCaptureService
    let graphGeneration: Int
    let attachesPreviewConnections: Bool
    let rotationAngle: CGFloat
    let fixedCanvasPreviewRotation: CGFloat?
    let usesHorizonLevelRotation: Bool
    let horizonLockMode: HorizonLockMode
    let processingMode: MultiCamProcessingMode
    let configuration: MultiCamPreviewConfiguration
    let gridLayers: [CameraGridLayer]
    let overlayDocument: OverlayVectorDocument?
    let overlayPhoto: CGImage?
    let frontSensorDriver: CameraSensorDriver?
    let backSensorDriver: CameraSensorDriver?
    let frontOutputSize: CGSize?
    let backOutputSize: CGSize?
    let frontOutputRotation: CGFloat?
    let backOutputRotation: CGFloat?
    let lutItem: CameraLUTItem?
    let lutIntensity: Double
    let onActivePaneChanged: ((MultiCamPreviewPane) -> Void)?
    let onConfigurationChanged: ((MultiCamPreviewConfiguration) -> Void)?
    let onFocusRequested: ((MultiCamPreviewPane, CGPoint) -> Void)?
    let onPaneFramesChanged: (([MultiCamPreviewPane: CGRect]) -> Void)?
    let onVideoFramesChanged: (([MultiCamPreviewPane: CGRect]) -> Void)?
    let freePiPLayout: MultiCamFreePiPLayout?

    init(
        session: AVCaptureMultiCamSession,
        captureSessionCoordinator: CaptureSessionCoordinator,
        captureGeneration: CaptureGeneration?,
        allowsCustomization: Bool = true,
        fillsPreviewBounds: Bool = false,
        automaticallyTilesPanes: Bool = false,
        graphGeneration: Int = 0,
        attachesPreviewConnections: Bool = true,
        rotationAngle: CGFloat = 90,
        fixedCanvasPreviewRotation: CGFloat? = nil,
        usesHorizonLevelRotation: Bool = true,
        horizonLockMode: HorizonLockMode = .off,
        processingMode: MultiCamProcessingMode = .hardwareOnly,
        previewService: MultiCamCaptureService,
        configuration: MultiCamPreviewConfiguration,
        gridLayers: [CameraGridLayer] = [],
        overlayDocument: OverlayVectorDocument? = nil,
        overlayPhoto: CGImage? = nil,
        frontSensorDriver: CameraSensorDriver? = nil,
        backSensorDriver: CameraSensorDriver? = nil,
        frontOutputSize: CGSize? = nil,
        backOutputSize: CGSize? = nil,
        frontOutputRotation: CGFloat? = nil,
        backOutputRotation: CGFloat? = nil,
        lutItem: CameraLUTItem? = nil,
        lutIntensity: Double = 1,
        onActivePaneChanged: ((MultiCamPreviewPane) -> Void)? = nil,
        onConfigurationChanged: ((MultiCamPreviewConfiguration) -> Void)? = nil,
        onFocusRequested: ((MultiCamPreviewPane, CGPoint) -> Void)? = nil,
        onPaneFramesChanged: (([MultiCamPreviewPane: CGRect]) -> Void)? = nil,
        onVideoFramesChanged: (([MultiCamPreviewPane: CGRect]) -> Void)? = nil,
        freePiPLayout: MultiCamFreePiPLayout? = nil
    ) {
        self.freePiPLayout = freePiPLayout
        self.allowsCustomization = allowsCustomization
        self.fillsPreviewBounds = fillsPreviewBounds
        self.automaticallyTilesPanes = automaticallyTilesPanes
        self.session = session
        self.captureSessionCoordinator = captureSessionCoordinator
        self.captureGeneration = captureGeneration
        self.previewService = previewService
        self.graphGeneration = graphGeneration
        self.attachesPreviewConnections = attachesPreviewConnections
        self.rotationAngle = rotationAngle
        self.fixedCanvasPreviewRotation = fixedCanvasPreviewRotation
        self.usesHorizonLevelRotation = usesHorizonLevelRotation
        self.horizonLockMode = horizonLockMode
        self.processingMode = processingMode
        self.configuration = configuration
        self.gridLayers = gridLayers
        self.overlayDocument = overlayDocument
        self.overlayPhoto = overlayPhoto
        self.frontSensorDriver = frontSensorDriver
        self.backSensorDriver = backSensorDriver
        self.frontOutputSize = frontOutputSize
        self.backOutputSize = backOutputSize
        self.frontOutputRotation = frontOutputRotation
        self.backOutputRotation = backOutputRotation
        self.lutItem = lutItem
        self.lutIntensity = lutIntensity
        self.onActivePaneChanged = onActivePaneChanged
        self.onConfigurationChanged = onConfigurationChanged
        self.onFocusRequested = onFocusRequested
        self.onPaneFramesChanged = onPaneFramesChanged
        self.onVideoFramesChanged = onVideoFramesChanged
    }

    func makeUIView(context: Context) -> MultiCamPreviewView {
        let view = MultiCamPreviewView(frame: .zero, previewService: previewService)
        apply(to: view)
        return view
    }

    func updateUIView(_ uiView: MultiCamPreviewView, context: Context) {
        apply(to: uiView)
        uiView.setNeedsLayout()
    }

    /// REVTOP1027: make and update push the same state, so they share one body.
    private func apply(to view: MultiCamPreviewView) {
        view.onActivePaneChanged = onActivePaneChanged
        view.customization = allowsCustomization ? customization : nil
        view.onConfigurationChanged = onConfigurationChanged
        view.onFocusRequested = onFocusRequested
        view.onPaneFramesChanged = onPaneFramesChanged
        view.onVideoFramesChanged = onVideoFramesChanged
        view.freePiPScreenLayout = freePiPLayout
        view.horizonLevelFixedCropRadians = horizonLevelFixedCropRadians
        view.horizonLevelCropped = horizonLevelCropped
        view.horizonLevelMonitor = horizonLevelMonitor
        view.configure(
            session: session,
            captureSessionCoordinator: captureSessionCoordinator,
            captureGeneration: captureGeneration,
            graphGeneration: graphGeneration,
            attachesPreviewConnections: attachesPreviewConnections,
            rotationAngle: rotationAngle,
            fixedCanvasPreviewRotation: fixedCanvasPreviewRotation,
            usesHorizonLevelRotation: usesHorizonLevelRotation,
            horizonLockMode: horizonLockMode,
            processingMode: processingMode,
            fillsPreviewBounds: fillsPreviewBounds,
            automaticallyTilesPanes: automaticallyTilesPanes,
            configuration: configuration,
            gridLayers: gridLayers,
            overlayDocument: overlayDocument,
            overlayPhoto: overlayPhoto,
            frontSensorDriver: frontSensorDriver,
            backSensorDriver: backSensorDriver,
            frontOutputSize: frontOutputSize,
            backOutputSize: backOutputSize,
            frontOutputRotation: frontOutputRotation,
            backOutputRotation: backOutputRotation,
            lutItem: lutItem,
            lutIntensity: lutIntensity
        )
    }

    static func dismantleUIView(_ uiView: MultiCamPreviewView, coordinator: ()) {
        uiView.disconnect()
    }
}

final class MultiCamPreviewView: UIView {
    var customization: CameraPreviewCustomization?

    /// HZPREV1031: the level monitor drives the pane rotation without re-rendering the SwiftUI screen.
    var horizonLevelMonitor: HorizonPreviewRoll? {
        didSet {
            guard horizonLevelMonitor !== oldValue else { return }
            levelObservation = horizonLevelMonitor?.objectWillChange.sink { [weak self] _ in
                DispatchQueue.main.async { self?.applyHorizonLevel() }
            }
            applyHorizonLevel()
        }
    }
    var horizonLevelFixedCropRadians: Double? {
        didSet { if horizonLevelFixedCropRadians != oldValue { applyHorizonLevel() } }
    }
    /// LEVVIEW1031: magnify each pane to its saved crop instead of showing the whole tilted frame.
    var horizonLevelCropped = false {
        didSet { if horizonLevelCropped != oldValue { applyHorizonLevel() } }
    }
    private var levelObservation: AnyCancellable?

    private func applyHorizonLevel() {
        let roll: Double
        if horizonLockMode.isEnabled, let monitor = horizonLevelMonitor {
            roll = HorizonLeveling.clampedRoll(
                PhotoHorizonPreviewPolicy.correctionRadians(residual: monitor.radians ?? 0),
                fixedCropRadians: horizonLevelFixedCropRadians
            )
        } else {
            roll = 0
        }
        let angle = CGFloat(roll.isFinite ? -roll : 0)
        frontLayerView.levelRotation = angle
        backLayerView.levelRotation = angle
        func zoom(for raster: CGSize?, bounds: CGSize) -> CGFloat {
            guard horizonLockMode.isEnabled, horizonLevelCropped, roll.isFinite,
                  horizonLevelFixedCropRadians != nil || abs(roll) > 0.5 * .pi / 180 else { return 1 }
            // The pane's own aspect stands in for the raster before the format is known.
            let size = raster.flatMap { $0.width > 1 && $0.height > 1 ? $0 : nil }
                ?? CGSize(width: max(bounds.width, 1) * 4, height: max(bounds.height, 1) * 4)
            let crop = HorizonLeveling.outputCropRect(
                width: Int(size.width), height: Int(size.height), rollRadians: roll,
                fixedCropRadians: horizonLevelFixedCropRadians
            )
            guard crop.width > 0, crop.height > 0 else { return 1 }
            return max(1, min(size.width / crop.width, size.height / crop.height))
        }
        frontLayerView.levelZoom = zoom(for: frontOutputSize, bounds: frontLayerView.bounds.size)
        backLayerView.levelZoom = zoom(for: backOutputSize, bounds: backLayerView.bounds.size)
    }

    private enum PreviewConnectionState: Equatable {
        case cannotAdd
        case connected
    }

    private let frontLayer: AVCaptureVideoPreviewLayer
    private let backLayer: AVCaptureVideoPreviewLayer
    private var frontPerformancePreviewObservation: NSKeyValueObservation?
    private var backPerformancePreviewObservation: NSKeyValueObservation?
    private weak var session: AVCaptureMultiCamSession?
    private let previewService: MultiCamCaptureService
    private var captureSessionCoordinator: CaptureSessionCoordinator?
    private var previewConnectionTask: Task<Void, Never>?
    private var previewConnectionGeneration: Int?
    private var previewConnectionCaptureGeneration: CaptureGeneration?
    private var previewConnectionAttachmentID: UUID?
    private var rotationAngle: CGFloat = 90
    private var fixedCanvasPreviewRotation: CGFloat?
    private var usesHorizonLevelRotation = true
    private var horizonLockMode: HorizonLockMode = .off
    private var processingMode: MultiCamProcessingMode = .hardwareOnly
    private var fillsPreviewBounds = false
    private var automaticallyTilesPanes = false
    // CRTDUA1005: Creator tiles PIP inputs for preview only. Keep the user's
    // PIP mask, location and saved movie layout intact when leaving Creator.
    private var presentationLayoutMode: MultiCamPreviewLayoutMode {
        automaticallyTilesPanes && configuration.mode == .pictureInPicture
            ? .equalSplit : configuration.mode
    }
    private var configuration = MultiCamPreviewConfiguration.backMain
    private var lastConfiguredConfiguration: MultiCamPreviewConfiguration?
    private(set) var activePane: MultiCamPreviewPane = .back
    var onActivePaneChanged: ((MultiCamPreviewPane) -> Void)?
    var onConfigurationChanged: ((MultiCamPreviewConfiguration) -> Void)?
    var onFocusRequested: ((MultiCamPreviewPane, CGPoint) -> Void)?
    var onPaneFramesChanged: (([MultiCamPreviewPane: CGRect]) -> Void)?
    var onVideoFramesChanged: (([MultiCamPreviewPane: CGRect]) -> Void)?
    private var focusPoints: [MultiCamPreviewPane: CGPoint] = [:]
    private var pipPanStartRect: MultiCamPreviewNormalizedRect?
    /// CRTPIP1028: Creator's PiP moves over the whole screen band, not only the camera box.
    /// Given in window coordinates so it does not depend on how SwiftUI placed this view.
    var freePiPScreenLayout: MultiCamFreePiPLayout? {
        didSet {
            guard freePiPScreenLayout != oldValue else { return }
            backgroundColor = freePiPScreenLayout == nil ? .black : .clear
            setNeedsLayout()
        }
    }

    private var freePiPLayout: MultiCamFreePiPLayout? {
        guard let screen = freePiPScreenLayout, window != nil else { return nil }
        return MultiCamFreePiPLayout(main: convert(screen.main, from: nil), canvas: convert(screen.canvas, from: nil))
    }
    private var pipPinchStartRect: MultiCamPreviewNormalizedRect?
    private var previewConnectionStates: [AVCaptureDevice.Position: PreviewConnectionState] = [:]
    private var rotationCoordinators: [AVCaptureDevice.Position: AVCaptureDevice.RotationCoordinator] = [:]
    private var rotationObservations: [AVCaptureDevice.Position: NSKeyValueObservation] = [:]
    private weak var frontSensorDriver: CameraSensorDriver?
    private weak var backSensorDriver: CameraSensorDriver?
    private var frontOrientationObserverID: UUID?
    private var backOrientationObserverID: UUID?
    private var frontOutputSize: CGSize?
    private var backOutputSize: CGSize?
    private var frontOutputRotation: CGFloat?
    private var backOutputRotation: CGFloat?
    private var frontLUTView: LUTCameraPreviewView?
    private var backLUTView: LUTCameraPreviewView?
    private var lastEffectiveRendererState: String?
    private var lastOrientationReadback: String?
    private var lastLayoutReadback: String?
    private var configuredGridLayers: [CameraGridLayer] = []
    private lazy var paneTapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handlePaneTap(_:)))
    private lazy var pipPanRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePiPPan(_:)))
    private lazy var pipPinchRecognizer = UIPinchGestureRecognizer(target: self, action: #selector(handlePiPPinch(_:)))

    init(frame: CGRect, previewService: MultiCamCaptureService) {
        self.previewService = previewService
        frontLayer = AVCaptureVideoPreviewLayer()
        backLayer = AVCaptureVideoPreviewLayer()
        super.init(frame: frame)
        setupLayers()
        if CameraPerformanceProbe.enabled {
            frontPerformancePreviewObservation = frontLayer.observe(
                \.isPreviewing,
                options: [.initial, .new]
            ) { layer, _ in
                CameraPerformanceProbe.shared.setPreviewing(
                    layer.isPreviewing,
                    route: "multicam.front"
                )
            }
            backPerformancePreviewObservation = backLayer.observe(
                \.isPreviewing,
                options: [.initial, .new]
            ) { layer, _ in
                CameraPerformanceProbe.shared.setPreviewing(
                    layer.isPreviewing,
                    route: "multicam.back"
                )
            }
        }
        setupGestures()
    }

    required init?(coder: NSCoder) {
        return nil
    }

    func configure(
        session: AVCaptureMultiCamSession,
        captureSessionCoordinator: CaptureSessionCoordinator,
        captureGeneration: CaptureGeneration?,
        graphGeneration: Int = 0,
        attachesPreviewConnections: Bool = true,
        rotationAngle: CGFloat = 90,
        fixedCanvasPreviewRotation: CGFloat? = nil,
        usesHorizonLevelRotation: Bool = true,
        horizonLockMode: HorizonLockMode = .off,
        processingMode: MultiCamProcessingMode = .hardwareOnly,
        fillsPreviewBounds: Bool = false,
        automaticallyTilesPanes: Bool = false,
        configuration: MultiCamPreviewConfiguration,
        gridLayers: [CameraGridLayer] = [],
        overlayDocument: OverlayVectorDocument? = nil,
        overlayPhoto: CGImage? = nil,
        frontSensorDriver: CameraSensorDriver? = nil,
        backSensorDriver: CameraSensorDriver? = nil,
        frontOutputSize: CGSize? = nil,
        backOutputSize: CGSize? = nil,
        frontOutputRotation: CGFloat? = nil,
        backOutputRotation: CGFloat? = nil,
        lutItem: CameraLUTItem? = nil,
        lutIntensity: Double = 1
    ) {
        if self.processingMode != processingMode {
            CameraDiagnostics.shared.record("multicam_preview_processing_mode_changed", fields: [
                "from": self.processingMode.rawValue,
                "to": processingMode.rawValue,
                "graph_generation": String(graphGeneration)
            ])
        }
        self.rotationAngle = rotationAngle
        self.fixedCanvasPreviewRotation = fixedCanvasPreviewRotation
        self.usesHorizonLevelRotation = usesHorizonLevelRotation
        self.horizonLockMode = horizonLockMode
        self.processingMode = processingMode
        self.fillsPreviewBounds = fillsPreviewBounds
        self.automaticallyTilesPanes = automaticallyTilesPanes
        bindSensorDrivers(front: frontSensorDriver, back: backSensorDriver)
        self.frontOutputSize = frontOutputSize
        self.backOutputSize = backOutputSize
        self.frontOutputRotation = frontOutputRotation
        self.backOutputRotation = backOutputRotation
        configuredGridLayers = gridLayers
        let sessionChanged = self.session !== session
        if sessionChanged {
            previewConnectionTask?.cancel()
            invalidateRotationCoordinators()
            self.session = session
            previewConnectionStates.removeAll()
        }
        self.captureSessionCoordinator = captureSessionCoordinator
        // MODSPD2901: a switch headed away from MultiCam must not re-attach
        // preview connections to a graph that is about to be torn down.
        if attachesPreviewConnections, sessionChanged
            || previewConnectionGeneration != graphGeneration
            || previewConnectionCaptureGeneration != captureGeneration {
            previewConnectionGeneration = graphGeneration
            previewConnectionCaptureGeneration = captureGeneration
            previewConnectionStates.removeAll()
            let previousTask = previewConnectionTask
            let previousAttachmentID = previewConnectionAttachmentID
            previewConnectionAttachmentID = nil
            previousTask?.cancel()
            previewConnectionTask = Task { @MainActor [weak self, frontLayer, backLayer, previewService, captureSessionCoordinator] in
                await previousTask?.value
                if let previousAttachmentID {
                    await Self.detachPreviewAttachment(
                        previousAttachmentID,
                        service: previewService,
                        coordinator: captureSessionCoordinator
                    )
                }
                guard !Task.isCancelled, let captureGeneration else { return }
                let startedUptime = ProcessInfo.processInfo.systemUptime
                let attachmentID: UUID?
                do {
                    attachmentID = try await captureSessionCoordinator.performGraphOperation(
                        expectedFamily: .multiCam,
                        generation: captureGeneration
                    ) { lease in
                        try await lease.checkpoint()
                        return await previewService.attachPreviewConnections(
                            frontLayer: frontLayer,
                            backLayer: backLayer
                        )
                    }
                } catch {
                    return
                }
                guard !Task.isCancelled, let self,
                      self.session === session,
                      self.previewConnectionGeneration == graphGeneration,
                      self.previewConnectionCaptureGeneration == captureGeneration else {
                    if let attachmentID {
                        await Self.detachPreviewAttachment(
                            attachmentID,
                            service: previewService,
                            coordinator: captureSessionCoordinator
                        )
                    }
                    return
                }
                self.previewConnectionAttachmentID = attachmentID
                let elapsed = (ProcessInfo.processInfo.systemUptime - startedUptime) * 1_000
                for (layer, position) in [(frontLayer, AVCaptureDevice.Position.front), (backLayer, .back)] {
                    let input = layer.connection?.inputPorts
                        .compactMap { $0.input as? AVCaptureDeviceInput }
                        .first
                    self.configureRotationCoordinator(device: input?.device, layer: layer, position: position)
                    self.updateConnection(layer, position: position)
                    self.reportPreviewConnection(
                        layer.connection == nil ? .cannotAdd : .connected,
                        position: position, session: session,
                        graphGeneration: graphGeneration, elapsedMilliseconds: elapsed
                    )
                }
            }
        }
        updateConnection(frontLayer, position: .front)
        updateConnection(backLayer, position: .back)
        if lastConfiguredConfiguration != configuration {
            self.configuration = configuration
            activePane = configuration.mainPane
            lastConfiguredConfiguration = configuration
        }
        frontLayerView.gridLayers = gridLayers
        backLayerView.gridLayers = gridLayers
        frontLayerView.gridPreset = self.configuration.resolvedFrontGridPreset
        backLayerView.gridPreset = self.configuration.resolvedBackGridPreset
        frontLayerView.overlayDocument = overlayDocument
        backLayerView.overlayDocument = overlayDocument
        frontLayerView.overlayPhoto = overlayPhoto
        backLayerView.overlayPhoto = overlayPhoto
        configureSoftwarePreview(
            frontSensorDriver: frontSensorDriver,
            backSensorDriver: backSensorDriver,
            item: lutItem,
            intensity: lutIntensity,
            processingMode: processingMode
        )
        setNeedsLayout()
    }

    private func configureSoftwarePreview(
        frontSensorDriver: CameraSensorDriver?,
        backSensorDriver: CameraSensorDriver?,
        item: CameraLUTItem?,
        intensity: Double,
        processingMode: MultiCamProcessingMode
    ) {
        let usesSoftwarePreview = Self.softwarePreviewRequired(
            processingMode: processingMode,
            hasLUT: item != nil,
            horizonLockEnabled: horizonLockMode.isEnabled
        )
        guard usesSoftwarePreview,
              let frontSensorDriver,
              let backSensorDriver else {
            frontLUTView?.disconnect()
            backLUTView?.disconnect()
            frontLUTView?.removeFromSuperview()
            backLUTView?.removeFromSuperview()
            frontLUTView = nil
            backLUTView = nil
            lastEffectiveRendererState = nil
            return
        }
        let state = "\(processingMode.rawValue)|\(item?.id ?? "none")|\(min(max(intensity, 0), 1))"
        if lastEffectiveRendererState != state {
            lastEffectiveRendererState = state
            CameraDiagnostics.shared.record("multicam_preview_effective_renderer", fields: [
                "requested_processing_mode": processingMode.rawValue,
                "effective_renderer": item == nil ? "software_passthrough" : "software_lut",
                "lut": item?.id ?? "none",
                "intensity": String(format: "%.3f", min(max(intensity, 0), 1))
            ])
        }
        if frontLUTView == nil {
            let view = LUTCameraPreviewView(frame: .zero)
            frontLayerView.installContentOverlay(view)
            frontLUTView = view
        }
        if backLUTView == nil {
            let view = LUTCameraPreviewView(frame: .zero)
            backLayerView.installContentOverlay(view)
            backLUTView = view
        }
        frontLUTView?.configure(
            sensorDriver: frontSensorDriver,
            item: item,
            intensity: intensity,
            usesVideoColorProfile: true,
            rotationAngle: resolvedPreviewRotation(for: .front),
            mirrored: frontSensorDriver.previewOrientationTargetSnapshot?.mirror ?? true,
            fillsBounds: Self.fillsPreviewBounds(
                for: .front,
                configuration: configuration,
                fillsAllPanes: fillsPreviewBounds
            )
        )
        backLUTView?.configure(
            sensorDriver: backSensorDriver,
            item: item,
            intensity: intensity,
            usesVideoColorProfile: true,
            rotationAngle: resolvedPreviewRotation(for: .back),
            fillsBounds: Self.fillsPreviewBounds(
                for: .back,
                configuration: configuration,
                fillsAllPanes: fillsPreviewBounds
            )
        )
    }

    static func softwarePreviewRequired(
        processingMode: MultiCamProcessingMode,
        hasLUT: Bool,
        horizonLockEnabled: Bool = false
    ) -> Bool {
        horizonLockEnabled || processingMode == .softwareAndHardware || hasLUT
    }

    static func fillsPreviewBounds(
        for pane: MultiCamPreviewPane,
        configuration: MultiCamPreviewConfiguration,
        fillsAllPanes: Bool
    ) -> Bool {
        fillsAllPanes
            || (configuration.mode == .pictureInPicture
                && configuration.mainPane.opposite == pane)
    }

    /// FIX26-1028 (#8): the canvas the PiP rectangle is normalized against.
    private var pipCanvas: CGRect {
        if let freePiPLayout { return freePiPLayout.canvas }
        let inset = bounds.inset(by: safeAreaInsets)
        return inset.isEmpty ? bounds : inset
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if freePiPScreenLayout != nil { setNeedsLayout() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let frames = paneFrames(in: bounds)
        frontLayerView.frame = frames[.front] ?? .zero
        backLayerView.frame = frames[.back] ?? .zero
        // Horizon frames already contain the final crop. Creator fills its
        // tiled viewports; other modes fit the main image and fill the PiP mask.
        frontLayer.isHidden = horizonLockMode.isEnabled
        backLayer.isHidden = horizonLockMode.isEnabled
        frontLayer.frame = frontLayerView.bounds
        backLayer.frame = backLayerView.bounds
        let pipPane = presentationLayoutMode == .pictureInPicture ? configuration.mainPane.opposite : nil
        if pipPane != nil, let window {
            PiPScreenCaptureSurfaceStore.shared.update(.init(
                rectInScreenPoints: convert(freePiPLayout?.main ?? bounds, to: window),
                screenSizeInPoints: window.bounds.size, nativeScale: window.screen.nativeScale))
        } else { PiPScreenCaptureSurfaceStore.shared.update(nil) }
        frontLayerView.gridLayers = effectiveGridLayers(for: .front, pipPane: pipPane)
        backLayerView.gridLayers = effectiveGridLayers(for: .back, pipPane: pipPane)
        frontLayerView.gridPreset = effectiveGridPreset(for: .front, pipPane: pipPane)
        backLayerView.gridPreset = effectiveGridPreset(for: .back, pipPane: pipPane)
        frontLayer.videoGravity = Self.fillsPreviewBounds(
            for: .front,
            configuration: configuration,
            fillsAllPanes: fillsPreviewBounds
        ) ? .resizeAspectFill : .resizeAspect
        backLayer.videoGravity = Self.fillsPreviewBounds(
            for: .back,
            configuration: configuration,
            fillsAllPanes: fillsPreviewBounds
        ) ? .resizeAspectFill : .resizeAspect
        let circleScale: CGFloat = configuration.pipMask == .circle ? 1.12 : 1
        frontLayer.setAffineTransform(CGAffineTransform(
            scaleX: pipPane == .front ? circleScale : 1,
            y: pipPane == .front ? circleScale : 1
        ))
        backLayer.setAffineTransform(CGAffineTransform(
            scaleX: pipPane == .back ? circleScale : 1,
            y: pipPane == .back ? circleScale : 1
        ))
        frontLUTView?.transform = CGAffineTransform(
            scaleX: pipPane == .front && !horizonLockMode.isEnabled ? circleScale : 1,
            y: pipPane == .front && !horizonLockMode.isEnabled ? circleScale : 1
        )
        backLUTView?.transform = CGAffineTransform(
            scaleX: pipPane == .back && !horizonLockMode.isEnabled ? circleScale : 1,
            y: pipPane == .back && !horizonLockMode.isEnabled ? circleScale : 1
        )
        frontLayerView.layer.cornerRadius = presentationLayoutMode == .pictureInPicture
            && configuration.mainPane == .back ? pipCornerRadius(for: frontLayerView.bounds) : 0
        backLayerView.layer.cornerRadius = presentationLayoutMode == .pictureInPicture
            && configuration.mainPane == .front ? pipCornerRadius(for: backLayerView.bounds) : 0
        if presentationLayoutMode == .pictureInPicture {
            bringSubviewToFront(container(for: configuration.mainPane.opposite))
        }
        updateConnection(frontLayer, position: .front)
        updateConnection(backLayer, position: .back)
        if let pipPane {
            let pipFrame = frames[pipPane] ?? .zero
            let frontAngle = frontLayer.connection?.videoRotationAngle
            let backAngle = backLayer.connection?.videoRotationAngle
            let readback = "\(Int(rotationAngle)):\(Int(pipFrame.width))x\(Int(pipFrame.height)):\(frontAngle.map { Int($0) } ?? -1):\(backAngle.map { Int($0) } ?? -1)"
            if lastOrientationReadback != readback {
                lastOrientationReadback = readback
                CameraDiagnostics.shared.record("multicam_preview_orientation_readback", fields: [
                    "requested_angle": String(describing: rotationAngle),
                    "front_applied_angle": frontAngle.map { String(describing: $0) } ?? "none",
                    "back_applied_angle": backAngle.map { String(describing: $0) } ?? "none",
                    "front_coordinator_angle": rotationCoordinators[.front].map {
                        String(describing: $0.videoRotationAngleForHorizonLevelPreview)
                    } ?? "none",
                    "back_coordinator_angle": rotationCoordinators[.back].map {
                        String(describing: $0.videoRotationAngleForHorizonLevelPreview)
                    } ?? "none",
                    "front_coordinator_capture_angle": rotationCoordinators[.front].map {
                        String(describing: $0.videoRotationAngleForHorizonLevelCapture)
                    } ?? "none",
                    "back_coordinator_capture_angle": rotationCoordinators[.back].map {
                        String(describing: $0.videoRotationAngleForHorizonLevelCapture)
                    } ?? "none",
                    "front_sensor_target_angle": frontSensorDriver?.previewOrientationTargetSnapshot.map {
                        String(describing: $0.previewRotationDegrees)
                    } ?? "none",
                    "back_sensor_target_angle": backSensorDriver?.previewOrientationTargetSnapshot.map {
                        String(describing: $0.previewRotationDegrees)
                    } ?? "none",
                    "pip_pane": pipPane.rawValue,
                    "pip_frame": "\(Int(pipFrame.width))x\(Int(pipFrame.height))",
                    "pip_output_aspect": outputAspectRatio(for: pipPane).map { String(describing: $0) } ?? "none"
                ])
            }
        }
        frontLayerView.setFocusPoint(focusPoints[.front])
        backLayerView.setFocusPoint(focusPoints[.back])
        frontLayerView.isAccessibilityElement = true
        backLayerView.isAccessibilityElement = true
        frontLayerView.accessibilityLabel = "Front camera preview"
        backLayerView.accessibilityLabel = "Back camera preview"
        // FLTCRN1001: expose actual native pane bounds for corner validation.
        frontLayerView.accessibilityIdentifier = "shotguide.multicam.preview.front"
        backLayerView.accessibilityIdentifier = "shotguide.multicam.preview.back"
        frontLayerView.accessibilityValue = activePane == .front ? "Main" : "Secondary"
        backLayerView.accessibilityValue = activePane == .back ? "Main" : "Secondary"
        // PIPTST1004: XCTest's bounding-corner pinch can hit the overlaid
        // sensor menu. Expose the actual pane interior only in this UI test;
        // touches still go through the native pinch recognizer.
        // HWPATH-REL: test-only flag; not compiled into Release.
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestPiPGestures") {
            for pane in MultiCamPreviewPane.allCases {
                let frame = frames[pane] ?? .zero
                let target = pane == .front ? frontGestureTarget : backGestureTarget
                target.accessibilityIdentifier = "shotguide.multicam.preview.\(pane.rawValue).gesture"
                target.accessibilityLabel = "\(pane.rawValue) preview gesture area"
                target.accessibilityFrameInContainerSpace = frame.insetBy(
                    dx: frame.width * 0.2, dy: frame.height * 0.28
                )
            }
            accessibilityElements = [frontLayerView, backLayerView, frontGestureTarget, backGestureTarget]
        }
        #endif
        if let customization, customization.enabled.contains("multi") {
            let frontFirst = customization.zIndex("front", key: "multi") > customization.zIndex("back", key: "multi")
            bringSubviewToFront(container(for: frontFirst ? .front : .back))
        }
        if automaticallyTilesPanes {
            let front = frames[.front] ?? .zero
            let back = frames[.back] ?? .zero
            let readback = "\(presentationLayoutMode.rawValue)|\(configuration.mode.rawValue)|\(bounds)|\(front)|\(back)|\(horizonLockMode.rawValue)|\(fillsPreviewBounds)"
            if lastLayoutReadback != readback {
                lastLayoutReadback = readback
                CameraDiagnostics.shared.record("multicam_preview_layout_readback", fields: [
                    "automatically_tiles": "true",
                    "capture_layout": configuration.mode.rawValue,
                    "presentation_layout": presentationLayoutMode.rawValue,
                    "canvas": String(describing: bounds),
                    "front_frame": String(describing: front),
                    "back_frame": String(describing: back),
                    "fills_all_panes": String(fillsPreviewBounds),
                    "horizon_lock": horizonLockMode.rawValue
                ])
            }
        } else {
            lastLayoutReadback = nil
        }
        onPaneFramesChanged?(frames)
        // HUDVPT1009: native conversion includes the source mounting, applied
        // rotation and video gravity; controls/pane bounds include letterboxing.
        if let onVideoFramesChanged {
            let imageFrames = Dictionary(uniqueKeysWithValues: MultiCamPreviewPane.allCases.compactMap { pane -> (MultiCamPreviewPane, CGRect)? in
                let preview = pane == .front ? frontLayer : backLayer
                let paneBounds = frames[pane] ?? .zero
                if horizonLockMode.isEnabled { return (pane, paneBounds) }
                guard preview.connection != nil else { return nil }
                let image = preview.layerRectConverted(fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1))
                let visible = preview.convert(image, to: layer).intersection(paneBounds)
                return visible.isNull || visible.isEmpty ? nil : (pane, visible)
            })
            onVideoFramesChanged(imageFrames)
        }
    }

    private lazy var frontLayerView = PreviewLayerContainer(layer: frontLayer)
    private lazy var backLayerView = PreviewLayerContainer(layer: backLayer)
    private lazy var frontGestureTarget = UIAccessibilityElement(accessibilityContainer: self)
    private lazy var backGestureTarget = UIAccessibilityElement(accessibilityContainer: self)

    private func container(for pane: MultiCamPreviewPane) -> PreviewLayerContainer {
        pane == .front ? frontLayerView : backLayerView
    }

    private func effectiveGridPreset(
        for pane: MultiCamPreviewPane,
        pipPane: MultiCamPreviewPane?
    ) -> CameraGridPreset {
        let preset = pane == .front
            ? configuration.resolvedFrontGridPreset
            : configuration.resolvedBackGridPreset
        guard preset.isVisible,
              pane == pipPane,
              configuration.pipMask == .circle else { return preset }
        return .centerCross
    }

    private func effectiveGridLayers(
        for pane: MultiCamPreviewPane,
        pipPane: MultiCamPreviewPane?
    ) -> [CameraGridLayer] {
        guard pane == pipPane,
              configuration.pipMask == .circle,
              let layer = configuredGridLayers.first else { return configuredGridLayers }
        return [CameraGridLayer(
            id: layer.id,
            preset: .centerCross,
            strokeStyle: layer.strokeStyle,
            isVisible: layer.isVisible
        )]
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
        if let customization, customization.enabled.contains("multi") {
            return Dictionary(uniqueKeysWithValues: [MultiCamPreviewPane.front, .back].enumerated().map { index, pane in
                let fallback = CGRect(x: bounds.width * CGFloat(index) * 0.35, y: bounds.height * CGFloat(index) * 0.25,
                                      width: bounds.width * 0.65, height: bounds.height * 0.65)
                return (pane, customization.frame(pane.rawValue, key: "multi", fallback: fallback,
                    bounds: bounds, aspect: outputAspectRatio(for: pane) ?? 9.0 / 16.0))
            })
        }
        switch presentationLayoutMode {
        case .pictureInPicture:
            if let freePiPLayout {
                return [
                    configuration.mainPane: freePiPLayout.main,
                    configuration.mainPane.opposite: freePiPLayout.pipFrame(
                        configuration.pipRect, mask: configuration.pipMask ?? .roundedRectangle,
                        outputAspectRatio: outputAspectRatio(for: configuration.mainPane.opposite))
                ]
            }
            let mainFrame = bounds
            // FIX26-1028 (#8): the view runs full-bleed, so a PiP near the top sat under the
            // Dynamic Island and the display corners and looked cut. The PiP lives in the
            // safe-area canvas; the main pane still fills the whole view.
            let pipFrame = configuration.pipRect.resolvedPiP(
                in: pipCanvas,
                mask: configuration.pipMask ?? .roundedRectangle,
                outputAspectRatio: outputAspectRatio(for: configuration.mainPane.opposite),
                referenceCanvasAspectRatio: configuration.pipReferenceCanvasAspectRatio
            )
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

    private func outputAspectRatio(for pane: MultiCamPreviewPane) -> CGFloat? {
        let size: CGSize?
        switch pane {
        case .front:
            size = frontOutputSize
        case .back:
            size = backOutputSize
        }
        // MCROTA1009: logical dimensions use the preview canvas orientation,
        // independently of the saved raster and the sensor's mounting angle.
        let outputRotation = pane == .front ? frontOutputRotation : backOutputRotation
        return MultiCamPreviewNormalizedRect.rotatedOutputAspectRatio(
            sourceSize: size,
            rotationAngle: CGFloat(MultiCamPreviewRotationPolicy.deviceAngle(
                captureAngle: Double(rotationAngle),
                paneOverride: outputRotation.map { Double($0) },
                fixedCanvasAngle: fixedCanvasPreviewRotation.map { Double($0) }
            ))
        )
    }

    private func resolvedPreviewRotation(for position: AVCaptureDevice.Position) -> CGFloat {
        let driver = position == .front ? frontSensorDriver : backSensorDriver
        let explicitOutputRotation = position == .front ? frontOutputRotation : backOutputRotation
        let sensorAngle = driver?.previewOrientationTargetSnapshot.map {
            CGFloat($0.previewRotationDegrees)
        }
        let coordinatorAngle = rotationCoordinators[position]?.videoRotationAngleForHorizonLevelCapture
        // ROTAUT1005: the service already resolved Auto/manual for this
        // physical sensor. Raw menu angles must not override its mounting map.
        return sensorAngle
            ?? explicitOutputRotation
            ?? (usesHorizonLevelRotation ? coordinatorAngle : nil)
            ?? rotationAngle
    }

    private func splitFrames(in bounds: CGRect, mainFraction: CGFloat) -> [MultiCamPreviewPane: CGRect] {
        let frames = DualPreviewTilingGeometry.frames(
            in: bounds, mainFraction: mainFraction, spacing: configuration.paneSpacing
        )
        return [configuration.mainPane: frames.main, configuration.mainPane.opposite: frames.secondary]
    }

    private func pipCornerRadius(for bounds: CGRect) -> CGFloat {
        configuration.pipMask == .circle
            ? min(bounds.width, bounds.height) / 2
            : configuration.pipCornerRadius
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

    @objc private func handlePaneTap(_ recognizer: UITapGestureRecognizer) {
        let location = recognizer.location(in: self)
        let frames = paneFrames(in: bounds)
        let pane: MultiCamPreviewPane?
        if let customization, customization.enabled.contains("multi") {
            guard !customization.editing else { return }
            pane = [MultiCamPreviewPane.front, .back].sorted {
                customization.zIndex($0.rawValue, key: "multi") > customization.zIndex($1.rawValue, key: "multi")
            }.first { frames[$0]?.contains(location) == true }
        } else if presentationLayoutMode == .pictureInPicture,
           frames[configuration.mainPane.opposite]?.contains(location) == true {
            pane = pipContains(location) ? configuration.mainPane.opposite : configuration.mainPane
        } else if frames[configuration.mainPane]?.contains(location) == true {
            pane = configuration.mainPane
        } else {
            pane = frames.first(where: { $0.value.contains(location) })?.key
        }
        guard let pane else { return }
        setActivePane(pane)
        let paneView = container(for: pane)
        let localPoint = convert(location, to: paneView)
        let layer = pane == .front ? frontLayer : backLayer
        let videoRect = layer.layerRectConverted(
            fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1)
        )
        guard paneView.bounds.width > 0,
              paneView.bounds.height > 0,
              videoRect.contains(localPoint) else { return }
        setFocusPoint(
            CGPoint(
                x: localPoint.x / paneView.bounds.width,
                y: localPoint.y / paneView.bounds.height
            ),
            for: pane
        )
        onFocusRequested?(pane, layer.captureDevicePointConverted(fromLayerPoint: localPoint))
    }

    @objc private func handlePiPPan(_ recognizer: UIPanGestureRecognizer) {
        guard presentationLayoutMode == .pictureInPicture else { return }
        let pipPane = configuration.mainPane.opposite
        switch recognizer.state {
        case .began where freePiPLayout != nil:
            pipPanStartRect = configuration.pipRect
        case .changed where freePiPLayout != nil:
            guard let start = pipPanStartRect, let free = freePiPLayout else { return }
            var updated = configuration
            let mask = configuration.pipMask ?? .roundedRectangle
            // WGSNAP1031: weak magnet onto the layout grid.
            let translation = recognizer.translation(in: self)
            let snapped = FloatingWidgetSnap.snappedTranslation(
                CGSize(width: translation.x, height: translation.y),
                frame: free.pipFrame(start, mask: mask, outputAspectRatio: outputAspectRatio(for: pipPane)),
                in: free.canvas)
            updated.pipRect = free.moved(start, by: CGPoint(x: snapped.width, y: snapped.height),
                mask: mask, outputAspectRatio: outputAspectRatio(for: pipPane))
            configuration = updated
            setNeedsLayout()
            onConfigurationChanged?(updated)
        case .began:
            guard pipCanvas.width > 0, pipCanvas.height > 0 else { return }
            pipPanStartRect = configuration.pipRect.resizedPiP(
                in: pipCanvas, scale: 1, mask: configuration.pipMask ?? .roundedRectangle,
                outputAspectRatio: outputAspectRatio(for: pipPane),
                referenceCanvasAspectRatio: configuration.pipReferenceCanvasAspectRatio)
            if let start = pipPanStartRect { configuration.pipRect = start }
            configuration.pipReferenceCanvasAspectRatio = pipCanvas.width / pipCanvas.height
        case .changed:
            guard let start = pipPanStartRect, pipCanvas.width > 0, pipCanvas.height > 0 else { return }
            let translation = recognizer.translation(in: self)
            var updated = configuration
            // PIPMAX1003: simultaneous pan must not overwrite the pinch's current size.
            let width = configuration.pipRect.width
            let height = configuration.pipRect.height
            updated.pipRect = MultiCamPreviewNormalizedRect(
                x: start.x + start.width / 2 + translation.x / pipCanvas.width - width / 2,
                y: start.y + start.height / 2 + translation.y / pipCanvas.height - height / 2,
                width: width,
                height: height
            ).clamped(minimumSize: .zero)
            configuration = updated
            setNeedsLayout()
            onConfigurationChanged?(updated)
        case .ended, .cancelled, .failed:
            pipPanStartRect = nil
        default:
            break
        }
        if recognizer.state == .began || recognizer.state == .changed {
            setActivePane(pipPane)
        }
    }

    @objc private func handlePiPPinch(_ recognizer: UIPinchGestureRecognizer) {
        guard presentationLayoutMode == .pictureInPicture else { return }
        switch recognizer.state {
        case .began:
            guard pipCanvas.width > 0, pipCanvas.height > 0 else { return }
            pipPinchStartRect = freePiPLayout != nil ? configuration.pipRect : configuration.pipRect.resizedPiP(
                in: pipCanvas, scale: 1, mask: configuration.pipMask ?? .roundedRectangle,
                outputAspectRatio: outputAspectRatio(for: configuration.mainPane.opposite),
                referenceCanvasAspectRatio: configuration.pipReferenceCanvasAspectRatio)
        case .changed:
            guard let start = pipPinchStartRect else { return }
            var updated = configuration
            if let free = freePiPLayout {
                updated.pipRect = free.resized(configuration.pipRect, scale: recognizer.scale,
                    mask: configuration.pipMask ?? .roundedRectangle,
                    outputAspectRatio: outputAspectRatio(for: configuration.mainPane.opposite),
                    startSize: CGSize(width: start.width, height: start.height))
                configuration = updated
                setNeedsLayout()
                onConfigurationChanged?(updated)
                return
            }
            // PIPMAX1003: the visible mask reaches the first canvas edge without changing aspect.
            updated.pipRect = start.resizedPiP(
                in: pipCanvas, scale: recognizer.scale,
                mask: configuration.pipMask ?? .roundedRectangle,
                outputAspectRatio: outputAspectRatio(for: configuration.mainPane.opposite)
            )
            updated.pipReferenceCanvasAspectRatio = pipCanvas.width / pipCanvas.height
            configuration = updated
            setNeedsLayout()
            onConfigurationChanged?(updated)
        case .ended, .cancelled, .failed:
            pipPinchStartRect = nil
        default:
            break
        }
    }

    // CRTPIP1028: the free-PiP view spans the screen; outside its two panes it lets touches
    // reach the prompter and controls underneath.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard let freePiPLayout else { return super.point(inside: point, with: event) }
        return freePiPLayout.main.contains(point) || pipContains(point)
    }

    private func pipContains(_ point: CGPoint) -> Bool {
        guard let frame = paneFrames(in: bounds)[configuration.mainPane.opposite],
              frame.contains(point) else { return false }
        guard configuration.pipMask == .circle else { return true }
        let radius = min(frame.width, frame.height) / 2
        guard radius > 0 else { return false }
        let dx = point.x - frame.midX
        let dy = point.y - frame.midY
        return (dx * dx) + (dy * dy) <= radius * radius
    }

    private func setupLayers() {
        backgroundColor = .black
        addSubview(backLayerView)
        addSubview(frontLayerView)
        frontLayerView.backgroundColor = .black
        backLayerView.backgroundColor = .black
    }

    private func disconnectPreviewLayers() {
        previewConnectionGeneration = nil
        previewConnectionCaptureGeneration = nil
        let previousTask = previewConnectionTask
        previewConnectionTask = nil
        let previousAttachmentID = previewConnectionAttachmentID
        previewConnectionAttachmentID = nil
        previousTask?.cancel()
        guard let captureSessionCoordinator,
              previousTask != nil || previousAttachmentID != nil else { return }
        Task { @MainActor [previewService, captureSessionCoordinator] in
            await previousTask?.value
            guard let previousAttachmentID else { return }
            await Self.detachPreviewAttachment(
                previousAttachmentID,
                service: previewService,
                coordinator: captureSessionCoordinator
            )
        }
    }

    private static func detachPreviewAttachment(
        _ attachmentID: UUID,
        service: MultiCamCaptureService,
        coordinator: CaptureSessionCoordinator
    ) async {
        let snapshot = await coordinator.snapshot()
        guard let plan = snapshot.plan,
              plan.signature.family == .multiCam else { return }
        _ = try? await coordinator.performGraphOperation(
            expectedFamily: .multiCam,
            generation: plan.generation
        ) { lease in
            try await lease.checkpoint()
            await service.detachPreviewConnections(attachmentID: attachmentID)
        }
    }

    func disconnect() {
        disconnectPreviewLayers()
        frontPerformancePreviewObservation = nil
        backPerformancePreviewObservation = nil
        CameraPerformanceProbe.shared.setPreviewing(false, route: "multicam.front")
        CameraPerformanceProbe.shared.setPreviewing(false, route: "multicam.back")
        invalidateRotationCoordinators()
        bindSensorDrivers(front: nil, back: nil)
        frontLUTView?.disconnect()
        backLUTView?.disconnect()
        frontLUTView?.removeFromSuperview()
        backLUTView?.removeFromSuperview()
        frontLUTView = nil
        backLUTView = nil
        session = nil
        previewConnectionStates.removeAll()
    }

    private func bindSensorDrivers(
        front: CameraSensorDriver?,
        back: CameraSensorDriver?
    ) {
        if frontSensorDriver !== front {
            if let frontOrientationObserverID {
                frontSensorDriver?.removePreviewOrientationObserver(frontOrientationObserverID)
            }
            frontSensorDriver = front
            frontOrientationObserverID = nil
            if let front {
                let id = UUID()
                frontOrientationObserverID = id
                front.addPreviewOrientationObserver(id) { [weak self] in
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.updateConnection(self.frontLayer, position: .front)
                        self.setNeedsLayout()
                    }
                }
            }
        }
        if backSensorDriver !== back {
            if let backOrientationObserverID {
                backSensorDriver?.removePreviewOrientationObserver(backOrientationObserverID)
            }
            backSensorDriver = back
            backOrientationObserverID = nil
            if let back {
                let id = UUID()
                backOrientationObserverID = id
                back.addPreviewOrientationObserver(id) { [weak self] in
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.updateConnection(self.backLayer, position: .back)
                        self.setNeedsLayout()
                    }
                }
            }
        }
    }

    private func reportPreviewConnection(
        _ state: PreviewConnectionState,
        position: AVCaptureDevice.Position,
        session: AVCaptureMultiCamSession,
        graphGeneration: Int,
        elapsedMilliseconds: Double? = nil
    ) {
        guard previewConnectionStates[position] != state else { return }
        previewConnectionStates[position] = state
        let event = switch state {
        case .cannotAdd: "multicam_preview_connection_failed"
        case .connected: "multicam_preview_connection_added"
        }
        let previewLayer = position == .front ? frontLayer : backLayer
        var fields: [String: String] = [
            "position": position == .front ? "front" : "back",
            "graph_generation": String(graphGeneration),
            "layer_has_session": String(previewLayer.session === session),
            "layer_is_previewing": String(previewLayer.isPreviewing),
            "connection_available": String(previewLayer.connection != nil),
            "connection_enabled": String(previewLayer.connection?.isEnabled ?? false),
            "layer_bounds": "\(Int(previewLayer.bounds.width.rounded()))x"
                + "\(Int(previewLayer.bounds.height.rounded()))"
        ]
        if let elapsedMilliseconds {
            fields["elapsed_milliseconds"] = String(format: "%.3f", elapsedMilliseconds)
        }
        // HANG1026B: `isRunning`, `inputs` and `connections` all take the session
        // lock, which the capture actor holds for the whole of `startRunning()`.
        // This runs on the main thread from a connection/layout update, so the
        // session is read off it and the row is recorded from that queue.
        DispatchQueue.global(qos: .utility).async { [weak session] in
            var payload = fields
            payload["session_running"] = String(session?.isRunning ?? false)
            payload["input_count"] = String(session?.inputs.count ?? 0)
            payload["connection_count"] = String(session?.connections.count ?? 0)
            CameraDiagnostics.shared.record(event, fields: payload)
        }
    }

    private func updateConnection(
        _ layer: AVCaptureVideoPreviewLayer,
        position: AVCaptureDevice.Position
    ) {
        guard let connection = layer.connection else { return }
        // GRIDNIGHT1112: the picture's place in the pane follows the rotation, and the grid follows the picture.
        defer { (position == .front ? frontLayerView : backLayerView).setNeedsLayout() }
        let driver = position == .front ? frontSensorDriver : backSensorDriver
        let resolvedAngle = resolvedPreviewRotation(for: position)
        let resolvedMirroring = driver?.previewOrientationTargetSnapshot?.mirror
            ?? driver?.orientationResolutionSnapshot?.mirror
            ?? (position == .front)
        if connection.isVideoRotationAngleSupported(resolvedAngle) {
            connection.videoRotationAngle = resolvedAngle
        }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = resolvedMirroring
        }
        guard !connection.isVideoRotationAngleSupported(resolvedAngle) else { return }
        let fallbackAngle: CGFloat = bounds.height > bounds.width ? 90 : 0
        guard connection.isVideoRotationAngleSupported(fallbackAngle) else {
            CameraDiagnostics.shared.record("multicam_preview_rotation_unsupported", fields: [
                "requested_angle": String(describing: resolvedAngle),
                "fallback_angle": String(describing: fallbackAngle),
                "preview_width": String(describing: bounds.width),
                "preview_height": String(describing: bounds.height)
            ])
            return
        }
        connection.videoRotationAngle = fallbackAngle
        CameraDiagnostics.shared.record("multicam_preview_rotation_fallback", fields: [
            "requested_angle": String(describing: resolvedAngle),
            "applied_angle": String(describing: fallbackAngle),
            "preview_width": String(describing: bounds.width),
            "preview_height": String(describing: bounds.height)
        ])
    }

    private func configureRotationCoordinator(
        device: AVCaptureDevice?,
        layer: AVCaptureVideoPreviewLayer,
        position: AVCaptureDevice.Position
    ) {
        guard let device else { return }
        if let current = rotationCoordinators[position],
           current.device === device {
            return
        }
        rotationObservations[position]?.invalidate()
        // The service's per-sensor target remains the source of truth. This
        // coordinator is only a fallback before that target is available.
        let coordinator = AVCaptureDevice.RotationCoordinator(
            device: device,
            previewLayer: nil
        )
        rotationCoordinators[position] = coordinator
        rotationObservations[position] = coordinator.observe(
            \.videoRotationAngleForHorizonLevelCapture,
            options: [.initial, .new]
        ) { [weak self, weak layer] _, _ in
            guard let self, let layer else { return }
            self.updateConnection(layer, position: position)
            self.setNeedsLayout()
        }
    }

    private func invalidateRotationCoordinators() {
        rotationObservations.values.forEach { $0.invalidate() }
        rotationObservations.removeAll(keepingCapacity: false)
        rotationCoordinators.removeAll(keepingCapacity: false)
    }

    private final class PreviewLayerContainer: UIView {
        private let photoLayer = CALayer()
        private let gridLayer = CAShapeLayer()
        private let overlayLayer = CAShapeLayer()
        private let focusLayer = CAShapeLayer()
        private weak var contentOverlay: UIView?
        /// Rotation of the displayed sensor frame about the pane centre (radians, clockwise positive).
        var levelRotation: CGFloat = 0 { didSet { if levelRotation != oldValue { applyLevelTransform() } } }
        /// Magnification of the rotated frame ("Cropped view").
        var levelZoom: CGFloat = 1 { didSet { if levelZoom != oldValue { applyLevelTransform() } } }

        private func applyLevelTransform() {
            guard let contentOverlay else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            contentOverlay.transform = CGAffineTransform(rotationAngle: levelRotation).scaledBy(x: levelZoom, y: levelZoom)
            CATransaction.commit()
        }
        var gridPreset = CameraGridPreset.off {
            didSet {
                gridLayer.isHidden = gridLayers.isEmpty && !gridPreset.isVisible
                if gridLayer.isHidden { gridLayer.path = nil }
                setNeedsLayout()
                layoutIfNeeded()
            }
        }
        var gridLayers: [CameraGridLayer] = [] {
            didSet {
                gridLayer.isHidden = gridLayers.isEmpty && !gridPreset.isVisible
                if gridLayer.isHidden { gridLayer.path = nil }
                setNeedsLayout()
                layoutIfNeeded()
            }
        }
        var overlayDocument: OverlayVectorDocument? {
            didSet {
                overlayLayer.isHidden = overlayDocument?.isEmpty != false
                if overlayLayer.isHidden { overlayLayer.path = nil }
                setNeedsLayout()
                layoutIfNeeded()
            }
        }
        var overlayPhoto: CGImage? {
            didSet {
                photoLayer.contents = overlayPhoto
                photoLayer.isHidden = overlayPhoto == nil
                setNeedsLayout()
            }
        }

        private weak var videoLayer: AVCaptureVideoPreviewLayer?

        /// GRIDNIGHT1112: where the camera picture is inside the pane. A pane that fits its picture (Equal Split,
        /// Speaker, a phone held sideways) shows black bars; the grid and overlay belong on the picture, not the bars.
        private var visibleVideoRect: CGRect {
            guard contentOverlay == nil, let videoLayer, videoLayer.connection != nil else { return bounds }
            let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
            let rect = layer.convert(videoLayer.layerRectConverted(fromMetadataOutputRect: unit), from: videoLayer)
            guard rect.width.isFinite, rect.height.isFinite, rect.width > 1, rect.height > 1 else { return bounds }
            let visible = rect.intersection(bounds)
            return visible.isNull || visible.width < 1 || visible.height < 1 ? bounds : visible
        }

        init(layer: AVCaptureVideoPreviewLayer) {
            super.init(frame: .zero)
            videoLayer = layer
            self.layer.addSublayer(layer)
            photoLayer.contentsGravity = .resizeAspect
            photoLayer.opacity = Float(CameraFramingOverlay.overlayPhotoOpacity)
            photoLayer.isHidden = true
            self.layer.addSublayer(photoLayer)
            gridLayer.fillColor = UIColor.clear.cgColor
            applyGridStrokeStyle(gridLayer)
            gridLayer.isHidden = true
            self.layer.addSublayer(gridLayer)
            overlayLayer.fillColor = UIColor.clear.cgColor
            overlayLayer.isHidden = true
            self.layer.addSublayer(overlayLayer)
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
            if let contentOverlay {
                contentOverlay.transform = .identity
                contentOverlay.frame = bounds
                contentOverlay.transform = CGAffineTransform(rotationAngle: levelRotation).scaledBy(x: levelZoom, y: levelZoom)
            }
            let picture = visibleVideoRect
            let local = CGRect(origin: .zero, size: picture.size)
            photoLayer.frame = picture
            gridLayer.frame = picture
            let drawnLayers = gridLayers.isEmpty
                ? (gridPreset.isVisible ? [CameraGridLayer(id: "legacy-grid", preset: gridPreset)] : [])
                : gridLayers
            gridLayer.path = cameraGridBezierPath(drawnLayers, in: picture.size).cgPath
            gridLayer.isHidden = gridLayer.path == nil || (gridLayers.isEmpty && !gridPreset.isVisible)
            applyGridStrokeStyle(gridLayer, style: drawnLayers.first?.displayStrokeStyle ?? .defaultGrid)
            overlayLayer.frame = picture
            // OVLPROP1112: a pane keeps the overlay's own proportions.
            applyOverlayDocument(overlayDocument, to: overlayLayer, in: overlayDocument.map {
                CameraFramingOverlay.proportionalOverlayRect(for: $0, in: local)
            } ?? local)
        }

        func installContentOverlay(_ overlay: UIView) {
            contentOverlay?.removeFromSuperview()
            contentOverlay = overlay
            addSubview(overlay)
            layer.addSublayer(photoLayer)
            layer.addSublayer(gridLayer)
            layer.addSublayer(overlayLayer)
            layer.addSublayer(focusLayer)
            setNeedsLayout()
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
        guard presentationLayoutMode == .pictureInPicture else {
            return gestureRecognizer === paneTapRecognizer
        }
        if gestureRecognizer === pipPanRecognizer || gestureRecognizer === pipPinchRecognizer {
            if customization?.enabled.contains("multi") == true { return false }
            // PIPMAX1003: pinch can start at the mask's bounding corners, including a circle's clear corners.
            if gestureRecognizer === pipPinchRecognizer {
                return paneFrames(in: bounds)[configuration.mainPane.opposite]?
                    .contains(touch.location(in: self)) == true
            }
            return pipContains(touch.location(in: self))
        }
        return true
    }
}
