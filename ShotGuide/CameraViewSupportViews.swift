import AVFoundation
import AVKit
import CameraCore
import enum CameraCore.HorizonLeveling
import enum CameraCore.CameraMode
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CameraSourceToDisplayTransform
import enum CameraCore.MultiCameraRole
import enum CameraCore.HorizonLockMode
import struct CameraCore.OverlayNormalizedPoint
import struct CameraCore.OverlayVectorColor
import struct CameraCore.OverlayVectorDocument
import struct CameraCore.OverlayVectorPath
import enum CameraCore.OverlayVectorPathKind
import CameraOverlayKit
import CameraModesKit
import VideoModes
import MultiCameraModes
import enum MultiPhotoModeRuntime.MultiPhotoProductionResultPolicy
import CameraUI
import CoreImage
import CoreLocation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// REFSPLIT1112: small views of the camera screen, moved out of ShotGuideCameraView.swift unchanged.

struct RecordingDurationLabel: View {
    let camera: CameraCaptureController
    let formatter: DateComponentsFormatter

    var body: some View {
        Text(formatter.string(from: camera.recordingDuration) ?? "00:00")
            // UXOPT03: 표시 경과 시간을 계측할 수 있도록 식별자만 노출한다(시각 변화 없음).
            .accessibilityIdentifier("shotguide.camera.recordingDuration")
    }
}

/// Observes the same motion source as the leveling transform without
/// invalidating the full camera screen on every sensor update.
struct PhotoHorizonCropOverlay: View {
    @ObservedObject var monitor: HorizonPreviewRoll
    let source: CGSize
    /// HZFIX1029: the fixed leveling crop for an explicit photo resolution; nil follows the roll.
    var fixedCropRadians: Double? = nil
    /// Multi Photo draws the saved area as an outlined rectangle; Photo leaves it as a dimmed margin.
    var showsOutline = false
    let preview: CGRect
    let quarterTurn: Bool
    let captureRotationDegrees: Double?
    let accessibilityID: String

    #if SHOTGUIDE_RECORDING_ACCEPTANCE
    private static func logRect(_ enabled: Bool, _ line: String) {
        guard enabled else { return }
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("MPRECT.txt")
        if let handle = try? FileHandle(forWritingTo: url) { handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close() }
        else { try? line.write(to: url, atomically: true, encoding: .utf8) }
    }
    #endif

    var body: some View {
        let roll = HorizonLeveling.clampedRoll(monitor.radians ?? 0, fixedCropRadians: fixedCropRadians)
        if roll.isFinite {
            let crop = fixedCropRadians != nil || abs(roll) > 0.5 * .pi / 180
                ? HorizonLeveling.outputCropRect(
                    width: Int(source.width), height: Int(source.height), rollRadians: roll,
                    fixedCropRadians: fixedCropRadians
                ) : CGRect(origin: .zero, size: source)
            let box = VideoFramingGeometry.previewCropRect(
                source: source, crop: crop, preview: preview, quarterTurn: quarterTurn
            )
            #if SHOTGUIDE_RECORDING_ACCEPTANCE
            let _ = Self.logRect(showsOutline, "\(accessibilityID) source=\(source) crop=\(crop) preview=\(preview) quarterTurn=\(quarterTurn) box=\(box) fixed=\(String(describing: fixedCropRadians))\n")
            #endif
            let cropAccessibilityValue = captureRotationDegrees.flatMap { rotation in
                PhotoRasterGeometry.uprightEstimatedOutputSize(
                    source: crop.size,
                    requested: nil,
                    horizonRollRadians: nil,
                    captureRotationDegrees: rotation
                )
            }.map { "\(Int($0.width)) × \(Int($0.height))" }
                ?? "Output Pending · Capture orientation readback"
            ZStack {
                Path { path in
                    path.addRect(preview)
                    path.addRect(box)
                }
                .fill(.black.opacity(0.6), style: FillStyle(eoFill: true))
                Rectangle()
                    .fill(.clear) // PRVZM1015A: retain saved-frame bounds without a yellow outline.
                    .overlay { if showsOutline { Rectangle().stroke(.yellow.opacity(0.9), lineWidth: 1.5) } }
                    .frame(width: box.width, height: box.height)
                    .position(x: box.midX, y: box.midY)
                    .accessibilityIdentifier(accessibilityID)
                    .accessibilityLabel("Saved Horizon Lock crop")
                    .accessibilityValue(cropAccessibilityValue)
            }
            .allowsHitTesting(false)
        }
    }
}

struct PhotoHorizonPreviewLevel: ViewModifier {
    @ObservedObject var monitor: HorizonPreviewRoll
    let active: Bool
    /// LEVELFIX1030: a fixed-size crop corrects the tilt only up to its angle.
    var fixedCropRadians: Double? = nil

    func body(content: Content) -> some View {
        // Keep the full camera raster at native fit. The crop is shown as an
        // overlay from the same pixel geometry used by the saved image.
        let roll = active ? HorizonLeveling.clampedRoll(
            PhotoHorizonPreviewPolicy.correctionRadians(residual: monitor.radians ?? 0),
            fixedCropRadians: fixedCropRadians
        ) : 0
        content
            .rotationEffect(.radians(-roll))
            .transaction { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
    }
}

struct SceneOrientationReader: UIViewRepresentable {
    let onChange: (UIInterfaceOrientation) -> Void

    func makeUIView(context: Context) -> SceneOrientationReaderView {
        let view = SceneOrientationReaderView()
        view.onChange = onChange
        return view
    }

    func updateUIView(_ uiView: SceneOrientationReaderView, context: Context) {
        uiView.onChange = onChange
        uiView.reportOrientation()
    }
}

final class SceneOrientationReaderView: UIView {
    var onChange: ((UIInterfaceOrientation) -> Void)?
    private var lastOrientation: UIInterfaceOrientation?
    private var hasScheduledOrientationReport = false

    override func didMoveToWindow() {
        super.didMoveToWindow()
        reportOrientation()
        scheduleOrientationReport()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        reportOrientation()
        scheduleOrientationReport()
    }

    private func scheduleOrientationReport() {
        guard !hasScheduledOrientationReport else { return }
        hasScheduledOrientationReport = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.hasScheduledOrientationReport = false
            self.reportOrientation()
        }
    }

    func reportOrientation() {
        guard let orientation = window?.windowScene?.effectiveGeometry.interfaceOrientation,
              orientation != .unknown,
              orientation != lastOrientation else { return }
        lastOrientation = orientation
        onChange?(orientation)
    }
}

#Preview {
    GuideEditorView()
}

/// LITE1103: the meter changes 10 times a second. Only this view reads it, so the camera screen
/// around it is not evaluated again with every level.
struct LiveAudioWaveformOverlay: View {
    let camera: CameraCaptureController
    let isGlobalEditing: Bool
    let minimumTop: CGFloat
    let safeTop: CGFloat
    let safeLeading: CGFloat
    let orientation: CameraInterfaceOrientation
    let rotationDegrees: Double

    var body: some View {
        AdjustableAudioWaveformOverlay(
            snapshots: camera.displayedAudioWaveforms,
            readiness: camera.audioWaveformInputReadiness,
            isGlobalEditing: isGlobalEditing,
            minimumTop: minimumTop,
            safeTop: safeTop,
            safeLeading: safeLeading,
            orientation: orientation,
            rotationDegrees: rotationDegrees
        )
    }
}
