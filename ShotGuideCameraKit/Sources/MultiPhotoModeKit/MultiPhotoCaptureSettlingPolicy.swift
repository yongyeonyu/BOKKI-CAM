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
    private var requiredStableSince: Double?
    private var lastSamples: [MultiPhotoCaptureSettlingSample] = []
    public private(set) var unsettledRoles: [MultiCameraRole] = []

    // IP11V1013A: a rebuilt still graph needs time for native AF/AE startup.
    // Reused preview graphs retain the shorter deadline and the same 150ms gate.
    public let timeoutSeconds: Double
    /// MPFASTAF1016A: roles the user explicitly focused/locked must settle (sharp); every other
    /// role is captured automatically once this cap elapses. `nil` keeps the strict all-roles gate.
    public let automaticRoleCapSeconds: Double?
    public let userFocusedRoles: Set<MultiCameraRole>

    public init(isPreparedGraph: Bool = true, automaticRoleCapSeconds: Double? = nil,
                userFocusedRoles: Set<MultiCameraRole> = []) {
        timeoutSeconds = isPreparedGraph ? 2 : 5
        self.automaticRoleCapSeconds = automaticRoleCapSeconds
        self.userFocusedRoles = userFocusedRoles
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
        if let cap = automaticRoleCapSeconds {
            // Only the user-focused roles are required to be settled; the rest never block past the cap.
            let required = Set(samples.map(\.role)).intersection(userFocusedRoles)
            let requiredUnsettled = unsettledRoles.filter { required.contains($0) }
            if !sameRoles || !requiredUnsettled.isEmpty { requiredStableSince = nil }
            if requiredUnsettled.isEmpty, requiredStableSince == nil { requiredStableSince = elapsedSeconds }
            let requiredStable = required.isEmpty
                || (requiredUnsettled.isEmpty
                    && elapsedSeconds - (requiredStableSince ?? elapsedSeconds) >= 0.15)
            if requiredStable, elapsedSeconds >= cap { return .ready }
            if elapsedSeconds >= timeoutSeconds { return requiredUnsettled.isEmpty ? .ready : .timedOut }
            return .waiting
        }
        return elapsedSeconds >= timeoutSeconds ? .timedOut : .waiting
    }
}
