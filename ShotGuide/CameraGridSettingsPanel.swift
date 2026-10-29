import enum CameraCore.CameraMode
import enum CameraCore.HorizonLockResponsiveness
import CameraCore
import enum CameraCore.CaptureOutputStoragePolicy
import enum CameraCore.MultiPhotoCompositionFOV
import CameraUI
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import Foundation
import PhotosUI
import SwiftUI
import UIKit

// RFC0111006: grid and photo-overlay rows delegate settings changes to the existing parent callbacks.
struct CameraGridSettingsPanel: View {
    @Binding var settings: ShotGuideCaptureSettings
    @Binding var isGridSelectionPopoverPresented: Bool
    let configuredOverlayGridSlots: Set<CameraOverlayGridSlot>
    let configuredOverlayPhotoSlots: Set<CameraOverlayGridSlot>
    let isGridSelectionEmpty: Bool
    let isBuiltInGridSelectionEmpty: Bool
    let nByNGridTitle: String
    let clearGridSelection: () -> Void
    let clearOverlayGridSelection: () -> Void
    let setGridPreset: (CameraGridPreset) -> Void
    let setGridDimension: (Int) -> Void
    let onOverlayGridSlot: (CameraOverlayGridSlot) -> Void
    let onOverlayGridPhotoSelected: (CameraOverlayGridSlot, PhotosPickerItem) -> Void
    let onOverlayGridPhotoRemoved: (CameraOverlayGridSlot) -> Void
    let onOverlaySlotToggle: (CameraOverlayGridSlot) -> Void
    let onOverlayGridLayerToggle: (CameraOverlayGridSlot) -> Void
    let onOverlayPhotoLayerToggle: (CameraOverlayGridSlot) -> Void
    let gridPresetTitle: (CameraGridPreset) -> String

    @ViewBuilder
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                clearGridSelection()
            } label: {
                Label(cameraUIString("camera.grid.off"), systemImage: isGridSelectionEmpty
                    ? "checkmark.square.fill" : CameraGridPreset.off.symbolName)
            }
            .accessibilityIdentifier("shotguide.camera.grid.off")

            HStack(alignment: .top, spacing: 12) {
              VStack(alignment: .leading, spacing: 4) {
                Text("Overlay")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.68))
                .padding(.top, 4)

            // OVLSEP1030: one checkbox per slot (show/hide), then its Grid and Photo layers as
            // their own checkboxes. The pencil opens the editor; the trash removes the photo.
            ForEach(CameraOverlayGridSlot.allCases) { slot in
                let active = settings.overlayGridSlot == slot
                let hasGrid = configuredOverlayGridSlots.contains(slot)
                let hasPhoto = configuredOverlayPhotoSlots.contains(slot)
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        onOverlaySlotToggle(slot)
                    } label: {
                        Label("Overlay \(slot.rawValue)", systemImage: active ? "checkmark.square.fill" : "square")
                    }
                    .accessibilityIdentifier("shotguide.camera.overlayGrid.slot.\(slot.rawValue)")
                    .accessibilityValue(overlayGridSlotAccessibilityValue(slot))

                    HStack(spacing: 4) {
                        Button {
                            onOverlayGridLayerToggle(slot)
                        } label: {
                            Label(hasGrid ? "Grid" : "Grid · none",
                                  systemImage: active && settings.overlayShowsGrid && hasGrid ? "checkmark.square.fill" : "square")
                                .font(.subheadline)
                        }
                        .disabled(!hasGrid)
                        .opacity(hasGrid ? 1 : 0.5)
                        .accessibilityIdentifier("shotguide.camera.overlayGrid.layer.grid.\(slot.rawValue)")
                        Button {
                            isGridSelectionPopoverPresented = false
                            onOverlayGridSlot(slot)
                        } label: {
                            Image(systemName: "pencil")
                                .frame(width: 36, height: 36)
                        }
                        .accessibilityLabel("Edit Overlay \(slot.rawValue)")
                        .accessibilityIdentifier("shotguide.camera.overlayGrid.edit.\(slot.rawValue)")
                    }
                    .padding(.leading, 18)

                    HStack(spacing: 4) {
                        if hasPhoto {
                            Button {
                                onOverlayPhotoLayerToggle(slot)
                            } label: {
                                Label("Photo", systemImage: active && settings.overlayShowsPhoto ? "checkmark.square.fill" : "square")
                                    .font(.subheadline)
                            }
                            .accessibilityIdentifier("shotguide.camera.overlayGrid.photo.toggle.\(slot.rawValue)")
                            .accessibilityValue("Imported · 50% opacity")
                            Button {
                                isGridSelectionPopoverPresented = false
                                onOverlayGridPhotoRemoved(slot)
                            } label: {
                                Image(systemName: "trash")
                                    .frame(width: 36, height: 36)
                            }
                            .accessibilityLabel("Remove Photo from Overlay \(slot.rawValue)")
                            .accessibilityIdentifier("shotguide.camera.overlayGrid.photo.remove.\(slot.rawValue)")
                        } else {
                            PhotosPicker(
                                selection: Binding<PhotosPickerItem?>(
                                    get: { nil },
                                    set: { item in
                                        guard let item else { return }
                                        isGridSelectionPopoverPresented = false
                                        onOverlayGridPhotoSelected(slot, item)
                                    }
                                ),
                                matching: .images,
                                preferredItemEncoding: .current,
                                photoLibrary: .shared()
                            ) {
                                Label("Add Photo", systemImage: "photo.on.rectangle")
                                    .font(.subheadline)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityIdentifier("shotguide.camera.overlayGrid.photo.import.\(slot.rawValue)")
                            .accessibilityLabel("Add Photo to Overlay \(slot.rawValue)")
                            .accessibilityValue("None")
                        }
                    }
                    .padding(.leading, 18)
                }
                .padding(.vertical, 2)
            }
              }

              Divider()

              VStack(alignment: .leading, spacing: 4) {
                Button {
                    setGridPreset(.off)
                } label: {
                    Label("Turn built-in grid off", systemImage: isBuiltInGridSelectionEmpty
                        ? "checkmark.square.fill" : "square")
                }
                .accessibilityIdentifier("shotguide.camera.grid.preset.off")

                Text("Grid")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.68))
                .padding(.top, 4)

            ForEach(CameraGridPreset.allCases.filter { $0 != .off }) { preset in
                Button {
                    setGridPreset(preset)
                } label: {
                    Label(
                        gridPresetTitle(preset),
                        systemImage: settings.nByNGridDimension == nil && settings.gridPreset == preset
                            ? "checkmark.square.fill" : preset.symbolName
                    )
                }
                .accessibilityIdentifier("shotguide.camera.grid.preset.\(preset.rawValue)")
            }

            CameraTopSelectionMenu(
                title: nByNGridTitle,
                selected: settings.resolvedNByNGridDimension ?? 0,
                options: Array(CameraGridLayerKind.minimumDimension...CameraGridLayerKind.maximumDimension),
                optionTitle: { "\($0)×\($0)" },
                onSelect: { setGridDimension($0) },
                optionIdentifier: { "shotguide.camera.grid.dimension.\($0)" }
            ) {
                Label(nByNGridTitle, systemImage: settings.resolvedNByNGridDimension != nil
                      ? "checkmark.square.fill" : "square.grid.3x3")
            }
            .accessibilityIdentifier("shotguide.camera.grid.nByN")
              }
            }
        }
    }

    private func overlayGridSlotSymbolName(_ slot: CameraOverlayGridSlot) -> String {
        if settings.overlayGridSlot == slot { return "checkmark.square.fill" }
        return configuredOverlayGridSlots.contains(slot) ? "square.grid.3x3.fill" : "square.dashed"
    }

    private func overlayGridSlotAccessibilityValue(_ slot: CameraOverlayGridSlot) -> String {
        let shape = configuredOverlayGridSlots.contains(slot) ? "Shape saved" : "Shape empty"
        let photo = configuredOverlayPhotoSlots.contains(slot) ? "Album photo selected" : "No album photo"
        return "\(shape), \(photo)"
    }

}
