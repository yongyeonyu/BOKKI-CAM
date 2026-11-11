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
import enum MultiPhotoModeRuntime.MultiPhotoProductionResultPolicy
import CameraUI
import CoreImage
import CoreLocation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct CinematicSubjectOverlay: View {
    @ObservedObject var store: CinematicSubjectStore
    let coordinateConverter: CameraPreviewCoordinateConverter
    let onSelect: (CinematicSubject) -> Void

    var body: some View {
        GeometryReader { proxy in
            ForEach(store.subjects) { subject in
                let rect = coordinateConverter.layerRect(
                    fromMetadataRect: subject.bounds,
                    fallbackSize: proxy.size
                )
                Button {
                    onSelect(subject)
                } label: {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(
                            subject.isFixedFocus ? Color.cyan
                                : subject.focusMode == "strong" ? Color.yellow : Color.white,
                            lineWidth: subject.focusMode == "strong" || subject.isFixedFocus ? 2 : 1
                        )
                        .background(Color.clear)
                }
                .buttonStyle(.plain)
                .frame(width: max(36, rect.width), height: max(36, rect.height))
                .position(x: rect.midX, y: rect.midY)
                .accessibilityLabel(cameraUIString("camera.cinematic.subject"))
                .accessibilityValue(subject.isFixedFocus ? cameraUIString("camera.value.fixedFocus") : subject.focusMode)
                .accessibilityHint(cameraUIString("camera.cinematic.subjectHint"))
            }
        }
    }
}

struct CameraLevelFramingOverlay: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var levelHaptics = BubbleLevelHapticDriver()
    let gridLayers: [CameraGridLayer]
    let overlayDocument: OverlayVectorDocument?
    let overlayPhoto: CGImage?
    let levelEnabled: Bool
    @ObservedObject var monitor: CameraLevelMonitor
    var hapticsEnabled: Bool = true
    let visibleAspectRatio: CGFloat?
    var horizonLockMode: HorizonLockMode = .off
    /// Device/interface content rotation in degrees (0 portrait, ±90 landscape,
    /// 180 upside down). The bubble offset is rotated by this so the ball moves
    /// in the PHYSICALLY-HELD frame (x=left/right, y=up/down) in every
    /// orientation, matching what portrait feels like.
    var contentRotationDegrees: Double = 0
    var photoPhysicalOrientation: CameraPhysicalOrientation?
    /// GRIDPLACE1112: where the preview is drawn; nil centres the grid in this view as before.
    var previewPlacement: CameraPreviewPlacement? = nil

    private var bubbleOffset: CGPoint {
        BubbleLevelProjection.offset(bubbleX: monitor.bubbleX, bubbleY: monitor.bubbleY,
            gravity: monitor.levelGravity, physicalOrientation: photoPhysicalOrientation,
            contentRotationDegrees: contentRotationDegrees)
    }

    private var hapticGuidanceActive: Bool {
        levelEnabled && hapticsEnabled && monitor.isAvailable && scenePhase == .active
            && levelHaptics.supportsHaptics
    }

    private var hapticGuidanceContext: BubbleLevelHapticContext {
        .init(active: hapticGuidanceActive, physicalOrientation: photoPhysicalOrientation,
              rotationDegrees: contentRotationDegrees)
    }

    var body: some View {
        ZStack {
            CameraFramingOverlay(
                gridLayers: gridLayers,
                overlayDocument: overlayDocument,
                overlayPhoto: overlayPhoto,
                // Bubble level (below) replaces the old rotating level bar, so
                // the framing overlay renders grid/overlay only.
                levelEnabled: false,
                levelAngle: monitor.angle,
                levelStage: 0,
                visibleAspectRatio: visibleAspectRatio
            )
            .placed(on: previewPlacement)
            if horizonLockMode.isEnabled {
                HorizonLockSafeZoneOverlay(
                    mode: horizonLockMode,
                    deviceAngle: monitor.isAvailable ? monitor.angle : .zero
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            if levelEnabled && monitor.isAvailable && monitor.hasDeviceMotionSample
                && bubbleOffset.x.isFinite && bubbleOffset.y.isFinite {
                GeometryReader { proxy in
                    // 1:1 square level frame centred in the preview.
                    let side = min(proxy.size.width, proxy.size.height) * 0.34
                    let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    // Full-scale tilt: the bubble reaches the frame edge at this
                    // angle. 15° chosen because a shooting level needs fine
                    // sensitivity for the small corrections that matter — 15°
                    // full-scale gives readable travel per degree near centre
                    // (a wider range would make the bubble barely move for a
                    // 1–2° tilt, which is exactly the range users correct).
                    let fullScaleG = BubbleLevelProjection.fullScaleGravity
                    let half = side / 2
                    // BUBHAP1003: draw the exact coordinates passed to haptic guidance.
                    let rnx = Double(bubbleOffset.x)
                    let rny = Double(bubbleOffset.y)
                    let bubbleColor = levelAlignmentColor(monitor.alignment)
                    let arm = side / 2 // crosshair arm length = half the (former) box side
                    // Per-axis colour: an axis is BLUE only when its own offset
                    // is essentially at the origin (≈0.5° → normalized ~0.033,
                    // matching the precise band), GREEN when close (~2° → ~0.13),
                    // else YELLOW. The horizontal arm tracks the left/right (rnx)
                    // axis, the vertical arm the up/down (rny) axis. Both blue
                    // ⇒ the bubble is exactly at the centre origin.
                    let preciseN = sin(0.5 * .pi / 180) / fullScaleG   // ~0.033
                    let alignedN = sin(2.0 * .pi / 180) / fullScaleG   // ~0.13
                    let horizontalColor: Color = abs(rnx) <= preciseN
                        ? .blue : (abs(rnx) <= alignedN ? .green : .yellow)
                    let verticalColor: Color = abs(rny) <= preciseN
                        ? .blue : (abs(rny) <= alignedN ? .green : .yellow)
                    ZStack {
                        // Horizontal arm — coloured by the left/right axis.
                        Rectangle()
                            .fill(horizontalColor.opacity(0.9))
                            .frame(width: arm * 2, height: 1.5)
                            .animation(.easeInOut(duration: 0.15), value: horizontalColor)
                        // Vertical arm — coloured by the up/down axis.
                        Rectangle()
                            .fill(verticalColor.opacity(0.9))
                            .frame(width: 1.5, height: arm * 2)
                            .animation(.easeInOut(duration: 0.15), value: verticalColor)
                        Circle()
                            .stroke(.white.opacity(0.5), lineWidth: 1)
                            .frame(width: 10, height: 10)
                        // Small bubble.
                        Circle()
                            .fill(bubbleColor)
                            .frame(width: 12, height: 12)
                            .overlay(Circle().stroke(.black.opacity(0.5), lineWidth: 1))
                            .offset(x: rnx * half, y: rny * half)
                            .animation(.easeOut(duration: 0.08), value: rnx)
                            .animation(.easeOut(duration: 0.08), value: rny)
                            .animation(.easeInOut(duration: 0.15), value: monitor.alignment)
                    }
                    .position(center)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .task(id: hapticGuidanceContext) {
            guard hapticGuidanceActive else { return }
            let token = levelHaptics.beginSession()
            defer { levelHaptics.endSession(token) }
            // BUBCTR1003: check fresh stored coordinates at 10 Hz for center
            // arrival; off-center positions never request haptic playback.
            while !Task.isCancelled && levelHaptics.isCurrentSession(token) {
                let offset = bubbleOffset
                let now = ProcessInfo.processInfo.systemUptime
                let hasFreshSample = monitor.lastSampleUptime.map { now - $0 < 0.5 } ?? false
                await levelHaptics.update(x: Double(offset.x), y: Double(offset.y),
                    at: now, enabled: monitor.hasDeviceMotionSample && hasFreshSample && hapticGuidanceActive)
                do { try await Task.sleep(for: .milliseconds(100)) }
                catch { return }
            }
        }
        .onChange(of: hapticGuidanceContext) { _, context in
            if !context.active { levelHaptics.pause() }
        }
        .onDisappear { levelHaptics.pause() }
    }
}

/// PHZLOCK91E: 3-stage level indicator colour.
/// off = yellow (tilted), aligned = green (≤2°), precise = blue (≤0.5°).
func levelAlignmentColor(_ alignment: CameraLevelMonitor.LevelAlignment) -> Color {
    switch alignment {
    case .off: return .yellow
    case .aligned: return .green
    case .precise: return .blue
    }
}

/// Visualises the Horizon Lock correction envelope over the preview centre.
///
/// A centre crosshair marks the locked horizon. For a level mode the wedge of
/// device tilt the lock can still correct (±clamp) is left bright while the
/// area beyond it is dimmed, so the shooter sees exactly how far they may tilt
/// before the horizon can no longer be held level. 360 lock is unbounded, so
/// nothing is dimmed — a full ring and a rotating tick show the continuous
/// roll being tracked instead.
struct HorizonLockSafeZoneOverlay: View {
    let mode: HorizonLockMode
    let deviceAngle: Angle

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let radius = side * 0.34
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            ZStack {
                if let clampDegrees = mode.levelClampDegrees {
                    // Dim everything outside the ±clamp correction wedge.
                    SafeZoneDimShape(clampDegrees: clampDegrees, radius: radius)
                        .fill(.black.opacity(0.42), style: FillStyle(eoFill: true))
                    // Bright arc marking the safe correction span, on both sides
                    // of the horizon (the horizon is level every half turn).
                    ForEach([0.0, 180.0], id: \.self) { base in
                        SafeZoneArc(
                            centerDegrees: base,
                            spanDegrees: clampDegrees,
                            radius: radius
                        )
                        .stroke(.yellow.opacity(0.9), lineWidth: 2)
                    }
                } else {
                    // 360 lock: full ring, nothing dimmed.
                    Circle()
                        .stroke(.yellow.opacity(0.55), lineWidth: 1.5)
                        .frame(width: radius * 2, height: radius * 2)
                        .position(center)
                    // Rotating tick following the tracked roll.
                    Rectangle()
                        .fill(.yellow)
                        .frame(width: 2, height: radius * 0.28)
                        .position(x: center.x, y: center.y - radius + radius * 0.14)
                        .rotationEffect(deviceAngle, anchor: .center)
                }
                // Centre crosshair.
                Path { path in
                    let arm = side * 0.03
                    path.move(to: CGPoint(x: center.x - arm, y: center.y))
                    path.addLine(to: CGPoint(x: center.x + arm, y: center.y))
                    path.move(to: CGPoint(x: center.x, y: center.y - arm))
                    path.addLine(to: CGPoint(x: center.x, y: center.y + arm))
                }
                .stroke(.white.opacity(0.9), lineWidth: 1.5)
            }
        }
    }
}

/// Even-odd fill: the full preview minus the two ±clamp wedges, so filling it
/// dims only the area the lock cannot reach.
struct SafeZoneDimShape: Shape {
    let clampDegrees: Double
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        for base in [0.0, 180.0] {
            path.move(to: center)
            path.addArc(
                center: center,
                radius: radius,
                startAngle: .degrees(base - clampDegrees - 90),
                endAngle: .degrees(base + clampDegrees - 90),
                clockwise: false
            )
            path.closeSubpath()
        }
        return path
    }
}

/// Bright arc spanning ±span around a horizon reference, drawn at the wedge
/// radius. Angles are screen-space (−90° so 0° points up).
struct SafeZoneArc: Shape {
    let centerDegrees: Double
    let spanDegrees: Double
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        path.addArc(
            center: center,
            radius: radius,
            startAngle: .degrees(centerDegrees - spanDegrees - 90),
            endAngle: .degrees(centerDegrees + spanDegrees - 90),
            clockwise: false
        )
        return path
    }
}

struct FocusReticle: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 4)
            .stroke(.yellow, lineWidth: 1.5)
            .frame(width: 72, height: 72)
            .transition(.scale.combined(with: .opacity))
            .accessibilityHidden(true)
    }
}
