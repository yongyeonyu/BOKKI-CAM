import Testing
@testable import DualAspectCameraMode
@Test func dualAspectUsesOneFullResolutionSourceForCenteredCrops() {
    let outputs = DualAspectModePolicy().outputs(sourceWidth: 4032, sourceHeight: 3024)
    #expect(outputs.count == 2)
    #expect(outputs[0].crop.x > 0)
    #expect(outputs[1].crop.y > 0)
}
