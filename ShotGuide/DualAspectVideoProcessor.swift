@preconcurrency import AVFoundation
import CameraCore
import CameraMediaProcessing
import CameraPreviewKit
import CoreImage
import Foundation
import CameraQualityRender
import LUTKit

// RFTOP1013A: rendering responsibility extracted without changing the pipeline.
struct DualAspectDerivative: Codable, Equatable, Sendable {
    let aspectRatio: String
    let fileURL: URL
    let cropX: Double
    let cropY: Double
    let cropWidth: Double
    let cropHeight: Double
    let outputWidth: Int
    let outputHeight: Int
}

struct DualAspectCaptureSet: Codable, Equatable, Sendable {
    let captureID: String
    let masterURL: URL
    let vertical: DualAspectDerivative
    let horizontal: DualAspectDerivative
    let manifestURL: URL
}

/// DASLOW1107 (user: make Dual Aspect + LUT save faster): the full-frame LUT of a two-lens Dual Aspect
/// take, applied inside its crop pass instead of a separate export per sensor file (iPhone 18:
/// 8.9 s + 24.9 s, one at a time, before the crops). Like `CameraLUTVideoProcessor`, it grades the
/// whole source frame and only then crops, so the pixels match the old order.
struct DualAspectLUTGrade: Sendable {
    let item: CameraLUTItem
    let intensity: Double
    let sensor: CameraLUTSensorContext?
}

actor DualAspectVideoProcessor {
    private let usesSoftwareRenderer: Bool

    init(usesSoftwareRenderer: Bool = false) {
        self.usesSoftwareRenderer = usesSoftwareRenderer
    }
    func process(
        sourceURL: URL,
        aspectRatio: CameraAspectRatio,
        metadataSnapshot: CaptureMetadataSnapshot? = nil
    ) async throws -> DualAspectDerivative {
        let target: AspectRatio = switch aspectRatio {
        case .fourByThree: .fourByThree
        case .sixteenByNine: .sixteenByNine
        case .oneByOne: .oneByOne
        case .nineBySixteen: .nineBySixteen
        }
        let directory = try makeDirectory(captureID: UUID().uuidString)
        let outputURL = directory.appendingPathComponent("video-\(aspectRatio.rawValue.replacingOccurrences(of: ":", with: "x")).mov")
        let derivative = try await export(
            sourceURL: sourceURL,
            targetRatio: Self.ratio(for: target),
            aspectRatioLabel: target.rawValue,
            preferredOutputSize: nil,
            expectsPortrait: target == .nineBySixteen,
            center: CGPoint(x: 0.5, y: 0.5),
            outputURL: outputURL,
            metadataSnapshot: metadataSnapshot
        )
        try? FileManager.default.removeItem(at: sourceURL)
        return derivative
    }

    func process(
        sourceURL: URL,
        verticalResolution: CaptureVideoResolution = .hd1080,
        horizontalResolution: CaptureVideoResolution = .hd1080,
        verticalFrameRate: Double = 0,
        horizontalFrameRate: Double = 0,
        verticalCenter: CGPoint = CGPoint(x: 0.5, y: 0.5),
        horizontalCenter: CGPoint = CGPoint(x: 0.5, y: 0.5),
        sourceFraming: DualAspectSourceFraming = .fullView,
        verticalMirrored: Bool = false,
        horizontalMirrored: Bool = false,
        verticalOrientation: CameraPhysicalOrientation = .portrait,
        horizontalOrientation: CameraPhysicalOrientation = .landscapeRight,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        rotationTimeline: DualAspectRecordingRotationTimeline? = nil
    ) async throws -> DualAspectCaptureSet {
        let captureID = UUID().uuidString
        let directory = try makeDirectory(captureID: captureID)
        let masterURL = directory.appendingPathComponent("master.mov")
        try FileManager.default.copyItem(at: sourceURL, to: masterURL)
        var completed = false
        defer {
            if !completed { try? FileManager.default.removeItem(at: directory) }
        }

        let verticalURL = directory.appendingPathComponent("vertical-9x16.mov")
        let horizontalURL = directory.appendingPathComponent("horizontal-16x9.mov")
        let verticalOutput = Self.outputDescriptor(
            resolution: verticalResolution,
            portrait: true
        )
        let horizontalOutput = Self.outputDescriptor(
            resolution: horizontalResolution,
            portrait: false
        )
        async let vertical = export(
            sourceURL: masterURL,
            targetRatio: verticalOutput.ratio,
            aspectRatioLabel: verticalOutput.label,
            preferredOutputSize: verticalOutput.size,
            expectsPortrait: true,
            center: verticalCenter,
            sourceFraming: sourceFraming,
            presentationRotationDegrees: verticalOrientation.modeTextRotationAngle
                - CameraPhysicalOrientation.portrait.modeTextRotationAngle,
            mirrored: verticalMirrored,
            outputFrameRate: verticalFrameRate,
            outputURL: verticalURL,
            metadataSnapshot: metadataSnapshot?.addingMediaFields(["outputRole": "vertical"]),
            rotationTimeline: rotationTimeline,
            paneOrientation: verticalOrientation,
            defaultPaneOrientation: .portrait
        )
        async let horizontal = export(
            sourceURL: masterURL,
            targetRatio: horizontalOutput.ratio,
            aspectRatioLabel: horizontalOutput.label,
            preferredOutputSize: horizontalOutput.size,
            expectsPortrait: false,
            center: horizontalCenter,
            sourceFraming: sourceFraming,
            presentationRotationDegrees: horizontalOrientation.modeTextRotationAngle
                - CameraPhysicalOrientation.landscapeRight.modeTextRotationAngle,
            mirrored: horizontalMirrored,
            outputFrameRate: horizontalFrameRate,
            outputURL: horizontalURL,
            metadataSnapshot: metadataSnapshot?.addingMediaFields(["outputRole": "horizontal"]),
            rotationTimeline: rotationTimeline,
            paneOrientation: horizontalOrientation,
            defaultPaneOrientation: .landscapeRight
        )
        let derivatives = try await (vertical, horizontal)
        let manifestURL = directory.appendingPathComponent("dual-aspect.json")
        let set = DualAspectCaptureSet(
            captureID: captureID,
            masterURL: masterURL,
            vertical: derivatives.0,
            horizontal: derivatives.1,
            manifestURL: manifestURL
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(set).write(to: manifestURL, options: .atomic)
        completed = true
        try? FileManager.default.removeItem(at: sourceURL)
        return set
    }

    func process(
        verticalSourceURL: URL,
        horizontalSourceURL: URL,
        verticalResolution: CaptureVideoResolution = .hd1080,
        horizontalResolution: CaptureVideoResolution = .hd1080,
        verticalCenter: CGPoint = CGPoint(x: 0.5, y: 0.5),
        horizontalCenter: CGPoint = CGPoint(x: 0.5, y: 0.5),
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        grade: DualAspectLUTGrade? = nil
    ) async throws -> (vertical: DualAspectDerivative, horizontal: DualAspectDerivative) {
        let captureID = UUID().uuidString
        let directory = try makeDirectory(captureID: captureID)
        var didSucceed = false
        defer {
            if !didSucceed {
                try? FileManager.default.removeItem(at: directory)
            }
        }
        let verticalURL = directory.appendingPathComponent("vertical-9x16.mov")
        let horizontalURL = directory.appendingPathComponent("horizontal-16x9.mov")
        let verticalOutput = Self.outputDescriptor(
            resolution: verticalResolution,
            portrait: true
        )
        let horizontalOutput = Self.outputDescriptor(
            resolution: horizontalResolution,
            portrait: false
        )
        // DASLOW1107 (iPhone 18: the two crops ran one after the other, 12.7 s + 12.6 s): they read
        // different files, so plain crops export together. A crop that also grades the LUT is a
        // Core Image filtering export, and two of those at once never finished on iPhone 18
        // (DAHANG1105; again here, 15 minutes), so those still go one at a time.
        func exportVertical() async throws -> DualAspectDerivative {
            try await export(
                sourceURL: verticalSourceURL,
                targetRatio: verticalOutput.ratio,
                aspectRatioLabel: verticalOutput.label,
                preferredOutputSize: verticalOutput.size,
                expectsPortrait: true,
                center: verticalCenter,
                outputURL: verticalURL,
                metadataSnapshot: metadataSnapshot?.addingMediaFields(["outputRole": "vertical"]),
                grade: grade
            )
        }
        func exportHorizontal() async throws -> DualAspectDerivative {
            try await export(
                sourceURL: horizontalSourceURL,
                targetRatio: horizontalOutput.ratio,
                aspectRatioLabel: horizontalOutput.label,
                preferredOutputSize: horizontalOutput.size,
                expectsPortrait: false,
                center: horizontalCenter,
                outputURL: horizontalURL,
                metadataSnapshot: metadataSnapshot?.addingMediaFields(["outputRole": "horizontal"]),
                grade: grade
            )
        }
        let derivatives: (DualAspectDerivative, DualAspectDerivative)
        if grade != nil {
            let vertical = try await exportVertical()
            derivatives = (vertical, try await exportHorizontal())
        } else {
            async let vertical = exportVertical()
            async let horizontal = exportHorizontal()
            derivatives = try await (vertical, horizontal)
        }
        try? FileManager.default.removeItem(at: verticalSourceURL)
        if horizontalSourceURL != verticalSourceURL {
            try? FileManager.default.removeItem(at: horizontalSourceURL)
        }
        didSucceed = true
        return derivatives
    }

    private func export(
        sourceURL: URL,
        targetRatio: CGFloat,
        aspectRatioLabel: String,
        preferredOutputSize: CGSize?,
        expectsPortrait: Bool?,
        center: CGPoint,
        sourceFraming: DualAspectSourceFraming? = nil,
        presentationRotationDegrees: Double = 0,
        mirrored: Bool = false,
        outputFrameRate: Double = 0,
        outputURL: URL,
        metadataSnapshot: CaptureMetadataSnapshot?,
        rotationTimeline: DualAspectRecordingRotationTimeline? = nil,
        paneOrientation: CameraPhysicalOrientation? = nil,
        defaultPaneOrientation: CameraPhysicalOrientation? = nil,
        grade: DualAspectLUTGrade? = nil
    ) async throws -> DualAspectDerivative {
        let asset = AVURLAsset(url: sourceURL)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.captureFailed("The simultaneous-ratio source video track could not be found.")
        }
        let naturalSize = try await videoTrack.load(.naturalSize)
        let preferredTransform = try await videoTrack.load(.preferredTransform)
        let assetDuration = try await asset.load(.duration)
        let videoSegments = try await videoTrack.load(.segments)
        let videoMediaSegments = videoSegments.filter { !$0.isEmpty }
        let nominalFrameRate = try await videoTrack.load(.nominalFrameRate)
        let displayRect = CGRect(origin: .zero, size: naturalSize)
            .applying(preferredTransform)
            .standardized
        guard displayRect.width > 0, displayRect.height > 0, assetDuration.isNumeric,
              let firstVideoMediaSegment = videoMediaSegments.first else {
            throw CaptureError.captureFailed("The size or duration of the simultaneous-ratio source video is not valid.")
        }
        let crop = Self.framedCropRect(
            source: displayRect,
            targetRatio: targetRatio,
            center: center,
            framing: sourceFraming
        )
        let maximumOutput = displayRect.size
        let firstVideoMediaTime = firstVideoMediaSegment.timeMapping.target.start
        let videoEndTime = videoMediaSegments.reduce(firstVideoMediaTime) { currentEnd, segment in
            max(currentEnd, CMTimeRangeGetEnd(segment.timeMapping.target))
        }
        let videoDuration = CMTimeSubtract(videoEndTime, firstVideoMediaTime)
        guard videoDuration.isNumeric, videoDuration > .zero else {
            throw CaptureError.captureFailed("The simultaneous-ratio source video has no usable media range.")
        }
        let sourceAudio = try await asset.loadTracks(withMediaType: .audio).first
        let audioMediaSegments: [AVAssetTrackSegment]
        if let sourceAudio {
            let segments = try await sourceAudio.load(.segments)
            audioMediaSegments = segments.filter { !$0.isEmpty }
        } else {
            audioMediaSegments = []
        }
        // Rebase the first real video segment to zero. Audio is clipped to this
        // same source window and placed at its relative target time, preserving
        // capture A/V skew without extending the video composition with a tail.
        let compositionOrigin = firstVideoMediaTime
        let composition = AVMutableComposition()
        guard let compositionVideo = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw CaptureError.captureFailed("The simultaneous-ratio video track could not be created.") }
        for segment in videoMediaSegments {
            let mediaRange = segment.timeMapping.target
            let destinationStart = CMTimeSubtract(mediaRange.start, compositionOrigin)
            try compositionVideo.insertTimeRange(
                mediaRange,
                of: videoTrack,
                at: destinationStart
            )
        }
        if let sourceAudio, !audioMediaSegments.isEmpty,
           let compositionAudio = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
           ) {
            for segment in audioMediaSegments {
                let targetRange = segment.timeMapping.target
                let sourceStart = max(targetRange.start, compositionOrigin)
                let sourceEnd = min(CMTimeRangeGetEnd(targetRange), videoEndTime)
                guard CMTimeCompare(sourceEnd, sourceStart) > 0 else { continue }
                let sourceRange = CMTimeRange(
                    start: sourceStart,
                    duration: CMTimeSubtract(sourceEnd, sourceStart)
                )
                let destinationStart = CMTimeSubtract(sourceStart, compositionOrigin)
                try compositionAudio.insertTimeRange(
                    sourceRange,
                    of: sourceAudio,
                    at: destinationStart
                )
            }
        }

        let outputSize = Self.outputSize(
            crop: crop,
            preferred: preferredOutputSize,
            maximum: maximumOutput,
            preserveRequestedSize: sourceFraming == .fullView
        )
        // CODEREV1107 G5-18: unknown nominalFrameRate (0) must fall back to 30 fps, not 1 fps.
        let sourceFPS = nominalFrameRate > 0 ? max(1, Double(nominalFrameRate)) : 30.0
        let exportFPS = outputFrameRate > 0 ? min(outputFrameRate, sourceFPS) : sourceFPS
        let colorProfile = CameraVideoColorProfile.read(
            from: try await videoTrack.load(.formatDescriptions).first
        )
        let videoComposition: AVVideoComposition
        let frameDuration = CMTime(seconds: 1 / exportFPS, preferredTimescale: 60_000)
        if let rotationTimeline,
           let paneOrientation,
           let defaultPaneOrientation {
            // The CI filtering request applies the composition track's
            // renderTransform to sourceImage. Preserve the source track's
            // orientation on this branch so the request sees display-space
            // pixels before the per-frame timeline rotation.
            compositionVideo.preferredTransform = preferredTransform
            // HWPATH-H3: shared context instead of one per export.
            let renderContext = CameraGPUResources.context(usesSoftwareRenderer ? .software : .realtime)
            // REVTOP1027: a CI-filtering composition has no iOS 26 `Configuration` form, and its
            // replacement initializer is iOS 27 only, so this branch stays on the mutable type.
            let filtering = try await AVMutableVideoComposition(
                applyingFiltersTo: composition
            ) { request in
                // AVAsynchronousCIImageFilteringRequest.sourceImage already
                // has the track's renderTransform applied. Applying the
                // preferredTransform here would rotate the source twice.
                let source = request.sourceImage
                    .cropped(to: crop)
                    .transformed(by: CGAffineTransform(
                        translationX: -crop.minX,
                        y: -crop.minY
                    ))
                let degrees = rotationTimeline.rotationDegrees(
                    // Rebase rendered video to the first media segment while
                    // preserving the source timeline used by orientation samples.
                    at: CMTimeAdd(request.compositionTime, compositionOrigin).seconds,
                    paneOrientation: paneOrientation,
                    defaultPaneOrientation: defaultPaneOrientation
                )
                let rendered = Self.aspectFitFrame(
                    source,
                    sourceSize: crop.size,
                    canvasSize: outputSize,
                    rotationDegrees: degrees,
                    mirrored: mirrored
                )
                return AVCIImageFilteringResult(
                    resultImage: rendered,
                    ciContext: renderContext
                )
            }
            filtering.renderSize = outputSize
            filtering.frameDuration = frameDuration
            filtering.colorPrimaries = colorProfile.colorPrimaries
            filtering.colorTransferFunction = colorProfile.transferFunction
            filtering.colorYCbCrMatrix = colorProfile.yCbCrMatrix
            videoComposition = filtering
        } else if let grade {
            // DASLOW1107: same geometry as the layer-instruction branch below (display space,
            // crop, uniform scale, no rotation or mirror on this path), done in Core Image so the
            // LUT can run in the same pass. Core Image is y-up, so the crop's y is flipped.
            compositionVideo.preferredTransform = preferredTransform
            let renderContext = CameraGPUResources.context(usesSoftwareRenderer ? .software : .realtime)
            let preparedCube = CameraLUTRenderer.prepareCubeData(for: grade.item)
            let faceTracker = CameraFaceGuardEnabled.for(grade.item) ? CameraFaceRegionTracker(interval: 0.2) : nil
            let amount = min(max(grade.intensity, 0), 1)
            let colorContract = colorProfile.colorContract
            let noRecipeTable = UserDefaults.standard.bool(forKey: "camera.export.noRecipeTable")
            let scale = outputSize.width / crop.width
            let filtering = try await AVMutableVideoComposition(
                applyingFiltersTo: composition
            ) { request in
                let frame = request.sourceImage
                let extent = frame.extent
                let faces = faceTracker == nil || CameraFaceGuardEnabled.measuredFaces.isEmpty
                    ? faceTracker?.faces(in: frame, at: request.compositionTime.seconds) ?? []
                    : CameraFaceGuardEnabled.measuredFaces
                let graded = CameraLUTRenderer.filteredImage(
                    frame.clampedToExtent(),
                    item: grade.item,
                    intensity: amount,
                    colorContract: colorContract,
                    preparedCubeData: preparedCube,
                    canvas: extent,
                    faces: faces,
                    faceColors: faces.isEmpty ? nil : faceTracker?.latestColors,
                    sensor: grade.sensor,
                    recipeTable: noRecipeTable ? .off : .required,
                    division: .off   // LUTSOKCHO1130: frames are not divided
                )?.cropped(to: extent) ?? frame
                let ciCrop = CGRect(
                    x: extent.minX + crop.minX - displayRect.minX,
                    y: extent.maxY - (crop.maxY - displayRect.minY),
                    width: crop.width,
                    height: crop.height
                )
                let canvas = CGRect(origin: .zero, size: outputSize)
                let placed = graded.cropped(to: ciCrop)
                    .transformed(by: CGAffineTransform(translationX: -ciCrop.minX, y: -ciCrop.minY))
                    .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1)).cropped(to: canvas)
                return AVCIImageFilteringResult(
                    resultImage: placed.composited(over: black).cropped(to: canvas),
                    ciContext: renderContext
                )
            }
            filtering.renderSize = outputSize
            filtering.frameDuration = frameDuration
            filtering.colorPrimaries = colorProfile.colorPrimaries
            filtering.colorTransferFunction = colorProfile.transferFunction
            filtering.colorYCbCrMatrix = colorProfile.yCbCrMatrix
            videoComposition = filtering
        } else {
            let normalizedOrientation = preferredTransform.concatenating(
                CGAffineTransform(translationX: -displayRect.minX, y: -displayRect.minY)
            )
            let cropped = normalizedOrientation.concatenating(
                CGAffineTransform(translationX: -crop.minX, y: -crop.minY)
            )
            let scale = outputSize.width / crop.width
            let scaledCrop = cropped.concatenating(CGAffineTransform(scaleX: scale, y: scale))
            let scaledCropSize = CGSize(
                width: crop.width * scale,
                height: crop.height * scale
            )
            let presentation = Self.presentationTransform(
                outputSize: outputSize,
                sourceSize: scaledCropSize,
                rotationDegrees: presentationRotationDegrees,
                mirrored: mirrored
            )
            let transform = scaledCrop.concatenating(presentation)
            // REVTOP1027: iOS 26 `Configuration` values replace the deprecated mutable types.
            var layer = AVVideoCompositionLayerInstruction.Configuration(assetTrack: compositionVideo)
            layer.setTransform(transform, at: .zero)
            var configuration = AVVideoComposition.Configuration()
            configuration.instructions = [AVVideoCompositionInstruction(configuration: .init(
                layerInstructions: [AVVideoCompositionLayerInstruction(configuration: layer)],
                timeRange: CMTimeRange(start: .zero, duration: videoDuration)
            ))]
            configuration.renderSize = outputSize
            configuration.frameDuration = frameDuration
            configuration.colorPrimaries = colorProfile.colorPrimaries
            configuration.colorTransferFunction = colorProfile.transferFunction
            configuration.colorYCbCrMatrix = colorProfile.yCbCrMatrix
            videoComposition = AVVideoComposition(configuration: configuration)
        }

        // COLORREF1118: only the Core Image grade branch above runs the look's correction.
        let gradedInThisPass = grade != nil && !(rotationTimeline != nil && paneOrientation != nil && defaultPaneOrientation != nil)
        let outputSnapshot = gradedInThisPass
            ? grade.flatMap { metadataSnapshot?.videoLook($0.item, intensity: $0.intensity, applied: true) }
            : metadataSnapshot
        // SAVEHW1101 (CRITFL1005): keeps the source's rate per pixel and bit depth when it can.
        let wroteAtSourceQuality = usesSoftwareRenderer ? false : try await CompositedVideoWriter.exportKeepingSourceQuality(
            asset: composition, videoComposition: videoComposition, outputURL: outputURL,
            metadata: outputSnapshot?.quickTimeMetadataItems ?? [],
            diagnostics: { CameraDiagnostics.shared.record("dual_aspect_\($0)", fields: $1) })
        if !wroteAtSourceQuality {
            guard let exporter = AVAssetExportSession(
                asset: composition,
                presetName: AVAssetExportPresetHEVCHighestQuality
            ) else { throw CaptureError.captureFailed("The simultaneous-ratio video encoder could not be created.") }
            exporter.videoComposition = videoComposition
            exporter.metadata = outputSnapshot?.quickTimeMetadataItems ?? []
            try await exporter.export(to: outputURL, as: .mov)
        }
        try await Self.validateOutput(
            at: outputURL,
            expectsPortrait: expectsPortrait,
            expectedSize: outputSize,
            expectsAudio: sourceAudio != nil
        )
        return DualAspectDerivative(
            aspectRatio: aspectRatioLabel,
            fileURL: outputURL,
            cropX: crop.minX,
            cropY: crop.minY,
            cropWidth: crop.width,
            cropHeight: crop.height,
            outputWidth: Int(outputSize.width),
            outputHeight: Int(outputSize.height)
        )
    }

    nonisolated static func aspectFitFrame(
        _ image: CIImage,
        sourceSize: CGSize,
        canvasSize: CGSize,
        rotationDegrees: Double,
        mirrored: Bool
    ) -> CIImage {
        guard sourceSize.width > 0, sourceSize.height > 0,
              canvasSize.width > 0, canvasSize.height > 0 else {
            return image
        }
        var transformed = image
        if mirrored {
            transformed = transformed.transformed(by: CGAffineTransform(
                translationX: sourceSize.width,
                y: 0
            ).scaledBy(x: -1, y: 1))
        }
        let centerX = sourceSize.width / 2
        let centerY = sourceSize.height / 2
        let radians = CGFloat(rotationDegrees * .pi / 180)
        transformed = transformed.transformed(by: CGAffineTransform(
            translationX: centerX,
            y: centerY
        ).rotated(by: radians).translatedBy(
            x: -centerX,
            y: -centerY
        ))
        let bounds = transformed.extent.standardized
        let scale = min(
            canvasSize.width / max(bounds.width, 1),
            canvasSize.height / max(bounds.height, 1)
        )
        transformed = transformed.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let scaledBounds = transformed.extent.standardized
        transformed = transformed.transformed(by: CGAffineTransform(
            translationX: (canvasSize.width - scaledBounds.width) / 2 - scaledBounds.minX,
            y: (canvasSize.height - scaledBounds.height) / 2 - scaledBounds.minY
        ))
        let canvas = CGRect(origin: .zero, size: canvasSize)
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1))
            .cropped(to: canvas)
        return transformed.composited(over: black).cropped(to: canvas)
    }

    nonisolated static func presentationTransform(
        outputSize: CGSize,
        sourceSize: CGSize? = nil,
        rotationDegrees: Double,
        mirrored: Bool
    ) -> CGAffineTransform {
        guard outputSize.width > 0, outputSize.height > 0 else { return .identity }
        let inputSize = sourceSize ?? outputSize
        guard inputSize.width > 0, inputSize.height > 0 else { return .identity }
        let radians = rotationDegrees * .pi / 180
        let cosine = CGFloat(cos(radians))
        let sine = CGFloat(sin(radians))
        var a = mirrored ? -cosine : cosine
        var b = mirrored ? -sine : sine
        var c = -sine
        var d = cosine
        let rotatedWidth = abs(a) * inputSize.width + abs(c) * inputSize.height
        let rotatedHeight = abs(b) * inputSize.width + abs(d) * inputSize.height
        let fillScale = min(
            outputSize.width / max(rotatedWidth, 1),
            outputSize.height / max(rotatedHeight, 1)
        )
        a *= fillScale
        b *= fillScale
        c *= fillScale
        d *= fillScale
        let centerX = inputSize.width / 2
        let centerY = inputSize.height / 2
        let destinationCenterX = outputSize.width / 2
        let destinationCenterY = outputSize.height / 2
        return CGAffineTransform(
            a: a,
            b: b,
            c: c,
            d: d,
            tx: destinationCenterX - a * centerX - c * centerY,
            ty: destinationCenterY - b * centerX - d * centerY
        )
    }

    private static func validateOutput(
        at url: URL,
        expectsPortrait: Bool?,
        expectedSize: CGSize,
        expectsAudio: Bool
    ) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.captureFailed("The simultaneous-ratio result video track could not be verified.")
        }
        let readback: MovieTrackReadback
        do {
            readback = try await MediaTrackReadback.validateMovie(
                at: url,
                expectsAudio: expectsAudio,
                label: "Simultaneous-ratio result"
            )
        } catch {
            CameraMediaReadbackAdapter.recordSkewFailure(error)
            throw CameraMediaReadbackAdapter.captureError(error)
        }
        let naturalSize = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let isIdentity = abs(transform.a - 1) < 0.001
            && abs(transform.b) < 0.001
            && abs(transform.c) < 0.001
            && abs(transform.d - 1) < 0.001
            && abs(transform.tx) < 0.001
            && abs(transform.ty) < 0.001
        let hasExpectedRaster = expectsPortrait.map {
            $0 ? naturalSize.height > naturalSize.width : naturalSize.width > naturalSize.height
        } ?? true
        guard isIdentity,
              hasExpectedRaster,
              abs(naturalSize.width - expectedSize.width) < 1,
              abs(naturalSize.height - expectedSize.height) < 1 else {
            throw CaptureError.captureFailed("The simultaneous-ratio result video does not satisfy the actual orientation or identity transform condition.")
        }
        CameraDiagnostics.shared.record(
            "dual_aspect_recording_track_readback",
            fields: readback.timelineDiagnosticFields.merging([
                "file_extension": url.pathExtension.lowercased(),
                "encoded_width": String(Int(naturalSize.width.rounded())),
                "encoded_height": String(Int(naturalSize.height.rounded()))
            ]) { $1 }
        )
    }

    nonisolated static func outputSize(
        crop: CGRect,
        preferred: CGSize?,
        maximum: CGSize,
        preserveRequestedSize: Bool = false
    ) -> CGSize {
        let requested = preferred ?? crop.size
        let scale = preserveRequestedSize
            ? min(
                1,
                maximum.width / max(requested.width, 1),
                maximum.height / max(requested.height, 1)
            )
            : min(
                1,
                crop.width / max(requested.width, 1),
                crop.height / max(requested.height, 1),
                maximum.width / max(requested.width, 1),
                maximum.height / max(requested.height, 1)
            )
        let width = max(2, Int((requested.width * scale).rounded(.down)) & ~1)
        let height = max(2, Int((requested.height * scale).rounded(.down)) & ~1)
        return CGSize(width: width, height: height)
    }

    nonisolated static func framedCropRect(
        source: CGRect,
        targetRatio: CGFloat,
        center: CGPoint,
        framing: DualAspectSourceFraming?
    ) -> CGRect {
        switch framing {
        case .fullView:
            return source.integral
        case .landscapeSource:
            let landscape = cropRect(source: source, targetRatio: 16.0 / 9.0, center: CGPoint(x: 0.5, y: 0.5))
            return cropRect(source: landscape, targetRatio: targetRatio, center: center)
        case nil:
            return cropRect(source: source, targetRatio: targetRatio, center: center)
        }
    }

    private static func cropRect(
        source: CGRect,
        targetRatio: CGFloat,
        center: CGPoint
    ) -> CGRect {
        let ratio = max(targetRatio, 0.01)
        let sourceRatio = source.width / max(source.height, 1)
        let size: CGSize
        if sourceRatio > ratio {
            size = CGSize(width: source.height * ratio, height: source.height)
        } else {
            size = CGSize(width: source.width, height: source.width / ratio)
        }
        let overflowX = max(0, source.width - size.width)
        let overflowY = max(0, source.height - size.height)
        return CGRect(
            x: source.minX + overflowX * min(max(center.x, 0), 1),
            y: source.minY + overflowY * min(max(center.y, 0), 1),
            width: size.width,
            height: size.height
        ).integral
    }

    nonisolated static func outputDescriptor(
        resolution: CaptureVideoResolution,
        portrait: Bool
    ) -> (size: CGSize, ratio: CGFloat, label: String) {
        let fallback = resolution.isAutomatic ? CaptureVideoResolution.hd1080 : resolution
        let width = portrait ? min(fallback.width, fallback.height) : max(fallback.width, fallback.height)
        let height = portrait ? max(fallback.width, fallback.height) : min(fallback.width, fallback.height)
        let divisor = greatestCommonDivisor(width, height)
        return (
            CGSize(width: width, height: height),
            CGFloat(width) / CGFloat(max(height, 1)),
            "\(width / divisor):\(height / divisor)"
        )
    }

    private static func ratio(for target: AspectRatio) -> CGFloat {
        switch target {
        case .fourByThree: 4.0 / 3.0
        case .sixteenByNine: 16.0 / 9.0
        case .oneByOne: 1
        case .nineBySixteen: 9.0 / 16.0
        }
    }

    private static func greatestCommonDivisor(_ lhs: Int, _ rhs: Int) -> Int {
        var a = abs(lhs)
        var b = abs(rhs)
        while b != 0 { (a, b) = (b, a % b) }
        return max(a, 1)
    }

    private func makeDirectory(captureID: String) throws -> URL {
        let root = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("ShotGuide/DualAspect", isDirectory: true)
        let directory = root.appendingPathComponent("Take-\(captureID)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

