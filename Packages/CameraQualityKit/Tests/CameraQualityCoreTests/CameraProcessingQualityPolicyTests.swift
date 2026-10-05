import Testing
@testable import CameraQualityCore

@Test func qualityPolicyKeepsRequestedQualityOutsideCriticalThermalState() {
    let policy = CameraProcessingQualityPolicy()
    let requestedLevels = CameraProcessingQualityLevel.allCases
    let noncriticalThermalStates: [ThermalState] = [.nominal, .fair, .serious]

    for requested in requestedLevels {
        for thermalState in noncriticalThermalStates {
            for lowPowerMode in [false, true] {
                let decision = policy.decision(
                    requested: requested,
                    thermalState: thermalState,
                    lowPowerMode: lowPowerMode
                )

                #expect(decision.requested == requested)
                #expect(decision.effective == requested)
                #expect(decision.thermalState == thermalState.rawValue)
                #expect(decision.lowPowerMode == lowPowerMode)
                #expect(!decision.requiresNativeFallback)
            }
        }
    }
}

@Test func qualityPolicyUsesEconomyAndNativeFallbackForCriticalThermalState() {
    let policy = CameraProcessingQualityPolicy()

    for requested in CameraProcessingQualityLevel.allCases {
        for lowPowerMode in [false, true] {
            let decision = policy.decision(
                requested: requested,
                thermalState: .critical,
                lowPowerMode: lowPowerMode
            )

            #expect(decision.requested == requested)
            #expect(decision.effective == .economy)
            #expect(decision.thermalState == "critical")
            #expect(decision.lowPowerMode == lowPowerMode)
            #expect(decision.requiresNativeFallback)
        }
    }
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
    #expect(memory.effective == .economy)
    #expect(memory.memoryPressure)
    #expect(memory.requiresNativeFallback)
}
