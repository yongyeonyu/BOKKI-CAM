import CoreImage
import Foundation

/// CALIB1101: a correction applied to the camera picture before a look. The app installs the
/// BOKKI Chart calibration here; each look gets the profile measured for it (CALIBLUT1101).
public enum CameraLUTInputCorrection {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var transform: (@Sendable (CIImage, String) -> CIImage)?
    nonisolated(unsafe) private static var referenceProvider: (@Sendable (String) -> CameraColorReference?)?

    public static func install(_ transform: (@Sendable (CIImage, String) -> CIImage)?) {
        lock.withLock {
            self.transform = transform
            self.referenceProvider = nil
        }
    }

    /// COLORREF1118: also says which colour reference the correction for a look is made from, so a
    /// render can write what it really applied.
    public static func install(
        _ transform: (@Sendable (CIImage, String) -> CIImage)?,
        reference: (@Sendable (String) -> CameraColorReference?)?
    ) {
        lock.withLock {
            self.transform = transform
            self.referenceProvider = reference
        }
    }

    /// The reference behind the correction `corrected` applies to this look, marked as applied to
    /// the pixels; nil when no correction would run for it.
    public static func appliedReference(forLUTID lutID: String) -> CameraColorReference? {
        guard var reference = lock.withLock({ referenceProvider })?(lutID) else { return nil }
        reference.appliedToPixels = true
        return reference
    }

    public static func corrected(_ image: CIImage, lutID: String) -> CIImage {
        guard let transform = lock.withLock({ transform }) else { return image }
        return transform(image, lutID)
    }
}
