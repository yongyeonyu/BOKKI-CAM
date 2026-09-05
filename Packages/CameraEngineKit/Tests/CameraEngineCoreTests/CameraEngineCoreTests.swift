import CameraContracts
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
    #expect(catalog.catalogVersion == "2.1.0")
    #expect(catalog.verifiedOS == "iOS/iPadOS 26")
    #expect(profile.cameraRoles == [.backUltraWide, .backWide, .backTelephoto, .front])
    #expect(profile.runtimeProbeRequired)
    #expect(profile.resourceClass == "flagship")
    #expect(profile.estimatedPhysicalMemoryBytes == 6_442_450_944)
}

@Test func bundledDeviceCatalogCoversSupportedIOS26MachineIdentifiers() throws {
    let catalog = try DeviceCapabilityCatalog.bundled()
    #expect(catalog.profiles.count >= 40)

    for machineIdentifier in [
        "iPhone12,1", "iPhone12,8", "iPhone13,3", "iPhone14,7",
        "iPhone16,2", "iPhone17,5", "iPhone18,1", "iPhone18,5",
        "iPad11,1", "iPad12,1", "iPad13,18", "iPad14,6",
        "iPad15,8", "iPad16,6"
    ] {
        #expect(catalog.profile(machineIdentifier: machineIdentifier) != nil)
    }

    #expect(catalog.profile(machineIdentifier: "iPhone15,2")?.verificationStatus == .unverified)
    #expect(catalog.profile(machineIdentifier: "iPhone15,3")?.verificationStatus == .unverified)
    #expect(catalog.profile(machineIdentifier: "iPad14,6")?.verificationStatus == .verified)
}

@Test func catalogValidatorRejectsDuplicateMachineIdentifiers() throws {
    let catalog = try DeviceCapabilityCatalog.bundled()
    let profile = try #require(catalog.profile(machineIdentifier: "iPhone15,2"))
    let duplicateProfile = replacing(profile, profileID: "duplicate-profile")
    let duplicateCatalog = DeviceCapabilityCatalog(
        schemaVersion: DeviceCapabilityCatalog.currentSchemaVersion,
        profiles: [profile, duplicateProfile]
    )

    #expect(throws: DeviceCapabilityCatalogError.self) {
        try duplicateCatalog.validate()
    }
}

@Test func catalogValidatorRejectsInvalidCameraPositionAndType() throws {
    let catalog = try DeviceCapabilityCatalog.bundled()
    let profile = try #require(catalog.profile(machineIdentifier: "iPhone15,2"))
    let invalidCamera = DeviceCameraDescriptor(
        id: "backWide",
        role: .backWide,
        position: .front,
        sensorKind: "wide",
        deviceType: "builtInTripleCamera"
    )
    let invalidProfile = replacing(
        profile,
        cameraRoles: [.backWide],
        cameras: [invalidCamera]
    )
    let invalidCatalog = DeviceCapabilityCatalog(
        schemaVersion: DeviceCapabilityCatalog.currentSchemaVersion,
        profiles: [invalidProfile]
    )

    #expect(throws: DeviceCapabilityCatalogError.self) {
        try invalidCatalog.validate()
    }
}

@Test func catalogValidatorRejectsUndefinedCaptureProfileReference() throws {
    let catalog = try DeviceCapabilityCatalog.bundled()
    let profile = try #require(catalog.profile(machineIdentifier: "iPhone15,2"))
    let invalidProfile = replacing(profile, recommendedCaptureProfiles: ["not-defined"])
    let invalidCatalog = DeviceCapabilityCatalog(
        schemaVersion: DeviceCapabilityCatalog.currentSchemaVersion,
        profiles: [invalidProfile]
    )

    #expect(throws: DeviceCapabilityCatalogError.self) {
        try invalidCatalog.validate()
    }
}

@Test func catalogValidatorRejectsVerifiedProfileWithoutEvidence() throws {
    let catalog = try DeviceCapabilityCatalog.bundled()
    let profile = try #require(catalog.profile(machineIdentifier: "iPhone15,2"))
    let invalidProfile = replacing(
        profile,
        verificationStatus: .verified,
        verificationEvidence: []
    )
    let invalidCatalog = DeviceCapabilityCatalog(
        schemaVersion: DeviceCapabilityCatalog.currentSchemaVersion,
        profiles: [invalidProfile]
    )

    #expect(throws: DeviceCapabilityCatalogError.self) {
        try invalidCatalog.validate()
    }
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

@Test func refreshedRuntimeStateReenablesFeaturesAfterThermalRecovery() throws {
    let catalog = try DeviceCapabilityCatalog.bundled()
    let profile = try #require(catalog.profile(machineIdentifier: "iPhone15,2"))
    let critical = RuntimeResourceSnapshot(
        machineIdentifier: "iPhone15,2",
        processorCount: 6,
        activeProcessorCount: 6,
        physicalMemoryBytes: 6_000_000_000,
        availableMemoryBytes: 300_000_000,
        residentMemoryBytes: 5_700_000_000,
        availableStorageBytes: 20_000_000_000,
        thermalState: "critical",
        memoryPressure: "critical"
    )
    #expect(!ResourceFeatureGate.plan(snapshot: critical, profile: profile).allows(.multiPhotoCapture))

    let recovered = critical.withRuntimeState(
        availableMemoryBytes: 3_000_000_000,
        residentMemoryBytes: 1_000_000_000,
        thermalState: "nominal",
        lowPowerMode: false,
        memoryPressure: "normal"
    )
    let recoveredPlan = ResourceFeatureGate.plan(snapshot: recovered, profile: profile)

    #expect(recoveredPlan.tier == .maximum)
    #expect(recoveredPlan.allows(.multiPhotoCapture))
    #expect(recovered.cameraHardwareCost == critical.cameraHardwareCost)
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

@Test func resolvedCapabilityUsesRuntimeFactsAndIDsOverStaticCatalogHints() throws {
    let catalog = try DeviceCapabilityCatalog.bundled()
    let snapshot = SensorRegistrySnapshot(
        generation: 9,
        descriptors: [
            runtimeDescriptor(
                id: "runtime-front",
                position: "front",
                sensorKind: "TrueDepth",
                deviceType: "builtInTrueDepthCamera",
                maximumWidth: 1920,
                maximumHeight: 1080,
                supportsHDR: true,
                supportsDepth: true,
                supportsMultiCam: true,
                formats: [VideoFormat(id: "front-fhd", width: 1920, height: 1080, minimumFrameRate: 24, maximumFrameRate: 30, supportsHDR: true)]
            ),
            runtimeDescriptor(
                id: "runtime-wide",
                position: "back",
                sensorKind: "wide",
                deviceType: "builtInWideAngleCamera",
                maximumWidth: 1920,
                maximumHeight: 1080,
                supportsHDR: false,
                supportsDepth: false,
                supportsMultiCam: true,
                formats: [VideoFormat(id: "wide-fhd", width: 1920, height: 1080, minimumFrameRate: 24, maximumFrameRate: 30, supportsHDR: false)]
            ),
            runtimeDescriptor(
                id: "runtime-virtual-triple",
                position: "back",
                sensorKind: "triple",
                deviceType: "builtInTripleCamera",
                isVirtualDevice: true,
                maximumWidth: 3840,
                maximumHeight: 2160,
                supportsHDR: true,
                supportsDepth: true,
                supportsMultiCam: true
            )
        ],
        supportedMultiCameraSets: [
            ["runtime-virtual-triple", "runtime-wide"],
            ["runtime-front", "runtime-wide"],
            ["runtime-wide", "stale-id"]
        ]
    )

    let resolved = catalog.resolvedCapability(
        machineIdentifier: "iPhone15,2",
        sensorRegistry: snapshot
    )

    #expect(resolved.profileVerificationStatus == .unverified)
    #expect(resolved.isRuntimeOnly)
    #expect(!resolved.verifiedJSONMetadataAvailable)
    #expect(resolved.roles == [.backWide, .front])
    #expect(resolved.camera(for: .backWide)?.deviceID == "runtime-wide")
    #expect(resolved.camera(for: .backWide)?.formats.map(\.id) == ["wide-fhd"])
    #expect(resolved.camera(for: .backWide)?.maximumWidth == 1920)
    #expect(resolved.camera(for: .backWide)?.maximumHeight == 1080)
    #expect(resolved.camera(for: .backWide)?.supportsHDR == false)
    #expect(resolved.camera(for: .backTelephoto) == nil)
    #expect(resolved.supportsDepth)
    #expect(resolved.supportedMultiCameraSets == [["runtime-front", "runtime-wide"]])
}

@Test func unverifiedProfileCannotEnableStaticCaptureProfilesOrLenses() throws {
    let catalog = try DeviceCapabilityCatalog.bundled()
    let snapshot = SensorRegistrySnapshot(
        generation: 10,
        descriptors: [
            runtimeDescriptor(
                id: "runtime-wide",
                position: "back",
                sensorKind: "wide",
                deviceType: "builtInWideAngleCamera",
                maximumWidth: 1280,
                maximumHeight: 720,
                maximumPhotoWidth: 1280,
                maximumPhotoHeight: 720
            )
        ]
    )

    let resolved = catalog.resolvedCapability(
        machineIdentifier: "iPhone15,2",
        sensorRegistry: snapshot
    )

    #expect(resolved.isKnownDevice)
    #expect(resolved.isRuntimeOnly)
    #expect(!resolved.verifiedJSONMetadataAvailable)
    #expect(resolved.roles == [.backWide])
    #expect(resolved.supportedCaptureProfiles == ["photo", "video"])
    #expect(resolved.camera(for: .backTelephoto) == nil)
    #expect(resolved.camera(for: .front) == nil)
}

@Test func verifiedJSONMetadataDoesNotInventMissingRuntimeSensors() throws {
    let catalog = try DeviceCapabilityCatalog.bundled()
    let snapshot = SensorRegistrySnapshot(
        generation: 10,
        descriptors: [
            runtimeDescriptor(
                id: "runtime-wide",
                position: "back",
                sensorKind: "wide",
                deviceType: "builtInWideAngleCamera",
                maximumWidth: 2560,
                maximumHeight: 1440,
                maximumPhotoWidth: 4032,
                maximumPhotoHeight: 3024
            )
        ]
    )

    let resolved = catalog.resolvedCapability(
        machineIdentifier: "iPad14,6",
        sensorRegistry: snapshot
    )

    #expect(resolved.profileVerificationStatus == .verified)
    #expect(resolved.verifiedJSONMetadataAvailable)
    #expect(resolved.roles == [.backWide])
    #expect(resolved.camera(for: .backWide)?.deviceID == "runtime-wide")
    #expect(resolved.camera(for: .backTelephoto) == nil)
    #expect(resolved.camera(for: .front) == nil)
    #expect(resolved.formats(for: .backWide).isEmpty)
}

@Test func unknownDeviceUsesRuntimeOnlySafeCapability() throws {
    let catalog = try DeviceCapabilityCatalog.bundled()
    let snapshot = SensorRegistrySnapshot(
        generation: 11,
        descriptors: [
            runtimeDescriptor(
                id: "runtime-front",
                position: "front",
                sensorKind: "front",
                deviceType: "builtInWideAngleCamera",
                maximumWidth: 1920,
                maximumHeight: 1080,
                maximumPhotoWidth: 1920,
                maximumPhotoHeight: 1080
            )
        ]
    )

    let resolved = catalog.resolvedCapability(
        machineIdentifier: "UnknownDevice",
        sensorRegistry: snapshot
    )

    #expect(!resolved.isKnownDevice)
    #expect(resolved.profileID == nil)
    #expect(resolved.isRuntimeOnly)
    #expect(resolved.roles == [.front])
    #expect(resolved.supportedCaptureProfiles == ["photo", "video"])
}

@Test func runtimeRoleRecognizesFrontTrueDepthAndFrontWide() {
    let trueDepth = runtimeDescriptor(
        id: "front-depth",
        position: "front",
        sensorKind: "TrueDepth",
        deviceType: "builtInTrueDepthCamera"
    )
    let wide = runtimeDescriptor(
        id: "front-wide",
        position: "front",
        sensorKind: "wide",
        deviceType: "builtInWideAngleCamera"
    )

    #expect(trueDepth.runtimeRole == .front)
    #expect(wide.runtimeRole == .front)
}

@Test func duplicateRuntimeFrontRoleSelectionIsDeterministic() throws {
    let catalog = try DeviceCapabilityCatalog.bundled()
    let snapshot = SensorRegistrySnapshot(
        generation: 14,
        descriptors: [
            runtimeDescriptor(
                id: "front-z",
                position: "front",
                sensorKind: "front",
                deviceType: "builtInWideAngleCamera"
            ),
            runtimeDescriptor(
                id: "front-a",
                position: "front",
                sensorKind: "TrueDepth",
                deviceType: "builtInTrueDepthCamera"
            )
        ]
    )

    #expect(snapshot.descriptors(for: .front).map(\.id) == ["front-a", "front-z"])
    #expect(snapshot.descriptor(for: .front)?.id == "front-a")
    #expect(catalog.resolvedCapability(machineIdentifier: "UnknownDevice", sensorRegistry: snapshot).camera(for: .front)?.deviceID == "front-a")
}

@Test func virtualDevicesAndInvalidMultiCameraSetsAreExcluded() {
    let snapshot = SensorRegistrySnapshot(
        generation: 12,
        descriptors: [
            runtimeDescriptor(
                id: "wide",
                position: "back",
                sensorKind: "wide",
                deviceType: "builtInWideAngleCamera",
                supportsMultiCam: true
            ),
            runtimeDescriptor(
                id: "front",
                position: "front",
                sensorKind: "front",
                deviceType: "builtInWideAngleCamera",
                supportsMultiCam: false
            ),
            runtimeDescriptor(
                id: "virtual",
                position: "back",
                sensorKind: "triple",
                deviceType: "builtInTripleCamera",
                isVirtualDevice: true,
                supportsMultiCam: true
            )
        ],
        supportedMultiCameraSets: [
            ["wide", "front"],
            ["wide", "virtual"],
            ["wide", "unknown"]
        ]
    )

    #expect(snapshot.physicalSupportedMultiCameraSets.isEmpty)
    #expect(snapshot.supportedMultiCameraSets(for: [.backWide, .front]).isEmpty)
}

@Test func resolvedReadbackIsDeterministicForEquivalentRuntimeSnapshots() throws {
    let catalog = try DeviceCapabilityCatalog.bundled()
    let wide = runtimeDescriptor(
        id: "wide",
        position: "back",
        sensorKind: "wide",
        deviceType: "builtInWideAngleCamera",
        supportsMultiCam: true,
        formats: [
            VideoFormat(id: "4k", width: 3840, height: 2160, minimumFrameRate: 24, maximumFrameRate: 30, supportsHDR: true),
            VideoFormat(id: "fhd", width: 1920, height: 1080, minimumFrameRate: 24, maximumFrameRate: 60, supportsHDR: false)
        ]
    )
    let front = runtimeDescriptor(
        id: "front",
        position: "front",
        sensorKind: "front",
        deviceType: "builtInWideAngleCamera",
        supportsMultiCam: true,
        formats: [VideoFormat(id: "fhd", width: 1920, height: 1080, minimumFrameRate: 24, maximumFrameRate: 30, supportsHDR: false)]
    )
    let first = SensorRegistrySnapshot(
        generation: 13,
        descriptors: [wide, front],
        supportedMultiCameraSets: [["front", "wide"], ["wide", "front"]]
    )
    let second = SensorRegistrySnapshot(
        generation: 13,
        descriptors: [front, wide],
        supportedMultiCameraSets: [["wide", "front"]]
    )

    let firstResolved = catalog.resolvedCapability(machineIdentifier: "UnknownDevice", sensorRegistry: first)
    let secondResolved = catalog.resolvedCapability(machineIdentifier: "UnknownDevice", sensorRegistry: second)
    #expect(firstResolved.readbackValue == secondResolved.readbackValue)
    #expect(firstResolved.resolutionReadback(for: .backWide) == secondResolved.resolutionReadback(for: .backWide))
}

private func runtimeDescriptor(
    id: String,
    position: String,
    sensorKind: String,
    deviceType: String,
    isVirtualDevice: Bool = false,
    minimumFrameRate: Double = 24,
    maximumFrameRate: Double = 60,
    maximumWidth: Int = 1920,
    maximumHeight: Int = 1080,
    maximumPhotoWidth: Int = 4032,
    maximumPhotoHeight: Int = 3024,
    supportsHDR: Bool = false,
    supportsDepth: Bool = false,
    supportsMultiCam: Bool = false,
    formats: [VideoFormat] = []
) -> SensorRegistryDescriptor {
    SensorRegistryDescriptor(
        id: id,
        position: position,
        sensorKind: sensorKind,
        deviceType: deviceType,
        isVirtualDevice: isVirtualDevice,
        minimumFrameRate: minimumFrameRate,
        maximumFrameRate: maximumFrameRate,
        maximumWidth: maximumWidth,
        maximumHeight: maximumHeight,
        maximumPhotoWidth: maximumPhotoWidth,
        maximumPhotoHeight: maximumPhotoHeight,
        supportsHDR: supportsHDR,
        supportsDepth: supportsDepth,
        supportsMultiCam: supportsMultiCam,
        formats: formats
    )
}

private func replacing(
    _ profile: DeviceResourceProfile,
    profileID: String? = nil,
    cameraRoles: [MultiCameraRole]? = nil,
    cameras: [DeviceCameraDescriptor]? = nil,
    recommendedCaptureProfiles: [String]? = nil,
    verificationStatus: DeviceCapabilityVerificationStatus? = nil,
    verificationEvidence: [String]? = nil
) -> DeviceResourceProfile {
    DeviceResourceProfile(
        machineIdentifiers: profile.machineIdentifiers,
        processor: profile.processor,
        performanceCoreCount: profile.performanceCoreCount,
        efficiencyCoreCount: profile.efficiencyCoreCount,
        gpuCoreCount: profile.gpuCoreCount,
        neuralEngineCoreCount: profile.neuralEngineCoreCount,
        storageClass: profile.storageClass,
        hardwareVideoCodecs: profile.hardwareVideoCodecs,
        cameraRoles: cameraRoles ?? profile.cameraRoles,
        preferredBufferedFrames: profile.preferredBufferedFrames,
        cacheMemoryFraction: profile.cacheMemoryFraction,
        runtimeProbeRequired: profile.runtimeProbeRequired,
        resourceClass: profile.resourceClass,
        estimatedPhysicalMemoryBytes: profile.estimatedPhysicalMemoryBytes,
        profileID: profileID ?? profile.profileID,
        marketingName: profile.marketingName,
        productFamily: profile.productFamily,
        minimumOS: profile.minimumOS,
        verificationStatus: verificationStatus ?? profile.verificationStatus,
        verificationEvidence: verificationEvidence ?? profile.verificationEvidence,
        cameras: cameras ?? profile.cameras,
        auxiliarySensorKinds: profile.auxiliarySensorKinds,
        recommendedCaptureProfiles: recommendedCaptureProfiles ?? profile.recommendedCaptureProfiles
    )
}
