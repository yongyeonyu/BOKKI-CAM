import Foundation

/// LUTPIXEL1111 / LUTTONE1111 (user: high-end phones only, with an effect the other looks cannot give): the switch
/// the app turns on for the phones that grade a look's formula per pixel. Off by default, so another app that reads
/// these looks (BOKKI Filter) keeps them as they were unless it asks for this.
public enum CameraLUTHighPerformance {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var enabled = false

    public static var isEnabled: Bool { lock.withLock { enabled } }

    public static func setEnabled(_ value: Bool) { lock.withLock { enabled = value } }

    /// Local tone at full intensity.
    public static let localTone = 0.6
}
