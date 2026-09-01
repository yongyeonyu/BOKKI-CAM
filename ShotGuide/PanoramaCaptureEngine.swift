import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import Foundation
import PanoramaOpenCVBridge
import QuartzCore

struct PanoramaCaptureProgress: Equatable, Sendable {
    var fraction: Double
    var direction: Double
    var acceptedFrameCount = 0
    var travelRadians = 0.0
    var angularVelocity = 0.0
    var alignmentConfidence = 1.0
    var levelDeviationRadians = 0.0
    var isMovingTooFast = false
    var isMovingWrongDirection = false
    var isOffLevel = false

    static let zero = PanoramaCaptureProgress(fraction: 0, direction: 1)
}

enum PanoramaCaptureError: LocalizedError {
    case insufficientFrames
    case renderFailed

    var errorDescription: String? {
        switch self {
        case .insufficientFrames:
            return "파노라마를 만들 만큼 이동하지 않았습니다."
        case .renderFailed:
            return "파노라마 이미지를 생성하지 못했습니다."
        }
    }
}

/// A bounded, public-API panorama builder. It retains only selected frames,
/// extracts overlapping center strips, and composites them in a linear space.
/// The native camera remains the quality reference; no private ISP data is used.
final class PanoramaCaptureEngine {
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
    private let openCVHandle = sgPanoramaCreate()
    private var frames: [Frame] = []
    private var nextFrameID = 0
    private(set) var latestPreviewJPEG: Data?
    private var initialYaw: Double?
    private var previousYaw: Double?
    private var previousTimestamp: CFTimeInterval?
    private var initialLevel: Double?
    private var direction = 1.0
    private var maximumTravel = 0.0

    deinit {
        sgPanoramaDestroy(openCVHandle)
    }

    func start(yaw: Double, level: Double = 0, direction: Double = 1) {
        frames.removeAll(keepingCapacity: true)
        nextFrameID = 0
        latestPreviewJPEG = nil
        initialYaw = yaw
        previousYaw = yaw
        previousTimestamp = nil
        initialLevel = level
        maximumTravel = 0
        self.direction = direction < 0 ? -1 : 1
        sgPanoramaReset(openCVHandle)
        sgPanoramaSetReverse(openCVHandle, self.direction < 0)
    }

    @discardableResult
    func append(
        pixelBuffer: CVPixelBuffer,
        yaw: Double,
        level: Double = 0,
        timestamp: CFTimeInterval = CACurrentMediaTime()
    ) -> PanoramaCaptureProgress {
        let normalizedYaw = Self.unwrapped(yaw, relativeTo: previousYaw ?? yaw)
        let signedTravel = normalizedYaw - (initialYaw ?? normalizedYaw)
        let directionalTravel = signedTravel * direction
        maximumTravel = max(maximumTravel, directionalTravel)
        let delta = normalizedYaw - (previousYaw ?? normalizedYaw)
        let elapsed = max(1.0 / 120.0, timestamp - (previousTimestamp ?? timestamp))
        let angularVelocity = abs(delta) / elapsed
        let movingWrongDirection = directionalTravel < -0.018
        let movingTooFast = angularVelocity > 1.25
        let levelDeviation = abs(level - (initialLevel ?? level))
        let offLevel = levelDeviation > 0.10
        let alignmentConfidence = max(
            0,
            1 - min(angularVelocity / 2.5, 0.65) - min(levelDeviation / 0.35, 0.35)
        )

        let shouldAppend: Bool
        if let last = frames.last {
            shouldAppend = (normalizedYaw - last.yaw) * direction >= 0.010
                && !movingWrongDirection
                && angularVelocity < 2.5
        } else {
            shouldAppend = true
        }

        if shouldAppend, frames.count < 96,
           let image = copiedStrip(from: pixelBuffer, isFirst: frames.isEmpty) {
            let nativeAppendSucceeded = sgPanoramaAppend(openCVHandle, pixelBuffer, true)
            nextFrameID += 1
            frames.append(Frame(
                id: nextFrameID,
                timestamp: timestamp,
                image: image,
                yaw: normalizedYaw,
                level: level,
                alignmentConfidence: alignmentConfidence
            ))
            if nativeAppendSucceeded, let preview = sgPanoramaPreviewJPEG(openCVHandle) {
                latestPreviewJPEG = Data(preview)
            }
        }
        previousYaw = normalizedYaw
        previousTimestamp = timestamp
        return PanoramaCaptureProgress(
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
    }

    var canFinish: Bool {
        frames.count >= 2 && maximumTravel >= 0.02
    }

    func finish() throws -> Data {
        defer {
            frames.removeAll()
            nextFrameID = 0
            latestPreviewJPEG = nil
            initialYaw = nil
            previousYaw = nil
            previousTimestamp = nil
            initialLevel = nil
            maximumTravel = 0
        }
        guard canFinish else { throw PanoramaCaptureError.insufficientFrames }

        if let stitched = sgPanoramaFinishJPEG(openCVHandle) {
            return Data(stitched)
        }

        let orderedFrames = frames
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
        return data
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

    func cancel() {
        frames.removeAll()
        nextFrameID = 0
        latestPreviewJPEG = nil
        sgPanoramaReset(openCVHandle)
        initialYaw = nil
        previousYaw = nil
        previousTimestamp = nil
        initialLevel = nil
        maximumTravel = 0
    }

    private static func unwrapped(_ yaw: Double, relativeTo previous: Double) -> Double {
        var candidate = yaw
        while candidate - previous > .pi { candidate -= 2 * .pi }
        while candidate - previous < -.pi { candidate += 2 * .pi }
        return candidate
    }
}
