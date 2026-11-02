import CoreImage
import Foundation

/// CALIB1101: a correction applied to the camera picture before a look. The app installs the
/// BOKKI Chart calibration here; each look gets the profile measured for it (CALIBLUT1101).
public enum CameraLUTInputCorrection {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var transform: (@Sendable (CIImage, String) -> CIImage)?

    public static func install(_ transform: (@Sendable (CIImage, String) -> CIImage)?) {
        lock.withLock { self.transform = transform }
    }

    public static func corrected(_ image: CIImage, lutID: String) -> CIImage {
        guard let transform = lock.withLock({ transform }) else { return image }
        return transform(image, lutID)
    }
}
