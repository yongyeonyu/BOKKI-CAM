import CameraContracts

/// MP4FOC1009: priority changes submission order, never the native sensor set
/// or the capability-qualified simultaneous groups.
public enum MultiPhotoCapturePriorityPolicy {
    public static func prioritizing(
        _ plan: MultiPhotoCapturePlan,
        preferredRole: MultiCameraRole?
    ) -> MultiPhotoCapturePlan {
        guard let preferredRole,
              let index = plan.phases.firstIndex(where: { $0.roles.contains(preferredRole) }),
              index != 0 else { return plan }
        var phases = plan.phases
        phases.insert(phases.remove(at: index), at: 0)
        return MultiPhotoCapturePlan(
            kind: plan.kind, phases: phases,
            isExactSimultaneous: plan.isExactSimultaneous, reason: plan.reason,
            strategy: plan.strategy, resolution: plan.resolution
        )
    }

    public static func submissionOrder(
        roles: [MultiCameraRole],
        preferredRole: MultiCameraRole?
    ) -> [Int] {
        var indices = Array(roles.indices)
        if let preferredRole, let index = roles.firstIndex(of: preferredRole), index != 0 {
            indices.insert(indices.remove(at: index), at: 0)
        }
        return indices
    }
}
