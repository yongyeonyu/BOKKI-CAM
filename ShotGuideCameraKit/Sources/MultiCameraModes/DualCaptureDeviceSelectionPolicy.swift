public struct DualCaptureDeviceDescriptor: Equatable, Sendable {
    public enum Position: String, Equatable, Sendable {
        case front
        case back
        case unspecified
    }

    public enum DeviceType: Equatable, Sendable {
        case wide
        case ultraWide
        case trueDepth
        case telephoto
        case other
    }

    public let id: String
    public let position: Position
    public let deviceType: DeviceType
    public let isVirtual: Bool

    public init(id: String, position: Position, deviceType: DeviceType, isVirtual: Bool) {
        self.id = id
        self.position = position
        self.deviceType = deviceType
        self.isVirtual = isVirtual
    }
}

public struct DualCaptureDevicePairSelection: Equatable, Sendable {
    public let frontID: String
    public let backID: String

    public init(frontID: String, backID: String) {
        self.frontID = frontID
        self.backID = backID
    }
}

/// Selects only a pair Apple explicitly lists as valid for simultaneous use.
/// Physical wide cameras rank first to keep the initial graph cost low.
public enum DualCaptureDevicePairSelector {
    public static func select(
        availableDevices: [DualCaptureDeviceDescriptor],
        supportedSets: [[DualCaptureDeviceDescriptor]],
        preferredFrontID: String? = nil,
        preferredBackID: String? = nil
    ) -> DualCaptureDevicePairSelection? {
        let availableIDs = Set(availableDevices.map(\.id))
        if let preferredFrontID,
           let preferredBackID,
           availableIDs.contains(preferredFrontID),
           availableIDs.contains(preferredBackID) {
            return DualCaptureDevicePairSelection(frontID: preferredFrontID, backID: preferredBackID)
        }

        if let preferredFrontID,
           let set = supportedSets.first(where: { $0.contains { $0.id == preferredFrontID } }),
           let back = set.first(where: {
               $0.position == .back && (preferredBackID == nil || $0.id == preferredBackID)
           }) {
            return DualCaptureDevicePairSelection(frontID: preferredFrontID, backID: back.id)
        }

        if let preferredBackID,
           let set = supportedSets.first(where: { $0.contains { $0.id == preferredBackID } }),
           let front = set.first(where: {
               $0.position == .front && (preferredFrontID == nil || $0.id == preferredFrontID)
           }) {
            return DualCaptureDevicePairSelection(frontID: front.id, backID: preferredBackID)
        }

        return select(from: supportedSets, preferredBackID: preferredBackID)
    }

    public static func select(
        from supportedSets: [[DualCaptureDeviceDescriptor]],
        preferredBackID: String? = nil
    ) -> DualCaptureDevicePairSelection? {
        var candidates: [(selection: DualCaptureDevicePairSelection, score: Int)] = []
        for set in supportedSets {
            let fronts = set.filter { $0.position == .front }
            let backs = set.filter {
                $0.position == .back && (preferredBackID == nil || $0.id == preferredBackID)
            }
            for front in fronts {
                for back in backs {
                    candidates.append((
                        DualCaptureDevicePairSelection(frontID: front.id, backID: back.id),
                        rank(front) + rank(back)
                    ))
                }
            }
        }
        return candidates.min {
            if $0.score != $1.score { return $0.score < $1.score }
            if $0.selection.frontID != $1.selection.frontID {
                return $0.selection.frontID < $1.selection.frontID
            }
            return $0.selection.backID < $1.selection.backID
        }?.selection
    }

    private static func rank(_ device: DualCaptureDeviceDescriptor) -> Int {
        let virtualPenalty = device.isVirtual ? 100 : 0
        let typeRank: Int
        switch device.deviceType {
        case .wide: typeRank = 0
        case .ultraWide: typeRank = 1
        case .trueDepth: typeRank = 2
        case .telephoto: typeRank = 3
        case .other: typeRank = 10
        }
        return virtualPenalty + typeRank
    }
}
