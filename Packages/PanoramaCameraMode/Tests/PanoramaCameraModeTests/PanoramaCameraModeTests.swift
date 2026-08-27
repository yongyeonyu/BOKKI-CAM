import CameraContracts
import Testing
@testable import PanoramaCameraMode
@Test func panoramaSavesPartialResultAfterMovement() {
    let state = PanoramaCaptureState(direction: .right, accumulatedTranslation: 0.4, alignmentConfidence: 0.9, progress: 0.4, speed: 0.2, levelError: 0, completion: .capturing)
    #expect(PanoramaProgressPolicy().finish(state).completion == .completed)
}
