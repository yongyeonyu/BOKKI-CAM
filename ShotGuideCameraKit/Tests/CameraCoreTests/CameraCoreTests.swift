import CoreGraphics
import ImageIO
import XCTest
@testable import CameraCore

final class CameraCoreTests: XCTestCase {
    func testHorizonLevelingPreservesExifOrientation() throws {
        let source = try makeJPEG(orientation: 6)
        let leveled = try XCTUnwrap(HorizonLeveling.level(
            source,
            rollRadians: 12 * .pi / 180,
            outputFormat: .jpeg
        ))

        XCTAssertEqual(imageProperties(source)?[kCGImagePropertyOrientation] as? Int, 6)
        XCTAssertEqual(imageProperties(leveled)?[kCGImagePropertyOrientation] as? Int, 6)
    }

    func testHorizonLevelingCropsOnlyRollBeyondGreenBand() throws {
        let source = try makeJPEG(orientation: 1)
        let withinBand = try XCTUnwrap(HorizonLeveling.level(
            source,
            rollRadians: 1 * .pi / 180,
            outputFormat: .jpeg
        ))
        let beyondBand = try XCTUnwrap(HorizonLeveling.level(
            source,
            rollRadians: 12 * .pi / 180,
            outputFormat: .jpeg
        ))
        let originalSize = try imageSize(source)
        let withinBandSize = try imageSize(withinBand)
        let beyondBandSize = try imageSize(beyondBand)

        // FIX26-1028 (#14): every rotated still is cropped to cover its corners, so a 1° roll
        // trims a few pixels and a 12° roll trims more.
        XCTAssertLessThan(withinBandSize.width, originalSize.width)
        XCTAssertLessThan(withinBandSize.height, originalSize.height)
        XCTAssertLessThan(beyondBandSize.width, withinBandSize.width)
        XCTAssertLessThan(beyondBandSize.height, withinBandSize.height)
    }

    func testREVIEW1130HorizonLevelingWritesCroppedExifDimensions() throws {
        // HEIC keeps the stale EXIF size it is given (the JPEG encoder rewrites it on its own).
        let source = try makeJPEG(
            orientation: 1,
            exif: [kCGImagePropertyExifPixelXDimension: 160, kCGImagePropertyExifPixelYDimension: 120],
            type: "public.heic"
        )
        let leveled = try XCTUnwrap(HorizonLeveling.level(
            source,
            rollRadians: 12 * .pi / 180,
            outputFormat: .heic
        ))
        let size = try imageSize(leveled)
        let exif = try XCTUnwrap(imageProperties(leveled)?[kCGImagePropertyExifDictionary] as? [CFString: Any])
        XCTAssertLessThan(size.width, 160)
        XCTAssertEqual((exif[kCGImagePropertyExifPixelXDimension] as? NSNumber)?.intValue, Int(size.width))
        XCTAssertEqual((exif[kCGImagePropertyExifPixelYDimension] as? NSNumber)?.intValue, Int(size.height))
    }

    func testHorizonLevelingRejectsInvalidInput() {
        XCTAssertNil(HorizonLeveling.level(Data(), rollRadians: 0, outputFormat: .jpeg))
        XCTAssertNil(HorizonLeveling.level(Data(), rollRadians: .infinity, outputFormat: .jpeg))
    }

    func testCapabilityModeOrderAndGates() {
        var capability = CaptureCapability(hasBackCamera: true, supportsCinematic: true, supportsDualCapture: true, supportsDualAspect: true, supportsCreator: true)
        XCTAssertEqual(capability.availableModes, [.cinematic, .video, .creator, .dualCapture, .dualAspect, .photo])
        capability.supportsDualCapture = false
        XCTAssertFalse(capability.availableModes.contains(.dualCapture))
        XCTAssertTrue(capability.supports(.creator))
    }

    func testCaptureContractsRoundTripThroughCodable() throws {
        let start = CaptureClock(nanoseconds: 10_000_000_000)
        let sync = SyncManifest(captureID: "set-1", commonStart: start, streams: [
            StreamTiming(streamID: "front", kind: .video, firstPresentationTimestamp: start, sampleCount: 2),
            StreamTiming(streamID: "back", kind: .video, firstPresentationTimestamp: CaptureClock(nanoseconds: 10_033_000_000), sampleCount: 2)
        ])
        let asset = CaptureAsset(id: "front-movie", kind: .video, url: URL(fileURLWithPath: "/tmp/front.mov"), firstPresentationTimestamp: start)
        let set = CaptureSetManifest(captureID: "set-1", assets: [asset], audioStems: [AudioStemDescriptor(id: "unused-1", role: .unused, assetID: "mic.wav")], synchronization: sync)
        let result = CaptureResult(mode: .dualCapture, assets: [asset], metadata: ["pipeline": "nativeMax"], setManifest: set)
        let copy = try JSONDecoder().decode(CaptureResult.self, from: JSONEncoder().encode(result))
        XCTAssertEqual(copy, result)
        XCTAssertEqual(sync.offset(of: "back"), -33_000_000)
    }

    func testVideoModeClassification() {
        XCTAssertTrue(CameraMode.creator.recordsVideo)
        XCTAssertFalse(CameraMode.dualAspect == .photo)
        XCTAssertFalse(CameraMode.portrait.recordsVideo)
    }

    func testMultiCameraCapabilityMatchesPhysicalRolesOnly() {
        let capability = MultiCameraCapability(
            devices: [
                MultiCameraDevice(id: "back-ultra", role: .backUltraWide),
                MultiCameraDevice(id: "back-wide", role: .backWide),
                MultiCameraDevice(id: "back-tele", role: .backTelephoto),
                MultiCameraDevice(id: "front", role: .front),
                MultiCameraDevice(id: "virtual-triple", role: .backWide, isVirtualDevice: true)
            ],
            supportedSimultaneousDeviceSets: [
                ["back-wide", "front"],
                ["back-ultra", "back-wide", "back-tele"],
                ["virtual-triple", "front"]
            ]
        )

        XCTAssertTrue(capability.supportsSimultaneous(roles: [.backUltraWide, .backWide, .backTelephoto]))
        XCTAssertTrue(capability.supportsSimultaneous(roles: [.front, .backWide]))
        XCTAssertFalse(capability.supportsSimultaneous(roles: MultiCameraRole.allCases))
        XCTAssertFalse(capability.supportsSimultaneous(roles: [.backWide, .backWide]))

        let virtualOnlyCapability = MultiCameraCapability(
            devices: [
                MultiCameraDevice(id: "virtual-triple", role: .backWide, isVirtualDevice: true),
                MultiCameraDevice(id: "front", role: .front)
            ],
            supportedSimultaneousDeviceSets: [["virtual-triple", "front"]]
        )
        XCTAssertFalse(virtualOnlyCapability.supportsSimultaneous(roles: [.backWide, .front]))
    }

    func testFourCameraCapabilityFallsBackToRearThreeThenFront() {
        let capability = MultiCameraCapability(
            devices: [
                MultiCameraDevice(id: "back-ultra", role: .backUltraWide),
                MultiCameraDevice(id: "back-wide", role: .backWide),
                MultiCameraDevice(id: "back-tele", role: .backTelephoto),
                MultiCameraDevice(id: "front", role: .front)
            ],
            supportedSimultaneousDeviceSets: [
                ["back-ultra", "back-wide", "back-tele"],
                ["back-wide", "front"]
            ]
        )

        let plan = MultiPhotoCapturePlanner(capability: capability).plan(for: MultiCameraRole.allCases)
        XCTAssertEqual(plan.kind, .sequential)
        XCTAssertFalse(plan.isExactSimultaneous)
        XCTAssertEqual(plan.reason, "four_camera_simultaneous_set_unavailable")
        XCTAssertEqual(plan.phases.map(\.roles), [
            [.backUltraWide, .backWide, .backTelephoto],
            [.front]
        ])
        XCTAssertEqual(plan.phases.map(\.deviceIDs), [
            ["back-ultra", "back-wide", "back-tele"],
            ["front"]
        ])
    }

    func testFourCameraCapabilityUsesExactSimultaneousPlanWhenAvailable() {
        let devices = MultiCameraRole.allCases.map {
            MultiCameraDevice(id: $0.rawValue, role: $0)
        }
        let capability = MultiCameraCapability(
            devices: devices,
            supportedSimultaneousDeviceSets: [MultiCameraRole.allCases.map(\.rawValue)]
        )

        let plan = MultiPhotoCapturePlanner(capability: capability).plan(for: MultiCameraRole.allCases)
        XCTAssertEqual(plan.kind, .simultaneous)
        XCTAssertTrue(plan.isExactSimultaneous)
        XCTAssertEqual(plan.phases.count, 1)
    }

    func testMultiPhotoTakeManifestRoundTripsTimestampDeltas() throws {
        let commonStart = CaptureClock(nanoseconds: 10_000_000_000)
        let plan = MultiPhotoCapturePlan(
            kind: .sequential,
            phases: [
                MultiPhotoCapturePhase(roles: [.backUltraWide, .backWide, .backTelephoto], deviceIDs: ["u", "w", "t"]),
                MultiPhotoCapturePhase(roles: [.front], deviceIDs: ["f"])
            ],
            isExactSimultaneous: false,
            reason: "four_camera_simultaneous_set_unavailable"
        )
        let rear = MultiPhotoAsset(
            id: "rear-wide-photo",
            role: .backWide,
            deviceID: "w",
            url: URL(fileURLWithPath: "/tmp/rear-wide.heic"),
            captureTimestamp: commonStart,
            commonStart: commonStart
        )
        let frontTimestamp = CaptureClock(nanoseconds: 10_250_000_000)
        let front = MultiPhotoAsset(
            id: "front-photo",
            role: .front,
            deviceID: "f",
            url: URL(fileURLWithPath: "/tmp/front.heic"),
            captureTimestamp: frontTimestamp,
            commonStart: commonStart
        )
        let take = MultiPhotoTake(takeID: "take-1", plan: plan, commonStart: commonStart, assets: [rear, front])
        let copy = try JSONDecoder().decode(MultiPhotoTake.self, from: JSONEncoder().encode(take))

        XCTAssertEqual(copy, take)
        XCTAssertEqual(copy.asset(withID: "front-photo")?.timestampDeltaNanoseconds, 250_000_000)
        XCTAssertEqual(
            copy.asset(withID: "front-photo")?.presentationTimestampDeltaNanoseconds,
            250_000_000
        )
        XCTAssertEqual(
            copy.asset(withID: "front-photo")?.hostTimestampDeltaNanoseconds,
            250_000_000
        )
        XCTAssertEqual(copy.asset(withID: "rear-wide-photo")?.timestampDeltaNanoseconds, 0)
        let manifest: MultiPhotoManifest = copy
        XCTAssertEqual(manifest, take)
    }

    func testMultiPhotoAssetKeepsPresentationAndHostClockDeltasSeparate() throws {
        let asset = MultiPhotoAsset(
            id: "front-photo",
            role: .front,
            deviceID: "front",
            url: URL(fileURLWithPath: "/tmp/front.heic"),
            captureTimestamp: CaptureClock(nanoseconds: 8_010_000_000),
            hostTimestamp: CaptureClock(nanoseconds: 50_090_000_000),
            presentationTimestampDeltaNanoseconds: 10_000_000,
            hostTimestampDeltaNanoseconds: 90_000_000
        )

        let copy = try JSONDecoder().decode(
            MultiPhotoAsset.self,
            from: JSONEncoder().encode(asset)
        )

        XCTAssertEqual(copy.presentationTimestampDeltaNanoseconds, 10_000_000)
        XCTAssertEqual(copy.hostTimestampDeltaNanoseconds, 90_000_000)
        XCTAssertEqual(copy.timestampDeltaNanoseconds, 90_000_000)
    }

    func testMultiPhotoLUTConfigurationIsOneGlobalSnapshot() throws {
        let configuration = MultiPhotoLUTConfiguration(
            identifier: "warm",
            intensity: 0.75,
            version: "v2",
            workingSpace: "sRGB"
        )
        let data = try JSONEncoder().encode(configuration)
        let copy = try JSONDecoder().decode(MultiPhotoLUTConfiguration.self, from: data)

        XCTAssertEqual(copy, configuration)
        XCTAssertEqual(copy.identifier(for: .backUltraWide), "warm")
        XCTAssertEqual(copy.identifier(for: .front), "warm")
        XCTAssertEqual(copy.selection(for: .backWide)?.intensity, 0.75)
        XCTAssertEqual(copy.selections.map(\.identifier), Array(repeating: Optional("warm"), count: 4))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("selections"))
    }

    func testMultiPhotoResolutionContractRoundTripsRequestedAndAppliedDimensions() throws {
        let resolution = MultiPhotoResolutionConfiguration(
            requested: MultiPhotoDimensions(width: 8_064, height: 6_048),
            appliedByRole: [
                .backUltraWide: MultiPhotoDimensions(width: 4_032, height: 3_024),
                .front: MultiPhotoDimensions(width: 4_608, height: 3_456)
            ],
            adjustmentReasons: [
                .backUltraWide: "requested_dimensions_not_supported_by_sensor"
            ]
        )
        let plan = MultiPhotoCapturePlan(
            kind: .sequential,
            phases: [MultiPhotoCapturePhase(roles: [.backUltraWide, .front], deviceIDs: ["u", "f"])],
            isExactSimultaneous: false,
            strategy: .sequential,
            resolution: resolution
        )
        let copy = try JSONDecoder().decode(
            MultiPhotoCapturePlan.self,
            from: JSONEncoder().encode(plan)
        )

        XCTAssertEqual(copy, plan)
        XCTAssertEqual(copy.resolution?.requested?.pixelCount, 8_064 * 6_048)
        XCTAssertEqual(copy.resolution?.appliedDimensions(for: .front), MultiPhotoDimensions(width: 4_608, height: 3_456))
        XCTAssertEqual(
            copy.resolution?.adjustmentReason(for: .backUltraWide),
            "requested_dimensions_not_supported_by_sensor"
        )
    }

    func testAdaptivePlannerChoosesSupportedCaptureStrategiesInPriorityOrder() {
        let devices = MultiCameraRole.allCases.map { MultiCameraDevice(id: $0.rawValue, role: $0) }
        let all = MultiCameraRole.allCases.map(\.rawValue)

        let exact = AdaptiveMultiPhotoCapturePlanner(capability: MultiPhotoCaptureCapability(
            devices: devices,
            supportedSets: [MultiPhotoSupportedDeviceSet(deviceIDs: all, hardwareCost: 0.8, systemPressureCost: 0.7)]
        )).plan(for: MultiCameraRole.allCases)
        XCTAssertEqual(exact.strategy, .fourSimultaneous)
        XCTAssertTrue(exact.isExactSimultaneous)

        let rearThree = AdaptiveMultiPhotoCapturePlanner(capability: MultiPhotoCaptureCapability(
            devices: devices,
            supportedSets: [MultiPhotoSupportedDeviceSet(deviceIDs: ["backUltraWide", "backWide", "backTelephoto"])]
        )).plan(for: MultiCameraRole.allCases)
        XCTAssertEqual(rearThree.strategy, .threePlusOne)
        XCTAssertEqual(rearThree.phases.map(\.roles), [[.backUltraWide, .backWide, .backTelephoto], [.front]])

        let twoByTwo = AdaptiveMultiPhotoCapturePlanner(capability: MultiPhotoCaptureCapability(
            devices: devices,
            supportedSets: [
                MultiPhotoSupportedDeviceSet(deviceIDs: ["backUltraWide", "backWide"]),
                MultiPhotoSupportedDeviceSet(deviceIDs: ["backTelephoto", "front"])
            ]
        )).plan(for: MultiCameraRole.allCases)
        XCTAssertEqual(twoByTwo.strategy, .twoPlusTwo)
        XCTAssertEqual(twoByTwo.phases.count, 2)

        let twoPlusOne = AdaptiveMultiPhotoCapturePlanner(capability: MultiPhotoCaptureCapability(
            devices: devices,
            supportedSets: [MultiPhotoSupportedDeviceSet(deviceIDs: ["backUltraWide", "backWide"])]
        )).plan(for: MultiCameraRole.allCases)
        XCTAssertEqual(twoPlusOne.strategy, .twoPlusOnePlusOne)
        XCTAssertEqual(twoPlusOne.phases.count, 3)

        let sequential = AdaptiveMultiPhotoCapturePlanner(capability: MultiPhotoCaptureCapability(
            devices: devices,
            supportedSets: []
        )).plan(for: MultiCameraRole.allCases)
        XCTAssertEqual(sequential.strategy, .sequential)
        XCTAssertFalse(sequential.isExactSimultaneous)
        XCTAssertEqual(sequential.phases.count, 4)
    }

    func testAdaptivePlannerIgnoresUnsustainableSetAndKeepsActualCosts() {
        let devices = MultiCameraRole.allCases.map { MultiCameraDevice(id: $0.rawValue, role: $0) }
        let plan = AdaptiveMultiPhotoCapturePlanner(capability: MultiPhotoCaptureCapability(
            devices: devices,
            supportedSets: [
                MultiPhotoSupportedDeviceSet(deviceIDs: MultiCameraRole.allCases.map(\.rawValue), hardwareCost: 1.1),
                MultiPhotoSupportedDeviceSet(deviceIDs: ["backUltraWide", "backWide"], hardwareCost: 0.4, systemPressureCost: 0.3)
            ]
        )).plan(for: MultiCameraRole.allCases)

        XCTAssertEqual(plan.strategy, .twoPlusOnePlusOne)
        XCTAssertEqual(plan.phases.first?.hardwareCost, 0.4)
        XCTAssertEqual(plan.phases.first?.systemPressureCost, 0.3)
        XCTAssertEqual(plan.reason, "twoPlusOnePlusOne")
    }

    func testAdaptivePlannerKeepsRolesAndOpaqueDeviceIDsPaired() {
        let devices = [
            MultiCameraDevice(id: "z-ultra", role: .backUltraWide),
            MultiCameraDevice(id: "a-wide", role: .backWide),
            MultiCameraDevice(id: "m-tele", role: .backTelephoto),
            MultiCameraDevice(id: "b-front", role: .front)
        ]
        let plan = AdaptiveMultiPhotoCapturePlanner(capability: MultiPhotoCaptureCapability(
            devices: devices,
            supportedSets: [
                MultiPhotoSupportedDeviceSet(deviceIDs: ["m-tele", "z-ultra", "a-wide"])
            ]
        )).plan(for: MultiCameraRole.allCases)

        XCTAssertEqual(plan.strategy, .threePlusOne)
        XCTAssertEqual(plan.phases[0].roles, [.backUltraWide, .backWide, .backTelephoto])
        XCTAssertEqual(plan.phases[0].deviceIDs, ["z-ultra", "a-wide", "m-tele"])
        XCTAssertEqual(plan.phases[1].roles, [.front])
        XCTAssertEqual(plan.phases[1].deviceIDs, ["b-front"])
    }

    func testAdaptivePlannerPrefersRearSensorsTogetherBeforeFrontCapture() {
        let devices = MultiCameraRole.allCases.map { MultiCameraDevice(id: $0.rawValue, role: $0) }
        let plan = AdaptiveMultiPhotoCapturePlanner(capability: MultiPhotoCaptureCapability(
            devices: devices,
            supportedSets: [
                MultiPhotoSupportedDeviceSet(deviceIDs: ["backUltraWide", "backWide", "backTelephoto"]),
                MultiPhotoSupportedDeviceSet(deviceIDs: ["backUltraWide", "backWide", "front"])
            ]
        )).plan(for: MultiCameraRole.allCases)

        XCTAssertEqual(plan.strategy, .threePlusOne)
        XCTAssertEqual(plan.phases.map(\.roles), [
            [.backUltraWide, .backWide, .backTelephoto],
            [.front]
        ])
    }

    func testMultiPhotoManifestPreservesTakeIDPTSAndRoleLUTs() throws {
        let commonStart = CaptureClock(nanoseconds: 1_000_000_000)
        let plan = MultiPhotoCapturePlan(
            kind: .sequential,
            phases: [MultiPhotoCapturePhase(roles: [.front], deviceIDs: ["front"])],
            isExactSimultaneous: false,
            strategy: .sequential
        )
        let asset = MultiPhotoAsset(
            id: "front-1",
            role: .front,
            deviceID: "front",
            url: URL(fileURLWithPath: "/tmp/front.heic"),
            captureTimestamp: CaptureClock(nanoseconds: 1_250_000_000),
            commonStart: commonStart
        )
        let manifest = MultiPhotoCaptureManifest(
            takeID: "take-1",
            plan: plan,
            commonStart: commonStart,
            phaseTimings: [MultiPhotoPhaseTiming(
                phaseIndex: 0,
                firstCaptureTimestamp: commonStart,
                lastCaptureTimestamp: asset.captureTimestamp,
                actualDurationNanoseconds: 250_000_000
            )],
            assets: [asset],
            lutConfiguration: MultiPhotoLUTConfiguration(selections: [
                MultiPhotoLUTSelection(role: .front, identifier: "front-look", intensity: 0.75)
            ])
        )
        let copy = try JSONDecoder().decode(
            MultiPhotoCaptureManifest.self,
            from: JSONEncoder().encode(manifest)
        )

        XCTAssertEqual(copy, manifest)
        XCTAssertEqual(copy.actualTimestamp(for: .front), asset.captureTimestamp)
        XCTAssertEqual(copy.lutConfiguration.identifier(for: .front), "front-look")
        XCTAssertFalse(copy.isExactSimultaneous)
    }

    func testMultiPhotoManifestSeparatesDerivativesAndProcessingErrors() throws {
        let start = CaptureClock(nanoseconds: 1_000)
        let original = MultiPhotoAsset(
            id: "take-front",
            role: .front,
            deviceID: "front",
            url: URL(string: "memory://take/front")!,
            captureTimestamp: start,
            commonStart: start
        )
        let derivative = MultiPhotoDerivedAsset(
            id: "take-front-lut",
            originalAssetID: original.id,
            role: .front,
            url: URL(string: "memory://take/derived/front")!,
            lutIdentifier: "warm",
            lutIntensity: 0.7,
            byteCount: 12
        )
        let error = MultiPhotoManifestError(
            assetID: "take-wide",
            role: .backWide,
            stage: "lut_derivative",
            message: "unknown LUT"
        )
        let manifest = MultiPhotoCaptureManifest(
            takeID: "take",
            plan: MultiPhotoCapturePlan(kind: .sequential, isExactSimultaneous: false),
            commonStart: start,
            assets: [original],
            lutConfiguration: MultiPhotoLUTConfiguration(selections: [
                MultiPhotoLUTSelection(role: .front, identifier: "warm", intensity: 0.7)
            ]),
            derivedAssets: [derivative],
            errors: [error]
        )
        let copy = try JSONDecoder().decode(
            MultiPhotoCaptureManifest.self,
            from: JSONEncoder().encode(manifest)
        )
        XCTAssertEqual(copy, manifest)
        XCTAssertEqual(copy.assets.count, 1)
        XCTAssertEqual(copy.derivedAssets.first?.originalAssetID, original.id)
        XCTAssertEqual(copy.errors.first?.assetID, "take-wide")
    }

    func testMultiPhotoCompositionContractRoundTripsAndLegacyManifestStaysEmpty() throws {
        let start = CaptureClock(nanoseconds: 1_000)
        let plan = MultiPhotoCapturePlan(
            kind: .simultaneous,
            phases: [MultiPhotoCapturePhase(
                roles: [.backUltraWide, .backWide, .backTelephoto],
                deviceIDs: ["ultra", "wide", "tele"]
            )],
            isExactSimultaneous: true
        )
        let assets = [
            MultiPhotoAsset(id: "ultra", role: .backUltraWide, deviceID: "ultra", url: URL(string: "memory://ultra")!, captureTimestamp: start, commonStart: start),
            MultiPhotoAsset(id: "wide", role: .backWide, deviceID: "wide", url: URL(string: "memory://wide")!, captureTimestamp: start, commonStart: start),
            MultiPhotoAsset(id: "tele", role: .backTelephoto, deviceID: "tele", url: URL(string: "memory://tele")!, captureTimestamp: start, commonStart: start)
        ]
        let composition = MultiPhotoCompositionAsset(
            id: "composition-ultraWide",
            sourceAssetIDs: assets.map(\.id),
            targetFOV: .ultraWide,
            referenceRole: .backUltraWide,
            calibrationVersion: "baseline-v1",
            dimensions: MultiPhotoDimensions(width: 8, height: 6),
            registrationResidualPixels: 0.4,
            confidence: 0.92,
            byteCount: 128
        )
        let manifest = MultiPhotoCaptureManifest(
            takeID: "take-composition",
            plan: plan,
            commonStart: start,
            assets: assets,
            compositionAssets: [composition]
        )
        let copy = try JSONDecoder().decode(
            MultiPhotoCaptureManifest.self,
            from: JSONEncoder().encode(manifest)
        )

        XCTAssertEqual(copy, manifest)
        XCTAssertEqual(copy.compositionAssets?.first?.sourceAssetIDs.count, 3)
        XCTAssertEqual(copy.compositionAssets?.first?.targetFOV, .ultraWide)

        let legacy = MultiPhotoCaptureManifest(
            takeID: "legacy",
            plan: MultiPhotoCapturePlan(kind: .sequential, isExactSimultaneous: false),
            commonStart: start
        )
        let legacyCopy = try JSONDecoder().decode(
            MultiPhotoCaptureManifest.self,
            from: JSONEncoder().encode(legacy)
        )
        XCTAssertNil(legacyCopy.compositionAssets)
    }

    func testFrameDescriptorFactoryProvidesBoundedFourCameraLayouts() {
        let roles = MultiCameraRole.allCases
        let factory = MultiPhotoFrameDescriptorFactory()
        for layout in MultiPhotoViewLayout.allCases {
            let descriptor = factory.make(layout: layout, roles: roles)
            XCTAssertEqual(descriptor.tiles.count, 4)
            for tile in descriptor.tiles {
                XCTAssertGreaterThanOrEqual(tile.rect.x, 0)
                XCTAssertGreaterThanOrEqual(tile.rect.y, 0)
                XCTAssertLessThanOrEqual(tile.rect.x + tile.rect.width, 1)
                XCTAssertLessThanOrEqual(tile.rect.y + tile.rect.height, 1)
            }
        }
        XCTAssertEqual(
            factory.make(layout: .grid2x2, roles: roles).tiles.map(\.rect),
            [
                .init(x: 0, y: 0, width: 0.5, height: 0.5),
                .init(x: 0.5, y: 0, width: 0.5, height: 0.5),
                .init(x: 0, y: 0.5, width: 0.5, height: 0.5),
                .init(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
            ]
        )
        let clamped = MultiPhotoNormalizedRect(x: 0.8, y: 0.9, width: 0.8, height: 0.8)
        XCTAssertEqual(clamped.x + clamped.width, 1)
        XCTAssertEqual(clamped.y + clamped.height, 1)
    }

    func testPreviewPlannerUsesExactFourWayLiveFeedsInRequestedOrder() {
        let roles: [MultiCameraRole] = [.front, .backTelephoto, .backWide, .backUltraWide]
        let devices = roles.map { MultiCameraDevice(id: "device-\($0.rawValue)", role: $0) }
        let capability = MultiPhotoCaptureCapability(
            devices: devices,
            supportedSets: [MultiPhotoSupportedDeviceSet(deviceIDs: devices.map(\.id))]
        )

        let plan = MultiPhotoPreviewPlanner(capability: capability).plan(for: roles)

        XCTAssertTrue(plan.isExactAllLive)
        XCTAssertTrue(plan.isExactFourWayLive)
        XCTAssertEqual(plan.maximumConcurrentLiveRoles, 4)
        XCTAssertEqual(plan.liveRoles, roles)
        XCTAssertTrue(plan.rotatingRoles.isEmpty)
        XCTAssertEqual(plan.feeds.map(\.deviceID), roles.map { "device-\($0.rawValue)" })
    }

    func testPreviewPlannerKeepsBestPhaseLiveAndMarksRemainingRolesRotating() {
        let roles: [MultiCameraRole] = [.front, .backWide, .backUltraWide, .backTelephoto]
        let devices = roles.map { MultiCameraDevice(id: $0.rawValue, role: $0) }
        let capability = MultiPhotoCaptureCapability(
            devices: devices,
            supportedSets: [MultiPhotoSupportedDeviceSet(deviceIDs: ["backUltraWide", "backWide", "backTelephoto"])]
        )

        let plan = MultiPhotoPreviewPlanner(capability: capability).plan(for: roles)

        XCTAssertFalse(plan.isExactAllLive)
        XCTAssertEqual(plan.maximumConcurrentLiveRoles, 3)
        XCTAssertEqual(plan.liveRoles, [.backWide, .backUltraWide, .backTelephoto])
        XCTAssertEqual(plan.rotatingRoles, [.front])
        XCTAssertEqual(plan.rotationPhases, [[.front]])
        XCTAssertEqual(plan.rotatingFeeds.first?.rotationPhaseIndex, 0)
    }

    func testPreviewPlannerDeterministicallyUsesFirstBestPhaseForTwoByTwo() {
        let roles: [MultiCameraRole] = [.backTelephoto, .front, .backUltraWide, .backWide]
        let devices = roles.map { MultiCameraDevice(id: $0.rawValue, role: $0) }
        let capability = MultiPhotoCaptureCapability(
            devices: devices,
            supportedSets: [
                MultiPhotoSupportedDeviceSet(deviceIDs: ["backUltraWide", "backWide"]),
                MultiPhotoSupportedDeviceSet(deviceIDs: ["backTelephoto", "front"])
            ]
        )

        let plan = MultiPhotoPreviewPlanner(capability: capability).plan(for: roles)

        XCTAssertEqual(plan.liveRoles, [.backTelephoto, .front])
        XCTAssertEqual(plan.rotatingRoles, [.backUltraWide, .backWide])
        XCTAssertEqual(plan.rotationPhases, [[.backUltraWide, .backWide]])
        XCTAssertEqual(plan.feeds.map(\.role), roles)
    }

    func testPreviewPlannerUsesOverlappingSetsToKeepSharedFeedsMoving() {
        let roles: [MultiCameraRole] = [.backUltraWide, .backWide, .backTelephoto, .front]
        let devices = roles.map { MultiCameraDevice(id: $0.rawValue, role: $0) }
        let capability = MultiPhotoCaptureCapability(
            devices: devices,
            supportedSets: [
                MultiPhotoSupportedDeviceSet(deviceIDs: ["backUltraWide", "backWide", "backTelephoto"]),
                MultiPhotoSupportedDeviceSet(deviceIDs: ["backUltraWide", "backWide", "front"])
            ]
        )

        let plan = MultiPhotoPreviewPlanner(capability: capability).plan(for: roles)

        XCTAssertEqual(plan.liveRoles, [.backUltraWide, .backWide, .backTelephoto])
        XCTAssertEqual(plan.rotatingRoles, [.front])
        XCTAssertEqual(plan.rotationPhases, [[.backUltraWide, .backWide, .front]])
    }

    func testRearPinnedPreviewKeepsRearThreeLiveAndFrontRefreshable() {
        let roles: [MultiCameraRole] = [.backUltraWide, .backWide, .backTelephoto, .front]
        let rearRoles: [MultiCameraRole] = [.backUltraWide, .backWide, .backTelephoto]
        let devices = roles.map { MultiCameraDevice(id: $0.rawValue, role: $0) }
        let capability = MultiPhotoCaptureCapability(
            devices: devices,
            supportedSets: [
                MultiPhotoSupportedDeviceSet(
                    deviceIDs: rearRoles.map(\.rawValue)
                ),
                MultiPhotoSupportedDeviceSet(deviceIDs: [MultiCameraRole.front.rawValue])
            ]
        )

        let plan = MultiPhotoPreviewPlanner(capability: capability)
            .plan(for: roles, policy: .rearPinned)

        XCTAssertTrue(plan.isRearPinned)
        XCTAssertEqual(plan.pinnedRoles, rearRoles)
        XCTAssertEqual(plan.liveRoles, rearRoles)
        XCTAssertTrue(plan.cachedRoles.isEmpty)
        XCTAssertEqual(plan.rotatingRoles, [MultiCameraRole.front])
        XCTAssertEqual(plan.rotationPhases, [[MultiCameraRole.front]])
        XCTAssertTrue(plan.canRefreshFrontPreview)
    }

    func testRearPinnedPreviewCachesUnsupportedRearRoleInsteadOfCyclingIt() {
        let roles: [MultiCameraRole] = [.backTelephoto, .front, .backUltraWide, .backWide]
        let devices = roles.map { MultiCameraDevice(id: $0.rawValue, role: $0) }
        let capability = MultiPhotoCaptureCapability(
            devices: devices,
            supportedSets: [
                MultiPhotoSupportedDeviceSet(deviceIDs: ["backUltraWide", "backWide"]),
                MultiPhotoSupportedDeviceSet(deviceIDs: ["backTelephoto", "front"])
            ]
        )

        let plan = MultiPhotoPreviewPlanner(capability: capability)
            .plan(for: roles, policy: .rearPinned)

        XCTAssertEqual(plan.liveRoles, [.backUltraWide, .backWide])
        XCTAssertEqual(plan.cachedRoles, [.backTelephoto])
        XCTAssertEqual(plan.rotatingRoles, [.front])
        XCTAssertEqual(plan.rotationPhases, [[.front]])
        XCTAssertEqual(plan.pinnedRoles, [.backTelephoto, .backUltraWide, .backWide])
    }

    func testRearOnlyPreviewRefreshesEveryRearRoleWhenTheBasePhaseIsSingleSensor() {
        let roles: [MultiCameraRole] = [.backUltraWide, .backWide, .backTelephoto]
        let devices = roles.map { MultiCameraDevice(id: $0.rawValue, role: $0) }
        let capability = MultiPhotoCaptureCapability(
            devices: devices,
            supportedSets: [
                MultiPhotoSupportedDeviceSet(
                    deviceIDs: [MultiCameraRole.backUltraWide.rawValue]
                )
            ]
        )

        let plan = MultiPhotoPreviewPlanner(capability: capability)
            .plan(for: roles, policy: .rearPinned)

        XCTAssertEqual(plan.liveRoles, [.backUltraWide])
        XCTAssertTrue(plan.cachedRoles.isEmpty)
        XCTAssertEqual(plan.rotatingRoles, [.backWide, .backTelephoto])
        XCTAssertEqual(plan.rotationPhases, [[.backWide], [.backTelephoto]])
        XCTAssertEqual(plan.reason, "rear_pinned_rear_refresh")
    }

    func testPreviewPlannerRejectsDuplicatesAndUnboundRolesSafely() {
        let capability = MultiPhotoCaptureCapability(
            devices: [MultiCameraDevice(id: "front", role: .front)],
            supportedSets: []
        )
        let planner = MultiPhotoPreviewPlanner(capability: capability)

        let duplicate = planner.plan(for: [.front, .front])
        XCTAssertFalse(duplicate.isAvailable)
        XCTAssertEqual(duplicate.reason, "duplicate_requested_roles")
        XCTAssertTrue(duplicate.feeds.isEmpty)

        let unavailable = planner.plan(for: [.front, .backWide])
        XCTAssertFalse(unavailable.isAvailable)
        XCTAssertEqual(unavailable.unavailableRoles, [.backWide])
        XCTAssertEqual(unavailable.reason, "requested_role_device_unavailable")
        XCTAssertTrue(unavailable.feeds.isEmpty)
    }

    func testPreviewPlannerPreservesDeviceIDFromSupportedSetForDuplicateRoleCandidates() {
        let capability = MultiPhotoCaptureCapability(
            devices: [
                MultiCameraDevice(id: "wide-default", role: .backWide),
                MultiCameraDevice(id: "wide-supported", role: .backWide),
                MultiCameraDevice(id: "front-supported", role: .front)
            ],
            supportedSets: [
                MultiPhotoSupportedDeviceSet(
                    deviceIDs: ["wide-supported", "front-supported"]
                )
            ]
        )

        let plan = MultiPhotoPreviewPlanner(capability: capability)
            .plan(for: [.backWide, .front])

        XCTAssertTrue(plan.isAvailable)
        XCTAssertEqual(plan.feeds.map(\.deviceID), ["wide-supported", "front-supported"])
    }

    func testPreviewPlanRejectsDuplicateDeviceBindings() {
        let plan = MultiPhotoPreviewPlan(
            requestedRoles: [.backWide, .front],
            feeds: [
                MultiPhotoPreviewFeed(role: .backWide, deviceID: "same-device", mode: .live),
                MultiPhotoPreviewFeed(role: .front, deviceID: "same-device", mode: .rotating)
            ],
            isExactAllLive: false
        )

        XCTAssertFalse(plan.isAvailable)
    }

    private func makeJPEG(orientation: Int, exif: [CFString: Any]? = nil, type: String = "public.jpeg") throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 160,
            height: 120,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let image = try XCTUnwrap(context.makeImage())
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            output,
            type as CFString,
            1,
            nil
        ))
        var properties: [CFString: Any] = [kCGImagePropertyOrientation: orientation]
        if let exif { properties[kCGImagePropertyExifDictionary] = exif }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }

    private func imageSize(_ data: Data) throws -> CGSize {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return CGSize(width: image.width, height: image.height)
    }

    private func imageProperties(_ data: Data) -> [CFString: Any]? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    }
}
