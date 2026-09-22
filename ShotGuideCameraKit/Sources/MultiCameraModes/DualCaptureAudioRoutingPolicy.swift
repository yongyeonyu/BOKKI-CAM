import CameraContracts

public struct AudioInputPort: Codable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let position: CameraPosition?
    public let channelCount: Int

    public init(id: String, label: String, position: CameraPosition? = nil, channelCount: Int = 1) {
        self.id = id
        self.label = label
        self.position = position
        self.channelCount = max(1, channelCount)
    }
}

public struct AudioRoutingDecision: Codable, Equatable, Sendable {
    public let frontPortID: String?
    public let backPortID: String?
    public let unusedPortIDs: [String]
    public let usesAggregateInput: Bool
    public let reason: String?

    public init(frontPortID: String?, backPortID: String?, unusedPortIDs: [String], usesAggregateInput: Bool, reason: String? = nil) {
        self.frontPortID = frontPortID
        self.backPortID = backPortID
        self.unusedPortIDs = unusedPortIDs
        self.usesAggregateInput = usesAggregateInput
        self.reason = reason
    }

    public var stemRoles: [AudioStemRole] {
        var roles: [AudioStemRole] = []
        if frontPortID != nil { roles.append(.frontCamera) }
        if backPortID != nil { roles.append(.backCamera) }
        roles.append(contentsOf: unusedPortIDs.map { _ in .unused })
        if usesAggregateInput { roles.append(.aggregate) }
        return roles
    }
}

public struct AudioRoutingPlanner: Sendable {
    public init() {}

    public func plan(ports: [AudioInputPort]) -> AudioRoutingDecision {
        let front = ports.first(where: { $0.position == .front })
        let back = ports.first(where: { $0.position == .back && $0.id != front?.id })
        let used = Set([front?.id, back?.id].compactMap { $0 })
        let unused = ports.map(\.id).filter { !used.contains($0) }
        if front != nil || back != nil {
            return AudioRoutingDecision(frontPortID: front?.id, backPortID: back?.id, unusedPortIDs: unused, usesAggregateInput: false)
        }
        return AudioRoutingDecision(frontPortID: nil, backPortID: nil, unusedPortIDs: ports.map(\.id), usesAggregateInput: !ports.isEmpty, reason: ports.isEmpty ? "no_audio_ports" : "directional_ports_unavailable")
    }
}
