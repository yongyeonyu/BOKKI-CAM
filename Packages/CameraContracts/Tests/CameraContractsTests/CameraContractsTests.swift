import Foundation
import Testing
@testable import CameraContracts

@Test func portraitSensorPhotoRasterAxesMatchLegacyEncodedPhotos() throws {
    for mountingAngle in [0.0, 90.0, 180.0, 270.0] {
        let sensor = SensorUprightSnapshot(position: .front, deviceType: "mounting-fixture",
            previewAngle: mountingAngle, captureAngle: mountingAngle,
            portraitCaptureAngle: mountingAngle)
        for handsetTurn in [0.0, 90.0, 180.0, 270.0] {
            let rotation = sensor.photoRasterRotationDegrees(forSensorAngle: mountingAngle + handsetTurn)
            let transform = CameraSourceToDisplayTransform(rotationDegrees: rotation, mirrorsHorizontally: true)
            let aspect = transform.displayAspectRatio(sourceWidth: 4032, sourceHeight: 3024)
            #expect(abs(aspect - (handsetTurn == 0 || handsetTurn == 180 ? 0.75 : 4.0 / 3.0)) < 0.001)
        }
        let data = try JSONEncoder().encode(sensor)
        #expect(try JSONDecoder().decode(SensorUprightSnapshot.self, from: data) == sensor)
        var legacy = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacy.removeValue(forKey: "portraitCaptureAngle")
        let restored = try JSONDecoder().decode(SensorUprightSnapshot.self,
            from: JSONSerialization.data(withJSONObject: legacy))
        #expect(restored.portraitCaptureAngle == nil)
        #expect(restored.photoRasterRotationDegrees(forSensorAngle: 90) == 90)
    }
}

@Test func cameraModeContractsRoundTrip() throws {
    let value = CameraMode.dualCapture
    let data = try JSONEncoder().encode(value)
    #expect(try JSONDecoder().decode(CameraMode.self, from: data) == value)
    #expect(value.requiresVideoRecording)
    #expect(!value.isPhotoMode)
    #expect(value.usesMultiCamSession)
    #expect(value.id == value.rawValue)
}

@Test func cameraModeRawValuesRemainStable() {
    #expect(CameraMode.allCases.map(\.rawValue) == [
        "photo",
        "portrait",
        "pano",
        "spatialPhoto",
        "video",
        "cinematic",
        "slowMotion",
        "timeLapse",
        "spatialVideo",
        "dualCapture",
        "multiPhoto",
        "dualAspect",
        "creator"
    ])
}

@Test func cameraModePhotoDuringRecordingPolicyIsExplicit() {
    #expect(CameraMode.video.supportsPhotoDuringRecording)
    #expect(CameraMode.cinematic.supportsPhotoDuringRecording)
    #expect(CameraMode.slowMotion.supportsPhotoDuringRecording)
    #expect(CameraMode.spatialVideo.supportsPhotoDuringRecording)
    #expect(!CameraMode.dualCapture.supportsPhotoDuringRecording)
    #expect(!CameraMode.creator.supportsPhotoDuringRecording)
    #expect(!CameraMode.dualAspect.supportsPhotoDuringRecording)
    #expect(!CameraMode.timeLapse.supportsPhotoDuringRecording)
}

@Test func captureSettingsMigratesLegacyAudioAndWritesCurrentSchema() throws {
    let legacyVideo = Data("""
    {
      "mode": "video",
      "position": "back",
      "includeAudio": false,
      "width": 3840,
      "height": 2160
    }
    """.utf8)
    let migratedVideo = try JSONDecoder().decode(CaptureSettings.self, from: legacyVideo)

    #expect(migratedVideo.schemaVersion == CaptureSettings.currentSchemaVersion)
    #expect(migratedVideo.includeAudio)
    #expect(migratedVideo.width == 3840)
    #expect(migratedVideo.photoCodec == .heif)

    let legacyTimeLapse = Data("""
    {"mode":"timeLapse","position":"back","includeAudio":true}
    """.utf8)
    let migratedTimeLapse = try JSONDecoder().decode(CaptureSettings.self, from: legacyTimeLapse)
    #expect(!migratedTimeLapse.includeAudio)

    let encoded = try JSONEncoder().encode(migratedVideo)
    let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    #expect(object["schemaVersion"] as? Int == CaptureSettings.currentSchemaVersion)
}

@Test func cameraModeResolvesAudioInclusionForEveryMode() {
    let recordingModes: [CameraMode] = [
        .video, .cinematic, .slowMotion, .spatialVideo,
        .dualCapture, .dualAspect, .creator
    ]
    for mode in recordingModes {
        #expect(mode.resolvedAudioInclusion(requested: false))
        #expect(mode.resolvedAudioInclusion(requested: true))
    }

    let photoModes: [CameraMode] = [.photo, .portrait, .pano, .spatialPhoto, .multiPhoto]
    for mode in photoModes {
        #expect(!mode.resolvedAudioInclusion(requested: false))
        #expect(mode.resolvedAudioInclusion(requested: true))
    }

    #expect(!CameraMode.timeLapse.resolvedAudioInclusion(requested: false))
    #expect(!CameraMode.timeLapse.resolvedAudioInclusion(requested: true))
}

@Test func captureSettingsRejectsUnsupportedFutureSchema() throws {
    let future = Data("""
    {"schemaVersion":999,"mode":"photo","position":"back"}
    """.utf8)

    #expect(throws: CaptureSettingsMigrationError.unsupportedSchemaVersion(
        999,
        latestSupported: CaptureSettings.currentSchemaVersion
    )) {
        try JSONDecoder().decode(CaptureSettings.self, from: future)
    }
}

@Test func cameraImageColorContractsRoundTripAndRejectEightBitHDR() throws {
    let contract = CameraImageColorContract(
        input: .rec709SDR8Video,
        working: .displayP3SDR8Full,
        output: .rec2020HDR10Video
    )
    let data = try JSONEncoder().encode(contract)
    #expect(try JSONDecoder().decode(CameraImageColorContract.self, from: data) == contract)
    #expect(contract.output.supportsRequestedDynamicRange)
    #expect(CameraColorDescriptor.rec2020HDR10Video.transferFunction == .pq)
    #expect(CameraColorDescriptor.rec2020HLG10Video.transferFunction == .hlg)

    let invalid = CameraColorDescriptor(
        gamut: .rec2020,
        transferFunction: .hlg,
        range: .video,
        bitDepth: .eight,
        dynamicRange: .hdr
    )
    #expect(!invalid.supportsRequestedDynamicRange)
}

@Test func cameraLUTSelectionClampsIntensityAndKeepsGeneration() {
    let selection = CameraLUTSelection(
        identifier: "shotguide-warm",
        intensity: 1.5,
        generation: 42
    )
    #expect(selection.intensity == 1)
    #expect(selection.generation == 42)
    #expect(!selection.isIdentity)
    #expect(CameraLUTSelection(identifier: nil, intensity: 1).isIdentity)
}

@Test func captureDomainContractsRoundTripAndGateReadiness() throws {
    let settings = CaptureSettings(mode: .video, lensID: "back-wide")
    let generation = CaptureGeneration.initial.advanced()
    let signature = CaptureGraphSignature(
        family: .single,
        primaryPosition: .back,
        primaryLensID: settings.lensID,
        secondaryLensID: nil
    )
    let readiness = CaptureReadiness(
        generation: generation,
        mode: settings.mode,
        camera: .ready,
        preview: .ready,
        microphone: .degraded
    )
    let state = CameraViewState(
        generation: generation,
        settings: settings,
        lifecycle: .ready,
        readiness: readiness
    )
    let plan = CaptureGraphPlan(
        generation: generation,
        signature: signature,
        settings: settings
    )

    #expect(readiness.isReady)
    #expect(!CaptureReadiness(
        generation: generation,
        mode: .video,
        camera: .ready,
        preview: .ready,
        microphone: .unavailable
    ).isReady)
    #expect(CaptureReadiness(
        generation: generation,
        mode: .timeLapse,
        camera: .ready,
        preview: .ready,
        microphone: .unavailable
    ).isReady)
    #expect(CaptureReadiness(
        generation: generation,
        mode: .photo,
        camera: .ready,
        preview: .ready,
        microphone: .unavailable
    ).isReady)
    #expect(signature.canReconfigureInPlace(to: CaptureGraphSignature(
        family: .single,
        primaryPosition: .front,
        primaryLensID: "front",
        secondaryLensID: nil
    )))
    #expect(try JSONDecoder().decode(
        CameraViewState.self,
        from: JSONEncoder().encode(state)
    ) == state)
    #expect(try JSONDecoder().decode(
        CaptureGraphPlan.self,
        from: JSONEncoder().encode(plan)
    ) == plan)
    #expect(try JSONDecoder().decode(
        CameraIntent.self,
        from: JSONEncoder().encode(CameraIntent.applySettings(settings))
    ) == .applySettings(settings))
}

@Test func sensorOrientationSnapshotSeparatesSensorAndOutputCanvas() throws {
    let sensor = SensorUprightSnapshot(
        role: .front,
        position: .front,
        deviceType: "AVCaptureDeviceTypeBuiltInTrueDepthCamera",
        previewAngle: -90,
        captureAngle: 450,
        sourceWidth: -1,
        sourceHeight: 1920,
        orientationEpoch: 4,
        revision: 2
    )
    let resolution = CameraOrientationResolution(
        sensor: sensor,
        canvas: .landscape,
        mirror: true,
        physicalOrientation: .landscapeLeft
    )

    #expect(sensor.previewAngle == 270)
    #expect(sensor.captureAngle == 90)
    #expect(sensor.sourceWidth == 0)
    #expect(resolution.canvas == .landscape)
    #expect(resolution.physicalOrientation == .landscapeLeft)
    #expect(resolution.modeTextRotationAngle == 90)
    #expect(resolution.previewTransform.rotationDegrees == 270)
    #expect(resolution.previewTransform.mirrorsHorizontally)
    #expect(resolution.captureTransform.rotationDegrees == 90)
    #expect(resolution.orientationEpoch == 4)
    let data = try JSONEncoder().encode(resolution)
    #expect(try JSONDecoder().decode(CameraOrientationResolution.self, from: data) == resolution)
}

@Test func orientationResolutionMigratesPayloadWithoutPhysicalOrientation() throws {
    let payload = """
    {
      "sensor": {
        "position": "back",
        "deviceType": "wide",
        "previewAngle": 90,
        "captureAngle": 90,
        "supportsMirroring": false,
        "mirrorsByDefault": false,
        "orientationEpoch": 7,
        "revision": 1,
        "source": "rotationCoordinator"
      },
      "canvas": "portrait",
      "mirror": false
    }
    """.data(using: .utf8)!
    let resolution = try JSONDecoder().decode(CameraOrientationResolution.self, from: payload)
    #expect(resolution.physicalOrientation == .portrait)
    #expect(resolution.previewRotationDegrees == 90)
    #expect(resolution.captureRotationDegrees == 90)
    #expect(resolution.orientationEpoch == 7)
}

@Test func orientationResolutionKeepsFixedCanvasAnglesSeparateFromSensorAngles() {
    let sensor = SensorUprightSnapshot(
        position: .back,
        deviceType: "wide",
        previewAngle: 0,
        captureAngle: 0
    )
    let resolution = CameraOrientationResolution(
        sensor: sensor,
        canvas: .portrait,
        mirror: false,
        physicalOrientation: .landscapeLeft,
        previewRotationDegrees: 90,
        captureRotationDegrees: 90
    )
    #expect(resolution.sensor.previewAngle == 0)
    #expect(resolution.previewTransform.rotationDegrees == 90)
    #expect(resolution.captureTransform.rotationDegrees == 90)
}

@Test func sourceToDisplayTransformKeepsFocusInverseStableAcrossRotationAndMirror() {
    #expect(CameraPhysicalOrientation.allCases.map(\.modeTextRotationAngle) == [0, 180, 90, -90])
    let point = CGPoint(x: 0.2, y: 0.3)
    #expect(CameraSourceToDisplayTransform(
        rotationDegrees: 90,
        mirrorsHorizontally: false
    ).sourcePoint(fromDisplayPoint: point) == CGPoint(x: 0.3, y: 0.8))
    let mirrored = CameraSourceToDisplayTransform(
        rotationDegrees: 90,
        mirrorsHorizontally: true
    ).sourcePoint(fromDisplayPoint: point)
    #expect(abs(mirrored.x - 0.3) < 0.0001)
    #expect(abs(mirrored.y - 0.2) < 0.0001)
    #expect(CameraSourceToDisplayTransform(
        rotationDegrees: -90,
        mirrorsHorizontally: false
    ).sourcePoint(fromDisplayPoint: point) == CGPoint(x: 0.7, y: 0.2))
    let arbitrary = CameraSourceToDisplayTransform(
        rotationDegrees: 37.5,
        mirrorsHorizontally: true
    ).sourcePoint(fromDisplayPoint: point)
    #expect((0 ... 1).contains(arbitrary.x))
    #expect((0 ... 1).contains(arbitrary.y))
}

@Test func sourceToDisplayTransformResolvesDisplayedAspectRatioAfterRotation() {
    let landscapeSource = CameraSourceToDisplayTransform(
        rotationDegrees: 0,
        mirrorsHorizontally: false
    )
    let portraitDisplay = CameraSourceToDisplayTransform(
        rotationDegrees: 90,
        mirrorsHorizontally: false
    )
    let mirroredPortraitDisplay = CameraSourceToDisplayTransform(
        rotationDegrees: 270,
        mirrorsHorizontally: true
    )

    #expect(abs(landscapeSource.displayAspectRatio(sourceWidth: 1920, sourceHeight: 1080) - (16.0 / 9.0)) < 0.0001)
    #expect(abs(portraitDisplay.displayAspectRatio(sourceWidth: 1920, sourceHeight: 1080) - (9.0 / 16.0)) < 0.0001)
    #expect(abs(mirroredPortraitDisplay.displayAspectRatio(sourceWidth: 1920, sourceHeight: 1080) - (9.0 / 16.0)) < 0.0001)
}

@Test func multiPhotoAssetPersistsRoleSpecificOrientationAndMigratesLegacyPayload() throws {
    let sensor = SensorUprightSnapshot(
        role: .front,
        position: .front,
        deviceType: "front",
        previewAngle: 270,
        captureAngle: 90,
        supportsMirroring: true,
        mirrorsByDefault: true,
        orientationEpoch: 12,
        revision: 3
    )
    let orientation = CameraOrientationResolution(
        sensor: sensor,
        canvas: .followDevice,
        mirror: true,
        physicalOrientation: .landscapeRight,
        previewRotationDegrees: 270,
        captureRotationDegrees: 90,
        orientationEpoch: 12
    )
    let asset = MultiPhotoAsset(
        id: "front-photo",
        role: .front,
        deviceID: "front",
        url: URL(string: "memory://take/front")!,
        captureTimestamp: CaptureClock(nanoseconds: 100),
        timestampDeltaNanoseconds: 0,
        orientationResolution: orientation
    )

    let encoded = try JSONEncoder().encode(asset)
    let decoded = try JSONDecoder().decode(MultiPhotoAsset.self, from: encoded)
    #expect(decoded.orientationResolution == orientation)

    var legacyObject = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    legacyObject.removeValue(forKey: "orientationResolution")
    let legacyData = try JSONSerialization.data(withJSONObject: legacyObject)
    let migrated = try JSONDecoder().decode(MultiPhotoAsset.self, from: legacyData)
    #expect(migrated.orientationResolution == nil)
}

@Test func multiPhotoManifestPersistsOptionalFusionProvenanceAndMigratesLegacyPayload() throws {
    let plan = MultiPhotoCapturePlan(
        kind: .simultaneous,
        phases: [MultiPhotoCapturePhase(
            roles: [.backUltraWide, .backWide, .backTelephoto],
            deviceIDs: ["uw", "wide", "tele"]
        )],
        isExactSimultaneous: true
    )
    let provenance = MultiPhotoFusionProvenance(
        algorithmVersion: "shotguide.rear3.ultrawide-detail.v1",
        appliedOutcome: "fused",
        targetFOV: .ultraWide,
        referenceRole: .backUltraWide,
        sourceAssetIDs: ["uw-asset", "wide-asset", "tele-asset"],
        transferredRoles: [.backWide, .backTelephoto],
        rejectedRoles: [],
        transfers: [MultiPhotoFusionTransferProvenance(
            role: .backTelephoto,
            sourceAssetID: "tele-asset",
            disposition: "transferred",
            confidence: 0.91,
            transferWeight: 0.61,
            sourceRegion: "central-high-frequency",
            registrationOffsetX: 0.015,
            registrationOffsetY: -0.02
        )],
        calibrationVersion: "fixture-calibration-v1",
        referenceDimensions: MultiPhotoDimensions(width: 4_032, height: 3_024),
        outputDimensions: MultiPhotoDimensions(width: 4_032, height: 3_024),
        originalAssetsPreserved: true,
        sourceMaskPolicy: "ultraWide:full-canvas"
    )
    let manifest = MultiPhotoCaptureManifest(
        takeID: "take-fusion",
        plan: plan,
        commonStart: CaptureClock(nanoseconds: 1),
        fusionProvenance: provenance
    )

    let encoded = try JSONEncoder().encode(manifest)
    let decoded = try JSONDecoder().decode(MultiPhotoCaptureManifest.self, from: encoded)
    #expect(decoded.fusionProvenance == provenance)

    var legacyObject = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    var legacyProvenance = try #require(
        legacyObject["fusionProvenance"] as? [String: Any]
    )
    var legacyTransfers = try #require(
        legacyProvenance["transfers"] as? [[String: Any]]
    )
    legacyTransfers[0].removeValue(forKey: "registrationOffsetX")
    legacyTransfers[0].removeValue(forKey: "registrationOffsetY")
    legacyProvenance["transfers"] = legacyTransfers
    legacyObject["fusionProvenance"] = legacyProvenance
    let legacyOffsetData = try JSONSerialization.data(withJSONObject: legacyObject)
    let migratedOffset = try JSONDecoder().decode(
        MultiPhotoCaptureManifest.self,
        from: legacyOffsetData
    )
    #expect(migratedOffset.fusionProvenance?.transfers.first?.registrationOffsetX == 0)
    #expect(migratedOffset.fusionProvenance?.transfers.first?.registrationOffsetY == 0)

    legacyObject.removeValue(forKey: "fusionProvenance")
    let legacyData = try JSONSerialization.data(withJSONObject: legacyObject)
    let migrated = try JSONDecoder().decode(MultiPhotoCaptureManifest.self, from: legacyData)
    #expect(migrated.fusionProvenance == nil)
}

@Test func rollingMultiPhotoPreviewUsesCapabilityQualifiedWindowsInCanonicalOrder() {
    let roles = MultiCameraRole.allCases
    let devices = roles.map { MultiCameraDevice(id: $0.rawValue, role: $0) }
    let windows: [[MultiCameraRole]] = [
        [.backUltraWide, .backWide, .backTelephoto],
        [.backWide, .backTelephoto, .front],
        [.backTelephoto, .front, .backUltraWide],
        [.front, .backUltraWide, .backWide]
    ]
    let capability = MultiPhotoCaptureCapability(
        devices: devices,
        supportedSets: windows.map {
            MultiPhotoSupportedDeviceSet(deviceIDs: $0.map(\.rawValue))
        }
    )

    let plan = MultiPhotoPreviewPlanner(capability: capability)
        .plan(for: roles, policy: .rollingOverlap)
    let rollingWindows = plan.rollingWindows ?? []

    #expect(plan.isRollingOverlap)
    #expect(plan.liveRoles == windows[0])
    #expect(rollingWindows.map(\.roles) == windows)
    #expect(rollingWindows.map(\.preservedRoles) == [
        [.backUltraWide, .backWide],
        [.backWide, .backTelephoto],
        [.backTelephoto, .front],
        [.front, .backUltraWide]
    ])
    #expect(rollingWindows.allSatisfy { $0.exitingRoles.count == 1 })
    #expect(rollingWindows.allSatisfy { $0.enteringRoles.count == 1 })

    for index in 0..<1_000 {
        let current = rollingWindows[index % rollingWindows.count]
        let next = rollingWindows[(index + 1) % rollingWindows.count]
        #expect(Set(current.roles).intersection(next.roles).count == 2)
        #expect(next.preservedRoles.count == 2)
        #expect(next.exitingRoles.count == 1)
        #expect(next.enteringRoles.count == 1)
    }
}

@Test func rollingMultiPhotoPreviewRequiresEveryCanonicalWindow() {
    let roles = MultiCameraRole.allCases
    let devices = roles.map { MultiCameraDevice(id: $0.rawValue, role: $0) }
    let supported: [[MultiCameraRole]] = [
        [.backUltraWide, .backWide, .backTelephoto],
        [.backWide, .backTelephoto, .front]
    ]
    let capability = MultiPhotoCaptureCapability(
        devices: devices,
        supportedSets: supported.map {
            MultiPhotoSupportedDeviceSet(deviceIDs: $0.map(\.rawValue))
        }
    )

    let plan = MultiPhotoPreviewPlanner(capability: capability)
        .plan(for: roles, policy: .rollingOverlap)

    #expect(plan.isRearPinned)
    #expect(!plan.isRollingOverlap)
    #expect(plan.rollingWindows == nil)

    let rearOnlyCapability = MultiPhotoCaptureCapability(
        devices: devices,
        supportedSets: [
            MultiPhotoSupportedDeviceSet(
                deviceIDs: [
                    MultiCameraRole.backUltraWide.rawValue,
                    MultiCameraRole.backWide.rawValue,
                    MultiCameraRole.backTelephoto.rawValue
                ]
            ),
            MultiPhotoSupportedDeviceSet(deviceIDs: [MultiCameraRole.front.rawValue])
        ]
    )
    let fallback = MultiPhotoPreviewPlanner(capability: rearOnlyCapability)
        .plan(for: roles, policy: .rollingOverlap)
    #expect(fallback.isRearPinned)
    #expect(!fallback.isRollingOverlap)
}

@Test func rollingMultiPhotoCadenceDegradesQuicklyAndRecoversWithHysteresis() {
    var cadence = MultiPhotoPreviewCadenceController(
        failuresBeforeDegrading: 2,
        stableTransitionsBeforeRecovering: 3
    )

    cadence.recordFailure()
    #expect(cadence.tier == .milliseconds250)
    cadence.recordFailure()
    #expect(cadence.tier == .milliseconds500)
    cadence.recordFailure()
    cadence.recordFailure()
    #expect(cadence.tier == .milliseconds1000)
    cadence.recordFailure()
    cadence.recordFailure()
    #expect(cadence.tier == .rearPinnedFrontRefresh)

    for _ in 0..<3 { cadence.recordStableTransition() }
    #expect(cadence.tier == .milliseconds1000)
    for _ in 0..<3 { cadence.recordStableTransition() }
    #expect(cadence.tier == .milliseconds500)
    for _ in 0..<3 { cadence.recordStableTransition() }
    #expect(cadence.tier == .milliseconds250)
}

@Test func rollingLatencyEstimatorKeepsMonotonicDeadlinesAndUsesEWMAAndP95Lead() {
    var estimator = MultiPhotoPreviewLatencyEstimator(capacity: 8, ewmaWeight: 0.5)
    for latency in [40.0, 50, 60, 70, 80, 90, 100, 180] {
        estimator.record(milliseconds: latency)
    }

    #expect(estimator.sampleCount == 8)
    #expect(estimator.p50Milliseconds == 70)
    #expect(estimator.p95Milliseconds == 180)
    let firstDeadline = estimator.nextPhaseDeadlineUptime(
        previousDeadlineUptime: nil,
        nowUptime: 1_000_000_000,
        dwellMilliseconds: 250
    )
    #expect(firstDeadline == 1_250_000_000)
    #expect(estimator.transitionStartUptime(
        phaseDeadlineUptime: firstDeadline,
        dwellMilliseconds: 250
    ) == 1_070_000_000)

    let recoveredDeadline = estimator.nextPhaseDeadlineUptime(
        previousDeadlineUptime: firstDeadline,
        nowUptime: 1_810_000_000,
        dwellMilliseconds: 250
    )
    #expect(recoveredDeadline == 2_000_000_000)
}

@Test func persistentSurfaceSwapRejectsRepeatedRegressedAndPreviousGenerationFrames() {
    var gates = Dictionary(
        uniqueKeysWithValues: MultiCameraRole.allCases.map {
            ($0, MultiPhotoPreviewFrameSwapGate())
        }
    )
    var pts: Int64 = 1_000_000_000
    for index in 0..<1_000 {
        let role = MultiCameraRole.allCases[index % MultiCameraRole.allCases.count]
        pts += 33_333_333
        let generation = UInt64(index / MultiCameraRole.allCases.count + 1)
        #expect(gates[role]?.commit(MultiPhotoPreviewFrameIdentity(
            generation: generation,
            presentationTimestampNanoseconds: pts
        )) == .accept)
    }

    let role = MultiCameraRole.backWide
    let displayed = gates[role]!.displayed!
    #expect(gates[role]?.commit(displayed) == .repeatedFrame)
    #expect(gates[role]?.commit(MultiPhotoPreviewFrameIdentity(
        generation: displayed.generation,
        presentationTimestampNanoseconds: displayed.presentationTimestampNanoseconds - 1
    )) == .presentationTimestampRegressed)
    #expect(gates[role]?.commit(MultiPhotoPreviewFrameIdentity(
        generation: displayed.generation - 1,
        presentationTimestampNanoseconds: displayed.presentationTimestampNanoseconds + 1
    )) == .previousGeneration)
}

@Test func preservedRolePTSContinuityUsesAppliedFrameDurationForTwoFrameLimit() {
    let frameDuration = 33_333_333
    var tracker = MultiPhotoPTSContinuityTracker(
        baselinePresentationTimestampNanoseconds: 1_000_000_000,
        appliedFrameDurationNanoseconds: Int64(frameDuration)
    )
    for index in 1...1_000 {
        tracker.record(
            presentationTimestampNanoseconds: 1_000_000_000 + Int64(index * frameDuration)
        )
    }
    #expect(tracker.advancingFrameCount == 1_000)
    #expect(abs(tracker.maximumGapFrames - 1) < 0.0001)
    #expect(tracker.isWithinTwoFrameLimit)

    tracker.record(
        presentationTimestampNanoseconds: tracker.lastPresentationTimestampNanoseconds
            + Int64(frameDuration * 3)
    )
    #expect(tracker.maximumGapFrames > 2)
    #expect(!tracker.isWithinTwoFrameLimit)
}

@Test func focusPointMapperHandlesRotationAndFrontMirroring() {
    let point = CGPoint(x: 0.2, y: 0.7)
    let unrotated = MultiPhotoFocusPointMapper.devicePoint(
        fromDisplayPoint: point,
        videoRotationDegrees: 0,
        isMirrored: false
    )
    #expect(abs(unrotated.x - 0.2) < 0.0001)
    #expect(abs(unrotated.y - 0.7) < 0.0001)
    let portrait = MultiPhotoFocusPointMapper.devicePoint(
        fromDisplayPoint: point,
        videoRotationDegrees: 90,
        isMirrored: false
    )
    #expect(abs(portrait.x - 0.7) < 0.0001)
    #expect(abs(portrait.y - 0.8) < 0.0001)
    let mirrored = MultiPhotoFocusPointMapper.devicePoint(
        fromDisplayPoint: point,
        videoRotationDegrees: 90,
        isMirrored: true
    )
    #expect(abs(mirrored.x - 0.7) < 0.0001)
    #expect(abs(mirrored.y - 0.2) < 0.0001)
    let landscape = MultiPhotoFocusPointMapper.devicePoint(
        fromDisplayPoint: point,
        videoRotationDegrees: 270,
        isMirrored: false
    )
    #expect(abs(landscape.x - 0.3) < 0.0001)
    #expect(abs(landscape.y - 0.2) < 0.0001)
}

@Test func focusPointMapperKeepsFiftyPointsPerRoleInBoundsAcrossEveryRotation() {
    let rotations = [0.0, 90, 180, 270]
    for role in MultiCameraRole.allCases {
        for index in 0..<50 {
            let point = CGPoint(
                x: (Double(index % 10) + 0.5) / 10,
                y: (Double(index / 10) + 0.5) / 5
            )
            for rotation in rotations {
                let mapped = MultiPhotoFocusPointMapper.devicePoint(
                    fromDisplayPoint: point,
                    videoRotationDegrees: rotation,
                    isMirrored: role == .front
                )
                #expect((0...1).contains(mapped.x))
                #expect((0...1).contains(mapped.y))

                let x = role == .front ? 1 - point.x : point.x
                let expected: CGPoint = switch Int(rotation) {
                case 90: CGPoint(x: point.y, y: 1 - x)
                case 180: CGPoint(x: 1 - x, y: 1 - point.y)
                case 270: CGPoint(x: 1 - point.y, y: x)
                default: CGPoint(x: x, y: point.y)
                }
                #expect(abs(mapped.x - expected.x) < 0.0001)
                #expect(abs(mapped.y - expected.y) < 0.0001)
            }
        }
    }
}

@Test func unifiedOutputContractNormalizesDerivedOutputAndAudioRoutes() throws {
    let audio = AudioMixProfile(
        assignedRouteIDs: ["front", "front", "back", ""],
        finalMixRouteIDs: ["back", "back"],
        savePerRouteWAV: true
    )
    #expect(audio.assignedRouteIDs == ["front", "back"])
    #expect(audio.finalMixRouteIDs == ["back"])

    let request = CaptureDerivedOutputRequest(
        sourceCaptureID: "take-1",
        kind: .pip,
        mainRole: .backWide,
        subRole: .front,
        frame: .init(x: -1, y: 0.2, width: 2, height: 2),
        mask: .circle,
        lutIdentifier: "film",
        lutIntensity: 4
    )
    #expect(request.frame == .init(x: 0, y: 0.2, width: 1, height: 0.8))
    #expect(request.lutIntensity == 1)

    let data = try JSONEncoder().encode(
        DualRecordingConfiguration(
            front: .init(width: 1_920, height: 1_080, frameRate: 30, codec: "hevc"),
            back: .init(width: 3_840, height: 2_160, frameRate: 60, codec: "hevc"),
            audio: audio,
            storagePolicy: .originalAndProcessed
        )
    )
    let decoded = try JSONDecoder().decode(DualRecordingConfiguration.self, from: data)
    #expect(decoded.storagePolicy == .originalAndProcessed)
    #expect(decoded.audio == audio)
}

@Test func promptAndMetadataContractsNormalizeInputWithoutPrivateIdentifiers() {
    let prompt = PromptDocument(fileName: "script.md", text: "one\r\ntwo\rthree")
    #expect(prompt.text == "one\ntwo\nthree")
    #expect(prompt.isWithinLimit)
    #expect(prompt.byteCount == prompt.text.data(using: .utf8)!.count)

    let metadata = CaptureMetadataSnapshot(
        manufacturer: "Apple",
        publicModel: "iPhone15,2",
        operatingSystem: "iOS 26",
        frameRate: .infinity,
        locationAvailable: true,
        locationAccuracyMeters: -10
    )
    #expect(metadata.frameRate == nil)
    #expect(metadata.locationAccuracyMeters == nil)
}

@Test func hudActionOverlayPipAndLUTContractsClampRuntimeValues() {
    let widget = HUDWidgetAsset(
        id: "widget",
        mediaKind: .loopingVideo,
        assetReference: "photos:asset-1",
        frameRate: -2,
        opacity: 2
    )
    #expect(widget.frameRate == nil)
    #expect(widget.opacity == 1)

    let action = ActionCameraProfile(fieldOfViewCrop: 0)
    #expect(action.fieldOfViewCrop == 0.1)

    let pip = PIPTransitionProfile(
        featherRadius: 2,
        dissolveDurationSeconds: 20
    )
    #expect(pip.featherRadius == 1)
    #expect(pip.dissolveDurationSeconds == 10)

    let catalog = LUTCatalog(entries: [
        .init(identifier: "film", name: "Film", source: "built-in"),
        .init(identifier: "film", name: "Duplicate", source: "user")
    ])
    #expect(catalog.entries.count == 1)
    #expect(catalog.entry(for: "film")?.name == "Film")

    let overlay = OverlayVectorDocument(paths: [
        .init(points: [.init(x: -1, y: 2)], lineWidth: 200)
    ])
    #expect(overlay.paths[0].points[0] == .init(x: 0, y: 1))
    #expect(overlay.paths[0].lineWidth == 100)
}

@Test func overlayVectorPathKindsRoundTripAndLegacyPathsRemainReadable() throws {
    let document = OverlayVectorDocument(paths: [
        .init(
            points: [
                .init(x: 0, y: 0),
                .init(x: 0.25, y: 0.75),
                .init(x: 0.75, y: 0.25),
                .init(x: 1, y: 1)
            ],
            closed: true,
            lineWidth: 2,
            kind: .cubicBezier,
            strokeColor: .red,
            dashPattern: [8, 5]
        )
    ], version: 3)
    let encoded = try JSONEncoder().encode(document)
    #expect(try JSONDecoder().decode(OverlayVectorDocument.self, from: encoded) == document)
    #expect(document.isEmpty == false)

    let legacy = Data(#"{"points":[{"x":0,"y":0},{"x":1,"y":1}],"closed":false,"lineWidth":1}"#.utf8)
    let decodedLegacy = try JSONDecoder().decode(OverlayVectorPath.self, from: legacy)
    #expect(decodedLegacy.kind == .freehand)
    #expect(decodedLegacy.strokeColor == .pathYellow)
    #expect(decodedLegacy.dashPattern.isEmpty)
    #expect(decodedLegacy.isRenderable)
    #expect(OverlayVectorDocument(paths: []).isEmpty)

    let styledPath = document.paths[0]
    #expect(styledPath.closed)
    #expect(styledPath.strokeColor == .red)
    #expect(styledPath.dashPattern == [8, 5])
}

@Test func lockedRoleRemainsInEveryEligibleRollingWindow() {
    let roles = MultiCameraRole.allCases
    let devices = roles.map { MultiCameraDevice(id: $0.rawValue, role: $0) }
    let windows: [[MultiCameraRole]] = [
        [.backUltraWide, .backWide, .backTelephoto],
        [.backWide, .backTelephoto, .front],
        [.backTelephoto, .front, .backUltraWide],
        [.front, .backUltraWide, .backWide]
    ]
    let plan = MultiPhotoPreviewPlanner(capability: MultiPhotoCaptureCapability(
        devices: devices,
        supportedSets: windows.map {
            MultiPhotoSupportedDeviceSet(deviceIDs: $0.map(\.rawValue))
        }
    )).plan(for: roles, policy: .rollingOverlap)

    let pinned = plan.rollingWindows(pinning: .backWide)
    #expect(pinned.count == 3)
    #expect(pinned.allSatisfy { $0.roles.contains(.backWide) })
    for index in pinned.indices {
        let current = Set(pinned[index].roles)
        let next = Set(pinned[(index + 1) % pinned.count].roles)
        #expect(current.intersection(next).count == 2)
    }
}

@Test func capturePlannerNeverAddsAnUnselectedRoleForAnyOneToFourRoleCombination() {
    let roles = MultiCameraRole.allCases
    let devices = roles.map { MultiCameraDevice(id: $0.rawValue, role: $0) }
    let sustainableSets = (1..<(1 << roles.count)).compactMap { mask -> MultiPhotoSupportedDeviceSet? in
        let selected = roles.enumerated().compactMap { index, role in
            mask & (1 << index) == 0 ? nil : role
        }
        guard selected.count <= 3 else { return nil }
        return MultiPhotoSupportedDeviceSet(deviceIDs: selected.map(\.rawValue))
    }
    let planner = AdaptiveMultiPhotoCapturePlanner(capability: MultiPhotoCaptureCapability(
        devices: devices,
        supportedSets: sustainableSets
    ))

    for mask in 1..<(1 << roles.count) {
        let requested = roles.enumerated().compactMap { index, role in
            mask & (1 << index) == 0 ? nil : role
        }
        let plan = planner.plan(for: requested)
        let plannedRoles = plan.phases.flatMap(\.roles)

        #expect(Set(plannedRoles) == Set(requested))
        #expect(plannedRoles.count == requested.count)
        #expect(plannedRoles.allSatisfy { requested.contains($0) })
        if requested.count == 4 {
            #expect(plan.strategy == .threePlusOne)
        }
    }
}

@Test func rollingRuntimePlanSeparatesLiveCachedAndRefreshingFeeds() {
    let roles = MultiCameraRole.allCases
    let feeds = roles.map {
        MultiPhotoPreviewFeed(role: $0, deviceID: $0.rawValue, mode: .rotating)
    }
    let plan = MultiPhotoPreviewPlan(
        requestedRoles: roles,
        feeds: feeds,
        isExactAllLive: true,
        policy: .rollingOverlap
    )

    let runtime = plan.runtimePlan(
        activeRoles: [.backWide, .backTelephoto, .front],
        refreshingRole: .front
    )

    #expect(runtime.liveRoles == [.backWide, .backTelephoto])
    #expect(runtime.refreshingRoles == [.front])
    #expect(runtime.cachedRoles == [.backUltraWide])
    #expect(!runtime.isExactAllLive)
}

@Test func rollingRuntimePlanMarksAllEnteringRolesAsRefreshing() {
    let roles = MultiCameraRole.allCases
    let feeds = roles.map {
        MultiPhotoPreviewFeed(role: $0, deviceID: $0.rawValue, mode: .rotating)
    }
    let plan = MultiPhotoPreviewPlan(
        requestedRoles: roles,
        feeds: feeds,
        isExactAllLive: false,
        policy: .rearPinned
    )

    let runtime = plan.runtimePlan(
        activeRoles: [.backUltraWide],
        refreshingRoles: [.backWide, .backTelephoto]
    )

    #expect(runtime.liveRoles == [.backUltraWide])
    #expect(Set(runtime.refreshingRoles) == [.backWide, .backTelephoto])
    #expect(runtime.cachedRoles == [.front])
    #expect(!runtime.isExactAllLive)
}

@Test func panoramaCapabilityDoesNotExposeOrAuthorizeRemovedMode() {
    let capability = CaptureCapability(hasBackCamera: true, supportsPano: true)
    #expect(!capability.availableModes.contains(.pano))
    #expect(!capability.supports(.pano))
    #expect(capability.availableModes.contains(.photo))
    #expect(capability.supports(.photo))
}
