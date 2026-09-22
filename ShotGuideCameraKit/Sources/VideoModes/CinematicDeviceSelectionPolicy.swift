public struct CinematicDeviceSelectionCandidate: Equatable, Sendable {
    public let deviceOrder: Int
    public let formatOrder: Int
    public let minimumZoomFactor: Double
    public let maximumZoomFactor: Double
    public let displayVideoZoomFactorMultiplier: Double
    public let constituentDeviceCount: Int
    public let preferredTypeRank: Int

    public init(
        deviceOrder: Int,
        formatOrder: Int,
        minimumZoomFactor: Double,
        maximumZoomFactor: Double,
        displayVideoZoomFactorMultiplier: Double,
        constituentDeviceCount: Int,
        preferredTypeRank: Int
    ) {
        self.deviceOrder = deviceOrder
        self.formatOrder = formatOrder
        self.minimumZoomFactor = minimumZoomFactor
        self.maximumZoomFactor = maximumZoomFactor
        self.displayVideoZoomFactorMultiplier = displayVideoZoomFactorMultiplier
        self.constituentDeviceCount = constituentDeviceCount
        self.preferredTypeRank = preferredTypeRank
    }
}

public struct CinematicDeviceSelection: Equatable, Sendable {
    public let deviceOrder: Int
    public let formatOrder: Int

    public init(deviceOrder: Int, formatOrder: Int) {
        self.deviceOrder = deviceOrder
        self.formatOrder = formatOrder
    }
}

public enum CinematicDeviceSelectionPolicy {
    public static func select(
        from candidates: [CinematicDeviceSelectionCandidate],
        requestedZoomFactor: Double
    ) -> CinematicDeviceSelection? {
        candidates.min { lhs, rhs in
            let lhsDistance = zoomDistance(lhs, requestedZoomFactor: requestedZoomFactor)
            let rhsDistance = zoomDistance(rhs, requestedZoomFactor: requestedZoomFactor)
            if lhsDistance != rhsDistance { return lhsDistance < rhsDistance }
            if lhs.constituentDeviceCount != rhs.constituentDeviceCount {
                return lhs.constituentDeviceCount > rhs.constituentDeviceCount
            }
            if lhs.preferredTypeRank != rhs.preferredTypeRank {
                return lhs.preferredTypeRank < rhs.preferredTypeRank
            }
            return lhs.deviceOrder < rhs.deviceOrder
        }.map { candidate in
            CinematicDeviceSelection(
                deviceOrder: candidate.deviceOrder,
                formatOrder: candidate.formatOrder
            )
        }
    }

    private static func zoomDistance(
        _ candidate: CinematicDeviceSelectionCandidate,
        requestedZoomFactor: Double
    ) -> Double {
        let range = VideoZoomPolicy.displayRange(
            for: VideoZoomRange(
                minimum: candidate.minimumZoomFactor,
                maximum: candidate.maximumZoomFactor
            ),
            displayMultiplier: candidate.displayVideoZoomFactorMultiplier
        )
        return VideoZoomPolicy.distance(requestedZoomFactor, from: range)
    }
}
