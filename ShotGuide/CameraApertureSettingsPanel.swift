import enum CameraCore.CameraMode
import enum CameraCore.HorizonLockResponsiveness
import CameraCore
import enum CameraCore.CaptureOutputStoragePolicy
import enum CameraCore.MultiPhotoCompositionFOV
import CameraMediaProcessing
import CameraUI
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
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
    var portraitEffectsAvailable = false
    var onTogglePortraitEffects: ((Bool) -> Void)?

    // APRFIX1015: Portrait renders its own depth setting; edit that same value.
    private var usesPortraitDepth: Bool { settings.mode == .portrait && !capability.hardwareApertureStatus.isSupported }
    private var manualEnabled: Bool {
        usesPortraitDepth ? settings.portraitEffects.backgroundBlurEnabled : settings.softwareApertureEnabled
    }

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
            if portraitEffectsAvailable, settings.mode == .photo || settings.mode == .portrait {
                // PORMRG1030: Portrait lives under Photo now (depth blur, lighting, composition guide).
                Toggle("Portrait effects", isOn: Binding(
                    get: { settings.mode == .portrait },
                    set: { onTogglePortraitEffects?($0) }
                ))
                .toggleStyle(.switch)
                .tint(.yellow)
                .accessibilityIdentifier("shotguide.camera.portraitEffectsToggle")
                .disabled(isRecording)
            }
            Toggle(isOn: Binding(
                get: { manualEnabled },
                set: {
                    if usesPortraitDepth {
                        settings.portraitEffects.backgroundBlurEnabled = $0
                    } else {
                        if $0, !manualEnabled { alignLensForHardwareAperture() }
                        settings.softwareApertureEnabled = $0
                    }
                    notifySettingsChanged()
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(cameraUIString("camera.control.aperture"))
                    Text(manualEnabled ? "Manual" : cameraUIString("camera.value.automatic"))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                        .accessibilityIdentifier("shotguide.camera.aperture.controlMode")
                }
            }
            .toggleStyle(.switch)
            .tint(.yellow)
            .accessibilityIdentifier("shotguide.camera.softwareApertureToggle")
            .disabled(isRecording)

            // APRFIX1015: dragging in Auto explicitly selects Manual. Keeping the
            // editor disabled prevented its setter from ever enabling the override.
            if !manualEnabled {
                Text(automaticAperture.map { "Auto · " + ApertureControlScale.title($0) } ?? "Auto · —")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
            }
            CameraApertureEditor(value: softwareApertureBinding, range: softwareApertureRange,
                appliedValue: manualEnabled ? (liveAppliedAperture
                    ?? (capability.hardwareApertureStatus.isActive ? Double(capability.hardwareApertureStatus.appliedAperture) : nil)) : nil,
                title: cameraUIString("camera.control.aperture"),
                accessibilityPrefix: "shotguide.camera.aperture.adjustment")
                .disabled(isRecording)
        }
        .padding(16)
    }

}
