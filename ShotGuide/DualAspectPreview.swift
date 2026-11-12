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

// REFSPLIT1112: the Dual Aspect preview, moved out of CameraPreview.swift unchanged.

struct DualAspectPreview: UIViewRepresentable {
    @EnvironmentObject private var customization: CameraPreviewCustomization
    let sensorDriver: CameraSensorDriver
    let secondarySensorDriver: CameraSensorDriver?
    let gridLayers: [CameraGridLayer]
    let overlayDocument: OverlayVectorDocument?
    let overlayPhoto: CGImage?
    let lutItem: CameraLUTItem?
    let lutIntensity: Double
    let rotationAngle: CGFloat
    let recordingRotationDegrees: CGFloat?
    let configuration: DualAspectPreviewConfiguration
    let isInteractionEnabled: Bool
    let onConfigurationChanged: (DualAspectPreviewConfiguration) -> Void
    let onLayoutChanged: ((DualAspectPreviewLayout) -> Void)?
    let onFocusRequested: ((DualAspectPreviewPane, CGPoint) -> Void)?
    /// DAPANE1107: the phone is held sideways on the fixed portrait canvas.
    let landscapeCanvas: Bool

    init(
        sensorDriver: CameraSensorDriver,
        secondarySensorDriver: CameraSensorDriver? = nil,
        gridPreset: CameraGridPreset = .off,
        gridLayers: [CameraGridLayer]? = nil,
        overlayDocument: OverlayVectorDocument? = nil,
        overlayPhoto: CGImage? = nil,
        lutItem: CameraLUTItem? = nil,
        lutIntensity: Double = 1,
        rotationAngle: CGFloat = 90,
        recordingRotationDegrees: CGFloat? = nil,
        configuration: DualAspectPreviewConfiguration,
        isInteractionEnabled: Bool = true,
        onConfigurationChanged: @escaping (DualAspectPreviewConfiguration) -> Void,
        onLayoutChanged: ((DualAspectPreviewLayout) -> Void)? = nil,
        onFocusRequested: ((DualAspectPreviewPane, CGPoint) -> Void)? = nil,
        landscapeCanvas: Bool = false
    ) {
        self.landscapeCanvas = landscapeCanvas
        self.sensorDriver = sensorDriver
        self.secondarySensorDriver = secondarySensorDriver
        self.gridLayers = gridLayers ?? (gridPreset.isVisible
            ? [CameraGridLayer(id: "legacy-grid", preset: gridPreset)]
            : [])
        self.overlayDocument = overlayDocument
        self.overlayPhoto = overlayPhoto
        self.lutItem = lutItem
        self.lutIntensity = lutIntensity
        self.rotationAngle = rotationAngle
        self.recordingRotationDegrees = recordingRotationDegrees
        self.configuration = configuration
        self.isInteractionEnabled = isInteractionEnabled
        self.onConfigurationChanged = onConfigurationChanged
        self.onLayoutChanged = onLayoutChanged
        self.onFocusRequested = onFocusRequested
    }

    init(
        sensorDriver: CameraSensorDriver,
        secondarySensorDriver: CameraSensorDriver? = nil,
        gridEnabled: Bool,
        rotationAngle: CGFloat = 90,
        recordingRotationDegrees: CGFloat? = nil,
        configuration: DualAspectPreviewConfiguration,
        onConfigurationChanged: @escaping (DualAspectPreviewConfiguration) -> Void
    ) {
        self.init(
            sensorDriver: sensorDriver,
            secondarySensorDriver: secondarySensorDriver,
            gridPreset: gridEnabled ? .thirds : .off,
            gridLayers: nil,
            overlayDocument: nil,
            overlayPhoto: nil,
            rotationAngle: rotationAngle,
            recordingRotationDegrees: recordingRotationDegrees,
            configuration: configuration,
            onConfigurationChanged: onConfigurationChanged
        )
    }

    func makeUIView(context: Context) -> DualAspectPreviewView {
        let view = DualAspectPreviewView(frame: .zero)
        apply(to: view)
        return view
    }

    func updateUIView(_ uiView: DualAspectPreviewView, context: Context) {
        apply(to: uiView)
        uiView.setNeedsLayout()
    }

    /// REVTOP1027: make and update push the same state, so they share one body.
    private func apply(to view: DualAspectPreviewView) {
        view.customization = customization
        view.onConfigurationChanged = onConfigurationChanged
        view.onLayoutChanged = onLayoutChanged
        view.onFocusRequested = onFocusRequested
        view.landscapeCanvas = landscapeCanvas
        view.configure(
            sensorDriver: sensorDriver,
            secondarySensorDriver: secondarySensorDriver,
            gridLayers: gridLayers,
            overlayDocument: overlayDocument,
            overlayPhoto: overlayPhoto,
            lutItem: lutItem,
            lutIntensity: lutIntensity,
            rotationAngle: rotationAngle,
            recordingRotationDegrees: recordingRotationDegrees,
            configuration: configuration,
            isInteractionEnabled: isInteractionEnabled
        )
    }

    static func dismantleUIView(_ uiView: DualAspectPreviewView, coordinator: ()) {
        uiView.disconnect()
    }
}

final class DualAspectPreviewView: UIView {
    var customization: CameraPreviewCustomization?
    /// DAPANE1107 (user: held sideways, the Vertical box looked wide while the saved file is 9:16): the
    /// screen keeps a portrait canvas and only the controls turn, so with the phone sideways each box takes
    /// the other canvas shape. The Vertical box then looks tall and the Horizontal box wide, like the files.
    var landscapeCanvas = false {
        didSet { if oldValue != landscapeCanvas { setNeedsLayout() } }
    }

    private let renderer: DualAspectMetalRenderer
    private let driverLock = NSLock()
    private var displaySupportsEDR = false
    private let verticalPane: AspectPreviewPane
    private let horizontalPane: AspectPreviewPane
    private let sharedDimmingView = CropDimmingView()
    private let verticalFrameGuide = CropFrameGuideView()
    private let horizontalFrameGuide = CropFrameGuideView()
    private weak var verticalSensorDriver: CameraSensorDriver?
    private weak var horizontalSensorDriver: CameraSensorDriver?
    private var verticalFrameHandlerID: UUID?
    private var horizontalFrameHandlerID: UUID?
    private var frameDriverGeneration: UInt64 = 0
    private var reportedFirstFrame = false
    private var rotationAngle: CGFloat = 90
    private var sourceFramesNeedOrientation = false
    private var usesSharedSensor = true
    private var sharedSourceSize: CGSize?
    private var recordingRotationDegrees: CGFloat?
    private var isInteractionEnabled = true
    private var configuration = DualAspectPreviewConfiguration()
    var onConfigurationChanged: ((DualAspectPreviewConfiguration) -> Void)?
    var onLayoutChanged: ((DualAspectPreviewLayout) -> Void)?
    var onFocusRequested: ((DualAspectPreviewPane, CGPoint) -> Void)?

    override init(frame: CGRect) {
        let renderer = DualAspectMetalRenderer()
        self.renderer = renderer
        verticalPane = AspectPreviewPane(title: "9:16", ratio: 9.0 / 16.0, renderer: renderer)
        horizontalPane = AspectPreviewPane(title: "16:9", ratio: 16.0 / 9.0, renderer: renderer)
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
        verticalPane.accessibilityIdentifier = "shotguide.dualAspect.preview.vertical"
        horizontalPane.accessibilityIdentifier = "shotguide.dualAspect.preview.horizontal"
        addSubview(verticalPane)
        addSubview(sharedDimmingView)
        addSubview(horizontalPane)
        addSubview(verticalFrameGuide)
        addSubview(horizontalFrameGuide)
        verticalPane.onSourceSizeChanged = { [weak self] size in
            guard let self, usesSharedSensor, sharedSourceSize != size else { return }
            sharedSourceSize = size
            setNeedsLayout()
        }
        configureCropCallbacks()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        sensorDriver: CameraSensorDriver,
        secondarySensorDriver: CameraSensorDriver?,
        gridLayers: [CameraGridLayer],
        overlayDocument: OverlayVectorDocument?,
        overlayPhoto: CGImage?,
        lutItem: CameraLUTItem?,
        lutIntensity: Double,
        rotationAngle: CGFloat,
        recordingRotationDegrees: CGFloat?,
        configuration: DualAspectPreviewConfiguration,
        isInteractionEnabled: Bool
    ) {
        let horizontalDriver = secondarySensorDriver ?? sensorDriver
        let newUsesSharedSensor = configuration.lensConfiguration.sourcePolicy == .sharedSensorCrop
        let newSourceFramesNeedOrientation = secondarySensorDriver != nil
        driverLock.lock()
        let driverChanged = verticalSensorDriver !== sensorDriver
            || horizontalSensorDriver !== horizontalDriver
            || usesSharedSensor != newUsesSharedSensor
            || sourceFramesNeedOrientation != newSourceFramesNeedOrientation
        var generation: UInt64 = 0
        if driverChanged {
            frameDriverGeneration &+= 1
            generation = frameDriverGeneration
        }
        driverLock.unlock()
        if driverChanged {
            removeLiveFrameHandlers()
            driverLock.lock()
            verticalSensorDriver = sensorDriver
            horizontalSensorDriver = horizontalDriver
            usesSharedSensor = newUsesSharedSensor
            sharedSourceSize = nil
            driverLock.unlock()
        }
        verticalPane.gridLayers = gridLayers
        horizontalPane.gridLayers = gridLayers
        verticalPane.overlayDocument = overlayDocument
        horizontalPane.overlayDocument = overlayDocument
        verticalPane.overlayPhoto = overlayPhoto
        horizontalPane.overlayPhoto = overlayPhoto
        verticalPane.configureLUT(item: lutItem, intensity: lutIntensity)
        horizontalPane.configureLUT(item: lutItem, intensity: lutIntensity)
        driverLock.lock()
        self.rotationAngle = rotationAngle
        self.recordingRotationDegrees = recordingRotationDegrees
        self.isInteractionEnabled = isInteractionEnabled
        sourceFramesNeedOrientation = newSourceFramesNeedOrientation
        self.configuration = configuration
        if driverChanged { reportedFirstFrame = false }
        driverLock.unlock()
        if driverChanged {
            let sourceDriver = sensorDriver
            let verticalHandlerID = sourceDriver.addLiveFrameHandler { [weak self, weak sourceDriver] pixelBuffer, timestamp in
                guard let sourceDriver else { return }
                self?.display(
                    pixelBuffer,
                    timestamp: timestamp,
                    from: sourceDriver,
                    generation: generation,
                    in: .vertical
                )
            }
            driverLock.lock()
            let verticalAccepted = frameDriverGeneration == generation && verticalSensorDriver === sourceDriver
            if verticalAccepted { verticalFrameHandlerID = verticalHandlerID }
            driverLock.unlock()
            if !verticalAccepted { sourceDriver.removeLiveFrameHandler(verticalHandlerID) }

            if let secondarySensorDriver {
                let secondarySourceDriver = secondarySensorDriver
                let horizontalHandlerID = secondarySourceDriver.addLiveFrameHandler { [weak self, weak secondarySourceDriver] pixelBuffer, timestamp in
                    guard let secondarySourceDriver else { return }
                    self?.display(
                        pixelBuffer,
                        timestamp: timestamp,
                        from: secondarySourceDriver,
                        generation: generation,
                        in: .horizontal
                    )
                }
                driverLock.lock()
                let horizontalAccepted = frameDriverGeneration == generation
                    && horizontalSensorDriver === secondarySourceDriver
                if horizontalAccepted { horizontalFrameHandlerID = horizontalHandlerID }
                driverLock.unlock()
                if !horizontalAccepted { secondarySourceDriver.removeLiveFrameHandler(horizontalHandlerID) }
            }
        }
        verticalPane.isInteractionEnabled = isInteractionEnabled && configuration.sourceFraming != .fullView
        horizontalPane.isInteractionEnabled = isInteractionEnabled && configuration.sourceFraming != .fullView
        verticalPane.isFocusInteractionEnabled = isInteractionEnabled
        horizontalPane.isFocusInteractionEnabled = isInteractionEnabled
        verticalPane.showsTitle = !usesSharedSensor
        horizontalPane.showsTitle = !usesSharedSensor
        verticalPane.fillsAvailableBounds = false
        horizontalPane.showsContent = true
        verticalPane.sourceFraming = usesSharedSensor ? configuration.sourceFraming : nil
        horizontalPane.sourceFraming = usesSharedSensor ? configuration.sourceFraming : nil
        verticalPane.cropCenter = configuration.verticalCenter
        horizontalPane.cropCenter = configuration.appliedHorizontalCenter
        setNeedsLayout()
    }

    private func configureCropCallbacks() {
        verticalPane.onCropCenterChanged = { [weak self] center in
            guard let self else { return }
            configuration.verticalCenter = center.clamped()
            setNeedsLayout()
            onConfigurationChanged?(configuration)
        }
        horizontalPane.onCropCenterChanged = { [weak self] center in
            guard let self else { return }
            configuration.horizontalCenter = center.clamped()
            setNeedsLayout()
            onConfigurationChanged?(configuration)
        }
        verticalPane.onFocusRequested = { [weak self] point in
            self?.handleFocusTap(point, in: .vertical)
        }
        horizontalPane.onFocusRequested = { [weak self] point in
            self?.handleFocusTap(point, in: .horizontal)
        }
    }

    private func handleFocusTap(_ point: CGPoint, in pane: PreviewPane) {
        guard isInteractionEnabled, customization?.editing != true else { return }
        let focusPoint: CGPoint?
        let publicPane: DualAspectPreviewPane
        switch pane {
        case .vertical:
            focusPoint = verticalPane.focusDevicePoint(from: point)
            publicPane = .vertical
        case .horizontal:
            focusPoint = horizontalPane.focusDevicePoint(from: point)
            publicPane = .horizontal
        }
        guard let focusPoint else { return }
        onFocusRequested?(publicPane, focusPoint)
    }

    func disconnect() {
        driverLock.lock()
        frameDriverGeneration &+= 1
        driverLock.unlock()
        removeLiveFrameHandlers()
        driverLock.lock()
        verticalSensorDriver = nil
        horizontalSensorDriver = nil
        driverLock.unlock()
        verticalPane.flush()
        horizontalPane.flush()
    }

    deinit {
        removeLiveFrameHandlers()
    }

    private func removeLiveFrameHandlers() {
        driverLock.lock()
        let verticalDriver = verticalSensorDriver
        let horizontalDriver = horizontalSensorDriver
        let verticalHandlerID = verticalFrameHandlerID
        let horizontalHandlerID = horizontalFrameHandlerID
        verticalFrameHandlerID = nil
        horizontalFrameHandlerID = nil
        driverLock.unlock()
        if let verticalHandlerID {
            verticalDriver?.removeLiveFrameHandler(verticalHandlerID)
        }
        if let horizontalHandlerID,
           horizontalHandlerID != verticalHandlerID {
            horizontalDriver?.removeLiveFrameHandler(horizontalHandlerID)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let supportsEDR = (window?.windowScene?.screen.potentialEDRHeadroom ?? 1) > 1
        driverLock.lock()
        displaySupportsEDR = supportsEDR
        driverLock.unlock()
        verticalPane.flush()
        horizontalPane.flush()
    }

    private enum PreviewPane: Equatable { case vertical, horizontal }

    private func display(
        _ pixelBuffer: CVPixelBuffer,
        timestamp: CMTime,
        from sourceDriver: CameraSensorDriver,
        generation: UInt64,
        in pane: PreviewPane
    ) {
        driverLock.lock()
        let driverMatchesPane: Bool
        switch pane {
        case .vertical:
            driverMatchesPane = verticalSensorDriver === sourceDriver
        case .horizontal:
            driverMatchesPane = horizontalSensorDriver === sourceDriver
        }
        let isCurrentDriver = frameDriverGeneration == generation && driverMatchesPane
        guard isCurrentDriver else {
            driverLock.unlock()
            return
        }
        let currentSourceFramesNeedOrientation = sourceFramesNeedOrientation
        let currentRotationAngle = rotationAngle
        let currentUsesSharedSensor = usesSharedSensor
        let currentRecordingRotationDegrees = recordingRotationDegrees
        let currentConfiguration = configuration
        let supportsEDR = displaySupportsEDR
        driverLock.unlock()

        let colorProfile = CameraVideoColorProfile.read(from: pixelBuffer)
        let colorPlan = CameraPreviewDisplayColorPlan.resolve(
            profile: colorProfile, usesVideoColorProfile: true,
            supportsExtendedDynamicRangeContent: supportsEDR
        )
        let image = CameraPreviewDisplayColorPlan.previewImage(
            from: pixelBuffer, profile: colorProfile, toneMapHDRInput: colorPlan.toneMapHDRInput
        )
        let sensorRotationAngle = currentSourceFramesNeedOrientation
            ? CGFloat(
                sourceDriver.orientationResolutionSnapshot?.previewRotationDegrees
                    ?? Double(currentRotationAngle)
            )
            : currentRotationAngle
        var displayedImage = currentSourceFramesNeedOrientation
            ? Self.orientedImage(image, rotationAngle: sensorRotationAngle)
            : image
        let configurationPane: DualAspectPreviewPane = pane == .vertical ? .vertical : .horizontal
        let defaultOrientation: CameraPhysicalOrientation = pane == .vertical
            ? .portrait
            : .landscapeRight
        let orientationOffset = DualAspectFrameRotation.offset(
            orientation: currentConfiguration.orientation(for: configurationPane),
            defaultOrientation: defaultOrientation
        )
        let recordingRotationDegrees = currentUsesSharedSensor
            ? currentRecordingRotationDegrees.map {
                CGFloat($0) + CGFloat(orientationOffset)
            }
            : nil
        if recordingRotationDegrees == nil, orientationOffset != 0 {
            displayedImage = Self.orientedImage(
                displayedImage,
                rotationAngle: CGFloat(orientationOffset)
            )
        }
        if currentConfiguration.mirror(for: configurationPane) {
            displayedImage = Self.mirroredImage(displayedImage)
        }
        let focusRotationDegrees = (currentSourceFramesNeedOrientation ? sensorRotationAngle : 0)
            + (recordingRotationDegrees == nil ? CGFloat(orientationOffset) : 0)
        let focusMirrored = currentConfiguration.mirror(for: configurationPane)
        driverLock.lock()
        let stillMatchesPane: Bool
        switch pane {
        case .vertical:
            stillMatchesPane = verticalSensorDriver === sourceDriver
        case .horizontal:
            stillMatchesPane = horizontalSensorDriver === sourceDriver
        }
        let stillCurrentDriver = frameDriverGeneration == generation
            && stillMatchesPane
            && displaySupportsEDR == supportsEDR
        guard stillCurrentDriver else {
            driverLock.unlock()
            return
        }
        switch pane {
        case .vertical:
            verticalPane.display(
                displayedImage,
                timestamp: timestamp,
                colorProfile: colorProfile,
                colorPlan: colorPlan,
                presentationRotationDegrees: recordingRotationDegrees,
                focusRotationDegrees: focusRotationDegrees,
                focusMirrored: focusMirrored
            )
        case .horizontal:
            horizontalPane.display(
                displayedImage,
                timestamp: timestamp,
                colorProfile: colorProfile,
                colorPlan: colorPlan,
                presentationRotationDegrees: recordingRotationDegrees,
                focusRotationDegrees: focusRotationDegrees,
                focusMirrored: focusMirrored
            )
        }
        guard !reportedFirstFrame else {
            driverLock.unlock()
            return
        }
        reportedFirstFrame = true
        driverLock.unlock()
        CameraDiagnostics.shared.record("dual_aspect_preview_first_frame", fields: [
            "pts_seconds": String(CMTimeGetSeconds(timestamp)),
            "width": String(CVPixelBufferGetWidth(pixelBuffer)),
            "height": String(CVPixelBufferGetHeight(pixelBuffer)),
            "renderer": "metal_latest_frame"
        ])
    }

    private static func orientedImage(_ image: CIImage, rotationAngle: CGFloat) -> CIImage {
        let degrees = rotationAngle.truncatingRemainder(dividingBy: 360)
        guard degrees != 0 else { return image }
        let rotated = image.transformed(by: CGAffineTransform(
            rotationAngle: degrees * .pi / 180
        ))
        return rotated.transformed(by: CGAffineTransform(
            translationX: -rotated.extent.minX,
            y: -rotated.extent.minY
        ))
    }

    private static func mirroredImage(_ image: CIImage) -> CIImage {
        let extent = image.extent
        let mirrored = image.transformed(by: CGAffineTransform(
            translationX: extent.minX + extent.maxX,
            y: 0
        ).scaledBy(x: -1, y: 1))
        return mirrored.transformed(by: CGAffineTransform(
            translationX: -mirrored.extent.minX,
            y: -mirrored.extent.minY
        ))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let customization, customization.enabled.contains("aspect") {
            let base = DualAspectPreviewLayout.resolve(in: bounds, sharedSensor: false,
                                                       verticalPaneFirst: configuration.verticalPaneFirst)
            verticalPane.frame = customization.frame("vertical", key: "aspect", fallback: base.verticalFrame,
                bounds: bounds, aspect: 9.0 / 16.0)
            horizontalPane.frame = customization.frame("horizontal", key: "aspect", fallback: base.horizontalFrame,
                bounds: bounds, aspect: 16.0 / 9.0)
            verticalPane.contentVerticalAlignment = .center
            horizontalPane.contentVerticalAlignment = .center
            sharedDimmingView.isHidden = true
            verticalFrameGuide.isHidden = true
            horizontalFrameGuide.isHidden = true
            verticalPane.setNeedsLayout(); horizontalPane.setNeedsLayout()
            verticalPane.layoutIfNeeded(); horizontalPane.layoutIfNeeded()
            if customization.zIndex("vertical", key: "aspect") > customization.zIndex("horizontal", key: "aspect") {
                bringSubviewToFront(verticalPane)
            } else { bringSubviewToFront(horizontalPane) }
            onLayoutChanged?(DualAspectPreviewLayout(verticalFrame: verticalPane.frame, horizontalFrame: horizontalPane.frame))
            return
        }
        let usesRecordingFixedAspect = usesSharedSensor
        verticalPane.ratio = landscapeCanvas ? 16.0 / 9.0 : 9.0 / 16.0
        horizontalPane.ratio = landscapeCanvas ? 9.0 / 16.0 : 16.0 / 9.0
        let resolved = DualAspectPreviewLayout.resolve(
            in: bounds, sharedSensor: usesSharedSensor && !usesRecordingFixedAspect,
            verticalPaneFirst: landscapeCanvas ? !configuration.verticalPaneFirst : configuration.verticalPaneFirst,
            sourceSize: sharedSourceSize,
            verticalCenter: CGPoint(x: configuration.verticalCenter.x, y: configuration.verticalCenter.y),
            horizontalCenter: configuration.appliedHorizontalCenter.point
        )
        // Sideways, the Vertical box takes the short slot the resolver sizes for a wide image.
        let layout = landscapeCanvas
            ? DualAspectPreviewLayout(verticalFrame: resolved.horizontalFrame,
                                      horizontalFrame: resolved.verticalFrame,
                                      sourceFrame: resolved.sourceFrame)
            : resolved
        verticalPane.contentVerticalAlignment = usesSharedSensor && !usesRecordingFixedAspect
            ? .center
            : (configuration.verticalPaneFirst ? .bottom : .top)
        horizontalPane.contentVerticalAlignment = usesSharedSensor && !usesRecordingFixedAspect
            ? .center
            : (configuration.verticalPaneFirst ? .top : .bottom)
        verticalPane.frame = usesSharedSensor && !usesRecordingFixedAspect
            ? (layout.sourceFrame ?? bounds)
            : layout.verticalFrame
        horizontalPane.frame = layout.horizontalFrame
        verticalPane.cropGuideTravel = layout.sourceFrame.map {
            CGSize(width: max(0, $0.width - layout.verticalFrame.width),
                   height: max(0, $0.height - layout.verticalFrame.height))
        }
        horizontalPane.cropGuideTravel = layout.sourceFrame.map {
            CGSize(width: max(0, $0.width - layout.horizontalFrame.width),
                   height: max(0, $0.height - layout.horizontalFrame.height))
        }
        sharedDimmingView.frame = bounds
        sharedDimmingView.highlightedFrame = layout.horizontalFrame
        sharedDimmingView.isHidden = !usesSharedSensor || usesRecordingFixedAspect
        verticalFrameGuide.frame = layout.verticalFrame
        verticalFrameGuide.isHidden = !usesSharedSensor || usesRecordingFixedAspect
        horizontalFrameGuide.frame = layout.horizontalFrame
        horizontalFrameGuide.isHidden = !usesSharedSensor || usesRecordingFixedAspect
        verticalPane.setNeedsLayout()
        horizontalPane.setNeedsLayout()
        verticalPane.layoutIfNeeded()
        horizontalPane.layoutIfNeeded()
        onLayoutChanged?(DualAspectPreviewLayout(
            verticalFrame: usesSharedSensor && !usesRecordingFixedAspect
                ? layout.verticalFrame
                : verticalPane.convert(verticalPane.contentFrame, to: self),
            horizontalFrame: usesSharedSensor && !usesRecordingFixedAspect
                ? layout.horizontalFrame
                : horizontalPane.convert(horizontalPane.contentFrame, to: self),
            sourceFrame: layout.sourceFrame
        ))
    }

    private final class CropDimmingView: UIView {
        private let dimLayer = CAShapeLayer()
        var highlightedFrame = CGRect.zero {
            didSet { setNeedsLayout() }
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            dimLayer.fillColor = UIColor.black.withAlphaComponent(0.58).cgColor
            dimLayer.fillRule = .evenOdd
            layer.addSublayer(dimLayer)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            dimLayer.frame = bounds
            let path = UIBezierPath(rect: bounds)
            path.append(UIBezierPath(rect: highlightedFrame.intersection(bounds)))
            dimLayer.path = path.cgPath
        }
    }

    private final class CropFrameGuideView: UIView {
        private let borderLayer = CAShapeLayer()
        private let cornerLayer = CAShapeLayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            borderLayer.fillColor = UIColor.clear.cgColor
            borderLayer.strokeColor = UIColor.white.withAlphaComponent(0.44).cgColor
            borderLayer.lineWidth = 1
            cornerLayer.fillColor = UIColor.clear.cgColor
            cornerLayer.strokeColor = UIColor.white.cgColor
            cornerLayer.lineWidth = 3
            cornerLayer.lineCap = .square
            layer.addSublayer(borderLayer)
            layer.addSublayer(cornerLayer)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            let rect = bounds.insetBy(dx: 1.5, dy: 1.5)
            borderLayer.frame = bounds
            borderLayer.path = UIBezierPath(rect: rect).cgPath
            cornerLayer.frame = bounds
            let length = min(22, min(rect.width, rect.height) * 0.12)
            let path = UIBezierPath()
            for (corner, dx, dy) in [
                (CGPoint(x: rect.minX, y: rect.minY), length, length),
                (CGPoint(x: rect.maxX, y: rect.minY), -length, length),
                (CGPoint(x: rect.minX, y: rect.maxY), length, -length),
                (CGPoint(x: rect.maxX, y: rect.maxY), -length, -length)
            ] {
                path.move(to: CGPoint(x: corner.x + dx, y: corner.y))
                path.addLine(to: corner)
                path.addLine(to: CGPoint(x: corner.x, y: corner.y + dy))
            }
            cornerLayer.path = path.cgPath
        }
    }

    private final class DualAspectMetalRenderer {
        let device: MTLDevice?
        let context: CIContext?
        let commandQueue: MTLCommandQueue?
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)
            ?? CGColorSpaceCreateDeviceRGB()

        init() {
            // HWPATH-H3: shared device and realtime context; the command queue stays per renderer.
            let device = CameraGPUResources.shared?.device
            self.device = device
            context = device.map { _ in CameraGPUResources.context(.realtime) }
            commandQueue = CameraGPUResources.shared?.makeCommandQueue(label: "MultiCamPanePreview")
        }

        func render(
            _ source: CIImage,
            colorPlan: CameraPreviewDisplayColorPlan,
            lutItem: CameraLUTItem?,
            lutIntensity: Double,
            preparedLUTCube: CameraPreparedLUTCube?,
            cropCenter: DualAspectCropCenter,
            sourceFraming: DualAspectSourceFraming?,
            presentationRotationDegrees: CGFloat?,
            in view: MTKView,
            onCompleted: @escaping () -> Void
        ) -> Bool {
            let renderStart = CameraPerformanceProbe.enabled ? ProcessInfo.processInfo.systemUptime : nil
            let isHDR = colorPlan.usesExtendedDynamicRangeContent
            let outputSpace = CameraPreviewDisplayColorPlan.renderColorSpace(
                for: colorPlan, displayColorSpace: colorSpace,
                hdrColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3) ?? colorSpace
            )
            let pixelFormat: MTLPixelFormat = isHDR ? .rgba16Float : .bgra8Unorm
            if view.colorPixelFormat != pixelFormat {
                view.colorPixelFormat = pixelFormat
            }
            (view.layer as? CAMetalLayer)?.colorspace = outputSpace
            (view.layer as? CAMetalLayer)?.wantsExtendedDynamicRangeContent = isHDR
            guard let context,
                  let commandQueue,
                  let commandBuffer = commandQueue.makeCommandBuffer(),
                  let drawable = view.currentDrawable,
                  view.drawableSize.width > 0,
                  view.drawableSize.height > 0 else { return false }
            if let renderStart {
                CameraPerformanceProbe.shared.observePresentation(of: drawable, inputUptime: renderStart,
                    stage: .dualPreviewRenderToPresentation)
                commandBuffer.addCompletedHandler { completed in
                    guard completed.status == .completed, completed.gpuEndTime > completed.gpuStartTime else { return }
                    CameraPerformanceProbe.shared.recordLatency(.dualPreviewGPU,
                        milliseconds: (completed.gpuEndTime - completed.gpuStartTime) * 1_000)
                }
            }
            let destination = CGRect(origin: .zero, size: view.drawableSize)
            let filtered: CIImage
            if let lutItem {
                // LITE1103: the look renders at the size on screen, as in `LUTCameraPreviewView`.
                let shrink = max(destination.width / max(source.extent.width, 1), destination.height / max(source.extent.height, 1))
                let sized = shrink < 0.98 && CameraLUTFinish.finish(forIdentifier: lutItem.id)?.stylize == nil
                    ? source.transformed(by: CGAffineTransform(scaleX: shrink, y: shrink)) : source
                guard let image = CameraLUTRenderer.filteredImage(
                    sized,
                    item: lutItem,
                    intensity: lutIntensity,
                    colorContract: colorPlan.colorContract,
                    preparedCubeData: preparedLUTCube,
                    recipeTable: .whenReady
                ) else { return false }
                filtered = image
            } else {
                filtered = source
            }
            let sourceExtent = filtered.extent.integral
            let targetRatio = destination.width / destination.height
            let sourceRatio = sourceExtent.width / max(sourceExtent.height, 1)
            let cropSize: CGSize
            if sourceRatio > targetRatio {
                cropSize = CGSize(width: sourceExtent.height * targetRatio, height: sourceExtent.height)
            } else {
                cropSize = CGSize(width: sourceExtent.width, height: sourceExtent.width / targetRatio)
            }
            let overflowX = max(0, sourceExtent.width - cropSize.width)
            let overflowY = max(0, sourceExtent.height - cropSize.height)
            let cropRect = CGRect(
                x: sourceExtent.minX + overflowX * cropCenter.x,
                y: sourceExtent.minY + overflowY * cropCenter.y,
                width: cropSize.width,
                height: cropSize.height
            ).integral
            let preservesFullView = sourceFraming == .fullView
            let renderRect = sourceFraming.map { framing in
                DualAspectVideoProcessor.framedCropRect(source: sourceExtent, targetRatio: targetRatio, center: cropCenter.point, framing: framing)
            } ?? cropRect
            let cropped = filtered.cropped(to: renderRect)
            let normalized = cropped.transformed(by: CGAffineTransform(
                translationX: -renderRect.minX,
                y: -renderRect.minY
            ))
            if preservesFullView || presentationRotationDegrees != nil {
                let fitted = DualAspectVideoProcessor.aspectFitFrame(
                    normalized,
                    sourceSize: renderRect.size,
                    canvasSize: destination.size,
                    rotationDegrees: Double(presentationRotationDegrees ?? 0),
                    mirrored: false
                )
                context.render(
                    fitted,
                    to: drawable.texture,
                    commandBuffer: commandBuffer,
                    bounds: destination,
                    colorSpace: outputSpace
                )
                commandBuffer.present(drawable)
                commandBuffer.addCompletedHandler { _ in
                    onCompleted()
                }
                commandBuffer.commit()
                return true
            }
            let scaled = normalized.transformed(by: CGAffineTransform(
                scaleX: destination.width / max(renderRect.width, 1),
                y: destination.height / max(renderRect.height, 1)
            ))
            context.render(
                scaled,
                to: drawable.texture,
                commandBuffer: commandBuffer,
                bounds: destination,
                colorSpace: outputSpace
            )
            commandBuffer.present(drawable)
            commandBuffer.addCompletedHandler { _ in
                onCompleted()
            }
            commandBuffer.commit()
            return true
        }
    }

    private final class AspectPreviewPane: UIView, MTKViewDelegate {
        var onSourceSizeChanged: ((CGSize) -> Void)?
        var cropGuideTravel: CGSize?
        private let stateLock = NSLock()
        private let metalView: MTKView
        private let renderer: DualAspectMetalRenderer
        private let contentView = UIView()
        private let photoLayer = CALayer()
        private let gridLayer = CAShapeLayer()
        private let overlayLayer = CAShapeLayer()
        private let titleLayer = CATextLayer()
        var ratio: CGFloat {
            didSet { if oldValue != ratio { setNeedsLayout() } }
        }
        private var latestImage: CIImage?
        private var latestColorPlan: CameraPreviewDisplayColorPlan?
        private var latestColorProfile = CameraVideoColorProfile.resolve(
            colorPrimaries: nil, transferFunction: nil, yCbCrMatrix: nil
        )
        private var latestTimestamp = CMTime.invalid
        private var latestPresentationRotationDegrees: CGFloat?
        private var latestFocusRotationDegrees: CGFloat = 0
        private var latestFocusMirrored = false
        private var drawRequestPending = false
        private var renderInFlight = false
        private var redrawAfterFlight = false
        private var didReportFirstRenderedFrame = false
        private var inputFrameCount = 0
        private var renderedFrameCount = 0
        private var lastMetricsDate = Date()
        private var lutItem: CameraLUTItem?
        private var lutIntensity = 1.0
        private var preparedLUTCube: CameraPreparedLUTCube?
        private var panStartCenter: DualAspectCropCenter?
        private var panGestureRecognizer: UIPanGestureRecognizer!
        private var focusTapGestureRecognizer: UITapGestureRecognizer!
        var showsTitle = true {
            didSet { titleLayer.isHidden = !showsTitle }
        }
        var fillsAvailableBounds = false {
            didSet { setNeedsLayout() }
        }
        var contentVerticalAlignment = DualAspectPreviewLayout.ContentVerticalAlignment.center {
            didSet {
                if oldValue != contentVerticalAlignment { setNeedsLayout() }
            }
        }
        var showsContent = true {
            didSet {
                contentView.isHidden = !showsContent
                backgroundColor = showsContent ? .black : .clear
            }
        }
        var onCropCenterChanged: ((DualAspectCropCenter) -> Void)?
        var onFocusRequested: ((CGPoint) -> Void)?
        var isInteractionEnabled = true {
            didSet { panGestureRecognizer?.isEnabled = isInteractionEnabled }
        }
        var isFocusInteractionEnabled = true {
            didSet { focusTapGestureRecognizer?.isEnabled = isFocusInteractionEnabled }
        }
        var sourceFraming: DualAspectSourceFraming?
        var cropCenter = DualAspectCropCenter.center {
            didSet {
                accessibilityValue = "Center horizontal \(Int(cropCenter.x * 100))%, vertical \(Int(cropCenter.y * 100))%"
                metalView.setNeedsDisplay()
            }
        }
        var gridLayers: [CameraGridLayer] = [] {
            didSet {
                gridLayer.isHidden = gridLayers.isEmpty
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

        var contentFrame: CGRect { contentView.frame }

        /// Where the rendered picture sits in `contentView`: the whole of it, or fitted inside it (black bars) when the
        /// full view is shown or the frame is turned for presentation.
        private func pictureFrame(renderRect: CGRect, presentationRotationDegrees: CGFloat?) -> CGRect {
            guard sourceFraming == .fullView || presentationRotationDegrees != nil else { return contentView.bounds }
            let radians = CGFloat((presentationRotationDegrees ?? 0) * .pi / 180)
            let rotatedSize = CGSize(
                width: abs(cos(radians)) * renderRect.width + abs(sin(radians)) * renderRect.height,
                height: abs(sin(radians)) * renderRect.width + abs(cos(radians)) * renderRect.height
            )
            let scale = min(
                contentView.bounds.width / max(rotatedSize.width, 1),
                contentView.bounds.height / max(rotatedSize.height, 1)
            )
            let fittedSize = CGSize(width: rotatedSize.width * scale, height: rotatedSize.height * scale)
            return CGRect(
                x: (contentView.bounds.width - fittedSize.width) / 2,
                y: (contentView.bounds.height - fittedSize.height) / 2,
                width: fittedSize.width,
                height: fittedSize.height
            )
        }

        /// GRIDNIGHT1112 (user: the grid left the picture in Landscape on Top held upright): the picture as last drawn,
        /// so the grid, overlay and overlay photo sit on it rather than on the whole pane with its black bars.
        private var visiblePictureFrame: CGRect {
            stateLock.lock()
            let image = latestImage
            let rotation = latestPresentationRotationDegrees
            stateLock.unlock()
            guard let image, contentView.bounds.width > 0, contentView.bounds.height > 0 else { return contentView.bounds }
            let source = image.extent.integral.standardized
            guard source.width > 0, source.height > 0 else { return contentView.bounds }
            let renderRect = DualAspectVideoProcessor.framedCropRect(
                source: source, targetRatio: ratio, center: cropCenter.point, framing: sourceFraming)
            let frame = pictureFrame(renderRect: renderRect, presentationRotationDegrees: rotation)
            return frame.width > 1 && frame.height > 1 ? frame : contentView.bounds
        }
        private var laidOutPictureFrame = CGRect.null

        init(title: String, ratio: CGFloat, renderer: DualAspectMetalRenderer) {
            self.ratio = ratio
            self.renderer = renderer
            metalView = MTKView(frame: .zero, device: renderer.device)
            super.init(frame: .zero)
            backgroundColor = .black
            contentView.clipsToBounds = true
            addSubview(contentView)
            metalView.backgroundColor = .black
            metalView.framebufferOnly = false
            metalView.colorPixelFormat = .bgra8Unorm
            metalView.enableSetNeedsDisplay = true
            metalView.isPaused = true
            metalView.autoResizeDrawable = true
            metalView.delegate = self
            contentView.addSubview(metalView)
            photoLayer.contentsGravity = .resizeAspect
            photoLayer.opacity = Float(CameraFramingOverlay.overlayPhotoOpacity)
            photoLayer.isHidden = true
            contentView.layer.addSublayer(photoLayer)
            gridLayer.fillColor = UIColor.clear.cgColor
            applyGridStrokeStyle(gridLayer)
            contentView.layer.addSublayer(gridLayer)
            overlayLayer.fillColor = UIColor.clear.cgColor
            overlayLayer.isHidden = true
            contentView.layer.addSublayer(overlayLayer)
            titleLayer.string = title
            titleLayer.fontSize = 13
            titleLayer.alignmentMode = .center
            titleLayer.foregroundColor = UIColor.white.cgColor
            titleLayer.backgroundColor = UIColor.black.withAlphaComponent(0.55).cgColor
            titleLayer.contentsScale = traitCollection.displayScale
            layer.addSublayer(titleLayer)
            isAccessibilityElement = true
            accessibilityLabel = "\(title) capture result preview"
            panGestureRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            addGestureRecognizer(panGestureRecognizer)
            focusTapGestureRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleFocusTap(_:)))
            addGestureRecognizer(focusTapGestureRecognizer)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            if fillsAvailableBounds {
                contentView.frame = bounds
            } else {
                contentView.frame = DualAspectPreviewLayout.contentFrame(
                    in: bounds,
                    aspectRatio: ratio,
                    verticalAlignment: contentVerticalAlignment
                )
            }
            metalView.frame = contentView.bounds
            let picture = visiblePictureFrame
            laidOutPictureFrame = picture
            photoLayer.frame = picture
            gridLayer.frame = picture
            gridLayer.path = cameraGridBezierPath(
                gridLayers,
                in: picture.size
            ).cgPath
            // A pane with no picture yet (a lens not chosen, the first frame not in) shows no grid on its black.
            stateLock.lock()
            let hasPicture = latestImage != nil
            stateLock.unlock()
            gridLayer.isHidden = gridLayers.isEmpty || !hasPicture
            overlayLayer.opacity = hasPicture ? 1 : 0
            if let gridStyle = gridLayers.first?.displayStrokeStyle {
                applyGridStrokeStyle(gridLayer, style: gridStyle)
            }
            overlayLayer.frame = picture
            overlayLayer.masksToBounds = true
            let local = CGRect(origin: .zero, size: picture.size)
            // OVLPROP1112: a pane keeps the overlay's own proportions.
            applyOverlayDocument(
                overlayDocument,
                to: overlayLayer,
                in: overlayDocument.map {
                    CameraFramingOverlay.proportionalOverlayRect(for: $0, in: local)
                } ?? local
            )
            titleLayer.frame = CGRect(x: 8, y: 8, width: 54, height: 22)
            titleLayer.cornerRadius = 11
        }

        func display(
            _ image: CIImage,
            timestamp: CMTime,
            colorProfile: CameraVideoColorProfile,
            colorPlan: CameraPreviewDisplayColorPlan,
            presentationRotationDegrees: CGFloat? = nil,
            focusRotationDegrees: CGFloat = 0,
            focusMirrored: Bool = false
        ) {
            stateLock.lock()
            latestImage = image
            latestColorProfile = colorProfile
            latestColorPlan = colorPlan
            latestTimestamp = timestamp
            latestPresentationRotationDegrees = presentationRotationDegrees
            latestFocusRotationDegrees = focusRotationDegrees
            latestFocusMirrored = focusMirrored
            inputFrameCount += 1
            let shouldRequestDraw: Bool
            if renderInFlight {
                redrawAfterFlight = true
                shouldRequestDraw = false
            } else {
                shouldRequestDraw = !drawRequestPending
                drawRequestPending = true
            }
            stateLock.unlock()
            if shouldRequestDraw {
                DispatchQueue.main.async { [weak self] in
                    self?.metalView.setNeedsDisplay()
                }
            }
        }

        func configureLUT(item: CameraLUTItem?, intensity: Double) {
            let clampedIntensity = min(max(intensity, 0), 1)
            let itemChanged = lutItem?.id != item?.id
                || (item != nil && preparedLUTCube == nil)
            let intensityChanged = lutIntensity != clampedIntensity
            lutItem = item
            lutIntensity = clampedIntensity
            if itemChanged {
                preparedLUTCube = item.flatMap { CameraLUTRenderer.prepareCubeData(for: $0) }
            }
            if itemChanged || intensityChanged {
                metalView.setNeedsDisplay()
                CameraDiagnostics.shared.record("dual_aspect_lut_preview_configuration_changed", fields: [
                    "lut": item?.id ?? "none",
                    "intensity": String(format: "%.3f", clampedIntensity)
                ])
            }
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            view.setNeedsDisplay()
        }

        func draw(in view: MTKView) {
            stateLock.lock()
            guard !renderInFlight else {
                drawRequestPending = false
                redrawAfterFlight = true
                stateLock.unlock()
                return
            }
            let image = latestImage
            let colorProfile = latestColorProfile
            let colorPlan = latestColorPlan
            let timestamp = latestTimestamp
            let presentationRotationDegrees = latestPresentationRotationDegrees
            let inputFrames = inputFrameCount
            drawRequestPending = false
            renderInFlight = true
            stateLock.unlock()
            guard let image, let colorPlan else {
                finishRender()
                return
            }
            onSourceSizeChanged?(image.extent.size)
            // GRIDNIGHT1112: the picture's place follows the frame size and turn; move the grid with it.
            if visiblePictureFrame != laidOutPictureFrame || gridLayer.isHidden != gridLayers.isEmpty { setNeedsLayout() }
            guard renderer.render(
                      image,
                      colorPlan: colorPlan,
                      lutItem: lutItem,
                      lutIntensity: lutIntensity,
                      preparedLUTCube: preparedLUTCube,
                      cropCenter: cropCenter,
                      sourceFraming: sourceFraming,
                      presentationRotationDegrees: presentationRotationDegrees,
                      in: view,
                      onCompleted: { [weak self] in
                          self?.finishRender()
                      }
                  ) else {
                finishRender()
                return
            }
            renderedFrameCount += 1
            if !didReportFirstRenderedFrame {
                didReportFirstRenderedFrame = true
                CameraDiagnostics.shared.record("dual_aspect_pane_first_frame", fields: [
                    "ratio": ratio < 1 ? "9:16" : "16:9",
                    "pts_seconds": String(CMTimeGetSeconds(timestamp)),
                    "width": String(Int(view.drawableSize.width)),
                    "height": String(Int(view.drawableSize.height))
                ])
            }
            let now = Date()
            guard now.timeIntervalSince(lastMetricsDate) >= 5 else { return }
            CameraDiagnostics.shared.record("dual_aspect_preview_metrics", fields: [
                "ratio": ratio < 1 ? "9:16" : "16:9",
                "input_frames": String(inputFrames),
                "rendered_frames": String(renderedFrameCount),
                "last_pts_seconds": String(CMTimeGetSeconds(timestamp)),
                "source_color_primaries": colorProfile.colorPrimaries,
                "source_transfer_function": colorProfile.transferFunction,
                "source_ycbcr_matrix": colorProfile.yCbCrMatrix,
                "output_dynamic_range": colorPlan.colorContract.output.dynamicRange.rawValue,
                "lut": lutItem?.id ?? "none"
            ])
            stateLock.lock()
            inputFrameCount = 0
            stateLock.unlock()
            renderedFrameCount = 0
            lastMetricsDate = now
        }

        private func finishRender() {
            stateLock.lock()
            renderInFlight = false
            let shouldRedraw = redrawAfterFlight && latestImage != nil && !drawRequestPending
            if shouldRedraw { drawRequestPending = true }
            redrawAfterFlight = false
            stateLock.unlock()
            guard shouldRedraw else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.stateLock.lock()
                self.drawRequestPending = false
                self.stateLock.unlock()
                self.metalView.setNeedsDisplay()
            }
        }

        func focusDevicePoint(from point: CGPoint) -> CGPoint? {
            stateLock.lock()
            let image = latestImage
            let presentationRotationDegrees = latestPresentationRotationDegrees
            let focusRotationDegrees = latestFocusRotationDegrees
            let focusMirrored = latestFocusMirrored
            stateLock.unlock()
            guard let image, contentView.bounds.width > 0, contentView.bounds.height > 0 else {
                return nil
            }
            let contentPoint = convert(point, to: contentView)
            let sourceExtent = image.extent.integral.standardized
            guard sourceExtent.width > 0, sourceExtent.height > 0 else { return nil }
            let renderRect = DualAspectVideoProcessor.framedCropRect(
                source: sourceExtent,
                targetRatio: ratio,
                center: cropCenter.point,
                framing: sourceFraming
            )
            let imageFrame = pictureFrame(renderRect: renderRect, presentationRotationDegrees: presentationRotationDegrees)
            guard imageFrame.contains(contentPoint), imageFrame.width > 0, imageFrame.height > 0 else {
                return nil
            }
            let displayPoint = CGPoint(
                x: (contentPoint.x - imageFrame.minX) / imageFrame.width,
                y: (contentPoint.y - imageFrame.minY) / imageFrame.height
            )
            let sourcePoint = CGPoint(
                x: (renderRect.minX + displayPoint.x * renderRect.width - sourceExtent.minX)
                    / sourceExtent.width,
                y: 1 - (renderRect.maxY - displayPoint.y * renderRect.height - sourceExtent.minY)
                    / sourceExtent.height
            )
            return MultiPhotoFocusPointMapper.devicePoint(
                fromDisplayPoint: sourcePoint,
                videoRotationDegrees: Double(focusRotationDegrees),
                isMirrored: focusMirrored
            )
        }

        @objc private func handleFocusTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, isFocusInteractionEnabled else { return }
            onFocusRequested?(recognizer.location(in: self))
        }

        @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
            switch recognizer.state {
            case .began:
                panStartCenter = cropCenter
            case .changed:
                guard let start = panStartCenter,
                      contentView.bounds.width > 0,
                      contentView.bounds.height > 0 else { return }
                let translation = recognizer.translation(in: contentView)
                if let travel = cropGuideTravel {
                    cropCenter = DualAspectCropCenter(
                        x: travel.width > 0 ? start.x + translation.x / travel.width : start.x,
                        y: travel.height > 0 ? start.y - translation.y / travel.height : start.y
                    ).clamped()
                } else {
                    cropCenter = DualAspectCropCenter(
                        x: start.x - translation.x / contentView.bounds.width,
                        y: start.y - translation.y / contentView.bounds.height
                    ).clamped()
                }
                onCropCenterChanged?(cropCenter)
            case .ended, .cancelled, .failed:
                panStartCenter = nil
            default:
                break
            }
        }

        func flush() {
            stateLock.lock()
            latestImage = nil
            latestTimestamp = .invalid
            inputFrameCount = 0
            drawRequestPending = false
            redrawAfterFlight = false
            stateLock.unlock()
            renderedFrameCount = 0
            metalView.setNeedsDisplay()
        }
    }
}
