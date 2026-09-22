import Testing
@testable import CameraQualityCore

@Test func qualityPolicyClampsByThermalStateAndLowPowerMode() {
    let policy = CameraProcessingQualityPolicy()

    let nominal = policy.decision(
        requested: .maximum,
        thermalState: .nominal,
        lowPowerMode: false
    )
    #expect(nominal.effective == .maximum)
    #expect(nominal.thermalState == "nominal")
    #expect(!nominal.requiresNativeFallback)

    let fair = policy.decision(
        requested: .maximum,
        thermalState: .fair,
        lowPowerMode: false
    )
    #expect(fair.effective == .enhanced)

    let serious = policy.decision(
        requested: .maximum,
        thermalState: .serious,
        lowPowerMode: false
    )
    #expect(serious.effective == .balanced)

    let critical = policy.decision(
        requested: .maximum,
        thermalState: .critical,
        lowPowerMode: false
    )
    #expect(critical.effective == .economy)
    #expect(critical.requiresNativeFallback)

    let lowPower = policy.decision(
        requested: .enhanced,
        thermalState: .nominal,
        lowPowerMode: true
    )
    #expect(lowPower.effective == .balanced)
    #expect(lowPower.lowPowerMode)
}

@Test func qualityPolicyPreservesEconomyAndMemoryFallback() {
    let policy = CameraProcessingQualityPolicy()

    let economy = policy.decision(
        requested: .economy,
        thermalState: .nominal,
        lowPowerMode: true
    )
    #expect(economy.effective == .economy)
    #expect(!economy.shouldUseExpensiveFilters)
    #expect(!economy.shouldUsePortraitDepth)

    let memory = policy.decision(
        requested: .balanced,
        thermalState: .nominal,
        lowPowerMode: false,
        memoryPressure: true
    )
    #expect(memory.effective == .balanced)
    #expect(memory.memoryPressure)
    #expect(memory.requiresNativeFallback)
}
