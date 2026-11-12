import enum CameraCore.CameraMode
import enum CameraCore.HorizonLockResponsiveness
import CameraCore
import enum CameraCore.CaptureOutputStoragePolicy
import enum CameraCore.MultiPhotoCompositionFOV
import CameraInteractionKit
import CameraMediaProcessing
import CameraModesKit
import CameraUI
import MultiCameraModes
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import VideoModes
import Foundation
import PhotosUI
import SwiftUI
import UIKit

// REFSPLIT1112: layout, style and label helpers of the camera controls, moved out of CameraControlsView.swift unchanged.

/// TOPBAR2801: lays the top-bar icons out in one row with equal gaps. When the
/// ideal widths do not fit (e.g. iPhone 11-class 375pt screens) every item is
/// offered an equal share of the width instead of overflowing.
struct EvenlySpacedFittingRow: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        let height = ideal.map(\.height).max() ?? 0
        let idealWidth = ideal.reduce(0) { $0 + $1.width }
        return CGSize(width: proposal.width ?? idealWidth, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        let total = ideal.reduce(0) { $0 + $1.width }
        if total > bounds.width {
            let share = bounds.width / CGFloat(subviews.count)
            for (index, subview) in subviews.enumerated() {
                subview.place(at: CGPoint(x: bounds.minX + share * (CGFloat(index) + 0.5), y: bounds.midY),
                              anchor: .center, proposal: ProposedViewSize(width: share, height: bounds.height))
            }
            return
        }
        let gap = subviews.count > 1 ? (bounds.width - total) / CGFloat(subviews.count - 1) : 0
        var x = subviews.count > 1 ? bounds.minX : bounds.midX - total / 2
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: ideal[index].width, height: bounds.height))
            x += ideal[index].width + gap
        }
    }
}

extension CameraMode {
    var title: String {
        switch self {
        case .photo: cameraUIString("camera.mode.photo")
        case .portrait: cameraUIString("camera.mode.portrait")
        case .pano: cameraUIString("camera.mode.pano")
        case .spatialPhoto: cameraUIString("camera.mode.spatialPhoto")
        case .video: cameraUIString("camera.mode.video")
        case .cinematic: cameraUIString("camera.mode.cinematic")
        case .slowMotion: cameraUIString("camera.mode.slowMotion")
        case .timeLapse: cameraUIString("camera.mode.timeLapse")
        case .spatialVideo: cameraUIString("camera.mode.spatialVideo")
        case .dualCapture: "Multi Camera"
        case .multiPhoto: cameraUIString("camera.mode.multiPhoto")
        case .dualAspect: "Multi Camera"
        case .creator: cameraUIString("camera.mode.creator")
        }
    }

    var symbolName: String {
        switch self {
        case .photo, .portrait, .spatialPhoto: "camera"
        case .pano: "pano"
        case .video, .cinematic, .spatialVideo: "video"
        case .slowMotion: "slowmo"
        case .timeLapse: "timelapse"
        case .dualCapture: "rectangle.on.rectangle"
        case .multiPhoto: "square.grid.2x2"
        case .dualAspect: "rectangle.split.2x1"
        case .creator: "text.bubble"
        }
    }

    var usesVideoShutter: Bool {
        requiresVideoRecording
    }

    var controlTitle: String {
        switch self {
        case .photo: "Photo"
        case .portrait: "Portrait"
        case .pano: "Pano"
        case .spatialPhoto: "Spatial Photo"
        case .video: "Video"
        case .cinematic: "Cinematic"
        case .slowMotion: "Slo-mo"
        case .timeLapse: "Time-lapse"
        case .spatialVideo: "Spatial Video"
        case .dualCapture: "Multi Camera"
        case .multiPhoto: "Multi Photo"
        case .dualAspect: "Multi Camera"
        case .creator: "Creator"
        }
    }
}

extension CameraLens {
    var title: String {
        if isVirtualDevice { return cameraUIString("camera.lens.auto") }
        let factor = (minimumZoomFactor * 10).rounded() / 10
        guard factor.isFinite, factor > 0 else { return "—" }
        return "\(factor.formatted(.number.precision(.fractionLength(factor.rounded() == factor ? 0 : 1))))x"
    }

    var accessibilityTitle: String {
        switch kind {
        case .ultraWide: cameraUIString("camera.lens.ultraWide")
        case .telephoto: cameraUIString("camera.lens.telephoto")
        default: localizedName
        }
    }
}

extension ShotGuideCaptureSettings {
    var clampedZoom: Double { min(max(zoomFactor, 0.5), 10) }
    var clampedExposure: Double { min(max(Double(exposureBias), -2), 2) }

    var formatTitle: String {
        if mode.isPhotoMode {
            return switch photoCodec {
            case .heif: "HEIF"
            case .jpeg: "JPEG"
            case .raw: "RAW"
            }
        } else {
            let resolution = videoResolution.displayLabel(portrait: false)
            return "\(resolution) \(Int(frameRate))"
        }
    }
}

// MARK: - Camera controls

enum CameraSettingsUIStyle {
    static let sectionSpacing: CGFloat = 10
    static let rowSpacing: CGFloat = 6
    static let rowHorizontalPadding: CGFloat = 12
    static let rowVerticalPadding: CGFloat = 10
    static let rowMinimumHeight: CGFloat = 44
    static let cornerRadius: CGFloat = 12
    static let rowFont: Font = .caption.weight(.semibold)
    static let boundedPopoverMinimumHeight: CGFloat = 160
    static let boundedPopoverMaximumHeight: CGFloat = 420
}

extension View {
    /// UIPOL1016A: shared settings row surface (same radius and size as before,
    /// with a hairline edge so rows read as system-style grouped cells).
    func cameraSettingsRowSurface() -> some View {
        background(
            .white.opacity(0.09),
            in: RoundedRectangle(cornerRadius: CameraSettingsUIStyle.cornerRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: CameraSettingsUIStyle.cornerRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.07), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }
}

enum ShotGuideCameraControlMetrics {
    static let multiCameraBottomControlsHeight: CGFloat = 152
}
