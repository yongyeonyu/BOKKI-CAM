import CoreImage
import CoreVideo
import Foundation

struct PanoramaCaptureProgress: Equatable, Sendable {
    var fraction: Double
    var direction: Double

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
        let image: CIImage
        let yaw: Double
    }

    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private var frames: [Frame] = []
    private var initialYaw: Double?
    private var previousYaw: Double?
    private var direction = 1.0

    func start(yaw: Double) {
        frames.removeAll(keepingCapacity: true)
        initialYaw = yaw
        previousYaw = yaw
        direction = 1
    }

    @discardableResult
    func append(pixelBuffer: CVPixelBuffer, yaw: Double) -> PanoramaCaptureProgress {
        let normalizedYaw = Self.unwrapped(yaw, relativeTo: previousYaw ?? yaw)
        let travel = normalizedYaw - (initialYaw ?? normalizedYaw)
        if abs(travel) > 0.025 { direction = travel.sign == .minus ? -1 : 1 }

        let shouldAppend: Bool
        if let last = frames.last {
            shouldAppend = abs(normalizedYaw - last.yaw) >= 0.018
        } else {
            shouldAppend = true
        }

        if shouldAppend, frames.count < 32 {
            frames.append(Frame(image: CIImage(cvPixelBuffer: pixelBuffer), yaw: normalizedYaw))
        }
        previousYaw = normalizedYaw
        return PanoramaCaptureProgress(
            fraction: min(abs(travel) / (.pi / 2), 1),
            direction: direction
        )
    }

    func finish() throws -> Data {
        defer {
            frames.removeAll()
            initialYaw = nil
            previousYaw = nil
        }
        guard frames.count >= 3 else { throw PanoramaCaptureError.insufficientFrames }

        let orderedFrames = direction < 0 ? Array(frames.reversed()) : frames
        guard let first = orderedFrames.first else { throw PanoramaCaptureError.insufficientFrames }
        let sourceExtent = first.image.extent.integral
        let stripWidth = max(32, floor(sourceExtent.width * 0.16))
        let overlap = floor(stripWidth * 0.18)
        let step = stripWidth - overlap
        let maximumWidth: CGFloat = 16_000
        let canvasWidth = min(
            maximumWidth,
            sourceExtent.width * 0.5 + step * CGFloat(orderedFrames.count - 1)
        )
        let canvasExtent = CGRect(x: 0, y: 0, width: canvasWidth, height: sourceExtent.height)
        var composite = CIImage(color: .black).cropped(to: canvasExtent)

        for (index, frame) in orderedFrames.enumerated() {
            let width = index == 0 ? min(sourceExtent.width * 0.5, canvasWidth) : stripWidth
            let sourceX = sourceExtent.midX - width / 2
            let crop = frame.image.cropped(to: CGRect(
                x: sourceX,
                y: sourceExtent.minY,
                width: width,
                height: sourceExtent.height
            ))
            let destinationX = index == 0 ? 0 : sourceExtent.width * 0.5 + step * CGFloat(index - 1)
            guard destinationX < canvasWidth else { break }
            let translated = crop.transformed(by: CGAffineTransform(
                translationX: destinationX - crop.extent.minX,
                y: -crop.extent.minY
            ))
            composite = translated.composited(over: composite)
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

    func cancel() {
        frames.removeAll()
        initialYaw = nil
        previousYaw = nil
    }

    private static func unwrapped(_ yaw: Double, relativeTo previous: Double) -> Double {
        var candidate = yaw
        while candidate - previous > .pi { candidate -= 2 * .pi }
        while candidate - previous < -.pi { candidate += 2 * .pi }
        return candidate
    }
}
