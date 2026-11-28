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

    /// MPMEM1123: on a 4 GB phone (and smaller) the next Multi Photo shutter waits until the previous
    /// take's photos are processed and saved. iPhone 11 Pro was killed for memory (`vm-pageshortage`,
    /// 11/23) when a three-lens take was captured while the previous take was still being processed.
    /// Classes follow `WideExtendedComposition.maximumOutputPixels`: under 5 GiB is the 4 GB class.
    public static func holdsShutterUntilProcessed(physicalMemory: UInt64) -> Bool {
        Double(physicalMemory) / 1_073_741_824 < 5
    }

    /// NEXT1128: the long edge a still's cinema blur, glow and lens layers run at on a 4 GB phone and smaller (the
    /// colour stage and the detail stay at full size). nil runs them at the picture's own size. At 12 MP the layers'
    /// full-size half-float buffers took iPhone 11 Pro past 1 GB during a three-lens take, and it was killed.
    public static func cinemaStillLayerLongEdge(physicalMemory: UInt64) -> Double? {
        holdsShutterUntilProcessed(physicalMemory: physicalMemory) ? 2_016 : nil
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
