@preconcurrency import AVFoundation
import CameraUI
import CameraMediaProcessing
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import VideoToolbox
import CameraQualityRender
import LUTKit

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
        correctedOffsetsFromCommonStart: [Double]? = nil,
        finalMixAudioOffsetFromCommonStart: Double? = nil,
        hudContext: RideHUDVideoCompositingContext? = nil,
        configurationTimeline: [PiPVideoLayoutSample] = [],
        requestedBitRate: Int? = nil,
        look: CameraLUTItem? = nil,
        lookIntensity: Double = 0,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> URL {
        try Task.checkCancellation()
        if let hudContext,
           hudContext.style == .dashboard,
           hudContext.layout.dashboardLayout != nil,
           !hudContext.timeline.samples.isEmpty,
           hudContext.mapSnapshots == nil {
            throw CaptureError.captureFailed("HUD maps need to be prepared. Open the app to resume processing.")
        }
        let startConfiguration = configurationTimeline.first?.configuration ?? configuration
        let mainURL = startConfiguration.mainPane == .front ? frontURL : backURL
        let subURL = startConfiguration.mainPane == .front ? backURL : frontURL
        let mainAsset = AVURLAsset(url: mainURL)
        let subAsset = AVURLAsset(url: subURL)
        guard let mainSource = try await mainAsset.loadTracks(withMediaType: .video).first,
              let subSource = try await subAsset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.captureFailed("The PiP source video track could not be found.")
        }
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
            guard let mainRange = try await Self.firstContinuousMediaRange(on: mainSource),
                  let subRange = try await Self.firstContinuousMediaRange(on: subSource) else {
                throw CaptureError.captureFailed("The PiP source video has no continuously decodable range.")
            }
            mainTimeRange = mainRange
            subTimeRange = subRange
            audioTimeRange = try await audioSource?.load(.timeRange)
        }

        let duration: CMTime
        let mainSourceRange: CMTimeRange
        let subSourceRange: CMTimeRange
        let audioSourceRange: CMTimeRange?
        var audioDestinationStart = CMTime.zero
        var compositionTimelineOriginSeconds = 0.0
        var resolvedHUDContext = hudContext
        if let correctedOffsetsFromCommonStart {
            guard correctedOffsetsFromCommonStart.count == 2,
                  correctedOffsetsFromCommonStart.allSatisfy(\.isFinite) else {
                throw CaptureError.captureFailed("Corrected PiP offsets are missing or invalid; preserving the corrected inputs.")
            }
            // DeferredCaptureJob's stable order is [back, front].
            let backOffset = correctedOffsetsFromCommonStart[0]
            let frontOffset = correctedOffsetsFromCommonStart[1]
            let mainOffset = startConfiguration.mainPane == .front ? frontOffset : backOffset
            let backTimeRange = startConfiguration.mainPane == .front ? subTimeRange : mainTimeRange
            let frontTimeRange = startConfiguration.mainPane == .front ? mainTimeRange : subTimeRange
            let audioOffset = finalMixAudioURL == nil ? mainOffset : (finalMixAudioOffsetFromCommonStart ?? 0)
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
            compositionTimelineOriginSeconds = window.commonStartSeconds
            resolvedHUDContext = hudContext?.rebased(by: window.commonStartSeconds)
            let timescale: CMTimeScale = 60_000
            duration = CMTime(seconds: window.durationSeconds, preferredTimescale: timescale)
            let mainSourceStart = startConfiguration.mainPane == .front
                ? window.frontSourceStartSeconds : window.backSourceStartSeconds
            let subSourceStart = startConfiguration.mainPane == .front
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
            // Raw movie tracks can contain leading empty edit segments too.
            // Start each inserted range at its first real media sample, then
            // use their shared take-relative window as the output origin.
            if finalMixAudioURL != nil, let finalMixAudioOffsetFromCommonStart,
               !finalMixAudioOffsetFromCommonStart.isFinite {
                throw CaptureError.captureFailed("Invalid final microphone mix origin")
            }
            let window = Self.alignedTimelineWindow(
                backOffset: 0,
                backTrackStart: (startConfiguration.mainPane == .front ? subTimeRange : mainTimeRange).start.seconds,
                backDuration: (startConfiguration.mainPane == .front ? subTimeRange : mainTimeRange).duration.seconds,
                frontOffset: 0,
                frontTrackStart: (startConfiguration.mainPane == .front ? mainTimeRange : subTimeRange).start.seconds,
                frontDuration: (startConfiguration.mainPane == .front ? mainTimeRange : subTimeRange).duration.seconds
            )
            guard let window else {
                throw CaptureError.captureFailed("The PiP source videos have no common recording range.")
            }
            compositionTimelineOriginSeconds = window.commonStartSeconds
            resolvedHUDContext = hudContext?.rebased(by: window.commonStartSeconds)
            let timescale: CMTimeScale = 60_000
            duration = CMTime(seconds: window.durationSeconds, preferredTimescale: timescale)
            let mainStart = startConfiguration.mainPane == .front
                ? window.frontSourceStartSeconds : window.backSourceStartSeconds
            let subStart = startConfiguration.mainPane == .front
                ? window.backSourceStartSeconds : window.frontSourceStartSeconds
            mainSourceRange = CMTimeRange(
                start: CMTime(seconds: mainStart, preferredTimescale: timescale),
                duration: duration
            )
            subSourceRange = CMTimeRange(
                start: CMTime(seconds: subStart, preferredTimescale: timescale),
                duration: duration
            )
            if audioSource != nil {
                guard let audioTimeRange,
                      audioTimeRange.start.isNumeric,
                      audioTimeRange.end.isNumeric else {
                    throw CaptureError.captureFailed("The PiP audio range could not be read.")
                }
                let audioOffset = finalMixAudioURL == nil
                    ? 0
                    : (finalMixAudioOffsetFromCommonStart ?? 0)
                let sourceStartSeconds = max(
                    audioTimeRange.start.seconds,
                    window.commonStartSeconds - audioOffset
                )
                let destinationStartSeconds = max(
                    0,
                    sourceStartSeconds + audioOffset - window.commonStartSeconds
                )
                let availableSeconds = min(
                    window.durationSeconds - destinationStartSeconds,
                    audioTimeRange.end.seconds - sourceStartSeconds
                )
                guard sourceStartSeconds.isFinite,
                      destinationStartSeconds.isFinite,
                      availableSeconds.isFinite,
                      availableSeconds > 0 else {
                    throw CaptureError.captureFailed("The audio does not overlap the PiP video range.")
                }
                audioSourceRange = CMTimeRange(
                    start: CMTime(seconds: sourceStartSeconds, preferredTimescale: timescale),
                    duration: CMTime(seconds: availableSeconds, preferredTimescale: timescale)
                )
                audioDestinationStart = CMTime(
                    seconds: destinationStartSeconds,
                    preferredTimescale: timescale
                )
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
        ) else { throw CaptureError.captureFailed("The PiP video track could not be created.") }
        try mainTrack.insertTimeRange(mainSourceRange, of: mainSource, at: .zero)
        try subTrack.insertTimeRange(subSourceRange, of: subSource, at: .zero)

        if let audioSource, let audioSourceRange,
           let audioTrack = composition.addMutableTrack(
               withMediaType: .audio,
               preferredTrackID: kCMPersistentTrackID_Invalid
           ) {
            try audioTrack.insertTimeRange(audioSourceRange, of: audioSource, at: audioDestinationStart)
        }

        let mainSize = try await mainSource.load(.naturalSize)
        let mainTransform = try await mainSource.load(.preferredTransform)
        let subSize = try await subSource.load(.naturalSize)
        let subTransform = try await subSource.load(.preferredTransform)
        let displayRect = CGRect(origin: .zero, size: mainSize).applying(mainTransform).standardized
        // PIPBG1003A: Keep the selected main source's display raster. The
        // previous bounded canvas reduced high-resolution main recordings to
        // fit the smaller inset, which made the composed export lower quality.
        guard displayRect.width.isFinite, displayRect.height.isFinite,
              displayRect.width >= 2, displayRect.height >= 2 else {
            throw CaptureError.captureFailed("PiP source dimensions are invalid; preserving the captured inputs.")
        }
        let renderSize = CGSize(
            width: max(2, floor(abs(displayRect.width) / 2) * 2),
            height: max(2, floor(abs(displayRect.height) / 2) * 2)
        )
        let mainFormatDescriptions = try await mainSource.load(.formatDescriptions)
        guard let mainFormatDescription = mainFormatDescriptions.first else {
            throw CaptureError.captureFailed("The output format of the selected main camera could not be read.")
        }
        let mainFormatExtensions = CMFormatDescriptionGetExtensions(mainFormatDescription) as NSDictionary? ?? [:]
        let mainTransferFunction = mainFormatExtensions[
            kCMFormatDescriptionExtension_TransferFunction
        ] as? String
        let sourceEstimatedBitRate = try await mainSource.load(.estimatedDataRate)
        let mainLookProfile = CameraVideoColorProfile.read(from: mainFormatDescription)
        let subLookProfile = CameraVideoColorProfile.read(from: try await subSource.load(.formatDescriptions).first)
        let instruction = DualCapturePiPInstruction(
            timeRange: CMTimeRange(start: .zero, duration: duration),
            mainTrackID: mainTrack.trackID,
            subTrackID: subTrack.trackID,
            mainTransform: mainTransform,
            subTransform: subTransform,
            mainNaturalSize: mainSize,
            subNaturalSize: subSize,
            configuration: startConfiguration,
            renderSize: renderSize,
            usesSoftwareRenderer: usesSoftwareRenderer,
            hudContext: resolvedHUDContext,
            configurationTimeline: configurationTimeline,
            timelineOriginSeconds: compositionTimelineOriginSeconds,
            mainTransferFunction: mainTransferFunction,
            frameLook: look.map { item in
                Self.frameLook(
                    item: item, intensity: lookIntensity, sensor: metadataSnapshot?.sensorContext,
                    mainProfile: mainLookProfile, subProfile: subLookProfile
                )
            }
        )
        let isHDRSource = CompositedVideoWriter.isHDR(mainFormatDescription)
        // REVTOP1027: iOS 26 `Configuration` value replaces the deprecated mutable composition.
        var compositionConfiguration = AVVideoComposition.Configuration()
        compositionConfiguration.customVideoCompositorClass = isHDRSource
            ? DualCapturePiPHDRCompositor.self
            : DualCapturePiPCompositor.self
        compositionConfiguration.instructions = [instruction]
        compositionConfiguration.renderSize = renderSize
        compositionConfiguration.colorPrimaries = mainFormatExtensions[
            kCMFormatDescriptionExtension_ColorPrimaries
        ] as? String
        compositionConfiguration.colorTransferFunction = mainTransferFunction
        compositionConfiguration.colorYCbCrMatrix = mainFormatExtensions[
            kCMFormatDescriptionExtension_YCbCrMatrix
        ] as? String
        compositionConfiguration.perFrameHDRDisplayMetadataPolicy = isHDRSource ? .generate : .propagate
        let nominalRate = try await mainSource.load(.nominalFrameRate)
        compositionConfiguration.frameDuration = nominalRate.isFinite && nominalRate > 0
            ? CMTime(seconds: 1 / Double(nominalRate), preferredTimescale: 60_000)
            : CMTime(value: 1, timescale: 30)
        let videoComposition = AVVideoComposition(configuration: compositionConfiguration)

        let directory = frontURL.deletingLastPathComponent()
        let outputURL = directory.appendingPathComponent("pip.mov")
        try? FileManager.default.removeItem(at: outputURL)
        var metadataFields = [
            "outputRole": "pip",
            "pipMainRole": startConfiguration.mainPane.rawValue,
            "pipMask": (startConfiguration.pipMask ?? .roundedRectangle).rawValue
        ]
        if let hudContext = resolvedHUDContext {
            metadataFields["rideHUDStyle"] = hudContext.style.rawValue
            metadataFields["rideHUDTelemetrySampleCount"] = String(hudContext.timeline.samples.count)
            metadataFields["rideHUDCommonStartSeconds"] = String(hudContext.commonStartSeconds)
            metadataFields["rideHUDUnits"] = hudContext.measurementSystem.rawValue
            metadataFields["pipHUDComposited"] = "true"
        }
        metadataFields["pipSourceCodec"] = String(CMFormatDescriptionGetMediaSubType(mainFormatDescription))
        if let sourceBits = mainFormatExtensions[kCMFormatDescriptionExtension_BitsPerComponent] as? NSNumber {
            metadataFields["pipSourceBitsPerComponent"] = sourceBits.stringValue
        }
        let sourceEstimatedBitRateValue = sourceEstimatedBitRate.isFinite
            ? max(0, Int(sourceEstimatedBitRate.rounded()))
            : 0
        metadataFields["pipSourceEstimatedBitRate"] = String(sourceEstimatedBitRateValue)
        if let requestedBitRate, requestedBitRate > 0 {
            metadataFields["pipRequestedBitRate"] = String(requestedBitRate)
        }
        let exportMetadata = metadataSnapshot?.addingMediaFields(metadataFields)
            .settingColorReference(nil).quickTimeMetadataItems ?? []   // COLORREF1118: two cameras, no single matrix
        do {
            try await CompositedVideoWriter.export(
                composition: composition,
                videoComposition: videoComposition,
                mainVideoTrack: mainSource,
                duration: duration,
                outputURL: outputURL,
                metadata: exportMetadata,
                requestedBitRate: requestedBitRate,
                progress: onProgress,
                diagnostics: { stage, fields in
                    CameraDiagnostics.shared.record("pip_export_" + stage, fields: fields)
                }
            )
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            // FINREV1003: keep the app's capture-error contract at the package boundary.
            if let exportError = error as? CompositedVideoWriter.ExportError {
                throw CaptureError.captureFailed(exportError.message)
            }
            throw error
        }
        try Task.checkCancellation()
        if resolvedHUDContext?.mapSnapshots?.hasReadbackFailure == true {
            try? FileManager.default.removeItem(at: outputURL)
            throw CaptureError.captureFailed(
                resolvedHUDContext?.mapSnapshots?.readbackFailure?.localizedDescription
                    ?? "Ride HUD map cache readback failed"
            )
        }
        let outputAsset = AVURLAsset(url: outputURL)
        guard try await !outputAsset.loadTracks(withMediaType: .video).isEmpty else {
            throw CaptureError.captureFailed("PiP result video validation failed.")
        }
        return outputURL
    }

    /// OUTDEF1103: the same per-frame look as `CameraLUTVideoProcessor`, for each camera before composition.
    nonisolated private static func frameLook(
        item: CameraLUTItem,
        intensity: Double,
        sensor: CameraLUTSensorContext?,
        mainProfile: CameraVideoColorProfile,
        subProfile: CameraVideoColorProfile
    ) -> DualCapturePiPFrameLook {
        let amount = min(max(intensity, 0), 1)
        let cube = CameraLUTRenderer.prepareCubeData(for: item)
        let usesFaces = CameraFaceGuardEnabled.for(item)
        let mainFaces = usesFaces ? CameraFaceRegionTracker(interval: 0.2) : nil
        let subFaces = usesFaces ? CameraFaceRegionTracker(interval: 0.2) : nil
        return { image, isMain, seconds in
            let tracker = isMain ? mainFaces : subFaces
            let faces = tracker?.faces(in: image, at: seconds) ?? []
            return CameraLUTRenderer.filteredImage(
                image.clampedToExtent(),
                item: item,
                intensity: amount,
                colorContract: (isMain ? mainProfile : subProfile).colorContract,
                preparedCubeData: cube,
                canvas: image.extent,
                faces: faces,
                faceColors: faces.isEmpty ? nil : tracker?.latestColors,
                sensor: sensor,
                recipeTable: .required,
                division: .off   // LUTSOKCHO1130: frames are not divided
            )?.cropped(to: image.extent) ?? image
        }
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
        offsetsFromCommonStart: [Double],
        finalMixAudioOffsetFromCommonStart: Double? = nil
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
            : (finalMixAudioOffsetFromCommonStart ?? 0)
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

    /// PIPBG1003A: A large inset must not reduce the selected main raster.
    nonisolated static func boundedRenderSize(
        main: CGSize,
        sub: CGSize,
        pipRect: MultiCamPreviewNormalizedRect,
        mask: MultiCamPreviewMask = .roundedRectangle,
        referenceCanvasAspectRatio: CGFloat? = nil
    ) -> CGSize? {
        guard main.width.isFinite, main.height.isFinite, sub.width.isFinite, sub.height.isFinite,
              main.width >= 2, main.height >= 2, sub.width >= 2, sub.height >= 2 else { return nil }
        return evenSize(main)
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

final class DualCapturePiPInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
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
    let hudContext: RideHUDVideoCompositingContext?
    let configurationTimeline: [PiPVideoLayoutSample]
    let timelineOriginSeconds: Double
    let mainTransferFunction: String?
    let frameLook: DualCapturePiPFrameLook?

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
        usesSoftwareRenderer: Bool,
        hudContext: RideHUDVideoCompositingContext?,
        configurationTimeline: [PiPVideoLayoutSample],
        timelineOriginSeconds: Double,
        mainTransferFunction: String?,
        frameLook: DualCapturePiPFrameLook? = nil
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
        self.hudContext = hudContext
        self.configurationTimeline = configurationTimeline
        self.timelineOriginSeconds = timelineOriginSeconds
        self.mainTransferFunction = mainTransferFunction
        self.frameLook = frameLook
        self.requiredSourceTrackIDs = [NSNumber(value: mainTrackID), NSNumber(value: subTrackID)]
    }
}

typealias DualCapturePiPFrameLook = @Sendable (_ image: CIImage, _ isMain: Bool, _ seconds: Double) -> CIImage

class DualCapturePiPCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    class var outputPixelFormat: OSType { kCVPixelFormatType_32BGRA }
    // REVTOP1027: plain `OSType` values bridge to the same NSNumber array and are Sendable.
    let sourcePixelBufferAttributes: [String: any Sendable]? = [
        kCVPixelBufferPixelFormatTypeKey as String: [
            kCVPixelFormatType_32BGRA,
            kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        ] as [OSType]
    ]
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [kCVPixelBufferPixelFormatTypeKey as String: Int(type(of: self).outputPixelFormat)]
    }
    var supportsHDRSourceFrames: Bool { true }
    var supportsWideColorSourceFrames: Bool { true }
    // HWPATH-H3: shared contexts instead of two per processor.
    private let context = CameraGPUResources.context(.background)
    private let softwareContext = CameraGPUResources.context(.software)
    private let missingFrameLogLock = NSLock()
    private var didLogMissingFrame = false
    private var didLogFirstRender = false

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? DualCapturePiPInstruction else {
            recordMissingFrame(
                compositionSeconds: request.compositionTime.seconds,
                instructionMissing: true,
                destinationMissing: false,
                mainFrameMissing: false,
                subFrameMissing: false,
                mainTrackID: nil,
                subTrackID: nil
            )
            request.finish(with: CaptureError.captureFailed(
                "The PiP frame could not be composed. compositionTime=\(request.compositionTime.seconds), instructionMissing=true"
            ))
            return
        }
        let destination = request.renderContext.newPixelBuffer()
        let mainBuffer = request.sourceFrame(byTrackID: instruction.mainTrackID)
        let subBuffer = request.sourceFrame(byTrackID: instruction.subTrackID)
        guard let destination, let mainBuffer, let subBuffer else {
            let compositionSeconds = request.compositionTime.seconds
            let mainMissing = mainBuffer == nil
            let subMissing = subBuffer == nil
            let destinationMissing = destination == nil
            recordMissingFrame(
                compositionSeconds: compositionSeconds,
                instructionMissing: false,
                destinationMissing: destinationMissing,
                mainFrameMissing: mainMissing,
                subFrameMissing: subMissing,
                mainTrackID: instruction.mainTrackID,
                subTrackID: instruction.subTrackID
            )
            request.finish(with: CaptureError.captureFailed(
                "The PiP frame could not be composed. compositionTime=\(compositionSeconds), " +
                    "mainFrameMissing=\(mainMissing), subFrameMissing=\(subMissing), " +
                    "destinationMissing=\(destinationMissing)"
            ))
            return
        }
        let shouldLogFirstRender = missingFrameLogLock.withLock {
            if didLogFirstRender { return false }
            didLogFirstRender = true
            return true
        }
        let renderStarted = ProcessInfo.processInfo.systemUptime
        if shouldLogFirstRender {
            CameraDiagnostics.shared.record("pip_compositor_first_render_started", fields: [
                "width": String(Double(instruction.renderSize.width)), "height": String(Double(instruction.renderSize.height)),
                "software": String(instruction.usesSoftwareRenderer), "hud": String(instruction.hudContext != nil)
            ])
        }
        let compositionSeconds = request.compositionTime.seconds
        let commonTimelineSeconds = instruction.timelineOriginSeconds + compositionSeconds
        let frameConfiguration = PiPVideoLayoutSample.configuration(
            at: commonTimelineSeconds,
            samples: instruction.configurationTimeline,
            fallback: instruction.configuration
        )
        let swapsMainAndInset = frameConfiguration.mainPane != instruction.configuration.mainPane
        var gradedMain = CIImage(cvPixelBuffer: mainBuffer)
        var gradedSub = CIImage(cvPixelBuffer: subBuffer)
        if let frameLook = instruction.frameLook {
            gradedMain = frameLook(gradedMain, true, compositionSeconds)
            gradedSub = frameLook(gradedSub, false, compositionSeconds)
        }
        let mainImage = swapsMainAndInset ? gradedSub : gradedMain
        let subImage = swapsMainAndInset ? gradedMain : gradedSub
        let mainTransform = swapsMainAndInset ? instruction.subTransform : instruction.mainTransform
        let subTransform = swapsMainAndInset ? instruction.mainTransform : instruction.subTransform
        var output = Self.composeFrame(
            main: mainImage,
            sub: subImage,
            canvasExtent: CGRect(origin: .zero, size: instruction.renderSize),
            configuration: frameConfiguration,
            mainTransform: mainTransform,
            subTransform: subTransform
        )
        if let hudContext = instruction.hudContext,
           let overlay = hudContext.overlay(
               atMediaSeconds: compositionSeconds,
               sourceExtent: output.extent
           ) {
            output = overlay.composited(over: output).cropped(to: output.extent)
        }
        let outputColorSpace: CGColorSpace?
        if instruction.mainTransferFunction == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String) {
            outputColorSpace = CGColorSpace(name: CGColorSpace.itur_2100_HLG)
        } else if instruction.mainTransferFunction == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String) {
            outputColorSpace = CGColorSpace(name: CGColorSpace.itur_2100_PQ)
        } else {
            outputColorSpace = CGColorSpaceCreateDeviceRGB()
        }
        (instruction.usesSoftwareRenderer ? softwareContext : context).render(
            output,
            to: destination,
            bounds: CGRect(origin: .zero, size: instruction.renderSize),
            colorSpace: outputColorSpace
        )
        request.finish(withComposedVideoFrame: destination)
        if shouldLogFirstRender {
            CameraDiagnostics.shared.record("pip_compositor_first_render_completed", fields: [
                "milliseconds": String((ProcessInfo.processInfo.systemUptime - renderStarted) * 1_000)
            ])
        }
    }

    private func recordMissingFrame(
        compositionSeconds: Double,
        instructionMissing: Bool,
        destinationMissing: Bool,
        mainFrameMissing: Bool,
        subFrameMissing: Bool,
        mainTrackID: CMPersistentTrackID?,
        subTrackID: CMPersistentTrackID?
    ) {
        missingFrameLogLock.lock()
        let shouldRecord = !didLogMissingFrame
        didLogMissingFrame = true
        missingFrameLogLock.unlock()
        guard shouldRecord else { return }
        CameraDiagnostics.shared.record("pip_compositor_frame_unavailable", fields: [
            "composition_time_seconds": String(format: "%.6f", compositionSeconds),
            "instruction_missing": String(instructionMissing),
            "destination_missing": String(destinationMissing),
            "main_frame_missing": String(mainFrameMissing),
            "sub_frame_missing": String(subFrameMissing),
            "main_track_id": mainTrackID.map(String.init) ?? "none",
            "sub_track_id": subTrackID.map(String.init) ?? "none"
        ])
    }

    static func composeFrame(
        main: CIImage,
        sub: CIImage,
        canvasExtent: CGRect,
        configuration: MultiCamPreviewConfiguration,
        mainTransform: CGAffineTransform = .identity,
        subTransform: CGAffineTransform = .identity
    ) -> CIImage {
        let canvas = canvasExtent
        let mainImage = aspectFill(
            oriented(main, transform: mainTransform),
            into: canvas
        )
        let maskKind = configuration.pipMask ?? .roundedRectangle
        let orientedSub = oriented(sub, transform: subTransform)
        let subAspectRatio = orientedSub.extent.width / max(orientedSub.extent.height, 1)
        let normalized = configuration.pipRect.clamped(minimumSize: .zero)
        let resolvedFrame = PiPLayoutGeometry.resolvedFrame(
            normalizedRect: CGRect(x: normalized.x, y: normalized.y,
                                   width: normalized.width, height: normalized.height),
            in: canvas,
            isCircle: maskKind == .circle,
            outputAspectRatio: subAspectRatio,
            referenceCanvasAspectRatio: configuration.pipReferenceCanvasAspectRatio
        )
        // PiPLayoutGeometry follows UIKit's top-left origin; Core Image uses bottom-left.
        let pipRect = CGRect(
            x: resolvedFrame.minX,
            y: canvas.maxY - resolvedFrame.maxY,
            width: resolvedFrame.width,
            height: resolvedFrame.height
        ).intersection(canvas)
        guard pipRect.width > 1, pipRect.height > 1 else { return mainImage }
        let subImage = aspectFill(orientedSub, into: pipRect)
        let radius = maskKind == .circle
            ? min(pipRect.width, pipRect.height) / 2
            : min(CGFloat(configuration.pipCornerRadius), min(pipRect.width, pipRect.height) / 2)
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

final class DualCapturePiPHDRCompositor: DualCapturePiPCompositor, @unchecked Sendable {
    override class var outputPixelFormat: OSType { kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange }
}
