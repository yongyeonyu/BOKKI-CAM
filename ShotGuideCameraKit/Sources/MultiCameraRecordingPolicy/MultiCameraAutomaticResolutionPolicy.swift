import Foundation

/// MCRES1029B / MCRES1029D: what "Automatic" Multi Camera resolution may mean on older phones.
///
/// On iPhone 11 Pro (A13) Automatic picked 4K30 on both sensors. Measured on 2026-10-29
/// (MCSOAK1029, Speaker, 10 s takes): 4K+4K passed 9/10 at a 5-minute interval and only 4/10
/// back-to-back (1.3 s encoder stalls plus microphone start failures); 4K back + 1080p front
/// passed 17/20 back-to-back with no video failure; 1080p+1080p passed 10/10. The user chose
/// the back sensor at 4K and the front at 1080p as the Automatic default on phones up to the
/// iPhone 11 generation (machine identifiers `iPhone12,x` and older). An explicit choice in
/// the sensor menu, including 4K+4K, is still honoured. The cap also pins an automatic frame
/// rate to 30 fps: at 1080p the front sensor's automatic pick became 60 fps, which the soak
/// never measured, while 30 fps is what passed.
public enum MultiCameraAutomaticResolutionPolicy {
    public struct PixelLimit: Equatable, Sendable {
        public let width: Int
        public let height: Int
        public let frameRate: Double

        public init(width: Int, height: Int, frameRate: Double) {
            self.width = width
            self.height = height
            self.frameRate = frameRate
        }
    }

    /// The Automatic resolution each sensor gets on a capped phone.
    public struct AutomaticLimits: Equatable, Sendable {
        public let back: PixelLimit
        public let front: PixelLimit
    }

    public static let legacyPhoneLimits = AutomaticLimits(
        back: PixelLimit(width: 3840, height: 2160, frameRate: 30),
        front: PixelLimit(width: 1920, height: 1080, frameRate: 30)
    )
    /// `iPhone12,x` is the iPhone 11 family (A13); everything numbered lower is older.
    public static let lastCappedPhoneMajor = 12

    public static func automaticLimits(machineIdentifier: String) -> AutomaticLimits? {
        guard machineIdentifier.hasPrefix("iPhone"),
              let major = Int(machineIdentifier.dropFirst("iPhone".count).prefix { $0.isNumber }),
              major <= lastCappedPhoneMajor else { return nil }
        return legacyPhoneLimits
    }
}
