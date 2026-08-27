import CameraContracts
import Testing
@testable import CinematicCameraMode
@Test func staleSubjectFallsBackToWeakCoordinateFocus() {
    let command = CinematicFocusCommand(subjectID: 7, normalizedX: 0.4, normalizedY: 0.6, strength: .fixed)
    let result = CinematicFocusPolicy().validated(command, latestSubjectIDs: [8])
    #expect(result.subjectID == nil)
    #expect(result.strength == .weak)
}
