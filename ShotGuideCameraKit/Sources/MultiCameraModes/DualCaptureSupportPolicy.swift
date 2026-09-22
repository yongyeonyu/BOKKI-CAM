public enum DualCaptureSupportIssue: Equatable, Sendable {
    case multiCameraUnavailable
    case camerasMissing
    case independentOutputsUnavailable
    case hardwareCostExceeded
    case systemPressureExceeded
    case audioUnavailable
}

public struct DualCaptureSupportDecision: Equatable, Sendable {
    public let isSupported: Bool
    public let supportsAudio: Bool
    public let supportsIndependentVideoOutputs: Bool
    public let hardwareCost: Float?
    public let systemPressureCost: Float?
    public let issue: DualCaptureSupportIssue?

    init(
        isSupported: Bool,
        supportsAudio: Bool,
        supportsIndependentVideoOutputs: Bool,
        hardwareCost: Float?,
        systemPressureCost: Float?,
        issue: DualCaptureSupportIssue?
    ) {
        self.isSupported = isSupported
        self.supportsAudio = supportsAudio
        self.supportsIndependentVideoOutputs = supportsIndependentVideoOutputs
        self.hardwareCost = hardwareCost
        self.systemPressureCost = systemPressureCost
        self.issue = issue
    }
}

public enum DualCaptureSupportPolicy {
    public static func evaluate(
        isMultiCamSupported: Bool,
        hasFrontCamera: Bool,
        hasBackCamera: Bool,
        canAddIndependentOutputs: Bool,
        supportsAudio: Bool,
        hardwareCost: Float?,
        systemPressureCost: Float?
    ) -> DualCaptureSupportDecision {
        let issue: DualCaptureSupportIssue?
        if !isMultiCamSupported {
            issue = .multiCameraUnavailable
        } else if !hasFrontCamera || !hasBackCamera {
            issue = .camerasMissing
        } else if !canAddIndependentOutputs {
            issue = .independentOutputsUnavailable
        } else if hardwareCost.map({ !MultiCameraResourceCostPolicy.isHardwareWithinBudget($0) }) ?? false {
            issue = .hardwareCostExceeded
        } else if systemPressureCost.map({ !MultiCameraResourceCostPolicy.isSystemPressureWithinBudget($0) }) ?? false {
            issue = .systemPressureExceeded
        } else if !supportsAudio {
            issue = .audioUnavailable
        } else {
            issue = nil
        }

        let supported = issue == nil || issue == .audioUnavailable
        return DualCaptureSupportDecision(
            isSupported: supported,
            supportsAudio: supported && supportsAudio,
            supportsIndependentVideoOutputs: supported,
            hardwareCost: supported ? hardwareCost : nil,
            systemPressureCost: supported ? systemPressureCost : nil,
            issue: issue
        )
    }
}
