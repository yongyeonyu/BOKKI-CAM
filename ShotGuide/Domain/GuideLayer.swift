import Foundation

public struct PointGuide: Codable, Equatable, Sendable {
    public var transform: GuideTransform
    public var style: GuideStyle
    public init(transform: GuideTransform, style: GuideStyle = .init()) {
        self.transform = transform
        self.style = style
    }
}

public struct CrosshairGuide: Codable, Equatable, Sendable {
    public var transform: GuideTransform
    public var style: GuideStyle
    public init(transform: GuideTransform, style: GuideStyle = .init()) { self.transform = transform; self.style = style }
}

public struct LineGuide: Codable, Equatable, Sendable {
    public var start: NormalizedPoint
    public var end: NormalizedPoint
    public var style: GuideStyle
    public init(start: NormalizedPoint, end: NormalizedPoint, style: GuideStyle = .init()) { self.start = start; self.end = end; self.style = style }
}

public struct CircleGuide: Codable, Equatable, Sendable {
    public var transform: GuideTransform
    public var style: GuideStyle
    public init(transform: GuideTransform, style: GuideStyle = .init()) { self.transform = transform; self.style = style }
}

public struct RectangleGuide: Codable, Equatable, Sendable {
    public var transform: GuideTransform
    public var style: GuideStyle
    public init(transform: GuideTransform, style: GuideStyle = .init()) { self.transform = transform; self.style = style }
}

public enum GuideLayer: Codable, Equatable, Identifiable, Sendable {
    case point(id: UUID, value: PointGuide)
    case crosshair(id: UUID, value: CrosshairGuide)
    case line(id: UUID, value: LineGuide)
    case circle(id: UUID, value: CircleGuide)
    case rectangle(id: UUID, value: RectangleGuide)

    public var id: UUID {
        switch self { case let .point(id, _), let .crosshair(id, _), let .line(id, _), let .circle(id, _), let .rectangle(id, _): return id }
    }

    private enum CodingKeys: String, CodingKey { case type, id, value }
    private enum Kind: String, Codable { case point, crosshair, line, circle, rectangle }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        switch self {
        case let .point(_, value): try container.encode(Kind.point, forKey: .type); try container.encode(value, forKey: .value)
        case let .crosshair(_, value): try container.encode(Kind.crosshair, forKey: .type); try container.encode(value, forKey: .value)
        case let .line(_, value): try container.encode(Kind.line, forKey: .type); try container.encode(value, forKey: .value)
        case let .circle(_, value): try container.encode(Kind.circle, forKey: .type); try container.encode(value, forKey: .value)
        case let .rectangle(_, value): try container.encode(Kind.rectangle, forKey: .type); try container.encode(value, forKey: .value)
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(UUID.self, forKey: .id); let kind = try c.decode(Kind.self, forKey: .type)
        switch kind {
        case .point: self = .point(id: id, value: try c.decode(PointGuide.self, forKey: .value))
        case .crosshair: self = .crosshair(id: id, value: try c.decode(CrosshairGuide.self, forKey: .value))
        case .line: self = .line(id: id, value: try c.decode(LineGuide.self, forKey: .value))
        case .circle: self = .circle(id: id, value: try c.decode(CircleGuide.self, forKey: .value))
        case .rectangle: self = .rectangle(id: id, value: try c.decode(RectangleGuide.self, forKey: .value))
        }
    }
}
