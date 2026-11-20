import Foundation

public struct DualCaptureStorageBudget: Equatable, Sendable {
    public static let safeWriteFraction = 0.70
    public static let defaultContainerOverheadBitsPerSecond = 256_000

    public let measuredWriteBytesPerSecond: Double?
    public let safeWriteBitsPerSecond: Int?
    public let reservedNonVideoBitsPerSecond: Int

    public init(
        measuredWriteBytesPerSecond: Double?,
        reservedNonVideoBitsPerSecond: Int = defaultContainerOverheadBitsPerSecond
    ) {
        let validMeasurement: Double?
        if let value = measuredWriteBytesPerSecond, value.isFinite, value > 0 {
            validMeasurement = value
        } else {
            validMeasurement = nil
        }
        self.measuredWriteBytesPerSecond = validMeasurement
        safeWriteBitsPerSecond = validMeasurement.map { value in
            Int(max(0, value * Self.safeWriteFraction * 8).rounded(.down))
        }
        self.reservedNonVideoBitsPerSecond = max(0, reservedNonVideoBitsPerSecond)
    }

    public var maximumVideoBitsPerSecond: Int? {
        safeWriteBitsPerSecond.map { max(0, $0 - reservedNonVideoBitsPerSecond) }
    }

    public func requiredBitsPerSecond(videoBitsPerSecond: Int) -> Int {
        max(0, videoBitsPerSecond) + reservedNonVideoBitsPerSecond
    }

    public func state(for videoBitsPerSecond: Int) -> String {
        guard let maximumVideoBitsPerSecond else { return "unknown" }
        return videoBitsPerSecond <= maximumVideoBitsPerSecond ? "within" : "over"
    }
}

public enum DualCaptureStoragePressureState: String, Codable, Equatable, Sendable {
    case normal
    case bandwidthWarning
    case bitrateReduce
    case resolutionFPSReduce
    case emergencyDrop

    /// C6 (PAIDQA1120): quality-reducing states no longer rotate to a smaller segment profile. The
    /// reduction was an 8-bit BGRA corner crop and the merge re-encoded the whole take; under critical
    /// pressure the take ends within seconds instead.
    public var replacesSegmentProfile: Bool {
        switch self {
        case .normal, .bandwidthWarning: return true
        case .bitrateReduce, .resolutionFPSReduce, .emergencyDrop: return false
        }
    }

    public var adaptationAction: DualCaptureStorageAdaptationAction {
        switch self {
        case .normal: return .keepProfile
        case .bandwidthWarning: return .observe
        case .bitrateReduce: return .lowerBitrateAtNextSegment
        case .resolutionFPSReduce: return .lowerResolutionOrFPSAtNextSegment
        case .emergencyDrop: return .dropVideoFrames
        }
    }

    fileprivate var next: Self? {
        switch self {
        case .normal: return .bandwidthWarning
        case .bandwidthWarning: return .bitrateReduce
        case .bitrateReduce: return .resolutionFPSReduce
        case .resolutionFPSReduce: return .emergencyDrop
        case .emergencyDrop: return nil
        }
    }

    fileprivate var previous: Self? {
        switch self {
        case .normal: return nil
        case .bandwidthWarning: return .normal
        case .bitrateReduce: return .bandwidthWarning
        case .resolutionFPSReduce: return .bitrateReduce
        case .emergencyDrop: return .resolutionFPSReduce
        }
    }
}

public enum DualCaptureStorageAdaptationAction: String, Codable, Equatable, Sendable {
    case keepProfile
    case observe
    case lowerBitrateAtNextSegment
    case lowerResolutionOrFPSAtNextSegment
    case dropVideoFrames
}

public struct DualCaptureStoragePressureTransition: Equatable, Sendable {
    public let from: DualCaptureStoragePressureState
    public let to: DualCaptureStoragePressureState
    public let action: DualCaptureStorageAdaptationAction
    public let reason: String
}

public struct DualCaptureStoragePressureController: Equatable, Sendable {
    private static let minimumStateDwellSeconds: TimeInterval = 2
    private static let healthySamplesToRecover = 2
    private static let backPressureWarningRate = 0.05

    public private(set) var state: DualCaptureStoragePressureState = .normal
    private var pressureSamples = 0
    private var healthySamples = 0
    private var stateEnteredAt: TimeInterval?

    public init() {}

    public var adaptationAction: DualCaptureStorageAdaptationAction { state.adaptationAction }

    public mutating func observe(
        requiredBitsPerSecond: Int,
        safeVideoBitsPerSecond: Int?,
        backPressureRate: Double,
        now: TimeInterval,
        critical: Bool = false
    ) -> DualCaptureStoragePressureTransition? {
        guard now.isFinite else { return nil }
        let storageOverBudget = safeVideoBitsPerSecond.map {
            requiredBitsPerSecond > max(0, $0)
        } ?? false
        let writerUnderPressure = backPressureRate.isFinite
            && backPressureRate >= Self.backPressureWarningRate
        let overloaded = storageOverBudget || writerUnderPressure

        // Throughput uncertainty and writer backpressure remain visible to the
        // caller, but only a critical resource state may reduce capture quality.
        // A noncritical observation also clears any prior critical reduction in
        // one step so the next boundary can use the normal capture profile.
        if !critical {
            let target: DualCaptureStoragePressureState = (storageOverBudget
                || writerUnderPressure || safeVideoBitsPerSecond == nil)
                ? .bandwidthWarning : .normal
            guard target != state else {
                pressureSamples = 0
                healthySamples = 0
                stateEnteredAt = now
                return nil
            }
            let previous = state
            state = target
            stateEnteredAt = now
            pressureSamples = 0
            healthySamples = 0
            let reason: String
            if target == .bandwidthWarning {
                if storageOverBudget { reason = "storage_over_budget" }
                else if writerUnderPressure { reason = "writer_back_pressure" }
                else { reason = "storage_estimate_unavailable" }
            } else {
                reason = "noncritical_recovery"
            }
            return DualCaptureStoragePressureTransition(
                from: previous,
                to: target,
                action: target.adaptationAction,
                reason: reason
            )
        }

        let enteredAt = stateEnteredAt ?? now
        guard now - enteredAt >= Self.minimumStateDwellSeconds || stateEnteredAt == nil else {
            if overloaded {
                pressureSamples += 1
                healthySamples = 0
            } else {
                healthySamples += 1
                pressureSamples = 0
            }
            return nil
        }

        if overloaded {
            pressureSamples += 1
            healthySamples = 0
            guard let next = state.next else { return nil }
            let previous = state
            state = next
            stateEnteredAt = now
            pressureSamples = 0
            return DualCaptureStoragePressureTransition(
                from: previous,
                to: next,
                action: next.adaptationAction,
                reason: storageOverBudget ? "storage_over_budget" : "writer_back_pressure"
            )
        }

        pressureSamples = 0
        healthySamples += 1
        guard healthySamples >= Self.healthySamplesToRecover,
              let previous = state.previous else { return nil }
        let oldState = state
        state = previous
        stateEnteredAt = now
        healthySamples = 0
        return DualCaptureStoragePressureTransition(
            from: oldState,
            to: previous,
            action: previous.adaptationAction,
            reason: "healthy_hysteresis"
        )
    }
}
