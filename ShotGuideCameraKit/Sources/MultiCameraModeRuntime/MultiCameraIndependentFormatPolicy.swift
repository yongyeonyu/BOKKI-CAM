import MultiCameraModes

public struct MultiCameraIndependentFormatPreflight: Equatable, Sendable {
    public let accepted: Bool
    public let hdrApplied: Bool
    public let hardwareCost: Float
    public let pressureCost: Float

    public init(hdrApplied: Bool, hardwareCost: Float, pressureCost: Float) {
        accepted = MultiCameraResourceCostPolicy.isWithinBudget(
            hardwareCost: hardwareCost,
            systemPressureCost: pressureCost
        )
        self.hdrApplied = hdrApplied
        self.hardwareCost = hardwareCost
        self.pressureCost = pressureCost
    }
}

public enum MultiCameraIndependentFormatPolicy {
    public static func rankedCandidatePairs(
        frontOptions: [MultiCameraVideoOption],
        backOptions: [MultiCameraVideoOption],
        mainPane: DualCaptureCameraSide
    ) -> [(frontIndex: Int, backIndex: Int)] {
        frontOptions.indices.flatMap { frontIndex in
            backOptions.indices.map { backIndex in
                (frontIndex: frontIndex, backIndex: backIndex)
            }
        }.sorted { lhs, rhs in
            let lhsMain = mainPane == .front ? frontOptions[lhs.frontIndex] : backOptions[lhs.backIndex]
            let rhsMain = mainPane == .front ? frontOptions[rhs.frontIndex] : backOptions[rhs.backIndex]
            if lhsMain.resolution.pixelCount != rhsMain.resolution.pixelCount {
                return lhsMain.resolution.pixelCount > rhsMain.resolution.pixelCount
            }

            let lhsSecondary = mainPane == .front ? backOptions[lhs.backIndex] : frontOptions[lhs.frontIndex]
            let rhsSecondary = mainPane == .front ? backOptions[rhs.backIndex] : frontOptions[rhs.frontIndex]
            if lhsSecondary.resolution.pixelCount != rhsSecondary.resolution.pixelCount {
                return lhsSecondary.resolution.pixelCount > rhsSecondary.resolution.pixelCount
            }
            if lhsMain.frameRate != rhsMain.frameRate {
                return lhsMain.frameRate > rhsMain.frameRate
            }
            if lhsSecondary.frameRate != rhsSecondary.frameRate {
                return lhsSecondary.frameRate > rhsSecondary.frameRate
            }

            let lhsIndexSum = lhs.frontIndex + lhs.backIndex
            let rhsIndexSum = rhs.frontIndex + rhs.backIndex
            if lhsIndexSum != rhsIndexSum { return lhsIndexSum < rhsIndexSum }
            if lhs.frontIndex != rhs.frontIndex { return lhs.frontIndex < rhs.frontIndex }
            return lhs.backIndex < rhs.backIndex
        }
    }

    public static func shouldPrefer(
        _ candidate: MultiCameraIndependentFormatPreflight,
        over current: MultiCameraIndependentFormatPreflight,
        requestedHDR: Bool
    ) -> Bool {
        if candidate.accepted != current.accepted { return candidate.accepted }

        let candidatePreservesHDR = !requestedHDR || candidate.hdrApplied
        let currentPreservesHDR = !requestedHDR || current.hdrApplied
        if candidatePreservesHDR != currentPreservesHDR { return candidatePreservesHDR }
        if candidate.pressureCost < current.pressureCost { return true }
        if candidate.pressureCost == current.pressureCost,
           candidate.hardwareCost < current.hardwareCost {
            return true
        }
        return false
    }
}
