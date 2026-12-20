@preconcurrency import AVFoundation
import CameraMediaProcessing
#if canImport(Cinematic)
import Cinematic
#endif
import CoreImage
import Foundation
import LUTKit
import Vision
import CameraQualityRender

// RFTOP1013A: rendering responsibility extracted without changing the pipeline.
struct CameraLUTVideoResult: Sendable {
    let sourceURL: URL
    let derivativeURL: URL
    let lutIdentifier: String
    let intensity: Double
    let backgroundMaskSource: String
}

private final class CinematicBackgroundMaskReadback: @unchecked Sendable {
    private let lock = NSLock()
    private var depthFrames = 0
    private var visionFrames = 0
    private var unavailableFrames = 0

    func record(_ source: String) {
        lock.lock()
        switch source {
        case "cinematic_disparity": depthFrames += 1
        case "vision_person_segmentation": visionFrames += 1
        default: unavailableFrames += 1
        }
        lock.unlock()
    }

    var hasUnavailable: Bool {
        lock.lock()
        defer { lock.unlock() }
        return unavailableFrames > 0
    }

    var summary: String {
        lock.lock()
        defer { lock.unlock() }
        let sources = [
            depthFrames > 0 ? "cinematic_disparity" : nil,
            visionFrames > 0 ? "vision_person_segmentation" : nil,
            unavailableFrames > 0 ? "unavailable" : nil
        ].compactMap { $0 }
        if sources.count > 1 { return "mixed:" + sources.joined(separator: "+") }
        if let source = sources.first { return source }
        return "unavailable"
    }
}

private protocol CinematicDisparityMaskProviding: Sendable {
    func backgroundMask(at time: CMTime, extent: CGRect) -> CIImage?
}

#if canImport(Cinematic)
private final class CinematicDisparityMaskProvider: CinematicDisparityMaskProviding, @unchecked Sendable {
    private let lock = NSLock()
    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    private let script: CNScript
    private let preferredTransform: CGAffineTransform
    private var sample: CMSampleBuffer?

    init(asset: AVAsset) async throws {
        let info = try await CNAssetInfo(asset: asset)
        script = try await CNScript(asset: asset)
        preferredTransform = info.preferredTransform
        reader = try AVAssetReader(asset: asset)
        output = AVAssetReaderTrackOutput(
            track: info.cinematicDisparityTrack,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_DisparityFloat16
            ]
        )
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw CaptureError.captureFailed("The Cinematic disparity reader could not be configured.")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? CaptureError.captureFailed("The Cinematic disparity could not be read.")
        }
    }

    deinit { reader.cancelReading() }

    func backgroundMask(at time: CMTime, extent: CGRect) -> CIImage? {
        lock.lock()
        defer { lock.unlock() }
        let tolerance = CMTime(value: 1, timescale: 15)
        while sample == nil
            || CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(sample!), time - tolerance) < 0 {
            guard let next = output.copyNextSampleBuffer() else { break }
            sample = next
        }
        guard let sample,
              let buffer = CMSampleBufferGetImageBuffer(sample),
              abs(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample) - time)) <= 0.12,
              let frame = script.frame(at: time, tolerance: tolerance) else { return nil }
        var disparity = CIImage(cvPixelBuffer: buffer)
        if !preferredTransform.isIdentity {
            disparity = disparity.transformed(by: preferredTransform)
        }
        return CameraMaskCompositor.depthBackgroundMask(
            disparity,
            threshold: frame.focusDisparity,
            isDisparity: true,
            to: extent
        )
    }
}
#endif

actor CameraLUTVideoProcessor {
    private let context: CIContext
    private let usesSoftwareRenderer: Bool

    init(usesSoftwareRenderer: Bool = false) {
        self.usesSoftwareRenderer = usesSoftwareRenderer
        // HWPATH-H3: shared low-priority (or CPU) context instead of one per export.
        context = CameraGPUResources.context(usesSoftwareRenderer ? .software : .background)
    }

    func process(
        sourceURL: URL,
        item: CameraLUTItem,
        intensity: Double,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        backgroundOnly: Bool = false,
        regionalLUT: RegionLUTSnapshot? = nil,
        softwareApertureFNumber: Double? = nil
    ) async throws -> CameraLUTVideoResult {
        let hasRegionalEffect = regionalLUT?.hasEffect == true
        // APRALL2801: outside Cinematic the recorded file gets the same masked
        // background blur the preview shows, baked in this LUT export pass so
        // the saved video matches the preview.
        let apertureFNumber = softwareApertureFNumber
        let wantsSoftwareAperture = apertureFNumber
            .map { SoftwareApertureRenderer.hasEffect(fNumber: $0) } ?? false
        let hasLUTEffect = regionalLUT != nil ? hasRegionalEffect : !item.isIdentity
        guard hasLUTEffect || wantsSoftwareAperture else {
            return CameraLUTVideoResult(
                sourceURL: sourceURL,
                derivativeURL: sourceURL,
                lutIdentifier: regionalLUT?.metadataIdentifier ?? item.id,
                intensity: 0,
                backgroundMaskSource: backgroundOnly ? "identity" : "full_frame"
            )
        }
        let asset = AVURLAsset(url: sourceURL)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.captureFailed("The LUT video track could not be found.")
        }
        let colorProfile = CameraVideoColorProfile.read(
            from: try await videoTrack.load(.formatDescriptions).first
        )
        _ = try await asset.load(.duration)
        let amount = min(max(intensity, 0), 1)
        let renderContext = !self.usesSoftwareRenderer && metadataSnapshot?.adaptiveLookID == item.id
            ? CameraGPUResources.context(.realtime) : context
        let usesSoftwareRenderer = usesSoftwareRenderer
        // Prepare the LUT cube(s) ONCE, outside the per-frame closure. Passing
        // preparedCubeData into filteredImage avoids re-fingerprinting the full
        // 64^3 cube (786k floats) on every frame of the export.
        let preparedFullCube = CameraLUTRenderer.prepareCubeData(for: item)
        let preparedPersonCube = regionalLUT?.person.flatMap {
            CameraLUTRenderer.prepareCubeData(for: CameraLUTItem(cube: $0))
        }
        let preparedBackgroundCube = regionalLUT?.background.flatMap {
            CameraLUTRenderer.prepareCubeData(for: CameraLUTItem(cube: $0))
        }
        // Cap the person-segmentation analysis resolution so Vision does not run
        // full-res inference per frame (the dominant cinematic-bake cost).
        let segmentationMaxDimension: CGFloat = 720
        let disparityProvider: (any CinematicDisparityMaskProviding)?
#if canImport(Cinematic)
        let isCinematicAsset = (backgroundOnly || hasRegionalEffect || wantsSoftwareAperture)
            ? await CNAssetInfo.isCinematic(asset: asset)
            : false
        disparityProvider = isCinematicAsset
            ? try? await CinematicDisparityMaskProvider(asset: asset)
            : nil
#else
        disparityProvider = nil
#endif
        let maskReadback = CinematicBackgroundMaskReadback()
        // LUTFACE1101: faces are looked up every 0.2 s of movie time and reused in between.
        let faceTracker = CameraFaceGuardEnabled.for(item) ? CameraFaceRegionTracker(interval: 0.2) : nil
        let sensorContext = metadataSnapshot?.sensorContext
        let adaptive = metadataSnapshot?.adaptiveLookID == item.id && !backgroundOnly && !hasRegionalEffect
        let blurFNumber = wantsSoftwareAperture ? apertureFNumber : nil
        let noRecipeTable = UserDefaults.standard.bool(forKey: "camera.export.noRecipeTable")
        let grade: @Sendable (CIImage, CMTime) -> CIImage? = { input, time in
            let faces = faceTracker == nil || CameraFaceGuardEnabled.measuredFaces.isEmpty
                ? faceTracker?.faces(in: input, at: time.seconds) ?? []
                : CameraFaceGuardEnabled.measuredFaces
            return CameraLUTRenderer.filteredImage(
                input.clampedToExtent(),
                item: item,
                intensity: amount,
                colorContract: colorProfile.colorContract,
                preparedCubeData: preparedFullCube,
                canvas: input.extent,   // LUTFORM1101: the source is clamped
                faces: faces,
                faceColors: faces.isEmpty ? nil : faceTracker?.latestColors,   // LUTFACE1102
                sensor: sensorContext,   // SENSLUT1101: the take's recorded sensor state
                recipeTable: noRecipeTable ? .off : .required,   // LITE1103 experiment
                // LUTSOKCHO1130: a frame is never divided on its own (the edge would move); a Live Photo's movie
                // takes a two-table look's own table alone.
                division: .off, adaptiveLook: adaptive, adaptiveVideo: adaptive
            )
        }
        // REVTOP1027: a CI-filtering composition has no iOS 26 `Configuration` form and its color
        // properties are set below, so it stays on the mutable type until the iOS 27 initializer.
        let videoComposition = try await AVMutableVideoComposition(
            applyingFiltersTo: asset
        ) { request in
            let source = request.sourceImage.clampedToExtent()
            // APRALL2801: blur the background of `image` with `mask` (white =
            // background) when a software aperture is active. No-op otherwise.
            func applyingSoftwareAperture(_ image: CIImage, backgroundMask: CIImage) -> CIImage {
                guard let fNumber = blurFNumber,
                      let blurred = SoftwareApertureRenderer.blurredBackground(
                        source: image,
                        backgroundMask: backgroundMask,
                        fNumber: fNumber
                      ) else { return image }
                return blurred
            }
            if let regionalLUT {
                let depthMask = disparityProvider?.backgroundMask(
                    at: request.compositionTime,
                    extent: request.sourceImage.extent
                )
                guard let resolvedMask = CameraMaskCompositor.selectBackgroundMask(
                    depthMask: depthMask,
                    portraitEffectsMatteMask: nil,
                    visionMask: CinematicBackgroundLUTRenderer.visionBackgroundMask(
                        for: request.sourceImage,
                        quality: CameraPersonMaskQualityPolicy.quality(for: .videoFrame),
                        usesCPUOnly: usesSoftwareRenderer,
                        maximumDimension: segmentationMaxDimension
                    )
                ) else {
                    maskReadback.record("unavailable")
                    return AVCIImageFilteringResult(
                        resultImage: request.sourceImage,
                        ciContext: renderContext
                    )
                }
                let personMask = CameraMaskCompositor.normalizedMask(
                    resolvedMask.mask,
                    to: request.sourceImage.extent
                ).applyingFilter("CIColorInvert")
                guard let blended = CameraRegionalLUTRenderer.render(
                    source: request.sourceImage,
                    snapshot: regionalLUT,
                    personMask: personMask,
                    colorContract: colorProfile.colorContract,
                    preparedPersonCubeData: preparedPersonCube,
                    preparedBackgroundCubeData: preparedBackgroundCube
                ) else {
                    maskReadback.record("unavailable")
                    return AVCIImageFilteringResult(
                        resultImage: request.sourceImage,
                        ciContext: renderContext
                    )
                }
                maskReadback.record(resolvedMask.source)
                let normalizedBackground = CameraMaskCompositor.normalizedMask(
                    resolvedMask.mask,
                    to: request.sourceImage.extent
                )
                let output = applyingSoftwareAperture(blended, backgroundMask: normalizedBackground)
                return AVCIImageFilteringResult(resultImage: output, ciContext: renderContext)
            }
            guard let filtered = grade(request.sourceImage, request.compositionTime) else {
                maskReadback.record("unavailable")
                return AVCIImageFilteringResult(
                    resultImage: source.cropped(to: request.sourceImage.extent),
                    ciContext: renderContext
                )
            }
            guard backgroundOnly else {
                let cropped = filtered.cropped(to: request.sourceImage.extent)
                guard blurFNumber != nil else {
                    return AVCIImageFilteringResult(
                        resultImage: cropped,
                        ciContext: renderContext
                    )
                }
                // Blur-only (no background LUT): resolve the same background mask
                // the LUT paths use, then blur the full-frame-graded image.
                let depthMask = disparityProvider?.backgroundMask(
                    at: request.compositionTime,
                    extent: request.sourceImage.extent
                )
                guard let resolvedMask = CameraMaskCompositor.selectBackgroundMask(
                    depthMask: depthMask,
                    portraitEffectsMatteMask: nil,
                    visionMask: CinematicBackgroundLUTRenderer.visionBackgroundMask(
                        for: request.sourceImage,
                        quality: CameraPersonMaskQualityPolicy.quality(for: .videoFrame),
                        usesCPUOnly: usesSoftwareRenderer,
                        maximumDimension: segmentationMaxDimension
                    )
                ) else {
                    maskReadback.record("unavailable")
                    return AVCIImageFilteringResult(
                        resultImage: request.sourceImage,
                        ciContext: renderContext
                    )
                }
                maskReadback.record(resolvedMask.source)
                let normalizedBackground = CameraMaskCompositor.normalizedMask(
                    resolvedMask.mask,
                    to: request.sourceImage.extent
                )
                let output = applyingSoftwareAperture(cropped, backgroundMask: normalizedBackground)
                return AVCIImageFilteringResult(resultImage: output, ciContext: renderContext)
            }
            let depthMask = disparityProvider?.backgroundMask(
                at: request.compositionTime,
                extent: request.sourceImage.extent
            )
            guard let resolvedMask = CameraMaskCompositor.selectBackgroundMask(
                depthMask: depthMask,
                portraitEffectsMatteMask: nil,
                visionMask: CinematicBackgroundLUTRenderer.visionBackgroundMask(
                    for: request.sourceImage,
                    quality: CameraPersonMaskQualityPolicy.quality(for: .videoFrame),
                    usesCPUOnly: usesSoftwareRenderer,
                    maximumDimension: segmentationMaxDimension
                )
            ),
                  let blended = CameraMaskCompositor.blendedImage(
                    source: request.sourceImage,
                    filtered: filtered,
                    backgroundMask: resolvedMask.mask
                  ) else {
                maskReadback.record("unavailable")
                return AVCIImageFilteringResult(
                    resultImage: request.sourceImage,
                    ciContext: renderContext
                )
            }
            maskReadback.record(resolvedMask.source)
            let normalizedBackground = CameraMaskCompositor.normalizedMask(
                resolvedMask.mask,
                to: request.sourceImage.extent
            )
            let output = applyingSoftwareAperture(blended, backgroundMask: normalizedBackground)
            return AVCIImageFilteringResult(resultImage: output, ciContext: renderContext)
        }
        videoComposition.colorPrimaries = colorProfile.colorPrimaries
        videoComposition.colorTransferFunction = colorProfile.transferFunction
        videoComposition.colorYCbCrMatrix = colorProfile.yCbCrMatrix
        let directory = try outputDirectory()
        let outputIdentifier = regionalLUT?.metadataIdentifier ?? item.id
        let outputURL = directory.appendingPathComponent(
            ["LUT", outputIdentifier, UUID().uuidString].joined(separator: "-") + ".mov"
        )
        var lookFields: [String: String] = [
            "lutIdentifier": regionalLUT?.metadataIdentifier ?? item.id,
            "lutIntensity": String(regionalLUT?.maximumIntensity ?? amount),
            "lutScope": regionalLUT != nil
                ? "regions"
                : backgroundOnly ? "depth_background" : "full_frame",
            "personLUTIdentifier": regionalLUT?.person?.descriptor.identifier ?? "identity",
            "personLUTIntensity": String(regionalLUT?.personIntensity ?? 0),
            "backgroundLUTIdentifier": regionalLUT?.background?.descriptor.identifier ?? "identity",
            "backgroundLUTIntensity": String(regionalLUT?.backgroundIntensity ?? 0),
            "softwareAperture": blurFNumber.map { String(format: "f/%.1f", $0) } ?? "off"
        ]
        if regionalLUT == nil, !backgroundOnly, hasLUTEffect, !item.isUserImported {
            lookFields.merge(CaptureMetadataSnapshot.lookRecipeFields(
                identifier: item.id, intensity: amount, applied: true
            )) { _, new in new }
        }
        // COLORREF1118: this render ran the look's colour correction over the whole frame (or only part of
        // it for regions / a background-only look): the saved reference says which.
        let outputMetadata = metadataSnapshot?.addingMediaFields(lookFields).gradedOutput(fields: lookFields)
            .quickTimeMetadataItems ?? []
        // SAVEHW1101 (CRITFL1005): a plain full-frame take keeps the source's rate, raster and bit depth.
        var wroteAtSourceRate = false
        if !usesSoftwareRenderer, regionalLUT == nil, !backgroundOnly, blurFNumber == nil,
           !hasRegionalEffect, disparityProvider == nil {
            wroteAtSourceRate = try await CompositedVideoWriter.exportKeepingSourceQuality(
                asset: asset, videoComposition: videoComposition, outputURL: outputURL, metadata: outputMetadata,
                diagnostics: { CameraDiagnostics.shared.record("lut_\($0)", fields: $1) },
                frameGrade: adaptive ? .init(context: renderContext, filter: grade) : nil)
        }
        guard !wroteAtSourceRate else {
            if maskReadback.hasUnavailable {
                try? FileManager.default.removeItem(at: outputURL)
                throw CaptureError.captureFailed("The video could not be saved because LUT rendering or its mask was not available.")
            }
            return CameraLUTVideoResult(
                sourceURL: sourceURL,
                derivativeURL: outputURL,
                lutIdentifier: item.id,
                intensity: amount,
                backgroundMaskSource: "full_frame"
            )
        }
        guard let exporter = AVAssetExportSession(
            asset: asset,
            presetName: AVAssetExportPresetHEVCHighestQuality
        ) else { throw CaptureError.captureFailed("The LUT video encoder could not be created.") }
        exporter.videoComposition = videoComposition
        exporter.metadata = outputMetadata
        do {
            try Task.checkCancellation()
            try await withTaskCancellationHandler {
                try await exporter.export(to: outputURL, as: .mov)
            } onCancel: {
                exporter.cancelExport()
            }
            try Task.checkCancellation()
        } catch {
            exporter.cancelExport()
            try? FileManager.default.removeItem(at: outputURL)
            if Task.isCancelled {
                throw CancellationError()
            }
            throw error
        }
        if maskReadback.hasUnavailable {
            try? FileManager.default.removeItem(at: outputURL)
            throw CaptureError.captureFailed("The video could not be saved because LUT rendering or its mask was not available.")
        }
        return CameraLUTVideoResult(
            sourceURL: sourceURL,
            derivativeURL: outputURL,
            lutIdentifier: regionalLUT?.metadataIdentifier ?? item.id,
            intensity: regionalLUT?.maximumIntensity ?? amount,
            backgroundMaskSource: regionalLUT != nil
                ? "regions:" + maskReadback.summary
                : backgroundOnly ? maskReadback.summary
                : wantsSoftwareAperture ? "software_aperture:" + maskReadback.summary
                : "full_frame"
        )
    }

    private func outputDirectory() throws -> URL {
        let directory = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("ShotGuide/LUTVideos", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

/// A processing preset owned by ShotGuide. These names do not claim parity with
/// Apple's private camera algorithms.
