import CameraCore

public enum MultiPhotoProductionResultPolicy {
    public static let allowedRoles: [MultiCameraRole] = [
        .backUltraWide,
        .backWide,
        .backTelephoto
    ]

    public static func accepts(
        requestedRoles: [MultiCameraRole],
        capturedRoles: [MultiCameraRole]
    ) -> Bool {
        let allowed = Set(allowedRoles)
        let requested = Set(requestedRoles)
        return !requested.isEmpty
            && requested.count == requestedRoles.count
            && requested.isSubset(of: allowed)
            && capturedRoles.count == requestedRoles.count
            && Set(capturedRoles) == requested
    }

    /// AUDIT1113 (A4): what a take with fewer photos than requested is. `accepts` stays the rule for
    /// "every requested lens is present" (composition inputs); this one decides whether the take is
    /// SAVED. A partial take is saved with the lenses it has and names the missing ones.
    public enum Delivery: Equatable, Sendable {
        case complete
        case partial(missing: [MultiCameraRole])
        /// Nothing usable: no photo, a role outside the request/whitelist, or a duplicated role.
        case rejected
    }

    public static func delivery(
        requestedRoles: [MultiCameraRole],
        capturedRoles: [MultiCameraRole]
    ) -> Delivery {
        let allowed = Set(allowedRoles)
        let requested = Set(requestedRoles)
        let captured = Set(capturedRoles)
        guard !requested.isEmpty,
              requested.count == requestedRoles.count,
              requested.isSubset(of: allowed),
              !capturedRoles.isEmpty,
              captured.count == capturedRoles.count,
              captured.isSubset(of: requested) else { return .rejected }
        let missing = requestedRoles.filter { !captured.contains($0) }
        return missing.isEmpty ? .complete : .partial(missing: missing)
    }
}
