import CameraContracts

public enum DualAspectAudioRoutingMode: String, Codable, Sendable {
    case independent
    case sharedFallback
    case unavailable
}

public enum DualAspectAudioFallbackReason: String, Codable, Sendable {
    case noAvailableRoutes
    case onlyOneAvailableRoute
    case directionalRoutesUnavailable
    case missingDirectionalRoute
}

/// Immutable public-route snapshot used to plan Dual Aspect audio before any
/// capture graph is wired. The route ID is the only identity used downstream.
public struct DualAspectAudioRouteSnapshot: Codable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let position: CameraPosition?
    public let channelCount: Int

    public init(
        id: String,
        label: String,
        position: CameraPosition? = nil,
        channelCount: Int = 1
    ) {
        self.id = id
        self.label = label
        self.position = position
        self.channelCount = max(1, channelCount)
    }
}

/// Deterministic pane assignment for a captured route snapshot. A shared
/// route is explicit, and every non-selected available route remains unused.
public struct DualAspectAudioRoutingPlan: Codable, Equatable, Sendable {
    public let availableRoutes: [DualAspectAudioRouteSnapshot]
    public let verticalRouteID: String?
    public let horizontalRouteID: String?
    public let unusedRouteIDs: [String]
    public let mode: DualAspectAudioRoutingMode
    public let fallbackReason: DualAspectAudioFallbackReason?

    public init(routes: [DualAspectAudioRouteSnapshot]) {
        let routes = Self.normalized(routes)
        availableRoutes = routes

        let front = routes.first { $0.position == .front }
        let back = routes.first { $0.position == .back && $0.id != front?.id }
        let assignment: (vertical: String?, horizontal: String?, mode: DualAspectAudioRoutingMode, reason: DualAspectAudioFallbackReason?)

        if let front, let back {
            assignment = (front.id, back.id, .independent, nil)
        } else if let directional = front ?? back,
                  let fallback = routes.first(where: { $0.id != directional.id }) {
            assignment = front != nil
                ? (directional.id, fallback.id, .independent, .missingDirectionalRoute)
                : (fallback.id, directional.id, .independent, .missingDirectionalRoute)
        } else if routes.count >= 2 {
            let selected = routes.prefix(2).map(\.id)
            assignment = (selected[0], selected[1], .independent, .directionalRoutesUnavailable)
        } else if let only = routes.first {
            assignment = (only.id, only.id, .sharedFallback, .onlyOneAvailableRoute)
        } else {
            assignment = (nil, nil, .unavailable, .noAvailableRoutes)
        }

        verticalRouteID = assignment.vertical
        horizontalRouteID = assignment.horizontal
        mode = assignment.mode
        fallbackReason = assignment.reason

        let selected = Set([assignment.vertical, assignment.horizontal].compactMap { $0 })
        unusedRouteIDs = routes.map(\.id).filter { !selected.contains($0) }
    }

    public var usesSharedRoute: Bool {
        mode == .sharedFallback
    }

    private static func normalized(
        _ routes: [DualAspectAudioRouteSnapshot]
    ) -> [DualAspectAudioRouteSnapshot] {
        var seen = Set<String>()
        return routes
            .filter { !$0.id.isEmpty }
            .sorted {
                if $0.id != $1.id { return $0.id < $1.id }
                return $0.label < $1.label
            }
            .filter { seen.insert($0.id).inserted }
    }
}

public enum MultiCameraModeSelectionPolicy {
    public static func applySelectionDefaults(
        for mode: CameraMode,
        to settings: inout CaptureSettings
    ) {
        guard mode == .dualCapture || mode == .dualAspect || mode == .creator else { return }
        if settings.frameRate > 60 { settings.frameRate = 30 }
    }

    public static func graphFamily(
        for mode: CameraMode,
        dualAspectUsesIndependentLenses: Bool
    ) -> CaptureGraphFamily {
        if mode == .dualAspect, dualAspectUsesIndependentLenses { return .dualAspect }
        if mode.usesMultiCamSession { return .multiCam }
        return .single
    }
}
