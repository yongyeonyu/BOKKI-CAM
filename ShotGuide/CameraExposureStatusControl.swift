import enum CameraCore.CameraMode
import enum CameraCore.HorizonLockResponsiveness
import CameraCore
import enum CameraCore.CaptureOutputStoragePolicy
import enum CameraCore.MultiPhotoCompositionFOV
import CameraUI
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import Foundation
import PhotosUI
import SwiftUI
import UIKit

/// Tappable EV readout in the top bar. Tapping opens an exposure-compensation
/// slider popover; previously the "EV 0" text did nothing when tapped.
struct ExposureStatusControl: View {
    let title: String
    let accessibilityValue: String
    let binding: Binding<Double>
    let resetAction: () -> Void
    // UIMIN1018A: exposure mode (Auto/Manual) and the manual ISO/shutter live here,
    // not in the settings panel.
    let supportsManual: Bool
    let mode: Binding<CaptureExposureControlMode>
    let isoBinding: Binding<Double>
    let isoRange: ClosedRange<Double>
    let isoReset: () -> Void
    var rotationDegrees: Double = 0
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            // EXPICN1031: a single icon instead of the "EV +0.0" text; yellow when the
            // exposure is not plain auto. The value is in the popover.
            Image(systemName: "plusminus.circle")
                .foregroundStyle(isAdjusted ? .yellow : .white)
                .rotationEffect(.degrees(rotationDegrees))
                .frame(height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isPresented, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
            // EXPICN1031: same chrome as the other top-bar menus — headline title,
            // Auto/Manual as choice rows, then the slider for the selected mode.
            CameraBoundedScrollContent {
                Text("Exposure")
                    .font(.headline)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                if supportsManual {
                    ForEach([CaptureExposureControlMode.automatic, .manual], id: \.self) { choice in
                        Button {
                            mode.wrappedValue = choice
                        } label: {
                            CameraTopPopoverChoice(
                                title: choice == .automatic ? "Auto" : "Manual",
                                selected: mode.wrappedValue == choice
                            )
                        }
                        .accessibilityIdentifier("shotguide.camera.exposure.mode.\(choice == .automatic ? "auto" : "manual")")
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    if mode.wrappedValue == .manual, supportsManual {
                        HStack {
                            Text("ISO \(Int(isoBinding.wrappedValue.rounded()))")
                                .monospacedDigit()
                            Spacer()
                            Button("Reset", action: isoReset)
                        }
                        Slider(value: isoBinding, in: isoRange, step: 1)
                            .tint(.yellow)
                            .accessibilityLabel("Manual ISO")
                            .accessibilityIdentifier("shotguide.camera.exposure.iso")
                    } else {
                        HStack {
                            Text(title)
                                .monospacedDigit()
                            Spacer()
                            Button("Reset", action: resetAction)
                        }
                        Slider(value: binding, in: -2...2, step: 0.1)
                            .tint(.yellow)
                            .accessibilityLabel("Exposure compensation")
                    }
                }
                .font(.system(size: 15))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .cameraTopPopoverSurface()
        }
        .accessibilityLabel(accessibilityValue)
        .accessibilityValue(title)
        .accessibilityIdentifier("shotguide.camera.exposureStatus")
    }

    private var isAdjusted: Bool {
        mode.wrappedValue == .manual || abs(binding.wrappedValue) >= 0.05
    }
}
struct CameraControlsPreview: View {
    @State private var mode: CameraMode = .photo
    @State private var settings = ShotGuideCaptureSettings.default
    @State private var isRecording = false
    @State private var isExpanded = true

    var body: some View {
        CameraControlsView(
            mode: $mode,
            settings: $settings,
            isRecording: $isRecording,
            isExpanded: $isExpanded,
            onCapture: {},
            onFlipCamera: {},
            onGuides: {},
            onEdit: {}
        )
        .frame(maxHeight: .infinity)
    }
}
