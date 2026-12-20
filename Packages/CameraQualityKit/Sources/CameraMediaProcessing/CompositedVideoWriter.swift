@preconcurrency import AVFoundation
import CameraQualityCore
import CoreMedia
import CoreImage
import Foundation
import VideoToolbox

/// The reader outputs and writer inputs have single-worker ownership: the video
/// task alone reads/appends video, and the audio task alone reads/appends audio.
/// AVFoundation objects cross the task boundary only through this owner; shared
/// writer/reader status is observed read-only while each input is independently fed.
private final class CompositedWriterStreams: @unchecked Sendable {
    let reader: AVAssetReader
    let writer: AVAssetWriter
    let videoOutput: AVAssetReaderOutput
    let grade: CompositedVideoWriter.FrameGrade?
    let videoInput: AVAssetWriterInput
    let videoAdaptor: AVAssetWriterInputPixelBufferAdaptor
    let audioOutput: AVAssetReaderTrackOutput?
    let audioInput: AVAssetWriterInput?
    let progress: (@Sendable (Double) -> Void)?
    let diagnostics: (@Sendable (String, [String: String]) -> Void)?
    let duration: CMTime
    /// TLHANG1111: false for work the stopping take itself waits on; holding it for capture would never end.
    let holdsForCapture: Bool

    private let audioCountLock = NSLock()
    private var writtenAudioSamples = 0

    init(
        reader: AVAssetReader,
        writer: AVAssetWriter,
        videoOutput: AVAssetReaderOutput,
        grade: CompositedVideoWriter.FrameGrade?,
        videoInput: AVAssetWriterInput,
        videoAdaptor: AVAssetWriterInputPixelBufferAdaptor,
        audioOutput: AVAssetReaderTrackOutput?,
        audioInput: AVAssetWriterInput?,
        duration: CMTime,
        progress: (@Sendable (Double) -> Void)?,
        diagnostics: (@Sendable (String, [String: String]) -> Void)?,
        holdsForCapture: Bool = true
    ) {
        self.holdsForCapture = holdsForCapture
        self.reader = reader
        self.writer = writer
        self.videoOutput = videoOutput
        self.grade = grade
        self.videoInput = videoInput
        self.videoAdaptor = videoAdaptor
        self.audioOutput = audioOutput
        self.audioInput = audioInput
        self.duration = duration
        self.progress = progress
        self.diagnostics = diagnostics
    }

    func recordAudioSample() -> Int {
        audioCountLock.lock()
        defer { audioCountLock.unlock() }
        writtenAudioSamples += 1
        return writtenAudioSamples
    }

    var audioSampleCount: Int {
        audioCountLock.lock()
        defer { audioCountLock.unlock() }
        return writtenAudioSamples
    }
}

/// FINREV1003: One reader/writer pass for PiP plus HUD. It keeps the selected
/// main camera's codec, canvas, nominal cadence, color tags and estimated rate;
/// compressed audio samples pass through without a second audio encode.
/// QUEUEHOLD1102 (user: the save queue never gets through): exports written here hold still while the
/// camera records and carry on from the same frame, instead of being cancelled and started over. A user
/// who keeps shooting then still sees the queue go down between takes.
public enum CompositedExportPause {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var gate: (@Sendable () -> Bool)?
    nonisolated(unsafe) private static var active = 0

    /// `shouldHold` is read between frames.
    public static func install(_ shouldHold: @escaping @Sendable () -> Bool) {
        lock.withLock { gate = shouldHold }
    }

    /// Whether a running export can hold still, so that nothing needs cancelling for the camera.
    public static var hasPausableExport: Bool { lock.withLock { active > 0 } }

    static func began() { lock.withLock { active += 1 } }
    static func ended() { lock.withLock { active -= 1 } }

    /// Waits while the camera needs the hardware; returns how long it waited.
    static func holdIfNeeded(diagnostics: (@Sendable (String, [String: String]) -> Void)?) async throws {
        guard let gate = lock.withLock({ gate }), gate() else { return }
        let started = ProcessInfo.processInfo.systemUptime
        diagnostics?("export_paused_for_capture", [:])
        while gate() {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(100))
        }
        diagnostics?("export_resumed_after_capture", [
            "paused_ms": String(Int((ProcessInfo.processInfo.systemUptime - started) * 1000))
        ])
    }
}

public enum CompositedVideoWriter {
    /// A full-frame, single-track grade. The caller supplies the same graph as its composition fallback.
    public struct FrameGrade: @unchecked Sendable {
        let context: CIContext
        let filter: @Sendable (CIImage, CMTime) -> CIImage?
        fileprivate var orientation: CGImagePropertyOrientation = .up
        public init(context: CIContext, filter: @escaping @Sendable (CIImage, CMTime) -> CIImage?) {
            self.context = context
            self.filter = filter
        }
    }

    // Only uncropped, unscaled camera rasters. AV track transforms use a top-left origin.
    static func orientation(_ transform: CGAffineTransform, size: CGSize, output: CGSize) -> CGImagePropertyOrientation? {
        let mapped = CGRect(origin: .zero, size: size).applying(transform)
        guard abs(mapped.minX) < 0.001, abs(mapped.minY) < 0.001,
              abs(mapped.width - output.width) < 0.001, abs(mapped.height - output.height) < 0.001 else { return nil }
        switch (transform.a, transform.b, transform.c, transform.d) {
        case (1, 0, 0, 1): return .up
        case (0, 1, -1, 0): return .right
        case (-1, 0, 0, -1): return .down
        case (0, -1, 1, 0): return .left
        default: return nil
        }
    }

    public struct ExportError: LocalizedError, Sendable {
        public let message: String
        public var errorDescription: String? { message }
        public init(_ message: String) { self.message = message }
    }

    /// GRIDNIGHT1112 (crash loop on iPhone 18, iOS 27): `AVAssetWriterInput` throws an Objective-C exception, which
    /// Swift cannot catch, when the colour dictionary has some but not all of primaries, transfer function and
    /// matrix ("must contain all three color keys"). A source missing one of them (a synthetic clip, Apple Log 2,
    /// which has no transfer function) then aborted the app, and the queued export ran again on every launch.
    /// The tags are passed only when all three are known; otherwise the writer keeps the source's own tagging.
    public static func writerColorProperties(sourceExtensions extensions: NSDictionary) -> [String: String]? {
        guard let primaries = extensions[kCMFormatDescriptionExtension_ColorPrimaries] as? String,
              let transfer = extensions[kCMFormatDescriptionExtension_TransferFunction] as? String,
              let matrix = extensions[kCMFormatDescriptionExtension_YCbCrMatrix] as? String else { return nil }
        return [AVVideoColorPrimariesKey: primaries, AVVideoTransferFunctionKey: transfer, AVVideoYCbCrMatrixKey: matrix]
    }

    /// LOGFILM1122: the writer's colour dictionary for a take's plan. A take that keeps its source's picture
    /// (an original recorded for monitoring, a look graded in the source's own encoding) passes the source's
    /// tags through; a look baked out of Apple Log writes the plan's three tags, never the source's.
    public static func writerColorProperties(
        sourceExtensions extensions: NSDictionary, tagging: CameraVideoLookRecordingPlan.FileTagging
    ) -> [String: String]? {
        switch tagging {
        case .keepsSource:
            writerColorProperties(sourceExtensions: extensions)
        case .writes(let tags):
            [AVVideoColorPrimariesKey: tags.colorPrimaries, AVVideoTransferFunctionKey: tags.transferFunction,
             AVVideoYCbCrMatrixKey: tags.yCbCrMatrix]
        }
    }

    public static func isHDR(_ formatDescription: CMFormatDescription) -> Bool {
        let extensions = CMFormatDescriptionGetExtensions(formatDescription) as NSDictionary? ?? [:]
        guard let transferFunction = extensions[kCMFormatDescriptionExtension_TransferFunction] as? String else {
            return false
        }
        return transferFunction == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
            || transferFunction == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String)
    }

    public static func export(
        composition: AVAsset,
        videoComposition: AVVideoComposition,
        mainVideoTrack: AVAssetTrack,
        duration: CMTime,
        outputURL: URL,
        metadata: [AVMetadataItem],
        requestedBitRate: Int?,
        keepsSourceQuality: Bool = false,   // SAVEHW1101: a 10-bit SDR source stays 10-bit, the rate is held
        progress: (@Sendable (Double) -> Void)?,
        diagnostics: (@Sendable (String, [String: String]) -> Void)? = nil,
        holdsForCapture: Bool = true,   // TLHANG1111: false for a crop the stopping take waits on
        fileTagging: CameraVideoLookRecordingPlan.FileTagging = .keepsSource,   // LOGFILM1122
        frameGrade: FrameGrade? = nil
    ) async throws {
        // An export that never holds is not a pausable export for the camera to rely on.
        if holdsForCapture { CompositedExportPause.began() }
        defer { if holdsForCapture { CompositedExportPause.ended() } }
        let descriptions = try await mainVideoTrack.load(.formatDescriptions)
        guard let sourceFormat = descriptions.first else {
            throw ExportError("The output format of the selected main camera could not be read.")
        }
        let codec: AVVideoCodecType
        switch CMFormatDescriptionGetMediaSubType(sourceFormat) {
        case kCMVideoCodecType_H264: codec = .h264
        case kCMVideoCodecType_HEVC: codec = .hevc
        default:
            throw ExportError("The composite encoder does not support the codec of the selected main camera.")
        }
        let extensions = CMFormatDescriptionGetExtensions(sourceFormat) as NSDictionary? ?? [:]
        let transferFunction = extensions[kCMFormatDescriptionExtension_TransferFunction] as? String
        let isTenBit = keepsSourceQuality && codec == .hevc
            && (extensions[kCMFormatDescriptionExtension_BitsPerComponent] as? NSNumber)?.intValue == 10
        let isHDR = isHDR(sourceFormat)
        let pixelFormat = isHDR || isTenBit
            ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            : kCVPixelFormatType_32BGRA

        let reader = try AVAssetReader(asset: composition)
        reader.timeRange = CMTimeRange(start: .zero, duration: duration)
        let videoTracks = try await composition.loadTracks(withMediaType: .video)
        guard !videoTracks.isEmpty else {
            throw ExportError("The PiP composite input has no video track.")
        }
        let videoOutput: AVAssetReaderOutput
        var grade: FrameGrade?
        if var candidate = frameGrade, keepsSourceQuality, !isTenBit, !isHDR,
           videoTracks.count == 1, descriptions.count == 1,
           transferFunction == AVVideoTransferFunction_ITU_R_709_2,
           extensions[kCMFormatDescriptionExtension_ColorPrimaries] as? String == AVVideoColorPrimaries_ITU_R_709_2,
           extensions[kCMFormatDescriptionExtension_YCbCrMatrix] as? String == AVVideoYCbCrMatrix_ITU_R_709_2,
           let orientation = orientation(try await mainVideoTrack.load(.preferredTransform),
                                         size: try await mainVideoTrack.load(.naturalSize), output: videoComposition.renderSize) {
            candidate.orientation = orientation
            grade = candidate
            let format = (extensions[kCMFormatDescriptionExtension_FullRangeVideo] as? Bool) == true
                ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            videoOutput = AVAssetReaderTrackOutput(track: mainVideoTrack,
                outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: Int(format)])
            diagnostics?("direct_grade", ["orientation": String(orientation.rawValue)])
        } else {
            if frameGrade != nil {
                diagnostics?("grade_composition", ["ten": String(isTenBit), "hdr": String(isHDR),
                    "formats": String(descriptions.count), "tracks": String(videoTracks.count)])
            }
            let composed = AVAssetReaderVideoCompositionOutput(videoTracks: videoTracks,
                videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: Int(pixelFormat)])
            composed.videoComposition = videoComposition
            videoOutput = composed
        }
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else {
            throw ExportError("The PiP video reader output could not be added.")
        }
        reader.add(videoOutput)

        let audioTrack = try await composition.loadTracks(withMediaType: .audio).first
        let audioOutput: AVAssetReaderTrackOutput?
        let audioInput: AVAssetWriterInput?
        if let audioTrack {
            let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else {
                throw ExportError("The PiP audio reader output could not be added.")
            }
            reader.add(output)
            audioOutput = output
            let audioDescriptions = try await audioTrack.load(.formatDescriptions)
            let input = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: nil,
                sourceFormatHint: audioDescriptions.first
            )
            input.expectsMediaDataInRealTime = false
            audioInput = input
        } else {
            audioOutput = nil
            audioInput = nil
        }

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        writer.metadata = metadata
        let estimatedDataRate = try await mainVideoTrack.load(.estimatedDataRate)
        let nominalRate = try await mainVideoTrack.load(.nominalFrameRate)
        var compression: [String: Any] = [:]
        if isTenBit, !isHDR { compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel }
        // WRITERKEY1121: an H.264 source tagged HLG or PQ got the HEVC Main10 profile, which the H.264
        // writer input rejects with an Objective-C exception (a crash Swift cannot catch).
        if isHDR, codec == .hevc {
            compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel
            compression[kVTCompressionPropertyKey_HDRMetadataInsertionMode as String] = kVTHDRMetadataInsertionMode_Auto
        }
        let targetBitRate: Double
        if let requestedBitRate, requestedBitRate > 0 {
            targetBitRate = Double(requestedBitRate)
        } else {
            targetBitRate = Double(estimatedDataRate)
        }
        if targetBitRate.isFinite, targetBitRate > 0 {
            compression[AVVideoAverageBitRateKey] = Int(targetBitRate.rounded())
        }
        if nominalRate.isFinite, nominalRate > 0 {
            compression[AVVideoExpectedSourceFrameRateKey] = Int(nominalRate.rounded())
        }
        var videoSettings: [String: Any] = [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: Int(videoComposition.renderSize.width),
            AVVideoHeightKey: Int(videoComposition.renderSize.height)
        ]
        if !compression.isEmpty {
            videoSettings[AVVideoCompressionPropertiesKey] = compression
        }
        if let colorProperties = Self.writerColorProperties(sourceExtensions: extensions, tagging: fileTagging) {
            videoSettings[AVVideoColorPropertiesKey] = colorProperties
        } else if !extensions.allKeys.isEmpty {
            diagnostics?("composited_export_color_properties_omitted", [
                "primaries": extensions[kCMFormatDescriptionExtension_ColorPrimaries] as? String ?? "none",
                "transfer": transferFunction ?? "none",
                "matrix": extensions[kCMFormatDescriptionExtension_YCbCrMatrix] as? String ?? "none"
            ])
        }
        guard videoComposition.renderSize.width >= 1, videoComposition.renderSize.height >= 1,
              writer.canApply(outputSettings: videoSettings, forMediaType: .video) else {
            throw ExportError("The composite encoder does not support these video settings.")
        }
        let videoInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: videoSettings,
            sourceFormatHint: sourceFormat
        )
        // SAVEHW1101: in offline mode the encoder treats the average rate as a ceiling and stayed at
        // 8 Mbps of a 21 Mbps source. The capture encoder's mode holds the rate; frames still wait for
        // `isReadyForMoreMediaData`, so nothing is dropped.
        videoInput.expectsMediaDataInRealTime = keepsSourceQuality
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: Int(pixelFormat),
                kCVPixelBufferWidthKey as String: Int(videoComposition.renderSize.width),
                kCVPixelBufferHeightKey as String: Int(videoComposition.renderSize.height),
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]
        )
        guard writer.canAdd(videoInput) else {
            throw ExportError("The PiP video writer input could not be added.")
        }
        writer.add(videoInput)
        if let audioInput {
            guard writer.canAdd(audioInput) else {
                throw ExportError("The PiP audio writer input could not be added.")
            }
            writer.add(audioInput)
        }
        guard writer.startWriting() else {
            throw writer.error ?? ExportError("The PiP writer could not be started.")
        }
        guard reader.startReading() else {
            writer.cancelWriting()
            throw reader.error ?? ExportError("The PiP reader could not be started.")
        }
        writer.startSession(atSourceTime: .zero)
        diagnostics?("writer_started", ["duration_seconds": String(duration.seconds),
            "width": String(Double(videoComposition.renderSize.width)), "height": String(Double(videoComposition.renderSize.height)),
            "audio": String(audioInput != nil), "codec": codec.rawValue])

        let streams = CompositedWriterStreams(
            reader: reader,
            writer: writer,
            videoOutput: videoOutput,
            grade: grade,
            videoInput: videoInput,
            videoAdaptor: adaptor,
            audioOutput: audioOutput,
            audioInput: audioInput,
            duration: duration,
            progress: progress,
            diagnostics: diagnostics,
            holdsForCapture: holdsForCapture
        )
        do {
            try await withTaskCancellationHandler {
                try await withThrowingTaskGroup(of: Void.self) { group in
                    group.addTask { try await Self.writeVideo(from: streams) }
                    if streams.audioOutput != nil, streams.audioInput != nil {
                        group.addTask { try await Self.writeAudio(from: streams) }
                    }
                    do {
                        // Observe the first failed stream immediately. Waiting for
                        // every child before throwing can strand its peer in writer
                        // back-pressure after one input has already failed.
                        while let _ = try await group.next() {}
                    } catch {
                        group.cancelAll()
                        streams.reader.cancelReading()
                        streams.writer.cancelWriting()
                        throw error
                    }
                }
                guard streams.reader.status == .completed else {
                    throw streams.reader.error ?? ExportError("The PiP reader did not complete.")
                }
                try Task.checkCancellation()
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    diagnostics?("writer_finishing", [:])
                    streams.writer.finishWriting {
                        if streams.writer.status == .completed {
                            continuation.resume()
                        } else {
                            continuation.resume(throwing: streams.writer.error ?? ExportError("The PiP file could not be finalized."))
                        }
                    }
                }
                streams.progress?(1)
            } onCancel: {
                streams.reader.cancelReading()
                streams.writer.cancelWriting()
            }
        } catch {
            streams.reader.cancelReading()
            streams.writer.cancelWriting()
            throw error
        }
    }

    /// SAVEHW1101 (CRITFL1005): an export preset picks its own rate and raster limit (7 Mbps for a
    /// 22 Mbps take, 3840 wide for 4032). This keeps the source's rate per pixel, the composition's
    /// raster and the source's bit depth. Returns false, with nothing left at `outputURL`, when the
    /// asset does not fit (several video or audio tracks, a codec other than HEVC or H.264) or the
    /// writer failed; the caller then uses its preset. Cancellation throws.
    public static func exportKeepingSourceQuality(
        asset: AVAsset,
        videoComposition: AVVideoComposition,
        outputURL: URL,
        metadata: [AVMetadataItem],
        diagnostics: (@Sendable (String, [String: String]) -> Void)? = nil,
        holdsForCapture: Bool = true,
        frameGrade: FrameGrade? = nil
    ) async throws -> Bool {
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard videoTracks.count == 1, let track = videoTracks.first,
              try await asset.loadTracks(withMediaType: .audio).count <= 1 else { return false }
        let started = ProcessInfo.processInfo.systemUptime
        do {
            let (rate, naturalSize, transform, duration) = try await (
                track.load(.estimatedDataRate), track.load(.naturalSize), track.load(.preferredTransform), asset.load(.duration))
            // A crop keeps the bits per pixel; rotation does not change the area.
            let sourceArea = abs(naturalSize.applying(transform).width * naturalSize.applying(transform).height)
            let outputArea = videoComposition.renderSize.width * videoComposition.renderSize.height
            let share = sourceArea > 0 && outputArea > 0 ? min(1, Double(outputArea / sourceArea)) : 1
            try await export(
                composition: asset, videoComposition: videoComposition, mainVideoTrack: track, duration: duration,
                outputURL: outputURL, metadata: metadata, requestedBitRate: Int(Double(rate) * share),
                // TLHANG1111: the inner export's pause and frame records, to see a hold during the stop.
                keepsSourceQuality: true, progress: nil, diagnostics: diagnostics, holdsForCapture: holdsForCapture,
                frameGrade: frameGrade)
            diagnostics?("export_source_quality", [
                "duration_ms": String(Int((ProcessInfo.processInfo.systemUptime - started) * 1000)),
                "source_bit_rate": String(Int(rate)), "target_bit_rate": String(Int(Double(rate) * share))
            ])
            return true
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            if frameGrade != nil {
                diagnostics?("direct_grade_retry", ["reason": (error as? ExportError)?.message ?? String((error as NSError).code)])
                return try await exportKeepingSourceQuality(asset: asset, videoComposition: videoComposition,
                    outputURL: outputURL, metadata: metadata, diagnostics: diagnostics, holdsForCapture: holdsForCapture)
            }
            diagnostics?("export_source_quality_failed", ["error": error.localizedDescription])
            return false
        }
    }

    private static func writeVideo(from streams: CompositedWriterStreams) async throws {
        let clock = ContinuousClock()
        let startedAt = clock.now
        var lastProgressAt = clock.now
        var lastDiagnosticAt = clock.now
        var readDuration: Duration = .zero
        var waitDuration: Duration = .zero
        var appendDuration: Duration = .zero
        var videoFrames = 0
        streams.diagnostics?("before_first_video_read", [:])
        // Queue at most two full-size renders. Hold each decoder surface until its GPU work finishes.
        var pending: [(CIRenderTask?, CVPixelBuffer, CVPixelBuffer, CMTime)] = []
        var finished = false
        defer { for entry in pending { _ = try? entry.0?.waitUntilCompleted() } }
        while true {
            try Task.checkCancellation()
            if streams.holdsForCapture { try await CompositedExportPause.holdIfNeeded(diagnostics: streams.diagnostics) }
            let readStart = clock.now
            if !finished, let sample = streams.videoOutput.copyNextSampleBuffer() {
                guard let source = CMSampleBufferGetImageBuffer(sample) else {
                    throw ExportError("The video frame has no pixel buffer.")
                }
                let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                if let grade = streams.grade {
                    guard let pool = streams.videoAdaptor.pixelBufferPool else { throw ExportError("Missing video pool.") }
                    var buffer: CVPixelBuffer?
                    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let output = buffer,
                          let space = CGColorSpace(name: CGColorSpace.itur_709) else {
                        throw ExportError("Cannot resolve the source color space or frame buffer.")
                    }
                    let task = try autoreleasepool { () throws -> CIRenderTask in
                        let input = CIImage(cvPixelBuffer: source, options: [.colorSpace: space]).oriented(grade.orientation)
                        guard input.extent == CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(output), height: CVPixelBufferGetHeight(output)),
                              let result = grade.filter(input, pts) else { throw ExportError("Cannot grade this frame.") }
                        let destination = CIRenderDestination(pixelBuffer: output)
                        destination.colorSpace = space
                        return try grade.context.startTask(toRender: result, from: input.extent, to: destination, at: .zero)
                    }
                    pending.append((task, source, output, pts))
                    if pending.count < 2 { continue }
                } else {
                    pending.append((nil, source, source, pts))
                }
            } else { finished = true }
            guard !pending.isEmpty else { break }
            _ = try pending[0].0?.waitUntilCompleted()
            let (_, _, imageBuffer, presentationTime) = pending.removeFirst()
            readDuration += readStart.duration(to: clock.now)
            if videoFrames == 0 { streams.diagnostics?("first_video_read", [:]) }
            let waitStart = clock.now
            var waitLogged = false
            while !streams.videoInput.isReadyForMoreMediaData {
                try Task.checkCancellation()
                if streams.writer.status == .failed || streams.writer.status == .cancelled {
                    throw streams.writer.error ?? ExportError("PiP video writer stopped accepting frames.")
                }
                if !waitLogged, waitStart.duration(to: clock.now) >= .seconds(1) {
                    streams.diagnostics?("video_back_pressure", [
                        "video_frames": String(videoFrames),
                        "audio_samples": String(streams.audioSampleCount)
                    ])
                    waitLogged = true
                }
                try await Task.sleep(for: .milliseconds(2))
            }
            waitDuration += waitStart.duration(to: clock.now)
            let appendStart = clock.now
            guard streams.videoAdaptor.append(imageBuffer, withPresentationTime: presentationTime) else {
                throw streams.writer.error ?? ExportError("The PiP video frame could not be saved.")
            }
            appendDuration += appendStart.duration(to: clock.now)
            videoFrames += 1
            let now = clock.now
            if streams.duration.seconds > 0,
               presentationTime.isNumeric,
               lastProgressAt.duration(to: now) >= .milliseconds(100) {
                streams.progress?(min(0.99, max(0, presentationTime.seconds / streams.duration.seconds)))
                lastProgressAt = now
            }
            if lastDiagnosticAt.duration(to: now) >= .seconds(1) {
                streams.diagnostics?("frames_written", [
                    "video_frames": String(videoFrames),
                    "audio_samples": String(streams.audioSampleCount),
                    "pts_seconds": String(presentationTime.seconds)
                ])
                lastDiagnosticAt = now
            }
        }
        streams.videoInput.markAsFinished()
        streams.diagnostics?("video_read_complete", [
            "video_frames": String(videoFrames),
            "audio_samples": String(streams.audioSampleCount),
            "elapsed_seconds": durationSeconds(startedAt.duration(to: clock.now)),
            "sample_read_seconds": durationSeconds(readDuration),
            "writer_wait_seconds": durationSeconds(waitDuration),
            "append_seconds": durationSeconds(appendDuration)
        ])
    }

    private static func writeAudio(from streams: CompositedWriterStreams) async throws {
        guard let output = streams.audioOutput, let input = streams.audioInput else { return }
        let clock = ContinuousClock()
        let startedAt = clock.now
        var lastDiagnosticAt = clock.now
        var readDuration: Duration = .zero
        var waitDuration: Duration = .zero
        var appendDuration: Duration = .zero
        var audioSamples = 0
        streams.diagnostics?("before_first_audio_read", [:])
        while true {
            try Task.checkCancellation()
            if streams.holdsForCapture { try await CompositedExportPause.holdIfNeeded(diagnostics: nil) }
            let readStart = clock.now
            let nextSample = output.copyNextSampleBuffer()
            readDuration += readStart.duration(to: clock.now)
            guard let sample = nextSample else { break }
            let waitStart = clock.now
            var waitLogged = false
            while !input.isReadyForMoreMediaData {
                try Task.checkCancellation()
                if streams.writer.status == .failed || streams.writer.status == .cancelled {
                    throw streams.writer.error ?? ExportError("PiP audio writer stopped accepting samples.")
                }
                if !waitLogged, waitStart.duration(to: clock.now) >= .seconds(1) {
                    streams.diagnostics?("audio_back_pressure", ["audio_samples": String(audioSamples)])
                    waitLogged = true
                }
                try await Task.sleep(for: .milliseconds(2))
            }
            waitDuration += waitStart.duration(to: clock.now)
            let appendStart = clock.now
            guard input.append(sample) else {
                throw streams.writer.error ?? ExportError("The PiP audio sample could not be saved.")
            }
            appendDuration += appendStart.duration(to: clock.now)
            audioSamples += 1
            _ = streams.recordAudioSample()
            let now = clock.now
            if lastDiagnosticAt.duration(to: now) >= .seconds(1) {
                streams.diagnostics?("audio_samples_written", ["audio_samples": String(audioSamples),
                    "pts_seconds": String(CMSampleBufferGetPresentationTimeStamp(sample).seconds)])
                lastDiagnosticAt = now
            }
        }
        input.markAsFinished()
        streams.diagnostics?("audio_read_complete", [
            "audio_samples": String(audioSamples),
            "elapsed_seconds": durationSeconds(startedAt.duration(to: clock.now)),
            "sample_read_seconds": durationSeconds(readDuration),
            "writer_wait_seconds": durationSeconds(waitDuration),
            "append_seconds": durationSeconds(appendDuration)
        ])
    }

    private static func durationSeconds(_ duration: Duration) -> String {
        let parts = duration.components
        return String(Double(parts.seconds) + Double(parts.attoseconds) / 1e18)
    }
}
