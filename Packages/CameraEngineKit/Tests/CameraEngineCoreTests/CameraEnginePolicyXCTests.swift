// PKGTEST1112: host-runnable XCTest coverage for the platform-neutral parts of
// CameraEngineCore that the swift-testing file next to this one does not reach:
// sensor clamping and lens selection, registry normalisation and role lookup,
// the resource gate's tier/limit arithmetic, catalog validation branches, and
// Codable round-trips. Nothing here touches AVFoundation.
import CameraContracts
import Foundation
import XCTest
@testable import CameraEngineCore

// MARK: - SensorCapabilitySnapshot

final class SensorCapabilitySnapshotXCTests: XCTestCase {
    func testInitSanitisesRangesAndFrameRates() {
        let snapshot = SensorCapabilitySnapshot(
            capability: CaptureCapability(),
            minimumExposureEV: 3,
            maximumExposureEV: -2,
            minimumZoomFactor: 0.5,
            maximumZoomFactor: 4,
            supportedFrameRates: [60, .nan, -1, 0, 24, .infinity, 30],
            maximumWidth: -10,
            maximumHeight: -1
        )
        // A reversed exposure pair is reordered rather than producing an empty range.
        XCTAssertEqual(snapshot.minimumExposureEV, -2)
        XCTAssertEqual(snapshot.maximumExposureEV, 3)
        // Zoom below 1x is not a real device factor.
        XCTAssertEqual(snapshot.minimumZoomFactor, 1)
        XCTAssertEqual(snapshot.maximumZoomFactor, 4)
        XCTAssertEqual(snapshot.supportedFrameRates, [24, 30, 60])
        XCTAssertEqual(snapshot.maximumWidth, 0)
        XCTAssertEqual(snapshot.maximumHeight, 0)
    }

    func testZoomRangeIsAlwaysOrderedForAnyInputPair() {
        for minimum in [-1.0, 0, 0.5, 1, 2, 10] {
            for maximum in [-1.0, 0, 0.5, 1, 2, 10] {
                let snapshot = SensorCapabilitySnapshot(
                    capability: CaptureCapability(),
                    minimumZoomFactor: minimum,
                    maximumZoomFactor: maximum
                )
                XCTAssertGreaterThanOrEqual(snapshot.minimumZoomFactor, 1, "\(minimum)...\(maximum)")
                XCTAssertGreaterThanOrEqual(
                    snapshot.maximumZoomFactor, snapshot.minimumZoomFactor, "\(minimum)...\(maximum)"
                )
            }
        }
    }

    func testClampedPullsOutOfRangeSettingsToTheNearestSupportedValue() {
        let snapshot = SensorCapabilitySnapshot(
            capability: Self.fullCapability,
            minimumExposureEV: -2,
            maximumExposureEV: 2,
            minimumZoomFactor: 1,
            maximumZoomFactor: 5,
            supportedFrameRates: [24, 30, 60],
            maximumWidth: 1920,
            maximumHeight: 1080
        )
        let high = snapshot.clamped(
            CaptureSettings(zoomFactor: 12, exposureEV: 8, frameRate: 50, width: 3840, height: 2160)
        )
        XCTAssertEqual(high.zoomFactor, 5)
        XCTAssertEqual(high.exposureEV, 2)
        XCTAssertEqual(high.frameRate, 60)
        XCTAssertEqual(high.width, 1920)
        XCTAssertEqual(high.height, 1080)

        let low = snapshot.clamped(
            CaptureSettings(zoomFactor: 0.5, exposureEV: -8, frameRate: 1, width: 1280, height: 720)
        )
        XCTAssertEqual(low.zoomFactor, 1)
        XCTAssertEqual(low.exposureEV, -2)
        XCTAssertEqual(low.frameRate, 24)
        // Smaller-than-maximum sizes are never enlarged.
        XCTAssertEqual(low.width, 1280)
        XCTAssertEqual(low.height, 720)
    }

    func testClampedLeavesUnknownLimitsAlone() {
        // No observed frame rates and no observed maximum size: the request
        // must pass through instead of collapsing to 0.
        let snapshot = SensorCapabilitySnapshot(
            capability: Self.fullCapability,
            supportedFrameRates: [],
            maximumWidth: 0,
            maximumHeight: 0
        )
        let settings = CaptureSettings(frameRate: 48, width: 3840, height: 2160)
        let clamped = snapshot.clamped(settings)
        XCTAssertNil(snapshot.nearestFrameRate(to: 48))
        XCTAssertEqual(clamped.frameRate, 48)
        XCTAssertEqual(clamped.width, 3840)
        XCTAssertEqual(clamped.height, 2160)
    }

    func testNearestFrameRateIsDeterministicOnATie() {
        let snapshot = SensorCapabilitySnapshot(
            capability: CaptureCapability(),
            supportedFrameRates: [30, 24]
        )
        // 27 is equally far from 24 and 30; the answer must not depend on input order.
        XCTAssertEqual(snapshot.nearestFrameRate(to: 27), 24)
        XCTAssertEqual(snapshot.nearestFrameRate(to: 27.01), 30)
        XCTAssertEqual(snapshot.nearestFrameRate(to: -100), 24)
        XCTAssertEqual(snapshot.nearestFrameRate(to: 10_000), 30)
    }

    func testClampedDowngradesOnlyUnsupportedFeatures() {
        let request = CaptureSettings(
            photoCodec: .raw,
            videoCodec: .proRes422,
            hdrEnabled: true,
            stabilizationEnabled: true,
            includeAudio: true
        )

        let bare = SensorCapabilitySnapshot(capability: CaptureCapability()).clamped(request)
        XCTAssertEqual(bare.photoCodec, .heif)
        XCTAssertEqual(bare.videoCodec, .hevc)
        XCTAssertFalse(bare.hdrEnabled)
        XCTAssertFalse(bare.stabilizationEnabled)
        XCTAssertFalse(bare.includeAudio)

        let full = SensorCapabilitySnapshot(capability: Self.fullCapability).clamped(request)
        XCTAssertEqual(full.photoCodec, .raw)
        XCTAssertEqual(full.videoCodec, .proRes422)
        XCTAssertTrue(full.hdrEnabled)
        XCTAssertTrue(full.stabilizationEnabled)
        XCTAssertTrue(full.includeAudio)

        // Codecs that need no special capability are never rewritten.
        let plain = SensorCapabilitySnapshot(capability: CaptureCapability()).clamped(
            CaptureSettings(photoCodec: .jpeg, videoCodec: .h264, hdrEnabled: false,
                            stabilizationEnabled: false, includeAudio: false)
        )
        XCTAssertEqual(plain.photoCodec, .jpeg)
        XCTAssertEqual(plain.videoCodec, .h264)
    }

    func testClampedIsIdempotentAndKeepsUnrelatedFields() {
        let snapshot = SensorCapabilitySnapshot(
            capability: CaptureCapability(supportsHDR: true),
            minimumExposureEV: -1,
            maximumExposureEV: 1,
            maximumZoomFactor: 2,
            supportedFrameRates: [30],
            maximumWidth: 1280,
            maximumHeight: 720
        )
        let request = CaptureSettings(
            position: .front, lensID: "lens-7", zoomFactor: 9, exposureEV: -9, focusPosition: 0.4,
            frameRate: 240, width: 4032, height: 3024, photoCodec: .raw, videoCodec: .proRes422,
            saveToPhotos: false
        )
        let once = snapshot.clamped(request)
        XCTAssertEqual(snapshot.clamped(once), once)
        XCTAssertEqual(once.position, .front)
        XCTAssertEqual(once.lensID, "lens-7")
        XCTAssertEqual(once.focusPosition, 0.4)
        XCTAssertFalse(once.saveToPhotos)
        XCTAssertTrue(once.hdrEnabled)
    }

    private static let fullCapability = CaptureCapability(
        supportsRAW: true,
        supportsProRes: true,
        supportsHDR: true,
        supportsAudio: true,
        supportsVideoStabilization: true
    )
}

// MARK: - SensorConfigurationPlanner

final class SensorConfigurationPlannerXCTests: XCTestCase {
    private let lenses = [
        CameraLens(id: "front-1", position: .front, kind: .trueDepth),
        CameraLens(id: "back-uw", position: .back, kind: .ultraWide),
        CameraLens(id: "back-w", position: .back, kind: .wide)
    ]

    func testDefaultLensIsTheFirstOneAtTheRequestedPosition() throws {
        let planner = SensorConfigurationPlanner()
        XCTAssertEqual(try planner.selectLens(id: nil, position: .back, from: lenses).id, "back-uw")
        XCTAssertEqual(try planner.selectLens(id: nil, position: .front, from: lenses).id, "front-1")
        XCTAssertEqual(try planner.selectLens(id: "back-w", position: .back, from: lenses).id, "back-w")
    }

    func testMissingPositionAndUnknownLensAreDistinctErrors() {
        let planner = SensorConfigurationPlanner()
        XCTAssertThrowsError(try planner.selectLens(id: nil, position: .back, from: [])) {
            XCTAssertEqual($0 as? SensorSelectionError, .noLens(position: .back))
        }
        XCTAssertThrowsError(
            try planner.selectLens(id: "back-w", position: .front, from: [lenses[1], lenses[2]])
        ) {
            // No front lens at all wins over the ID lookup.
            XCTAssertEqual($0 as? SensorSelectionError, .noLens(position: .front))
        }
        XCTAssertThrowsError(try planner.selectLens(id: "nope", position: .back, from: lenses)) {
            XCTAssertEqual($0 as? SensorSelectionError, .unknownLens("nope"))
        }
    }

    func testALensIDFromTheOtherPositionIsNotSelectable() {
        // A stale back-lens ID must not silently hand back a front lens or vice versa.
        XCTAssertThrowsError(
            try SensorConfigurationPlanner().selectLens(id: "back-w", position: .front, from: lenses)
        ) {
            XCTAssertEqual($0 as? SensorSelectionError, .unknownLens("back-w"))
        }
    }
}

// MARK: - SensorRegistry

final class SensorRegistryXCTests: XCTestCase {
    func testDescriptorSanitisesNumericFacts() {
        let descriptor = makeDescriptor(
            id: "x", minimumFrameRate: -5, maximumFrameRate: -1,
            maximumWidth: -1920, maximumHeight: -1080, maximumPhotoWidth: -1, maximumPhotoHeight: -1
        )
        XCTAssertEqual(descriptor.minimumFrameRate, 0)
        XCTAssertEqual(descriptor.maximumFrameRate, 0)
        XCTAssertEqual(descriptor.maximumWidth, 0)
        XCTAssertEqual(descriptor.maximumPhotoHeight, 0)
        XCTAssertFalse(descriptor.hasObservedVideoCapability)

        // A maximum below the minimum is raised, never left inverted.
        let inverted = makeDescriptor(id: "y", minimumFrameRate: 60, maximumFrameRate: 30)
        XCTAssertEqual(inverted.minimumFrameRate, 60)
        XCTAssertEqual(inverted.maximumFrameRate, 60)
    }

    func testDescriptorFormatOrderDoesNotDependOnDiscoveryOrder() {
        let formats = [
            VideoFormat(id: "b", width: 1920, height: 1080, minimumFrameRate: 1, maximumFrameRate: 60, supportsHDR: true),
            VideoFormat(id: "b", width: 1920, height: 1080, minimumFrameRate: 1, maximumFrameRate: 60, supportsHDR: false),
            VideoFormat(id: "a", width: 3840, height: 2160, minimumFrameRate: 1, maximumFrameRate: 30, supportsHDR: false),
            VideoFormat(id: "b", width: 1280, height: 720, minimumFrameRate: 1, maximumFrameRate: 240, supportsHDR: false),
            VideoFormat(id: "b", width: 1920, height: 1080, minimumFrameRate: 1, maximumFrameRate: 30, supportsHDR: false)
        ]
        let forward = makeDescriptor(id: "cam", formats: formats)
        let backward = makeDescriptor(id: "cam", formats: formats.reversed())
        XCTAssertEqual(forward, backward)
        XCTAssertEqual(forward.formats.count, formats.count)
        XCTAssertEqual(forward.formats.first?.id, "a")
        // Same id and size: the lower frame-rate ceiling first, then SDR before HDR.
        XCTAssertEqual(
            forward.formats.filter { $0.width == 1920 }.map { "\($0.maximumFrameRate)-\($0.supportsHDR)" },
            ["30.0-false", "60.0-false", "60.0-true"]
        )
        XCTAssertTrue(forward.hasObservedVideoCapability)
    }

    func testDescriptorCodableRoundTripAndLegacyPayloadWithoutFormats() throws {
        let original = makeDescriptor(
            id: "cam", supportsHDR: true, supportsDepth: true, supportsMultiCam: true,
            formats: [VideoFormat(id: "f", width: 1920, height: 1080, minimumFrameRate: 24, maximumFrameRate: 60, supportsHDR: true)]
        )
        let decoded = try JSONDecoder().decode(
            SensorRegistryDescriptor.self, from: JSONEncoder().encode(original)
        )
        XCTAssertEqual(decoded, original)

        // Records written before `formats` existed still decode, and decoding
        // goes through the same sanitising initialiser as live discovery.
        let legacy = """
        {"id":"old","position":"back","sensorKind":"wide","deviceType":"builtInWideAngleCamera",
         "isVirtualDevice":false,"minimumFrameRate":-3,"maximumFrameRate":30,
         "maximumWidth":-1,"maximumHeight":1080,"maximumPhotoWidth":4032,"maximumPhotoHeight":3024,
         "supportsHDR":false,"supportsDepth":false,"supportsMultiCam":true}
        """
        let old = try JSONDecoder().decode(SensorRegistryDescriptor.self, from: Data(legacy.utf8))
        XCTAssertEqual(old.formats, [])
        XCTAssertEqual(old.minimumFrameRate, 0)
        XCTAssertEqual(old.maximumWidth, 0)
        XCTAssertFalse(old.hasObservedVideoCapability)
        XCTAssertEqual(old.runtimeRole, .backWide)
    }

    func testRuntimeRoleForBackSensorsIsCaseInsensitiveAndRejectsUnknownKinds() {
        XCTAssertEqual(makeDescriptor(id: "1", position: "Back", sensorKind: "UltraWide").runtimeRole, .backUltraWide)
        XCTAssertEqual(makeDescriptor(id: "2", position: "BACK", sensorKind: "Telephoto").runtimeRole, .backTelephoto)
        XCTAssertEqual(makeDescriptor(id: "3", position: "back", sensorKind: "wide").runtimeRole, .backWide)
        XCTAssertNil(makeDescriptor(id: "4", position: "back", sensorKind: "LiDAR").runtimeRole)
        XCTAssertNil(makeDescriptor(id: "5", position: "back", sensorKind: "TrueDepth").runtimeRole)
        XCTAssertNil(makeDescriptor(id: "6", position: "unspecified", sensorKind: "wide").runtimeRole)
        XCTAssertNil(makeDescriptor(id: "7", position: "front", sensorKind: "telephoto").runtimeRole)
        // A virtual aggregate never takes a physical role, whatever it claims to be.
        XCTAssertNil(makeDescriptor(id: "8", position: "back", sensorKind: "wide", isVirtualDevice: true).runtimeRole)
    }

    func testSnapshotNormalisesDescriptorAndSetOrdering() {
        let snapshot = SensorRegistrySnapshot(
            generation: 7,
            descriptors: [
                makeDescriptor(id: "w", sensorKind: "wide", supportsMultiCam: true),
                makeDescriptor(id: "f", position: "front", sensorKind: "front", supportsMultiCam: true),
                makeDescriptor(id: "u", sensorKind: "ultraWide", supportsMultiCam: true)
            ],
            supportedMultiCameraSets: [["w", "u"], [], ["u", "w"], ["w", "f"], ["f", "w"]]
        )
        XCTAssertEqual(snapshot.descriptors.map(\.id), ["f", "u", "w"])
        // Member order and duplicates in the reported sets carry no meaning.
        XCTAssertEqual(snapshot.supportedMultiCameraSets, [["f", "w"], ["u", "w"]])
        XCTAssertEqual(snapshot.physicalSupportedMultiCameraSets, [["f", "w"], ["u", "w"]])
        XCTAssertEqual(
            snapshot.readbackValue,
            "generation=7;sensors=3;physical=3;virtual=0;multicam_sets=2;physical_ids=f,u,w"
        )
    }

    func testDeviceIDsFollowTheRequestedRoleOrderAndNeedAnExactSet() {
        let snapshot = SensorRegistrySnapshot(
            generation: 1,
            descriptors: [
                makeDescriptor(id: "a-tele", sensorKind: "telephoto", supportsMultiCam: true),
                makeDescriptor(id: "b-wide", sensorKind: "wide", supportsMultiCam: true),
                makeDescriptor(id: "c-ultra", sensorKind: "ultraWide", supportsMultiCam: true),
                makeDescriptor(id: "d-front", position: "front", sensorKind: "TrueDepth", supportsMultiCam: true)
            ],
            supportedMultiCameraSets: [
                ["b-wide", "d-front"],
                ["a-tele", "b-wide", "c-ultra"]
            ]
        )
        // IDs come back in the caller's role order, not in sorted-ID order.
        XCTAssertEqual(snapshot.deviceIDs(for: [.front, .backWide]), ["d-front", "b-wide"])
        XCTAssertEqual(snapshot.deviceIDs(for: [.backWide, .front]), ["b-wide", "d-front"])
        XCTAssertEqual(
            snapshot.deviceIDs(for: [.backUltraWide, .backWide, .backTelephoto]),
            ["c-ultra", "b-wide", "a-tele"]
        )
        // A triple set does not imply any of its pairs, and a pair does not
        // extend to a triple: the system reports each combination explicitly.
        XCTAssertNil(snapshot.deviceIDs(for: [.backWide, .backUltraWide]))
        XCTAssertFalse(snapshot.supportsMultiCamera(roles: [.backWide, .backTelephoto, .front]))
        // Degenerate requests.
        XCTAssertNil(snapshot.deviceIDs(for: []))
        XCTAssertEqual(snapshot.supportedMultiCameraSets(for: [.front, .front]), [])
        XCTAssertFalse(snapshot.supportsMultiCamera(roles: [.backWide]))
    }

    func testSetsWithANonMultiCamOrUnknownMemberAreNotUsable() {
        let snapshot = SensorRegistrySnapshot(
            generation: 1,
            descriptors: [
                makeDescriptor(id: "wide", sensorKind: "wide", supportsMultiCam: true),
                makeDescriptor(id: "front", position: "front", sensorKind: "front", supportsMultiCam: false),
                makeDescriptor(id: "ultra", sensorKind: "ultraWide", supportsMultiCam: true),
                makeDescriptor(id: "lidar", sensorKind: "LiDAR", supportsMultiCam: true)
            ],
            supportedMultiCameraSets: [
                ["wide", "front"],       // member cannot run in a MultiCam session
                ["wide", "ghost"],       // stale ID
                ["wide", "lidar"],       // member has no camera role
                ["wide", "wide"],        // repeated member
                ["ultra", "wide"]
            ]
        )
        XCTAssertEqual(snapshot.physicalSupportedMultiCameraSets, [["ultra", "wide"]])
        XCTAssertNil(snapshot.deviceIDs(for: [.backWide, .front]))
        XCTAssertEqual(snapshot.deviceIDs(for: [.backWide, .backUltraWide]), ["wide", "ultra"])
        XCTAssertEqual(snapshot.descriptor(for: "lidar")?.id, "lidar")
        XCTAssertNil(snapshot.descriptor(for: "ghost"))
    }

    func testEmptyRegistryAnswersEveryQueryWithNothing() throws {
        let empty = SensorRegistrySnapshot(generation: 0, descriptors: [])
        XCTAssertEqual(empty.physicalSensorIDs, [])
        XCTAssertNil(empty.descriptor(for: .backWide))
        XCTAssertEqual(empty.physicalSupportedMultiCameraSets, [])
        XCTAssertFalse(empty.supportsMultiCamera(roles: [.backWide, .front]))

        let resolved = DeviceCapabilityCatalog(schemaVersion: 2, profiles: [])
            .resolvedCapability(machineIdentifier: "iPhone99,9", sensorRegistry: empty)
        XCTAssertEqual(resolved.cameras, [])
        XCTAssertEqual(resolved.supportedCaptureProfiles, [])
        XCTAssertFalse(resolved.supportsMultiCam)
        XCTAssertTrue(resolved.isRuntimeOnly)
        XCTAssertEqual(
            resolved.resolutionReadback(for: .front),
            "role=front;available=false;reason=missing_runtime_physical_sensor"
        )

        let decoded = try JSONDecoder().decode(
            SensorRegistrySnapshot.self, from: JSONEncoder().encode(empty)
        )
        XCTAssertEqual(decoded, empty)
    }
}

// MARK: - Resolved capability

final class ResolvedCapabilityXCTests: XCTestCase {
    func testMaximumVideoSizeComesFromTheLargestObservedFormat() {
        let descriptor = makeDescriptor(
            id: "wide",
            maximumFrameRate: 240,
            maximumWidth: 9999,
            maximumHeight: 9999,
            formats: [
                VideoFormat(id: "hd240", width: 1920, height: 1080, minimumFrameRate: 1, maximumFrameRate: 240, supportsHDR: false),
                VideoFormat(id: "uhd30", width: 3840, height: 2160, minimumFrameRate: 1, maximumFrameRate: 30, supportsHDR: false),
                VideoFormat(id: "uhd60", width: 3840, height: 2160, minimumFrameRate: 1, maximumFrameRate: 60, supportsHDR: true)
            ]
        )
        let camera = ResolvedCameraCapability(role: .backWide, descriptor: descriptor)
        // The descriptor-level summary is ignored once real formats exist, and
        // the reported frame rate belongs to the largest format, not the
        // fastest small one (so 4K is never advertised at 240 fps).
        XCTAssertEqual(camera.maximumWidth, 3840)
        XCTAssertEqual(camera.maximumHeight, 2160)
        XCTAssertEqual(camera.maximumFrameRate, 60)
        XCTAssertEqual(camera.maximumVideoFormat?.id, "uhd60")
    }

    func testDescriptorSummaryIsUsedOnlyWhenNoFormatWasObserved() {
        let camera = ResolvedCameraCapability(
            role: .backWide,
            descriptor: makeDescriptor(id: "wide", maximumFrameRate: 60, maximumWidth: 1920, maximumHeight: 1080)
        )
        XCTAssertNil(camera.maximumVideoFormat)
        XCTAssertEqual(camera.maximumWidth, 1920)
        XCTAssertEqual(camera.maximumFrameRate, 60)
        XCTAssertTrue(camera.hasObservedVideoCapability)
        XCTAssertTrue(camera.resolutionReadbackValue.contains("video=none"))
    }

    func testHDRFormatsRequireTheDeviceLevelFlagAsWell() {
        let formats = [
            VideoFormat(id: "sdr", width: 1920, height: 1080, minimumFrameRate: 1, maximumFrameRate: 30, supportsHDR: false),
            VideoFormat(id: "hdr", width: 1920, height: 1080, minimumFrameRate: 1, maximumFrameRate: 30, supportsHDR: true)
        ]
        let off = ResolvedCameraCapability(
            role: .backWide, descriptor: makeDescriptor(id: "w", supportsHDR: false, formats: formats)
        )
        let on = ResolvedCameraCapability(
            role: .backWide, descriptor: makeDescriptor(id: "w", supportsHDR: true, formats: formats)
        )
        XCTAssertEqual(off.hdrFormats, [])
        XCTAssertEqual(on.hdrFormats.map(\.id), ["hdr"])
    }

    func testCaptureProfilesGrowWithTheObservedHardware() {
        let catalog = DeviceCapabilityCatalog(schemaVersion: 2, profiles: [])
        func profiles(_ descriptors: [SensorRegistryDescriptor], _ sets: [[String]]) -> [String] {
            catalog.resolvedCapability(
                machineIdentifier: "iPhone99,9",
                sensorRegistry: SensorRegistrySnapshot(
                    generation: 1, descriptors: descriptors, supportedMultiCameraSets: sets
                )
            ).supportedCaptureProfiles
        }
        let photoOnly = makeDescriptor(
            id: "w", sensorKind: "wide", maximumWidth: 0, maximumHeight: 0, supportsMultiCam: true
        )
        let wide = makeDescriptor(id: "w", sensorKind: "wide", supportsMultiCam: true)
        let ultra = makeDescriptor(id: "u", sensorKind: "ultraWide", supportsMultiCam: true)
        let tele = makeDescriptor(id: "t", sensorKind: "telephoto", supportsMultiCam: true)

        XCTAssertEqual(profiles([photoOnly], []), ["photo"])
        XCTAssertEqual(profiles([wide], []), ["photo", "video"])
        // A single-member "set" is not simultaneous capture.
        XCTAssertEqual(profiles([wide, ultra], [["w"]]), ["photo", "video"])
        XCTAssertEqual(profiles([wide, ultra], [["w", "u"]]), ["photo", "video", "dual"])
        XCTAssertEqual(
            profiles([wide, ultra, tele], [["w", "u", "t"]]),
            ["photo", "video", "dual", "multiPhoto"]
        )
    }

    func testResolutionCarriesGenerationAndRuntimeOnlyStatus() throws {
        let verified = makeProfile(
            profileID: "p", machineIdentifiers: ["iPhone50,1"],
            verificationStatus: .verified, verificationEvidence: ["   ", "device log 2026-11-01"]
        )
        let blankEvidence = makeProfile(
            profileID: "q", machineIdentifiers: ["iPhone50,2"],
            verificationStatus: .verified, verificationEvidence: [" ", "\n"]
        )
        let catalog = DeviceCapabilityCatalog(schemaVersion: 2, profiles: [verified, blankEvidence])
        let registry = SensorRegistrySnapshot(
            generation: 42, descriptors: [makeDescriptor(id: "w", sensorKind: "wide")]
        )

        let known = catalog.resolvedCapability(machineIdentifier: "iPhone50,1", sensorRegistry: registry)
        XCTAssertEqual(known.sensorGeneration, 42)
        XCTAssertFalse(known.isRuntimeOnly)
        XCTAssertTrue(known.verifiedJSONMetadataAvailable)
        // The profile lists three roles; only the one the registry saw is resolved.
        XCTAssertEqual(known.roles, [.backWide])

        // "Verified" with only whitespace evidence does not count as verified metadata.
        let weak = catalog.resolvedCapability(machineIdentifier: "iPhone50,2", sensorRegistry: registry)
        XCTAssertFalse(weak.verifiedJSONMetadataAvailable)

        let roundTripped = try JSONDecoder().decode(
            ResolvedDeviceCapability.self, from: JSONEncoder().encode(known)
        )
        XCTAssertEqual(roundTripped, known)
    }
}

// MARK: - Resource gate

final class ResourceFeatureGateXCTests: XCTestCase {
    private let megabyte = UInt64(1_024 * 1_024)

    func testNominalDeviceKeepsEveryFeature() {
        let plan = ResourceFeatureGate.plan(snapshot: makeSnapshot(), profile: makeProfile(resourceClass: "pro"))
        XCTAssertEqual(plan.tier, .maximum)
        XCTAssertEqual(plan.allowedFeatures, Set(ResourceFeature.allCases))
        XCTAssertEqual(plan.reasons, ["profile=pro"])
    }

    func testEachPressureSourceSelectsItsTierAndReason() {
        func plan(
            thermal: String = "nominal", lowPower: Bool = false, memory: String = "normal",
            storage: UInt64 = 64 * 1_024 * 1_024 * 1_024, writeRate: Double? = nil
        ) -> ResourceAllocationPlan {
            ResourceFeatureGate.plan(
                snapshot: makeSnapshot(
                    availableStorageBytes: storage, measuredStorageWriteBytesPerSecond: writeRate,
                    thermalState: thermal, lowPowerMode: lowPower, memoryPressure: memory
                ),
                profile: makeProfile(resourceClass: "pro")
            )
        }

        XCTAssertEqual(plan(lowPower: true).tier, .balanced)
        XCTAssertEqual(plan(lowPower: true).reasons.last, "low_power_mode")
        // State strings come from several callers; case must not matter.
        XCTAssertEqual(plan(thermal: "FAIR").tier, .balanced)
        XCTAssertEqual(plan(thermal: "Fair").reasons.last, "thermal_fair")

        XCTAssertEqual(plan(thermal: "serious").reasons.last, "thermal_serious")
        XCTAssertEqual(plan(memory: "Warning").tier, .resolutionPriority)
        XCTAssertEqual(plan(memory: "warning").reasons.last, "memory_warning")
        XCTAssertEqual(plan(writeRate: 1_000_000).tier, .resolutionPriority)
        XCTAssertEqual(plan(writeRate: 1_000_000).reasons.last, "storage_write_slow")

        XCTAssertEqual(plan(thermal: "critical").reasons.last, "thermal_critical")
        XCTAssertEqual(plan(memory: "critical").tier, .survival)
        XCTAssertEqual(plan(memory: "critical").reasons.last, "memory_critical")
        XCTAssertEqual(plan(storage: 1).tier, .survival)
        XCTAssertEqual(plan(storage: 1).reasons.last, "storage_low")

        // The worst source wins and the milder ones stay in the trail, in order.
        let stacked = plan(thermal: "critical", lowPower: true, memory: "warning")
        XCTAssertEqual(stacked.tier, .survival)
        XCTAssertEqual(stacked.reasons, ["profile=pro", "low_power_mode", "memory_warning", "thermal_critical"])
    }

    func testStorageThresholdsTreatUnknownAsUnconstrained() {
        func tier(storage: UInt64, writeRate: Double?) -> ResourceTier {
            ResourceFeatureGate.plan(
                snapshot: makeSnapshot(
                    availableStorageBytes: storage, measuredStorageWriteBytesPerSecond: writeRate
                ),
                profile: makeProfile()
            ).tier
        }
        // 0 bytes means "not measured", not "disk full".
        XCTAssertEqual(tier(storage: 0, writeRate: nil), .maximum)
        XCTAssertEqual(tier(storage: 512 * megabyte - 1, writeRate: nil), .survival)
        XCTAssertEqual(tier(storage: 512 * megabyte, writeRate: nil), .maximum)
        // An unmeasured write rate is not a slow one; the boundary itself is fast enough.
        XCTAssertEqual(tier(storage: 0, writeRate: 8.0 * 1_024 * 1_024), .maximum)
        XCTAssertEqual(tier(storage: 0, writeRate: 8.0 * 1_024 * 1_024 - 1), .resolutionPriority)
    }

    func testEveryStricterTierAllowsASubsetOfTheMilderOne() {
        var byTier: [ResourceTier: Set<ResourceFeature>] = [:]
        for thermal in ["nominal", "fair", "serious", "critical", "unknown"] {
            for memory in ["normal", "warning", "critical"] {
                for lowPower in [false, true] {
                    let plan = ResourceFeatureGate.plan(
                        snapshot: makeSnapshot(
                            thermalState: thermal, lowPowerMode: lowPower, memoryPressure: memory
                        ),
                        profile: makeProfile()
                    )
                    if let seen = byTier[plan.tier] {
                        // The allowed set is a function of the tier alone.
                        XCTAssertEqual(seen, plan.allowedFeatures, "\(thermal)/\(memory)/\(lowPower)")
                    }
                    byTier[plan.tier] = plan.allowedFeatures
                }
            }
        }
        let order: [ResourceTier] = [.maximum, .balanced, .resolutionPriority, .survival]
        XCTAssertEqual(Set(byTier.keys), Set(order))
        for (milder, stricter) in zip(order, order.dropFirst()) {
            XCTAssertTrue(
                byTier[stricter]!.isStrictSubset(of: byTier[milder]!), "\(stricter) vs \(milder)"
            )
        }
        XCTAssertEqual(byTier[.survival], [])
    }

    func testBufferedFramesAreBoundedByProfileAndActiveCores() {
        func frames(profile: Int, cores: Int) -> Int {
            ResourceFeatureGate.plan(
                snapshot: makeSnapshot(activeProcessorCount: cores),
                profile: makeProfile(preferredBufferedFrames: profile)
            ).preferredBufferedFrames
        }
        XCTAssertEqual(frames(profile: 8, cores: 2), 4)
        XCTAssertEqual(frames(profile: 6, cores: 8), 6)
        // Never below two frames, whatever the inputs claim.
        XCTAssertEqual(frames(profile: 0, cores: 8), 2)
        XCTAssertEqual(frames(profile: 8, cores: 0), 2)
        XCTAssertEqual(frames(profile: -4, cores: -4), 2)
    }

    func testCacheLimitClampsTheProfileFractionAndHasAFloor() {
        func cache(fraction: Double, available: UInt64, physical: UInt64 = 0) -> UInt64 {
            ResourceFeatureGate.plan(
                snapshot: makeSnapshot(physicalMemoryBytes: physical, availableMemoryBytes: available),
                profile: makeProfile(cacheMemoryFraction: fraction)
            ).cacheMemoryLimitBytes
        }
        let gigabyte = 1_024 * megabyte
        XCTAssertEqual(cache(fraction: 0.125, available: gigabyte), 128 * megabyte)
        // A profile cannot claim more than a quarter of what is available.
        XCTAssertEqual(cache(fraction: 0.9, available: gigabyte), 256 * megabyte)
        XCTAssertEqual(cache(fraction: 0, available: gigabyte), UInt64(Double(gigabyte) * 0.02))
        XCTAssertEqual(cache(fraction: -1, available: gigabyte), UInt64(Double(gigabyte) * 0.02))
        // Tiny or unknown memory still leaves a usable 4 MB cache.
        XCTAssertEqual(cache(fraction: 0.25, available: megabyte), 4 * megabyte)
        XCTAssertEqual(cache(fraction: 0.25, available: 0, physical: 0), 4 * megabyte)
        // Unknown "available" falls back to physical memory.
        XCTAssertEqual(cache(fraction: 0.25, available: 0, physical: 4 * gigabyte), gigabyte)
    }

    func testEncoderLimitFollowsHardwareEncodersUntilSurvival() {
        func encoders(_ hardware: [Bool], memory: String = "normal") -> Int {
            ResourceFeatureGate.plan(
                snapshot: makeSnapshot(
                    memoryPressure: memory,
                    codecs: hardware.enumerated().map {
                        RuntimeCodecCapability(codec: "c\($0.offset)", hardwareEncode: $0.element, hardwareDecode: true)
                    }
                ),
                profile: makeProfile()
            ).maximumConcurrentEncoders
        }
        XCTAssertEqual(encoders([]), 1)
        // Decode-only codecs do not count as encoders.
        XCTAssertEqual(encoders([false, false]), 1)
        XCTAssertEqual(encoders([true, false]), 1)
        XCTAssertEqual(encoders([true, true]), 2)
        XCTAssertEqual(encoders([true, true, true]), 2)
        XCTAssertEqual(encoders([true, true, true], memory: "critical"), 1)
    }

    func testCatalogResolveAppliesTheGateLimitsForKnownAndUnknownDevices() {
        let profile = makeProfile(
            profileID: "p", machineIdentifiers: ["iPhone50,1", "iPhone50,2"],
            preferredBufferedFrames: 6, cacheMemoryFraction: 0.125
        )
        let catalog = DeviceCapabilityCatalog(schemaVersion: 2, profiles: [profile])
        let snapshot = makeSnapshot(activeProcessorCount: 6, availableMemoryBytes: 1_024 * megabyte)

        let known = catalog.resolve(machineIdentifier: "iPhone50,2", snapshot: snapshot)
        XCTAssertTrue(known.isKnownDevice)
        XCTAssertEqual(known.profile, profile)
        XCTAssertEqual(known.appliedBufferedFrames, 6)
        XCTAssertEqual(known.appliedCacheMemoryLimitBytes, 128 * megabyte)
        XCTAssertNil(known.resolvedCapability)

        // Lookup is exact: a near miss is an unknown device on the fallback profile.
        let unknown = catalog.resolve(machineIdentifier: "iPhone50,20", snapshot: snapshot)
        XCTAssertFalse(unknown.isKnownDevice)
        XCTAssertTrue(unknown.runtimeProbeRequired)
        XCTAssertEqual(unknown.profile, .unknown)
        XCTAssertEqual(unknown.appliedBufferedFrames, DeviceResourceProfile.unknown.preferredBufferedFrames)
        XCTAssertEqual(catalog.profileOrFallback(machineIdentifier: ""), .unknown)
    }
}

// MARK: - Plan and snapshot value types

final class ResourceValueTypeXCTests: XCTestCase {
    func testAllocationPlanFloorsItsLimits() {
        let plan = ResourceAllocationPlan(
            tier: .survival, allowedFeatures: [], preferredBufferedFrames: -3,
            cacheMemoryLimitBytes: 0, maximumConcurrentEncoders: 0, reasons: []
        )
        XCTAssertEqual(plan.preferredBufferedFrames, 2)
        XCTAssertEqual(plan.maximumConcurrentEncoders, 1)
        XCTAssertFalse(plan.allows(.fourKVideo))
        XCTAssertEqual(plan.diagnosticFields["allowed_features"], "")
    }

    func testAllocationPlanReadbackStaysParseable() throws {
        let plan = ResourceAllocationPlan(
            tier: .balanced,
            // Inserted out of declaration order on purpose.
            allowedFeatures: [.lutProcessing, .multiCameraCapture, .fourKVideo],
            preferredBufferedFrames: 4, cacheMemoryLimitBytes: 1_000, maximumConcurrentEncoders: 2,
            reasons: ["profile=a;b", "low_power_mode"]
        )
        // ';' separates fields, so a reason containing it must not add a field.
        let fields = plan.readbackValue.split(separator: ";").map(String.init)
        XCTAssertEqual(fields.count, 6)
        XCTAssertEqual(fields[0], "tier=balanced")
        XCTAssertEqual(fields[4], "allowed=multiCameraCapture,fourKVideo,lutProcessing")
        XCTAssertEqual(fields[5], "reason=profile=a,b,low_power_mode")
        XCTAssertEqual(plan.diagnosticFields["allowed_features"], "multiCameraCapture,fourKVideo,lutProcessing")
        XCTAssertEqual(plan.diagnosticFields["reasons"], "profile=a;b|low_power_mode")

        let decoded = try JSONDecoder().decode(ResourceAllocationPlan.self, from: JSONEncoder().encode(plan))
        XCTAssertEqual(decoded, plan)
    }

    func testSnapshotCopiesChangeOnlyTheNamedFields() {
        let base = makeSnapshot(
            measuredStorageWriteBytesPerSecond: 123.456, thermalState: "fair", lowPowerMode: true,
            memoryPressure: "warning", cameraHardwareCost: 0.25, cameraSystemPressureCost: 0.5,
            droppedFrameCount: 3, writerBackPressureCount: 4,
            codecs: [RuntimeCodecCapability(codec: "hevc", hardwareEncode: true, hardwareDecode: true)]
        )

        let metrics = base.withCaptureMetrics(
            cameraHardwareCost: nil, cameraSystemPressureCost: 0.9,
            droppedFrameCount: 10, writerBackPressureCount: 11
        )
        XCTAssertNil(metrics.cameraHardwareCost)
        XCTAssertEqual(metrics.droppedFrameCount, 10)
        XCTAssertEqual(metrics.thermalState, "fair")
        XCTAssertEqual(
            metrics.withCaptureMetrics(
                cameraHardwareCost: 0.25, cameraSystemPressureCost: 0.5,
                droppedFrameCount: 3, writerBackPressureCount: 4
            ),
            base
        )

        let state = base.withRuntimeState(
            availableMemoryBytes: 1, residentMemoryBytes: 2, thermalState: "nominal",
            lowPowerMode: false, memoryPressure: "normal"
        )
        XCTAssertEqual(state.availableMemoryBytes, 1)
        XCTAssertEqual(state.droppedFrameCount, 3)
        XCTAssertEqual(state.cameraHardwareCost, 0.25)
        XCTAssertEqual(
            state.withRuntimeState(
                availableMemoryBytes: base.availableMemoryBytes, residentMemoryBytes: base.residentMemoryBytes,
                thermalState: "fair", lowPowerMode: true, memoryPressure: "warning"
            ),
            base
        )
    }

    func testSnapshotDiagnosticsAndCodable() throws {
        let unmeasured = makeSnapshot(processorCount: 0, activeProcessorCount: -2)
        // A probe that failed to read the core count must not yield a zero divisor.
        XCTAssertEqual(unmeasured.processorCount, 1)
        XCTAssertEqual(unmeasured.activeProcessorCount, 1)
        XCTAssertEqual(unmeasured.diagnosticFields["measured_storage_write_bytes_per_second"], "unknown")
        XCTAssertEqual(unmeasured.diagnosticFields["camera_hardware_cost"], "unknown")
        XCTAssertEqual(unmeasured.diagnosticFields["codec_capabilities"], "")

        let measured = makeSnapshot(
            measuredStorageWriteBytesPerSecond: 1234.56, cameraHardwareCost: 0.123456,
            cameraSystemPressureCost: 1,
            codecs: [
                RuntimeCodecCapability(codec: "hevc", hardwareEncode: true, hardwareDecode: true),
                RuntimeCodecCapability(codec: "av1", hardwareEncode: false, hardwareDecode: true)
            ]
        )
        XCTAssertEqual(measured.diagnosticFields["measured_storage_write_bytes_per_second"], "1234.6")
        XCTAssertEqual(measured.diagnosticFields["camera_hardware_cost"], "0.1235")
        XCTAssertEqual(measured.diagnosticFields["camera_system_pressure_cost"], "1.0000")
        XCTAssertEqual(
            measured.diagnosticFields["codec_capabilities"],
            "hevc:encode=true,decode=true|av1:encode=false,decode=true"
        )

        let decoded = try JSONDecoder().decode(
            RuntimeResourceSnapshot.self, from: JSONEncoder().encode(measured)
        )
        XCTAssertEqual(decoded, measured)
    }
}

// MARK: - Catalog decoding and validation

final class DeviceCapabilityCatalogXCTests: XCTestCase {
    func testProfileIDFallsBackToTheMachineIdentifiers() {
        XCTAssertEqual(
            makeProfile(profileID: nil, machineIdentifiers: ["iPhone50,1", "iPhone50,2"]).profileID,
            "iPhone50,1_iPhone50,2"
        )
        XCTAssertEqual(makeProfile(profileID: "", machineIdentifiers: ["iPhone50,1"]).profileID, "iPhone50,1")
        XCTAssertEqual(makeProfile(profileID: "named", machineIdentifiers: ["iPhone50,1"]).profileID, "named")
    }

    func testMinimalSchemaPayloadDecodesWithDocumentedDefaults() throws {
        let json = """
        {"schemaVersion":2,"profiles":[{
          "machineIdentifiers":["iPhone50,1"],"processor":"A99","performanceCoreCount":2,
          "efficiencyCoreCount":4,"gpuCoreCount":4,"neuralEngineCoreCount":8,
          "storageClass":"runtime_probe_only","hardwareVideoCodecs":["hevc"],
          "cameraRoles":["backWide"],"preferredBufferedFrames":4,"cacheMemoryFraction":0.08,
          "runtimeProbeRequired":true,"resourceClass":"legacy",
          "cameras":[{"id":"backWide","role":"backWide","position":"back","sensorKind":"wide",
                      "deviceType":"builtInWideAngleCamera"}]
        }]}
        """
        let catalog = try JSONDecoder().decode(DeviceCapabilityCatalog.self, from: Data(json.utf8))
        // A file without a catalogVersion predates 2.1 and must not be labelled as current.
        XCTAssertEqual(catalog.catalogVersion, "2.0.0")
        let profile = try XCTUnwrap(catalog.profile(machineIdentifier: "iPhone50,1"))
        XCTAssertEqual(profile.profileID, "iPhone50,1")
        XCTAssertEqual(profile.verificationStatus, .unverified)
        XCTAssertEqual(profile.recommendedCaptureProfiles, ["photo", "video"])
        XCTAssertNil(profile.estimatedPhysicalMemoryBytes)
        XCTAssertEqual(profile.cameras.first?.isVirtualDevice, false)
        // Optional presentation fields default to empty, which validation then rejects.
        XCTAssertThrowsError(try catalog.validate()) {
            XCTAssertEqual($0 as? DeviceCapabilityCatalogError, .invalidProfile("iPhone50,1"))
        }
    }

    func testBundledCatalogSurvivesAnEncodeDecodeRoundTrip() throws {
        let bundled = try DeviceCapabilityCatalog.bundled()
        let decoded = try JSONDecoder().decode(
            DeviceCapabilityCatalog.self, from: JSONEncoder().encode(bundled)
        )
        XCTAssertEqual(decoded, bundled)
        XCTAssertNoThrow(try decoded.validate())
        // Every listed identifier resolves back to the profile that lists it.
        for profile in bundled.profiles {
            for identifier in profile.machineIdentifiers {
                XCTAssertEqual(bundled.profile(machineIdentifier: identifier)?.profileID, profile.profileID)
            }
        }
    }

    func testValidProfileBuiltInTestsPassesValidation() {
        XCTAssertNoThrow(try DeviceCapabilityCatalog(schemaVersion: 2, profiles: [makeProfile()]).validate())
    }

    func testValidateRejectsCatalogLevelProblems() {
        assertValidation(
            DeviceCapabilityCatalog(schemaVersion: 1, profiles: [makeProfile()]),
            throws: .unsupportedSchemaVersion(1)
        )
        assertValidation(DeviceCapabilityCatalog(schemaVersion: 2, profiles: []), throws: .emptyProfiles)
        assertValidation(
            DeviceCapabilityCatalog(schemaVersion: 2, profiles: [makeProfile()], catalogVersion: "  "),
            throws: .invalidCatalogMetadata("catalogVersion/verifiedOS")
        )
        assertValidation(
            DeviceCapabilityCatalog(schemaVersion: 2, profiles: [makeProfile()], verifiedOS: "\n"),
            throws: .invalidCatalogMetadata("catalogVersion/verifiedOS")
        )
        assertValidation(
            DeviceCapabilityCatalog(schemaVersion: 2, profiles: [
                makeProfile(profileID: "same", machineIdentifiers: ["iPhone50,1"]),
                makeProfile(profileID: "same", machineIdentifiers: ["iPhone50,2"])
            ]),
            throws: .duplicateProfileIdentifier("same")
        )
    }

    func testValidateRejectsMalformedMachineIdentifiers() {
        for identifiers in [[], ["iPhone50"], ["Mac14,2"], ["iPhone50,1 "], ["iphone50,1"], ["iPhone50,1", ""]] {
            assertValidation(
                DeviceCapabilityCatalog(schemaVersion: 2, profiles: [
                    makeProfile(profileID: "p", machineIdentifiers: identifiers)
                ]),
                throws: .invalidProfile("machineIdentifiers")
            )
        }
        // iPad identifiers are part of the supported family.
        XCTAssertNoThrow(
            try DeviceCapabilityCatalog(schemaVersion: 2, profiles: [
                makeProfile(profileID: "p", machineIdentifiers: ["iPad16,3"], productFamily: "iPad")
            ]).validate()
        )
    }

    func testValidateRejectsOutOfRangeResourceHints() {
        let cases: [DeviceResourceProfile] = [
            makeProfile(preferredBufferedFrames: 1),
            makeProfile(cacheMemoryFraction: 1.5),
            makeProfile(cacheMemoryFraction: -0.1),
            makeProfile(hardwareVideoCodecs: []),
            makeProfile(hardwareVideoCodecs: ["hevc", "hevc"]),
            makeProfile(hardwareVideoCodecs: ["vp9"]),
            makeProfile(runtimeProbeRequired: false),
            makeProfile(marketingName: " ")
        ]
        for profile in cases {
            assertValidation(
                DeviceCapabilityCatalog(schemaVersion: 2, profiles: [profile]),
                throws: .invalidProfile("iPhone50,1")
            )
        }
        assertValidation(
            DeviceCapabilityCatalog(schemaVersion: 2, profiles: [makeProfile(auxiliarySensorKinds: ["radar"])]),
            throws: .invalidProfile("test-profile:auxiliarySensorKinds")
        )
        assertValidation(
            DeviceCapabilityCatalog(schemaVersion: 2, profiles: [makeProfile(recommendedCaptureProfiles: [])]),
            throws: .invalidCaptureProfileReference("test-profile")
        )
        assertValidation(
            DeviceCapabilityCatalog(schemaVersion: 2, profiles: [
                makeProfile(recommendedCaptureProfiles: ["photo", "photo"])
            ]),
            throws: .invalidCaptureProfileReference("test-profile")
        )
    }

    func testValidateRejectsCameraListsThatDisagreeWithRoles() {
        let wide = DeviceCameraDescriptor(
            id: "backWide", role: .backWide, position: .back, sensorKind: "wide",
            deviceType: "builtInWideAngleCamera"
        )
        // Roles and cameras must describe the same set.
        assertValidation(
            DeviceCapabilityCatalog(schemaVersion: 2, profiles: [
                makeProfile(cameraRoles: [.backWide, .front], cameras: [wide])
            ]),
            throws: .invalidCamera("test-profile")
        )
        assertValidation(
            DeviceCapabilityCatalog(schemaVersion: 2, profiles: [makeProfile(cameraRoles: [], cameras: [])]),
            throws: .invalidCamera("test-profile")
        )
        // A virtual aggregate may not be listed as a constituent camera.
        assertValidation(
            DeviceCapabilityCatalog(schemaVersion: 2, profiles: [
                makeProfile(cameraRoles: [.backWide], cameras: [
                    DeviceCameraDescriptor(
                        id: "backWide", role: .backWide, position: .back, sensorKind: "wide",
                        deviceType: "builtInWideAngleCamera", isVirtualDevice: true
                    )
                ])
            ]),
            throws: .invalidCamera("test-profile:backWide")
        )
        // Front camera may be TrueDepth or a plain front wide, but not a back-style pairing.
        assertValidation(
            DeviceCapabilityCatalog(schemaVersion: 2, profiles: [
                makeProfile(cameraRoles: [.front], cameras: [
                    DeviceCameraDescriptor(
                        id: "front", role: .front, position: .front, sensorKind: "TrueDepth",
                        deviceType: "builtInWideAngleCamera"
                    )
                ])
            ]),
            throws: .invalidCamera("test-profile:front")
        )
        XCTAssertNoThrow(
            try DeviceCapabilityCatalog(schemaVersion: 2, profiles: [
                makeProfile(cameraRoles: [.front], cameras: [
                    DeviceCameraDescriptor(
                        id: "front", role: .front, position: .front, sensorKind: "front",
                        deviceType: "builtInUltraWideCamera"
                    )
                ])
            ]).validate()
        )
    }

    private func assertValidation(
        _ catalog: DeviceCapabilityCatalog,
        throws expected: DeviceCapabilityCatalogError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try catalog.validate(), file: file, line: line) {
            XCTAssertEqual($0 as? DeviceCapabilityCatalogError, expected, file: file, line: line)
        }
    }
}

// MARK: - Fixtures

private func makeDescriptor(
    id: String,
    position: String = "back",
    sensorKind: String = "wide",
    deviceType: String = "fixture",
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
        id: id, position: position, sensorKind: sensorKind, deviceType: deviceType,
        isVirtualDevice: isVirtualDevice, minimumFrameRate: minimumFrameRate,
        maximumFrameRate: maximumFrameRate, maximumWidth: maximumWidth, maximumHeight: maximumHeight,
        maximumPhotoWidth: maximumPhotoWidth, maximumPhotoHeight: maximumPhotoHeight,
        supportsHDR: supportsHDR, supportsDepth: supportsDepth, supportsMultiCam: supportsMultiCam,
        formats: formats
    )
}

private func makeSnapshot(
    processorCount: Int = 6,
    activeProcessorCount: Int = 6,
    physicalMemoryBytes: UInt64 = 4 * 1_024 * 1_024 * 1_024,
    availableMemoryBytes: UInt64 = 1_024 * 1_024 * 1_024,
    availableStorageBytes: UInt64 = 64 * 1_024 * 1_024 * 1_024,
    measuredStorageWriteBytesPerSecond: Double? = nil,
    thermalState: String = "nominal",
    lowPowerMode: Bool = false,
    memoryPressure: String = "normal",
    cameraHardwareCost: Double? = nil,
    cameraSystemPressureCost: Double? = nil,
    droppedFrameCount: UInt64 = 0,
    writerBackPressureCount: UInt64 = 0,
    codecs: [RuntimeCodecCapability] = []
) -> RuntimeResourceSnapshot {
    RuntimeResourceSnapshot(
        machineIdentifier: "iPhone50,1",
        processorCount: processorCount,
        activeProcessorCount: activeProcessorCount,
        physicalMemoryBytes: physicalMemoryBytes,
        availableMemoryBytes: availableMemoryBytes,
        residentMemoryBytes: 100,
        availableStorageBytes: availableStorageBytes,
        measuredStorageWriteBytesPerSecond: measuredStorageWriteBytesPerSecond,
        thermalState: thermalState,
        lowPowerMode: lowPowerMode,
        memoryPressure: memoryPressure,
        cameraHardwareCost: cameraHardwareCost,
        cameraSystemPressureCost: cameraSystemPressureCost,
        droppedFrameCount: droppedFrameCount,
        writerBackPressureCount: writerBackPressureCount,
        codecs: codecs
    )
}

/// A profile that passes `DeviceCapabilityCatalog.validate()` unless an
/// argument deliberately breaks one rule.
private func makeProfile(
    profileID: String? = "test-profile",
    machineIdentifiers: [String] = ["iPhone50,1"],
    hardwareVideoCodecs: [String] = ["h264", "hevc"],
    cameraRoles: [MultiCameraRole] = [.backUltraWide, .backWide, .front],
    preferredBufferedFrames: Int = 4,
    cacheMemoryFraction: Double = 0.08,
    runtimeProbeRequired: Bool = true,
    resourceClass: String = "test",
    marketingName: String = "Test Phone",
    productFamily: String = "iPhone",
    verificationStatus: DeviceCapabilityVerificationStatus = .unverified,
    verificationEvidence: [String] = [],
    cameras: [DeviceCameraDescriptor]? = nil,
    auxiliarySensorKinds: [String] = [],
    recommendedCaptureProfiles: [String] = ["photo", "video"]
) -> DeviceResourceProfile {
    DeviceResourceProfile(
        machineIdentifiers: machineIdentifiers,
        processor: "A99",
        performanceCoreCount: 2,
        efficiencyCoreCount: 4,
        gpuCoreCount: 4,
        neuralEngineCoreCount: 8,
        storageClass: "runtime_probe_only",
        hardwareVideoCodecs: hardwareVideoCodecs,
        cameraRoles: cameraRoles,
        preferredBufferedFrames: preferredBufferedFrames,
        cacheMemoryFraction: cacheMemoryFraction,
        runtimeProbeRequired: runtimeProbeRequired,
        resourceClass: resourceClass,
        profileID: profileID,
        marketingName: marketingName,
        productFamily: productFamily,
        verificationStatus: verificationStatus,
        verificationEvidence: verificationEvidence,
        cameras: cameras ?? [
            DeviceCameraDescriptor(
                id: "backUltraWide", role: .backUltraWide, position: .back, sensorKind: "ultraWide",
                deviceType: "builtInUltraWideCamera"
            ),
            DeviceCameraDescriptor(
                id: "backWide", role: .backWide, position: .back, sensorKind: "wide",
                deviceType: "builtInWideAngleCamera"
            ),
            DeviceCameraDescriptor(
                id: "front", role: .front, position: .front, sensorKind: "TrueDepth",
                deviceType: "builtInTrueDepthCamera"
            )
        ],
        auxiliarySensorKinds: auxiliarySensorKinds,
        recommendedCaptureProfiles: recommendedCaptureProfiles
    )
}
