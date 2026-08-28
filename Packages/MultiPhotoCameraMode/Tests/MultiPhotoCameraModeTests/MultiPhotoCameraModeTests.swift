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

@Test func coordinatorRejectsStaleCallbacksAndCanRecoverAfterCancellation() async throws {
    let coordinator = MultiPhotoTakeCoordinator()
    try await coordinator.begin(takeID: "first")
    await #expect(throws: MultiPhotoTakeError.invalidProgress) {
        try await coordinator.startProcessing(takeID: "stale", total: 4)
    }
    #expect(await coordinator.state == .capturing(takeID: "first"))

    await coordinator.cancel()
    #expect(await coordinator.state == .idle)
    try await coordinator.begin(takeID: "second")
    try await coordinator.startProcessing(takeID: "second", total: 4)
    for completed in 1...3 {
        try await coordinator.markSaved(takeID: "second")
        #expect(await coordinator.state == .processing(
            takeID: "second",
            completed: completed,
            total: 4
        ))
        await #expect(throws: MultiPhotoTakeError.invalidProgress) {
            try await coordinator.markSaved(takeID: "first")
        }
    }
    try await coordinator.markSaved(takeID: "second")
    #expect(await coordinator.state == .idle)
    await #expect(throws: MultiPhotoTakeError.invalidProgress) {
        try await coordinator.markSaved(takeID: "second")
    }
}
