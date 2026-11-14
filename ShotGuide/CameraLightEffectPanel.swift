import CameraLUTRender
import CameraMediaProcessing
import CameraUI
import SwiftUI
import UIKit

/// GLOW1114 / STAR1114 (user): the Light panel, reached from the one "Light" entry in the look picker.
/// Off / Glow / Starlight, and only the chosen effect's rows below. A still from the preview shows the
/// result; it is grabbed each time the panel opens and redrawn as the values move. The rows use the
/// picker's own slider style (the look intensity row).
struct CameraLightEffectPanel: View {
    let camera: CameraCaptureController
    let onDone: () -> Void

    private var settings: CameraLightEffectSettings { camera.photoLightEffect }

    private func update(_ change: (inout CameraLightEffectSettings) -> Void) {
        var value = camera.photoLightEffect
        change(&value)
        camera.setPhotoLightEffect(value)
    }

    var body: some View {
        VStack(spacing: 14) {
            still
            Picker(cameraUIString("camera.light.title"), selection: Binding(
                get: { settings.mode },
                set: { mode in update { $0.mode = mode } }
            )) {
                Text(cameraUIString("camera.light.off")).tag(CameraLightEffectMode.off)
                Text(cameraUIString("camera.light.glow")).tag(CameraLightEffectMode.glow)
                Text(cameraUIString("camera.light.starlight")).tag(CameraLightEffectMode.starlight)
            }
            .pickerStyle(.segmented)
            .frame(minHeight: BokkiHitTarget.minimum)
            .disabled(camera.isRecording)
            .accessibilityIdentifier("shotguide.light.mode")

            switch settings.mode {
            case .off:
                EmptyView()
            case .glow:
                row("camera.light.angle", id: "angle", text: "\(Int(settings.glow.angleDegrees.rounded()) % 360)°",
                    value: Binding(get: { settings.glow.angleDegrees.rounded() },
                                   set: { angle in update { $0.glow.angleDegrees = angle } }),
                    range: 0...359, step: 1)
                row("camera.light.length", id: "length", text: percent(settings.glow.length),
                    value: Binding(get: { settings.glow.length },
                                   set: { length in update { $0.glow.length = length } }),
                    range: 0...CameraLightStreak.maximumLength, step: 0.05)
                row("camera.light.intensity", id: "intensity", text: percent(settings.glow.intensity),
                    value: Binding(get: { settings.glow.intensity },
                                   set: { amount in update { $0.glow.intensity = amount } }),
                    range: 0...1, step: 0.05)
            case .starlight:
                row("camera.light.points", id: "points", text: "\(settings.starlight.points)",
                    value: Binding(get: { Double(settings.starlight.points) },
                                   set: { points in update { $0.starlight.points = Int(points.rounded()) } }),
                    range: 4...8, step: 2)
                row("camera.light.length", id: "length", text: percent(settings.starlight.length),
                    value: Binding(get: { settings.starlight.length },
                                   set: { length in update { $0.starlight.length = length } }),
                    range: 0...CameraStarlight.maximumLength, step: 0.02)
                row("camera.light.intensity", id: "intensity", text: percent(settings.starlight.intensity),
                    value: Binding(get: { settings.starlight.intensity },
                                   set: { amount in update { $0.starlight.intensity = amount } }),
                    range: 0...1, step: 0.05)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .navigationTitle(cameraUIString("camera.light.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(cameraUIString("camera.action.done")) { onDone() }
                    .accessibilityIdentifier("shotguide.light.done")
            }
        }
        .onAppear { camera.beginLightPanel() }
        .onDisappear { camera.endLightPanel() }
        .accessibilityIdentifier("shotguide.light.panel")
    }

    private var still: some View {
        ZStack {
            Color.black
            if let image = camera.lightPanelStill {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView()
                    .tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .bottomLeading) {
            if camera.lightPanelSource?.origin == "reference" {
                Text(cameraUIString("camera.light.sample"))
                    .font(.caption)
                    .foregroundStyle(.white)
                    .padding(8)
                    .shadow(color: .black.opacity(0.5), radius: 2)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(cameraUIString("camera.light.preview"))
        .accessibilityIdentifier("shotguide.light.still")
    }

    private func row(_ titleKey: String, id: String, text: String, value: Binding<Double>,
                     range: ClosedRange<Double>, step: Double) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(cameraUIString(titleKey))
                Spacer()
                Text(verbatim: text)
                    .monospacedDigit()
                    .accessibilityIdentifier("shotguide.light.\(id).value")
            }
            Slider(value: value, in: range, step: step)
                .tint(.yellow)
                .frame(minHeight: BokkiHitTarget.minimum)
                .disabled(camera.isRecording)
                .accessibilityLabel(cameraUIString(titleKey))
                .accessibilityValue(Text(verbatim: text))
                .accessibilityIdentifier("shotguide.light.\(id)")
        }
    }

    private func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }
}
