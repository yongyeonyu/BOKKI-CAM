public enum DualCaptureCameraSide: String, Codable, Hashable, Sendable {
    case front
    case back
}

public enum DualCaptureAudioRole: String, Codable, Hashable, Sendable {
    case frontCamera
    case backCamera
    case unused
    case aggregate
}

public struct DualCaptureAudioRouteDescriptor: Equatable, Sendable {
    public let routeID: String
    public let role: DualCaptureAudioRole
    public let sourcePosition: String

    public init(routeID: String, role: DualCaptureAudioRole, sourcePosition: String) {
        self.routeID = routeID
        self.role = role
        self.sourcePosition = sourcePosition
    }
}
