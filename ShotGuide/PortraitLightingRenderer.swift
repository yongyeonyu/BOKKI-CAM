import CoreLocation
import Photos
import SwiftUI
import UIKit
import CameraMediaProcessing
import CoreImage
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision
import CameraQualityRender

/// Keeps capture-codec and image-metadata work at the app boundary while the
/// reusable CIImage renderer lives in CameraMediaProcessing.
extension PortraitLightingRenderer {
    // PORTRA1003: resolve one subject mask, then blur and light in one encode.
    // The native payload remains untouched for the original-first save queue.
    static func renderPortraitPhoto(
        imageData: Data,
        apertureFNumber: Double?,
        effect: PortraitLightingEffect,
        intensity: Double,
        depthData: Data? = nil,
        depthIsDisparity: Bool = false,
        portraitEffectsMatteData: Data? = nil,
        codec: CapturePhotoCodec
    ) -> (data: Data, status: PortraitLightingStatus, backgroundBlurApplied: Bool, maskSource: String) {
        let amount = intensity.isFinite ? min(max(intensity, 0), 1) : 0
        guard codec != .raw else {
            return (imageData, .unavailable(effect: effect, intensity: amount, reason: .unsupportedCodec), false, "unavailable")
        }
        guard let image = CIImage(data: imageData, options: [.applyOrientationProperty: true]) else {
            return (imageData, .unavailable(effect: effect, intensity: amount, reason: .invalidSource), false, "unavailable")
        }
        guard apertureFNumber != nil || (effect != .natural && amount > 0) else {
            return (imageData, PortraitLightingRenderer.render(image: image, effect: effect, intensity: amount).status, false, "off")
        }
        let portraitMask = portraitEffectsMatteData.flatMap({ CIImage(data: $0) }).map {
            CameraMaskCompositor.normalizedMask($0, to: image.extent)
                .applyingFilter("CIColorInvert")
        }
        // OFFBLUR1030: Apple's depth blur (CIDepthBlurEffect) when the still has depth, the
        // portrait matte and an aperture. Lighting effects keep the older path.
        let foregroundMatte = portraitEffectsMatteData.flatMap { CIImage(data: $0) }.map {
            CameraMaskCompositor.normalizedMask($0, to: image.extent)
        }
        if let fNumber = apertureFNumber, effect == .natural,
           let depthData, let depthImage = CIImage(data: depthData, options: [.applyOrientationProperty: true]) {
            let disparity = depthIsDisparity ? depthImage : depthImage.applyingFilter("CIColorInvert")
            if let blurred = PortraitDepthBlurRenderer.render(image: image, disparity: disparity,
                                                              matte: foregroundMatte, fNumber: fNumber),
               let encoded = encode(blurred, codec: codec, sourceData: imageData) {
                return (encoded, PortraitLightingRenderer.render(image: image, effect: effect, intensity: amount).status,
                        true, "depth_blur_ci")
            }
        }
        // PORMAT1003: depth metadata remains available to the capture pipeline,
        // but its normalized midpoint/invalid holes cannot define a person.
        let resolvedMask = CameraMaskCompositor.selectPortraitBackgroundMask(
            portraitEffectsMatteMask: portraitMask,
            visionMask: try? CameraPersonMaskRenderer.backgroundMask(
                for: image,
                quality: CameraPersonMaskQualityPolicy.quality(for: .stillPhoto),
                maximumDimension: 2048,
                requiresPerson: true,
                feathersEdges: false
            )
        )
        guard let resolvedMask else {
            return (imageData, .unavailable(effect: effect, intensity: amount, reason: .personMaskUnavailable), false, "unavailable")
        }
        let mask = resolvedMask.mask
        let source = resolvedMask.source
        let result = PortraitEffectsRenderer.render(
            image: image, backgroundMask: mask, apertureFNumber: apertureFNumber,
            lighting: effect, lightingIntensity: amount, maskSource: source
        )
        guard result.backgroundBlurApplied || result.lightingStatus.applied else {
            return (imageData, result.lightingStatus, false, source.rawValue)
        }
        guard let encoded = encode(result.image, codec: codec, sourceData: imageData) else {
            return (imageData, .unavailable(effect: effect, intensity: amount, reason: .renderFailed), false, source.rawValue)
        }
        return (encoded, result.lightingStatus, result.backgroundBlurApplied, source.rawValue)
    }

    static func render(
        imageData: Data,
        effect: PortraitLightingEffect,
        intensity: Double,
        depthData: Data? = nil,
        portraitEffectsMatteData: Data? = nil,
        codec: CapturePhotoCodec,
        segmentationQuality: VNGeneratePersonSegmentationRequest.QualityLevel =
            CameraPersonMaskQualityPolicy.quality(for: .stillPhoto)
    ) -> (data: Data, status: PortraitLightingStatus) {
        let amount = intensity.isFinite ? min(max(intensity, 0), 1) : 0
        guard codec != .raw || effect == .natural || amount == 0 else {
            return (
                imageData,
                .unavailable(effect: effect, intensity: amount, reason: .unsupportedCodec)
            )
        }
        guard let source = CIImage(data: imageData, options: [.applyOrientationProperty: true]) else {
            return (
                imageData,
                .unavailable(effect: effect, intensity: amount, reason: .invalidSource)
            )
        }
        let result = PortraitLightingRenderer.render(
            image: source,
            effect: effect,
            intensity: amount,
            depthPixelBuffer: depthData.flatMap(pixelBuffer(from:)),
            portraitEffectsMattePixelBuffer: portraitEffectsMatteData.flatMap(pixelBuffer(from:)),
            segmentationQuality: segmentationQuality
        )
        guard result.status.applied else { return (imageData, result.status) }
        guard let encoded = encode(result.image, codec: codec, sourceData: imageData) else {
            return (
                imageData,
                .unavailable(effect: effect, intensity: amount, reason: .renderFailed)
            )
        }
        return (encoded, result.status)
    }

    private static func pixelBuffer(from data: Data) -> CVPixelBuffer? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            image.width,
            image.height,
            kCVPixelFormatType_OneComponent8,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let buffer else { return nil }
        // HWPATH-H3: shared contexts instead of one per photo.
        let context = CameraGPUResources.context(.realtime)
        context.render(
            CIImage(cgImage: image),
            to: buffer,
            bounds: CGRect(x: 0, y: 0, width: image.width, height: image.height),
            colorSpace: CGColorSpaceCreateDeviceGray()
        )
        return buffer
    }

    private static func encode(_ image: CIImage, codec: CapturePhotoCodec, sourceData: Data) -> Data? {
        let context = CameraGPUResources.context(.realtime)
        guard let outputImage = context.createCGImage(
            image,
            from: image.extent,
            format: .RGBA8,
            colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!
        ) else { return nil }
        let output = NSMutableData()
        let type = codec == .heif ? UTType.heic : UTType.jpeg
        guard let destination = CGImageDestinationCreateWithData(
            output,
            type.identifier as CFString,
            1,
            nil
        ) else { return nil }
        var properties = CGImageSourceCreateWithData(sourceData as CFData, nil).flatMap {
            CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any]
        } ?? [:]
        properties[kCGImagePropertyOrientation as String] = 1
        properties[kCGImagePropertyPixelWidth as String] = outputImage.width
        properties[kCGImagePropertyPixelHeight as String] = outputImage.height
        properties[kCGImageDestinationLossyCompressionQuality as String] = 1.0  // PHOTOQ1101 (user: no compression, at least Apple's size)
        CGImageDestinationAddImage(destination, outputImage, properties as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}

/// OFFBLUR1030: Apple's `CIDepthBlurEffect` for Portrait. The depth plane supplies the blur
/// falloff, the portrait matte keeps hair and edges on the subject, and the aperture is the
/// shot's f-number. Used for stills and the live preview; callers fall back to the older
/// mask blur when this returns nil.
enum PortraitDepthBlurRenderer {
    /// - Parameters:
    ///   - disparity: depth as disparity, oriented like `image` (larger = nearer).
    ///   - matte: subject matte with white = person, or nil when only depth is available.
    static func render(
        image: CIImage,
        disparity: CIImage,
        matte: CIImage?,
        fNumber: Double
    ) -> CIImage? {
        let extent = image.extent.integral
        guard extent.width > 1, extent.height > 1, fNumber.isFinite, extent.width.isFinite else { return nil }
        let depthExtent = disparity.extent
        guard depthExtent.width > 0, depthExtent.height > 0, depthExtent.width.isFinite else { return nil }
        // Map the depth plane onto the image's extent (its raster can be smaller).
        let fitted = disparity
            .transformed(by: CGAffineTransform(translationX: -depthExtent.minX, y: -depthExtent.minY))
            .transformed(by: CGAffineTransform(
                scaleX: extent.width / depthExtent.width,
                y: extent.height / depthExtent.height
            ))
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
            .cropped(to: extent)
        var inputs: [String: Any] = [
            kCIInputImageKey: image.cropped(to: extent),
            "inputDisparityImage": fitted,
            "inputAperture": min(max(fNumber, 1.4), 16),
            "inputScaleFactor": 1.0
        ]
        if let matte {
            // OFFBLUR1030b: the person matte keeps hair and edges sharp, as Apple's portrait does.
            let matteExtent = matte.extent
            let fittedMatte: CIImage
            if matteExtent.width > 0, matteExtent.height > 0 {
                fittedMatte = matte
                    .transformed(by: CGAffineTransform(translationX: -matteExtent.minX, y: -matteExtent.minY))
                    .transformed(by: CGAffineTransform(scaleX: extent.width / matteExtent.width,
                                                       y: extent.height / matteExtent.height))
                    .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
                    .cropped(to: extent)
            } else {
                fittedMatte = matte.cropped(to: extent)
            }
            inputs["inputMatteImage"] = fittedMatte
        }
        guard let filter = CIFilter(name: "CIDepthBlurEffect", parameters: inputs),
              let output = filter.outputImage else { return nil }
        return output.cropped(to: extent)
    }
}


extension PortraitLightingRenderer {
    /// ADJ1030: person matte (white = person) from the capture's portrait matte, or from Vision.
    static func personMatte(for image: CIImage, matte: CIImage?, disparity: CIImage? = nil) -> CIImage? {
        if let matte {
            return CameraMaskCompositor.normalizedMask(matte, to: image.extent)
        }
        if let background = try? CameraPersonMaskRenderer.backgroundMask(
            for: image,
            quality: CameraPersonMaskQualityPolicy.quality(for: .stillPhoto),
            maximumDimension: 2048,
            requiresPerson: true,
            feathersEdges: false
        ) {
            return CameraMaskCompositor.normalizedMask(background, to: image.extent)
                .applyingFilter("CIColorInvert")
        }
        // LUTMASK1031: no person was found (an object, a pet), so the Subject LUT had nothing to
        // grade and the photo came out unchanged. The nearer-than-average part of the depth map
        // stands in for the subject.
        return disparity.flatMap { depthSubjectMask($0, extent: image.extent) }
    }

    /// Soft mask of what is closer than the scene average, from a disparity map (larger = nearer).
    static func depthSubjectMask(_ disparity: CIImage, extent: CGRect) -> CIImage? {
        guard disparity.extent.width > 0, disparity.extent.height > 0, extent.width > 0 else { return nil }
        let fitted = disparity
            .transformed(by: CGAffineTransform(translationX: -disparity.extent.minX, y: -disparity.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: extent.width / disparity.extent.width,
                                               y: extent.height / disparity.extent.height))
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
        let context = CameraGPUResources.context(.unmanagedColor)
        var pixel = [Float](repeating: 0, count: 4)
        let average = fitted.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: fitted.extent)])
        context.render(average, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBAf, colorSpace: nil)
        let mean = max(pixel[0], 0.02)
        let slope = CGFloat(6 / mean)
        let threshold = CGFloat(mean * 1.1)
        return fitted
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: slope, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: slope, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: slope, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: -slope * threshold, y: -slope * threshold, z: -slope * threshold, w: 1)
            ])
            .applyingFilter("CIColorClamp", parameters: [
                "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)
            ])
            .cropped(to: extent)
    }

    /// Subject and background get their own LUT (or none), alpha-blended through a feathered matte.
    static func gradedPortraitImage(
        _ image: CIImage,
        matte: CIImage?,
        subject: CameraLUTItem?,
        background: CameraLUTItem?
    ) -> CIImage {
        let subject = subject.flatMap { $0.isIdentity ? nil : $0 }
        let background = background.flatMap { $0.isIdentity ? nil : $0 }
        guard subject != nil || background != nil, let matte else { return image }
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)
        func graded(_ item: CameraLUTItem?) -> CIImage {
            guard let item else { return image }
            // LUTSOKCHO1130: the matte divides the picture here; a two-table look does not divide it again.
            return CameraLUTRenderer.filteredImage(image, item: item, intensity: 1, colorSpace: p3, division: .off) ?? image
        }
        let alpha = matte.clampedToExtent()
            .applyingGaussianBlur(sigma: max(1, image.extent.width / 700))
            .cropped(to: image.extent)
        return graded(subject).applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: graded(background),
            kCIInputMaskImageKey: alpha
        ]).cropped(to: image.extent)
    }

    /// Full-resolution render for "Save copy": per-region LUT, then Apple's depth blur.
    static func renderAdjustedPortrait(
        review: PortraitDepthReview,
        fNumber: Double,
        subject: CameraLUTItem?,
        background: CameraLUTItem?
    ) -> Data? {
        guard let image = CIImage(data: review.imageData, options: [.applyOrientationProperty: true]),
              let aux = review.auxiliaryImages() else { return nil }
        let disparity = aux.disparity
        let matte = personMatte(for: image, matte: aux.matte, disparity: disparity)
        let graded = gradedPortraitImage(image, matte: matte, subject: subject, background: background)
        let output = PortraitDepthBlurRenderer.render(image: graded, disparity: disparity, matte: matte, fNumber: fNumber)
        return encode(output ?? graded, codec: review.codec, sourceData: review.imageData)
    }
}

/// ADJ1030: the still, depth plane and portrait matte kept in memory right after a Portrait
/// capture so the depth of field can be changed before the adjusted copy is saved.
struct PortraitDepthReview: Identifiable, Equatable, @unchecked Sendable {
    let id = UUID()
    let imageData: Data
    /// Depth plane as PNG for a fresh capture; empty when the HEIF/JPEG carries it (`usesEmbeddedAuxiliary`).
    let depthData: Data
    let portraitEffectsMatte: Data?
    let depthIsDisparity: Bool
    let initialFNumber: Double
    let codec: CapturePhotoCodec
    let metadataSnapshot: CaptureMetadataSnapshot?
    /// Photos album entry: depth and matte are read from the file's auxiliary images.
    var usesEmbeddedAuxiliary = false
    var creationDate: Date?
    var location: CLLocation?

    /// Disparity (larger = nearer) and the person matte (white = person) in the image's orientation.
    func auxiliaryImages() -> (disparity: CIImage, matte: CIImage?)? {
        if usesEmbeddedAuxiliary {
            guard let disparity = CIImage(data: imageData, options: [
                .auxiliaryDisparity: true, .applyOrientationProperty: true
            ]) else { return nil }
            let matte = CIImage(data: imageData, options: [
                .auxiliaryPortraitEffectsMatte: true, .applyOrientationProperty: true
            ])
            return (disparity, matte)
        }
        guard let depth = CIImage(data: depthData, options: [.applyOrientationProperty: true]) else { return nil }
        let disparity = depthIsDisparity ? depth : depth.applyingFilter("CIColorInvert")
        return (disparity, portraitEffectsMatte.flatMap { CIImage(data: $0) })
    }

    /// Builds a review from a Photos album asset's original data, or nil when it has no depth.
    static func fromAlbumData(_ data: Data, creationDate: Date?, location: CLLocation?) -> PortraitDepthReview? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeDisparity) != nil
                || CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeDepth) != nil
        else { return nil }
        let type = CGImageSourceGetType(source) as String?
        let codec: CapturePhotoCodec = type == "public.jpeg" ? .jpeg : .heif
        var review = PortraitDepthReview(
            imageData: data, depthData: Data(), portraitEffectsMatte: nil, depthIsDisparity: true,
            initialFNumber: 2.8, codec: codec, metadataSnapshot: nil
        )
        review.usesEmbeddedAuxiliary = true
        review.creationDate = creationDate
        review.location = location
        return review
    }

    static func == (lhs: PortraitDepthReview, rhs: PortraitDepthReview) -> Bool { lhs.id == rhs.id }
}


/// Downscaled inputs for the live slider preview, built once per review.
final class PortraitDepthPreviewSource: @unchecked Sendable {
    private let image: CIImage
    private let disparity: CIImage
    private let matte: CIImage?
    private static let context = CameraGPUResources.context(.realtime)

    init?(review: PortraitDepthReview, longEdge: CGFloat = 1400) {
        guard let full = CIImage(data: review.imageData, options: [.applyOrientationProperty: true]),
              let aux = review.auxiliaryImages() else { return nil }
        let scale = min(1, longEdge / max(full.extent.width, full.extent.height))
        let small = full.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        image = small
        disparity = aux.disparity
        matte = PortraitLightingRenderer.personMatte(for: small, matte: aux.matte, disparity: aux.disparity)
    }

    func render(fNumber: Double, subject: CameraLUTItem?, background: CameraLUTItem?) -> UIImage? {
        let graded = PortraitLightingRenderer.gradedPortraitImage(
            image, matte: matte, subject: subject, background: background
        )
        guard let output = PortraitDepthBlurRenderer.render(
            image: graded, disparity: disparity, matte: matte, fNumber: fNumber
        ) ?? Optional(graded), let cg = Self.context.createCGImage(output, from: image.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// ADJ1030: shown right after a Portrait capture; the slider re-renders the depth blur and
/// "Save copy" adds the adjusted still to Photos next to the original.
struct PortraitDepthReviewView: View {
    let review: PortraitDepthReview
    let onDone: () -> Void

    @State private var fNumber: Double
    @State private var preview: UIImage?
    @State private var renderTask: Task<Void, Never>?
    @State private var previewPending = false
    @State private var saving = false
    @State private var status: String?
    @State private var luts: [CameraLUTItem] = []
    @State private var subjectLUT: CameraLUTItem?
    @State private var backgroundLUT: CameraLUTItem?
    /// RELREVIEW1123: built once on first appear (a View's init runs on every redraw, and the source decodes the depth
    /// and, without a matte, runs a person segmentation).
    @State private var source: PortraitDepthPreviewSource?

    init(review: PortraitDepthReview, onDone: @escaping () -> Void) {
        self.review = review
        self.onDone = onDone
        _fNumber = State(initialValue: min(max(review.initialFNumber, 1.4), 16))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let preview {
                Image(uiImage: preview).resizable().scaledToFit()
                    .accessibilityIdentifier("shotguide.portrait.review.image")
            } else {
                ProgressView().tint(.white)
            }
        }
        .safeAreaInset(edge: .top) {
            HStack {
                Text("Depth of field").font(.headline)
                Spacer(minLength: 0)
                Button(action: onDone) {
                    Image(systemName: "xmark").font(.headline.weight(.semibold)).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Close")
                .accessibilityIdentifier("shotguide.portrait.review.close")
            }
            .padding(.horizontal, 16)
            .foregroundStyle(.white)
            .background(.black.opacity(0.6))
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) {
                HStack {
                    Text(String(format: "f/%.1f", fNumber))
                        .font(.title3.monospacedDigit().weight(.semibold))
                        .frame(width: 80, alignment: .leading)
                    Slider(value: $fNumber, in: 1.4...16)
                        .accessibilityIdentifier("shotguide.portrait.review.slider")
                }
                if !luts.isEmpty {
                    HStack(spacing: 12) {
                        lutMenu(title: "Subject LUT", selection: $subjectLUT)
                        lutMenu(title: "Background LUT", selection: $backgroundLUT)
                    }
                }
                HStack {
                    if let status { Text(status).font(.footnote).foregroundStyle(.secondary) }
                    Spacer(minLength: 0)
                    Button(saving ? "Saving…" : "Save copy") { save() }
                        .buttonStyle(.borderedProminent)
                        .disabled(saving)
                        .accessibilityIdentifier("shotguide.portrait.review.save")
                }
            }
            .padding(16)
            .foregroundStyle(.white)
            .background(.black.opacity(0.6))
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if source == nil { source = PortraitDepthPreviewSource(review: review) }
            schedulePreview()
            Task {
                luts = ((try? await CameraLUTLibrary().load()) ?? []).filter { !$0.isIdentity }
            }
        }
        // RELREVIEW1124 (V2): leaving the screen drops the queued "draw once more" and cancels the waiting task. The render
        // already running on the detached task cannot be interrupted (it never checks), so at most that one finishes.
        .onDisappear {
            previewPending = false
            renderTask?.cancel()
        }
        .onChange(of: fNumber) { _, _ in schedulePreview() }
        .onChange(of: subjectLUT) { _, _ in schedulePreview() }
        .onChange(of: backgroundLUT) { _, _ in schedulePreview() }
    }

    private func lutMenu(title: LocalizedStringKey, selection: Binding<CameraLUTItem?>) -> some View {
        Menu {
            Button("None") { selection.wrappedValue = nil }
            ForEach(luts) { item in
                Button(item.name) { selection.wrappedValue = item }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption2).foregroundStyle(.secondary)
                Text(selection.wrappedValue?.name ?? String(localized: "None"))
                    .font(.subheadline).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        }
        .accessibilityIdentifier("shotguide.portrait.review.lut")
    }

    /// RELREVIEW1123: one render at a time. Cancelling the outer task never stopped the detached render, so a
    /// dragged slider stacked depth-blur renders on the GPU (4 GB phones). The latest values are drawn after.
    private func schedulePreview() {
        guard let source else { return }
        guard renderTask == nil else { previewPending = true; return }
        let value = fNumber
        let subject = subjectLUT
        let background = backgroundLUT
        renderTask = Task {
            let image = await Task.detached(priority: .userInitiated) {
                source.render(fNumber: value, subject: subject, background: background)
            }.value
            renderTask = nil
            // Cancelled by `onDisappear`: nothing is shown any more. A later `onAppear` that queued a redraw still runs it.
            guard !Task.isCancelled || previewPending else { return }
            if let image { preview = image }
            if previewPending {
                previewPending = false
                schedulePreview()
            }
        }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        status = nil
        let value = fNumber
        let review = review
        let subject = subjectLUT
        let background = backgroundLUT
        Task {
            let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    guard let rendered = PortraitLightingRenderer.renderAdjustedPortrait(
                        review: review, fNumber: value, subject: subject, background: background
                    ) else { throw CocoaError(.fileWriteUnknown) }
                    // COLORREF1118: a subject or background look corrects only its region, which one
                    // matrix cannot describe (the format has no partial mark): such a copy carries none.
                    let regionallyGraded = subject.map { !$0.isIdentity } == true
                        || background.map { !$0.isIdentity } == true
                    let snapshot = regionallyGraded
                        ? review.metadataSnapshot?.settingColorReference(nil) : review.metadataSnapshot
                    let data = snapshot?.embeddingImageMetadata(in: rendered, codec: review.codec)
                        ?? rendered
                    let options = PHAssetResourceCreationOptions()
                    options.originalFilename = String(
                        format: "BOKKI_Portrait_f%.1f.%@", value, review.codec == .jpeg ? "jpg" : "heic"
                    )
                    try await PHPhotoLibrary.shared().performChanges {
                        let request = PHAssetCreationRequest.forAsset()
                        request.creationDate = review.metadataSnapshot?.capturedAt ?? review.creationDate ?? Date()
                        request.location = review.metadataSnapshot?.photoLibraryLocation ?? review.location
                        request.addResource(with: .photo, data: data, options: options)
                    }
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }.value
            saving = false
            switch result {
            case .success: status = String(format: String(localized: "Saved f/%.1f copy"), value)
            case .failure: status = String(localized: "Could not save")
            }
        }
    }
}
