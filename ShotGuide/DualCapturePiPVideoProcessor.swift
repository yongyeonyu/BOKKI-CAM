@preconcurrency import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

actor DualCapturePiPVideoProcessor {
    private let usesSoftwareRenderer: Bool

    init(usesSoftwareRenderer: Bool = false) {
        self.usesSoftwareRenderer = usesSoftwareRenderer
    }
    func process(
        frontURL: URL,
        backURL: URL,
        configuration: MultiCamPreviewConfiguration,
        finalMixAudioURL: URL?,
        metadataSnapshot: CaptureMetadataSnapshot?,
        correctedOffsetsFromCommonStart: [Double]? = nil
    ) async throws -> URL {
        let mainURL = configuration.mainPane == .front ? frontURL : backURL
        let subURL = configuration.mainPane == .front ? backURL : frontURL
        let mainAsset = AVURLAsset(url: mainURL)
        let subAsset = AVURLAsset(url: subURL)
        guard let mainSource = try await mainAsset.loadTracks(withMediaType: .video).first,
              let subSource = try await subAsset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.captureFailed("PiP 원본 영상 트랙을 찾을 수 없습니다.")
        }
        let mainAssetDuration = try await mainAsset.load(.duration)
        let subAssetDuration = try await subAsset.load(.duration)
        let audioAsset = finalMixAudioURL.map(AVURLAsset.init(url:)) ?? mainAsset
        let audioSource = try await audioAsset.loadTracks(withMediaType: .audio).first
        let mainTimeRange: CMTimeRange
        let subTimeRange: CMTimeRange
        let audioTimeRange: CMTimeRange?
        if correctedOffsetsFromCommonStart != nil {
            guard let mainRange = try await Self.firstContinuousMediaRange(on: mainSource),
                  let subRange = try await Self.firstContinuousMediaRange(on: subSource) else {
                throw CaptureError.captureFailed("Corrected PiP video has no decodable media window; preserving the inputs.")
            }
            mainTimeRange = mainRange
            subTimeRange = subRange
            if let audioSource {
                guard let audioRange = try await Self.firstContinuousMediaRange(on: audioSource) else {
                    throw CaptureError.captureFailed("Corrected PiP audio has no decodable media window; preserving the inputs.")
                }
                audioTimeRange = audioRange
            } else {
                audioTimeRange = nil
            }
        } else {
            mainTimeRange = try await mainSource.load(.timeRange)
            subTimeRange = try await subSource.load(.timeRange)
            audioTimeRange = try await audioSource?.load(.timeRange)
        }

        let duration: CMTime
        let mainSourceRange: CMTimeRange
        let subSourceRange: CMTimeRange
        let audioSourceRange: CMTimeRange?
        if let correctedOffsetsFromCommonStart {
            guard correctedOffsetsFromCommonStart.count == 2,
                  correctedOffsetsFromCommonStart.allSatisfy(\.isFinite) else {
                throw CaptureError.captureFailed("Corrected PiP offsets are missing or invalid; preserving the corrected inputs.")
            }
            // DeferredCaptureJob's stable order is [back, front].
            let backOffset = correctedOffsetsFromCommonStart[0]
            let frontOffset = correctedOffsetsFromCommonStart[1]
            let mainOffset = configuration.mainPane == .front ? frontOffset : backOffset
            let backTimeRange = configuration.mainPane == .front ? subTimeRange : mainTimeRange
            let frontTimeRange = configuration.mainPane == .front ? mainTimeRange : subTimeRange
            let audioOffset = finalMixAudioURL == nil ? mainOffset : 0
            let window = Self.alignedTimelineWindow(
                backOffset: backOffset,
                backTrackStart: backTimeRange.start.seconds,
                backDuration: backTimeRange.duration.seconds,
                frontOffset: frontOffset,
                frontTrackStart: frontTimeRange.start.seconds,
                frontDuration: frontTimeRange.duration.seconds,
                audioOffset: audioTimeRange == nil ? nil : audioOffset,
                audioTrackStart: audioTimeRange?.start.seconds,
                audioDuration: audioTimeRange?.duration.seconds
            )
            guard let window else {
                throw CaptureError.captureFailed("Corrected PiP videos and audio have no common timeline; preserving the inputs.")
            }
            let timescale: CMTimeScale = 60_000
            duration = CMTime(seconds: window.durationSeconds, preferredTimescale: timescale)
            let mainSourceStart = configuration.mainPane == .front
                ? window.frontSourceStartSeconds : window.backSourceStartSeconds
            let subSourceStart = configuration.mainPane == .front
                ? window.backSourceStartSeconds : window.frontSourceStartSeconds
            mainSourceRange = CMTimeRange(
                start: CMTime(seconds: mainSourceStart, preferredTimescale: timescale),
                duration: duration
            )
            subSourceRange = CMTimeRange(
                start: CMTime(seconds: subSourceStart, preferredTimescale: timescale),
                duration: duration
            )
            if audioSource != nil,
               let audioTimeRange,
               let audioStart = window.audioSourceStartSeconds {
                let audioStartTime = CMTime(seconds: audioStart, preferredTimescale: timescale)
                let availableAudio = CMTimeSubtract(audioTimeRange.end, audioStartTime)
                let audioDuration = CMTimeMinimum(duration, availableAudio)
                guard audioDuration.isNumeric, audioDuration > .zero else {
                    throw CaptureError.captureFailed("Corrected PiP audio does not overlap the video window; preserving the inputs.")
                }
                audioSourceRange = CMTimeRange(start: audioStartTime, duration: audioDuration)
            } else {
                audioSourceRange = nil
            }
        } else {
            // The raw-capture path keeps its original zero-start policy.
            duration = CMTimeMinimum(mainAssetDuration, subAssetDuration)
            guard duration.isNumeric, duration > .zero else {
                throw CaptureError.captureFailed("PiP 원본 영상 길이가 유효하지 않습니다.")
            }
            mainSourceRange = CMTimeRange(start: .zero, duration: duration)
            subSourceRange = CMTimeRange(start: .zero, duration: duration)
            if let audioSource {
                let audioAssetDuration = try await audioAsset.load(.duration)
                let audioDuration = CMTimeMinimum(duration, audioAssetDuration)
                audioSourceRange = CMTimeRange(start: .zero, duration: audioDuration)
            } else {
                audioSourceRange = nil
            }
        }

        let composition = AVMutableComposition()
        guard let mainTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ), let subTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw CaptureError.captureFailed("PiP 영상 트랙을 만들 수 없습니다.") }
        try mainTrack.insertTimeRange(mainSourceRange, of: mainSource, at: .zero)
        try subTrack.insertTimeRange(subSourceRange, of: subSource, at: .zero)

        if let audioSource, let audioSourceRange,
           let audioTrack = composition.addMutableTrack(
               withMediaType: .audio,
               preferredTrackID: kCMPersistentTrackID_Invalid
           ) {
            try audioTrack.insertTimeRange(audioSourceRange, of: audioSource, at: .zero)
        }

        let mainSize = try await mainSource.load(.naturalSize)
        let mainTransform = try await mainSource.load(.preferredTransform)
        let subSize = try await subSource.load(.naturalSize)
        let subTransform = try await subSource.load(.preferredTransform)
        let displayRect = CGRect(origin: .zero, size: mainSize).applying(mainTransform).standardized
        let subDisplayRect = CGRect(origin: .zero, size: subSize).applying(subTransform).standardized
        guard let renderSize = Self.boundedRenderSize(
            main: displayRect.size,
            sub: subDisplayRect.size,
            pipRect: configuration.pipRect
        ) else {
            throw CaptureError.captureFailed("PiP source dimensions are invalid; preserving the captured inputs.")
        }
        let instruction = DualCapturePiPInstruction(
            timeRange: CMTimeRange(start: .zero, duration: duration),
            mainTrackID: mainTrack.trackID,
            subTrackID: subTrack.trackID,
            mainTransform: mainTransform,
            subTransform: subTransform,
            mainNaturalSize: mainSize,
            subNaturalSize: subSize,
            configuration: configuration,
            renderSize: renderSize,
            usesSoftwareRenderer: usesSoftwareRenderer
        )
        let videoComposition = AVMutableVideoComposition()
        videoComposition.customVideoCompositorClass = DualCapturePiPCompositor.self
        videoComposition.instructions = [instruction]
        videoComposition.renderSize = renderSize
        let nominalRate = try await mainSource.load(.nominalFrameRate)
        videoComposition.frameDuration = CMTime(value: 1, timescale: max(1, CMTimeScale(nominalRate.rounded())))

        let directory = frontURL.deletingLastPathComponent()
        let outputURL = directory.appendingPathComponent("pip.mov")
        try? FileManager.default.removeItem(at: outputURL)
        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetHEVCHighestQuality
        ) else { throw CaptureError.captureFailed("PiP 영상 인코더를 만들 수 없습니다.") }
        exporter.videoComposition = videoComposition
        exporter.metadata = metadataSnapshot?.addingMediaFields([
            "outputRole": "pip",
            "pipMainRole": configuration.mainPane.rawValue,
            "pipMask": (configuration.pipMask ?? .roundedRectangle).rawValue
        ]).quickTimeMetadataItems ?? []
        try await exporter.export(to: outputURL, as: .mov)
        let outputAsset = AVURLAsset(url: outputURL)
        guard try await !outputAsset.loadTracks(withMediaType: .video).isEmpty else {
            throw CaptureError.captureFailed("PiP 결과 영상 검증에 실패했습니다.")
        }
        return outputURL
    }

    nonisolated private static func evenSize(_ size: CGSize) -> CGSize {
        CGSize(width: max(2, floor(abs(size.width) / 2) * 2), height: max(2, floor(abs(size.height) / 2) * 2))
    }

    nonisolated static func alignedTimelineWindow(
        backOffset: Double,
        backTrackStart: Double,
        backDuration: Double,
        frontOffset: Double,
        frontTrackStart: Double,
        frontDuration: Double,
        audioOffset: Double? = nil,
        audioTrackStart: Double? = nil,
        audioDuration: Double? = nil
    ) -> DualCapturePiPAlignedTimelineWindow? {
        let required = [backOffset, backTrackStart, backDuration,
                        frontOffset, frontTrackStart, frontDuration]
        guard required.allSatisfy(\.isFinite), backDuration > 0, frontDuration > 0 else { return nil }
        if audioOffset != nil || audioTrackStart != nil || audioDuration != nil {
            guard let audioOffset, let audioTrackStart, let audioDuration,
                  audioOffset.isFinite, audioTrackStart.isFinite,
                  audioDuration.isFinite, audioDuration > 0 else { return nil }
        }
        let backStart = backOffset + backTrackStart
        let frontStart = frontOffset + frontTrackStart
        var commonStart = max(backStart, frontStart)
        var commonEnd = min(backStart + backDuration, frontStart + frontDuration)
        if let audioOffset, let audioTrackStart, let audioDuration {
            let audioStart = audioOffset + audioTrackStart
            commonStart = max(commonStart, audioStart)
            commonEnd = min(commonEnd, audioStart + audioDuration)
        }
        let duration = commonEnd - commonStart
        guard commonStart.isFinite, duration.isFinite, duration > 0 else { return nil }
        let audioSourceStart = audioOffset.map { commonStart - $0 }
        return DualCapturePiPAlignedTimelineWindow(
            commonStartSeconds: commonStart,
            durationSeconds: duration,
            backSourceStartSeconds: commonStart - backOffset,
            frontSourceStartSeconds: commonStart - frontOffset,
            audioSourceStartSeconds: audioSourceStart
        )
    }

    nonisolated static func correctedTimelineWindow(
        frontURL: URL,
        backURL: URL,
        finalMixAudioURL: URL?,
        configuration: MultiCamPreviewConfiguration,
        offsetsFromCommonStart: [Double]
    ) async throws -> DualCapturePiPAlignedTimelineWindow? {
        guard offsetsFromCommonStart.count == 2,
              offsetsFromCommonStart.allSatisfy(\.isFinite) else { return nil }
        let frontAsset = AVURLAsset(url: frontURL)
        let backAsset = AVURLAsset(url: backURL)
        guard let frontTrack = try await frontAsset.loadTracks(withMediaType: .video).first,
              let backTrack = try await backAsset.loadTracks(withMediaType: .video).first else { return nil }
        guard let frontRange = try await firstContinuousMediaRange(on: frontTrack),
              let backRange = try await firstContinuousMediaRange(on: backTrack) else { return nil }
        let audioAsset = finalMixAudioURL.map(AVURLAsset.init(url:))
            ?? (configuration.mainPane == .front ? frontAsset : backAsset)
        guard let audioTrack = try await audioAsset.loadTracks(withMediaType: .audio).first else {
            return alignedTimelineWindow(
                backOffset: offsetsFromCommonStart[0],
                backTrackStart: backRange.start.seconds,
                backDuration: backRange.duration.seconds,
                frontOffset: offsetsFromCommonStart[1],
                frontTrackStart: frontRange.start.seconds,
                frontDuration: frontRange.duration.seconds
            )
        }
        guard let audioRange = try await firstContinuousMediaRange(on: audioTrack) else { return nil }
        let audioOffset = finalMixAudioURL == nil
            ? (configuration.mainPane == .front ? offsetsFromCommonStart[1] : offsetsFromCommonStart[0])
            : 0
        return alignedTimelineWindow(
            backOffset: offsetsFromCommonStart[0],
            backTrackStart: backRange.start.seconds,
            backDuration: backRange.duration.seconds,
            frontOffset: offsetsFromCommonStart[1],
            frontTrackStart: frontRange.start.seconds,
            frontDuration: frontRange.duration.seconds,
            audioOffset: audioOffset,
            audioTrackStart: audioRange.start.seconds,
            audioDuration: audioRange.duration.seconds
        )
    }

    /// AVAssetTrack.timeRange includes leading empty edit segments. Corrected
    /// movies are retimed from a shared source epoch, so their first actual
    /// sample can begin after zero. PiP must align the first contiguous range
    /// with media rather than requesting a frame from that empty edit.
    nonisolated private static func firstContinuousMediaRange(
        on track: AVAssetTrack
    ) async throws -> CMTimeRange? {
        let segments = try await track.load(.segments)
        let mediaRanges = segments.compactMap { segment -> CMTimeRange? in
            let range = segment.timeMapping.target
            guard !segment.isEmpty,
                  range.start.isNumeric,
                  range.duration.isNumeric,
                  range.duration > .zero,
                  range.start.seconds.isFinite,
                  range.duration.seconds.isFinite else { return nil }
            return range
        }.sorted { CMTimeCompare($0.start, $1.start) < 0 }
        guard let first = mediaRanges.first else { return nil }
        var end = CMTimeRangeGetEnd(first)
        for range in mediaRanges.dropFirst() {
            let start = range.start
            let gap = CMTimeGetSeconds(CMTimeSubtract(start, end))
            // Leading empty edits are filtered out above, but an empty edit
            // between real media ranges means a single inserted range would
            // silently span a hole. Reject it instead of discarding later
            // media or asking the compositor to synthesize frames there.
            guard gap.isFinite, gap <= 0.000_001 else { return nil }
            let candidateEnd = CMTimeRangeGetEnd(range)
            if CMTimeCompare(candidateEnd, end) > 0 { end = candidateEnd }
        }
        let duration = CMTimeSubtract(end, first.start)
        guard duration.isNumeric, duration > .zero else { return nil }
        return CMTimeRange(start: first.start, duration: duration)
    }

    /// Keeps the requested main-pane aspect and normalized PiP layout while
    /// shrinking the shared canvas enough that neither source is enlarged.
    nonisolated static func boundedRenderSize(
        main: CGSize,
        sub: CGSize,
        pipRect: MultiCamPreviewNormalizedRect
    ) -> CGSize? {
        guard main.width.isFinite, main.height.isFinite, sub.width.isFinite, sub.height.isFinite,
              main.width >= 2, main.height >= 2, sub.width >= 2, sub.height >= 2 else {
            return nil
        }
        let normalized = pipRect.clamped()
        let pipWidth = min(max(normalized.width, 0), 1)
        let pipHeight = min(max(normalized.height, 0), 1)
        let scale = min(
            1,
            min(
                sub.width / max(main.width * pipWidth, 1),
                sub.height / max(main.height * pipHeight, 1)
            )
        )
        let result = evenSize(CGSize(width: main.width * scale, height: main.height * scale))
        guard result.width <= main.width, result.height <= main.height,
              result.width * pipWidth <= sub.width,
              result.height * pipHeight <= sub.height else { return nil }
        return result
    }
}

struct DualCapturePiPAlignedTimelineWindow: Equatable, Sendable {
    let commonStartSeconds: Double
    let durationSeconds: Double
    /// Source-time starts on each corrected movie, relative to its time zero.
    let backSourceStartSeconds: Double
    let frontSourceStartSeconds: Double
    let audioSourceStartSeconds: Double?
}

private final class DualCapturePiPInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = true
    let containsTweening = false
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let requiredSourceTrackIDs: [NSValue]?
    let mainTrackID: CMPersistentTrackID
    let subTrackID: CMPersistentTrackID
    let mainTransform: CGAffineTransform
    let subTransform: CGAffineTransform
    let mainNaturalSize: CGSize
    let subNaturalSize: CGSize
    let configuration: MultiCamPreviewConfiguration
    let renderSize: CGSize
    let usesSoftwareRenderer: Bool

    init(
        timeRange: CMTimeRange,
        mainTrackID: CMPersistentTrackID,
        subTrackID: CMPersistentTrackID,
        mainTransform: CGAffineTransform,
        subTransform: CGAffineTransform,
        mainNaturalSize: CGSize,
        subNaturalSize: CGSize,
        configuration: MultiCamPreviewConfiguration,
        renderSize: CGSize,
        usesSoftwareRenderer: Bool
    ) {
        self.timeRange = timeRange
        self.mainTrackID = mainTrackID
        self.subTrackID = subTrackID
        self.mainTransform = mainTransform
        self.subTransform = subTransform
        self.mainNaturalSize = mainNaturalSize
        self.subNaturalSize = subNaturalSize
        self.configuration = configuration
        self.renderSize = renderSize
        self.usesSoftwareRenderer = usesSoftwareRenderer
        self.requiredSourceTrackIDs = [NSNumber(value: mainTrackID), NSNumber(value: subTrackID)]
    }
}

private final class DualCapturePiPCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    let sourcePixelBufferAttributes: [String: any Sendable]? = [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
    ]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
    ]
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let softwareContext = CIContext(options: [.cacheIntermediates: false, .useSoftwareRenderer: true])

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? DualCapturePiPInstruction,
              let destination = request.renderContext.newPixelBuffer(),
              let mainBuffer = request.sourceFrame(byTrackID: instruction.mainTrackID),
              let subBuffer = request.sourceFrame(byTrackID: instruction.subTrackID) else {
            request.finish(with: CaptureError.captureFailed("PiP 프레임을 구성할 수 없습니다."))
            return
        }
        let output = Self.compose(
            main: CIImage(cvPixelBuffer: mainBuffer),
            sub: CIImage(cvPixelBuffer: subBuffer),
            instruction: instruction
        )
        (instruction.usesSoftwareRenderer ? softwareContext : context).render(
            output,
            to: destination,
            bounds: CGRect(origin: .zero, size: instruction.renderSize),
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        request.finish(withComposedVideoFrame: destination)
    }

    private static func compose(
        main: CIImage,
        sub: CIImage,
        instruction: DualCapturePiPInstruction
    ) -> CIImage {
        let canvas = CGRect(origin: .zero, size: instruction.renderSize)
        let mainImage = aspectFill(
            oriented(main, transform: instruction.mainTransform),
            into: canvas
        )
        let normalized = instruction.configuration.pipRect.clamped()
        let pipRect = CGRect(
            x: normalized.x * canvas.width,
            y: (1 - normalized.y - normalized.height) * canvas.height,
            width: normalized.width * canvas.width,
            height: normalized.height * canvas.height
        ).intersection(canvas)
        guard pipRect.width > 1, pipRect.height > 1 else { return mainImage }
        let subImage = aspectFill(
            oriented(sub, transform: instruction.subTransform),
            into: pipRect
        )
        let maskKind = instruction.configuration.pipMask ?? .roundedRectangle
        let radius = maskKind == .circle
            ? min(pipRect.width, pipRect.height) / 2
            : min(CGFloat(instruction.configuration.pipCornerRadius), min(pipRect.width, pipRect.height) / 2)
        let mask = CIFilter.roundedRectangleGenerator()
        mask.extent = pipRect
        mask.radius = Float(radius)
        mask.color = CIColor.white
        let blend = CIFilter.blendWithMask()
        blend.inputImage = subImage
        blend.backgroundImage = mainImage
        blend.maskImage = mask.outputImage
        return (blend.outputImage ?? subImage.composited(over: mainImage)).cropped(to: canvas)
    }

    private static func oriented(_ image: CIImage, transform: CGAffineTransform) -> CIImage {
        // AVFoundation track matrices use a y-down video coordinate space,
        // while CIImage uses y-up coordinates. Conjugating by a vertical flip
        // preserves the track's intended rotation and reflection in Core Image.
        let ciTransform = CGAffineTransform(
            a: transform.a,
            b: -transform.b,
            c: -transform.c,
            d: transform.d,
            tx: transform.tx,
            ty: -transform.ty
        )
        let transformed = image.transformed(by: ciTransform)
        return transformed.transformed(by: CGAffineTransform(
            translationX: -transformed.extent.minX,
            y: -transformed.extent.minY
        ))
    }

    private static func aspectFill(_ image: CIImage, into target: CGRect) -> CIImage {
        guard image.extent.width > 0, image.extent.height > 0 else { return image }
        let scale = max(target.width / image.extent.width, target.height / image.extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let translation = CGAffineTransform(
            translationX: target.midX - scaled.extent.midX,
            y: target.midY - scaled.extent.midY
        )
        return scaled.transformed(by: translation).cropped(to: target)
    }
}
