import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import Foundation
import PanoramaOpenCVBridge
import QuartzCore

public struct PanoramaCaptureProgress: Equatable, Sendable {
    public let fraction: Double
    public let direction: Double
    public let acceptedFrameCount: Int
    public let travelRadians: Double
    public let angularVelocity: Double
    public let alignmentConfidence: Double
    public let levelDeviationRadians: Double
    public let isMovingTooFast: Bool
    public let isMovingWrongDirection: Bool
    public let isOffLevel: Bool

    public init(
        fraction: Double,
        direction: Double,
        acceptedFrameCount: Int = 0,
        travelRadians: Double = 0,
        angularVelocity: Double = 0,
        alignmentConfidence: Double = 1,
        levelDeviationRadians: Double = 0,
        isMovingTooFast: Bool = false,
        isMovingWrongDirection: Bool = false,
        isOffLevel: Bool = false
    ) {
        self.fraction = fraction
        self.direction = direction
        self.acceptedFrameCount = acceptedFrameCount
        self.travelRadians = travelRadians
        self.angularVelocity = angularVelocity
        self.alignmentConfidence = alignmentConfidence
        self.levelDeviationRadians = levelDeviationRadians
        self.isMovingTooFast = isMovingTooFast
        self.isMovingWrongDirection = isMovingWrongDirection
        self.isOffLevel = isOffLevel
    }

    public static let zero = PanoramaCaptureProgress(fraction: 0, direction: 1)
}

/// Capture-buffer transport. Callers must not mutate the buffer while `append` reads it.
public struct PanoramaCaptureFrame: @unchecked Sendable {
    let pixelBuffer: CVPixelBuffer

    public init(pixelBuffer: CVPixelBuffer) {
        self.pixelBuffer = pixelBuffer
    }
}

public struct PanoramaCaptureUpdate: Sendable {
    public let progress: PanoramaCaptureProgress
    public let previewJPEG: Data?
}

public struct PanoramaCaptureOutput: Sendable {
    public let data: Data
    public let progress: PanoramaCaptureProgress
    public let pipeline: String
}

public enum PanoramaCaptureError: LocalizedError {
    case insufficientFrames
    case renderFailed

    public var errorDescription: String? {
        switch self {
        case .insufficientFrames:
            return "The camera did not move enough to make a panorama."
        case .renderFailed:
            return "The panorama image could not be created."
        }
    }
}

private final class PanoramaNativeHandle: @unchecked Sendable {
    let rawValue = sgPanoramaCreate()

    deinit {
        sgPanoramaDestroy(rawValue)
    }

    func requestCancel() {
        sgPanoramaRequestCancel(rawValue)
    }

    var isCancellationRequested: Bool {
        sgPanoramaIsCancellationRequested(rawValue)
    }
}

/// A bounded, actor-isolated panorama builder. OpenCV stitching and the Core Image
/// fallback stay off the main actor while generation checks reject stale work.
public actor PanoramaCaptureEngine {
    private struct Frame {
        let id: Int
        let timestamp: CFTimeInterval
        let image: CIImage
        let yaw: Double
        let level: Double
        let alignmentConfidence: Double
    }

    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    nonisolated private let nativeHandle = PanoramaNativeHandle()
    private let maximumFrameCount = max(2, Int(sgPanoramaMaximumFrameCount()))
    private let maximumFrameTravelRadians = Double.pi / 12
    private let frameTravelToleranceRadians = 1e-8
    private var frames: [Frame] = []
    private var nextFrameID = 0
    private var latestPreviewJPEG: Data?
    private var initialYaw: Double?
    private var previousYaw: Double?
    private var previousTimestamp: CFTimeInterval?
    private var initialLevel: Double?
    private var direction = 1.0
    private var maximumTravel = 0.0
    private var latestProgress = PanoramaCaptureProgress.zero
    private var activeGeneration: UInt64 = 0
    private var requiresSweepRecovery = false
    private var rejectionCounts: [String: Int] = [:]

    public init() {}

    /// PANOFX2801 diagnostics: why frames were not added in the current sweep.
    public func frameRejectionCounts() -> [String: Int] { rejectionCounts }

    private var minimumFrameTravelRadians: Double {
        (.pi / 2) / Double(maximumFrameCount - 1)
    }

    public nonisolated func requestCancel() {
        nativeHandle.requestCancel()
    }

    @discardableResult
    public func start(
        generation: UInt64,
        yaw: Double,
        level: Double = 0,
        direction: Double = 1
    ) -> Bool {
        guard generation > activeGeneration else { return false }
        activeGeneration = generation
        resetCaptureState(keepingCapacity: true)
        rejectionCounts = [:]
        initialYaw = yaw
        previousYaw = yaw
        initialLevel = level
        self.direction = direction < 0 ? -1 : 1
        latestProgress = PanoramaCaptureProgress(fraction: 0, direction: self.direction)
        sgPanoramaReset(nativeHandle.rawValue)
        sgPanoramaSetReverse(nativeHandle.rawValue, self.direction < 0)
        return true
    }

    @discardableResult
    public func append(
        generation: UInt64,
        captureFrame: PanoramaCaptureFrame,
        yaw: Double,
        level: Double = 0,
        timestamp: CFTimeInterval = CACurrentMediaTime()
    ) -> PanoramaCaptureUpdate? {
        guard generation == activeGeneration, initialYaw != nil else { return nil }
        let normalizedYaw = Self.unwrapped(yaw, relativeTo: previousYaw ?? yaw)
        let signedTravel = normalizedYaw - (initialYaw ?? normalizedYaw)
        let directionalTravel = signedTravel * direction
        let delta = normalizedYaw - (previousYaw ?? normalizedYaw)
        let angularVelocity = previousTimestamp.map {
            abs(delta) / max(1.0 / 120.0, timestamp - $0)
        } ?? 0
        let movingWrongDirection = directionalTravel < -0.018
        let frameTravel = frames.last.map { (normalizedYaw - $0.yaw) * direction } ?? 0
        let exceedsSpeedLimit = angularVelocity > 1.25
        if exceedsSpeedLimit {
            requiresSweepRecovery = true
        } else if requiresSweepRecovery,
                  frameTravel >= 0,
                  frameTravel <= maximumFrameTravelRadians {
            requiresSweepRecovery = false
        }
        let movingTooFast = exceedsSpeedLimit || requiresSweepRecovery
        let levelDeviation = abs(level - (initialLevel ?? level))
        let offLevel = levelDeviation > 0.10
        let alignmentConfidence = max(
            0,
            1 - min(angularVelocity / 2.5, 0.65) - min(levelDeviation / 0.35, 0.35)
        )

        let shouldAppend: Bool
        if let last = frames.last {
            shouldAppend = (normalizedYaw - last.yaw) * direction
                + frameTravelToleranceRadians >= minimumFrameTravelRadians
                && !movingWrongDirection
                && !movingTooFast
        } else {
            shouldAppend = true
        }

        if shouldAppend, frames.count < maximumFrameCount,
           let image = copiedStrip(from: captureFrame.pixelBuffer, isFirst: frames.isEmpty) ?? {
               rejectionCounts["strip_nil", default: 0] += 1
               return nil
           }(),
           let nativeBuffer = nativeCompatibleBuffer(captureFrame.pixelBuffer),
           sgPanoramaAppend(nativeHandle.rawValue, nativeBuffer, true) || {
               rejectionCounts[nativeHandle.isCancellationRequested ? "native_cancelled" : "native_rejected", default: 0] += 1
               return false
           }() {
            nextFrameID += 1
            frames.append(Frame(
                id: nextFrameID,
                timestamp: timestamp,
                image: image,
                yaw: normalizedYaw,
                level: level,
                alignmentConfidence: alignmentConfidence
            ))
            maximumTravel = max(maximumTravel, directionalTravel)
            if frames.count == maximumFrameCount {
                maximumTravel = max(maximumTravel, .pi / 2)
            }
            if let preview = sgPanoramaPreviewJPEG(nativeHandle.rawValue) {
                latestPreviewJPEG = Data(preview)
            }
        }
        previousYaw = normalizedYaw
        previousTimestamp = timestamp
        let progress = PanoramaCaptureProgress(
            fraction: min(max(maximumTravel, 0) / (.pi / 2), 1),
            direction: direction,
            acceptedFrameCount: frames.count,
            travelRadians: max(maximumTravel, 0),
            angularVelocity: angularVelocity,
            alignmentConfidence: alignmentConfidence,
            levelDeviationRadians: levelDeviation,
            isMovingTooFast: movingTooFast,
            isMovingWrongDirection: movingWrongDirection,
            isOffLevel: offLevel
        )
        latestProgress = progress
        return PanoramaCaptureUpdate(progress: progress, previewJPEG: latestPreviewJPEG)
    }

    public var canFinish: Bool {
        frames.count >= 2 && maximumTravel >= 0.02
    }

    public func finish(
        generation: UInt64,
        maximumOutputPixels: Int? = nil
    ) throws -> PanoramaCaptureOutput? {
        guard generation == activeGeneration, initialYaw != nil else { return nil }
        let finalProgress = latestProgress
        defer {
            resetCaptureState()
            sgPanoramaReset(nativeHandle.rawValue)
        }
        guard canFinish else { throw PanoramaCaptureError.insufficientFrames }

        if let stitched = sgPanoramaFinishJPEG(nativeHandle.rawValue) {
            return PanoramaCaptureOutput(
                data: try limitedJPEGData(
                    Data(stitched),
                    maximumOutputPixels: maximumOutputPixels
                ),
                progress: finalProgress,
                pipeline: "opencv_orb_range"
            )
        }
        guard !nativeHandle.isCancellationRequested else { throw CancellationError() }
        try Task.checkCancellation()

        let orderedFrames = frames
        guard orderedFrames.count >= 2 else { throw PanoramaCaptureError.insufficientFrames }
        guard let first = orderedFrames.first else { throw PanoramaCaptureError.insufficientFrames }
        let sourceExtent = first.image.extent.integral
        let stripWidth = orderedFrames.dropFirst().first?.image.extent.width ?? sourceExtent.width
        let overlap = floor(stripWidth * 0.18)
        let step = stripWidth - overlap
        let maximumWidth: CGFloat = 16_000
        let canvasWidth = min(
            maximumWidth,
            sourceExtent.width + step * CGFloat(orderedFrames.count - 1)
        )
        let canvasExtent = CGRect(x: 0, y: 0, width: canvasWidth, height: sourceExtent.height)
        var composite = CIImage(color: .black).cropped(to: canvasExtent)

        for (index, frame) in orderedFrames.enumerated() {
            try Task.checkCancellation()
            let crop = frame.image
            let destinationX: CGFloat
            if direction < 0 {
                destinationX = index == 0
                    ? step * CGFloat(orderedFrames.count - 1)
                    : step * CGFloat(orderedFrames.count - 1 - index)
            } else {
                destinationX = index == 0
                    ? 0
                    : sourceExtent.width - overlap + step * CGFloat(index - 1)
            }
            guard destinationX < canvasWidth else { break }
            let translated = crop.transformed(by: CGAffineTransform(
                translationX: destinationX - crop.extent.minX,
                y: -crop.extent.minY
            ))
            if index == 0 {
                composite = translated.composited(over: composite)
            } else {
                composite = featheredComposite(
                    translated,
                    over: composite,
                    overlap: overlap,
                    fadeFromLeft: direction >= 0
                )
            }
        }

        guard let data = context.jpegRepresentation(
            of: composite.cropped(to: canvasExtent),
            colorSpace: colorSpace,
            options: [:]
        ) else {
            throw PanoramaCaptureError.renderFailed
        }
        return PanoramaCaptureOutput(
            data: try limitedJPEGData(data, maximumOutputPixels: maximumOutputPixels),
            progress: finalProgress,
            pipeline: "core_image_strip_fallback"
        )
    }

    private func limitedJPEGData(
        _ data: Data,
        maximumOutputPixels: Int?
    ) throws -> Data {
        guard let maximumOutputPixels,
              maximumOutputPixels > 0,
              let image = CIImage(data: data) else { return data }
        let extent = image.extent.integral
        let currentPixels = Int64(max(0, extent.width)) * Int64(max(0, extent.height))
        guard currentPixels > Int64(maximumOutputPixels), currentPixels > 0 else { return data }
        let scale = sqrt(Double(maximumOutputPixels) / Double(currentPixels))
        let outputSize = CGSize(
            width: max(1, floor(extent.width * scale)),
            height: max(1, floor(extent.height * scale))
        )
        let normalized = image.transformed(by: CGAffineTransform(
            translationX: -extent.minX,
            y: -extent.minY
        ))
        let scaled = normalized.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let output = context.jpegRepresentation(
            of: scaled.cropped(to: CGRect(origin: .zero, size: outputSize)),
            colorSpace: colorSpace,
            options: [:]
        ) else {
            throw PanoramaCaptureError.renderFailed
        }
        return output
    }

    private func featheredComposite(
        _ foreground: CIImage,
        over background: CIImage,
        overlap: CGFloat,
        fadeFromLeft: Bool
    ) -> CIImage {
        let gradient = CIFilter.linearGradient()
        let minX = foreground.extent.minX
        let maxX = foreground.extent.maxX
        if fadeFromLeft {
            gradient.point0 = CGPoint(x: minX, y: foreground.extent.midY)
            gradient.point1 = CGPoint(x: minX + overlap, y: foreground.extent.midY)
            gradient.color0 = CIColor.black
            gradient.color1 = CIColor.white
        } else {
            gradient.point0 = CGPoint(x: maxX - overlap, y: foreground.extent.midY)
            gradient.point1 = CGPoint(x: maxX, y: foreground.extent.midY)
            gradient.color0 = CIColor.white
            gradient.color1 = CIColor.black
        }
        let blend = CIFilter.blendWithMask()
        blend.inputImage = foreground
        blend.backgroundImage = background
        blend.maskImage = gradient.outputImage?.cropped(to: foreground.extent)
        return blend.outputImage ?? foreground.composited(over: background)
    }

    private func copiedStrip(from pixelBuffer: CVPixelBuffer, isFirst: Bool) -> CIImage? {
        let source = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = source.extent.integral
        let width = max(32, floor(extent.width * (isFirst ? 0.5 : 0.16)))
        let cropRect = CGRect(
            x: extent.midX - width / 2,
            y: extent.minY,
            width: width,
            height: extent.height
        )
        guard let copied = context.createCGImage(source, from: cropRect) else { return nil }
        return CIImage(cgImage: copied)
    }

    /// The OpenCV bridge reads only 8-bit NV12 and BGRA. A session kept alive from
    /// HDR video delivers 10-bit 4:2:0, so other formats are rendered to BGRA first.
    private func nativeCompatibleBuffer(_ pixelBuffer: CVPixelBuffer) -> CVPixelBuffer? {
        let format = CVPixelBufferGetPixelFormatType(pixelBuffer)
        switch format {
        case kCVPixelFormatType_32BGRA,
             kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
             kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange:
            return pixelBuffer
        default:
            break
        }
        rejectionCounts["converted_format_\(format)", default: 0] += 1
        var converted: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            CVPixelBufferGetWidth(pixelBuffer),
            CVPixelBufferGetHeight(pixelBuffer),
            kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &converted
        )
        guard status == kCVReturnSuccess, let converted else {
            rejectionCounts["conversion_failed", default: 0] += 1
            return nil
        }
        context.render(
            CIImage(cvPixelBuffer: pixelBuffer),
            to: converted,
            bounds: CGRect(
                x: 0,
                y: 0,
                width: CVPixelBufferGetWidth(pixelBuffer),
                height: CVPixelBufferGetHeight(pixelBuffer)
            ),
            colorSpace: colorSpace
        )
        return converted
    }

    public func cancel(generation: UInt64) {
        guard generation >= activeGeneration else { return }
        activeGeneration = generation
        resetCaptureState()
        sgPanoramaReset(nativeHandle.rawValue)
    }

    private func resetCaptureState(keepingCapacity: Bool = false) {
        frames.removeAll(keepingCapacity: keepingCapacity)
        nextFrameID = 0
        latestPreviewJPEG = nil
        initialYaw = nil
        previousYaw = nil
        previousTimestamp = nil
        initialLevel = nil
        maximumTravel = 0
        latestProgress = PanoramaCaptureProgress.zero
        requiresSweepRecovery = false
    }

    private static func unwrapped(_ yaw: Double, relativeTo previous: Double) -> Double {
        var candidate = yaw
        while candidate - previous > .pi { candidate -= 2 * .pi }
        while candidate - previous < -.pi { candidate += 2 * .pi }
        return candidate
    }
}
