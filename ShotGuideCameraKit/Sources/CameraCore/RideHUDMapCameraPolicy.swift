import Foundation

/// HUDSPD1003: one scale and geographic reference for live, saved and offline maps.
public enum RideHUDMapCameraPolicy {
    public static let stationaryZoomLevel = 18.6 // Previous stationary 16.6 + two levels.
    public static let minimumZoomLevel = 14.7
    public static let maximumSpeedKilometersPerHour = 100.0
    public static let stationarySpeedMetersPerSecond = 0.35
    public static let mapBearingDegrees = 0.0 // North stays at the top, independent of phone/course.

    /// Explicit GPS-loss events prevent saved maps from carrying the last fix
    /// through an outage. The caller's next accepted fix resumes availability.
    public struct LocationAvailability: Codable, Equatable, Sendable {
        private var unavailableHostTimes: [Double] = []
        public init() {}

        public mutating func markUnavailable(at time: Double, latestFixHostTime: Double?) {
            guard time.isFinite else { return }
            if let fix = latestFixHostTime, !fix.isFinite || time < fix { return }
            if let last = unavailableHostTimes.last {
                guard time > last, let latestFixHostTime, latestFixHostTime > last else { return }
            }
            unavailableHostTimes.append(time)
            if unavailableHostTimes.count > 21_600 { unavailableHostTimes.removeFirst() }
        }

        public func isUnavailable(at time: Double, latestFixHostTime: Double?) -> Bool {
            guard let index = MediaTimelineSelection.latestIndex(sampleCount: unavailableHostTimes.count,
                at: time, timestamp: { unavailableHostTimes[$0] }) else { return false }
            return latestFixHostTime.map { $0 <= unavailableHostTimes[index] } ?? true
        }

        public func interruptsSegment(from start: Double, to end: Double) -> Bool {
            guard let index = MediaTimelineSelection.latestIndex(sampleCount: unavailableHostTimes.count,
                at: end, timestamp: { unavailableHostTimes[$0] }) else { return false }
            return unavailableHostTimes[index] > start
        }
    }

    public static func isUsableFix(
        latitude: Double, longitude: Double, horizontalAccuracy: Double,
        timestampSeconds: Double, nowSeconds: Double
    ) -> Bool {
        latitude.isFinite && longitude.isFinite
            && (-90...90).contains(latitude) && (-180...180).contains(longitude)
            && horizontalAccuracy.isFinite && (0...65).contains(horizontalAccuracy)
            && timestampSeconds.isFinite && nowSeconds.isFinite
            && abs(nowSeconds - timestampSeconds) <= 5
    }

    public static func zoomLevel(speedMetersPerSecond: Double?) -> Double {
        let speed = speedKilometersPerHour(speedMetersPerSecond)
        let floor = stationarySpeedMetersPerSecond * 3.6
        let movingSpeed = max(0, speed - floor)
        // Logarithmic ground coverage: most of the scale change is in the bicycle
        // band, then progressively wider coverage for motorcycles/downhill sports.
        let coverage = log2(1 + pow(movingSpeed / 15, 1.55))
        let maximumCoverage = log2(1 + pow((maximumSpeedKilometersPerHour - floor) / 15, 1.55))
        return stationaryZoomLevel
            - (stationaryZoomLevel - minimumZoomLevel) * coverage / maximumCoverage
    }

    public static func speedKilometersPerHour(_ metersPerSecond: Double?) -> Double {
        guard let metersPerSecond, metersPerSecond.isFinite, metersPerSecond >= 0 else { return 0 }
        // Clamp before multiplying so even very large finite input stays finite.
        return min(metersPerSecond, maximumSpeedKilometersPerHour / 3.6) * 3.6
    }

    public static func validCourse(_ degrees: Double?) -> Double? {
        guard let degrees, degrees.isFinite, (0..<360).contains(degrees) else { return nil }
        return degrees
    }

    public static func markerRotationDegrees(courseDegrees: Double?) -> Double {
        validCourse(courseDegrees) ?? 0
    }

    public static func headingText(courseDegrees: Double?) -> String {
        guard let course = validCourse(courseDegrees) else { return "N" }
        return "\(Int(course.rounded()) % 360)°"
    }

    public struct Offset: Equatable, Sendable {
        public let x: Double
        public let y: Double
    }

    /// Web Mercator in MapLibre's 512-point zoom convention. Unlike fitting the
    /// whole recorded route, this keeps the current fix centered at the live scale.
    public static func routeOffset(
        latitude: Double, longitude: Double,
        centerLatitude: Double, centerLongitude: Double,
        zoomLevel: Double
    ) -> Offset? {
        guard latitude.isFinite, longitude.isFinite,
              centerLatitude.isFinite, centerLongitude.isFinite,
              (-90...90).contains(latitude), (-180...180).contains(longitude),
              (-90...90).contains(centerLatitude), (-180...180).contains(centerLongitude),
              zoomLevel.isFinite else { return nil }
        let world = 512 * pow(2, min(max(zoomLevel, minimumZoomLevel), stationaryZoomLevel))
        var deltaLongitude = longitude - centerLongitude
        if deltaLongitude > 180 { deltaLongitude -= 360 }
        if deltaLongitude < -180 { deltaLongitude += 360 }
        func mercatorY(_ latitude: Double) -> Double {
            let radians = min(max(latitude, -85.051_128_78), 85.051_128_78) * .pi / 180
            return (1 - log(tan(.pi / 4 + radians / 2)) / .pi) / 2
        }
        return Offset(
            x: deltaLongitude / 360 * world,
            y: (mercatorY(latitude) - mercatorY(centerLatitude)) * world
        )
    }
}
