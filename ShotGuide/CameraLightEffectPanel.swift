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

    /// LIGHTOFF1122: the segment that is lit. Cinema has no mode of its own in the settings, so an empty
    /// stack counts as Cinema only while the user has that segment open.
    private enum Page: Hashable {
        case off, glow, starlight, cinema

        var lightMode: CameraLightEffectMode {
            switch self {
            case .glow: .glow
            case .starlight: .starlight
            case .off, .cinema: .off
            }
        }
    }
    @State private var cinemaPage = false
    private var page: Page {
        switch settings.mode {
        case .glow: .glow
        case .starlight: .starlight
        case .off: cinemaPage || !camera.photoCinema.isEmpty ? .cinema : .off
        }
    }

    private func update(_ change: (inout CameraLightEffectSettings) -> Void) {
        var value = camera.photoLightEffect
        change(&value)
        camera.setPhotoLightEffect(value)
    }

    var body: some View {
        VStack(spacing: 14) {
            still
            // LIGHTOFF1122 (user): one choice at a time. Off turns off everything on this panel, the cinema
            // techniques included, and shows no rows below, so the Light row loses its check. The cinema
            // techniques have their own segment; Glow and Starlight turn them off.
            Picker(cameraUIString("camera.light.title"), selection: Binding(
                get: { page },
                set: { choice in
                    cinemaPage = choice == .cinema
                    if choice != .cinema { camera.setPhotoCinema(CameraCinemaStack()) }
                    update { $0.mode = choice.lightMode }
                }
            )) {
                Text(cameraUIString("camera.light.off")).tag(Page.off)
                Text(cameraUIString("camera.light.glow")).tag(Page.glow)
                Text(cameraUIString("camera.light.starlight")).tag(Page.starlight)
                if camera.lightEffectAvailable { Text(verbatim: "Cinema").tag(Page.cinema) }
            }
            .pickerStyle(.segmented)
            .frame(minHeight: BokkiHitTarget.minimum)
            .disabled(camera.isRecording)
            .accessibilityIdentifier("shotguide.light.mode")

            ScrollView {
            VStack(spacing: 14) {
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
            // CINEMA1122 / LIGHTOFF1122: under its own segment; also while techniques saved before the
            // segment existed are still on next to Glow or Starlight, so nothing is drawn without its rows.
            if camera.lightEffectAvailable, page == .cinema || !camera.photoCinema.isEmpty { cinemaSection }
            }
            }
            .frame(maxHeight: 300)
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

    // MARK: CINEMA1122 — Cinema Techniques

    private var cinema: CameraCinemaStack { camera.photoCinema }

    private func updateCinema(_ change: (inout CameraCinemaStack) -> Void) {
        var value = camera.photoCinema
        change(&value)
        camera.setPhotoCinema(value)
    }

    /// The stack's strengths, each with its one discrete choice where the technique has one (the filter grade, the
    /// stock, the shutter angle). Step Printing and Shutter Angle need earlier frames, so they are offered in Video only;
    /// the presets that include them keep their values for stills.
    private var cinemaSection: some View {
        VStack(spacing: 12) {
            Text(verbatim: "Cinema Techniques")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CameraCinemaPreset.allCases, id: \.self) { preset in
                        let selected = CameraCinemaPreset.matching(cinema) == preset
                        Button {
                            camera.setPhotoCinema(selected ? CameraCinemaStack() : preset.stack)
                        } label: {
                            Text(verbatim: preset.title)
                                .font(.footnote.weight(.medium))
                                .padding(.horizontal, 12)
                                .frame(minHeight: BokkiHitTarget.minimum)
                                .background(selected ? Color.yellow : Color.secondary.opacity(0.15), in: Capsule())
                                .foregroundStyle(selected ? Color.black : Color.primary)
                        }
                        .buttonStyle(.plain)
                        .disabled(camera.isRecording)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("shotguide.cinema.preset.\(preset.rawValue)")
                    }
                }
            }
            cinemaRow("Black Pro-Mist", id: "mist", value: cinema.blackProMist.intensity,
                      set: { v in updateCinema { $0.blackProMist.intensity = v } })
            if !cinema.blackProMist.isEmpty {
                Picker("Grade", selection: Binding(get: { cinema.blackProMist.grade },
                                                   set: { g in updateCinema { $0.blackProMist.grade = g } })) {
                    ForEach(CameraBlackProMist.Grade.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("shotguide.cinema.mist.grade")
            }
            cinemaRow("Halation", id: "halation", value: cinema.halation.intensity,
                      set: { v in updateCinema { $0.halation.intensity = v } })
            if !cinema.halation.isEmpty {
                Picker("Stock", selection: Binding(get: { cinema.halation.stock },
                                                   set: { s in updateCinema { $0.halation.stock = s } })) {
                    ForEach(CameraHalation.Stock.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("shotguide.cinema.halation.stock")
            }
            cinemaRow("Anamorphic Lens", id: "anamorphic", value: cinema.anamorphic.intensity,
                      set: { v in updateCinema { $0.anamorphic.intensity = v } })
            cinemaRow("Kodak 2383 Print", id: "print", value: cinema.print.intensity,
                      set: { v in updateCinema { $0.print.intensity = v } })
            cinemaRow("Bleach Bypass", id: "bleach", value: cinema.print.bleachBypass,
                      set: { v in updateCinema { $0.print.bleachBypass = v } })
            cinemaRow("Split Diopter", id: "diopter", value: cinema.splitDiopter.intensity,
                      set: { v in updateCinema { $0.splitDiopter.intensity = v } })
            if camera.settings.mode == .video {
                cinemaRow("Step Printing", id: "step", value: cinema.stepPrinting.intensity,
                          set: { v in updateCinema { $0.stepPrinting.intensity = v } })
                cinemaRow("Shutter Angle", id: "shutter", value: cinema.shutterAngle.intensity,
                          set: { v in updateCinema { $0.shutterAngle.intensity = v } })
                if !cinema.shutterAngle.isEmpty {
                    Picker("Angle", selection: Binding(get: { cinema.shutterAngle.angle },
                                                       set: { a in updateCinema { $0.shutterAngle.angle = a } })) {
                        ForEach(CameraShutterAngle.Angle.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("shotguide.cinema.shutter.angle")
                }
            }
        }
        .accessibilityIdentifier("shotguide.cinema.section")
    }

    private func cinemaRow(_ title: String, id: String, value: Double, set: @escaping (Double) -> Void) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(verbatim: title)
                Spacer()
                Text(verbatim: percent(value))
                    .monospacedDigit()
                    .accessibilityIdentifier("shotguide.cinema.\(id).value")
            }
            Slider(value: Binding(get: { value }, set: set), in: 0...1, step: 0.05)
                .tint(.yellow)
                .frame(minHeight: BokkiHitTarget.minimum)
                .disabled(camera.isRecording)
                .accessibilityLabel(title)
                .accessibilityValue(Text(verbatim: percent(value)))
                .accessibilityIdentifier("shotguide.cinema.\(id)")
        }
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
