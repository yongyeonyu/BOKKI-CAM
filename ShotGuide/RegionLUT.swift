import Foundation
import LUTKit

struct RegionLUTSnapshot: Codable, Equatable, Sendable {
    let person: CubeLUT?
    let personIntensity: Double
    let background: CubeLUT?
    let backgroundIntensity: Double

    init(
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

    var hasEffect: Bool {
        Self.isActive(person, intensity: personIntensity)
            || Self.isActive(background, intensity: backgroundIntensity)
    }

    var metadataIdentifier: String {
        let identifiers = [person, background]
            .compactMap { cube -> String? in
                guard let cube, cube.descriptor.identifier != "identity" else { return nil }
                return cube.descriptor.identifier
            }
        return identifiers.isEmpty ? "identity" : "regions-" + identifiers.joined(separator: "-")
    }

    var maximumIntensity: Double {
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
