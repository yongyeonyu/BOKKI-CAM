import AVFoundation
import CameraCore
import CameraContracts
import CameraHardwareKit
import CameraInteractionKit
import CameraMediaProcessing
import CameraModesKit
import CameraUI
import CoreGraphics
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import Foundation
import StillModes
import VideoModes

// REFACTOR1116: ride HUD telemetry models moved out of CameraFeatureModels.swift unchanged.
enum RideHUDStyle: String, CaseIterable, Codable, Equatable, Sendable {
    case speedometer
    case dashboard

    var title: String {
        switch self {
        case .speedometer: "Speedometer"
        case .dashboard: "Dashboard"
        }
    }
}

// HUDSAV1005: share the legacy saved-output contract and activation policy.
typealias RideHUDDerivedOutputPolicy = RideHUDRecordingOutputPolicy

enum RideMeasurementSystem: String, Codable, Equatable, Sendable {
    case metric
    case imperial

    static func resolved(locale: Locale = .current) -> RideMeasurementSystem {
        switch locale.measurementSystem {
        case .metric:
            .metric
        case .uk, .us:
            .imperial
        default:
            .metric
        }
    }

    var speedUnit: String { self == .metric ? "km/h" : "mph" }
    var altitudeUnit: String { self == .metric ? "m" : "ft" }
    var distanceUnit: String { self == .metric ? "km" : "mi" }

    func speed(fromMetersPerSecond value: Double) -> Double {
        value * (self == .metric ? 3.6 : 2.236_936_292_1)
    }

    func altitude(fromMeters value: Double) -> Double {
        value * (self == .metric ? 1 : 3.280_839_895)
    }

    func distance(fromMeters value: Double) -> Double {
        value / (self == .metric ? 1_000 : 1_609.344)
    }

    func paceSecondsPerUnit(fromMetersPerSecond value: Double) -> Double? {
        guard value >= 0.5 else { return nil }
        return (self == .metric ? 1_000 : 1_609.344) / value
    }

    func paceSecondsPerUnit(for state: RideTelemetryState) -> Double? {
        state.paceSecondsPerKilometer.map { $0 * (self == .metric ? 1 : 1.609344) }
    }
}

struct RideTelemetryInput: Equatable, Sendable {
    let timestamp: Date
    let latitude: Double
    let longitude: Double
    let speedMetersPerSecond: Double?
    let altitudeMeters: Double?
    let horizontalAccuracy: Double
    let verticalAccuracy: Double?
    let courseDegrees: Double?
    let isFullAccuracy: Bool
}

struct RideTelemetryState: Codable, Equatable, Sendable {
    let timestamp: Date
    let latitude: Double
    let longitude: Double
    let speedMetersPerSecond: Double?
    let altitudeMeters: Double?
    let horizontalAccuracy: Double
    let courseDegrees: Double?
    var distanceMeters: Double
    let gradePercent: Double?
    var elapsedSeconds: Double
    var accelerationG: Double? = nil
    // MAPDIR1005: optional fields keep existing capture journals readable.
    var headingDegrees: Double? = nil
    var mapOrientation: RideHUDMapOrientation? = nil
    // HUDREC1009: absent in old journals, which retain their instantaneous pace.
    var recordingMetrics: RideRecordingMetrics.Measurement? = nil

    var paceSecondsPerKilometer: Double? {
        if let recordingMetrics { return recordingMetrics.paceSecondsPerKilometer }
        guard let speedMetersPerSecond, speedMetersPerSecond >= 0.5 else { return nil }
        return 1_000 / speedMetersPerSecond
    }

    func applyingRecordingMetrics(_ metrics: RideRecordingMetrics.Measurement) -> Self {
        var updated = self
        updated.distanceMeters = metrics.distanceMeters
        updated.elapsedSeconds = metrics.elapsedSeconds
        updated.recordingMetrics = metrics
        return updated
    }
}

struct RideTelemetryTimelineSample: Codable, Equatable, Sendable {
    let hostTimeSeconds: Double
    let state: RideTelemetryState
}

struct RideTelemetryTimeline: Codable, Equatable, Sendable {
    private(set) var samples: [RideTelemetryTimelineSample] = []
    // GPSHUD1004: optional for older journals; no synthetic GPS sample is added.
    private(set) var presentationClock: MediaWallClock?
    // HUDSPD1003: optional for compatibility with existing capture journals.
    private var locationAvailability: RideHUDMapCameraPolicy.LocationAvailability?
    // MAPDIR1005: heading/mode updates must not refresh the GPS presence clock.
    private var mapDirections: RideHUDMapDirectionTimeline?
    static let maximumSampleCount = 21_600

    init() {}

    mutating func beginPresentation(atHostSeconds seconds: Double, timestamp: Date) {
        presentationClock = MediaWallClock(hostTimeSeconds: seconds, timestamp: timestamp)
    }

    var hasPresentation: Bool { presentationClock != nil || !samples.isEmpty }

    func presentationTimestamp(atMediaSeconds seconds: Double, commonStartSeconds: Double) -> Date? {
        guard seconds.isFinite, commonStartSeconds.isFinite else { return nil }
        let anchor = presentationClock ?? samples.first.flatMap {
            MediaWallClock(hostTimeSeconds: $0.hostTimeSeconds, timestamp: $0.state.timestamp)
        }
        return anchor?.timestamp(atHostSeconds: commonStartSeconds + max(0, seconds))
    }

    mutating func markLocationUnavailable(atHostSeconds seconds: Double) {
        var availability = locationAvailability ?? .init()
        availability.markUnavailable(at: seconds, latestFixHostTime: samples.last?.hostTimeSeconds)
        locationAvailability = availability
    }

    mutating func append(_ sample: RideTelemetryTimelineSample) {
        guard sample.hostTimeSeconds.isFinite else { return }
        if let last = samples.last, sample.hostTimeSeconds < last.hostTimeSeconds { return }
        if samples.last?.hostTimeSeconds == sample.hostTimeSeconds {
            samples[samples.count - 1] = sample
        } else {
            samples.append(sample)
        }
        if samples.count > Self.maximumSampleCount {
            samples.removeFirst(samples.count - Self.maximumSampleCount)
        }
    }

    mutating func appendMapDirection(atHostSeconds seconds: Double, headingDegrees: Double?,
                                    orientation: RideHUDMapOrientation) {
        var directions = mapDirections ?? .init()
        directions.append(atHostSeconds: seconds, headingDegrees: headingDegrees, orientation: orientation)
        mapDirections = directions
    }

    var mapDirectionSampleCount: Int { mapDirections?.samples.count ?? 0 }

    func mapOrientationChangeHostTimes(fallback: RideHUDMapOrientation) -> [Double] {
        mapDirections?.orientationChangeHostTimes(fallback: fallback) ?? []
    }

    func state(atMediaSeconds mediaSeconds: Double, commonStartSeconds: Double) -> RideTelemetryState? {
        guard var state = locationState(atMediaSeconds: mediaSeconds, commonStartSeconds: commonStartSeconds) else { return nil }
        if let direction = mapDirections?.latest(atHostSeconds: commonStartSeconds + max(0, mediaSeconds)) {
            state.headingDegrees = direction.headingDegrees
            state.mapOrientation = direction.orientation
        }
        return state
    }

    private func locationState(atMediaSeconds mediaSeconds: Double, commonStartSeconds: Double) -> RideTelemetryState? {
        guard mediaSeconds.isFinite, commonStartSeconds.isFinite, !samples.isEmpty else { return nil }
        let target = commonStartSeconds + max(0, mediaSeconds)
        guard target >= samples[0].hostTimeSeconds - 2 else { return nil }
        if let availability = locationAvailability {
            let fixIndex = MediaTimelineSelection.latestIndex(sampleCount: samples.count, at: target,
                timestamp: { samples[$0].hostTimeSeconds })
            guard !availability.isUnavailable(at: target,
                latestFixHostTime: fixIndex.map { samples[$0].hostTimeSeconds }) else { return nil }
        }
        if target >= samples[samples.count - 1].hostTimeSeconds {
            let last = samples[samples.count - 1]
            return target - last.hostTimeSeconds <= 10 ? last.state : nil
        }

        var lower = 0
        var upper = samples.count - 1
        while lower + 1 < upper {
            let middle = (lower + upper) / 2
            if samples[middle].hostTimeSeconds <= target {
                lower = middle
            } else {
                upper = middle
            }
        }
        let lhs = samples[lower]
        let rhs = samples[upper]
        if locationAvailability?.interruptsSegment(from: lhs.hostTimeSeconds, to: rhs.hostTimeSeconds) == true {
            return lhs.state // Never interpolate future movement backwards across a GPS outage.
        }
        let duration = rhs.hostTimeSeconds - lhs.hostTimeSeconds
        guard duration > 0 else { return lhs.state }
        if duration > 10 {
            return target - lhs.hostTimeSeconds <= 10 ? lhs.state : nil
        }
        let progress = min(max((target - lhs.hostTimeSeconds) / duration, 0), 1)
        return Self.interpolate(lhs.state, rhs.state, progress: progress)
    }

    private static func interpolate(
        _ lhs: RideTelemetryState,
        _ rhs: RideTelemetryState,
        progress: Double
    ) -> RideTelemetryState {
        func scalar(_ a: Double, _ b: Double) -> Double { a + (b - a) * progress }
        func optional(_ a: Double?, _ b: Double?) -> Double? {
            switch (a, b) {
            case let (.some(a), .some(b)): scalar(a, b)
            case let (.some(a), .none): a
            case let (.none, .some(b)): b
            case (.none, .none): nil
            }
        }
        return RideTelemetryState(
            timestamp: progress < 0.5 ? lhs.timestamp : rhs.timestamp,
            latitude: scalar(lhs.latitude, rhs.latitude),
            longitude: scalar(lhs.longitude, rhs.longitude),
            speedMetersPerSecond: optional(lhs.speedMetersPerSecond, rhs.speedMetersPerSecond),
            altitudeMeters: optional(lhs.altitudeMeters, rhs.altitudeMeters),
            horizontalAccuracy: scalar(lhs.horizontalAccuracy, rhs.horizontalAccuracy),
            courseDegrees: progress < 0.5 ? lhs.courseDegrees : rhs.courseDegrees,
            distanceMeters: scalar(lhs.distanceMeters, rhs.distanceMeters),
            gradePercent: optional(lhs.gradePercent, rhs.gradePercent),
            elapsedSeconds: scalar(lhs.elapsedSeconds, rhs.elapsedSeconds),
            accelerationG: optional(lhs.accelerationG, rhs.accelerationG),
            headingDegrees: progress < 1 ? lhs.headingDegrees : rhs.headingDegrees,
            // A button tap changes mode at its timestamp, never halfway before it.
            mapOrientation: progress < 1 ? lhs.mapOrientation : rhs.mapOrientation,
            recordingMetrics: lhs.recordingMetrics != nil && rhs.recordingMetrics != nil
                ? .init(distanceMeters: scalar(lhs.distanceMeters, rhs.distanceMeters),
                        elapsedSeconds: scalar(lhs.elapsedSeconds, rhs.elapsedSeconds)) : nil
        )
    }
}

struct RideTelemetryReducer: Sendable {
    private(set) var state: RideTelemetryState?
    private var previousInput: RideTelemetryInput?
    private var recordingMetrics = RideRecordingMetrics()

    mutating func beginRecording(at timestamp: Date) -> RideRecordingMetrics.Measurement {
        recordingMetrics.begin(atSeconds: timestamp.timeIntervalSince1970)
        state = state?.applyingRecordingMetrics(recordingMetrics.measurement)
        return recordingMetrics.measurement
    }

    mutating func finishRecording(at timestamp: Date) -> RideRecordingMetrics.Measurement {
        recordingMetrics.finish(atSeconds: timestamp.timeIntervalSince1970)
        state = state?.applyingRecordingMetrics(recordingMetrics.measurement)
        return recordingMetrics.measurement
    }

    mutating func cancelRecording() -> RideRecordingMetrics.Measurement {
        recordingMetrics.reset()
        state = state?.applyingRecordingMetrics(recordingMetrics.measurement)
        return recordingMetrics.measurement
    }

    mutating func markLocationUnavailable() {
        previousInput = nil
    }

    mutating func clearLocation() {
        previousInput = nil
        state = nil
    }

    mutating func reset() {
        state = nil
        recordingMetrics.reset()
        previousInput = nil
    }

    @discardableResult
    mutating func consume(
        _ input: RideTelemetryInput,
        now: Date? = nil
    ) -> RideTelemetryState? {
        guard input.latitude.isFinite,
              input.longitude.isFinite,
              (-90...90).contains(input.latitude),
              (-180...180).contains(input.longitude),
              input.horizontalAccuracy.isFinite,
              input.horizontalAccuracy >= 0,
              input.horizontalAccuracy <= 65 else { return state }
        if let now, abs(now.timeIntervalSince(input.timestamp)) > 5 { return state }

        if let previousInput, input.timestamp <= previousInput.timestamp { return state }
        let rawSpeed = input.speedMetersPerSecond.flatMap {
            $0.isFinite && $0 >= 0 ? ($0 < 0.35 ? 0 : $0) : nil
        }
        let speed: Double? = if let rawSpeed,
                                let previous = state?.speedMetersPerSecond {
            previous + (rawSpeed - previous) * 0.35
        } else {
            rawSpeed
        }

        var grade = state?.gradePercent
        if let previousInput {
            let elapsed = input.timestamp.timeIntervalSince(previousInput.timestamp)
            let segment = Self.distanceMeters(from: previousInput, to: input)
            let maximumPlausible = max(80, elapsed * 70)
            if elapsed > 0, elapsed <= 30, segment >= 1, segment <= maximumPlausible {
                recordingMetrics.consume(segmentDistanceMeters: segment,
                    fromSeconds: previousInput.timestamp.timeIntervalSince1970,
                    toSeconds: input.timestamp.timeIntervalSince1970)
                if segment >= 5,
                   let previousAltitude = previousInput.altitudeMeters,
                   let altitude = input.altitudeMeters,
                   previousInput.verticalAccuracy.map({ $0 <= 50 }) ?? false,
                   input.verticalAccuracy.map({ $0 <= 50 }) ?? false {
                    let rawGrade = min(max((altitude - previousAltitude) / segment * 100, -30), 30)
                    grade = grade.map { $0 + (rawGrade - $0) * 0.25 } ?? rawGrade
                }
            }
        }

        let validCourse = input.courseDegrees.flatMap {
            $0.isFinite && $0 >= 0 ? $0.truncatingRemainder(dividingBy: 360) : nil
        }
        let validAltitude: Double? = input.altitudeMeters.flatMap { altitude -> Double? in
            guard altitude.isFinite,
                  input.verticalAccuracy.map({ $0 >= 0 && $0 <= 50 }) ?? false else { return nil }
            return altitude
        }
        recordingMetrics.observe(atSeconds: input.timestamp.timeIntervalSince1970)
        let metrics = recordingMetrics.measurement
        let next = RideTelemetryState(
            timestamp: input.timestamp,
            latitude: input.latitude,
            longitude: input.longitude,
            speedMetersPerSecond: speed,
            altitudeMeters: validAltitude,
            horizontalAccuracy: input.horizontalAccuracy,
            courseDegrees: validCourse,
            distanceMeters: metrics.distanceMeters,
            gradePercent: grade,
            elapsedSeconds: metrics.elapsedSeconds,
            recordingMetrics: metrics
        )
        previousInput = input
        state = next
        return next
    }

    private static func distanceMeters(
        from lhs: RideTelemetryInput,
        to rhs: RideTelemetryInput
    ) -> Double {
        let radius = 6_371_000.0
        let latitude1 = lhs.latitude * .pi / 180
        let latitude2 = rhs.latitude * .pi / 180
        let deltaLatitude = (rhs.latitude - lhs.latitude) * .pi / 180
        let deltaLongitude = (rhs.longitude - lhs.longitude) * .pi / 180
        let a = sin(deltaLatitude / 2) * sin(deltaLatitude / 2)
            + cos(latitude1) * cos(latitude2)
            * sin(deltaLongitude / 2) * sin(deltaLongitude / 2)
        return radius * 2 * atan2(sqrt(a), sqrt(max(0, 1 - a)))
    }
}
