import CoreImage
import Foundation

/// CALIB1101: a correction applied to the camera picture before every look. The app installs the
/// active BOKKI Checker calibration profile here; LUT rendering knows nothing else about it.
public enum CameraLUTInputCorrection {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var transform: (@Sendable (CIImage) -> CIImage)?

    public static func install(_ transform: (@Sendable (CIImage) -> CIImage)?) {
        lock.withLock { self.transform = transform }
    }

    public static func corrected(_ image: CIImage) -> CIImage {
        guard let transform = lock.withLock({ transform }) else { return image }
        return transform(image)
    }
}
