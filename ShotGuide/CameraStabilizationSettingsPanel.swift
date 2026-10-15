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

// RFC0111006: preserve recording guards, selected stabilization and hardware readback.
struct CameraStabilizationSettingsPanel: View {
    @Binding var settings: ShotGuideCaptureSettings
    @Binding var isRecording: Bool
    @Binding var isStabilizationPopoverPresented: Bool
    let capability: CaptureCapability
    let stabilizationChoiceTitle: (VideoStabilizationChoice) -> String
    let stabilizationModeTitle: (Int) -> String
    let stabilizationStatusText: (VideoStabilizationStatus?) -> String
    let notifySettingsChanged: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(VideoStabilizationChoice.userChoices, id: \.self) { choice in
                Button {
                    guard !isRecording else { return }
                    isStabilizationPopoverPresented = false
                    settings.videoStabilizationChoice = choice
                    notifySettingsChanged()
                } label: {
                    CameraTopPopoverChoice(
                        title: stabilizationChoiceTitle(choice),
                        selected: settings.effectiveVideoStabilizationChoice == choice
                    )
                }
                .buttonStyle(.plain)
                .disabled(isRecording)
                .accessibilityIdentifier("shotguide.camera.stabilizationChoice.\(choice.rawValue)")
            }
            Divider().overlay(.white.opacity(0.2)).padding(.vertical, 8)
            VStack(alignment: .leading, spacing: 6) {
                Text("Hardware EIS").font(.caption.weight(.semibold))
                Text("Selected · \(stabilizationChoiceTitle(settings.effectiveVideoStabilizationChoice))")
                if settings.horizonLockMode.isEnabled {
                    // STBOF1015A: selected EIS On is not proof of gyro shake.
                    Text("Horizon Lock · Roll correction")
                    Text("Hardware EIS is off while Horizon Lock is active")
                } else if settings.usesMultiCamSession {
                    ForEach(["front", "back"], id: \.self) { side in
                        Text("\(side == "front" ? "Front" : "Rear") · \(stabilizationStatusText(capability.multiCameraStabilization[side]))")
                    }
                    if settings.multiCamProcessingMode == .hardwareOnly {
                        Text("HW preview stabilization depends on device support. Select SW + HW to preview the capture frames.")
                    }
                } else {
                    Text("Applied · \(capability.activeVideoStabilizationModeRawValue.map(stabilizationModeTitle) ?? "Pending")")
                    if settings.effectiveVideoStabilizationChoice != .off,
                       capability.activeVideoStabilizationModeRawValue == 0 {
                        Text("Stabilization is not active")
                    }
                }
            }
            .font(.caption)
            .foregroundStyle(.white.opacity(0.7))
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("shotguide.camera.stabilizationStatus")
        }
        .padding(.top, 8)
    }
}
