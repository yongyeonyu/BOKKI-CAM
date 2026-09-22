import CameraContracts
import Testing
@testable import CameraPreviewCore

@Test func previewDisplayColorPlanUsesDisplayP3ForSDR() {
    let source = CameraImageColorContract(
        input: .rec709SDR8Video,
        working: .rec709SDR8Video,
        output: .rec709SDR8Video
    )
    let plan = CameraPreviewDisplayColorPlan.resolve(
        sourceColorContract: source,
        usesVideoColorProfile: true,
        supportsExtendedDynamicRangeContent: true
    )

    #expect(plan.colorContract.input == source.input)
    #expect(plan.colorContract.working == .displayP3SDR8Full)
    #expect(plan.colorContract.output == .displayP3SDR8Full)
    #expect(!plan.toneMapHDRInput)
    #expect(!plan.usesExtendedDynamicRangeContent)
}

@Test func previewDisplayColorPlanSelectsEDROrToneMappedSDRForHDR() {
    let source = CameraImageColorContract(
        input: .rec2020HLG10Video,
        working: .rec2020HLG10Video,
        output: .rec2020HLG10Video
    )
    let edr = CameraPreviewDisplayColorPlan.resolve(
        sourceColorContract: source,
        usesVideoColorProfile: true,
        supportsExtendedDynamicRangeContent: true
    )
    #expect(edr.colorContract == source)
    #expect(!edr.toneMapHDRInput)
    #expect(edr.usesExtendedDynamicRangeContent)

    for usesVideoColorProfile in [false, true] {
        let sdr = CameraPreviewDisplayColorPlan.resolve(
            sourceColorContract: source,
            usesVideoColorProfile: usesVideoColorProfile,
            supportsExtendedDynamicRangeContent: false
        )
        #expect(sdr.colorContract.input == source.input)
        #expect(sdr.colorContract.working == .displayP3SDR8Full)
        #expect(sdr.colorContract.output == .displayP3SDR8Full)
        #expect(sdr.toneMapHDRInput)
        #expect(!sdr.usesExtendedDynamicRangeContent)
    }
}
