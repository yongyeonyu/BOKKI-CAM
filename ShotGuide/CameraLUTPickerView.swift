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
import enum MultiPhotoModeRuntime.MultiPhotoProductionResultPolicy
import CameraMediaProcessing
import CameraUI
import CoreImage
import CoreLocation
import LUTKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// RFC0121006: keep LUT selection, import presentation and the private thumbnail renderer together.
struct CameraLUTPickerView: View {
    let items: [CameraLUTItem]
    @Binding var selectedIdentifier: String
    @Binding var intensity: Double
    let sensorRAWSelected: Bool
    let sensorRAWAvailable: Bool
    let isRecording: Bool
    let onSelectSensorRAW: () -> Void
    let onImport: (URL) -> Void
    let onDone: () -> Void
    /// VIDLIVE1112 (user): in a mode that records video, a look that is not graded live cannot be chosen.
    var isUsable: (String) -> Bool = { _ in true }
    /// VIDLIVE1112: a look that is never graded live, whatever the settings: the photo icon.
    var isVideoCapable: (CameraLUTItem) -> Bool = { _ in true }
    /// GLOW1114 (user): the one "Light" entry and the panel it opens; nil leaves the picker without it.
    var lightEntry: CameraLightPickerEntry?
    @State private var importing = false
    /// CALIBLUT1101 (user): when each look was last calibrated with the BOKKI Chart on this camera.
    @State private var calibrations = CameraCalibrationStore.shared.calibrations
    /// CALIBRESET1101 (user): the look whose calibration the trash button is about to remove.
    @State private var removingCalibration: CameraLUTItem?
    /// LUTRECIPE1102 (user): the Custom look and imported looks can be tuned; the cities cannot.
    @State private var tuning: CameraLUTItem?
    @State private var recipeRevision = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                ScrollViewReader { scroller in
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 10) {
                        Button(action: onSelectSensorRAW) {
                            HStack(spacing: 14) {
                                Image(systemName: "camera.aperture")
                                    .font(.system(size: 30, weight: .medium))
                                    .frame(width: 112, height: 72)
                                    .background(.black, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay {
                                        if sensorRAWSelected {
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .stroke(.yellow, lineWidth: 3)
                                        }
                                    }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Apple ProRAW")
                                        .font(.body.weight(.semibold))
                                    Text(
                                        sensorRAWAvailable
                                            ? "Apple image processing + editable RAW (DNG)"
                                            : "Available on supported iPhone Pro models"
                                    )
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                if sensorRAWSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.yellow)
                                }
                            }
                            .padding(10)
                            .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                        }
                        .buttonStyle(.plain)
                        .disabled(!sensorRAWAvailable || isRecording)
                        .accessibilityLabel("Apple ProRAW")
                        .accessibilityValue(sensorRAWSelected ? cameraUIString("camera.value.selected") : "")
                        .accessibilityIdentifier("shotguide.lut.sensorRAW")
                        .id(Self.sensorRAWRowID)

                        if let lightEntry {
                            lightRow(lightEntry)
                        }

                        ForEach(items) { item in
                            Button {
                                selectedIdentifier = item.id
                            } label: {
                                HStack(spacing: 14) {
                                    CameraLUTReferenceThumbnailView(
                                        item: item,
                                        intensity: intensity,
                                        revision: Self.tunable(item) ? recipeRevision : 0
                                    )
                                        .frame(width: 112, height: 72)
                                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .overlay {
                                            if !sensorRAWSelected && selectedIdentifier == item.id {
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .stroke(.yellow, lineWidth: 3)
                                            }
                                        }
                                        // LUTFLAG1031: the city's flag in the preview's lower-right corner.
                                        .overlay(alignment: .bottomTrailing) {
                                            if let flag = CameraLUTLibrary.flag(forIdentifier: item.id) {
                                                Text(flag)
                                                    .font(.system(size: 18))
                                                    .padding(5)
                                                    .shadow(color: .black.opacity(0.4), radius: 2)
                                                    .accessibilityHidden(true)
                                            }
                                        }
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(displayName(for: item))
                                                .font(.body.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                // ROWTWOLINE1122 (user): the name stays on one line beside its icons.
                                                .lineLimit(1)
                                                .minimumScaleFactor(0.7)
                                            // LUTPIXEL1111 (user): on iPhone 18 Pro, a look whose formula runs per pixel live.
                                            if LiveLUTPolicy.gradesPerPixel(item) {
                                                Image(systemName: "cpu")
                                                    .font(.subheadline)
                                                    .foregroundStyle(.secondary)
                                                    .accessibilityLabel("High-performance")
                                            }
                                            // PHOTOONLY1111 / VIDLIVE1112 (user): a look that is not applied to video.
                                            if !item.isIdentity, !isVideoCapable(item) {
                                                Image(systemName: "photo")
                                                    .font(.subheadline)
                                                    .foregroundStyle(.secondary)
                                                    .accessibilityLabel("Photo only")
                                            }
                                            // LUTGLOW1105 (user): looks that spread light with bloom or halation. They render slower.
                                            if let finish = CameraLUTFinish.finish(forIdentifier: item.id), finish.bloom > 0 || finish.halation > 0 {
                                                Image(systemName: "sun.haze")
                                                    .font(.subheadline)
                                                    .foregroundStyle(.secondary)
                                                    .accessibilityLabel("Light glow")
                                            }
                                            // LUTFACEICON1101 (user): looks that soften themselves on faces.
                                            if CameraFaceGuardEnabled.for(item) {
                                                Image(systemName: "face.smiling")
                                                    .font(.subheadline)
                                                    .foregroundStyle(.secondary)
                                                    // FACEGLOW1102 (user): the look also gives faces a soft glow.
                                                    .overlay(alignment: .topTrailing) {
                                                        if CameraLUTFaceGuard.softGlow(forIdentifier: item.id) != nil {
                                                            Image(systemName: "sparkle")
                                                                .font(.system(size: 9, weight: .bold))
                                                                .foregroundStyle(.yellow)
                                                                .offset(x: 6, y: -5)
                                                        }
                                                    }
                                                    .accessibilityLabel(CameraLUTFaceGuard.softGlow(forIdentifier: item.id) != nil
                                                        ? "Face protection and soft glow" : "Face protection")
                                            }
                                        }
                                        if !item.isIdentity, let profile = calibrations[item.id] {
                                            Text("Calibrated \(Self.calibrationDateText(profile.createdAt))"
                                                 + (profile.focus == CalibrationFocus.skin.rawValue ? " · Skin" : ""))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .minimumScaleFactor(0.6)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    // Room for the trash button laid over the row, so it covers no text.
                                    if !item.isIdentity, calibrations[item.id] != nil {
                                        Color.clear.frame(width: 44, height: 44)
                                    }
                                    if Self.tunable(item) {
                                        Color.clear.frame(width: 44, height: 44)
                                    }
                                    if !sensorRAWSelected && selectedIdentifier == item.id {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.yellow)
                                    }
                                }
                                .padding(10)
                                .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                            }
                            .buttonStyle(.plain)
                            .disabled(isRecording || !isUsable(item.id))
                            .opacity(isUsable(item.id) ? 1 : 0.4)
                            .accessibilityLabel("\(displayName(for: item)) \(cameraUIString("camera.lut.label"))")
                            .accessibilityValue(
                                !sensorRAWSelected && selectedIdentifier == item.id
                                    ? cameraUIString("camera.value.selected") : ""
                            )
                            .accessibilityIdentifier("shotguide.lut.option.\(item.id)")
                            .overlay(alignment: .trailing) {
                                HStack(spacing: 0) {
                                if Self.tunable(item) {
                                    Button {
                                        tuning = item
                                    } label: {
                                        Image(systemName: "slider.horizontal.3")
                                            .font(.body.weight(.medium))
                                            .frame(width: 44, height: 44)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(.secondary)
                                    .disabled(isRecording)
                                    .accessibilityLabel("Tune \(item.name)")
                                    .accessibilityIdentifier("shotguide.lut.tune.\(item.id)")
                                }
                                if !item.isIdentity, calibrations[item.id] != nil {
                                    Button {
                                        removingCalibration = item
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.body.weight(.medium))
                                            .frame(width: 44, height: 44)
                                            // CALIBRESET1101 (user: hard to tap): the whole 44 pt square takes the
                                            // tap, not just the glyph's pixels.
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(.secondary)
                                    .disabled(isRecording)
                                    .accessibilityLabel("Remove calibration")
                                    .accessibilityIdentifier("shotguide.lut.calibration.remove.\(item.id)")
                                }
                                }
                                .padding(.trailing, !sensorRAWSelected && selectedIdentifier == item.id ? 38 : 10)
                            }
                            .id(item.id)
                        }
                    }
                    .padding(.horizontal, 18)
                }
                .accessibilityIdentifier("shotguide.lut.options")
                // LUTFOCUS1101 (user): open with the chosen look in the middle of the list.
                .onAppear {
                    // After the sheet's first layout, or the lazy rows below the fold are not there yet.
                    DispatchQueue.main.async {
                        scroller.scrollTo(sensorRAWSelected ? Self.sensorRAWRowID : selectedIdentifier, anchor: .center)
                    }
                }
                }

                // IP11V1013A: scope UI scrolling to the LUT list, not the mode rail.
                VStack(spacing: 8) {
                    HStack {
                        Text(cameraUIString("camera.lut.intensity"))
                        Spacer()
                        Text("\(Int(intensity * 100))%")
                            .monospacedDigit()
                    }
                    Slider(value: $intensity, in: 0...1, step: 0.05)
                        .tint(.yellow)
                        .disabled(sensorRAWSelected || isRecording)
                }
                .padding(.horizontal, 20)
                .opacity(sensorRAWSelected ? 0.45 : 1)

                Text(cameraUIString("camera.lut.disclaimer"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)

                Spacer()
            }
            .padding(.top, 20)
            // GLOW1114: the Light panel is a page of this picker, so Back returns to the looks.
            .navigationDestination(isPresented: lightEntry?.isOpen ?? .constant(false)) {
                lightEntry?.panel
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(cameraUIString("camera.action.import")) { importing = true }
                        .disabled(isRecording)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(cameraUIString("camera.action.done")) { onDone() }
                        .accessibilityIdentifier("shotguide.lut.done")
                }
            }
        }
        .sheet(item: $tuning) { item in
            CameraLUTRecipeEditor(item: item, intensity: intensity) {
                recipeRevision += 1
                // Tuning can make the selected look start or stop changing the picture.
                if selectedIdentifier == item.id { selectedIdentifier = item.id }
            }
                .presentationDetents([.medium, .large])
        }
        .confirmationDialog(
            "Remove the calibration for \(removingCalibration?.name ?? "this look")?",
            isPresented: Binding(get: { removingCalibration != nil }, set: { if !$0 { removingCalibration = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove Calibration", role: .destructive) {
                if let item = removingCalibration {
                    CameraCalibrationStore.shared.remove(lutID: item.id)
                    calibrations = CameraCalibrationStore.shared.calibrations
                }
                removingCalibration = nil
            }
        } message: {
            Text("The look goes back to its default colours on every lens.")
        }
        .fileImporter(
            isPresented: $importing,
            allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            onImport(url)
        }
    }

    private static let sensorRAWRowID = "shotguide.lut.row.sensorRAW"

    /// GLOW1114: drawn like the Apple ProRAW row. Outside the photo modes it is shown dimmed and cannot be
    /// opened, the same as a photo-only look in a video mode.
    private func lightRow(_ entry: CameraLightPickerEntry) -> some View {
        let usable = entry.available && !isRecording
        return Button { entry.isOpen.wrappedValue = true } label: {
            HStack(spacing: 14) {
                Image(systemName: entry.mode == .starlight ? "sparkle" : "rays")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(entry.mode == .off && !entry.cinemaOn ? Color.secondary : Color.yellow)
                    .frame(width: 112, height: 72)
                    .background(.black, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(cameraUIString("camera.light.title"))
                            .font(.body.weight(.semibold))
                        Image(systemName: "photo")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Photo only")
                    }
                    Text(entry.available && entry.mode == .off && entry.cinemaOn
                         ? "Cinema" : cameraUIString(entry.available ? "camera.light.\(entry.mode.rawValue)" : "camera.light.photoModesOnly"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // LIGHTCHECK1122 (user): the same yellow check as a selected look when a Light effect is on.
                if entry.available && (entry.mode != .off || entry.cinemaOn) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.yellow)
                        .accessibilityHidden(true)
                }
                Image(systemName: "chevron.right")
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!usable)
        .opacity(entry.available ? 1 : 0.4)
        .accessibilityLabel(cameraUIString("camera.light.title"))
        .accessibilityValue(cameraUIString("camera.light.\(entry.mode.rawValue)"))
        .accessibilityIdentifier("shotguide.light.entry")
    }

    /// A 1D import never reaches the colour pipeline, so there is nothing to tune.
    private static func tunable(_ item: CameraLUTItem) -> Bool {
        CameraLUTRecipe.isUserEditable(item.id) && item.cube.descriptor.dimension == .threeD
    }

    /// "Nov 1, 2026", always in English.
    static func calibrationDateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d, yyyy"
        return formatter.string(from: date)
    }

    private func displayName(for item: CameraLUTItem) -> String {
        item.isIdentity ? cameraUIString("camera.lut.appleDefault") : item.name
    }
}

/// GLOW1114: what the look picker needs for its Light entry.
struct CameraLightPickerEntry {
    let mode: CameraLightEffectMode
    /// CINEMA1122: cinema techniques are on (the row says so when Glow and Starlight are off).
    var cinemaOn = false
    let available: Bool
    let isOpen: Binding<Bool>
    let panel: CameraLightEffectPanel
}

struct CameraLUTReferenceThumbnailView: View {
    let item: CameraLUTItem
    let intensity: Double
    var revision = 0
    @State private var renderedImage: UIImage?

    private var renderKey: String {
        "\(item.id)-\(Int((intensity * 20).rounded()))-\(revision)"
    }

    var body: some View {
        ZStack {
            Color.black
            if let renderedImage {
                Image(uiImage: renderedImage)
                    .resizable()
                    .scaledToFill()
            } else {
                Image("LUTReference")
                    .resizable()
                    .scaledToFill()
            }
        }
        .clipped()
        .accessibilityHidden(true)
        .task(id: renderKey) {
            // REVIEW1111: the reference is decoded once inside the renderer. Encoding it to PNG here ran on the main
            // thread for every row and every intensity step, and the bytes were used only the first time.
            let renderedData = await CameraLUTReferenceThumbnailRenderer.shared.render(
                item: item,
                intensity: intensity
            )
            guard !Task.isCancelled else { return }
            renderedImage = renderedData.flatMap { UIImage(data: $0) }
        }
    }
}

private actor CameraLUTReferenceThumbnailRenderer {
    static let shared = CameraLUTReferenceThumbnailRenderer()

    private struct CacheKey: Hashable {
        let identifier: String
        let intensityStep: Int
        let recipe: CameraLUTRecipe?
    }

    private let context = CIContext(options: [.cacheIntermediates: false])
    // LUTTHUMB1031: the bundled cubes are authored and verified as Rec.709/sRGB in → out, the same
    // primaries the SDR camera path grades in. Applying them in Display P3 made the menu previews read
    // more saturated than the camera, so the thumbnails grade (and encode) in sRGB.
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        ?? CGColorSpaceCreateDeviceRGB()
    private var sourceImage: CIImage?
    private var cache: [CacheKey: Data] = [:]

    func render(
        item: CameraLUTItem,
        intensity: Double
    ) -> Data? {
        let intensityStep = item.isIdentity ? 0 : Int((min(max(intensity, 0), 1) * 20).rounded())
        let key = CacheKey(identifier: item.id, intensityStep: intensityStep,
                               recipe: CameraLUTRecipe.recipe(forIdentifier: item.id))
        if let cached = cache[key] { return cached }

        let source: CIImage
        if let sourceImage {
            source = sourceImage
        } else if let referenceData = UIImage(named: "LUTReference")?.pngData(), let decoded = CIImage(
            data: referenceData,
            options: [.applyOrientationProperty: true]
        ) {
            sourceImage = decoded
            source = decoded
        } else {
            return nil
        }

        let filtered = item.isIdentity ? source : CameraLUTRenderer.filteredImage(
            source,
            item: item,
            intensity: Double(intensityStep) / 20,
            colorSpace: colorSpace
        ) ?? source
        let scale = min(1, 336 / max(filtered.extent.width, 1))
        let thumbnail = filtered.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let data = context.jpegRepresentation(
            of: thumbnail,
            colorSpace: colorSpace,
            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.9]
        ) else { return nil }

        if cache.count >= 48, let oldest = cache.keys.first {
            cache.removeValue(forKey: oldest)
        }
        cache[key] = data
        return data
    }
}
