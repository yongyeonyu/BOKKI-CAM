import CameraCore
import CameraModesKit
import CameraOverlayKit
import CameraUI
import MultiCameraModes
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
    let onSetRideHUDOpacity: (Double) -> Void
    let onSetRideHUDMapBackgroundEnabled: (Bool) -> Void
    let onPromptEdit: () -> Void
    let onPromptOpenTextFile: () -> Void
    let onPromptSettings: () -> Void
    let creatorPromptLayout: CreatorPromptLayout
    let onSelectCreatorPromptLayout: (CreatorPromptLayout) -> Void
    let creatorPromptPresentation: CreatorPromptPresentation
    let onSelectCreatorPromptPresentation: (CreatorPromptPresentation) -> Void
    @State private var isRideHUDMenuPresented = false
    @State private var isPromptMenuPresented = false

    var body: some View {
        HStack(spacing: 4) {
            CameraTopLayoutMenu(
                title: "Layout",
                selected: selected,
                options: MultiCameraLayout.allCases.filter {
                    ($0 != .singleSensor || isCreator) && (includesAspectLayouts || $0.engineMode != .dualAspect)
                },
                optionTitle: { $0.title },
                optionSymbol: { $0.symbol },
                optionIdentifier: { $0.rawValue },
                onSelect: onSelect,
                accessibilityIdentifier: "shotguide.camera.dual.layout",
                presetSelectionEnabled: !isCustomLayoutEditing,
                customLayoutMenu: customLayoutMenu,
                additionalMenuContent: isCreator ? { close in
                    AnyView(
                        CreatorPromptLayoutMenuItems(
                            selected: creatorPromptLayout,
                            onSelect: { layout in
                                onSelectCreatorPromptLayout(layout)
                                close()
                            }
                        )
                    )
                } : nil
            )
            .disabled(isRideHUDEditing)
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
                    Image(systemName: mask == .circle ? "circle.fill" : "rectangle.roundedtop.fill")
                        .frame(width: 44, height: 44)
                }
                .disabled(isRideHUDEditing || isCustomLayoutEditing)
                .accessibilityHidden(isRideHUDEditing || isCustomLayoutEditing)
                .accessibilityLabel(mask == .circle
                    ? cameraUIString("camera.dual.maskCircle")
                    : cameraUIString("camera.dual.maskRounded"))
                .accessibilityIdentifier("shotguide.camera.dual.mask")
            }
            if isCreator {
                Button {
                    onSelectCreatorPromptPresentation(creatorPromptPresentation.toggled)
                } label: {
                    Image(systemName: creatorPromptPresentation == .overlay
                        ? "square.3.layers.3d" : "rectangle.split.1x2")
                        .foregroundStyle(creatorPromptPresentation == .overlay ? Color.yellow : Color.white)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isRecording || isCustomLayoutEditing)
                .accessibilityLabel(cameraUIString("camera.creator.presentation"))
                .accessibilityValue(creatorPromptPresentation.localizedTitle)
                .accessibilityHint(creatorPromptPresentation.toggled.localizedTitle)
                .accessibilityIdentifier("shotguide.creator.prompt.presentation")
                Button {
                    isPromptMenuPresented.toggle()
                } label: {
                    Label("Prompt", systemImage: "text.bubble")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .popover(
                    isPresented: $isPromptMenuPresented,
                    attachmentAnchor: .rect(.bounds),
                    arrowEdge: .top
                ) {
                    CameraBoundedScrollContent(maxHeight: 260) {
                        Button {
                            onPromptEdit()
                            isPromptMenuPresented = false
                        } label: {
                            Label("Edit Prompt", systemImage: "pencil")
                        }
                        .disabled(isRecording || isRideHUDEditing)
                        Button {
                            onPromptOpenTextFile()
                            isPromptMenuPresented = false
                        } label: {
                            Label("Open Text File", systemImage: "doc.text")
                        }
                        .disabled(isRecording)
                        Button {
                            onPromptSettings()
                            isPromptMenuPresented = false
                        } label: {
                            Label("Display Settings", systemImage: "slider.horizontal.3")
                        }
                        .disabled(isRecording)
                    }
                    .font(.caption.weight(.semibold))
                    .cameraTopPopoverSurface()
                }
                .accessibilityLabel("Prompt")
                .accessibilityValue(creatorPromptLayout.title)
                .accessibilityIdentifier("shotguide.creator.prompt.menu")
            } else {
                Button {
                    isRideHUDMenuPresented.toggle()
                } label: {
                    Image(systemName: rideHUDEnabled ? "map.fill" : "map")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .popover(
                    isPresented: $isRideHUDMenuPresented,
                    attachmentAnchor: .rect(.bounds),
                    arrowEdge: .top
                ) {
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
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .foregroundStyle(.white)
        .dynamicTypeSize(.xSmall ... .large)
        .background(.black.opacity(0.52), in: Capsule())
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private func symbol(for mode: MultiCamPreviewLayoutMode) -> String {
        switch mode {
        case .pictureInPicture: "pip"
        case .speaker: "rectangle.split.2x1"
        case .equalSplit: "rectangle.split.1x2"
        }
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
                                systemImage: abs(opacity - 1) < 0.01 ? "circle.fill" : "circle"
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

    private func symbol(for style: RideHUDStyle) -> String {
        switch style {
        case .speedometer: "gauge.with.dots.needle.67percent"
        case .dashboard: "rectangle.grid.1x2"
        }
    }

    private func label(for mode: MultiCamPreviewLayoutMode) -> String {
        switch mode {
        case .pictureInPicture: cameraUIString("camera.dual.layout.pictureInPicture")
        case .speaker: cameraUIString("camera.dual.layout.speaker")
        case .equalSplit: cameraUIString("camera.dual.layout.equalSplit")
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

private struct CreatorPromptLayoutMenuItems: View {
    let selected: CreatorPromptLayout
    let onSelect: (CreatorPromptLayout) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            Text("Prompt Layout")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.68))
            ForEach(CreatorPromptLayout.allCases) { layout in
                Button {
                    onSelect(layout)
                } label: {
                    Label(
                        layout.title,
                        systemImage: layout == selected ? "checkmark" : "circle"
                    )
                }
                .accessibilityAddTraits(layout == selected ? .isSelected : [])
                .accessibilityIdentifier("shotguide.camera.dual.layout.prompt.\(layout.rawValue)")
                .accessibilityValue(layout == selected ? "Selected" : "Not Selected")
            }
        }
    }
}
