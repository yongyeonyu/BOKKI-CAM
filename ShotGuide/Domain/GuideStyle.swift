import Foundation

/// A platform-neutral color representation that survives Codable persistence.
public struct GuideColor: Codable, Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red; self.green = green; self.blue = blue; self.alpha = alpha
    }

    public func clamped() -> GuideColor {
        GuideColor(red: min(max(red, 0), 1), green: min(max(green, 0), 1), blue: min(max(blue, 0), 1), alpha: min(max(alpha, 0), 1))
    }

    public static let white = GuideColor(red: 1, green: 1, blue: 1)
    public static let yellow = GuideColor(red: 1, green: 0.85, blue: 0)
}

public struct GuideStyle: Codable, Equatable, Sendable {
    public var color: GuideColor
    /// Width as a fraction of the preview's width.
    public var lineWidth: Double
    public var opacity: Double
    public var fillColor: GuideColor?

    public init(color: GuideColor = .yellow, lineWidth: Double = 0.003, opacity: Double = 1, fillColor: GuideColor? = nil) {
        self.color = color; self.lineWidth = lineWidth; self.opacity = opacity; self.fillColor = fillColor
    }
}
