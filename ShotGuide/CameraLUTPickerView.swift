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
import CameraUI
import CoreImage
import CoreLocation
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
    @State private var importing = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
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

                        ForEach(items) { item in
                            Button {
                                selectedIdentifier = item.id
                            } label: {
                                HStack(spacing: 14) {
                                    CameraLUTReferenceThumbnailView(
                                        item: item,
                                        intensity: intensity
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
                                    Text(displayName(for: item))
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    if !sensorRAWSelected && selectedIdentifier == item.id {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.yellow)
                                    }
                                }
                                .padding(10)
                                .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                            }
                            .buttonStyle(.plain)
                            .disabled(isRecording)
                            .accessibilityLabel("\(displayName(for: item)) \(cameraUIString("camera.lut.label"))")
                            .accessibilityValue(
                                !sensorRAWSelected && selectedIdentifier == item.id
                                    ? cameraUIString("camera.value.selected") : ""
                            )
                            .accessibilityIdentifier("shotguide.lut.option.\(item.id)")
                        }
                    }
                    .padding(.horizontal, 18)
                }
                .accessibilityIdentifier("shotguide.lut.options")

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
        .fileImporter(
            isPresented: $importing,
            allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            onImport(url)
        }
    }

    private func displayName(for item: CameraLUTItem) -> String {
        item.isIdentity ? cameraUIString("camera.lut.appleDefault") : item.name
    }
}

private struct CameraLUTReferenceThumbnailView: View {
    let item: CameraLUTItem
    let intensity: Double
    @State private var renderedImage: UIImage?

    private var renderKey: String {
        "\(item.id)-\(Int((intensity * 20).rounded()))"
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
            guard let referenceData = UIImage(named: "LUTReference")?.pngData() else { return }
            let renderedData = await CameraLUTReferenceThumbnailRenderer.shared.render(
                item: item,
                intensity: intensity,
                referenceData: referenceData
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
        intensity: Double,
        referenceData: Data
    ) -> Data? {
        let intensityStep = item.isIdentity ? 0 : Int((min(max(intensity, 0), 1) * 20).rounded())
        let key = CacheKey(identifier: item.id, intensityStep: intensityStep)
        if let cached = cache[key] { return cached }

        let source: CIImage
        if let sourceImage {
            source = sourceImage
        } else if let decoded = CIImage(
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
