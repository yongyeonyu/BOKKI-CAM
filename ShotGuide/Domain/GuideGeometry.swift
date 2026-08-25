import Foundation

/// Coordinates are expressed as fractions of the preview's width and height.
public struct NormalizedPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public func clamped() -> NormalizedPoint {
        NormalizedPoint(x: min(max(x, 0), 1), y: min(max(y, 0), 1))
    }
}

public struct NormalizedSize: Codable, Equatable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public func clamped() -> NormalizedSize {
        NormalizedSize(width: max(width, 0), height: max(height, 0))
    }
}

public struct NormalizedRect: Codable, Equatable, Sendable {
    public var origin: NormalizedPoint
    public var size: NormalizedSize

    public init(origin: NormalizedPoint, size: NormalizedSize) {
        self.origin = origin
        self.size = size
    }

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.init(origin: .init(x: x, y: y), size: .init(width: width, height: height))
    }

    public func clamped() -> NormalizedRect {
        let size = self.size.clamped()
        return NormalizedRect(
            x: min(max(origin.x, 0), 1 - min(size.width, 1)),
            y: min(max(origin.y, 0), 1 - min(size.height, 1)),
            width: size.width,
            height: size.height
        )
    }
}

public struct GuideTransform: Codable, Equatable, Sendable {
    public var center: NormalizedPoint
    public var size: NormalizedSize
    /// Rotation in radians, clockwise in the preview coordinate space.
    public var rotation: Double

    public init(center: NormalizedPoint, size: NormalizedSize, rotation: Double = 0) {
        self.center = center
        self.size = size
        self.rotation = rotation
    }
}
