import CoreGraphics
import Foundation

public enum MediaTrackGeometryComponent: String, Equatable, Sendable {
    case naturalWidth
    case naturalHeight
    case presentationBounds
    case presentationWidth
    case presentationHeight
    case transform
    case rotation
}

public enum MediaTrackGeometryError: Error, Equatable, LocalizedError, Sendable {
    case nonFinite(MediaTrackGeometryComponent)
    case zero(MediaTrackGeometryComponent)
    case negative(MediaTrackGeometryComponent)
    case integerRangeExceeded(MediaTrackGeometryComponent)

    public var errorDescription: String? {
        switch self {
        case .nonFinite(let component):
            "The video geometry \(component.rawValue) is not finite."
        case .zero(let component):
            "The video geometry \(component.rawValue) is zero."
        case .negative(let component):
            "The video geometry \(component.rawValue) is negative."
        case .integerRangeExceeded(let component):
            "The video geometry \(component.rawValue) is outside the Int range."
        }
    }
}

public struct MediaTrackGeometry: Equatable, Sendable {
    public let encodedWidth: Int
    public let encodedHeight: Int
    public let presentationWidth: Int
    public let presentationHeight: Int
    public let rotationDegrees: Double

    public init(
        encodedWidth: Int,
        encodedHeight: Int,
        presentationWidth: Int,
        presentationHeight: Int,
        rotationDegrees: Double
    ) {
        self.encodedWidth = encodedWidth
        self.encodedHeight = encodedHeight
        self.presentationWidth = presentationWidth
        self.presentationHeight = presentationHeight
        self.rotationDegrees = rotationDegrees
    }
}

public enum MediaTrackGeometryValidator {
    public static func validate(
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform
    ) throws -> MediaTrackGeometry {
        let encodedWidth = try roundedDimension(
            naturalSize.width,
            component: .naturalWidth
        )
        let encodedHeight = try roundedDimension(
            naturalSize.height,
            component: .naturalHeight
        )
        try validateFinite(preferredTransform)

        let presentationBounds = CGRect(origin: .zero, size: naturalSize)
            .applying(preferredTransform)
            .standardized
        guard presentationBounds.origin.x.isFinite,
              presentationBounds.origin.y.isFinite,
              presentationBounds.size.width.isFinite,
              presentationBounds.size.height.isFinite,
              presentationBounds.maxX.isFinite,
              presentationBounds.maxY.isFinite else {
            throw MediaTrackGeometryError.nonFinite(.presentationBounds)
        }

        let presentationWidth = try roundedDimension(
            presentationBounds.width,
            component: .presentationWidth
        )
        let presentationHeight = try roundedDimension(
            presentationBounds.height,
            component: .presentationHeight
        )
        let rotationDegrees = atan2(preferredTransform.b, preferredTransform.a)
            * 180
            / .pi
        guard rotationDegrees.isFinite else {
            throw MediaTrackGeometryError.nonFinite(.rotation)
        }

        return MediaTrackGeometry(
            encodedWidth: encodedWidth,
            encodedHeight: encodedHeight,
            presentationWidth: presentationWidth,
            presentationHeight: presentationHeight,
            rotationDegrees: rotationDegrees
        )
    }

    private static func validateFinite(_ transform: CGAffineTransform) throws {
        guard transform.a.isFinite,
              transform.b.isFinite,
              transform.c.isFinite,
              transform.d.isFinite,
              transform.tx.isFinite,
              transform.ty.isFinite else {
            throw MediaTrackGeometryError.nonFinite(.transform)
        }
    }

    private static func roundedDimension(
        _ value: CGFloat,
        component: MediaTrackGeometryComponent
    ) throws -> Int {
        guard value.isFinite else {
            throw MediaTrackGeometryError.nonFinite(component)
        }
        guard value >= 0 else {
            throw MediaTrackGeometryError.negative(component)
        }
        let rounded = value.rounded()
        guard rounded > 0 else {
            throw MediaTrackGeometryError.zero(component)
        }
        guard let integer = Int(exactly: rounded) else {
            throw MediaTrackGeometryError.integerRangeExceeded(component)
        }
        return integer
    }
}
