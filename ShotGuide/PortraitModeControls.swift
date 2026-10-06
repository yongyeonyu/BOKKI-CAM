import CameraMediaProcessing
import CameraUI
import SwiftUI

/// PORTRA1003: direct Portrait controls use the camera's existing dark dropdowns.
struct PortraitModeBar: View {
    @Binding var settings: ShotGuideCaptureSettings
    let onSettingsChanged: () -> Void
    @State private var showingBackgroundControls = false

    var body: some View {
        HStack(spacing: 12) {
            Button { showingBackgroundControls.toggle() } label: {
                HStack(spacing: 8) {
                    CameraApertureIris(value: settings.portraitEffects.sanitizedApertureFNumber, range: 1.4...16)
                        .frame(width: 20, height: 20)
                    Text(settings.portraitEffects.effectiveApertureFNumber.map(ApertureControlScale.title)
                        ?? String(localized: "Blur off"))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Portrait background blur")
            .accessibilityValue(settings.portraitEffects.effectiveApertureFNumber.map(ApertureControlScale.title)
                ?? String(localized: "Blur off"))
            .accessibilityIdentifier("shotguide.portrait.background.menu")
            .popover(isPresented: $showingBackgroundControls, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
                PortraitBackgroundControls(settings: $settings, onSettingsChanged: onSettingsChanged)
                    .padding(16)
                    .cameraTopPopoverSurface()
            }
            Divider().frame(height: 20).overlay(.white.opacity(0.3))
            CameraTopSelectionMenu(
                title: "Portrait Lighting", selected: settings.portraitLightingEffect,
                options: PortraitLightingEffect.allCases,
                optionTitle: { $0.title },
                onSelect: {
                    settings.portraitLightingEffect = $0
                    onSettingsChanged()
                },
                optionIdentifier: { "shotguide.portrait.lighting.\($0.rawValue)" }
            ) {
                Label(settings.portraitLightingEffect.title, systemImage: "lightbulb")
                    .lineLimit(1)
            }
            .accessibilityIdentifier("shotguide.portrait.lighting.menu")
            Button {
                settings.portraitEffects.compositionGuideEnabled.toggle()
                onSettingsChanged()
            } label: {
                Image(systemName: "person.crop.rectangle")
                    .foregroundStyle(settings.portraitEffects.compositionGuideEnabled ? .yellow : .white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Portrait composition guide")
            .accessibilityValue(settings.portraitEffects.compositionGuideEnabled ? "On" : "Off")
            .accessibilityIdentifier("shotguide.portrait.guide.toggle")
        }
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct PortraitBackgroundControls: View {
    @Binding var settings: ShotGuideCaptureSettings
    let onSettingsChanged: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Background blur", isOn: preference(\.backgroundBlurEnabled))
                .accessibilityIdentifier("shotguide.portrait.background.toggle")
            if settings.portraitEffects.backgroundBlurEnabled {
                Text("Depth of field")
                CameraApertureEditor(value: Binding(
                    get: { settings.portraitEffects.sanitizedApertureFNumber },
                    set: {
                        settings.portraitEffects.apertureFNumber = $0
                        onSettingsChanged()
                    }
                ), range: 1.4...16, title: "Portrait depth of field",
                   accessibilityPrefix: "shotguide.portrait.background.aperture")
                HStack {
                    Text("More blur")
                    Spacer()
                    Text("Less blur")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Toggle("Face priority", isOn: preference(\.facePriorityEnabled))
                .accessibilityIdentifier("shotguide.portrait.facePriority.toggle")
            Toggle("Composition guide", isOn: preference(\.compositionGuideEnabled))
                .accessibilityIdentifier("shotguide.portrait.guide.setting")
            if settings.photoCodec == .raw || settings.livePhotoEnabled {
                Text("Portrait effects require HEIF or JPEG with Live Photo off.")
                    .font(.caption)
                    .foregroundStyle(.yellow)
                    .accessibilityIdentifier("shotguide.portrait.unsupported")
            } else {
                Text("Keep the subject separate from the background for a clearer portrait.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .font(.subheadline)
        .tint(.yellow)
    }

    private func preference(_ key: WritableKeyPath<PortraitEffectsConfiguration, Bool>) -> Binding<Bool> {
        Binding(
            get: { settings.portraitEffects[keyPath: key] },
            set: {
                settings.portraitEffects[keyPath: key] = $0
                onSettingsChanged()
            }
        )
    }
}
