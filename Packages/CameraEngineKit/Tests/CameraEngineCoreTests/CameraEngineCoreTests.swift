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
    #expect(profile.resourceClass == "flagship")
    #expect(profile.estimatedPhysicalMemoryBytes == 6_442_450_944)
}

@Test func unknownDeviceResolvesToRuntimeProbeFallback() throws {
    let catalog = try DeviceCapabilityCatalog.bundled()
    let snapshot = RuntimeResourceSnapshot(
        machineIdentifier: "UnknownDevice",
        processorCount: 6,
        activeProcessorCount: 6,
        physicalMemoryBytes: 8_000_000_000,
        availableMemoryBytes: 4_000_000_000,
        residentMemoryBytes: 1_000_000_000,
        availableStorageBytes: 20_000_000_000,
        thermalState: "nominal",
        codecs: [RuntimeCodecCapability(codec: "h264", hardwareEncode: true, hardwareDecode: true)]
    )

    let resolution = catalog.resolve(machineIdentifier: "UnknownDevice", snapshot: snapshot)
    #expect(!resolution.isKnownDevice)
    #expect(resolution.runtimeProbeRequired)
    #expect(resolution.profile.resourceClass == "unknown")
    #expect(resolution.appliedBufferedFrames == 4)
}

@Test func resourceGatePreservesCaptureOnlyInSurvivalMode() throws {
    let catalog = try DeviceCapabilityCatalog.bundled()
    let profile = try #require(catalog.profile(machineIdentifier: "iPhone15,2"))
    let nominal = RuntimeResourceSnapshot(
        machineIdentifier: "iPhone15,2",
        processorCount: 6,
        activeProcessorCount: 6,
        physicalMemoryBytes: 6_000_000_000,
        availableMemoryBytes: 3_000_000_000,
        residentMemoryBytes: 1_000_000_000,
        availableStorageBytes: 20_000_000_000,
        thermalState: "nominal",
        codecs: [
            RuntimeCodecCapability(codec: "h264", hardwareEncode: true, hardwareDecode: true),
            RuntimeCodecCapability(codec: "hevc", hardwareEncode: true, hardwareDecode: true)
        ]
    )
    let maximum = ResourceFeatureGate.plan(snapshot: nominal, profile: profile)
    #expect(maximum.tier == .maximum)
    #expect(maximum.allows(.multiPhotoCapture))
    #expect(maximum.maximumConcurrentEncoders == 2)

    let critical = RuntimeResourceSnapshot(
        machineIdentifier: "iPhone15,2",
        processorCount: 6,
        activeProcessorCount: 2,
        physicalMemoryBytes: 6_000_000_000,
        availableMemoryBytes: 300_000_000,
        residentMemoryBytes: 5_700_000_000,
        availableStorageBytes: 100_000_000,
        thermalState: "critical",
        memoryPressure: "critical",
        codecs: nominal.codecs
    )
    let survival = ResourceFeatureGate.plan(snapshot: critical, profile: profile)
    #expect(survival.tier == .survival)
    #expect(!survival.allows(.multiPhotoCapture))
    #expect(!survival.allows(.fourKVideo))
    #expect(survival.maximumConcurrentEncoders == 1)
    #expect(survival.reasons.contains("thermal_critical"))
}

@Test func sensorRegistryKeepsPhysicalAndVirtualDevicesDistinct() {
    let snapshot = SensorRegistrySnapshot(
        generation: 3,
        descriptors: [
            SensorRegistryDescriptor(
                id: "virtual",
                position: "back",
                sensorKind: "triple",
                deviceType: "builtInTripleCamera",
                isVirtualDevice: true,
                minimumFrameRate: 24,
                maximumFrameRate: 60,
                maximumWidth: 3840,
                maximumHeight: 2160,
                maximumPhotoWidth: 4032,
                maximumPhotoHeight: 3024,
                supportsHDR: true,
                supportsDepth: true,
                supportsMultiCam: false
            ),
            SensorRegistryDescriptor(
                id: "wide",
                position: "back",
                sensorKind: "wide",
                deviceType: "builtInWideAngleCamera",
                isVirtualDevice: false,
                minimumFrameRate: 24,
                maximumFrameRate: 60,
                maximumWidth: 3840,
                maximumHeight: 2160,
                maximumPhotoWidth: 4032,
                maximumPhotoHeight: 3024,
                supportsHDR: true,
                supportsDepth: false,
                supportsMultiCam: true
            )
        ],
        supportedMultiCameraSets: [["wide"]]
    )

    #expect(snapshot.generation == 3)
    #expect(snapshot.physicalSensorIDs == ["wide"])
    #expect(snapshot.descriptor(for: "virtual")?.isVirtualDevice == true)
    #expect(snapshot.readbackValue.contains("physical=1"))
}
