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
