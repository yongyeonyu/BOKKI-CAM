@preconcurrency import AVFoundation
import CameraCore
import CameraUI
import CoreImage
import MultiPhotoModeRuntime
import MetalKit
import QuartzCore
import SwiftUI
import UIKit

final class MultiPhotoMetalView: MTKView {
    weak var surfaceCoordinator: MultiPhotoPreviewSurfaceCoordinator?
}

struct MultiPhotoTextureView: UIViewRepresentable {
    let role: MultiCameraRole
    let coordinator: MultiPhotoPreviewSurfaceCoordinator
    let targetAspectRatio: CGFloat?

    func makeUIView(context: Context) -> MultiPhotoMetalView {
        let view = MultiPhotoMetalView()
        view.surfaceCoordinator = coordinator
        coordinator.register(view, for: role, targetAspectRatio: targetAspectRatio)
        return view
    }

    func updateUIView(_ view: MultiPhotoMetalView, context: Context) {
        coordinator.register(view, for: role, targetAspectRatio: targetAspectRatio)
    }

    static func dismantleUIView(_ view: MultiPhotoMetalView, coordinator: ()) {
        view.surfaceCoordinator?.unregister(view)
        view.surfaceCoordinator = nil
    }
}

struct MultiPhotoInteractionView: UIViewRepresentable {
    let sourceAspectRatio: CGFloat?
    let targetAspectRatio: CGFloat?
    let onTap: (CGPoint) -> Void
    let onLongPress: (CGPoint) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        let longPress = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleLongPress(_:))
        )
        longPress.minimumPressDuration = 0.45
        tap.require(toFail: longPress)
        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(longPress)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject {
        var parent: MultiPhotoInteractionView

        init(parent: MultiPhotoInteractionView) {
            self.parent = parent
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            parent.onTap(normalizedPoint(gesture.location(in: view), in: view.bounds))
        }

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let view = gesture.view else { return }
            parent.onLongPress(normalizedPoint(gesture.location(in: view), in: view.bounds))
        }

        private func normalizedPoint(_ point: CGPoint, in bounds: CGRect) -> CGPoint {
            let content = multiPhotoContentRect(
                sourceAspectRatio: parent.sourceAspectRatio,
                targetAspectRatio: parent.targetAspectRatio,
                in: bounds
            )
            return CGPoint(
                x: min(max((point.x - content.minX) / max(content.width, 1), 0), 1),
                y: min(max((point.y - content.minY) / max(content.height, 1), 0), 1)
            )
        }
    }
}

struct MultiPhotoFocusReticleOverlay: View {
    let state: MultiPhotoFocusState
    let sourceAspectRatio: CGFloat?
    let targetAspectRatio: CGFloat?

    var body: some View {
        GeometryReader { proxy in
            let content = multiPhotoContentRect(
                sourceAspectRatio: sourceAspectRatio,
                targetAspectRatio: targetAspectRatio,
                in: CGRect(origin: .zero, size: proxy.size)
            )
            VStack(spacing: 3) {
                ZStack {
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(Color.yellow, lineWidth: 1.5)
                        .frame(width: 38, height: 38)
                    switch state.phase {
                    case .adjusting, .queued:
                        ProgressView().tint(.yellow).scaleEffect(0.65)
                    case .locked:
                        Image(systemName: "lock.fill")
                            .font(.caption.bold())
                            .foregroundStyle(.yellow)
                    case .failed, .tooClose:
                        Image(systemName: "exclamationmark")
                            .font(.caption.bold())
                            .foregroundStyle(.yellow)
                    case .idle, .converged:
                        EmptyView()
                    }
                }
                if state.phase == .tooClose {
                    Text("Near focus limit · Move farther away")
                        .font(.caption2.bold())
                        .foregroundStyle(.yellow)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.68), in: Capsule())
                }
            }
            .position(
                x: content.minX + state.displayPoint.x * content.width,
                y: content.minY + state.displayPoint.y * content.height
            )
        }
        .accessibilityHidden(true)
    }
}

func multiPhotoContentRect(
    sourceAspectRatio: CGFloat?,
    targetAspectRatio: CGFloat?,
    in bounds: CGRect
) -> CGRect {
    let target = cameraPreviewWidthFitRect(aspectRatio: targetAspectRatio, in: bounds)
    // GRIDNIGHT1112: the Metal draw scales the picture to fit inside the target (`min` of the two scales), so a
    // picture taller than the target (the phone held sideways) is pillarboxed. Grid, overlay, focus taps and the
    // reticle use this rectangle, so it is the fitted one, not one overflowing the tile.
    guard let sourceAspectRatio, sourceAspectRatio.isFinite, sourceAspectRatio > 0,
          target.width > 0, target.height > 0 else { return target }
    if sourceAspectRatio >= target.width / target.height {
        return cameraPreviewWidthFitRect(aspectRatio: sourceAspectRatio, in: target)
    }
    let width = target.height * sourceAspectRatio
    return CGRect(x: target.midX - width / 2, y: target.minY, width: width, height: target.height)
}

/// WIDTHFIT1025: the shared "가로 맞춤" rule — the image matches the slot's width and the height
/// follows the aspect, overflowing (and being clipped) instead of letterboxing.
///
/// TOPCLR1025 applied this to the single viewfinder after a 16:9 frame kept shrinking to fit the
/// band and left black bars on both sides. Every other preview surface (multi-photo cells,
/// multi-camera panes) had the same behaviour, so they use this rule too.
///
/// `aspectRatio` is width / height.
func cameraPreviewWidthFitRect(aspectRatio: CGFloat?, in bounds: CGRect) -> CGRect {
    guard let aspectRatio, aspectRatio.isFinite, aspectRatio > 0,
          bounds.width > 0, bounds.height > 0 else { return bounds }
    let height = bounds.width / aspectRatio
    return CGRect(
        x: bounds.minX,
        y: bounds.midY - height / 2,
        width: bounds.width,
        height: height
    )
}

/// MPRECT1031: the photo raster as it sits inside the preview content rect. The preview feed and the
/// photo raster can differ in aspect (9:16 feed, 3:4 photo); the raster covers the content rect, so the
/// saved-area box is computed against that rect, not against the feed's.
func multiPhotoRasterRect(raster: CGSize, content: CGRect, quarterTurn: Bool) -> CGRect {
    let upright = quarterTurn ? CGSize(width: raster.height, height: raster.width) : raster
    guard upright.width > 0, upright.height > 0, content.width > 0, content.height > 0 else { return content }
    let scale = max(content.width / upright.width, content.height / upright.height)
    let size = CGSize(width: upright.width * scale, height: upright.height * scale)
    return CGRect(x: content.midX - size.width / 2, y: content.midY - size.height / 2, width: size.width, height: size.height)
}

/// LEVVIEW1031: the Horizon viewfinder choice shared by every mode.
enum HorizonLevelView {
    static let storageKey = "camera.horizon.levelViewCropped"
}

/// Scales a leveled single-camera preview so the saved crop (Photo's crop maths) fills the view.
/// The preview frame has the raster's aspect, so the scale needs no geometry reader.
struct HorizonZoomToRaster: ViewModifier {
    @ObservedObject var monitor: HorizonPreviewRoll
    let active: Bool
    let raster: CGSize?
    let fixedCropRadians: Double?

    func body(content: Content) -> some View {
        content.scaleEffect(scale)
    }

    private var scale: CGFloat {
        guard active, let raster, raster.width > 1, raster.height > 1 else { return 1 }
        let roll = HorizonLeveling.clampedRoll(
            PhotoHorizonPreviewPolicy.correctionRadians(residual: monitor.radians ?? 0),
            fixedCropRadians: fixedCropRadians
        )
        guard roll.isFinite, fixedCropRadians != nil || abs(roll) > 0.5 * .pi / 180 else { return 1 }
        let crop = HorizonLeveling.outputCropRect(
            width: Int(raster.width), height: Int(raster.height), rollRadians: roll,
            fixedCropRadians: fixedCropRadians
        )
        guard crop.width > 0, crop.height > 0 else { return 1 }
        return max(1, min(raster.width / crop.width, raster.height / crop.height))
    }
}
