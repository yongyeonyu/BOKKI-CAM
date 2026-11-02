import CoreGraphics
import CoreImage
import Foundation
import Vision

/// LUTFACE1101: face boxes for `CameraLUTFaceGuard`, normalized to the image (lower-left origin).
/// Runs on a copy scaled to `maxDimension`, which is enough for a box and keeps a 48 MP still or a
/// 4K frame cheap. Detection failure means "no faces": the look is then applied as before.
public enum CameraFaceRegionDetector {
    public static func detect(in image: CIImage, maxDimension: CGFloat = 480) -> [CGRect] {
        guard let small = reduced(image, maxDimension: maxDimension) else { return [] }
        let request = VNDetectFaceRectanglesRequest()
        do {
            // LUTFACE1103: without a shared context, each handler may set up a Core Image context of its own.
            try VNImageRequestHandler(ciImage: small, options: [.ciContext: colorContext]).perform([request])
        } catch {
            return []
        }
        return (request.results ?? []).map(\.boundingBox).filter { $0.width > 0.02 && $0.height > 0.02 }
    }

    private static let colorContext = CIContext(options: [.cacheIntermediates: false])

    /// LUTFACE1102: the average colour of the largest face (the middle of its box, without hair and
    /// the edge of the background) and of the whole picture.
    /// LUTFACE1103: measured on the same small copy detection uses, not the full frame.
    public static func colors(in image: CIImage, faces: [CGRect], maxDimension: CGFloat = 480) -> CameraLUTFaceColors? {
        guard let face = faces.max(by: { $0.width * $0.height < $1.width * $1.height }),
              let image = reduced(image, maxDimension: maxDimension) else { return nil }
        let extent = image.extent
        let box = CGRect(x: extent.minX + face.minX * extent.width, y: extent.minY + face.minY * extent.height,
                         width: face.width * extent.width, height: face.height * extent.height)
            .insetBy(dx: face.width * extent.width * 0.2, dy: face.height * extent.height * 0.2)
            .intersection(extent)
        guard !box.isEmpty, let faceColor = average(image, in: box),
              let background = average(image, in: extent) else { return nil }
        return CameraLUTFaceColors(face: faceColor, background: background)
    }

    private static func reduced(_ image: CIImage, maxDimension: CGFloat) -> CIImage? {
        let extent = image.extent
        guard !extent.isInfinite, extent.width > 8, extent.height > 8 else { return nil }
        let scale = min(1, maxDimension / max(extent.width, extent.height))
        return image
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    }

    private static func average(_ image: CIImage, in area: CGRect) -> SIMD3<Double>? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let mean = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: area)])
        var rgba = [Float](repeating: 0, count: 4)
        colorContext.render(mean, toBitmap: &rgba, rowBytes: 16,
                            bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: space)
        return SIMD3(Double(rgba[0]), Double(rgba[1]), Double(rgba[2]))
    }
}

/// LUTFACE1101: throttled detection for frame streams (preview, video export). `faces(in:at:)` runs
/// detection at most every `interval` seconds of stream time and returns the last boxes in between,
/// so a still face costs one detection per interval instead of one per frame.
public final class CameraFaceRegionTracker: @unchecked Sendable {
    private let lock = NSLock()
    private let interval: Double
    private var lastTime = -Double.infinity
    private var faces: [CGRect] = []
    private var colors: CameraLUTFaceColors?
    private var detecting = false
    private let queue = DispatchQueue(label: "com.taption.shotguide.face-regions", qos: .utility)

    public init(interval: Double = 0.2) {
        self.interval = interval
    }

    /// Synchronous: for export, where frames are pulled in order.
    public func faces(in image: CIImage, at time: Double) -> [CGRect] {
        lock.lock()
        let due = abs(time - lastTime) >= interval
        if due { lastTime = time }
        let current = faces
        lock.unlock()
        guard due else { return current }
        let found = CameraFaceRegionDetector.detect(in: image)
        store(found, colors: CameraFaceRegionDetector.colors(in: image, faces: found))
        return found
    }

    /// LUTFACE1102: the colours measured with the latest boxes, for `CameraLUTFaceGuard.weight`.
    public var latestColors: CameraLUTFaceColors? { lock.withLock { colors } }

    /// Eased between detections, so a stream's correction does not jump when the picture changes.
    private func store(_ found: [CGRect], colors measured: CameraLUTFaceColors?) {
        lock.withLock {
            faces = found
            if let measured, let current = colors {
                colors = CameraLUTFaceColors(face: (current.face + measured.face) / 2,
                                             background: (current.background + measured.background) / 2)
            } else {
                colors = measured
            }
        }
    }

    /// Asynchronous: for live preview. Never blocks the render; returns the last boxes and starts a
    /// background detection when one is due and none is running.
    public func latestFaces(updatingWith image: CIImage, now: Double = ProcessInfo.processInfo.systemUptime) -> [CGRect] {
        lock.lock()
        let start = !detecting && now - lastTime >= interval
        if start {
            detecting = true
            lastTime = now
        }
        let current = faces
        lock.unlock()
        if start {
            queue.async { [weak self] in
                let found = CameraFaceRegionDetector.detect(in: image)
                let measured = CameraFaceRegionDetector.colors(in: image, faces: found)
                guard let self else { return }
                self.store(found, colors: measured)
                self.lock.withLock { self.detecting = false }
            }
        }
        return current
    }
}
