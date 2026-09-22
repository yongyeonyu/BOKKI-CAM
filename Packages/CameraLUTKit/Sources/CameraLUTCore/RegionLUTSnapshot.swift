import Foundation

public struct RegionLUTSnapshot: Codable, Equatable, Sendable {
    public let person: CubeLUT?
    public let personIntensity: Double
    public let background: CubeLUT?
    public let backgroundIntensity: Double

    public init(
        person: CubeLUT?,
        personIntensity: Double,
        background: CubeLUT?,
        backgroundIntensity: Double
    ) {
        self.person = person
        self.personIntensity = personIntensity
        self.background = background
        self.backgroundIntensity = backgroundIntensity
    }

    public var hasEffect: Bool {
        Self.isActive(person, intensity: personIntensity)
            || Self.isActive(background, intensity: backgroundIntensity)
    }

    public var metadataIdentifier: String {
        let identifiers = [person, background]
            .compactMap { cube -> String? in
                guard let cube, cube.descriptor.identifier != "identity" else { return nil }
                return cube.descriptor.identifier
            }
        return identifiers.isEmpty ? "identity" : "regions-" + identifiers.joined(separator: "-")
    }

    public var maximumIntensity: Double {
        max(
            LUTIntensity.clamped(personIntensity),
            LUTIntensity.clamped(backgroundIntensity)
        )
    }

    private static func isActive(_ cube: CubeLUT?, intensity: Double) -> Bool {
        guard let cube,
              cube.descriptor.identifier != "identity" else { return false }
        return LUTIntensity.clamped(intensity) > 0
    }
}
