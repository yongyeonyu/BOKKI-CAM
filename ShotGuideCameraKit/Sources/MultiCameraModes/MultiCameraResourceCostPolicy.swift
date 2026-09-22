public enum MultiCameraResourceCostPolicy {
    public static let maximumHardwareCost: Float = 1
    public static let maximumSystemPressureCost: Float = 1

    public static func isHardwareWithinBudget(_ cost: Float) -> Bool {
        cost.isFinite && cost <= maximumHardwareCost
    }

    public static func isSystemPressureWithinBudget(_ cost: Float) -> Bool {
        cost.isFinite && cost <= maximumSystemPressureCost
    }

    public static func isWithinBudget(
        hardwareCost: Float,
        systemPressureCost: Float
    ) -> Bool {
        isHardwareWithinBudget(hardwareCost)
            && isSystemPressureWithinBudget(systemPressureCost)
    }
}
