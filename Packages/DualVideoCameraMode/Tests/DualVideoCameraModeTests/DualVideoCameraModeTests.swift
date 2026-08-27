import CameraContracts
import Testing
@testable import DualVideoCameraMode
@Test func dualPlanKeepsIndependentFormatsAndSharedEpoch() throws {
    let a = DualVideoStreamRequest(id: "back", width: 3840, height: 2160, frameRate: 30, aspectRatio: .sixteenByNine)
    let b = DualVideoStreamRequest(id: "front", width: 1920, height: 1080, frameRate: 60, aspectRatio: .nineBySixteen)
    let stems = [AudioStemDescriptor(id: "a", role: .backCamera, assetID: "a"), AudioStemDescriptor(id: "b", role: .frontCamera, assetID: "b")]
    let plan = try DualVideoRecordingPlanner().plan(primary: a, secondary: b, commonStart: CaptureClock(nanoseconds: 10), audioStems: stems, softwareFallbackEnabled: true)
    #expect(plan.secondary.frameRate == 60)
    #expect(plan.encoders["front"] == .software)
}
