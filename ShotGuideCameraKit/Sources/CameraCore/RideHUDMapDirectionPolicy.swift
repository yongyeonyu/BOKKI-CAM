import Foundation

/// MAPDIR1005: pure orientation and direction math shared by live and saved maps.
public enum RideHUDMapOrientation: String, Codable, CaseIterable, Sendable {
    case northUp
    case courseUp
}

/// MAPDIR1005: direction events do not advance the GPS fix clock or consume its
/// history. Six hours at the service's maximum 5 Hz remains bounded in memory.
public struct RideHUDMapDirectionTimeline: Codable, Equatable, Sendable {
    public struct Sample: Codable, Equatable, Sendable {
        public let hostTimeSeconds: Double
        public let headingDegrees: Double?
        public let orientation: RideHUDMapOrientation
    }
    public private(set) var samples: [Sample] = []
    public static let maximumSampleCount = 108_000
    public init() {}

    public mutating func append(atHostSeconds seconds: Double, headingDegrees: Double?,
                                orientation: RideHUDMapOrientation) {
        guard seconds.isFinite, samples.last.map({ seconds >= $0.hostTimeSeconds }) ?? true else { return }
        let heading = headingDegrees.flatMap { $0.isFinite && (0..<360).contains($0) ? $0 : nil }
        let sample = Sample(hostTimeSeconds: seconds, headingDegrees: heading, orientation: orientation)
        if let last = samples.last, last.hostTimeSeconds == seconds {
            samples[samples.count - 1] = sample
        } else if samples.last?.headingDegrees != heading || samples.last?.orientation != orientation {
            samples.append(sample)
        }
        if samples.count > Self.maximumSampleCount {
            samples.removeFirst(samples.count - Self.maximumSampleCount)
        }
    }

    public func latest(atHostSeconds seconds: Double) -> Sample? {
        guard seconds.isFinite else { return nil }
        var lower = 0, upper = samples.count
        while lower < upper {
            let mid = (lower + upper) / 2
            if samples[mid].hostTimeSeconds <= seconds { lower = mid + 1 } else { upper = mid }
        }
        return lower > 0 ? samples[lower - 1] : nil
    }

    public func orientationChangeHostTimes(fallback: RideHUDMapOrientation) -> [Double] {
        var previous = fallback
        return samples.compactMap { sample in
            defer { previous = sample.orientation }
            return sample.orientation != previous ? sample.hostTimeSeconds : nil
        }
    }
}

/// MAPDIR1005: keeps map rotation and direction markers consistent across renderers.
public enum RideHUDMapDirectionPolicy {
    /// A compass tick cannot resurrect stale GPS or an invalid heading.
    public static func compassHeadingDegrees(trueHeading: Double, magneticHeading: Double,
                                            accuracyDegrees: Double, timestampSeconds: Double,
                                            nowSeconds: Double) -> Double? {
        guard accuracyDegrees.isFinite, accuracyDegrees >= 0,
              timestampSeconds.isFinite, nowSeconds.isFinite,
              nowSeconds - timestampSeconds >= -2,
              nowSeconds - timestampSeconds <= 5 else { return nil }
        return validHeading(trueHeading) ?? validHeading(magneticHeading)
    }

    /// Returns the clockwise bearing from north used by the map renderer.
    public static func bearingDegrees(
        orientation: RideHUDMapOrientation,
        courseDegrees: Double?,
        headingDegrees: Double?,
        speedMetersPerSecond: Double?
    ) -> Double {
        guard orientation == .courseUp else { return 0 }
        return worldDirectionDegrees(
            courseDegrees: courseDegrees,
            headingDegrees: headingDegrees,
            speedMetersPerSecond: speedMetersPerSecond
        )
    }

    /// Returns the selected world direction relative to the map's bearing.
    public static func markerRotationDegrees(
        courseDegrees: Double?,
        headingDegrees: Double?,
        speedMetersPerSecond: Double?,
        bearingDegrees: Double
    ) -> Double {
        let direction = worldDirectionDegrees(
            courseDegrees: courseDegrees,
            headingDegrees: headingDegrees,
            speedMetersPerSecond: speedMetersPerSecond
        )
        return signedAngle(direction - normalizedAngle(bearingDegrees))
    }

    /// Returns the north marker's screen rotation for the current map bearing.
    public static func northRotationDegrees(bearingDegrees: Double) -> Double {
        signedAngle(-normalizedAngle(bearingDegrees))
    }

    /// Rotates a north-up projected offset into the map's bearing-aligned frame.
    /// Screen coordinates use x-right/y-down, so an eastward bearing moves east up.
    public static func rotatedOffset(
        _ offset: RideHUDMapCameraPolicy.Offset,
        bearingDegrees: Double
    ) -> RideHUDMapCameraPolicy.Offset {
        let radians = normalizedAngle(bearingDegrees) * .pi / 180
        let cosine = cos(radians)
        let sine = sin(radians)
        return .init(
            x: cosine * offset.x + sine * offset.y,
            y: -sine * offset.x + cosine * offset.y
        )
    }

    private static func worldDirectionDegrees(
        courseDegrees: Double?,
        headingDegrees: Double?,
        speedMetersPerSecond: Double?
    ) -> Double {
        let course = RideHUDMapCameraPolicy.validCourse(courseDegrees)
        let heading = validHeading(headingDegrees)
        let speed = speedMetersPerSecond.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let isMoving = speed.map { $0 > RideHUDMapCameraPolicy.stationarySpeedMetersPerSecond } ?? false

        if isMoving {
            return course ?? heading ?? 0
        }
        return heading ?? course ?? 0
    }

    private static func validHeading(_ degrees: Double?) -> Double? {
        guard let degrees, degrees.isFinite, (0..<360).contains(degrees) else { return nil }
        return degrees
    }

    private static func normalizedAngle(_ degrees: Double) -> Double {
        guard degrees.isFinite else { return 0 }
        let normalized = degrees.truncatingRemainder(dividingBy: 360)
        return normalized < 0 ? normalized + 360 : normalized
    }

    /// Produces the shortest signed representation in [-180, 180].
    private static func signedAngle(_ degrees: Double) -> Double {
        let normalized = normalizedAngle(degrees)
        return normalized > 180 ? normalized - 360 : normalized
    }
}
