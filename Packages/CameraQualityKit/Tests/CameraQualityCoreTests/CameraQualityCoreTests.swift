import Testing
import CameraContracts
@testable import CameraQualityCore

@Test func criticalThermalPolicyDisablesExpensiveStages() {
    let plan = QualityPlanBuilder().makePlan(
        settings: .default,
        thermal: .critical,
        lowLight: true,
        macro: true,
        hasDepth: true
    )
    #expect(plan.tier == .realtimeSafe)
    #expect(plan.maximumFrameCount == 1)
    #expect(!plan.stages.contains(.focusStack))
}
