import Foundation

/// MCRES1029B: what "Automatic" Multi Camera resolution may mean on older phones.
///
/// On iPhone 11 Pro (A13) Automatic picked 4K30 on both sensors. The two HEVC encoders then
/// rejected frames under back-pressure: a burst at every take start and, in one take of ten,
/// a 267 ms stall mid-take that failed the recording (MCSOAK1029, 2026-10-29). With both
/// sensors at 1080p30 the same ten takes passed with half the start-up drops and no stall.
/// iPhone 18 Pro Max showed no drops at 4K+4K. Automatic therefore caps at 1080p on phones
/// up to the iPhone 11 generation (machine identifiers `iPhone12,x` and older); an explicit
/// 4K choice in the sensor menu is still honoured. The cap also pins an automatic frame rate
/// to 30 fps: at 1080p the back sensor's automatic pick became 60 fps, which the soak never
/// measured, while 1080p30 is the configuration that passed.
public enum MultiCameraAutomaticResolutionPolicy {
    public struct PixelLimit: Equatable, Sendable {
        public let width: Int
        public let height: Int
        public let frameRate: Double
    }

    public static let legacyPhoneLimit = PixelLimit(width: 1920, height: 1080, frameRate: 30)
    /// `iPhone12,x` is the iPhone 11 family (A13); everything numbered lower is older.
    public static let lastCappedPhoneMajor = 12

    public static func automaticLimit(machineIdentifier: String) -> PixelLimit? {
        guard machineIdentifier.hasPrefix("iPhone"),
              let major = Int(machineIdentifier.dropFirst("iPhone".count).prefix { $0.isNumber }),
              major <= lastCappedPhoneMajor else { return nil }
        return legacyPhoneLimit
    }
}
