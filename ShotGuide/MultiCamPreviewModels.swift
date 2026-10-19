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

enum MultiCamPreviewMask: String, CaseIterable, Codable, Hashable, Sendable {
    case roundedRectangle
    case circle
}

extension CameraSensorRotation {
    /// Maps a user-facing upright rotation to Dual Aspect's existing pane
    /// orientation contract. The two panes have different upright baselines,
    /// so the same user rotation maps to a different physical orientation for
    /// each pane. Auto leaves the sensor-coordinator choice intact.
    func dualAspectPhysicalOrientation(
        for pane: DualAspectPreviewPane
    ) -> CameraPhysicalOrientation? {
        switch (self, pane) {
        case (.automatic, _): nil
        case (.zero, .vertical): .portrait
        case (.zero, .horizontal): .landscapeRight
        case (.ninety, .vertical): .landscapeLeft
        case (.ninety, .horizontal): .portrait
        case (.oneEighty, .vertical): .portraitUpsideDown
        case (.oneEighty, .horizontal): .landscapeLeft
        case (.twoSeventy, .vertical): .landscapeRight
        case (.twoSeventy, .horizontal): .portraitUpsideDown
        }
    }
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
        let minimumWidth = minimumSize.width.isFinite ? max(minimumSize.width, 0) : 0
        let minimumHeight = minimumSize.height.isFinite ? max(minimumSize.height, 0) : 0
        let width = min(max(width.isFinite ? width : minimumWidth, minimumWidth), 1)
        let height = min(max(height.isFinite ? height : minimumHeight, minimumHeight), 1)
        let x = x.isFinite ? x : 0
        let y = y.isFinite ? y : 0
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

    func resolvedPiP(
        in bounds: CGRect,
        mask: MultiCamPreviewMask,
        presentationScale: CGFloat = 1,
        edgeInset: CGFloat = 0,
        outputAspectRatio: CGFloat? = nil,
        referenceCanvasAspectRatio: CGFloat? = nil
    ) -> CGRect {
        let value = clamped(minimumSize: .zero)
        return PiPLayoutGeometry.resolvedFrame(
            normalizedRect: CGRect(x: value.x, y: value.y, width: value.width, height: value.height),
            in: bounds, isCircle: mask == .circle, outputAspectRatio: outputAspectRatio,
            referenceCanvasAspectRatio: referenceCanvasAspectRatio,
            edgeInset: edgeInset, presentationScale: presentationScale
        )
    }

    func resizedPiP(in bounds: CGRect, scale: CGFloat, mask: MultiCamPreviewMask,
                    outputAspectRatio: CGFloat? = nil, referenceCanvasAspectRatio: CGFloat? = nil) -> Self {
        let value = clamped(minimumSize: .zero)
        let rect = PiPLayoutGeometry.resizedNormalizedRect(
            CGRect(x: value.x, y: value.y, width: value.width, height: value.height),
            in: bounds, scale: scale, isCircle: mask == .circle, outputAspectRatio: outputAspectRatio,
            referenceCanvasAspectRatio: referenceCanvasAspectRatio
        )
        return Self(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
            .clamped(minimumSize: .zero)
    }

    static func rotatedOutputAspectRatio(
        sourceSize: CGSize?,
        rotationAngle: CGFloat?
    ) -> CGFloat? {
        guard let sourceSize,
              sourceSize.width.isFinite,
              sourceSize.height.isFinite,
              sourceSize.width > 0,
              sourceSize.height > 0 else { return nil }
        let rawAngle = rotationAngle.flatMap { $0.isFinite ? $0 : nil } ?? 0
        let angle = abs(rawAngle.truncatingRemainder(dividingBy: 180))
            * .pi / 180
        let sine = abs(sin(angle))
        let cosine = abs(cos(angle))
        // Format dimensions can already be stored in portrait order. Treat
        // them as a sensor raster before applying the display rotation once.
        let nativeWidth = max(sourceSize.width, sourceSize.height)
        let nativeHeight = min(sourceSize.width, sourceSize.height)
        let width = nativeWidth * cosine + nativeHeight * sine
        let height = nativeWidth * sine + nativeHeight * cosine
        guard width.isFinite, height.isFinite, height > 0 else { return nil }
        return width / height
    }

    func normalized(for mask: MultiCamPreviewMask) -> Self {
        let value = clamped()
        guard mask == .circle else { return value }
        let side = min(max(min(value.width, value.height), 0.16), 1)
        return Self(
            x: value.x + (value.width - side) / 2,
            y: value.y + (value.height - side) / 2,
            width: side,
            height: side
        ).clamped()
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
    // PIPMAX1003: preserve resized physical proportions across preview/movie canvas aspect ratios.
    var pipReferenceCanvasAspectRatio: CGFloat?
    var frontGridEnabled: Bool
    var backGridEnabled: Bool
    var frontGridPreset: CameraGridPreset?
    var backGridPreset: CameraGridPreset?
    var pipCornerRadius: CGFloat
    var paneSpacing: CGFloat
    var pipMask: MultiCamPreviewMask?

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
        pipReferenceCanvasAspectRatio: CGFloat? = nil,
        frontGridEnabled: Bool = true,
        backGridEnabled: Bool = true,
        frontGridPreset: CameraGridPreset? = nil,
        backGridPreset: CameraGridPreset? = nil,
        pipCornerRadius: CGFloat = 18,
        paneSpacing: CGFloat = 1,
        pipMask: MultiCamPreviewMask = .roundedRectangle
    ) {
        self.mode = mode
        self.mainPane = mainPane
        self.pipRect = pipRect.clamped()
        self.pipReferenceCanvasAspectRatio = pipReferenceCanvasAspectRatio
        self.frontGridEnabled = frontGridEnabled
        self.backGridEnabled = backGridEnabled
        self.frontGridPreset = frontGridPreset ?? (frontGridEnabled ? .thirds : .off)
        self.backGridPreset = backGridPreset ?? (backGridEnabled ? .thirds : .off)
        self.pipCornerRadius = max(0, pipCornerRadius)
        self.paneSpacing = max(0, paneSpacing)
        self.pipMask = pipMask
    }

    init(legacy layout: DualCapturePreviewLayout, gridEnabled: Bool) {
        self.init(
            mode: .pictureInPicture,
            mainPane: layout == .frontMain ? .front : .back,
            frontGridEnabled: gridEnabled,
            backGridEnabled: gridEnabled
        )
    }

    var resolvedFrontGridPreset: CameraGridPreset {
        frontGridPreset ?? (frontGridEnabled ? .thirds : .off)
    }

    var resolvedBackGridPreset: CameraGridPreset {
        backGridPreset ?? (backGridEnabled ? .thirds : .off)
    }

    func applyingGridPreset(_ preset: CameraGridPreset) -> Self {
        var copy = self
        copy.frontGridEnabled = preset.isVisible
        copy.backGridEnabled = preset.isVisible
        copy.frontGridPreset = preset
        copy.backGridPreset = preset
        return copy
    }
}
