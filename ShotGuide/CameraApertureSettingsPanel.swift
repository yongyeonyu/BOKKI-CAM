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

// RFC0111006: aperture presentation uses the parent settings binding and existing setter callbacks.
struct CameraApertureSettingsPanel: View {
    @Binding var settings: ShotGuideCaptureSettings
    let isCinematic: Bool
    let isRecording: Bool
    let capability: CaptureCapability
    let cinematicDefaultAperture: Float
    let cinematicApertureBinding: Binding<Double>
    let cinematicApertureRange: ClosedRange<Double>
    let cinematicAppliedAperture: Float
    let softwareApertureBinding: Binding<Double>
    let softwareApertureRange: ClosedRange<Double>
    let alignLensForHardwareAperture: () -> Void
    let notifySettingsChanged: () -> Void
    var automaticAperture: Double? = nil
    var liveAppliedAperture: Double? = nil

    @ViewBuilder
    var body: some View {
        if isCinematic {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(cameraUIString("camera.control.aperture"))
                        .font(CameraSettingsUIStyle.rowFont)
                    Spacer()
                    Button("Reset") {
                        settings.simulatedAperture = cinematicDefaultAperture
                        notifySettingsChanged()
                    }
                    .foregroundStyle(.yellow)
                }
                CameraApertureEditor(value: cinematicApertureBinding, range: cinematicApertureRange,
                    appliedValue: Double(cinematicAppliedAperture),
                    title: cameraUIString("camera.accessibility.cinematicAperture"),
                    accessibilityPrefix: "shotguide.camera.aperture.cinematic")
            }
            .padding(16)
            .disabled(isRecording)
        } else {
            softwareAperturePopoverContent
        }
    }

    /// APRALL2801: software depth-of-field controls for non-Cinematic modes.
    /// APRAUT1007: the inactive override is Auto; preserve the saved manual value.
    private var softwareAperturePopoverContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: Binding(
                get: { settings.softwareApertureEnabled },
                set: {
                    if $0, !settings.softwareApertureEnabled { alignLensForHardwareAperture() }
                    settings.softwareApertureEnabled = $0
                    notifySettingsChanged()
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(cameraUIString("camera.control.aperture"))
                    Text(settings.softwareApertureEnabled ? "Manual" : cameraUIString("camera.value.automatic"))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                        .accessibilityIdentifier("shotguide.camera.aperture.controlMode")
                }
            }
            .toggleStyle(.switch)
            .tint(.yellow)
            .accessibilityIdentifier("shotguide.camera.softwareApertureToggle")

            if !settings.softwareApertureEnabled, automaticAperture == nil {
                Text("Auto · —")
                    .font(.title2.monospacedDigit())
                    .accessibilityIdentifier("shotguide.camera.aperture.adjustment.value")
            } else {
                CameraApertureEditor(value: Binding(
                        get: { settings.softwareApertureEnabled ? softwareApertureBinding.wrappedValue : (automaticAperture ?? softwareApertureRange.lowerBound) },
                        set: { softwareApertureBinding.wrappedValue = $0 }), range: softwareApertureRange,
                    appliedValue: settings.softwareApertureEnabled ? (liveAppliedAperture
                        ?? (capability.hardwareApertureStatus.isActive ? Double(capability.hardwareApertureStatus.appliedAperture) : nil)) : nil,
                    title: cameraUIString("camera.control.aperture"),
                    accessibilityPrefix: "shotguide.camera.aperture.adjustment")
                .disabled(!settings.softwareApertureEnabled || isRecording)
                .opacity(settings.softwareApertureEnabled ? 1 : 0.4)
            }
        }
        .padding(16)
    }

}
