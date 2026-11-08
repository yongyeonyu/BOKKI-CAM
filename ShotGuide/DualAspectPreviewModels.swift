@preconcurrency import AVFoundation
import AudioToolbox
import CameraContracts
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CameraOrientationResolution
import enum CameraCore.MultiPhotoFocusPointMapper
import struct CameraCore.OverlayVectorDocument
import enum CameraCore.HorizonLockMode
import enum CameraCore.HorizonLockGeometry
import enum CameraCore.VideoFramingGeometry
import CameraUI
import MultiCameraModes
import CoreImage
import CoreVideo
import MetalKit
import SwiftUI
import UIKit
import Vision

/// Two preview-only crops driven by one capture session. The saved derivatives
/// are produced from the same master frames after recording, so these panes do
/// not add a second sensor or encoder to the live graph.
struct DualAspectCropCenter: Equatable, Codable, Sendable {
    var x: CGFloat
    var y: CGFloat

    static let center = Self(x: 0.5, y: 0.5)

    var point: CGPoint { CGPoint(x: x, y: y) }

    func clamped() -> Self {
        Self(x: min(max(x, 0), 1), y: min(max(y, 0), 1))
    }
}

extension DualAspectSourcePolicy {
    private var localizationKey: String {
        switch self {
        case .sharedSensorCrop: "camera.dualAspect.source.sharedSensorCrop"
        case .independentSensors: "camera.dualAspect.source.independentSensors"
        }
    }

    private var fallbackLabel: String {
        switch self {
        case .sharedSensorCrop: "Shared sensor crop"
        case .independentSensors: "Independent sensors"
        }
    }

    var displayLabel: String {
        let localized = cameraUIString(localizationKey)
        return localized == localizationKey ? fallbackLabel : localized
    }
}

struct DualAspectLensConfiguration: Equatable, Codable, Sendable {
    var verticalLensID: String?
    var horizontalLensID: String?
    var sourcePolicy: DualAspectSourcePolicy

    init(
        verticalLensID: String? = nil,
        horizontalLensID: String? = nil,
        sourcePolicy: DualAspectSourcePolicy? = nil
    ) {
        self.verticalLensID = verticalLensID
        self.horizontalLensID = horizontalLensID
        self.sourcePolicy = sourcePolicy ?? Self.inferredSourcePolicy(
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID
        )
    }

    private enum CodingKeys: String, CodingKey {
        case verticalLensID
        case horizontalLensID
        case sourcePolicy
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let verticalLensID = try container.decodeIfPresent(String.self, forKey: .verticalLensID)
        let horizontalLensID = try container.decodeIfPresent(String.self, forKey: .horizontalLensID)
        self.init(
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            sourcePolicy: try container.decodeIfPresent(
                DualAspectSourcePolicy.self,
                forKey: .sourcePolicy
            )
        )
    }

    private static func inferredSourcePolicy(
        verticalLensID: String?,
        horizontalLensID: String?
    ) -> DualAspectSourcePolicy {
        guard let verticalLensID,
              let horizontalLensID,
              verticalLensID != horizontalLensID else {
            return .sharedSensorCrop
        }
        return .independentSensors
    }

    /// A single physical lens is valid for both panes. In that case the
    /// capture service fans out one full-resolution master frame. The portrait
    /// crop spans the preview height and the landscape crop sits above controls.
    var hasLensSelection: Bool {
        verticalLensID != nil && horizontalLensID != nil
    }

    var usesIndependentLenses: Bool {
        sourcePolicy == .independentSensors
    }
}

enum DualAspectPreviewPane: String, Codable, Sendable {
    case vertical
    case horizontal
}

struct DualAspectLensSupportReport: Equatable, Sendable {
    let isSupported: Bool
    let verticalLensID: String?
    let horizontalLensID: String?
    let hardwareCost: Float?
    let systemPressureCost: Float?
    let reason: String?
    let sourcePolicy: DualAspectSourcePolicy
    let appliedConfiguration: DualAspectCaptureReadback?

    init(
        isSupported: Bool,
        verticalLensID: String?,
        horizontalLensID: String?,
        hardwareCost: Float?,
        systemPressureCost: Float?,
        reason: String?,
        sourcePolicy: DualAspectSourcePolicy? = nil,
        appliedConfiguration: DualAspectCaptureReadback? = nil
    ) {
        self.isSupported = isSupported
        self.verticalLensID = verticalLensID
        self.horizontalLensID = horizontalLensID
        self.hardwareCost = hardwareCost
        self.systemPressureCost = systemPressureCost
        self.reason = reason
        self.sourcePolicy = sourcePolicy ?? (
            verticalLensID != nil
                && horizontalLensID != nil
                && verticalLensID != horizontalLensID
                ? .independentSensors
                : .sharedSensorCrop
        )
        self.appliedConfiguration = appliedConfiguration
    }

    static func unavailable(
        _ reason: String,
        sourcePolicy: DualAspectSourcePolicy = .sharedSensorCrop
    ) -> Self {
        Self(
            isSupported: false,
            verticalLensID: nil,
            horizontalLensID: nil,
            hardwareCost: nil,
            systemPressureCost: nil,
            reason: reason,
            sourcePolicy: sourcePolicy,
            appliedConfiguration: nil
        )
    }
}

struct DualAspectCaptureReadback: Codable, Equatable, Sendable {
    let sourcePolicy: DualAspectSourcePolicy
    let verticalLensID: String?
    let horizontalLensID: String?
    let requestedVerticalResolution: CaptureVideoResolution
    let requestedHorizontalResolution: CaptureVideoResolution
    let appliedVerticalResolution: CaptureVideoResolution?
    let appliedHorizontalResolution: CaptureVideoResolution?
    let requestedVerticalFrameRate: Double
    let requestedHorizontalFrameRate: Double
    let appliedVerticalFrameRate: Double?
    let appliedHorizontalFrameRate: Double?
    let verticalFormatID: String?
    let horizontalFormatID: String?
    let verticalMirror: Bool
    let horizontalMirror: Bool
    let verticalOrientation: CameraPhysicalOrientation
    let horizontalOrientation: CameraPhysicalOrientation
    let commonEpoch: UInt64?
    let fallbackReasons: [String]

    var didFallback: Bool { !fallbackReasons.isEmpty }

    var readbackValue: String {
        let verticalResolution = appliedVerticalResolution.map { "\($0.width)x\($0.height)" } ?? "none"
        let horizontalResolution = appliedHorizontalResolution.map { "\($0.width)x\($0.height)" } ?? "none"
        let verticalFPS = appliedVerticalFrameRate.map { String(Int($0.rounded())) } ?? "none"
        let horizontalFPS = appliedHorizontalFrameRate.map { String(Int($0.rounded())) } ?? "none"
        let epoch = commonEpoch.map(String.init) ?? "none"
        return "policy=\(sourcePolicy.rawValue);vertical=\(verticalResolution)@\(verticalFPS);horizontal=\(horizontalResolution)@\(horizontalFPS);epoch=\(epoch);fallback=\(didFallback)"
    }

    func applyingPresentation(
        verticalMirror: Bool,
        horizontalMirror: Bool,
        verticalOrientation: CameraPhysicalOrientation,
        horizontalOrientation: CameraPhysicalOrientation,
        commonEpoch: UInt64?
    ) -> Self {
        Self(
            sourcePolicy: sourcePolicy,
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            requestedVerticalResolution: requestedVerticalResolution,
            requestedHorizontalResolution: requestedHorizontalResolution,
            appliedVerticalResolution: appliedVerticalResolution,
            appliedHorizontalResolution: appliedHorizontalResolution,
            requestedVerticalFrameRate: requestedVerticalFrameRate,
            requestedHorizontalFrameRate: requestedHorizontalFrameRate,
            appliedVerticalFrameRate: appliedVerticalFrameRate,
            appliedHorizontalFrameRate: appliedHorizontalFrameRate,
            verticalFormatID: verticalFormatID,
            horizontalFormatID: horizontalFormatID,
            verticalMirror: verticalMirror,
            horizontalMirror: horizontalMirror,
            verticalOrientation: verticalOrientation,
            horizontalOrientation: horizontalOrientation,
            commonEpoch: commonEpoch,
            fallbackReasons: fallbackReasons
        )
    }

    func applyingCommonEpoch(_ commonEpoch: UInt64?) -> Self {
        Self(
            sourcePolicy: sourcePolicy,
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            requestedVerticalResolution: requestedVerticalResolution,
            requestedHorizontalResolution: requestedHorizontalResolution,
            appliedVerticalResolution: appliedVerticalResolution,
            appliedHorizontalResolution: appliedHorizontalResolution,
            requestedVerticalFrameRate: requestedVerticalFrameRate,
            requestedHorizontalFrameRate: requestedHorizontalFrameRate,
            appliedVerticalFrameRate: appliedVerticalFrameRate,
            appliedHorizontalFrameRate: appliedHorizontalFrameRate,
            verticalFormatID: verticalFormatID,
            horizontalFormatID: horizontalFormatID,
            verticalMirror: verticalMirror,
            horizontalMirror: horizontalMirror,
            verticalOrientation: verticalOrientation,
            horizontalOrientation: horizontalOrientation,
            commonEpoch: commonEpoch,
            fallbackReasons: fallbackReasons
        )
    }
}

struct DualAspectManifestResult: Codable, Equatable, Sendable {
    let role: String
    let url: URL
}

struct DualAspectCommonEpochManifest: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let commonEpoch: UInt64
    let commonStartSeconds: Double?
    let verticalFirstSampleSeconds: Double?
    let horizontalFirstSampleSeconds: Double?
    let verticalFrameCount: Int?
    let horizontalFrameCount: Int?
    let audioFirstSampleSeconds: Double?
    let audioSampleCount: Int?
    let sourcePolicy: DualAspectSourcePolicy
    let verticalLensID: String?
    let horizontalLensID: String?
    let appliedConfiguration: DualAspectCaptureReadback?
    let results: [DualAspectManifestResult]

    init(
        commonEpoch: UInt64,
        sourcePolicy: DualAspectSourcePolicy,
        verticalLensID: String?,
        horizontalLensID: String?,
        verticalURL: URL,
        horizontalURL: URL,
        commonStartSeconds: Double? = nil,
        verticalFirstSampleSeconds: Double? = nil,
        horizontalFirstSampleSeconds: Double? = nil,
        verticalFrameCount: Int? = nil,
        horizontalFrameCount: Int? = nil,
        audioFirstSampleSeconds: Double? = nil,
        audioSampleCount: Int? = nil,
        appliedConfiguration: DualAspectCaptureReadback? = nil
    ) {
        schemaVersion = 1
        self.commonEpoch = commonEpoch
        self.commonStartSeconds = commonStartSeconds
        self.verticalFirstSampleSeconds = verticalFirstSampleSeconds
        self.horizontalFirstSampleSeconds = horizontalFirstSampleSeconds
        self.verticalFrameCount = verticalFrameCount
        self.horizontalFrameCount = horizontalFrameCount
        self.audioFirstSampleSeconds = audioFirstSampleSeconds
        self.audioSampleCount = audioSampleCount
        self.sourcePolicy = sourcePolicy
        self.verticalLensID = verticalLensID
        self.horizontalLensID = horizontalLensID
        self.appliedConfiguration = appliedConfiguration
        results = [
            DualAspectManifestResult(role: "vertical", url: verticalURL),
            DualAspectManifestResult(role: "horizontal", url: horizontalURL)
        ]
    }
}

enum DualAspectSourceFraming: String, Codable, CaseIterable, Sendable {
    case fullView
    case landscapeSource

    var title: String { self == .fullView ? "Full View" : "Landscape Source" }
}

struct DualAspectPreviewConfiguration: Equatable, Codable, Sendable {
    var sourceFraming: DualAspectSourceFraming = .fullView
    var verticalPaneFirst = true
    var verticalCenter: DualAspectCropCenter = .center
    var horizontalCenter: DualAspectCropCenter = .center
    var lensConfiguration = DualAspectLensConfiguration()
    var verticalResolution: CaptureVideoResolution = .hd1080
    var horizontalResolution: CaptureVideoResolution = .hd1080
    var verticalFrameRate: Double = 30
    var horizontalFrameRate: Double = 30
    var verticalMirror = false
    var horizontalMirror = false
    var verticalOrientation = CameraPhysicalOrientation.portrait
    var horizontalOrientation = CameraPhysicalOrientation.landscapeRight
    /// FRMIR1108 (user: mirror the front camera, on screen and in the file): set once the pane holding the
    /// front camera has been switched to mirrored, so a later manual choice is kept.
    var frontMirrorDefaulted = false

    var appliedHorizontalCenter: DualAspectCropCenter {
        horizontalCenter.clamped()
    }

    private enum CodingKeys: String, CodingKey {
        case sourceFraming
        case verticalPaneFirst
        case verticalCenter
        case horizontalCenter
        case lensConfiguration
        case verticalResolution
        case horizontalResolution
        case verticalFrameRate
        case horizontalFrameRate
        case verticalMirror
        case horizontalMirror
        case verticalOrientation
        case horizontalOrientation
        case frontMirrorDefaulted
    }

    init(
        sourceFraming: DualAspectSourceFraming = .fullView,
        verticalPaneFirst: Bool = true,
        verticalCenter: DualAspectCropCenter = .center,
        horizontalCenter: DualAspectCropCenter = .center,
        lensConfiguration: DualAspectLensConfiguration = .init(),
        verticalResolution: CaptureVideoResolution = .hd1080,
        horizontalResolution: CaptureVideoResolution = .hd1080,
        verticalFrameRate: Double = 30,
        horizontalFrameRate: Double = 30,
        verticalMirror: Bool = false,
        horizontalMirror: Bool = false,
        verticalOrientation: CameraPhysicalOrientation = .portrait,
        horizontalOrientation: CameraPhysicalOrientation = .landscapeRight
    ) {
        self.sourceFraming = sourceFraming
        self.verticalPaneFirst = verticalPaneFirst
        self.verticalCenter = verticalCenter
        self.horizontalCenter = horizontalCenter
        self.lensConfiguration = lensConfiguration
        self.verticalResolution = verticalResolution
        self.horizontalResolution = horizontalResolution
        self.verticalFrameRate = verticalFrameRate
        self.horizontalFrameRate = horizontalFrameRate
        self.verticalMirror = verticalMirror
        self.horizontalMirror = horizontalMirror
        self.verticalOrientation = verticalOrientation
        self.horizontalOrientation = horizontalOrientation
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sourceFraming = try container.decodeIfPresent(DualAspectSourceFraming.self, forKey: .sourceFraming) ?? .fullView
        verticalPaneFirst = try container.decodeIfPresent(Bool.self, forKey: .verticalPaneFirst) ?? true
        verticalCenter = try container.decodeIfPresent(DualAspectCropCenter.self, forKey: .verticalCenter) ?? .center
        horizontalCenter = try container.decodeIfPresent(DualAspectCropCenter.self, forKey: .horizontalCenter) ?? .center
        lensConfiguration = try container.decodeIfPresent(DualAspectLensConfiguration.self, forKey: .lensConfiguration) ?? .init()
        verticalResolution = try container.decodeIfPresent(
            CaptureVideoResolution.self,
            forKey: .verticalResolution
        ) ?? .hd1080
        horizontalResolution = try container.decodeIfPresent(
            CaptureVideoResolution.self,
            forKey: .horizontalResolution
        ) ?? .hd1080
        verticalFrameRate = try container.decodeIfPresent(Double.self, forKey: .verticalFrameRate) ?? 30
        horizontalFrameRate = try container.decodeIfPresent(Double.self, forKey: .horizontalFrameRate) ?? 30
        verticalMirror = try container.decodeIfPresent(Bool.self, forKey: .verticalMirror) ?? false
        horizontalMirror = try container.decodeIfPresent(Bool.self, forKey: .horizontalMirror) ?? false
        verticalOrientation = try container.decodeIfPresent(
            CameraPhysicalOrientation.self,
            forKey: .verticalOrientation
        ) ?? .portrait
        horizontalOrientation = try container.decodeIfPresent(
            CameraPhysicalOrientation.self,
            forKey: .horizontalOrientation
        ) ?? .landscapeRight
        frontMirrorDefaulted = try container.decodeIfPresent(Bool.self, forKey: .frontMirrorDefaulted) ?? false
    }

    func resolution(for pane: DualAspectPreviewPane) -> CaptureVideoResolution {
        pane == .vertical ? verticalResolution : horizontalResolution
    }

    func frameRate(for pane: DualAspectPreviewPane) -> Double {
        pane == .vertical ? verticalFrameRate : horizontalFrameRate
    }

    func mirror(for pane: DualAspectPreviewPane) -> Bool {
        pane == .vertical ? verticalMirror : horizontalMirror
    }

    func orientation(for pane: DualAspectPreviewPane) -> CameraPhysicalOrientation {
        pane == .vertical ? verticalOrientation : horizontalOrientation
    }
}

struct DualAspectPreviewLayout: Equatable {
    enum ContentVerticalAlignment {
        case top
        case center
        case bottom
    }

    let verticalFrame: CGRect
    let horizontalFrame: CGRect
    var sourceFrame: CGRect? = nil

    static func resolve(
        in bounds: CGRect,
        sharedSensor: Bool,
        verticalPaneFirst: Bool = true,
        sourceSize: CGSize? = nil,
        verticalCenter: CGPoint = CGPoint(x: 0.5, y: 0.5),
        horizontalCenter: CGPoint = CGPoint(x: 0.5, y: 0.5)
    ) -> Self {
        let spacing: CGFloat = 2
        guard bounds.width > spacing * 2, bounds.height > spacing * 2 else {
            return Self(verticalFrame: bounds, horizontalFrame: bounds)
        }
        guard sharedSensor else {
            // Reserve only the height the landscape image can use. Give the
            // remaining space to the portrait image without changing its crop.
            let horizontalHeight = min(bounds.width * 9 / 16 + 4, (bounds.height - spacing) / 2)
            let verticalHeight = bounds.height - spacing - horizontalHeight
            return Self(
                verticalFrame: CGRect(
                    x: bounds.minX,
                    y: verticalPaneFirst ? bounds.minY : bounds.minY + horizontalHeight + spacing,
                    width: bounds.width,
                    height: verticalHeight
                ),
                horizontalFrame: CGRect(
                    x: bounds.minX,
                    y: verticalPaneFirst ? bounds.minY + verticalHeight + spacing : bounds.minY,
                    width: bounds.width,
                    height: horizontalHeight
                )
            )
        }

        let available = bounds.insetBy(dx: spacing, dy: spacing)
        if let sourceSize, sourceSize.width > 0, sourceSize.height > 0 {
            let scale = min(available.width / sourceSize.width, available.height / sourceSize.height)
            let size = CGSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
            let source = CGRect(x: available.midX - size.width / 2,
                                y: available.midY - size.height / 2,
                                width: size.width, height: size.height)
            func guide(ratio: CGFloat, center: CGPoint) -> CGRect {
                let crop = aspectFitSize(ratio: ratio, in: source.size)
                return CGRect(
                    x: source.minX + (source.width - crop.width) * min(max(center.x, 0), 1),
                    y: source.minY + (source.height - crop.height) * (1 - min(max(center.y, 0), 1)),
                    width: crop.width, height: crop.height
                )
            }
            return Self(verticalFrame: guide(ratio: 9.0 / 16.0, center: verticalCenter),
                        horizontalFrame: guide(ratio: 16.0 / 9.0,
                                               center: horizontalCenter),
                        sourceFrame: source)
        }
        let verticalSize = aspectFitSize(ratio: 9.0 / 16.0, in: available.size)
        let horizontalSize = aspectFitSize(ratio: 16.0 / 9.0, in: available.size)
        return Self(
            verticalFrame: CGRect(
                x: available.midX - verticalSize.width / 2,
                y: available.minY,
                width: verticalSize.width,
                height: verticalSize.height
            ),
            horizontalFrame: CGRect(
                x: available.midX - horizontalSize.width / 2,
                y: available.maxY - horizontalSize.height,
                width: horizontalSize.width,
                height: horizontalSize.height
            )
        )
    }

    private static func aspectFitSize(ratio: CGFloat, in bounds: CGSize) -> CGSize {
        var size = CGSize(width: bounds.width, height: bounds.width / ratio)
        if size.height > bounds.height {
            size = CGSize(width: bounds.height * ratio, height: bounds.height)
        }
        return size
    }

    static func contentFrame(
        in bounds: CGRect,
        aspectRatio: CGFloat,
        verticalAlignment: ContentVerticalAlignment
    ) -> CGRect {
        let available = bounds.insetBy(dx: 2, dy: 2)
        let size = aspectFitSize(ratio: aspectRatio, in: available.size)
        let y: CGFloat = switch verticalAlignment {
        case .top: available.minY
        case .center: available.midY - size.height / 2
        case .bottom: available.maxY - size.height
        }
        return CGRect(
            x: available.midX - size.width / 2,
            y: y,
            width: size.width,
            height: size.height
        ).integral
    }
}
