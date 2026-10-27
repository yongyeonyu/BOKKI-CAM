import CameraMediaProcessing
import CameraUI
import SwiftUI

/// PORTRA1003: direct Portrait controls use the camera's existing dark dropdowns.
struct PortraitModeBar: View {
    @Binding var settings: ShotGuideCaptureSettings
    /// APRPOR1017B: physical lens aperture readback; the chip drives the lens when supported.
    var hardwareAperture: HardwareApertureCapabilityStatus = .unavailable
    let onSettingsChanged: () -> Void
    @State private var showingBackgroundControls = false

    private var usesHardwareAperture: Bool { hardwareAperture.isSupported }
    private var hardwareRange: ClosedRange<Double> { hardwareAperture.editingRange }
    private var chipValue: Double {
        usesHardwareAperture
            ? min(max(settings.portraitEffects.sanitizedApertureFNumber, hardwareRange.lowerBound), hardwareRange.upperBound)
            : settings.portraitEffects.sanitizedApertureFNumber
    }
    private var chipTitle: String {
        guard settings.portraitEffects.effectiveApertureFNumber != nil else { return String(localized: "Blur off") }
        return ApertureControlScale.title(chipValue)
    }

    var body: some View {
        HStack(spacing: 12) {
            Button { showingBackgroundControls.toggle() } label: {
                HStack(spacing: 8) {
                    CameraApertureIris(value: chipValue, range: usesHardwareAperture ? hardwareRange : 1.4...16)
                        .frame(width: 20, height: 20)
                    Text(chipTitle)
                    if usesHardwareAperture {
                        Text("HW")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(.yellow, in: Capsule())
                            .foregroundStyle(.black)
                            .accessibilityIdentifier("shotguide.portrait.background.hardwareBadge")
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Portrait background blur")
            .accessibilityValue(chipTitle)
            .accessibilityIdentifier("shotguide.portrait.background.menu")
            .popover(isPresented: $showingBackgroundControls, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
                PortraitBackgroundControls(settings: $settings, hardwareAperture: hardwareAperture,
                                           onSettingsChanged: onSettingsChanged)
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
                optionIdentifier: { "shotguide.portrait.lighting.\($0.rawValue)" },
                optionSymbol: { $0.menuSymbol },
                optionTint: { $0.menuTint }
            ) {
                // FIX26-1028 (#24): the button carries the selected effect's icon and tone.
                Label {
                    Text(settings.portraitLightingEffect.title)
                } icon: {
                    Image(systemName: settings.portraitLightingEffect.menuSymbol)
                        .foregroundStyle(settings.portraitLightingEffect.menuTint)
                }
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
    var hardwareAperture: HardwareApertureCapabilityStatus = .unavailable
    let onSettingsChanged: () -> Void

    private var usesHardwareAperture: Bool { hardwareAperture.isSupported }
    private var apertureRange: ClosedRange<Double> {
        usesHardwareAperture ? hardwareAperture.editingRange : 1.4...16
    }
    private var hardwareStops: [Double] { hardwareAperture.recommendedStops.map(Double.init) }
    /// APRPOR1017B: one Portrait value. With a physical variable aperture the capture
    /// service drives the lens from it (clamped to the lens range); otherwise it is the
    /// software depth-of-field blur.
    private var apertureBinding: Binding<Double> {
        Binding(
            get: {
                min(max(settings.portraitEffects.sanitizedApertureFNumber, apertureRange.lowerBound), apertureRange.upperBound)
            },
            set: { value in
                let clamped = min(max(value, apertureRange.lowerBound), apertureRange.upperBound)
                let stops = hardwareStops
                settings.portraitEffects.apertureFNumber = usesHardwareAperture && stops.count >= 2
                    ? (stops.min { abs($0 - clamped) < abs($1 - clamped) } ?? clamped)
                    : clamped
                onSettingsChanged()
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Background blur", isOn: preference(\.backgroundBlurEnabled))
                .accessibilityIdentifier("shotguide.portrait.background.toggle")
            if settings.portraitEffects.backgroundBlurEnabled {
                Text(usesHardwareAperture ? "Lens aperture" : "Depth of field")
                CameraApertureEditor(value: apertureBinding, range: apertureRange,
                   stops: usesHardwareAperture ? hardwareStops : [],
                   title: usesHardwareAperture ? "Portrait lens aperture" : "Portrait depth of field",
                   accessibilityPrefix: "shotguide.portrait.background.aperture")
                HStack {
                    Text("More blur")
                    Spacer()
                    Text("Less blur")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if settings.portraitLightingEffect != .natural {
                // UIMIN1018B: lighting intensity moved here from the settings panel.
                Text("Lighting intensity \(Int((Double(settings.portraitLightingIntensity) * 100).rounded()))%")
                Slider(value: Binding(
                    get: { Double(settings.portraitLightingIntensity) },
                    set: { settings.portraitLightingIntensity = Float(min(max($0, 0), 1)); onSettingsChanged() }
                ), in: 0...1, step: 0.05)
                .accessibilityIdentifier("shotguide.portrait.lighting.intensity")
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

// FIX26-1028 (#24): one icon and one tone per lighting effect, in the menu and on its button.
extension PortraitLightingEffect {
    var menuSymbol: String {
        switch self {
        case .natural: "sun.max"
        case .studio: "lightbulb.2"
        case .contour: "circle.lefthalf.filled"
        case .stage: "theatermasks"
        case .stageMono: "theatermasks.fill"
        case .highKeyMono: "sun.max.fill"
        }
    }

    var menuTint: Color {
        switch self {
        case .natural: .yellow
        case .studio: .white
        case .contour: .orange
        case .stage: .purple
        case .stageMono: Color(white: 0.72)
        case .highKeyMono: Color(white: 0.95)
        }
    }
}
