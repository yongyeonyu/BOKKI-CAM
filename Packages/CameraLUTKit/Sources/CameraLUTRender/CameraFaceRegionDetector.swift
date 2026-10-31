import CoreGraphics
import CoreImage
import Foundation
import Vision

/// LUTFACE1101: face boxes for `CameraLUTFaceGuard`, normalized to the image (lower-left origin).
/// Runs on a copy scaled to `maxDimension`, which is enough for a box and keeps a 48 MP still or a
/// 4K frame cheap. Detection failure means "no faces": the look is then applied as before.
public enum CameraFaceRegionDetector {
    public static func detect(in image: CIImage, maxDimension: CGFloat = 480) -> [CGRect] {
        let extent = image.extent
        guard !extent.isInfinite, extent.width > 8, extent.height > 8 else { return [] }
        let scale = min(1, maxDimension / max(extent.width, extent.height))
        let small = image
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let request = VNDetectFaceRectanglesRequest()
        do {
            try VNImageRequestHandler(ciImage: small).perform([request])
        } catch {
            return []
        }
        return (request.results ?? []).map(\.boundingBox).filter { $0.width > 0.02 && $0.height > 0.02 }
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
        lock.withLock { faces = found }
        return found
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
                guard let self else { return }
                self.lock.withLock {
                    self.faces = found
                    self.detecting = false
                }
            }
        }
        return current
    }
}
