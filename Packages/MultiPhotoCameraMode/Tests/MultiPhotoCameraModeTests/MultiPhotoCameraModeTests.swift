import Testing
@testable import MultiPhotoCameraMode
@Test func coordinatorRejectsOverlappingTakesAndReturnsIdleAfterSave() async throws {
    let coordinator = MultiPhotoTakeCoordinator()
    try await coordinator.begin(takeID: "one")
    await #expect(throws: MultiPhotoTakeError.busy) { try await coordinator.begin(takeID: "two") }
    try await coordinator.startProcessing(takeID: "one", total: 1)
    try await coordinator.markSaved(takeID: "one")
    #expect(await coordinator.state == .idle)
}
