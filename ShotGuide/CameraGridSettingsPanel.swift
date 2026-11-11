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

    @State private var openedOverlaySlot: CameraOverlayGridSlot?

    @ViewBuilder
    var body: some View {
        if let slot = openedOverlaySlot {
            overlayMenu(slot)
        } else {
            gridMenu
        }
    }

    /// GRIDHIER1111: the second level, one overlay's show, grid and photo rows.
    private func overlayMenu(_ slot: CameraOverlayGridSlot) -> some View {
        let active = settings.overlayGridSlot == slot
        let hasGrid = configuredOverlayGridSlots.contains(slot)
        let hasPhoto = configuredOverlayPhotoSlots.contains(slot)
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                openedOverlaySlot = nil
            } label: {
                Label("Overlay \(slot.rawValue)", systemImage: "chevron.left")
                    .font(.subheadline.weight(.semibold))
            }
            .accessibilityIdentifier("shotguide.camera.overlayGrid.back")

            Button {
                onOverlaySlotToggle(slot)
            } label: {
                Label("Show", systemImage: active ? "checkmark.square.fill" : "square")
            }
            .accessibilityIdentifier("shotguide.camera.overlayGrid.show.\(slot.rawValue)")

            HStack(spacing: 4) {
                Button {
                    onOverlayGridLayerToggle(slot)
                } label: {
                    Label(hasGrid ? "Grid" : "Grid · none",
                          systemImage: active && settings.overlayShowsGrid && hasGrid ? "checkmark.square.fill" : "square")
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

            HStack(spacing: 4) {
                if hasPhoto {
                    Button {
                        onOverlayPhotoLayerToggle(slot)
                    } label: {
                        Label("Photo", systemImage: active && settings.overlayShowsPhoto ? "checkmark.square.fill" : "square")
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
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("shotguide.camera.overlayGrid.photo.import.\(slot.rawValue)")
                    .accessibilityLabel("Add Photo to Overlay \(slot.rawValue)")
                    .accessibilityValue("None")
                }
            }
        }
    }

    private var gridMenu: some View {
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
                // OVLOFF1112 (user): the overlay column's own off, beside the grid column's.
                Button {
                    clearOverlayGridSelection()
                } label: {
                    Label("Turn overlay off", systemImage: settings.overlayGridSlot == nil
                        ? "checkmark.square.fill" : "square")
                }
                .accessibilityIdentifier("shotguide.camera.overlayGrid.off")

                Text("Overlay")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.68))
                .padding(.top, 4)

            // GRIDHIER1111 (user): the number comes first. Tapping it shows that overlay and opens its own menu,
            // so the first screen is one row per slot instead of three.
            ForEach(CameraOverlayGridSlot.allCases) { slot in
                Button {
                    if settings.overlayGridSlot != slot { onOverlaySlotToggle(slot) }
                    openedOverlaySlot = slot
                } label: {
                    HStack(spacing: 6) {
                        Label("\(slot.rawValue)", systemImage: overlayGridSlotSymbolName(slot))
                        Spacer(minLength: 12)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Overlay \(slot.rawValue)")
                .accessibilityIdentifier("shotguide.camera.overlayGrid.slot.\(slot.rawValue)")
                .accessibilityValue(overlayGridSlotAccessibilityValue(slot))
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

            ForEach(CameraGridPreset.directMenuPresets) { preset in
                Button {
                    setGridPreset(preset)
                } label: {
                    Label {
                        Text(gridPresetTitle(preset))
                    } icon: {
                        CameraGridPresetThumbnail(
                            preset: preset,
                            selected: settings.nByNGridDimension == nil && settings.gridPreset == preset
                        )
                    }
                }
                .accessibilityIdentifier("shotguide.camera.grid.preset.\(preset.rawValue)")
            }

            // COMPGRID1112 (user): a guide with a direction is one row; its directions are chosen in its own list.
            ForEach(CameraGridPreset.menuFamilies, id: \.first) { family in
                let chosen = settings.nByNGridDimension == nil && family.contains(settings.gridPreset)
                CameraTopSelectionMenu(
                    title: gridPresetTitle(family[0]),
                    selected: chosen ? settings.gridPreset : CameraGridPreset.off,
                    options: family,
                    optionTitle: { $0.orientationTitle },
                    onSelect: { setGridPreset($0) },
                    optionIdentifier: { "shotguide.camera.grid.preset.\($0.rawValue)" },
                    optionIcon: { AnyView(CameraGridPresetThumbnail(preset: $0, selected: $1)) }
                ) {
                    Label {
                        Text(gridPresetTitle(family[0]))
                    } icon: {
                        CameraGridPresetThumbnail(preset: chosen ? settings.gridPreset : family[0], selected: chosen)
                    }
                }
                .accessibilityIdentifier("shotguide.camera.grid.family.\(family[0].rawValue)")
            }

            CameraTopSelectionMenu(
                title: nByNGridTitle,
                selected: settings.resolvedNByNGridDimension ?? 0,
                options: Array(CameraGridLayerKind.minimumDimension...CameraGridLayerKind.maximumDimension),
                optionTitle: { "\($0)×\($0)" },
                onSelect: { setGridDimension($0) },
                optionIdentifier: { "shotguide.camera.grid.dimension.\($0)" },
                optionIcon: { AnyView(CameraGridPresetThumbnail(dimension: $0, selected: $1)) }
            ) {
                Label {
                    Text(nByNGridTitle)
                } icon: {
                    CameraGridPresetThumbnail(
                        dimension: settings.resolvedNByNGridDimension ?? CameraGridLayerKind.minimumDimension,
                        selected: settings.resolvedNByNGridDimension != nil
                    )
                }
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
