import CameraContracts

public struct MultiPhotoCaptureSettlingSample: Sendable {
    public let role: MultiCameraRole
    public let isAdjustingFocus: Bool
    public let isAdjustingExposure: Bool
    public let isAutoFocusScanPending: Bool
    public let lensPosition: Double?

    public init(role: MultiCameraRole, isAdjustingFocus: Bool, isAdjustingExposure: Bool,
                isAutoFocusScanPending: Bool, lensPosition: Double?) {
        self.role = role
        self.isAdjustingFocus = isAdjustingFocus
        self.isAdjustingExposure = isAdjustingExposure
        self.isAutoFocusScanPending = isAutoFocusScanPending
        self.lensPosition = lensPosition
    }
}

/// MP4FOC1009: output readiness alone does not establish AF/AE readiness after
/// a capture graph change. A brief stable window also catches lens movement
/// between two hardware adjusting-state notifications. This is not an optical
/// sharpness test and does not classify a near-limit lens position as success.
public struct MultiPhotoCaptureSettlingPolicy: Sendable {
    public enum Decision: Equatable, Sendable {
        case waiting
        case ready
        case timedOut
    }

    private var stableSince: Double?
    private var lastSamples: [MultiPhotoCaptureSettlingSample] = []
    public private(set) var unsettledRoles: [MultiCameraRole] = []

    // IP11V1013A: a rebuilt still graph needs time for native AF/AE startup.
    // Reused preview graphs retain the shorter deadline and the same 150ms gate.
    public let timeoutSeconds: Double

    public init(isPreparedGraph: Bool = true) {
        timeoutSeconds = isPreparedGraph ? 2 : 5
    }

    public mutating func observe(
        _ samples: [MultiPhotoCaptureSettlingSample],
        elapsedSeconds: Double
    ) -> Decision {
        unsettledRoles = samples.compactMap { sample in
            let previous = lastSamples.first(where: { $0.role == sample.role })
            let lensMoved: Bool
            if let position = sample.lensPosition, let old = previous?.lensPosition {
                lensMoved = !position.isFinite || !old.isFinite || abs(position - old) > 0.003
            } else {
                lensMoved = sample.lensPosition.map { !$0.isFinite } ?? false
            }
            return sample.isAdjustingFocus || sample.isAdjustingExposure
                || sample.isAutoFocusScanPending || lensMoved ? sample.role : nil
        }
        let sameRoles = samples.map(\.role) == lastSamples.map(\.role)
        lastSamples = samples
        guard !samples.isEmpty, elapsedSeconds.isFinite, elapsedSeconds >= 0 else {
            stableSince = nil
            return .timedOut
        }
        if !sameRoles || !unsettledRoles.isEmpty { stableSince = nil }
        if unsettledRoles.isEmpty {
            if stableSince == nil { stableSince = elapsedSeconds }
            if elapsedSeconds - (stableSince ?? elapsedSeconds) >= 0.15 { return .ready }
        }
        return elapsedSeconds >= timeoutSeconds ? .timedOut : .waiting
    }
}
