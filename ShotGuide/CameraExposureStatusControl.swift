import enum CameraCore.CameraMode
import enum CameraCore.HorizonLockResponsiveness
import CameraCore
import enum CameraCore.CaptureOutputStoragePolicy
import enum CameraCore.MultiPhotoCompositionFOV
import CameraInteractionKit
import CameraMediaProcessing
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
    let shutterDurations: [Double]
    let shutterTitle: (Double) -> String
    let shutterBinding: Binding<Double>
    @State private var isPresented = false
    private var disabled: Bool { false }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(mode.wrappedValue == .manual ? .yellow : .white.opacity(0.88))
                .lineLimit(1)
                .frame(height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .popover(isPresented: $isPresented, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Exposure")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    if supportsManual {
                        Picker("Exposure mode", selection: mode) {
                            Text("Auto").tag(CaptureExposureControlMode.automatic)
                            Text("Manual").tag(CaptureExposureControlMode.manual)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 150)
                        .accessibilityIdentifier("shotguide.camera.exposure.mode")
                    }
                }
                if mode.wrappedValue == .manual, supportsManual {
                    HStack {
                        Text("ISO \(Int(isoBinding.wrappedValue.rounded()))")
                            .font(.caption.monospacedDigit())
                        Spacer()
                        Button("Reset", action: isoReset).font(.caption)
                    }
                    Slider(value: isoBinding, in: isoRange, step: 1)
                        .tint(.yellow)
                        .accessibilityLabel("Manual ISO")
                        .accessibilityIdentifier("shotguide.camera.exposure.iso")
                    HStack {
                        Text("Shutter").font(.caption)
                        Spacer()
                        Picker("Shutter", selection: shutterBinding) {
                            ForEach(shutterDurations, id: \.self) { duration in
                                Text(shutterTitle(duration)).tag(duration)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(.white)
                        .accessibilityIdentifier("shotguide.camera.exposure.shutter")
                    }
                } else {
                    HStack {
                        Text("Compensation").font(.caption)
                        Spacer()
                        Button("Reset", action: resetAction).font(.caption)
                    }
                    Slider(value: binding, in: -2...2, step: 0.1)
                        .tint(.yellow)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("Exposure compensation")
                }
            }
            .frame(width: 300)
            .padding(16)
            .cameraTopPopoverSurface()
        }
        .accessibilityLabel(accessibilityValue)
        .accessibilityIdentifier("shotguide.camera.exposureStatus")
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
