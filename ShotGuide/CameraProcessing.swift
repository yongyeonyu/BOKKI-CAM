@preconcurrency import AVFoundation
import CameraCore
import CameraMediaProcessing
import CameraOverlayKit
import CameraPreviewKit
import CameraQualityCore
import CameraUI
#if canImport(Cinematic)
import Cinematic
#endif
import CoreImage
import CoreText
import CoreVideo
import Foundation
import ImageIO
import ImagePipeline
import LUTKit
@preconcurrency import UIKit
import UniformTypeIdentifiers
import Vision

enum CameraMediaReadbackAdapter {
    static func captureError(_ error: Error) -> Error {
        switch error {
        case let error as MediaTrackReadbackError:
            return CaptureError.captureFailed(error.localizedDescription)
        case let error as MediaTrackGeometryError:
            return CaptureError.captureFailed(error.localizedDescription)
        default:
            return error
        }
    }

    static func recordSkewFailure(_ error: Error) {
        guard let error = error as? MediaTrackReadbackError,
              case .audioVideoSkew(let evidence) = error else { return }
        CameraDiagnostics.shared.record("movie_track_skew_rejected", fields: skewFields(evidence))
    }

    static func skewFields(_ evidence: MediaTrackSkewEvidence) -> [String: String] {
        let isEndSkew = evidence.kind == .end
        return [
            "label": evidence.label,
            "reason": isEndSkew ? "end_skew" : "start_skew",
            "skew_seconds": String(format: "%.6f", evidence.skewSeconds),
            "tolerance_seconds": String(format: "%.6f", evidence.toleranceSeconds),
            "skew_direction": isEndSkew
                ? (evidence.audioEndSeconds > evidence.video.maximumEndSeconds
                    ? "audio_longer" : "audio_shorter")
                : (evidence.audioStartSeconds > evidence.video.minimumPresentationSeconds
                    ? "audio_later" : "audio_earlier"),
            "video_start_seconds": String(format: "%.6f", evidence.video.minimumPresentationSeconds),
            "video_end_seconds": String(format: "%.6f", evidence.video.maximumEndSeconds),
            "video_span_seconds": String(
                format: "%.6f",
                evidence.video.maximumEndSeconds - evidence.video.minimumPresentationSeconds
            ),
            "video_sample_count": String(evidence.video.sampleCount),
            "audio_start_seconds": String(format: "%.6f", evidence.audioStartSeconds),
            "audio_end_seconds": String(format: "%.6f", evidence.audioEndSeconds),
            "audio_span_seconds": String(
                format: "%.6f",
                evidence.audioEndSeconds - evidence.audioStartSeconds
            ),
            "audio_sample_count": String(evidence.audio.reduce(0) { $0 + $1.sampleCount }),
            "audio_track_count": String(evidence.audio.count)
        ]
    }
}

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
        metadataSnapshot: CaptureMetadataSnapshot? = nil
    ) async throws -> (vertical: DualAspectDerivative, horizontal: DualAspectDerivative) {
        let captureID = UUID().uuidString
        let directory = try makeDirectory(captureID: captureID)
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
        let vertical = try await export(
            sourceURL: verticalSourceURL,
            targetRatio: verticalOutput.ratio,
            aspectRatioLabel: verticalOutput.label,
            preferredOutputSize: verticalOutput.size,
            expectsPortrait: true,
            center: verticalCenter,
            outputURL: verticalURL,
            metadataSnapshot: metadataSnapshot?.addingMediaFields(["outputRole": "vertical"])
        )
        let horizontal = try await export(
            sourceURL: horizontalSourceURL,
            targetRatio: horizontalOutput.ratio,
            aspectRatioLabel: horizontalOutput.label,
            preferredOutputSize: horizontalOutput.size,
            expectsPortrait: false,
            center: horizontalCenter,
            outputURL: horizontalURL,
            metadataSnapshot: metadataSnapshot?.addingMediaFields(["outputRole": "horizontal"])
        )
        try? FileManager.default.removeItem(at: verticalSourceURL)
        if horizontalSourceURL != verticalSourceURL {
            try? FileManager.default.removeItem(at: horizontalSourceURL)
        }
        return (vertical, horizontal)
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
        defaultPaneOrientation: CameraPhysicalOrientation? = nil
    ) async throws -> DualAspectDerivative {
        let asset = AVURLAsset(url: sourceURL)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.captureFailed("동시비율 원본 영상 트랙을 찾을 수 없습니다.")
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
            throw CaptureError.captureFailed("동시비율 원본 영상의 크기 또는 시간이 유효하지 않습니다.")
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
            throw CaptureError.captureFailed("동시비율 원본 영상에 사용할 미디어 구간이 없습니다.")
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
        ) else { throw CaptureError.captureFailed("동시비율 영상 트랙을 만들 수 없습니다.") }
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
        let sourceFPS = max(1, Double(nominalFrameRate))
        let exportFPS = outputFrameRate > 0 ? min(outputFrameRate, sourceFPS) : sourceFPS
        let colorProfile = CameraVideoColorProfile.read(
            from: try await videoTrack.load(.formatDescriptions).first
        )
        let videoComposition: AVMutableVideoComposition
        if let rotationTimeline,
           let paneOrientation,
           let defaultPaneOrientation {
            // The CI filtering request applies the composition track's
            // renderTransform to sourceImage. Preserve the source track's
            // orientation on this branch so the request sees display-space
            // pixels before the per-frame timeline rotation.
            compositionVideo.preferredTransform = preferredTransform
            let renderContext = CIContext(options: [
                .cacheIntermediates: false, .useSoftwareRenderer: usesSoftwareRenderer
            ])
            videoComposition = try await AVMutableVideoComposition(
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
            let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: compositionVideo)
            layerInstruction.setTransform(transform, at: .zero)
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: .zero, duration: videoDuration)
            instruction.layerInstructions = [layerInstruction]
            videoComposition = AVMutableVideoComposition()
            videoComposition.instructions = [instruction]
        }
        videoComposition.renderSize = outputSize
        videoComposition.frameDuration = CMTime(seconds: 1 / exportFPS, preferredTimescale: 60_000)
        videoComposition.colorPrimaries = colorProfile.colorPrimaries
        videoComposition.colorTransferFunction = colorProfile.transferFunction
        videoComposition.colorYCbCrMatrix = colorProfile.yCbCrMatrix

        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetHEVCHighestQuality
        ) else { throw CaptureError.captureFailed("동시비율 영상 인코더를 만들 수 없습니다.") }
        exporter.videoComposition = videoComposition
        exporter.metadata = metadataSnapshot?.quickTimeMetadataItems ?? []
        try await exporter.export(to: outputURL, as: .mov)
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
            throw CaptureError.captureFailed("동시비율 결과 영상 트랙을 확인할 수 없습니다.")
        }
        let readback: MovieTrackReadback
        do {
            readback = try await MediaTrackReadback.validateMovie(
                at: url,
                expectsAudio: expectsAudio,
                label: "동시비율 결과"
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
            throw CaptureError.captureFailed("동시비율 결과 영상이 실제 방향 또는 identity transform 조건을 만족하지 않습니다.")
        }
        let videoStart = readback.video.minimumPresentationSeconds
        let audioStart = readback.firstAudioPresentationSeconds
        CameraDiagnostics.shared.record("dual_aspect_recording_track_readback", fields: [
            "file_extension": url.pathExtension.lowercased(),
            "encoded_width": String(Int(naturalSize.width.rounded())),
            "encoded_height": String(Int(naturalSize.height.rounded())),
            "duration_seconds": String(readback.durationSeconds),
            "video_sample_count": String(readback.video.sampleCount),
            "audio_sample_count": String(readback.audioSampleCount),
            "audio_track_count": String(readback.audio.count),
            "video_start_seconds": String(format: "%.6f", videoStart),
            "video_last_pts_seconds": String(
                format: "%.6f",
                readback.video.lastPresentationSeconds
            ),
            "video_end_seconds": String(format: "%.6f", readback.video.maximumEndSeconds),
            "video_max_pts_regression_ms": String(
                format: "%.3f",
                readback.video.maximumRegressionSeconds * 1_000
            ),
            "audio_start_seconds": audioStart.map { String(format: "%.6f", $0) } ?? "none",
            "audio_end_seconds": readback.lastAudioEndSeconds.map {
                String(format: "%.6f", $0)
            } ?? "none",
            "audio_video_start_skew_ms": audioStart.map {
                String(format: "%.3f", abs($0 - videoStart) * 1_000)
            } ?? "none"
        ])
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

fileprivate struct CameraResolvedQualityContext {
    let originalPlan: QualityProcessingPlan
    let qualityPlan: QualityProcessingPlan
    let noiseProfile: NoiseProfileSnapshot?
    let thermal: ThermalState
    let motionScore: Double?
    let frameWindow: [CIImage]
    let ghostConfidence: Double
    let occlusionConfidence: Double
    let fallbackReason: CameraProcessingFallbackReason
}

fileprivate enum CameraQualityProcessingBridge {
    static func resolve(
        source: CIImage,
        context: CameraProcessingQualityContext
    ) -> CameraResolvedQualityContext? {
        guard context.isExplicit else { return nil }

        let noiseProfile = context.qualityPlan?.noiseProfile ?? context.noiseProfile
        let thermal = context.thermal ?? noiseProfile?.thermalBudget ?? .nominal
        let originalPlan = context.qualityPlan ?? noiseProfile.map {
            QualityPlanBuilder().makePlan(
                settings: .default,
                snapshot: $0,
                thermal: thermal,
                motionScore: context.motionScore
            )
        }
        guard let originalPlan else { return nil }

        let suppliedFrames = context.frameWindow?.frames ?? []
        let frames = suppliedFrames.isEmpty ? [source] : suppliedFrames
        let boundedFrames = Array(frames.prefix(originalPlan.maximumFrameCount))
        let requiresMultipleFrames = originalPlan.stages.contains {
            switch $0 {
            case .frameAlignment, .temporalDenoise, .exposureFusion, .focusStack:
                true
            default:
                false
            }
        }
        let hasWindowMismatch = (requiresMultipleFrames && boundedFrames.count < 2)
            || (context.frameWindow != nil && (
                context.frameWindow?.orientation != CGImagePropertyOrientation.up
                    || boundedFrames.contains {
                        $0.extent != source.extent || !hasNormalizedOrientation($0)
                    }
            ))
        let requiresQualityConfidence = requiresMultipleFrames && originalPlan.qualityLevel != .q0
        let missingConfidence = requiresQualityConfidence && (
            context.ghostConfidence == nil || context.occlusionConfidence == nil
        )
        let fallbackReason: CameraProcessingFallbackReason = hasWindowMismatch
            ? .qualityFrameWindowMismatch
            : (missingConfidence ? .qualityConfidenceUnknown : .none)
        let qualityPlan = fallbackReason == .qualityFrameWindowMismatch
            ? nativeFallbackPlan(from: originalPlan, reason: "quality_frame_window_mismatch")
            : originalPlan

        return CameraResolvedQualityContext(
            originalPlan: originalPlan,
            qualityPlan: qualityPlan,
            noiseProfile: noiseProfile,
            thermal: thermal,
            motionScore: context.motionScore,
            frameWindow: fallbackReason == .qualityFrameWindowMismatch ? [source] : boundedFrames,
            ghostConfidence: context.ghostConfidence ?? (requiresQualityConfidence ? 0 : 1),
            occlusionConfidence: context.occlusionConfidence ?? (requiresQualityConfidence ? 0 : 1),
            fallbackReason: fallbackReason
        )
    }

    static func correctedDecision(
        _ decision: QualityDecisionReadback,
        for context: CameraResolvedQualityContext
    ) -> QualityDecisionReadback {
        guard context.fallbackReason != .none else { return decision }
        return QualityDecisionResolver().makeReadback(
            plan: context.originalPlan,
            appliedLevel: .q0,
            reason: readbackReason(for: context.fallbackReason),
            selectedFrameCount: 1,
            ghostConfidence: context.ghostConfidence,
            occlusionConfidence: context.occlusionConfidence,
            outputColor: decision.outputColor,
            appliedStages: decision.appliedStages
        )
    }

    static func metadataFallbackReason(
        existing: CameraProcessingFallbackReason,
        decision: QualityDecisionReadback,
        context: CameraResolvedQualityContext?
    ) -> CameraProcessingFallbackReason {
        guard existing == .none, let context else { return existing }
        if context.fallbackReason != .none { return context.fallbackReason }
        switch decision.reason {
        case "thermal_critical", "thermal_limit", "thermal_reduction":
            return .thermalPressure
        case "motion_limit", "motion_reduction":
            return .motionOrGhosting
        case "ghost_or_occlusion":
            return context.originalPlan.qualityLevel == .q0 ? .none : .motionOrGhosting
        case "noise_snapshot_missing", "processing_unavailable":
            return .qualitySnapshotMissing
        default:
            return .none
        }
    }

    private static func nativeFallbackPlan(
        from plan: QualityProcessingPlan,
        reason: String
    ) -> QualityProcessingPlan {
        QualityProcessingPlan(
            tier: .realtimeSafe,
            stages: [.colorManagement, .outputEncode],
            maximumFrameCount: 1,
            preservesNativeISPResult: plan.preservesNativeISPResult,
            reason: reason,
            qualityLevel: .q0,
            inputKind: plan.inputKind,
            inputSource: plan.inputSource,
            noiseProfile: plan.noiseProfile,
            preservesOriginalInput: plan.preservesOriginalInput,
            maximumInFlightFrames: 1
        )
    }

    private static func readbackReason(
        for reason: CameraProcessingFallbackReason
    ) -> String {
        switch reason {
        case .qualityFrameWindowMismatch: "quality_frame_window_mismatch"
        case .qualityConfidenceUnknown: "quality_confidence_unknown"
        default: reason.rawValue
        }
    }

    private static func hasNormalizedOrientation(_ image: CIImage) -> Bool {
        guard let raw = image.properties[kCGImagePropertyOrientation as String] else { return true }
        return (raw as? NSNumber)?.intValue == 1
    }
}

struct CameraLUTProcessingResult {
    let data: Data
    let qualityDecision: QualityDecisionReadback
}

struct SensorRAWReviewRender: Sendable {
    let imageData: Data
    let nativeWidth: Int
    let nativeHeight: Int
}

enum SensorRAWReviewRenderer {
    static func shouldRender(codec: CapturePhotoCodec, metadata: [String: String]) -> Bool {
        codec == .raw && metadata["appleProRAW"] == "true"
    }

    static func render(_ data: Data, maximumDimension: CGFloat = 2_048) -> SensorRAWReviewRender? {
        guard let filter = CIRAWFilter(imageData: data, identifierHint: nil) else { return nil }
        let nativeSize = filter.nativeSize
        let longestEdge = max(nativeSize.width, nativeSize.height)
        filter.scaleFactor = Float(longestEdge > 0 ? min(1, maximumDimension / longestEdge) : 1)
        guard let outputImage = filter.outputImage else { return nil }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let context = CIContext(options: [.cacheIntermediates: false])
        guard let imageData = context.pngRepresentation(
            of: outputImage,
            format: .RGBA8,
            colorSpace: colorSpace,
            options: [:]
        ) else { return nil }
        return SensorRAWReviewRender(
            imageData: imageData,
            nativeWidth: Int(nativeSize.width.rounded()),
            nativeHeight: Int(nativeSize.height.rounded())
        )
    }
}

enum CameraLUTRenderer {
    static func apply(
        _ item: CameraLUTItem,
        intensity: Double,
        to imageData: Data,
        codec: CapturePhotoCodec,
        qualityContext: CameraProcessingQualityContext? = nil
    ) throws -> Data {
        try applyWithReadback(
            item,
            intensity: intensity,
            to: imageData,
            codec: codec,
            qualityContext: qualityContext
        ).data
    }

    static func applyWithReadback(
        _ item: CameraLUTItem,
        intensity: Double,
        to imageData: Data,
        codec: CapturePhotoCodec,
        qualityContext: CameraProcessingQualityContext? = nil
    ) throws -> CameraLUTProcessingResult {
        guard item.cube.descriptor.dimension == .threeD else {
            throw CaptureError.unsupported("1D LUT은 사진 저장 처리에 아직 사용할 수 없습니다.")
        }
        let resolvedQuality: CameraResolvedQualityContext? = qualityContext.flatMap { context in
            guard let source = CIImage(
                data: imageData,
                options: [.applyOrientationProperty: true]
            ) else { return nil }
            return CameraQualityProcessingBridge.resolve(source: source, context: context)
        }
        let processed: CameraEncodedImageProcessingResult
        switch codec {
        case .jpeg:
            processed = try CameraEncodedImageProcessor().process(
                originalData: imageData,
                lut: item.cube,
                intensity: intensity,
                outputFormat: .jpeg,
                colorContract: .displayP3SDR,
                noiseProfile: resolvedQuality?.noiseProfile,
                qualityPlan: resolvedQuality?.qualityPlan,
                thermal: resolvedQuality?.thermal ?? .nominal,
                motionScore: resolvedQuality?.motionScore,
                frameWindow: resolvedQuality?.frameWindow ?? [],
                ghostConfidence: resolvedQuality?.ghostConfidence ?? 1,
                occlusionConfidence: resolvedQuality?.occlusionConfidence ?? 1
            )
        case .heif:
            processed = try CameraEncodedImageProcessor().process(
                originalData: imageData,
                lut: item.cube,
                intensity: intensity,
                outputFormat: .heif,
                colorContract: .displayP3SDR,
                noiseProfile: resolvedQuality?.noiseProfile,
                qualityPlan: resolvedQuality?.qualityPlan,
                thermal: resolvedQuality?.thermal ?? .nominal,
                motionScore: resolvedQuality?.motionScore,
                frameWindow: resolvedQuality?.frameWindow ?? [],
                ghostConfidence: resolvedQuality?.ghostConfidence ?? 1,
                occlusionConfidence: resolvedQuality?.occlusionConfidence ?? 1
            )
        case .raw:
            throw CaptureError.unsupported("RAW 원본에는 LUT를 직접 합성하지 않습니다.")
        }
        return CameraLUTProcessingResult(
            data: processed.data,
            qualityDecision: resolvedQuality.map {
                CameraQualityProcessingBridge.correctedDecision(processed.qualityDecision, for: $0)
            } ?? processed.qualityDecision
        )
    }

    static func filteredImage(
        _ source: CIImage,
        item: CameraLUTItem,
        intensity: Double,
        colorContract: CameraImageColorContract,
        preparedCubeData: CameraPreparedLUTCube? = nil,
        qualityContext: CameraProcessingQualityContext? = nil
    ) -> CIImage? {
        if let qualityContext,
           let resolvedQuality = CameraQualityProcessingBridge.resolve(
               source: source,
               context: qualityContext
           ) {
            guard let rendered = try? CameraQualityRenderer.shared.process(
                source,
                options: CameraQualityRenderOptions(),
                lut: item.cube,
                lutIntensity: intensity,
                preparedCube: preparedCubeData,
                colorContract: colorContract,
                noiseProfile: resolvedQuality.noiseProfile,
                qualityPlan: resolvedQuality.qualityPlan,
                thermal: resolvedQuality.thermal,
                motionScore: resolvedQuality.motionScore,
                frameWindow: resolvedQuality.frameWindow,
                ghostConfidence: resolvedQuality.ghostConfidence,
                occlusionConfidence: resolvedQuality.occlusionConfidence
            ) else { return nil }
            return rendered.image
        }
        return try? SharedCameraLUTRenderer.shared.filteredImage(
            source,
            lut: item.cube,
            intensity: intensity,
            colorContract: colorContract,
            preparedCube: preparedCubeData
        )
    }

    static func filteredImage(
        _ source: CIImage,
        item: CameraLUTItem,
        intensity: Double,
        colorSpace: CGColorSpace? = nil,
        preparedCubeData: CameraPreparedLUTCube? = nil,
        qualityContext: CameraProcessingQualityContext? = nil
    ) -> CIImage? {
        let descriptor = colorDescriptor(for: colorSpace)
        let contract = CameraImageColorContract(
            input: descriptor,
            working: descriptor,
            output: descriptor
        )
        return filteredImage(
            source,
            item: item,
            intensity: intensity,
            colorContract: contract,
            preparedCubeData: preparedCubeData,
            qualityContext: qualityContext
        )
    }

    static func prepareCubeData(for item: CameraLUTItem) -> CameraPreparedLUTCube? {
        try? SharedCameraLUTRenderer.shared.prepare(item.cube)
    }

    private static func colorDescriptor(
        for colorSpace: CGColorSpace?
    ) -> CameraColorDescriptor {
        guard let name = colorSpace?.name else { return .displayP3SDR8Full }
        if name == CGColorSpace.sRGB || name == CGColorSpace.extendedSRGB {
            return .sRGBSDR8Full
        }
        if name == CGColorSpace.itur_709 {
            return .rec709SDR8Video
        }
        if name == CGColorSpace.itur_2100_HLG {
            return .rec2020HLG10Video
        }
        if name == CGColorSpace.itur_2100_PQ {
            return .rec2020HDR10Video
        }
        if name == CGColorSpace.displayP3_HLG {
            return .displayP3HLG10Video
        }
        if name == CGColorSpace.displayP3_PQ {
            return .displayP3HDR10Video
        }
        return .displayP3SDR8Full
    }
}

/// AVFoundation/Core Image adapters for the package-owned display-color policy.
extension CameraPreviewDisplayColorPlan {
    static func resolve(
        profile: CameraVideoColorProfile,
        usesVideoColorProfile: Bool,
        supportsExtendedDynamicRangeContent: Bool
    ) -> Self {
        resolve(
            sourceColorContract: profile.colorContract,
            usesVideoColorProfile: usesVideoColorProfile,
            supportsExtendedDynamicRangeContent: supportsExtendedDynamicRangeContent
        )
    }

    static func previewImage(
        from pixelBuffer: CVPixelBuffer,
        profile: CameraVideoColorProfile,
        toneMapHDRInput: Bool
    ) -> CIImage {
        previewImage(
            from: pixelBuffer,
            sourceColorSpace: CameraVideoColorProfile.sourceColorSpace(
                for: pixelBuffer,
                profile: profile
            ),
            toneMapHDRInput: toneMapHDRInput
        )
    }

    /// Same conversion as `previewImage(from:profile:toneMapHDRInput:)` for
    /// callers that already resolved the source colour space. Reading it needs
    /// three `CVBufferCopyAttachment` calls, and the answer only changes with
    /// the delivered format, so the live preview resolves it once per format
    /// instead of once per frame.
    static func previewImage(
        from pixelBuffer: CVPixelBuffer,
        sourceColorSpace: CGColorSpace?,
        toneMapHDRInput: Bool
    ) -> CIImage {
        var options: [CIImageOption: Any] = [.toneMapHDRtoSDR: toneMapHDRInput]
        if let sourceColorSpace {
            options[.colorSpace] = sourceColorSpace
        }
        return CIImage(cvPixelBuffer: pixelBuffer, options: options)
    }

    static func renderColorSpace(
        for plan: Self,
        displayColorSpace: CGColorSpace,
        hdrColorSpace: CGColorSpace
    ) -> CGColorSpace {
        guard plan.usesExtendedDynamicRangeContent else { return displayColorSpace }
        return (try? SharedCameraLUTRenderer.shared.colorSpace(for: plan.colorContract.output)) ?? hdrColorSpace
    }
}

struct CameraVideoColorProfile: Equatable, Sendable {
    let colorContract: CameraImageColorContract
    let colorPrimaries: String
    let transferFunction: String
    let yCbCrMatrix: String

    var sdrPreviewColorContract: CameraImageColorContract {
        CameraPreviewDisplayColorPlan.sdrPreviewColorContract(for: colorContract)
    }

    static func sourceColorSpace(
        for pixelBuffer: CVPixelBuffer,
        profile: CameraVideoColorProfile? = nil
    ) -> CGColorSpace? {
        let profile = profile ?? read(from: pixelBuffer)
        let hasExplicitVideoProfile = (CVBufferCopyAttachment(
            pixelBuffer,
            kCVImageBufferColorPrimariesKey,
            nil
        ) as? String) != nil || (CVBufferCopyAttachment(
            pixelBuffer,
            kCVImageBufferTransferFunctionKey,
            nil
        ) as? String) != nil || (CVBufferCopyAttachment(
            pixelBuffer,
            kCVImageBufferYCbCrMatrixKey,
            nil
        ) as? String) != nil

        if hasExplicitVideoProfile {
            return try? SharedCameraLUTRenderer.shared.colorSpace(for: profile.colorContract.input)
        }

        // Untagged preview buffers (the plain videoDataOutput path) must not be
        // interpreted as Rec.709: the capture device is pinned to P3_D65, so a
        // 709 default rotates the wide-gamut chroma into a narrower space and
        // renders washed-out / grey (COLGRY9231). Fall back to Display P3 when
        // the buffer exposes no color space of its own.
        return CVImageBufferGetColorSpace(pixelBuffer)?.takeUnretainedValue()
            ?? CGColorSpace(name: CGColorSpace.displayP3)
            ?? (try? SharedCameraLUTRenderer.shared.colorSpace(for: profile.colorContract.input))
    }

    static func read(from pixelBuffer: CVPixelBuffer) -> CameraVideoColorProfile {
        resolve(
            colorPrimaries: CVBufferCopyAttachment(pixelBuffer, kCVImageBufferColorPrimariesKey, nil) as? String,
            transferFunction: CVBufferCopyAttachment(pixelBuffer, kCVImageBufferTransferFunctionKey, nil) as? String,
            yCbCrMatrix: CVBufferCopyAttachment(pixelBuffer, kCVImageBufferYCbCrMatrixKey, nil) as? String,
            range: colorRange(for: CVPixelBufferGetPixelFormatType(pixelBuffer))
        )
    }

    static func resolve(
        colorPrimaries: String?,
        transferFunction: String?,
        yCbCrMatrix: String?,
        range: CameraColorRange = .video
    ) -> CameraVideoColorProfile {
        let primaries = colorPrimaries ?? AVVideoColorPrimaries_ITU_R_709_2
        let transfer = transferFunction ?? AVVideoTransferFunction_ITU_R_709_2
        let matrix = yCbCrMatrix ?? AVVideoYCbCrMatrix_ITU_R_709_2
        let gamut: CameraColorGamut
        if primaries == AVVideoColorPrimaries_P3_D65 {
            gamut = .displayP3
        } else if primaries == AVVideoColorPrimaries_ITU_R_2020 {
            gamut = .rec2020
        } else {
            gamut = .rec709
        }
        let transferValue: CameraTransferFunction
        if transfer == AVVideoTransferFunction_ITU_R_2100_HLG {
            transferValue = .hlg
        } else if transfer == AVVideoTransferFunction_SMPTE_ST_2084_PQ {
            transferValue = .pq
        } else if transfer == AVVideoTransferFunction_Linear {
            transferValue = .linear
        } else {
            transferValue = .rec709
        }
        let colorContract = CameraVideoColorProfilePolicy.resolve(
            gamut: gamut,
            transferFunction: transferValue,
            range: range
        )
        return CameraVideoColorProfile(
            colorContract: colorContract,
            colorPrimaries: primaries,
            transferFunction: transfer,
            yCbCrMatrix: matrix
        )
    }

    static func colorRange(for pixelFormatType: OSType) -> CameraColorRange {
        switch pixelFormatType {
        case kCVPixelFormatType_32ARGB,
             kCVPixelFormatType_32BGRA,
             kCVPixelFormatType_32ABGR,
             kCVPixelFormatType_32RGBA,
             kCVPixelFormatType_420YpCbCr8PlanarFullRange,
             kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
             kCVPixelFormatType_422YpCbCr8BiPlanarFullRange,
             kCVPixelFormatType_444YpCbCr8BiPlanarFullRange:
            return .full
        default:
            return .video
        }
    }

    static func read(from description: CMFormatDescription?) -> CameraVideoColorProfile {
        guard let description else {
            return resolve(colorPrimaries: nil, transferFunction: nil, yCbCrMatrix: nil)
        }
        let extensions = CMFormatDescriptionGetExtensions(description) as NSDictionary? ?? [:]
        return resolve(
            colorPrimaries: extensions[kCMFormatDescriptionExtension_ColorPrimaries] as? String,
            transferFunction: extensions[kCMFormatDescriptionExtension_TransferFunction] as? String,
            yCbCrMatrix: extensions[kCMFormatDescriptionExtension_YCbCrMatrix] as? String,
            range: (extensions[kCMFormatDescriptionExtension_FullRangeVideo] as? NSNumber)?.boolValue == true
                ? .full
                : .video
        )
    }
}

struct RideHUDVideoLayout: Codable, Equatable, Sendable {
    let normalizedX: Double
    let normalizedY: Double
    let scale: Double
    let opacity: Double
    var dashboardLayout: RideHUDExportLayout? = nil

    static func current(defaults: UserDefaults = .standard) -> RideHUDVideoLayout {
        RideHUDVideoLayout(
            normalizedX: (defaults.object(forKey: "camera.rideHUD.normalizedX") as? NSNumber)?.doubleValue ?? 0.70,
            normalizedY: (defaults.object(forKey: "camera.rideHUD.normalizedY") as? NSNumber)?.doubleValue ?? 0.40,
            scale: min(
                max((defaults.object(forKey: "camera.rideHUD.scale") as? NSNumber)?.doubleValue ?? 1, 0.75),
                1.45
            ),
            opacity: min(
                max((defaults.object(forKey: "camera.rideHUD.opacity") as? NSNumber)?.doubleValue ?? 1, 0.35),
                1
            ),
            dashboardLayout: RideHUDLayoutSnapshot.load(defaults: defaults).exportLayout(
                style: .dashboard,
                opacity: (defaults.object(forKey: "camera.rideHUD.opacity") as? NSNumber)?.doubleValue ?? 1
            )
        )
    }
}

struct RideHUDVideoResult: Equatable, Sendable {
    let sourceURL: URL
    let fileURL: URL
    let style: RideHUDStyle
    let telemetrySampleCount: Int
}

private final class RideHUDOverlayCache: @unchecked Sendable {
    private let images = NSCache<NSString, CIImage>()

    init(countLimit: Int) {
        images.countLimit = countLimit
    }

    func image(for key: NSString, make: () -> CIImage) -> CIImage {
        if let image = images.object(forKey: key) { return image }
        let image = make()
        images.setObject(image, forKey: key)
        return image
    }
}

/// PIPBG1003A: Immutable HUD inputs shared with the fused PiP video compositor.
/// It evaluates telemetry and uses the same 5 Hz overlay cache as the standalone
/// HUD export, so the fused path keeps the existing HUD drawing and map contract.
struct RideHUDVideoCompositingContext: Sendable {
    let style: RideHUDStyle
    let measurementSystem: RideMeasurementSystem
    let timeline: RideTelemetryTimeline
    let commonStartSeconds: Double
    let layout: RideHUDVideoLayout
    let mapSnapshots: RideHUDMapSnapshotProvider.Snapshots?
    private let overlayCache: RideHUDOverlayCache

    init(
        style: RideHUDStyle,
        measurementSystem: RideMeasurementSystem,
        timeline: RideTelemetryTimeline,
        commonStartSeconds: Double,
        layout: RideHUDVideoLayout,
        mapSnapshots: RideHUDMapSnapshotProvider.Snapshots? = nil
    ) {
        self.style = style
        self.measurementSystem = measurementSystem
        self.timeline = timeline
        self.commonStartSeconds = commonStartSeconds
        self.layout = layout
        self.mapSnapshots = mapSnapshots
        overlayCache = RideHUDOverlayCache(countLimit: 24)
    }

    func overlay(atMediaSeconds mediaSeconds: Double, sourceExtent: CGRect) -> CIImage? {
        guard let timestamp = timeline.presentationTimestamp(
            atMediaSeconds: mediaSeconds,
            commonStartSeconds: commonStartSeconds
        ) else { return nil }
        let state = timeline.state(atMediaSeconds: mediaSeconds, commonStartSeconds: commonStartSeconds)
        // GPSHUD1004: invalidate immediately at GPS loss/recovery, even inside
        // the same text-cache bucket; never show a cached map during an outage.
        let cacheKey = "\(style.rawValue)-\(Int((mediaSeconds * 5).rounded(.down)))-\(state != nil)" as NSString
        return overlayCache.image(for: cacheKey) {
            RideHUDVideoProcessor.makeOverlayFrame(
                style: style,
                state: state,
                timestamp: timestamp,
                measurementSystem: measurementSystem,
                sourceExtent: sourceExtent,
                layout: layout,
                mapImage: state == nil ? nil : mapSnapshots?.value(
                    atHostSeconds: commonStartSeconds + mediaSeconds
                )
            )
        }
    }

    func rebased(by seconds: Double) -> Self {
        Self(
            style: style,
            measurementSystem: measurementSystem,
            timeline: timeline,
            commonStartSeconds: commonStartSeconds + seconds,
            layout: layout,
            mapSnapshots: mapSnapshots
        )
    }
}

actor RideHUDVideoProcessor {
    private let context: CIContext

    static func mapSnapshotSize(sourceURL: URL, layout: RideHUDVideoLayout) async throws -> CGSize? {
        guard let dashboard = layout.dashboardLayout else { return nil }
        guard let track = try await AVURLAsset(url: sourceURL).loadTracks(withMediaType: .video).first else {
            throw CaptureError.captureFailed("HUD 합성용 영상 트랙을 찾을 수 없습니다.")
        }
        let naturalSize = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let bounds = CGRect(origin: .zero, size: naturalSize).applying(transform)
        // GPSHUD1004: higher text raster density must not enlarge the durable
        // map PNGs or consume the existing map-cache budget sooner.
        let canvasSize = CGSize(width: 540, height: 540 * abs(bounds.height) / max(abs(bounds.width), 1))
        return RideHUDDashboardLayoutMetrics.frame(for: .map, layout: dashboard, in: canvasSize).size
    }

    init(usesSoftwareRenderer: Bool = false) {
        context = CIContext(options: [.cacheIntermediates: false, .useSoftwareRenderer: usesSoftwareRenderer])
    }

    nonisolated static func makeOverlayFrame(
        style: RideHUDStyle,
        state: RideTelemetryState?,
        timestamp: Date? = nil,
        measurementSystem: RideMeasurementSystem,
        sourceExtent: CGRect,
        layout: RideHUDVideoLayout,
        mapImage: CGImage?
    ) -> CIImage {
        guard let timestamp = timestamp ?? state?.timestamp else { return .empty() }
        return makeOverlay(
            style: style,
            state: state,
            timestamp: timestamp,
            measurementSystem: measurementSystem,
            sourceExtent: sourceExtent,
            layout: layout,
            mapImage: mapImage
        )
    }

    func process(
        sourceURL: URL,
        style: RideHUDStyle,
        measurementSystem: RideMeasurementSystem,
        timeline: RideTelemetryTimeline,
        commonStartSeconds: Double,
        layout: RideHUDVideoLayout,
        mapSnapshots: RideHUDMapSnapshotProvider.Snapshots? = nil,
        metadataSnapshot: CaptureMetadataSnapshot? = nil
    ) async throws -> RideHUDVideoResult {
        guard timeline.hasPresentation else {
            throw CaptureError.captureFailed("HUD 텔레메트리 샘플이 없습니다.")
        }
        let asset = AVURLAsset(url: sourceURL)
        guard try await asset.loadTracks(withMediaType: .video).first != nil else {
            throw CaptureError.captureFailed("HUD 합성용 영상 트랙을 찾을 수 없습니다.")
        }
        let duration = try await asset.load(.duration)
        guard duration.isNumeric, duration.seconds > 0 else {
            throw CaptureError.captureFailed("HUD 합성용 영상 길이가 유효하지 않습니다.")
        }
        if style == .dashboard, layout.dashboardLayout != nil,
           !timeline.samples.isEmpty, mapSnapshots == nil {
            throw CaptureError.captureFailed("HUD 지도 준비가 필요합니다. 앱을 열어 처리를 재개해 주세요.")
        }
        let sourceAudio = try await asset.loadTracks(withMediaType: .audio).first
        let renderContext = context
        let hudContext = RideHUDVideoCompositingContext(style: style, measurementSystem: measurementSystem,
            timeline: timeline, commonStartSeconds: commonStartSeconds, layout: layout, mapSnapshots: mapSnapshots)
        let videoComposition = try await AVMutableVideoComposition(applyingFiltersTo: asset) { request in
            let source = request.sourceImage.clampedToExtent()
            let mediaSeconds = max(0, request.compositionTime.seconds)
            guard let overlay = hudContext.overlay(atMediaSeconds: mediaSeconds,
                                                   sourceExtent: request.sourceImage.extent) else {
                return AVCIImageFilteringResult(
                    resultImage: source.cropped(to: request.sourceImage.extent),
                    ciContext: renderContext
                )
            }
            let result = overlay.composited(over: source).cropped(to: request.sourceImage.extent)
            return AVCIImageFilteringResult(resultImage: result, ciContext: renderContext)
        }

        let outputURL = try outputDirectory().appendingPathComponent(
            "RideHUD-\(style.rawValue)-\(UUID().uuidString).mov"
        )
        guard let exporter = AVAssetExportSession(
            asset: asset,
            presetName: AVAssetExportPresetHEVCHighestQuality
        ) else {
            throw CaptureError.captureFailed("HUD 합성 영상 인코더를 만들 수 없습니다.")
        }
        exporter.videoComposition = videoComposition
        exporter.metadata = metadataSnapshot?.addingMediaFields([
            "rideHUDStyle": style.rawValue,
            "rideHUDTelemetrySampleCount": String(timeline.samples.count),
            "rideHUDCommonStartSeconds": String(commonStartSeconds),
            "rideHUDUnits": measurementSystem.rawValue,
            "guideComposited": "false"
        ]).quickTimeMetadataItems ?? []
        do {
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                try await exporter.export(to: outputURL, as: .mov)
                try Task.checkCancellation()
            } onCancel: {
                exporter.cancelExport()
            }
            if mapSnapshots?.hasReadbackFailure == true {
                throw CaptureError.captureFailed(mapSnapshots?.readbackFailure?.localizedDescription ?? "Ride HUD map cache readback failed")
            }
            try await Self.validate(
                outputURL,
                expectedDuration: duration.seconds,
                expectsAudio: sourceAudio != nil
            )
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
        return RideHUDVideoResult(
            sourceURL: sourceURL,
            fileURL: outputURL,
            style: style,
            telemetrySampleCount: timeline.samples.count
        )
    }

    private func outputDirectory() throws -> URL {
        let directory = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("ShotGuide/RideHUD", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func makeOverlay(
        style: RideHUDStyle,
        state: RideTelemetryState?,
        timestamp: Date,
        measurementSystem: RideMeasurementSystem,
        sourceExtent: CGRect,
        layout: RideHUDVideoLayout,
        mapImage: CGImage?
    ) -> CIImage {
        var baseSize = style == .speedometer
            ? CGSize(width: 320, height: 240)
            : CGSize(width: 540, height: 960)
        if style == .dashboard, layout.dashboardLayout != nil {
            baseSize = HUDRasterSize.dashboard(for: sourceExtent.size)
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: baseSize, format: format).image { renderer in
            switch style {
            case .speedometer:
                drawSpeedometer(
                    in: renderer.cgContext,
                    size: baseSize,
                    state: state,
                    measurementSystem: measurementSystem,
                    opacity: layout.opacity
                )
            case .dashboard:
                if let dashboard = layout.dashboardLayout {
                    RideHUDDashboardRenderer.draw(
                        in: renderer.cgContext, canvasSize: baseSize,
                        state: state, measurementSystem: measurementSystem,
                        layout: dashboard, accelerationG: state?.accelerationG,
                        mapImage: state == nil ? nil : mapImage, timestamp: timestamp
                    )
                } else {
                    drawDashboard(
                        in: renderer.cgContext, size: baseSize,
                        state: state, timestamp: timestamp, measurementSystem: measurementSystem,
                        opacity: layout.opacity
                    )
                }
            }
        }
        guard let cgImage = image.cgImage else { return .empty() }
        var overlay = CIImage(cgImage: cgImage)
        let baseWidthRatio = style == .speedometer ? 0.34 : 1
        let targetWidth = sourceExtent.width * baseWidthRatio
            * (style == .dashboard && layout.dashboardLayout != nil ? 1 : layout.scale)
        let scale = targetWidth / max(baseSize.width, 1)
        overlay = overlay.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let renderedSize = CGSize(width: baseSize.width * scale, height: baseSize.height * scale)
        if style == .dashboard {
            let originX = sourceExtent.midX - renderedSize.width / 2
            let originY = sourceExtent.midY - renderedSize.height / 2
            return overlay.transformed(
                by: CGAffineTransform(translationX: originX, y: originY)
            )
        }
        let centerX = sourceExtent.minX + sourceExtent.width * layout.normalizedX
        let centerYFromTop = sourceExtent.height * layout.normalizedY
        let originX = min(
            max(centerX - renderedSize.width / 2, sourceExtent.minX),
            sourceExtent.maxX - renderedSize.width
        )
        let originY = min(
            max(sourceExtent.maxY - centerYFromTop - renderedSize.height / 2, sourceExtent.minY),
            sourceExtent.maxY - renderedSize.height
        )
        return overlay.transformed(by: CGAffineTransform(translationX: originX, y: originY))
    }

    private static func drawSpeedometer(
        in context: CGContext,
        size: CGSize,
        state: RideTelemetryState?,
        measurementSystem: RideMeasurementSystem,
        opacity: Double
    ) {
        let center = CGPoint(x: size.width * 0.46, y: size.height * 0.48)
        let radius = min(size.width, size.height) * 0.36
        context.setFillColor(UIColor.black.withAlphaComponent(0.58 * opacity).cgColor)
        context.fillEllipse(in: CGRect(
            x: center.x - radius - 20,
            y: center.y - radius - 20,
            width: radius * 2 + 40,
            height: radius * 2 + 40
        ))
        context.setLineCap(.round)
        context.setStrokeColor(UIColor.white.withAlphaComponent(0.96 * opacity).cgColor)
        context.setLineWidth(8)
        context.addArc(
            center: center,
            radius: radius,
            startAngle: 0.72 * .pi,
            endAngle: 2.28 * .pi,
            clockwise: false
        )
        context.strokePath()
        for index in 0...16 {
            let angle = 0.72 * Double.pi + (1.56 * Double.pi * Double(index) / 16)
            let inner = radius - (index.isMultiple(of: 4) ? 18 : 11)
            context.move(to: CGPoint(
                x: center.x + cos(angle) * inner,
                y: center.y + sin(angle) * inner
            ))
            context.addLine(to: CGPoint(
                x: center.x + cos(angle) * radius,
                y: center.y + sin(angle) * radius
            ))
        }
        context.setLineWidth(3)
        context.strokePath()

        let speed = state?.speedMetersPerSecond.map(measurementSystem.speed(fromMetersPerSecond:))
        let value = speed.map { String(format: $0 >= 100 ? "%.0f" : "%.1f", $0) } ?? "--"
        drawText(
            value,
            in: CGRect(x: 48, y: 76, width: 210, height: 74),
            font: .monospacedDigitSystemFont(ofSize: 58, weight: .bold),
            color: UIColor(red: 0.05, green: 0.93, blue: 0.94, alpha: opacity),
            alignment: .center
        )
        drawText(
            measurementSystem.speedUnit.uppercased(),
            in: CGRect(x: 100, y: 145, width: 106, height: 28),
            font: .monospacedSystemFont(ofSize: 17, weight: .semibold),
            color: UIColor.white.withAlphaComponent(0.9 * opacity),
            alignment: .center
        )
    }

    private static func drawDashboard(
        in context: CGContext,
        size: CGSize,
        state: RideTelemetryState?,
        timestamp: Date,
        measurementSystem: RideMeasurementSystem,
        opacity: Double
    ) {
        let speed = state?.speedMetersPerSecond.map(measurementSystem.speed(fromMetersPerSecond:))
        let altitude = state?.altitudeMeters.map(measurementSystem.altitude(fromMeters:))
        let distance = state.map { measurementSystem.distance(fromMeters: $0.distanceMeters) }
        let pace = state.flatMap(measurementSystem.paceSecondsPerUnit(for:))
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy/MM/dd\nHH:mm:ss"
        drawText(
            dateFormatter.string(from: timestamp),
            in: CGRect(x: 24, y: 70, width: 210, height: 74),
            font: .italicSystemFont(ofSize: 24),
            color: UIColor.white.withAlphaComponent(opacity),
            alignment: .left
        )
        drawMetric("고도", value: altitude.map { String(format: "%.0f", $0) } ?? "--", unit: measurementSystem.altitudeUnit, frame: CGRect(x: 24, y: 195, width: 190, height: 100), opacity: opacity)
        drawMetric("경사도", value: state?.gradePercent.map { String(format: "%.0f", $0) } ?? "--", unit: "%", frame: CGRect(x: 24, y: 330, width: 190, height: 100), opacity: opacity)
        drawMetric("총 거리", value: distance.map { String(format: "%.2f", $0) } ?? "--", unit: measurementSystem.distanceUnit, frame: CGRect(x: 24, y: 465, width: 220, height: 100), opacity: opacity)
        drawMetric("속도", value: speed.map { String(format: "%.1f", $0) } ?? "--", unit: measurementSystem.speedUnit, frame: CGRect(x: 320, y: 160, width: 196, height: 100), opacity: opacity, alignment: .right)
        drawMetric("페이스", value: pace.map(formatPace) ?? "--", unit: "/\(measurementSystem.distanceUnit)", frame: CGRect(x: 310, y: 305, width: 206, height: 100), opacity: opacity, alignment: .right)
    }

    private static func drawMetric(
        _ title: String,
        value: String,
        unit: String,
        frame: CGRect,
        opacity: Double,
        alignment: NSTextAlignment = .left
    ) {
        let accent = UIColor(red: 0.04, green: 0.90, blue: 0.92, alpha: opacity)
        let lineY = alignment == .left ? frame.minY : frame.minY
        let lineX = alignment == .left ? frame.minX : frame.maxX - 58
        let context = UIGraphicsGetCurrentContext()
        context?.setFillColor(accent.cgColor)
        context?.fill(CGRect(x: lineX, y: lineY, width: 58, height: 2))
        drawText(title, in: frame.offsetBy(dx: 0, dy: 10), font: .systemFont(ofSize: 19, weight: .medium), color: UIColor.white.withAlphaComponent(0.82 * opacity), alignment: alignment)
        drawText(value, in: frame.offsetBy(dx: 0, dy: 35), font: .italicSystemFont(ofSize: 40), color: UIColor.white.withAlphaComponent(opacity), alignment: alignment)
        drawText(unit.uppercased(), in: frame.offsetBy(dx: 0, dy: 75), font: .systemFont(ofSize: 14, weight: .semibold), color: UIColor.white.withAlphaComponent(0.9 * opacity), alignment: alignment)
    }

    private static func drawText(
        _ text: String,
        in frame: CGRect,
        font: UIFont,
        color: UIColor,
        alignment: NSTextAlignment
    ) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byClipping
        (text as NSString).draw(
            in: frame,
            withAttributes: [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]
        )
    }

    private static func formatPace(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < Double(Int.max) else { return "--" }
        guard seconds.isFinite, seconds > 0 else { return "--" }
        let rounded = Int(seconds.rounded())
        return String(format: "%d'%02d\"", rounded / 60, rounded % 60)
    }

    private static func validate(
        _ url: URL,
        expectedDuration: Double,
        expectsAudio: Bool
    ) async throws {
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let duration = try await asset.load(.duration)
        guard videoTracks.count == 1,
              duration.isNumeric,
              abs(duration.seconds - expectedDuration) <= 0.35,
              !expectsAudio || audioTracks.count == 1 else {
            throw CaptureError.captureFailed("HUD 합성 영상 readback이 원본 트랙과 일치하지 않습니다.")
        }
    }
}

struct CameraLUTVideoResult: Sendable {
    let sourceURL: URL
    let derivativeURL: URL
    let lutIdentifier: String
    let intensity: Double
    let backgroundMaskSource: String
}

struct NormalizedPhotoDepthMap: Equatable, Sendable {
    let data: Data
    let nearDepthMeters: Float
    let farDepthMeters: Float
    let validPixelRatio: Double
}

enum PhotoDepthMapNormalizer {
    private struct NormalizedPixels {
        let data: Data
        let width: Int
        let height: Int
        let nearDepthMeters: Float
        let farDepthMeters: Float
        let validPixelRatio: Double
    }

    static func encode(_ pixelBuffer: CVPixelBuffer) -> NormalizedPhotoDepthMap? {
        guard let normalized = normalize(pixelBuffer),
              let provider = CGDataProvider(data: normalized.data as CFData),
              let image = CGImage(
                width: normalized.width,
                height: normalized.height,
                bitsPerComponent: 8,
                bitsPerPixel: 8,
                bytesPerRow: normalized.width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return NormalizedPhotoDepthMap(
            data: output as Data,
            nearDepthMeters: normalized.nearDepthMeters,
            farDepthMeters: normalized.farDepthMeters,
            validPixelRatio: normalized.validPixelRatio
        )
    }

    static func normalizedPixelBuffer(_ pixelBuffer: CVPixelBuffer) -> CVPixelBuffer? {
        guard let normalized = normalize(pixelBuffer) else { return nil }
        var output: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            normalized.width,
            normalized.height,
            kCVPixelFormatType_OneComponent8,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &output
        )
        guard status == kCVReturnSuccess, let output else { return nil }
        CVPixelBufferLockBaseAddress(output, [])
        defer { CVPixelBufferUnlockBaseAddress(output, []) }
        guard let destination = CVPixelBufferGetBaseAddress(output) else { return nil }
        let destinationBytesPerRow = CVPixelBufferGetBytesPerRow(output)
        normalized.data.withUnsafeBytes { bytes in
            guard let source = bytes.baseAddress else { return }
            for row in 0..<normalized.height {
                destination.advanced(by: row * destinationBytesPerRow).copyMemory(
                    from: source.advanced(by: row * normalized.width),
                    byteCount: normalized.width
                )
            }
        }
        return output
    }

    private static func normalize(_ pixelBuffer: CVPixelBuffer) -> NormalizedPixels? {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_DepthFloat32 else {
            return nil
        }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0 else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let rowStride = CVPixelBufferGetBytesPerRow(pixelBuffer) / MemoryLayout<Float>.stride
        let source = baseAddress.assumingMemoryBound(to: Float.self)
        let sampleStep = max(1, width * height / 65_536)
        var samples: [Float] = []
        samples.reserveCapacity(min(width * height, 65_536))
        var sampleIndex = 0
        for y in 0..<height {
            for x in 0..<width {
                let value = source[y * rowStride + x]
                if sampleIndex.isMultiple(of: sampleStep), value.isFinite, value > 0 {
                    samples.append(value)
                }
                sampleIndex += 1
            }
        }
        guard samples.count >= 2 else { return nil }
        samples.sort()
        let near = samples[Int(Double(samples.count - 1) * 0.05)]
        let far = samples[Int(Double(samples.count - 1) * 0.95)]
        guard far - near > max(0.001, near * 0.01) else { return nil }

        var validPixelCount = 0
        var pixels = Data(count: width * height)
        pixels.withUnsafeMutableBytes { bytes in
            guard let destination = bytes.bindMemory(to: UInt8.self).baseAddress else { return }
            for y in 0..<height {
                for x in 0..<width {
                    let value = source[y * rowStride + x]
                    guard value.isFinite, value > 0 else {
                        destination[y * width + x] = 0
                        continue
                    }
                    validPixelCount += 1
                    let normalized = min(max((value - near) / (far - near), 0), 1)
                    destination[y * width + x] = UInt8((normalized * 255).rounded())
                }
            }
        }
        let validPixelRatio = Double(validPixelCount) / Double(width * height)
        guard validPixelRatio >= 0.2 else { return nil }
        return NormalizedPixels(
            data: pixels,
            width: width,
            height: height,
            nearDepthMeters: near,
            farDepthMeters: far,
            validPixelRatio: validPixelRatio
        )
    }
}

/// APRALL2801: software depth-of-field. iPhone lens apertures are fixed, so
/// outside Cinematic the aperture control maps an f-number to a background blur
/// radius and blurs the background region using the existing person/background
/// mask. Cinematic keeps its hardware `simulatedAperture` path and never uses
/// this helper.
enum SoftwareApertureRenderer {
    /// Aperture range offered outside Cinematic.
    static let minimumFNumber: Double = 1.4
    static let maximumFNumber: Double = 16
    /// Maximum background blur radius in source pixels at the widest aperture.
    static let maximumBlurRadius: Double = 24

    /// Monotonic f-number → blur radius. Smaller f = more blur; f/16 ≈ 0.
    /// Uses the reciprocal of the f-number (proportional to entrance-pupil
    /// diameter) normalised so f/16 maps to 0 and f/1.4 to `maxRadius`.
    static func blurRadius(forFNumber fNumber: Double, maxRadius: Double = maximumBlurRadius) -> Double {
        guard fNumber.isFinite, fNumber > 0 else { return 0 }
        let clamped = min(max(fNumber, minimumFNumber), maximumFNumber)
        let widest = 1 / minimumFNumber
        let narrowest = 1 / maximumFNumber
        let normalized = (1 / clamped - narrowest) / (widest - narrowest)
        return min(max(normalized, 0), 1) * maxRadius
    }

    /// True when the requested aperture produces a visible blur.
    static func hasEffect(fNumber: Double) -> Bool {
        blurRadius(forFNumber: fNumber) > 0.5
    }

    /// Blur the background of `source` using `backgroundMask` (white = background)
    /// with a radius derived from `fNumber`. Returns `source` unchanged when the
    /// aperture is effectively off.
    static func blurredBackground(
        source: CIImage,
        backgroundMask: CIImage,
        fNumber: Double
    ) -> CIImage? {
        let radius = blurRadius(forFNumber: fNumber)
        guard radius > 0.5, !source.extent.isEmpty else { return source }
        let mask = backgroundMask.extent == source.extent
            ? backgroundMask
            : CameraMaskCompositor.normalizedMask(backgroundMask, to: source.extent)
        let blur = CIFilter(name: "CIMaskedVariableBlur")
        blur?.setValue(source.clampedToExtent(), forKey: kCIInputImageKey)
        blur?.setValue(mask, forKey: "inputMask")
        blur?.setValue(min(max(radius, 0), maximumBlurRadius), forKey: kCIInputRadiusKey)
        return blur?.outputImage?.cropped(to: source.extent)
    }
}

enum CinematicBackgroundLUTRenderer {
    private static let hardwareRenderContext = CIContext(options: [.cacheIntermediates: false])
    private static let softwareRenderContext = CIContext(options: [
        .cacheIntermediates: false,
        .useSoftwareRenderer: true
    ])

    private static func renderContext(usesSoftwareRenderer: Bool) -> CIContext {
        usesSoftwareRenderer ? softwareRenderContext : hardwareRenderContext
    }
    static func apply(
        _ item: CameraLUTItem,
        intensity: Double,
        to imageData: Data,
        depthData: Data?,
        depthIsDisparity: Bool,
        portraitEffectsMatte: Data?,
        codec: CapturePhotoCodec,
        qualityContext: CameraProcessingQualityContext? = nil,
        usesSoftwareRenderer: Bool = false,
        regionalLUT: RegionLUTSnapshot? = nil
    ) throws -> (data: Data, maskSource: String) {
        guard codec != .raw,
              let source = orientedSourceImage(from: imageData) else {
            throw CaptureError.captureFailed("배경 LUT 사진을 열 수 없습니다.")
        }
        if let regionalLUT {
            guard regionalLUT.hasEffect else {
                return (
                    data: try encodedData(
                        source,
                        codec: codec,
                        sourceData: imageData,
                        usesSoftwareRenderer: usesSoftwareRenderer
                    ),
                    maskSource: "identity"
                )
            }
            guard let resolvedMask = backgroundMask(
                for: source,
                depthData: depthData,
                depthIsDisparity: depthIsDisparity,
                portraitEffectsMatte: portraitEffectsMatte,
                usesSoftwareRenderer: usesSoftwareRenderer
            ) else {
                throw CaptureError.captureFailed("영역 LUT 심도 마스크를 만들 수 없습니다.")
            }
            let personMask = CameraMaskCompositor.normalizedMask(resolvedMask.mask, to: source.extent)
                .applyingFilter("CIColorInvert")
            guard let blended = CameraRegionalLUTRenderer.render(
                source: source,
                snapshot: regionalLUT,
                personMask: personMask,
                colorContract: .displayP3SDR
            ) else {
                throw CaptureError.captureFailed("영역 LUT를 적용할 수 없습니다.")
            }
            return (
                data: try encodedData(
                    blended,
                    codec: codec,
                    sourceData: imageData,
                    usesSoftwareRenderer: usesSoftwareRenderer
                ),
                maskSource: resolvedMask.source
            )
        }
        guard let filtered = CameraLUTRenderer.filteredImage(
            source,
            item: item,
            intensity: intensity,
            colorContract: .displayP3SDR,
            qualityContext: qualityContext
        ) else {
            throw CaptureError.captureFailed("배경 LUT를 적용할 수 없습니다.")
        }

        guard let resolvedMask = backgroundMask(
            for: source,
            depthData: depthData,
            depthIsDisparity: depthIsDisparity,
            portraitEffectsMatte: portraitEffectsMatte,
            usesSoftwareRenderer: usesSoftwareRenderer
        ),
              let blended = CameraMaskCompositor.blendedImage(
                source: source,
                filtered: filtered,
                backgroundMask: resolvedMask.mask
              ) else {
            throw CaptureError.captureFailed("배경 심도 마스크를 만들 수 없습니다.")
        }

        let context = renderContext(usesSoftwareRenderer: usesSoftwareRenderer)
        guard let outputImage = context.createCGImage(blended, from: blended.extent) else {
            throw CaptureError.captureFailed("배경 LUT 사진을 렌더링할 수 없습니다.")
        }
        let output = NSMutableData()
        let type = codec == .heif ? UTType.heic : UTType.jpeg
        guard let destination = CGImageDestinationCreateWithData(
            output,
            type.identifier as CFString,
            1,
            nil
        ) else { throw CaptureError.captureFailed("배경 LUT 사진 인코더를 만들 수 없습니다.") }
        CGImageDestinationAddImage(destination, outputImage, [
            kCGImageDestinationLossyCompressionQuality: 0.95
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw CaptureError.captureFailed("배경 LUT 사진을 저장할 수 없습니다.")
        }
        return (output as Data, resolvedMask.source)
    }

    static func orientedSourceImage(from imageData: Data) -> CIImage? {
        CIImage(
            data: imageData,
            options: [.applyOrientationProperty: true]
        )
    }

    static func backgroundMask(
        for source: CIImage,
        depthData: Data?,
        depthIsDisparity: Bool,
        portraitEffectsMatte: Data?,
        usesSoftwareRenderer: Bool
    ) -> (mask: CIImage, source: String)? {
        let auxiliary = auxiliaryBackgroundMasks(for: source, depthData: depthData,
            depthIsDisparity: depthIsDisparity, portraitEffectsMatte: portraitEffectsMatte)
        return CameraMaskCompositor.selectBackgroundMask(
            depthMask: auxiliary.depth,
            portraitEffectsMatteMask: auxiliary.matte,
            visionMask: visionBackgroundMask(for: source,
                quality: CameraPersonMaskQualityPolicy.quality(for: .stillPhoto),
                usesCPUOnly: usesSoftwareRenderer)
        )
    }

    // PHAPQ01010: reject empty depth/matte maps and segment objects as well as people.
    static func softwareApertureBackgroundMask(
        for source: CIImage,
        depthData: Data?,
        depthIsDisparity: Bool,
        portraitEffectsMatte: Data?,
        usesSoftwareRenderer: Bool
    ) throws -> (mask: CIImage, source: String)? {
        let auxiliary = auxiliaryBackgroundMasks(for: source, depthData: depthData,
            depthIsDisparity: depthIsDisparity, portraitEffectsMatte: portraitEffectsMatte)
        if let depth = auxiliary.depth.flatMap(CameraSubjectMaskRenderer.validatedBackgroundMask) {
            return (depth, "avdepthdata")
        }
        if let matte = auxiliary.matte.flatMap(CameraSubjectMaskRenderer.validatedBackgroundMask) {
            return (matte, "portrait_effects_matte")
        }
        guard let mask = try CameraSubjectMaskRenderer.backgroundMask(
            for: source, usesCPUOnly: usesSoftwareRenderer
        ) else { return nil }
        return (mask, "vision_foreground_instances")
    }

    private static func auxiliaryBackgroundMasks(
        for source: CIImage,
        depthData: Data?,
        depthIsDisparity: Bool,
        portraitEffectsMatte: Data?
    ) -> (depth: CIImage?, matte: CIImage?) {
        let depthMask = depthData.flatMap { data -> CIImage? in
            guard let container = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(container, 0, nil) else { return nil }
            return CameraMaskCompositor.depthBackgroundMask(
                CIImage(cgImage: image),
                threshold: 0.5,
                isDisparity: depthIsDisparity,
                to: source.extent
            )
        }
        let portraitMask = portraitEffectsMatte.flatMap { data -> CIImage? in
            guard let container = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(container, 0, nil) else { return nil }
            return CameraMaskCompositor.normalizedMask(CIImage(cgImage: image), to: source.extent)
                .applyingFilter("CIColorInvert")
        }
        return (depthMask, portraitMask)
    }

    /// APRALL2801: apply the software depth-of-field blur to already-encoded
    /// photo data with a validated depth/matte or foreground-instance mask. Returns the input
    /// unchanged when the aperture produces no visible blur. Used for the Photo,
    /// Portrait and multiPhoto still save paths (never Cinematic).
    static func applySoftwareAperture(
        to imageData: Data,
        fNumber: Double,
        depthData: Data?,
        depthIsDisparity: Bool,
        portraitEffectsMatte: Data?,
        codec: CapturePhotoCodec,
        usesSoftwareRenderer: Bool = false
    ) throws -> (data: Data, maskSource: String) {
        guard codec != .raw, SoftwareApertureRenderer.hasEffect(fNumber: fNumber),
              let source = orientedSourceImage(from: imageData) else {
            return (imageData, "software_aperture_off")
        }
        guard let resolvedMask = try softwareApertureBackgroundMask(
            for: source,
            depthData: depthData,
            depthIsDisparity: depthIsDisparity,
            portraitEffectsMatte: portraitEffectsMatte,
            usesSoftwareRenderer: usesSoftwareRenderer
        ) else {
            // A subject-free scene is a terminal no-effect result, not an endless queue retry.
            return (imageData, "subject_unavailable")
        }
        guard let blurred = SoftwareApertureRenderer.blurredBackground(
            source: source,
            backgroundMask: resolvedMask.mask,
            fNumber: fNumber
        ) else {
            throw CaptureError.captureFailed("소프트웨어 조리개 배경 렌더링을 완료하지 못했습니다.")
        }
        return (
            data: try encodedData(
                blurred,
                codec: codec,
                sourceData: imageData,
                usesSoftwareRenderer: usesSoftwareRenderer
            ),
            maskSource: resolvedMask.source
        )
    }

    private static func encodedData(
        _ image: CIImage,
        codec: CapturePhotoCodec,
        sourceData: Data,
        usesSoftwareRenderer: Bool
    ) throws -> Data {
        let context = renderContext(usesSoftwareRenderer: usesSoftwareRenderer)
        guard let outputImage = context.createCGImage(image, from: image.extent) else {
            throw CaptureError.captureFailed("영역 LUT 사진을 렌더링할 수 없습니다.")
        }
        let output = NSMutableData()
        let type = codec == .heif ? UTType.heic : UTType.jpeg
        guard let destination = CGImageDestinationCreateWithData(
            output,
            type.identifier as CFString,
            1,
            nil
        ) else { throw CaptureError.captureFailed("영역 LUT 사진 인코더를 만들 수 없습니다.") }
        var properties: [CFString: Any] = [:]
        if let container = CGImageSourceCreateWithData(sourceData as CFData, nil),
           let sourceProperties = CGImageSourceCopyPropertiesAtIndex(container, 0, nil)
            as? [CFString: Any] {
            properties = sourceProperties
            properties[kCGImagePropertyOrientation] = 1
        }
        CGImageDestinationAddImage(destination, outputImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw CaptureError.captureFailed("영역 LUT 사진을 저장할 수 없습니다.")
        }
        return output as Data
    }

    static func visionBackgroundMask(
        for source: CIImage,
        quality: VNGeneratePersonSegmentationRequest.QualityLevel,
        usesCPUOnly: Bool = false,
        maximumDimension: CGFloat = 0
    ) -> CIImage? {
        do {
            return try CameraPersonMaskRenderer.backgroundMask(
                for: source,
                quality: quality,
                usesCPUOnly: usesCPUOnly,
                maximumDimension: maximumDimension
            )
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "cinematic_vision_mask_failed")
            return nil
        }
    }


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
            throw CaptureError.captureFailed("시네마틱 disparity reader를 구성할 수 없습니다.")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? CaptureError.captureFailed("시네마틱 disparity를 읽을 수 없습니다.")
        }
    }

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
        context = CIContext(options: [.cacheIntermediates: false, .useSoftwareRenderer: usesSoftwareRenderer])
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
            throw CaptureError.captureFailed("LUT 영상 트랙을 찾을 수 없습니다.")
        }
        let colorProfile = CameraVideoColorProfile.read(
            from: try await videoTrack.load(.formatDescriptions).first
        )
        _ = try await asset.load(.duration)
        let amount = min(max(intensity, 0), 1)
        let renderContext = context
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
        let blurFNumber = wantsSoftwareAperture ? apertureFNumber : nil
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
            guard let filtered = CameraLUTRenderer.filteredImage(
                source,
                item: item,
                intensity: amount,
                colorContract: colorProfile.colorContract,
                preparedCubeData: preparedFullCube
            ) else {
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
        guard let exporter = AVAssetExportSession(
            asset: asset,
            presetName: AVAssetExportPresetHEVCHighestQuality
        ) else { throw CaptureError.captureFailed("LUT 영상 인코더를 만들 수 없습니다.") }
        exporter.videoComposition = videoComposition
        exporter.metadata = metadataSnapshot?.addingMediaFields([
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
        ]).quickTimeMetadataItems ?? []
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
            throw CaptureError.captureFailed("LUT 영상 렌더링 또는 마스크를 확보하지 못해 영상을 저장하지 못했습니다.")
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
enum CameraProcessingStyle: String, CaseIterable, Codable, Hashable {
    case natural
    case warm
    case cool
    case highContrast
    case monochrome
}

enum CameraProcessingQuality: String, CaseIterable, Codable, Hashable {
    case economy
    case balanced
    case enhanced
    case maximum
}

/// Identifies the implementation that produced a result. The native cases
/// refer to a caller-provided AVFoundation result; this module never claims to
/// reproduce Apple's private ISP.
enum CameraProcessingPipeline: String, Codable, Hashable {
    case nativeSystem
    case shotGuideCoreImage
    case shotGuideBurst
    case nativeFallback
}

enum CameraProcessingFallbackReason: String, Codable, Hashable {
    case none
    case thermalPressure
    case memoryPressure
    case unsupportedFormat
    case motionOrGhosting
    case qualityFrameWindowMismatch
    case qualityConfidenceUnknown
    case qualitySnapshotMissing
    case processingFailure
}

struct CameraProcessingFrameWindow {
    let frames: [CIImage]
    let orientation: CGImagePropertyOrientation

    init(
        frames: [CIImage],
        orientation: CGImagePropertyOrientation = .up
    ) {
        self.frames = frames
        self.orientation = orientation
    }
}

struct CameraProcessingQualityContext {
    let noiseProfile: NoiseProfileSnapshot?
    let qualityPlan: QualityProcessingPlan?
    let thermal: ThermalState?
    let motionScore: Double?
    let frameWindow: CameraProcessingFrameWindow?
    let ghostConfidence: Double?
    let occlusionConfidence: Double?

    init(
        noiseProfile: NoiseProfileSnapshot? = nil,
        qualityPlan: QualityProcessingPlan? = nil,
        thermal: ThermalState? = nil,
        motionScore: Double? = nil,
        frameWindow: CameraProcessingFrameWindow? = nil,
        ghostConfidence: Double? = nil,
        occlusionConfidence: Double? = nil
    ) {
        self.noiseProfile = noiseProfile
        self.qualityPlan = qualityPlan
        self.thermal = thermal
        self.motionScore = motionScore
        self.frameWindow = frameWindow
        self.ghostConfidence = ghostConfidence
        self.occlusionConfidence = occlusionConfidence
    }

    var isExplicit: Bool {
        noiseProfile != nil || qualityPlan != nil
    }
}

/// Explicit opt-in controls for the on-device processing pipeline.
struct CameraProcessingOptions: Codable {
    var quality: CameraProcessingQuality = .balanced
    var automaticAdjustment = true
    var hdrLikeTone = true
    var lowLightRecovery = true
    var portraitDepth = true
    var style: CameraProcessingStyle = .natural
    var pipeline: CameraProcessingPipeline = .shotGuideCoreImage
    var fallbackReason: CameraProcessingFallbackReason = .none
    var noiseProfile: NoiseProfileSnapshot?
    var qualityPlan: QualityProcessingPlan?
    var thermal: ThermalState = .nominal
    var motionScore: Double?
    var ghostConfidence: Double?
    var occlusionConfidence: Double?

    init(
        quality: CameraProcessingQuality = .balanced,
        automaticAdjustment: Bool = true,
        hdrLikeTone: Bool = true,
        lowLightRecovery: Bool = true,
        portraitDepth: Bool = true,
        style: CameraProcessingStyle = .natural,
        pipeline: CameraProcessingPipeline = .shotGuideCoreImage,
        fallbackReason: CameraProcessingFallbackReason = .none,
        noiseProfile: NoiseProfileSnapshot? = nil,
        qualityPlan: QualityProcessingPlan? = nil,
        thermal: ThermalState = .nominal,
        motionScore: Double? = nil,
        ghostConfidence: Double? = nil,
        occlusionConfidence: Double? = nil
    ) {
        self.quality = quality
        self.automaticAdjustment = automaticAdjustment
        self.hdrLikeTone = hdrLikeTone
        self.lowLightRecovery = lowLightRecovery
        self.portraitDepth = portraitDepth
        self.style = style
        self.pipeline = pipeline
        self.fallbackReason = fallbackReason
        self.noiseProfile = noiseProfile
        self.qualityPlan = qualityPlan
        self.thermal = thermal
        self.motionScore = motionScore
        self.ghostConfidence = ghostConfidence
        self.occlusionConfidence = occlusionConfidence
    }

    /// Pins the automatic enhancements that are no longer user-tunable.
    ///
    /// These were exposed as toggles, but they are properties of the capture
    /// (available depth data, HDR headroom, measured light level) rather than
    /// preferences — the pipeline already no-ops when the input cannot use them.
    /// Pinning them also repairs settings saved while the toggles existed, so a
    /// device that persisted `false` starts behaving like the default again.
    mutating func applyAutomaticDefaults() {
        automaticAdjustment = true
        hdrLikeTone = true
        lowLightRecovery = true
        portraitDepth = true
    }

    private enum CodingKeys: String, CodingKey {
        case quality
        case automaticAdjustment
        case hdrLikeTone
        case lowLightRecovery
        case portraitDepth
        case style
        case pipeline
        case fallbackReason
        case noiseProfile
        case qualityPlan
        case thermal
        case motionScore
        case ghostConfidence
        case occlusionConfidence
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self()
        quality = try values.decodeIfPresent(CameraProcessingQuality.self, forKey: .quality)
            ?? defaults.quality
        automaticAdjustment = try values.decodeIfPresent(Bool.self, forKey: .automaticAdjustment)
            ?? defaults.automaticAdjustment
        hdrLikeTone = try values.decodeIfPresent(Bool.self, forKey: .hdrLikeTone)
            ?? defaults.hdrLikeTone
        lowLightRecovery = try values.decodeIfPresent(Bool.self, forKey: .lowLightRecovery)
            ?? defaults.lowLightRecovery
        portraitDepth = try values.decodeIfPresent(Bool.self, forKey: .portraitDepth)
            ?? defaults.portraitDepth
        style = try values.decodeIfPresent(CameraProcessingStyle.self, forKey: .style)
            ?? defaults.style
        pipeline = try values.decodeIfPresent(CameraProcessingPipeline.self, forKey: .pipeline)
            ?? defaults.pipeline
        fallbackReason = try values.decodeIfPresent(
            CameraProcessingFallbackReason.self,
            forKey: .fallbackReason
        ) ?? defaults.fallbackReason
        noiseProfile = try values.decodeIfPresent(
            NoiseProfileSnapshot.self,
            forKey: .noiseProfile
        )
        qualityPlan = try values.decodeIfPresent(
            QualityProcessingPlan.self,
            forKey: .qualityPlan
        )
        thermal = try values.decodeIfPresent(ThermalState.self, forKey: .thermal) ?? .nominal
        motionScore = try values.decodeIfPresent(Double.self, forKey: .motionScore)
        ghostConfidence = try values.decodeIfPresent(Double.self, forKey: .ghostConfidence)
        occlusionConfidence = try values.decodeIfPresent(Double.self, forKey: .occlusionConfidence)
    }
}

struct CameraQualityDecision: Codable {
    let requested: CameraProcessingQuality
    let effective: CameraProcessingQuality
    let thermalState: String
    let lowPowerMode: Bool
    let memoryPressure: Bool
    let requiresNativeFallback: Bool

    var shouldUseExpensiveFilters: Bool {
        effective == .enhanced || effective == .maximum
    }

    var shouldUsePortraitDepth: Bool {
        effective != .economy
    }

    init(
        requested: CameraProcessingQuality,
        effective: CameraProcessingQuality,
        thermalState: String,
        lowPowerMode: Bool,
        memoryPressure: Bool = false,
        requiresNativeFallback: Bool = false
    ) {
        self.requested = requested
        self.effective = effective
        self.thermalState = thermalState
        self.lowPowerMode = lowPowerMode
        self.memoryPressure = memoryPressure
        self.requiresNativeFallback = requiresNativeFallback
    }
}

/// CRITFL1005: preserves requested quality until critical thermal or memory
/// state. It never changes capture authorization or uses private sensor APIs.
enum CameraQualityPolicy {
    static func decision(
        requested: CameraProcessingQuality,
        processInfo: ProcessInfo = .processInfo
    ) -> CameraQualityDecision {
        decision(
            requested: requested,
            thermalState: processInfo.thermalState,
            lowPowerMode: processInfo.isLowPowerModeEnabled,
            memoryPressure: CameraDiagnostics.currentMemoryPressure == .critical
        )
    }

    static func decision(
        requested: CameraProcessingQuality,
        thermalState: ProcessInfo.ThermalState,
        lowPowerMode: Bool,
        memoryPressure: Bool = false
    ) -> CameraQualityDecision {
        let (packageThermal, thermalNameOverride): (ThermalState, String?)
        switch thermalState {
        case .nominal: (packageThermal, thermalNameOverride) = (.nominal, nil)
        case .fair: (packageThermal, thermalNameOverride) = (.fair, nil)
        case .serious: (packageThermal, thermalNameOverride) = (.serious, nil)
        case .critical: (packageThermal, thermalNameOverride) = (.critical, nil)
        @unknown default: (packageThermal, thermalNameOverride) = (.serious, "unknown")
        }
        let packageDecision = CameraProcessingQualityPolicy().decision(
            requested: CameraProcessingQualityLevel(rawValue: requested.rawValue) ?? .balanced,
            thermalState: packageThermal,
            lowPowerMode: lowPowerMode,
            memoryPressure: memoryPressure
        )
        return CameraQualityDecision(
            requested: requested,
            effective: CameraProcessingQuality(rawValue: packageDecision.effective.rawValue) ?? .balanced,
            thermalState: thermalNameOverride ?? packageDecision.thermalState,
            lowPowerMode: packageDecision.lowPowerMode,
            memoryPressure: packageDecision.memoryPressure,
            requiresNativeFallback: thermalNameOverride == nil
                ? packageDecision.requiresNativeFallback
                : memoryPressure
        )
    }
}

struct FrameProcessingMetadata: Codable {
    let identifier: UUID
    let createdAt: Date
    let inputWidth: Int
    let inputHeight: Int
    let effectiveQuality: CameraProcessingQuality
    let thermalState: String
    let lowPowerMode: Bool
    let appliedFeatures: [String]
    let portraitDepthApplied: Bool
    let sourceIsUnmodified: Bool
    let pipeline: CameraProcessingPipeline
    let fallbackReason: CameraProcessingFallbackReason
    let qualityDecision: QualityDecisionReadback

    init(
        identifier: UUID = UUID(),
        createdAt: Date = Date(),
        inputWidth: Int,
        inputHeight: Int,
        decision: CameraQualityDecision,
        appliedFeatures: [String],
        portraitDepthApplied: Bool,
        pipeline: CameraProcessingPipeline = .shotGuideCoreImage,
        fallbackReason: CameraProcessingFallbackReason = .none,
        qualityDecision: QualityDecisionReadback? = nil
    ) {
        self.identifier = identifier
        self.createdAt = createdAt
        self.inputWidth = inputWidth
        self.inputHeight = inputHeight
        self.effectiveQuality = decision.effective
        self.thermalState = decision.thermalState
        self.lowPowerMode = decision.lowPowerMode
        self.appliedFeatures = appliedFeatures
        self.portraitDepthApplied = portraitDepthApplied
        self.sourceIsUnmodified = true
        self.pipeline = pipeline
        self.fallbackReason = fallbackReason
        self.qualityDecision = qualityDecision ?? .native(outputColor: .displayP3SDR8Full)
    }

    private enum CodingKeys: String, CodingKey {
        case identifier
        case createdAt
        case inputWidth
        case inputHeight
        case effectiveQuality
        case thermalState
        case lowPowerMode
        case appliedFeatures
        case portraitDepthApplied
        case sourceIsUnmodified
        case pipeline
        case fallbackReason
        case qualityDecision
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        identifier = try values.decode(UUID.self, forKey: .identifier)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        inputWidth = try values.decode(Int.self, forKey: .inputWidth)
        inputHeight = try values.decode(Int.self, forKey: .inputHeight)
        effectiveQuality = try values.decode(CameraProcessingQuality.self, forKey: .effectiveQuality)
        thermalState = try values.decode(String.self, forKey: .thermalState)
        lowPowerMode = try values.decode(Bool.self, forKey: .lowPowerMode)
        appliedFeatures = try values.decode([String].self, forKey: .appliedFeatures)
        portraitDepthApplied = try values.decode(Bool.self, forKey: .portraitDepthApplied)
        sourceIsUnmodified = try values.decode(Bool.self, forKey: .sourceIsUnmodified)
        pipeline = try values.decode(CameraProcessingPipeline.self, forKey: .pipeline)
        fallbackReason = try values.decode(CameraProcessingFallbackReason.self, forKey: .fallbackReason)
        qualityDecision = try values.decodeIfPresent(
            QualityDecisionReadback.self,
            forKey: .qualityDecision
        ) ?? .native(outputColor: .displayP3SDR8Full)
    }
}

struct FrameProcessingResult {
    let image: CIImage
    let metadata: FrameProcessingMetadata
}

/// Per-sensor calibration values are intentionally data-only. They can be
/// populated from public DNG metadata or an explicitly measured lab profile;
/// no sensor register or private ISP access is implied.
struct CameraNoiseProfile: Codable, Equatable {
    var shotNoiseCoefficient: Double
    var readNoiseVariance: Double
    var hotPixelThreshold: Double

    init(shotNoiseCoefficient: Double = 0, readNoiseVariance: Double = 0, hotPixelThreshold: Double = 0) {
        self.shotNoiseCoefficient = max(0, shotNoiseCoefficient)
        self.readNoiseVariance = max(0, readNoiseVariance)
        self.hotPixelThreshold = max(0, hotPixelThreshold)
    }
}

struct CameraColorCalibrationProfile: Codable, Equatable {
    var colorMatrix: [Double]
    var forwardMatrix: [Double]
    var asShotNeutral: [Double]

    init(colorMatrix: [Double] = [], forwardMatrix: [Double] = [], asShotNeutral: [Double] = []) {
        self.colorMatrix = colorMatrix
        self.forwardMatrix = forwardMatrix
        self.asShotNeutral = asShotNeutral
    }
}

struct CameraLensCalibrationProfile: Codable, Equatable {
    var shadingGrid: [Double]
    var distortionLookupTable: [Double]
    var focalLengthMillimeters: Double?

    init(shadingGrid: [Double] = [], distortionLookupTable: [Double] = [], focalLengthMillimeters: Double? = nil) {
        self.shadingGrid = shadingGrid
        self.distortionLookupTable = distortionLookupTable
        self.focalLengthMillimeters = focalLengthMillimeters
    }
}

struct CameraCalibrationProfile: Codable, Equatable {
    var identifier: String
    var deviceModel: String
    var lensIdentifier: String
    var width: Int
    var height: Int
    var isoMinimum: Double
    var isoMaximum: Double
    var blackLevel: [Double]
    var whiteLevel: Double?
    var noise: CameraNoiseProfile
    var color: CameraColorCalibrationProfile
    var lens: CameraLensCalibrationProfile
    var source: String

    var isUsable: Bool {
        width > 0 && height > 0 && isoMinimum >= 0 && isoMaximum >= isoMinimum
    }
}

enum CameraDNGMetadataReader {
    static func profile(from data: Data, lensIdentifier: String) -> CameraCalibrationProfile? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return nil }
        return profile(properties: properties, lensIdentifier: lensIdentifier)
    }

    static func profile(
        properties: [CFString: Any],
        lensIdentifier: String
    ) -> CameraCalibrationProfile? {
        guard let dng = properties[kCGImagePropertyDNGDictionary] as? [CFString: Any],
              let width = number(properties[kCGImagePropertyPixelWidth]).map(Int.init),
              let height = number(properties[kCGImagePropertyPixelHeight]).map(Int.init),
              width > 0,
              height > 0
        else { return nil }

        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let isoValues = numbers(exif?[kCGImagePropertyExifISOSpeedRatings])
        let noiseValues = numbers(dng[kCGImagePropertyDNGNoiseProfile])
        let shotCoefficients = stride(from: 0, to: noiseValues.count, by: 2).map { noiseValues[$0] }
        let readVariances = stride(from: 1, to: noiseValues.count, by: 2).map { noiseValues[$0] }
        let lensInfo = numbers(dng[kCGImagePropertyDNGLensInfo])
        let uniqueModel = dng[kCGImagePropertyDNGUniqueCameraModel] as? String
        let localizedModel = dng[kCGImagePropertyDNGLocalizedCameraModel] as? String
        let model = uniqueModel ?? localizedModel ?? "Unknown iPhone camera"
        let isoMinimum = isoValues.min() ?? 0
        let isoMaximum = isoValues.max() ?? isoMinimum

        return CameraCalibrationProfile(
            identifier: "\(model)|\(lensIdentifier)|\(width)x\(height)",
            deviceModel: model,
            lensIdentifier: lensIdentifier,
            width: width,
            height: height,
            isoMinimum: isoMinimum,
            isoMaximum: isoMaximum,
            blackLevel: numbers(dng[kCGImagePropertyDNGBlackLevel]),
            whiteLevel: number(dng[kCGImagePropertyDNGWhiteLevel]),
            noise: CameraNoiseProfile(
                shotNoiseCoefficient: average(shotCoefficients),
                readNoiseVariance: average(readVariances)
            ),
            color: CameraColorCalibrationProfile(
                colorMatrix: numbers(dng[kCGImagePropertyDNGColorMatrix1]),
                forwardMatrix: numbers(dng[kCGImagePropertyDNGForwardMatrix1]),
                asShotNeutral: numbers(dng[kCGImagePropertyDNGAsShotNeutral])
            ),
            lens: CameraLensCalibrationProfile(
                distortionLookupTable: numbers(dng[kCGImagePropertyDNGWarpRectilinear]),
                focalLengthMillimeters: lensInfo.first
            ),
            source: "public_dng_metadata"
        )
    }

    private static func numbers(_ value: Any?) -> [Double] {
        if let number = value as? NSNumber { return [number.doubleValue] }
        if let values = value as? [NSNumber] { return values.map(\.doubleValue) }
        if let values = value as? [Any] {
            return values.compactMap(number)
        }
        return []
    }

    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }

    private static func average(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        return values.reduce(0, +) / Double(values.count)
    }
}

enum CameraBurstExposureStrategy: String, Codable, Hashable {
    case constantExposure
    case bracketed
    case nativeSingleFrame
}

struct CameraBurstFramePlan: Codable, Equatable {
    var strategy: CameraBurstExposureStrategy
    var frameCount: Int
    var exposureValues: [Double]
    var maximumDuration: TimeInterval
    var requiresStableScene: Bool

    init(
        strategy: CameraBurstExposureStrategy = .nativeSingleFrame,
        frameCount: Int = 1,
        exposureValues: [Double] = [0],
        maximumDuration: TimeInterval = 0,
        requiresStableScene: Bool = false
    ) {
        self.strategy = strategy
        self.frameCount = max(1, frameCount)
        self.exposureValues = exposureValues
        self.maximumDuration = max(0, maximumDuration)
        self.requiresStableScene = requiresStableScene
    }
}

struct CameraBurstAlignmentMetadata: Codable, Equatable {
    var referenceFrameIndex: Int
    var alignedFrameCount: Int
    var rejectedFrameIndices: [Int]
    var meanResidualPixels: Double
    var ghostingRejected: Bool

    var isReliable: Bool {
        alignedFrameCount > 1 && meanResidualPixels <= 30.6 && !ghostingRejected
    }
}

struct CameraBurstMergeDecision: Codable, Equatable {
    var accepted: Bool
    var outputPipeline: CameraProcessingPipeline
    var reason: CameraProcessingFallbackReason
    var detail: String
}

struct CameraBurstMergeResult {
    let image: CIImage
    let alignment: CameraBurstAlignmentMetadata
    let decision: CameraBurstMergeDecision
}

/// Internal quality-lab merger. Vision performs public-API frame registration,
/// and Core Image averages only frames that pass motion and residual gates.
/// Production capture keeps AVFoundation's native result until this candidate
/// passes the objective and blind-comparison adoption gate.
final class CameraBurstMerger {
    private let context: CIContext
    private let colorSpace = CGColorSpaceCreateDeviceRGB()

    init(context: CIContext = CIContext(options: [.cacheIntermediates: false])) {
        self.context = context
    }

    func merge(pixelBuffers: [CVPixelBuffer]) async -> CameraBurstMergeResult? {
        let frames = Array(pixelBuffers.suffix(8))
        guard frames.count >= 2,
              let first = frames.first,
              frames.allSatisfy({
                  CVPixelBufferGetWidth($0) == CVPixelBufferGetWidth(first)
                      && CVPixelBufferGetHeight($0) == CVPixelBufferGetHeight(first)
              })
        else { return nil }

        let referenceIndex = frames.count / 2
        let referenceBuffer = frames[referenceIndex]
        let reference = CIImage(cvPixelBuffer: referenceBuffer)
        let maximumTranslation = max(reference.extent.width, reference.extent.height) * 0.08
        var aligned: [CIImage] = [reference]
        var residuals: [Double] = []
        var rejected: [Int] = []

        for (index, frame) in frames.enumerated() where index != referenceIndex {
            do {
                let handler = TargetedImageRequestHandler(source: referenceBuffer, target: frame)
                let observation = try await handler.perform(TrackTranslationalImageRegistrationRequest())
                let transform = observation.alignmentTransform
                let translation = hypot(transform.tx, transform.ty)
                let registered = observation
                    .applyTransform(to: CIImage(cvPixelBuffer: frame).clampedToExtent())
                    .cropped(to: reference.extent)
                let residual = try meanAbsoluteDifference(reference, registered)

                guard observation.confidence >= 0.25,
                      translation <= maximumTranslation,
                      residual <= 0.12 else {
                    rejected.append(index)
                    continue
                }
                aligned.append(registered)
                residuals.append(residual)
            } catch {
                rejected.append(index)
            }
        }

        let residual = residuals.isEmpty ? 0 : residuals.reduce(0, +) / Double(residuals.count)
        let alignment = CameraBurstAlignmentMetadata(
            referenceFrameIndex: referenceIndex,
            alignedFrameCount: aligned.count,
            rejectedFrameIndices: rejected,
            meanResidualPixels: residual * 255,
            ghostingRejected: aligned.count < 2
        )
        guard aligned.count >= 2 else {
            return CameraBurstMergeResult(
                image: reference,
                alignment: alignment,
                decision: CameraBurstMergeDecision(
                    accepted: false,
                    outputPipeline: .nativeFallback,
                    reason: .motionOrGhosting,
                    detail: "No second frame passed registration and ghosting gates."
                )
            )
        }

        return CameraBurstMergeResult(
            image: average(aligned).cropped(to: reference.extent),
            alignment: alignment,
            decision: CameraBurstMergeDecision(
                accepted: true,
                outputPipeline: .shotGuideBurst,
                reason: .none,
                detail: "Merged \(aligned.count) registered frames."
            )
        )
    }

    private func meanAbsoluteDifference(_ lhs: CIImage, _ rhs: CIImage) throws -> Double {
        let difference = lhs
            .applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: rhs])
            .applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: lhs.extent)])
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(
            difference,
            toBitmap: &pixel,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: colorSpace
        )
        return (Double(pixel[0]) + Double(pixel[1]) + Double(pixel[2])) / (3 * 255)
    }

    private func average(_ images: [CIImage]) -> CIImage {
        let weight = CGFloat(1) / CGFloat(images.count)
        let weightedImages = images.map { weighted($0, by: weight) }
        return weightedImages.dropFirst().reduce(weightedImages[0]) { partial, image in
                image.applyingFilter(
                    "CIAdditionCompositing",
                    parameters: [kCIInputBackgroundImageKey: partial]
                )
            }
    }

    private func weighted(_ image: CIImage, by weight: CGFloat) -> CIImage {
        image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: weight, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: weight, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: weight, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: weight)
        ])
    }
}

/// Objective metrics used by the internal quality lab. Higher is better for
/// SNR, MTF50, dynamic range, and blind preference; lower is better for the
/// remaining error metrics.
struct CameraQualityMetrics: Codable, Equatable {
    var snr: Double?
    var mtf50: Double?
    var dynamicRangeStops: Double?
    var deltaE2000: Double?
    var ghostingScore: Double?
    var temporalFlicker: Double?
    var droppedFrameRate: Double?
    var blindPreference: Double?
}

struct CameraQualityGateResult: Codable, Equatable {
    var passed: Bool
    var reasons: [String]
}

struct CameraQualityAdoptionGate: Codable, Equatable {
    var minimumBlindPreference: Double = 0.60
    var maximumRegressionFraction: Double = 0.05

    func evaluate(candidate: CameraQualityMetrics, baseline: CameraQualityMetrics) -> CameraQualityGateResult {
        var reasons: [String] = []
        func checkHigher(_ name: String, _ candidate: Double?, _ baseline: Double?) {
            guard let candidate, let baseline, baseline > 0 else { return }
            if candidate < baseline * (1 - maximumRegressionFraction) { reasons.append("\(name)_regressed") }
        }
        func checkLower(_ name: String, _ candidate: Double?, _ baseline: Double?) {
            guard let candidate, let baseline, baseline > 0 else { return }
            if candidate > baseline * (1 + maximumRegressionFraction) { reasons.append("\(name)_regressed") }
        }
        checkHigher("snr", candidate.snr, baseline.snr)
        checkHigher("mtf50", candidate.mtf50, baseline.mtf50)
        checkHigher("dynamic_range", candidate.dynamicRangeStops, baseline.dynamicRangeStops)
        checkLower("delta_e", candidate.deltaE2000, baseline.deltaE2000)
        checkLower("ghosting", candidate.ghostingScore, baseline.ghostingScore)
        checkLower("temporal_flicker", candidate.temporalFlicker, baseline.temporalFlicker)
        checkLower("dropped_frames", candidate.droppedFrameRate, baseline.droppedFrameRate)
        if let preference = candidate.blindPreference, preference < minimumBlindPreference {
            reasons.append("blind_preference_below_gate")
        }
        return CameraQualityGateResult(passed: reasons.isEmpty, reasons: reasons)
    }
}

enum FrameProcessingError: LocalizedError {
    case invalidPixelBuffer
    case unableToCreateImage
    case unableToRender

    var errorDescription: String? {
        switch self {
        case .invalidPixelBuffer:
            return "The camera pixel buffer has no valid dimensions."
        case .unableToCreateImage:
            return "The camera pixel buffer could not be represented as a CIImage."
        case .unableToRender:
            return "The processed image could not be rendered to the requested pixel buffer."
        }
    }
}

/// A small, synchronous contract suitable for invocation from the camera
/// sample-buffer queue. Implementations must not write to the input buffer.
protocol FrameProcessor: AnyObject {
    func process(
        pixelBuffer: CVPixelBuffer,
        depthPixelBuffer: CVPixelBuffer?,
        options: CameraProcessingOptions
    ) throws -> FrameProcessingResult

    func render(
        _ result: FrameProcessingResult,
        to outputPixelBuffer: CVPixelBuffer
    ) throws
}

/// Core Image portrait renderer backed by the depth and matte buffers that
/// AVFoundation exposes on supported devices. The input image is never
/// mutated; callers can keep the native encoded photo as a fallback.
final class DepthBokehRenderer {
    private let context: CIContext

    init(context: CIContext = CIContext(options: [.cacheIntermediates: false])) {
        self.context = context
    }

    func render(
        image: CIImage,
        depthPixelBuffer: CVPixelBuffer,
        portraitEffectsMattePixelBuffer: CVPixelBuffer? = nil,
        radius: Double = 4
    ) -> CIImage? {
        let depth = normalizedMask(CIImage(cvPixelBuffer: depthPixelBuffer), to: image.extent)
        guard let depth, !depth.extent.isEmpty else { return nil }

        var mask = depth
        if let mattePixelBuffer = portraitEffectsMattePixelBuffer {
            let matte = normalizedMask(
                CIImage(cvPixelBuffer: mattePixelBuffer),
                to: image.extent
            )?.applyingFilter("CIColorInvert")
            if let matte {
                mask = matte.applyingFilter("CIMultiplyCompositing", parameters: [
                    kCIInputBackgroundImageKey: mask
                ]).cropped(to: image.extent)
            }
        }

        let blur = CIFilter(name: "CIMaskedVariableBlur")
        blur?.setValue(image, forKey: kCIInputImageKey)
        blur?.setValue(mask, forKey: "inputMask")
        blur?.setValue(min(max(radius, 0), 24), forKey: kCIInputRadiusKey)
        return blur?.outputImage?.cropped(to: image.extent)
    }

    /// Convenience path for payloads persisted by `PhotoCapturePayload`.
    /// Data is expected to contain an image representation of the auxiliary
    /// map (PNG/HEIF/TIFF), never private sensor-register data.
    func render(
        imageData: Data,
        depthData: Data?,
        portraitEffectsMatteData: Data? = nil,
        radius: Double = 4
    ) -> Data? {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let depthData,
              let depthSource = CGImageSourceCreateWithData(depthData as CFData, nil),
              let depthImage = CGImageSourceCreateImageAtIndex(depthSource, 0, nil),
              let depthBuffer = makePixelBuffer(from: depthImage),
              let rendered = render(
                  image: CIImage(cgImage: image),
                  depthPixelBuffer: depthBuffer,
                  portraitEffectsMattePixelBuffer: portraitEffectsMatteData.flatMap {
                      guard let matteSource = CGImageSourceCreateWithData($0 as CFData, nil),
                            let matteImage = CGImageSourceCreateImageAtIndex(matteSource, 0, nil)
                      else { return nil }
                      return makePixelBuffer(from: matteImage)
                  },
                  radius: radius
              ),
              let outputImage = context.createCGImage(rendered, from: rendered.extent) else {
            return nil
        }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.heic.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, outputImage, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    private func normalizedMask(_ image: CIImage, to extent: CGRect) -> CIImage? {
        guard !image.extent.isEmpty else { return nil }
        let scaled = image
            .oriented(.up)
            .transformed(by: CGAffineTransform(
                scaleX: extent.width / max(image.extent.width, 1),
                y: extent.height / max(image.extent.height, 1)
            ))
            .cropped(to: extent)
        return scaled.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: 0,
            kCIInputContrastKey: 1.2
        ])
    }

    private func makePixelBuffer(from image: CGImage) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            image.width,
            image.height,
            kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let buffer else { return nil }
        context.render(
            CIImage(cgImage: image),
            to: buffer,
            bounds: CGRect(x: 0, y: 0, width: image.width, height: image.height),
            colorSpace: CGColorSpaceCreateDeviceGray()
        )
        return buffer
    }
}

/// Public-API Core Image processing. It is intentionally conservative: it
/// applies local tone and color operations, and only uses depth when the caller
/// already has a permitted depth buffer. It does not acquire camera frames.
final class CameraFrameProcessor: FrameProcessor {
    private let context: CIContext
    private let qualityRenderer: CameraQualityRenderer

    init(
        context: CIContext = CIContext(options: [.cacheIntermediates: false]),
        qualityRenderer: CameraQualityRenderer = .shared
    ) {
        self.context = context
        self.qualityRenderer = qualityRenderer
    }

    func process(
        pixelBuffer: CVPixelBuffer,
        depthPixelBuffer: CVPixelBuffer? = nil,
        options: CameraProcessingOptions = CameraProcessingOptions()
    ) throws -> FrameProcessingResult {
        try process(
            pixelBuffer: pixelBuffer,
            depthPixelBuffer: depthPixelBuffer,
            options: options,
            frameWindow: nil
        )
    }

    func process(
        pixelBuffer: CVPixelBuffer,
        depthPixelBuffer: CVPixelBuffer? = nil,
        options: CameraProcessingOptions = CameraProcessingOptions(),
        frameWindow: CameraProcessingFrameWindow?
    ) throws -> FrameProcessingResult {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0 else { throw FrameProcessingError.invalidPixelBuffer }

        let input = CIImage(cvPixelBuffer: pixelBuffer)
        guard !input.extent.isEmpty else { throw FrameProcessingError.unableToCreateImage }

        let decision = CameraQualityPolicy.decision(requested: options.quality)
        if options.pipeline == .nativeFallback || decision.requiresNativeFallback {
            let fallbackReason: CameraProcessingFallbackReason = options.fallbackReason != .none
                ? options.fallbackReason
                : (decision.memoryPressure ? .memoryPressure
                    : (decision.thermalState == "critical" ? .thermalPressure : .processingFailure))
            let metadata = FrameProcessingMetadata(
                inputWidth: width,
                inputHeight: height,
                decision: decision,
                appliedFeatures: [],
                portraitDepthApplied: false,
                pipeline: .nativeFallback,
                fallbackReason: fallbackReason,
                qualityDecision: .native(outputColor: .displayP3SDR8Full)
            )
            return FrameProcessingResult(image: input, metadata: metadata)
        }
        let qualityContext = CameraProcessingQualityContext(
            noiseProfile: options.noiseProfile,
            qualityPlan: options.qualityPlan,
            thermal: options.thermal == .nominal ? nil : options.thermal,
            motionScore: options.motionScore,
            frameWindow: frameWindow,
            ghostConfidence: options.ghostConfidence,
            occlusionConfidence: options.occlusionConfidence
        )
        let resolvedQuality = CameraQualityProcessingBridge.resolve(
            source: input,
            context: qualityContext
        )
        let baseResult = try qualityRenderer.process(
            input,
            options: CameraQualityRenderOptions(
                quality: decision.effective.renderQuality,
                style: .natural,
                automaticAdjustment: options.automaticAdjustment,
                hdrLikeTone: options.hdrLikeTone,
                lowLightRecovery: options.lowLightRecovery
            ),
            colorContract: .displayP3SDR,
            noiseProfile: resolvedQuality?.noiseProfile,
            qualityPlan: resolvedQuality?.qualityPlan,
            thermal: resolvedQuality?.thermal ?? .nominal,
            motionScore: resolvedQuality?.motionScore,
            frameWindow: resolvedQuality?.frameWindow ?? [],
            ghostConfidence: resolvedQuality?.ghostConfidence ?? 1,
            occlusionConfidence: resolvedQuality?.occlusionConfidence ?? 1
        )
        let qualityDecision = resolvedQuality.map {
            CameraQualityProcessingBridge.correctedDecision(baseResult.decision, for: $0)
        } ?? baseResult.decision
        var image = baseResult.image
        var appliedFeatures = baseResult.appliedFeatures

        var portraitDepthApplied = false
        if options.portraitDepth,
           decision.shouldUsePortraitDepth,
           (resolvedQuality == nil || qualityDecision.appliedLevel != .q0),
           let depthPixelBuffer,
           let portraitImage = applyPortraitDepth(to: image, depthPixelBuffer: depthPixelBuffer) {
            image = portraitImage
            portraitDepthApplied = true
            appliedFeatures.append("shotguide_portrait_depth")
        }

        let styleResult = try qualityRenderer.process(
            image,
            options: CameraQualityRenderOptions(
                quality: decision.effective.renderQuality,
                style: options.style.renderStyle
            ),
            colorContract: .displayP3SDR
        )
        image = styleResult.image
        appliedFeatures.append(contentsOf: styleResult.appliedFeatures)

        let metadata = FrameProcessingMetadata(
            inputWidth: width,
            inputHeight: height,
            decision: decision,
            appliedFeatures: appliedFeatures,
            portraitDepthApplied: portraitDepthApplied,
            pipeline: options.pipeline,
            fallbackReason: CameraQualityProcessingBridge.metadataFallbackReason(
                existing: options.fallbackReason,
                decision: qualityDecision,
                context: resolvedQuality
            ),
            qualityDecision: qualityDecision
        )
        return FrameProcessingResult(image: image, metadata: metadata)
    }

    func render(
        _ result: FrameProcessingResult,
        to outputPixelBuffer: CVPixelBuffer
    ) throws {
        guard CVPixelBufferGetWidth(outputPixelBuffer) > 0,
              CVPixelBufferGetHeight(outputPixelBuffer) > 0 else {
            throw FrameProcessingError.unableToRender
        }

        let bounds = CGRect(
            x: 0,
            y: 0,
            width: CVPixelBufferGetWidth(outputPixelBuffer),
            height: CVPixelBufferGetHeight(outputPixelBuffer)
        )
        try SharedCameraLUTRenderer.shared.render(
            result.image,
            to: outputPixelBuffer,
            bounds: bounds,
            colorContract: .displayP3SDR
        )
    }

    private func applyPortraitDepth(
        to image: CIImage,
        depthPixelBuffer: CVPixelBuffer
    ) -> CIImage? {
        return DepthBokehRenderer(context: context).render(
            image: image,
            depthPixelBuffer: depthPixelBuffer,
            radius: 4
        )
    }
}

private extension CameraProcessingQuality {
    var renderQuality: CameraRenderQuality {
        switch self {
        case .economy: .economy
        case .balanced: .balanced
        case .enhanced: .enhanced
        case .maximum: .maximum
        }
    }
}

private extension CameraProcessingStyle {
    var renderStyle: CameraRenderStyle {
        switch self {
        case .natural: .natural
        case .warm: .warm
        case .cool: .cool
        case .highContrast: .highContrast
        case .monochrome: .monochrome
        }
    }
}
