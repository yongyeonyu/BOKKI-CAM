import Testing
@testable import CameraEngineCore

@Test func resourceClampPreservesObservedBounds() {
    let snapshot = SensorCapabilitySnapshot(
        capability: .init(),
        minimumZoomFactor: 1,
        maximumZoomFactor: 5,
        supportedFrameRates: [24, 30, 60],
        maximumWidth: 3840,
        maximumHeight: 2160
    )
    #expect(snapshot.maximumZoomFactor == 5)
    #expect(snapshot.supportedFrameRates == [24, 30, 60])
}

@Test func staleCaptureGenerationCannotMutateNewGraph() async throws {
    let machine = CameraEngineStateMachine()
    let first = try await machine.beginPreparation(for: .photo)
    await machine.reset()
    let second = try await machine.beginPreparation(for: .video)
    #expect(first != second)
    await #expect(throws: CameraEngineTransitionError.self) {
        try await machine.markReady(generation: first)
    }
    try await machine.markReady(generation: second)
    #expect(await machine.snapshot().lifecycle == .ready)
}

@Test func bundledDeviceCatalogRequiresRuntimeCapabilityProbe() throws {
    let catalog = try DeviceCapabilityCatalog.bundled()
    let profile = try #require(catalog.profile(machineIdentifier: "iPhone15,2"))
    #expect(profile.cameraRoles == [.backUltraWide, .backWide, .backTelephoto, .front])
    #expect(profile.runtimeProbeRequired)
}
