@preconcurrency import AVFoundation
import CoreImage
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
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> URL {
        let mainURL = configuration.mainPane == .front ? frontURL : backURL
        let subURL = configuration.mainPane == .front ? backURL : frontURL
        let mainAsset = AVURLAsset(url: mainURL)
        let subAsset = AVURLAsset(url: subURL)
        guard let mainSource = try await mainAsset.loadTracks(withMediaType: .video).first,
              let subSource = try await subAsset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.captureFailed("PiP 원본 영상 트랙을 찾을 수 없습니다.")
        }
        let duration = min(try await mainAsset.load(.duration), try await subAsset.load(.duration))
        guard duration.isNumeric, duration > .zero else {
            throw CaptureError.captureFailed("PiP 원본 영상 길이가 유효하지 않습니다.")
        }

        let composition = AVMutableComposition()
        guard let mainTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ), let subTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw CaptureError.captureFailed("PiP 영상 트랙을 만들 수 없습니다.") }
        try mainTrack.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: mainSource, at: .zero)
        try subTrack.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: subSource, at: .zero)

        let audioAsset = finalMixAudioURL.map(AVURLAsset.init(url:)) ?? mainAsset
        let audioSource = try await audioAsset.loadTracks(withMediaType: .audio).first
        if let audioSource,
           let audioTrack = composition.addMutableTrack(
               withMediaType: .audio,
               preferredTrackID: kCMPersistentTrackID_Invalid
           ) {
            let audioDuration = min(duration, try await audioAsset.load(.duration))
            try audioTrack.insertTimeRange(
                CMTimeRange(start: .zero, duration: audioDuration),
                of: audioSource,
                at: .zero
            )
        }

        let mainSize = try await mainSource.load(.naturalSize)
        let mainTransform = try await mainSource.load(.preferredTransform)
        let subSize = try await subSource.load(.naturalSize)
        let subTransform = try await subSource.load(.preferredTransform)
        let displayRect = CGRect(origin: .zero, size: mainSize).applying(mainTransform).standardized
        let renderSize = Self.evenSize(displayRect.size)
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

    private static func evenSize(_ size: CGSize) -> CGSize {
        CGSize(width: max(2, floor(abs(size.width) / 2) * 2), height: max(2, floor(abs(size.height) / 2) * 2))
    }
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
        let transformed = image.transformed(by: transform)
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
