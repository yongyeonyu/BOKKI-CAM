import AVFoundation
import AVKit
import CameraCore
import enum CameraCore.HorizonLeveling
import enum CameraCore.CameraMode
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CameraSourceToDisplayTransform
import enum CameraCore.MultiCameraRole
import enum CameraCore.HorizonLockMode
import struct CameraCore.OverlayNormalizedPoint
import struct CameraCore.OverlayVectorColor
import struct CameraCore.OverlayVectorDocument
import struct CameraCore.OverlayVectorPath
import enum CameraCore.OverlayVectorPathKind
import CameraOverlayKit
import CameraModesKit
import VideoModes
import MultiCameraModes
import enum MultiPhotoModeRuntime.MultiPhotoProductionResultPolicy
import CameraUI
import CoreImage
import CoreLocation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct DiagnosticsShareFallbackView: View {
    let url: URL
    let onDismiss: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 44))
                Text(cameraUIString("camera.diagnostics.fallbackTitle"))
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text(cameraUIString("camera.diagnostics.fallbackMessage"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                ShareLink(item: url) {
                    Label(cameraUIString("camera.diagnostics.share"), systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                Spacer()
            }
            .padding(24)
            .navigationTitle(cameraUIString("camera.diagnostics.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(cameraUIString("camera.action.close"), action: onDismiss)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct DualAspectRecordingSettingsView: View {
    let camera: CameraCaptureController
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                if !camera.dualAspectLensOptions.isEmpty {
                    DualAspectLensPickerBar(
                        configuration: camera.dualAspectPreviewConfiguration.lensConfiguration,
                        previewConfiguration: camera.dualAspectPreviewConfiguration,
                        onSelectSourcePolicy: camera.setDualAspectSourcePolicy,
                        onSetMirror: camera.setDualAspectMirror
                    )
                    .disabled(camera.isRecording || camera.isBusy)
                } else {
                    Text("Dual Recording Is Unavailable.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Dual Recording")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onDone)
                }
            }
        }
    }
}

struct CameraAdvancedSettingsView: View {
    let camera: CameraCaptureController
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Quality", selection: processingBinding(\.quality)) {
                        ForEach(CameraProcessingQuality.allCases, id: \.self) { quality in
                            Text(quality.title).tag(quality)
                        }
                    }
                    Picker("Color Style", selection: processingBinding(\.style)) {
                        ForEach(CameraProcessingStyle.allCases, id: \.self) { style in
                            Text(style.title).tag(style)
                        }
                    }
                } header: {
                    Text("BOKKI CAM Processing")
                } footer: {
                    Text("BOKKI CAM processing uses public on-device APIs and does not claim Apple Camera algorithm parity. Automatic adjustment, HDR-like tone, low-light recovery and portrait depth are applied automatically whenever the capture supports them.")
                }
                .listRowBackground(Color.white.opacity(0.08))

                Section {
                    LabeledContent("App", value: "BOKKI CAM")
                    LabeledContent("Version", value: AppVersionInfo.current.version)
                    LabeledContent("Build", value: AppVersionInfo.current.build)
                    LabeledContent("RAW", value: supported(camera.capability.supportsRAW))
                    LabeledContent("ProRes", value: supported(camera.capability.supportsProRes))
                    LabeledContent("Cinematic", value: supported(camera.capability.supportsCinematic))
                    LabeledContent("Camera Control", value: supported(camera.capability.supportsCameraControls))
                } header: {
                    Text("About")
                } footer: {
                    Text("Unsupported modes are hidden. Framing guides appear only in the preview and are never composited into saved media.")
                }
                .listRowBackground(Color.white.opacity(0.08))
                // BNM8C2R5D7: public support links do not change capture settings or storage.
                Section("BOKKI CAM") {
                    if let url = URL(string: "https://bokkiyaw.com/products/cam/") {
                        Link("Product Website", destination: url)
                    }
                    if let url = URL(string: "https://bokkiyaw.com/support/cam/") {
                        Link("Support", destination: url)
                    }
                    if let url = URL(string: "https://bokkiyaw.com/privacy/cam/") {
                        Link("Privacy Policy", destination: url)
                    }
                    if let url = URL(string: "mailto:support@bokkiyaw.com") {
                        Link("support@bokkiyaw.com", destination: url)
                    }
                }
                .listRowBackground(Color.white.opacity(0.08))
            }
            .font(CameraSettingsUIStyle.rowFont)
            .environment(\.defaultMinListRowHeight, CameraSettingsUIStyle.rowMinimumHeight)
            // UIPOL1016A: same dark glass-like chrome as the popups and status panel.
            .scrollContentBackground(.hidden)
            .background(CameraChromeBackground())
            .tint(.yellow)
            .preferredColorScheme(.dark)
            .navigationTitle("Camera Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { onDone() }
                }
            }
        }
    }

    private func settingBinding<Value>(_ keyPath: WritableKeyPath<ShotGuideCaptureSettings, Value>) -> Binding<Value> {
        Binding(
            get: { camera.settings[keyPath: keyPath] },
            set: { value in
                var settings = camera.settings
                settings[keyPath: keyPath] = value
                camera.applySettings(settings)
            }
        )
    }

    private func processingBinding<Value>(_ keyPath: WritableKeyPath<CameraProcessingOptions, Value>) -> Binding<Value> {
        Binding(
            get: { camera.processingOptions[keyPath: keyPath] },
            set: { camera.processingOptions[keyPath: keyPath] = $0 }
        )
    }

    private func supported(_ value: Bool) -> String {
        value ? "Supported" : "Unavailable"
    }
}

extension CameraProcessingQuality {
    var title: String {
        switch self {
        case .economy: return "Economy"
        case .balanced: return "Balanced"
        case .enhanced: return "Enhanced"
        case .maximum: return "Maximum"
        }
    }
}

extension CameraProcessingStyle {
    var title: String {
        switch self {
        case .natural: return "Natural"
        case .warm: return "Warm"
        case .cool: return "Cool"
        case .highContrast: return "High Contrast"
        case .monochrome: return "Monochrome"
        }
    }
}

struct CameraBoundedPopoverButton<Label: View, Content: View>: View {
    let label: () -> Label
    let content: (@escaping () -> Void) -> Content
    @State private var isPresented = false

    init(
        @ViewBuilder label: @escaping () -> Label,
        @ViewBuilder content: @escaping (@escaping () -> Void) -> Content
    ) {
        self.label = label
        self.content = content
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .popover(
            isPresented: $isPresented,
            attachmentAnchor: .rect(.bounds),
            arrowEdge: .bottom
        ) {
            CameraBoundedScrollContent(maxHeight: CameraSettingsUIStyle.boundedPopoverMaximumHeight) {
                content { isPresented = false }
            }
            .font(CameraSettingsUIStyle.rowFont)
            .cameraTopPopoverSurface(opensBelow: false)
        }
    }
}

struct DualAspectLensPickerBar: View {
    let configuration: DualAspectLensConfiguration
    let previewConfiguration: DualAspectPreviewConfiguration
    let onSelectSourcePolicy: (DualAspectSourcePolicy) -> Void
    let onSetMirror: (Bool, DualAspectPreviewPane) -> Void


    var body: some View {
        VStack(spacing: CameraSettingsUIStyle.rowSpacing) {
            CameraBoundedPopoverButton {
                menuLabel(
                    title: dualAspectUIString(
                        "camera.dualAspect.source",
                        fallback: "Source"
                    ),
                    value: configuration.sourcePolicy.displayLabel
                )
            } content: { close in
                ForEach(DualAspectSourcePolicy.allCases, id: \.rawValue) { policy in
                    Button {
                        onSelectSourcePolicy(policy)
                        close()
                    } label: {
                        Label(policy.displayLabel, systemImage: policy == configuration.sourcePolicy ? "checkmark" : "camera.metering.center.weighted")
                            .frame(maxWidth: .infinity, minHeight: CameraSettingsUIStyle.rowMinimumHeight, alignment: .leading)
                    }
                    .accessibilityLabel(policy.displayLabel)
                    .accessibilityIdentifier("shotguide.dualAspect.source.\(policy.rawValue)")
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityLabel(dualAspectUIString("camera.dualAspect.source", fallback: "Source"))
            .accessibilityIdentifier("shotguide.dualAspect.sourcePolicy")
            .accessibilityValue(configuration.sourcePolicy.rawValue)
            HStack(spacing: CameraSettingsUIStyle.sectionSpacing) {
                mirrorControl(
                    title: cameraUIString("camera.dualAspect.vertical"),
                    pane: .vertical
                )
                mirrorControl(
                    title: cameraUIString("camera.dualAspect.horizontal"),
                    pane: .horizontal
                )
            }
        }
        .padding(CameraSettingsUIStyle.rowVerticalPadding)
        .background(
            .black.opacity(0.68),
            in: RoundedRectangle(cornerRadius: CameraSettingsUIStyle.cornerRadius, style: .continuous)
        )
    }

    private func mirrorControl(
        title: String,
        pane: DualAspectPreviewPane
    ) -> some View {
        CameraTopSelectionMenu(
            title: dualAspectUIString("camera.dualAspect.mirror", fallback: "Mirror"),
            selected: previewConfiguration.mirror(for: pane),
            options: [false, true],
            optionTitle: { $0 ? dualAspectUIString("camera.dualAspect.mirror.on", fallback: "On") : cameraUIString("camera.value.off") },
            onSelect: { onSetMirror($0, pane) }
        ) {
            menuLabel(
                title: dualAspectUIString(
                    "camera.dualAspect.mirror",
                    fallback: "Mirror"
                ),
                value: previewConfiguration.mirror(for: pane)
                    ? dualAspectUIString("camera.dualAspect.mirror.on", fallback: "On")
                    : cameraUIString("camera.value.off")
            )
        }
        .accessibilityLabel("\(title) \(dualAspectUIString("camera.dualAspect.mirror", fallback: "Mirror"))")
        .accessibilityIdentifier("shotguide.dualAspect.\(pane.rawValue).mirror")
        .accessibilityValue(previewConfiguration.mirror(for: pane) ? "on" : "off")
    }

    private func menuLabel(title: String, value: String) -> some View {
        HStack(spacing: CameraSettingsUIStyle.rowSpacing) {
            Text(title)
            Text(value).fontWeight(.semibold)
        }
        .font(CameraSettingsUIStyle.rowFont)
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .padding(.horizontal, CameraSettingsUIStyle.rowHorizontalPadding)
        .frame(maxWidth: .infinity, minHeight: CameraSettingsUIStyle.rowMinimumHeight)
        .background(
            .white.opacity(0.16),
            in: RoundedRectangle(cornerRadius: CameraSettingsUIStyle.cornerRadius, style: .continuous)
        )
    }

    private func dualAspectUIString(_ key: String, fallback: String) -> String {
        let localized = cameraUIString(key)
        return localized == key ? fallback : localized
    }
}
