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
}
