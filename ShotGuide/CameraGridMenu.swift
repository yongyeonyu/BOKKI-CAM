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

// REFSPLIT1112: the grid menu drawn in the camera view, moved out of CameraControlsView.swift unchanged.

/// GRIDINVIEW1112: the grid menu's open state, shared by its button and the layer that draws it.
@Observable
@MainActor
final class CameraGridMenuState {
    var presented = false
}

/// GRIDINVIEW1112: lifts the controls above the camera view's status layers while the grid menu is open, so the menu
/// is never under a banner. Only this small view reads the state, so opening the menu does not re-evaluate the camera view.
struct CameraGridMenuLift<Content: View>: View {
    let state: CameraGridMenuState
    let zIndex: Double
    @ViewBuilder let content: () -> Content

    var body: some View {
        content().zIndex(state.presented ? max(zIndex, 11) : zIndex)
    }
}

/// Where the grid button is, for the layer that draws its menu.
struct CameraGridMenuAnchorKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

/// GRIDSLOW1111 / GRIDINVIEW1112: the grid button. It reports where it is; the menu is drawn by `CameraGridMenuLayer`.
struct CameraGridMenuButton: View {
    let state: CameraGridMenuState
    let symbolName: String
    let contentRotationDegrees: Double
    let accessibilityLabel: String
    let accessibilityValue: String

    var body: some View {
        Button {
            if !state.presented { GridMenuTiming.requested(source: "tap") }
            state.presented.toggle()
        } label: {
            Image(systemName: symbolName)
                .rotationEffect(.degrees(contentRotationDegrees))
                // TOPPOS1001: anchor the menu to the full menu row, not the icon.
                .frame(height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .anchorPreference(key: CameraGridMenuAnchorKey.self, value: .bounds) { $0 }
        .task {
            // GRIDSLOW1111: `-ShotGuideUITestGridMenuProbe` opens and closes the grid menu 12 times, after the camera
            // has started, so its opening time is measured without a finger.
            guard LaunchArguments.has(.uiTestGridMenuProbe) else { return }
            try? await Task.sleep(for: .seconds(6))
            for _ in 0..<12 {
                GridMenuTiming.requested(source: "probe")
                state.presented = true
                try? await Task.sleep(for: .milliseconds(1500))
                state.presented = false
                try? await Task.sleep(for: .milliseconds(1200))
            }
            CameraDiagnostics.shared.record("grid_menu_probe_finished")
        }
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue)
        .accessibilityIdentifier("shotguide.camera.grid")
    }
}

/// GRIDINVIEW1112: the grid menu, drawn just under its button in the camera view. A touch anywhere outside it closes
/// it, as the popover did.
struct CameraGridMenuLayer<MenuContent: View>: View {
    let state: CameraGridMenuState
    let anchor: Anchor<CGRect>?
    let maxHeight: CGFloat
    @ViewBuilder let menu: (Binding<Bool>) -> MenuContent
    private static var width: CGFloat { 330 }   // OVLSEP1030: two columns of checkboxes

    var body: some View {
        if state.presented, let anchor {
            GeometryReader { proxy in
                let source = proxy[anchor]
                let width = min(Self.width, proxy.size.width - 12)
                let x = min(max(source.midX - width / 2, 6), proxy.size.width - width - 6)
                let top = source.maxY + 6
                ZStack(alignment: .topLeading) {
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture { state.presented = false }
                        .accessibilityHidden(true)
                    CameraBoundedScrollContent(maxHeight: max(120, min(maxHeight, proxy.size.height - top - 12)),
                                               singlePass: true) {
                        menu(Binding(get: { state.presented }, set: { state.presented = $0 }))
                    }
                    .cameraTopMenuSurface(width: width)
                    .offset(x: x, y: top)
                    .onAppear { GridMenuTiming.appeared() }
                }
            }
        }
    }
}

/// GRIDSLOW1111 (user: the grid menu opens slowly): from the tap to the menu's content in the view tree, and to the main
/// thread's next free turn after it, which is about when the first frame with the menu can be drawn. Every open is logged.
@MainActor
enum GridMenuTiming {
    private static var requestedAt: Double?
    private static var source = "tap"
    private static var count = 0

    static func requested(source: String) {
        requestedAt = ProcessInfo.processInfo.systemUptime
        self.source = source
    }

    static func appeared() {
        guard let start = requestedAt else { return }
        requestedAt = nil
        let appeared = ProcessInfo.processInfo.systemUptime
        count += 1
        let index = count, from = source
        DispatchQueue.main.async {
            let idle = ProcessInfo.processInfo.systemUptime
            CameraDiagnostics.shared.record("grid_menu_opened", fields: [
                "source": from, "index": String(index),
                "appear_ms": String(format: "%.1f", (appeared - start) * 1000),
                "main_free_ms": String(format: "%.1f", (idle - start) * 1000)
            ])
        }
    }
}
