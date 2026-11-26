import CameraCore
import CameraUI
import SwiftUI

struct DualPreviewLayoutBar: View {
    let isCreator: Bool
    let isRecording: Bool
    let selected: MultiCameraLayout
    let includesAspectLayouts: Bool
    let lutStatus: String?
    let mask: MultiCamPreviewMask
    let onSelect: (MultiCameraLayout) -> Void
    let customLayoutMenu: ((@escaping () -> Void) -> AnyView)?
    let onToggleMask: () -> Void
    let rideHUDEnabled: Bool
    let rideHUDStyle: RideHUDStyle
    let rideHUDDerivedOutput: RideHUDDerivedOutputPolicy
    let rideHUDMapBackgroundEnabled: Bool
    let isRideHUDEditing: Bool
    let isCustomLayoutEditing: Bool
    let onToggleRideHUD: () -> Void
    let onSelectRideHUDStyle: (RideHUDStyle) -> Void
    let onToggleRideHUDDerivedOutput: () -> Void
    let rideHUDOpacity: Double
    let onSetRideHUDOpacity: (Double) -> Void
    let onSetRideHUDMapBackgroundEnabled: (Bool) -> Void
    let creatorPromptPresentation: CreatorPromptPresentation
    let onSelectCreatorPromptPresentation: (CreatorPromptPresentation) -> Void
    let prompterAvailable: Bool
    let onTogglePrompter: () -> Void
    @State private var isRideHUDMenuPresented = false
    @State private var isPrompterMenuPresented = false

    var body: some View {
        HStack(spacing: 4) {
            CameraTopLayoutMenu(
                title: "Layout",
                selected: selected,
                options: MultiCameraLayout.allCases.filter {
                    ($0 != .singleSensor || isCreator) && (includesAspectLayouts || $0.engineMode != .dualAspect)
                        // FIX26-1028 (#17): Creator offers PiP and Single Sensor only.
                        && !(isCreator && ($0 == .speaker || $0 == .equalSplit))
                },
                optionTitle: { $0.title },
                optionSymbol: { $0.symbol },
                optionIdentifier: { $0.rawValue },
                onSelect: onSelect,
                accessibilityIdentifier: "shotguide.camera.dual.layout",
                presetSelectionEnabled: !isCustomLayoutEditing,
                customLayoutMenu: customLayoutMenu
            )
            // RELQA1121: a layout picked during a take was not applied, but it switched a Custom layout off.
            .disabled(isRideHUDEditing || isRecording)
            .accessibilityHidden(isRideHUDEditing)
            if let lutStatus {
                Image(systemName: lutStatus == "LUT paused" ? "pause.circle.fill" : "camera.filters")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(lutStatus == "LUT paused" ? Color.orange : Color.yellow)
                    .accessibilityLabel(lutStatus)
                    .accessibilityIdentifier("shotguide.camera.dual.lutStatus")
            }
            Divider()
                .frame(height: 20)
                .overlay(.white.opacity(0.35))
            if selected == .pictureInPicture {
                Button(action: onToggleMask) {
                    // PIPICN1028: the rounded mask reads as the tall PiP window itself.
                    Image(systemName: mask == .circle ? "circle.fill" : "rectangle.portrait.fill")
                        .frame(width: 44, height: 44)
                }
                .disabled(isRideHUDEditing || isCustomLayoutEditing)
                .accessibilityHidden(isRideHUDEditing || isCustomLayoutEditing)
                .accessibilityLabel(mask == .circle
                    ? cameraUIString("camera.dual.maskCircle")
                    : cameraUIString("camera.dual.maskRounded"))
                .accessibilityIdentifier("shotguide.camera.dual.mask")
            }
            if !isCreator {
                Button {
                    isRideHUDMenuPresented.toggle()
                } label: {
                    Image(systemName: rideHUDEnabled ? "map.fill" : "map")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .cameraInViewMenu(isPresented: $isRideHUDMenuPresented, arrowEdge: .top) {
                    rideHUDMenu
                }
                .accessibilityLabel("GPS HUD")
                .accessibilityValue(
                    rideHUDEnabled
                        ? "On, \(rideHUDStyle.title), \(rideHUDDerivedOutput == .synchronizedHUD ? "Save HUD Video" : "Save Originals Only"), Map Background \(rideHUDMapBackgroundEnabled ? "On" : "Off")"
                        : "Off"
                )
                .accessibilityIdentifier("shotguide.ride.hud.menu")
                .disabled(isCustomLayoutEditing)
                .accessibilityHidden(isCustomLayoutEditing)
            }
            // CRTMRG1031: the prompter (Creator) is switched on from Multi Camera here, beside the
            // HUD; its menu also holds the prompt presentation that used to be a separate button.
            if prompterAvailable {
                Button {
                    isPrompterMenuPresented.toggle()
                } label: {
                    Image(systemName: isCreator ? "text.bubble.fill" : "text.bubble")
                        .foregroundStyle(isCreator ? Color.yellow : Color.white)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .cameraInViewMenu(isPresented: $isPrompterMenuPresented, arrowEdge: .top) {
                    prompterMenu
                }
                .disabled(isRideHUDEditing || isCustomLayoutEditing)
                .accessibilityLabel("Prompter")
                .accessibilityValue(isCreator ? "On, \(creatorPromptPresentation.localizedTitle)" : "Off")
                .accessibilityIdentifier("shotguide.creator.prompter.menu")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .foregroundStyle(.white)
        .dynamicTypeSize(.xSmall ... .large)
        .background(.black.opacity(0.52), in: Capsule())
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var rideHUDMenu: some View {
        CameraBoundedScrollContent(maxHeight: 420) {
            Button(action: toggleRideHUDAndDismiss) {
                Label(
                    rideHUDEnabled ? "Turn GPS HUD Off" : "Turn GPS HUD On",
                    systemImage: rideHUDEnabled ? "map.fill" : "map"
                )
            }
            .disabled(isRecording || isRideHUDEditing)
            if rideHUDEnabled {
                Section("HUD Style") {
                    ForEach(RideHUDStyle.allCases, id: \.self) { style in
                        Button {
                            onSelectRideHUDStyle(style)
                            isRideHUDMenuPresented = false
                        } label: {
                            Label(
                                style.title,
                                systemImage: style == rideHUDStyle
                                    ? "checkmark.circle.fill"
                                    : symbol(for: style)
                            )
                        }
                        .disabled(isRecording || isRideHUDEditing)
                        .accessibilityValue(style == rideHUDStyle ? "Selected" : "Not Selected")
                    }
                }
                if rideHUDStyle == .dashboard {
                    Section("Map Background") {
                        ForEach([true, false], id: \.self) { enabled in
                            Button {
                                onSetRideHUDMapBackgroundEnabled(enabled)
                                isRideHUDMenuPresented = false
                            } label: {
                                Label(enabled ? LocalizedStringKey("On") : LocalizedStringKey("Off"),
                                      systemImage: enabled == rideHUDMapBackgroundEnabled
                                        ? "checkmark.circle.fill" : "circle")
                            }
                            .disabled(isRecording || isRideHUDEditing)
                            .accessibilityValue(enabled == rideHUDMapBackgroundEnabled ? "Selected" : "Not Selected")
                            .accessibilityIdentifier("shotguide.ride.hud.map.background.\(enabled ? "on" : "off")")
                        }
                    }
                }
                Button(action: toggleRideHUDDerivedOutputAndDismiss) {
                    Label(
                        rideHUDDerivedOutput == .synchronizedHUD
                            ? "Two Originals + HUD Video"
                            : "Save Two Originals",
                        systemImage: rideHUDDerivedOutput == .synchronizedHUD
                            ? "checkmark.circle.fill"
                            : "circle"
                    )
                }
                .disabled(isRecording || isRideHUDEditing)
                Section("Opacity") {
                    ForEach([0.45, 0.65, 0.8, 1.0], id: \.self) { opacity in
                        Button {
                            onSetRideHUDOpacity(opacity)
                            isRideHUDMenuPresented = false
                        } label: {
                            Label(
                                "\(Int(opacity * 100))%",
                                systemImage: abs(opacity - rideHUDOpacity) < 0.01 ? "circle.fill" : "circle"
                            )
                        }
                        .disabled(isRecording || isRideHUDEditing)
                    }
                }
            }
        }
        .font(.caption.weight(.semibold))
        .cameraTopPopoverSurface()
    }

    private var prompterMenu: some View {
        CameraBoundedScrollContent {
            Text("Prompter")
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 4)
            ForEach([true, false], id: \.self) { on in
                Button {
                    if on != isCreator { onTogglePrompter() }
                    isPrompterMenuPresented = false
                } label: {
                    CameraTopPopoverChoice(title: on ? "On" : "Off", selected: on == isCreator)
                }
                .disabled(isRecording)
                .accessibilityIdentifier("shotguide.creator.prompter.\(on ? "on" : "off")")
            }
            if isCreator {
                Text("Presentation")
                    .font(.headline)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                ForEach(CreatorPromptPresentation.allCases) { presentation in
                    Button {
                        onSelectCreatorPromptPresentation(presentation)
                        isPrompterMenuPresented = false
                    } label: {
                        CameraTopPopoverChoice(
                            title: presentation.localizedTitle,
                            selected: presentation == creatorPromptPresentation,
                            symbol: presentation == .overlay ? "square.3.layers.3d" : "rectangle.split.1x2"
                        )
                    }
                    .disabled(isRecording)
                    .accessibilityIdentifier("shotguide.creator.prompt.presentation.\(presentation.rawValue)")
                }
            }
        }
        .cameraTopPopoverSurface()
    }

    private func symbol(for style: RideHUDStyle) -> String {
        switch style {
        case .speedometer: "gauge.with.dots.needle.67percent"
        case .dashboard: "rectangle.grid.1x2"
        }
    }

    private func toggleRideHUDAndDismiss() {
        onToggleRideHUD()
        isRideHUDMenuPresented = false
    }

    private func toggleRideHUDDerivedOutputAndDismiss() {
        onToggleRideHUDDerivedOutput()
        isRideHUDMenuPresented = false
    }
}
