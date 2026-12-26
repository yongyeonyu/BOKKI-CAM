import DeviceHealthKit
import enum CameraCore.PhotoLibraryPaging
import enum CameraCore.RecordingPhotoLibraryPolicy
import enum CameraCore.CaptureProcessingCrashGuard
import enum CameraCore.CaptureCallbackDeadline
import struct CameraCore.CaptureProcessingAttemptRecord
import CameraModesKit
import CameraHardwareKit
import AVFoundation
import struct CameraContracts.MultiPhotoDimensions
import enum CameraContracts.RawDevelopHandover
import AudioToolbox
import CoreGraphics
import CoreImage
import CoreLocation
import ImageIO
import UniformTypeIdentifiers
import MetalKit
import LUTKit
import MultiCameraModeRuntime
import MultiCameraRuntime
import enum CameraCore.CameraMode
import enum CameraCore.CameraPhysicalOrientation
import enum CameraCore.HorizonLockMode
import struct CameraCore.CaptureClock
import struct CameraCore.CaptureGraphSignature
import struct CameraCore.CaptureSettings
import struct CameraCore.CameraOrientationResolution
import struct CameraCore.CameraSourceToDisplayTransform
import struct CameraCore.AudioMixProfile
import struct CameraCore.DualRecordingConfiguration
import enum CameraCore.CaptureOutputStoragePolicy
import enum CameraCore.MultiCameraRole
@testable import CameraUI
import CameraPreviewKit
import enum CameraCore.VideoFramingGeometry
import enum CameraCore.PhotoHorizonPreviewPolicy
import StillModes
import struct CameraCore.MultiPhotoCapturePhase
import struct CameraCore.MultiPhotoCapturePlan
import struct CameraCore.MultiPhotoLUTConfiguration
import struct CameraCore.MultiPhotoAsset
import struct CameraCore.MultiPhotoDerivedAsset
import struct CameraCore.MultiPhotoTake
import struct CameraCore.OverlayVectorDocument
import struct CameraCore.OverlayVectorPath
import struct CameraCore.SensorUprightSnapshot
import enum ImagePipeline.MultiPhotoOutputFormat
import UniformTypeIdentifiers
import VideoModes
import CameraLUTRender
import CameraMediaProcessing
import XCTest
#if targetEnvironment(simulator)
import Photos
#endif
import struct CameraCore.RegularVideoFramePacing
import SwiftUI
@testable import DualCameraEngine
@testable import MultiCameraModes
import MultiPhotoModeKit
@testable import MultiPhotoModeRuntime
@testable import ShotGuide
@testable import SingleCameraModeRuntime

/// AUDIT1113: recordings the tests leave behind must not look like a user's lost take. The launch-time
/// adoption saves every playable journal-less movie to Photos; on 11/13 one ordinary launch after a test
/// run put 27 test clips into the test phone's library. What this bundle created is removed when it ends.
final class TestLeftoverCleanup: NSObject, XCTestObservation {
    static let shared = TestLeftoverCleanup()
    private let startedAt = Date()
    private var registered = false

    func registerOnce() {
        guard !registered else { return }
        registered = true
        XCTestObservationCenter.shared.addTestObserver(self)
    }

    func testBundleDidFinish(_ testBundle: Bundle) {
        let files = FileManager.default
        func created(_ url: URL) -> Date? {
            (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        }
        // Journal-less recordings in tmp, as the recorders name them.
        let tmp = files.temporaryDirectory
        for url in (try? files.contentsOfDirectory(at: tmp, includingPropertiesForKeys: [.creationDateKey])) ?? []
        where url.lastPathComponent.hasPrefix("ShotGuide-") && ["mov", "mp4"].contains(url.pathExtension.lowercased()) {
            if let date = created(url), date >= startedAt { try? files.removeItem(at: url) }
        }
        // Take folders that never got a journal.
        if let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let takes = support.appendingPathComponent("ShotGuide/DualCaptures", isDirectory: true)
            for url in (try? files.contentsOfDirectory(at: takes, includingPropertiesForKeys: [.creationDateKey])) ?? []
            where !files.fileExists(atPath: url.appendingPathComponent("deferred-processing.json").path) {
                if let date = created(url), date >= startedAt { try? files.removeItem(at: url) }
            }
        }
    }
}

final class CameraFeatureModelsTests: XCTestCase {
    #if targetEnvironment(simulator)
    /// Opt-in fixture for testCreatorSharedTimeline. Never replace an existing CAM library.
    func testCreatorPrepareSharedTimeline() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_CREATOR_TIMELINE"] == "1")
        try XCTSkipUnless(ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestNoPreferencePersistence"))
        guard !FileManager.default.fileExists(atPath: CreatorDisk.state.path) else {
            XCTFail("Use a fresh CAM container")
            return
        }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 32
        let names = ["bk7-portrait.mov", "cam-still.jpg", "bk7-landscape.mov"]
        let found = PHAsset.fetchAssets(with: options)
        var fixtures: [String: PHAsset] = [:]
        for index in 0..<found.count {
            let asset = found.object(at: index)
            guard let name = PHAssetResource.assetResources(for: asset).first?.originalFilename,
                  names.contains(name), fixtures[name] == nil else { continue }
            fixtures[name] = asset
        }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var library = CreatorLibrary()
        let id = try XCTUnwrap(library.create("Bangkok E2E", now: now))
        let period = try XCTUnwrap(CreatorPeriod(first: now, last: now.addingTimeInterval(172800)))
        library.configure(.dates, project: id, period: period, now: now)
        for (index, offset) in [(2, 10.0), (1, 3.0), (0, 1.0)] {
            let asset = try XCTUnwrap(fixtures[names[index]], "Missing synthetic fixture")
            let photo = index == 1
            XCTAssertEqual(asset.mediaType, photo ? .image : .video)
            XCTAssertTrue(library.receive(CreatorAsset(localIdentifier: asset.localIdentifier,
                kind: photo ? .photo : .video, capturedAt: now.timeIntervalSince1970 + offset,
                duration: asset.duration, role: .primary)))
        }
        let failed = try await CreatorDisk.shared.save(library, bookmark: nil, generation: 1)
        XCTAssertTrue(failed.isEmpty)
    }
    #endif

    func testCreatorActualPhotoSaveKeys() {
        XCTAssertEqual(DeferredPhotoLibraryWriter.creatorRole(for: "original"), "original")
        XCTAssertEqual(DeferredPhotoLibraryWriter.creatorRole(for: "derivative:standard"), "processed")
        XCTAssertEqual(DeferredPhotoLibraryWriter.creatorRole(for: "derivative:"), "primary")
        XCTAssertEqual(DeferredPhotoLibraryWriter.creatorRole(for: "composition:split"), "primary")
    }

    @MainActor
    func testCreatorCompanionDetection() throws {
        let schemes = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "LSApplicationQueriesSchemes") as? [String])
        let store = BokkiCreatorStore.shared
        store.refresh()
        for app in ["Editor", "Filter", "Encoder"] {
            XCTAssertTrue(schemes.contains("bokki" + app.lowercased()))
            print("Creator route", app, store.apps.contains(app))
        }
    }

    func testCreatorRecoversInterruptedLibraryReplacement() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = root.appendingPathComponent("Private")
        let state = storage.appendingPathComponent("Library.json")
        let disk = CreatorDisk(storage: storage, localParent: root)
        var library = CreatorLibrary()
        let project = try XCTUnwrap(library.create("Trip"))
        library.configure(.selected, project: project)
        try await disk.save(library, bookmark: nil, generation: 1)
        let prior = try Data(contentsOf: state)
        try FileManager.default.removeItem(at: state)
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: false)
        let asset = CreatorAsset(localIdentifier: "sample/L0/003", kind: .photo,
            capturedAt: Date().timeIntervalSince1970 + 1, duration: 0, role: .primary)
        XCTAssertTrue(library.receive(asset))
        do {
            try await disk.save(library, bookmark: nil, generation: 3)
            XCTFail("Expected a blocked library replacement")
        } catch let error as POSIXError {
            XCTAssertTrue([.EISDIR, .ENOTDIR, .EEXIST].contains(error.code))
        }
        try FileManager.default.removeItem(at: state)
        try prior.write(to: state)
        try await disk.save(JSONDecoder().decode(CreatorLibrary.self, from: prior), bookmark: nil, generation: 2)
        var recovered = try CreatorDisk.restore(from: storage)
        XCTAssertFalse(recovered.receive(asset))
        let reopened = CreatorDisk(storage: storage, localParent: root)
        let failures = try await reopened.save(recovered, bookmark: nil, generation: 1)
        XCTAssertTrue(failures.isEmpty)
        XCTAssertEqual(try CreatorDisk.restore(from: storage).projects.first?.assets, [asset])
        XCTAssertFalse(FileManager.default.fileExists(atPath: storage.appendingPathComponent("Library.pending.json").path))
    }

    func testCreatorConflictDoesNotBlockOtherProjects() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = CreatorDisk(storage: root.appendingPathComponent("Private"), localParent: root)
        var library = CreatorLibrary()
        let trip = try XCTUnwrap(library.create("Bangkok"))
        let other = try XCTUnwrap(library.create("Other"))
        try await disk.save(library, bookmark: nil, generation: 1)
        let folder = root.appendingPathComponent("BOKKI Creator")
        let conflict = folder.appendingPathComponent(library.projects[0].filename)
        let protected = Data("unrecognized data".utf8)
        try protected.write(to: conflict, options: .atomic)
        library.rename(other, to: "Renamed")
        library.configure(.selected, project: trip)
        let item = CreatorAsset(localIdentifier: "sample/L0/002", kind: .photo,
            capturedAt: Date().timeIntervalSince1970 + 1, duration: 0, role: .processed)
        library.receive(item)
        library.receive(item)
        let failed = try await disk.save(library, bookmark: nil, generation: 2)
        XCTAssertEqual(failed, [other])
        XCTAssertEqual(try Data(contentsOf: conflict), protected)
        let file = folder.appendingPathComponent(library.projects[1].filename)
        let actual = try JSONDecoder().decode(CreatorManifest.self, from: Data(contentsOf: file))
        XCTAssertEqual(actual.id, trip)
        XCTAssertEqual(actual.assets, [item])
    }

    func testCreatorRecheckRestoresMissingFileAndProtectsConflict() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = CreatorDisk(storage: root.appendingPathComponent("Private"), localParent: root)
        var library = CreatorLibrary()
        let id = try XCTUnwrap(library.create("Bangkok"))
        try await disk.save(library, bookmark: nil, generation: 1)
        let project = try XCTUnwrap(library.projects.first)
        let file = root.appendingPathComponent("BOKKI Creator").appendingPathComponent(project.filename)
        let foreign = Data("preserve".utf8)
        try foreign.write(to: file, options: .atomic)
        let failed = try await disk.save(library, bookmark: nil, generation: 2, recheck: id)
        XCTAssertEqual(failed, [id])
        XCTAssertEqual(try Data(contentsOf: file), foreign)
        try FileManager.default.removeItem(at: file)
        let recovered = try await disk.save(library, bookmark: nil, generation: 3, recheck: id)
        XCTAssertTrue(recovered.isEmpty)
        XCTAssertEqual(try JSONDecoder().decode(CreatorManifest.self, from: Data(contentsOf: file)), project)
    }

    func testCreatorLocalFolderAndBookmark() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = root.appendingPathComponent("Private")
        let local = root.appendingPathComponent("Local")
        let shared = root.appendingPathComponent("Shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let disk = CreatorDisk(storage: storage, localParent: local)
        var library = CreatorLibrary()
        let id = try XCTUnwrap(library.create("Bangkok"))
        let now = Date()
        library.configure(.selected, project: id, now: now)
        library.receive(CreatorAsset(localIdentifier: "sample/L0/001", kind: .video,
            capturedAt: now.timeIntervalSince1970 + 1, duration: 3, role: .primary))
        try await disk.save(library, bookmark: nil, generation: 1)
        let original = library.projects[0]
        XCTAssertEqual(original.assets.count, 1)
        let path = "BOKKI Creator/" + original.filename
        let bookmark = try CreatorDisk.connect(shared)
        library.rename(id, to: "방콕 여행")
        try await disk.save(library, bookmark: bookmark, generation: 3)
        try await disk.save(CreatorLibrary(), bookmark: nil, generation: 2)
        func read(_ url: URL) throws -> CreatorManifest {
            try JSONDecoder().decode(CreatorManifest.self, from: Data(contentsOf: url))
        }
        XCTAssertEqual(try read(local.appendingPathComponent(path)), original)
        XCTAssertEqual(try read(shared.appendingPathComponent(path)), library.projects[0])
        XCTAssertEqual(try read(storage.appendingPathComponent(original.filename)), library.projects[0])
        let restored = try JSONDecoder().decode(CreatorLibrary.self,
            from: Data(contentsOf: storage.appendingPathComponent("Library.json")))
        XCTAssertEqual(restored.projects, library.projects)
        let reopened = CreatorDisk(storage: storage, localParent: local)
        try await reopened.save(restored, bookmark: bookmark, generation: 1)
        XCTAssertEqual(try read(shared.appendingPathComponent(path)), library.projects[0])
    }

    override class func setUp() {
        super.setUp()
        TestLeftoverCleanup.shared.registerOnce()
    }

    func testSHMUTE1005MuteRespectsOutputSupportAndPreservesPhotoSettings() throws {
        let output = AVCapturePhotoOutput()
        var rows: [[String: String]] = []
        for codec in [AVVideoCodecType.hevc, .jpeg] {
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: codec])
            settings.maxPhotoDimensions = CMVideoDimensions(width: 4032, height: 3024)
            settings.photoQualityPrioritization = .quality
            settings.flashMode = .off
            let uniqueID = settings.uniqueID
            let format = settings.format as NSDictionary?

            let readback = PhotoShutterSoundConfiguration.apply(to: settings, output: output)

            XCTAssertEqual(readback.isSupported, output.isShutterSoundSuppressionSupported)
            XCTAssertEqual(settings.isShutterSoundSuppressionEnabled, readback.isSupported)
            XCTAssertEqual(readback.isEnabled, settings.isShutterSoundSuppressionEnabled)
            XCTAssertEqual(settings.uniqueID, uniqueID)
            XCTAssertEqual(settings.format as NSDictionary?, format)
            XCTAssertEqual(settings.maxPhotoDimensions.width, 4032)
            XCTAssertEqual(settings.maxPhotoDimensions.height, 3024)
            XCTAssertEqual(settings.photoQualityPrioritization, .quality)
            XCTAssertEqual(settings.flashMode, .off)
            rows.append(readback.diagnosticFields.merging([
                "codec": codec.rawValue,
                "width": String(settings.maxPhotoDimensions.width),
                "height": String(settings.maxPhotoDimensions.height),
                "quality": String(settings.photoQualityPrioritization.rawValue),
                "os": ProcessInfo.processInfo.operatingSystemVersionString,
                "configured_capture_session": "false"
            ]) { _, value in value })
        }
        let directory = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true).appendingPathComponent("SHMUTE1005", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
            .write(to: directory.appendingPathComponent("settings-readback.json"), options: .atomic)
    }

    func testSHMUTE1005ReusedSettingsClearUnsafeMuteWhenOutputDoesNotSupportIt() throws {
        let output = AVCapturePhotoOutput()
        try XCTSkipIf(output.isShutterSoundSuppressionSupported,
                      "Requires a system output that does not support shutter suppression")
        let settings = AVCapturePhotoSettings()
        settings.isShutterSoundSuppressionEnabled = true

        let readback = PhotoShutterSoundConfiguration.apply(to: settings, output: output)

        XCTAssertFalse(settings.isShutterSoundSuppressionEnabled,
                       "An unsupported YES capture request would abort in AVFoundation")
        XCTAssertEqual(readback.diagnosticFields["shutter_sound_suppression_reason"],
                       "system_not_supported")
    }

    @MainActor
    func testPORGRD1005SilhouetteRemainsUprightInViewerSpaceAcrossInterfaceRotations() throws {
        let physical: [CameraPhysicalOrientation] = [.portrait, .landscapeLeft, .landscapeRight, .portraitUpsideDown]
        let interfaces: [CameraInterfaceOrientation] = [.portrait, .landscapeLeft, .landscapeRight, .portraitUpsideDown]
        let output = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true).appendingPathComponent("PORGRD1005", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        for interface in interfaces {
            for pose in physical {
                let canvas = interface.isLandscape ? CGSize(width: 500, height: 375) : CGSize(width: 375, height: 500)
                let viewer = pose == .landscapeLeft || pose == .landscapeRight
                    ? CGSize(width: 500, height: 375) : CGSize(width: 375, height: 500)
                let angle = interface.contentRotationDegrees(for: pose)
                // Undo only the screen's physical turn. Inspect the production
                // pixels, not a copy of the guide's path or layout calculation.
                let renderer = ImageRenderer(content: PortraitCompositionGuide(contentRotationDegrees: angle)
                    .frame(width: canvas.width, height: canvas.height)
                    .rotationEffect(.degrees(-angle))
                    .frame(width: viewer.width, height: viewer.height)
                    .background(.black))
                renderer.scale = 1
                let image = try XCTUnwrap(renderer.uiImage)
                let cgImage = try XCTUnwrap(image.cgImage)
                let width = cgImage.width, height = cgImage.height
                XCTAssertEqual(width, Int(viewer.width))
                XCTAssertEqual(height, Int(viewer.height))
                var pixels = [UInt8](repeating: 0, count: width * height * 4)
                try pixels.withUnsafeMutableBytes { buffer in
                    let context = try XCTUnwrap(CGContext(data: buffer.baseAddress,
                        width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
                }
                func visiblePixels(x: ClosedRange<Double>, y: Double, tolerance: Int) -> Int {
                    let middle = Int(Double(height) * y)
                    var count = 0
                    for row in max(0, middle - tolerance)...min(height - 1, middle + tolerance) {
                        for column in Int(Double(width) * x.lowerBound)...min(width - 1, Int(Double(width) * x.upperBound)) {
                            if pixels[(row * width + column) * 4] > 25 { count += 1 }
                        }
                    }
                    return count
                }
                let name = "\(interface.rawValue)-\(pose.rawValue)"
                XCTAssertGreaterThan(visiblePixels(x: 0.39...0.61, y: 0.29, tolerance: 2), 20,
                    "Eye line must stay horizontal and above the shoulders: \(name)")
                XCTAssertGreaterThan(visiblePixels(x: 0.47...0.53, y: 0.16, tolerance: 3), 3,
                    "Head must be at the top of the viewer's frame: \(name)")
                let landscapeViewer = viewer.width > viewer.height
                XCTAssertGreaterThan(visiblePixels(x: landscapeViewer ? 0.29...0.32 : 0.14...0.17,
                    y: 0.73, tolerance: 8), 3,
                    "Left shoulder must remain inside the preview: \(name)")
                XCTAssertGreaterThan(visiblePixels(x: landscapeViewer ? 0.68...0.71 : 0.83...0.86,
                    y: 0.73, tolerance: 8), 3,
                    "Right shoulder must remain inside the preview: \(name)")
                try XCTUnwrap(image.pngData()).write(to: output.appendingPathComponent(name + ".png"))
            }
        }
    }

    // CRITFL1005: exercise the production governor and configuration transform on device.
    func testCRITFL1005NoncriticalResourcesKeepAllRequestedMediaFields() {
        let requested = MultiCameraCaptureConfiguration(resolution: .uhd4K, frameRate: 60,
            codec: .hevc, hdrEnabled: true, performancePolicy: .automatic,
            encodingQuality: .high, encoderTopology: .automatic, processingMode: .hardwareOnly)
        for thermal in [DeviceThermalState.nominal, .fair, .serious] {
            for power in [false, true] {
                let decision = DeviceHealthPolicy().decide(snapshot: ResourceSnapshot(
                    activeProcessorCount: 8, thermalState: thermal, lowPowerMode: power,
                    hardwareCost: 0.95, systemPressureCost: 0.95,
                    droppedFrameRate: 0.20, encoderBackPressure: 0.20,
                    memoryWarning: true, memoryPressure: .warning))
                XCTAssertEqual(decision.allowedFeatures, Set(DeviceResourceFeature.allCases))
                XCTAssertFalse(decision.shouldSafelyFinishRecording)
                let applied = MultiCameraResourceTierPolicy.constrainedConfiguration(requested, decision: decision)
                XCTAssertEqual(applied, requested)
            }
        }
    }

    func testCRITFL1005CriticalProtectsRecordingAndRejectsExpensiveFeatures() {
        for snapshot in [ResourceSnapshot(thermalState: .critical), ResourceSnapshot(memoryPressure: .critical)] {
            let decision = DeviceHealthPolicy().decide(snapshot: snapshot)
            XCTAssertTrue(decision.shouldSafelyFinishRecording)
            XCTAssertFalse(decision.allows(.multiCameraCapture))
            XCTAssertFalse(decision.allows(.multiPhotoCapture))
            XCTAssertEqual(decision.tier, .survival)
        }
        for thermal in [ProcessInfo.ThermalState.nominal, .fair, .serious] {
            // IP11V1013A: ordinary Photo is one native shutter; stacking is explicit.
            XCTAssertEqual(AdaptiveFocusStackPlanner.plan(nearSubject: true, thermalState: thermal).frameCount, 1)
            XCTAssertEqual(AdaptiveFocusStackPlanner.plan(nearSubject: true, stackingRequested: true,
                thermalState: thermal).frameCount, 3)
        }
        XCTAssertTrue(AdaptiveFocusStackPlanner.plan(nearSubject: true, thermalState: .critical).usesNativeSingleFrame)
    }

    func testGPSHUD1004NoFixJournalKeepsCapturedClockWithoutInventingGPS() throws {
        let capturedAt = Date(timeIntervalSince1970: 1_800_000_000.375)
        var timeline = RideTelemetryTimeline()
        XCTAssertFalse(timeline.hasPresentation)
        XCTAssertNil(timeline.presentationTimestamp(atMediaSeconds: 1, commonStartSeconds: 100))
        timeline.beginPresentation(atHostSeconds: 100, timestamp: capturedAt)
        timeline.markLocationUnavailable(atHostSeconds: 100)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var restored = try decoder.decode(RideTelemetryTimeline.self, from: encoder.encode(timeline))
        XCTAssertTrue(restored.hasPresentation)
        XCTAssertTrue(restored.samples.isEmpty)
        XCTAssertNil(restored.state(atMediaSeconds: 0.875, commonStartSeconds: 100))
        XCTAssertEqual(try XCTUnwrap(restored.presentationTimestamp(atMediaSeconds: 0.875,
            commonStartSeconds: 100)).timeIntervalSince(capturedAt), 0.875, accuracy: 0.000001)
        let fix = RideTelemetryState(timestamp: capturedAt.addingTimeInterval(2), latitude: 37.5,
            longitude: 127, speedMetersPerSecond: 5, altitudeMeters: 21, horizontalAccuracy: 4,
            courseDegrees: 90, distanceMeters: 10, gradePercent: 0, elapsedSeconds: 2)
        restored.append(.init(hostTimeSeconds: 102, state: fix))
        XCTAssertNil(restored.state(atMediaSeconds: 1.99, commonStartSeconds: 100))
        XCTAssertEqual(restored.state(atMediaSeconds: 2, commonStartSeconds: 100), fix)
        restored.markLocationUnavailable(atHostSeconds: 103)
        XCTAssertNil(restored.state(atMediaSeconds: 3.5, commonStartSeconds: 100))
        XCTAssertEqual(try XCTUnwrap(restored.presentationTimestamp(atMediaSeconds: 3.5,
            commonStartSeconds: 100)).timeIntervalSince(capturedAt), 3.5, accuracy: 0.000001)
    }

    func testGPSHUD1004RealtimeNoFixAllowsHUDAndClearsMapsButValidFixRequiresMap() throws {
        let configuration = MultiCamPreviewConfiguration(mode: .pictureInPicture, mainPane: .back,
            pipRect: .init(x: 0.05, y: 0.05, width: 0.3, height: 0.3), pipMask: .circle)
        let state = RealtimeMultiCameraPiPState(configuration: configuration, hudStyle: .dashboard,
            measurementSystem: .metric, hudLayout: .init(normalizedX: 0.5, normalizedY: 0.7, scale: 1, opacity: 1))
        let initial = try XCTUnwrap(state.snapshot(atHostTimeSeconds: .greatestFiniteMagnitude))
        XCTAssertNil(initial.hudState)
        XCTAssertFalse(initial.hasMissingRequiredDashboardMap)
        let date = try XCTUnwrap(initial.presentationTimestamp(atHostSeconds: initial.hostTimeSeconds))
        XCTAssertEqual(try XCTUnwrap(initial.presentationTimestamp(atHostSeconds: initial.hostTimeSeconds + 1))
            .timeIntervalSince(date), 1, accuracy: 0.000001)
        let telemetry = RideTelemetryState(timestamp: date, latitude: 37.5, longitude: 127,
            speedMetersPerSecond: 5, altitudeMeters: 21, horizontalAccuracy: 4, courseDegrees: 90,
            distanceMeters: 20, gradePercent: 0, elapsedSeconds: 1)
        state.update(hudState: telemetry)
        XCTAssertTrue(try XCTUnwrap(state.snapshot(atHostTimeSeconds: .greatestFiniteMagnitude))
            .hasMissingRequiredDashboardMap)
        let map = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 32))
        state.update(hudState: telemetry, mapImage: map)
        XCTAssertNotNil(state.snapshot(atHostTimeSeconds: .greatestFiniteMagnitude)?.mapImage)
        XCTAssertFalse(try XCTUnwrap(state.snapshot(atHostTimeSeconds: .greatestFiniteMagnitude))
            .hasMissingRequiredDashboardMap)
        state.update(hudState: nil, mapImage: map)
        let lost = try XCTUnwrap(state.snapshot(atHostTimeSeconds: .greatestFiniteMagnitude))
        XCTAssertNil(lost.hudState)
        XCTAssertNil(lost.mapImage, "A stale map supplied during GPS loss must never survive")
        XCTAssertFalse(lost.hasMissingRequiredDashboardMap)
        XCTAssertEqual(lost.presentationClock, initial.presentationClock)
    }

    func testHUDSPD1003RealtimeHUDClearsLostLocationAndResumesOnNewFix() throws {
        let configuration = MultiCamPreviewConfiguration(mode: .pictureInPicture, mainPane: .back,
            pipRect: .init(x: 0.05, y: 0.05, width: 0.3, height: 0.3), pipMask: .circle)
        let state = RealtimeMultiCameraPiPState(configuration: configuration, hudStyle: .dashboard,
            measurementSystem: .metric, hudLayout: .init(normalizedX: 0.5, normalizedY: 0.7, scale: 1, opacity: 1))
        let telemetry = RideTelemetryState(timestamp: Date(), latitude: 37.5, longitude: 127,
            speedMetersPerSecond: 5, altitudeMeters: 21, horizontalAccuracy: 4, courseDegrees: 90,
            distanceMeters: 20, gradePercent: 0, elapsedSeconds: 1)
        state.update(hudState: telemetry)
        XCTAssertEqual(state.snapshot(atHostTimeSeconds: .greatestFiniteMagnitude)?.hudState, telemetry)
        state.update(hudState: nil)
        let lost = try XCTUnwrap(state.snapshot(atHostTimeSeconds: .greatestFiniteMagnitude))
        XCTAssertNil(lost.hudState)
        XCTAssertNil(lost.mapImage)
        XCTAssertEqual(lost.configuration, configuration)
        state.update(hudState: telemetry)
        XCTAssertEqual(state.snapshot(atHostTimeSeconds: .greatestFiniteMagnitude)?.hudState, telemetry)
    }

    func testHUDSPD1003GPSOutageIsPersistedAndDoesNotReuseOrInterpolateOldPosition() throws {
        func state(_ offset: Double, _ latitude: Double) -> RideTelemetryState {
            RideTelemetryState(timestamp: Date(timeIntervalSince1970: 1800000000 + offset),
                latitude: latitude, longitude: 127, speedMetersPerSecond: 5, altitudeMeters: 21,
                horizontalAccuracy: 4, courseDegrees: 90, distanceMeters: offset * 5,
                gradePercent: 0, elapsedSeconds: offset)
        }
        var timeline = RideTelemetryTimeline()
        timeline.append(.init(hostTimeSeconds: 100, state: state(0, 37.5)))
        timeline.markLocationUnavailable(atHostSeconds: 100.5)
        timeline.markLocationUnavailable(atHostSeconds: 102)
        timeline.append(.init(hostTimeSeconds: 103, state: state(3, 37.51)))
        let restored = try JSONDecoder().decode(RideTelemetryTimeline.self, from: JSONEncoder().encode(timeline))
        XCTAssertEqual(restored, timeline)
        XCTAssertEqual(restored.state(atMediaSeconds: 0.25, commonStartSeconds: 100)?.latitude, 37.5)
        XCTAssertNil(restored.state(atMediaSeconds: 0.5, commonStartSeconds: 100))
        XCTAssertNil(restored.state(atMediaSeconds: 2.99, commonStartSeconds: 100))
        XCTAssertEqual(restored.state(atMediaSeconds: 3, commonStartSeconds: 100)?.latitude, 37.51)
        XCTAssertEqual(restored.state(atMediaSeconds: 4, commonStartSeconds: 100)?.latitude, 37.51)
        var noInitialFix = RideTelemetryTimeline()
        noInitialFix.markLocationUnavailable(atHostSeconds: 100)
        noInitialFix.append(.init(hostTimeSeconds: 101, state: state(1, 37.51)))
        XCTAssertNil(noInitialFix.state(atMediaSeconds: 0.5, commonStartSeconds: 100),
            "The first GPS fix must not be applied backwards to a recording that began without GPS")
        XCTAssertEqual(noInitialFix.state(atMediaSeconds: 1, commonStartSeconds: 100)?.latitude, 37.51)
    }

    func testHUDSPD1003ExistingTimelineWithoutGPSAvailabilityStillDecodes() throws {
        // GPSHUD1004: literal journal from before wall-clock/availability fields.
        let legacy = Data(#"{"samples":[{"hostTimeSeconds":100,"state":{"timestamp":0,"latitude":37.5,"longitude":127,"speedMetersPerSecond":5,"altitudeMeters":21,"horizontalAccuracy":4,"courseDegrees":90,"distanceMeters":20,"gradePercent":0,"elapsedSeconds":1}}]}"#.utf8)
        let legacyTimeline = try JSONDecoder().decode(RideTelemetryTimeline.self, from: legacy)
        XCTAssertNil(legacyTimeline.presentationClock)
        XCTAssertTrue(legacyTimeline.hasPresentation)
        XCTAssertEqual(legacyTimeline.state(atMediaSeconds: 1, commonStartSeconds: 100)?.latitude, 37.5)
        XCTAssertEqual(legacyTimeline.presentationTimestamp(atMediaSeconds: 1, commonStartSeconds: 100),
                       Date(timeIntervalSinceReferenceDate: 1))
        let state = RideTelemetryState(timestamp: Date(), latitude: 37.5, longitude: 127,
            speedMetersPerSecond: 5, altitudeMeters: 21, horizontalAccuracy: 4, courseDegrees: 90,
            distanceMeters: 20, gradePercent: 0, elapsedSeconds: 1)
        var timeline = RideTelemetryTimeline()
        timeline.append(.init(hostTimeSeconds: 100, state: state))
        let encoded = try JSONEncoder().encode(timeline)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNil(object["locationAvailability"])
        let restored = try JSONDecoder().decode(RideTelemetryTimeline.self, from: encoded)
        XCTAssertEqual(restored.state(atMediaSeconds: 1, commonStartSeconds: 100), state)
    }

    func testMODLAY1003PreviewSurfaceKeepsSharedLensAspectAndCreatorPolicies() {
        XCTAssertEqual(CameraPreviewSurface.resolve(mode: .dualAspect, usesMultiCamSession: false), .dualAspect)
        XCTAssertEqual(CameraPreviewSurface.resolve(mode: .dualAspect, usesMultiCamSession: true), .dualAspect)
        XCTAssertEqual(CameraPreviewSurface.resolve(mode: .creator, usesMultiCamSession: false), .single)
        XCTAssertEqual(CameraPreviewSurface.resolve(mode: .creator, usesMultiCamSession: true), .multiCam)
        XCTAssertEqual(CameraPreviewSurface.resolve(mode: .multiPhoto, usesMultiCamSession: false), .multiPhoto)
        XCTAssertEqual(CameraPreviewSurface.resolve(mode: .multiPhoto, usesMultiCamSession: false,
                                                     usesDegradedMultiPhotoPreview: true), .single)
        XCTAssertEqual(CameraPreviewSurface.resolve(mode: .dualCapture, usesMultiCamSession: true,
                                                     usesDegradedMultiPhotoPreview: true), .multiCam)
        XCTAssertFalse(CameraPreviewSurface.requiresSingleMultiPhotoPreview(
            hasActiveMultiPhotoPreview: true, hasSettledSingleFallback: false, multiPhotoAllowed: false),
            "Pressure throttles an active Multi-photo preview without replacing its graph")
        XCTAssertTrue(CameraPreviewSurface.requiresSingleMultiPhotoPreview(
            hasActiveMultiPhotoPreview: false, hasSettledSingleFallback: false, multiPhotoAllowed: false),
            "Preflight denial must mount the single fallback immediately")
        XCTAssertTrue(CameraPreviewSurface.requiresSingleMultiPhotoPreview(
            hasActiveMultiPhotoPreview: false, hasSettledSingleFallback: true, multiPhotoAllowed: true),
            "Resource recovery keeps the single fallback until advanced restart begins")
        XCTAssertFalse(CameraPreviewSurface.requiresSingleMultiPhotoPreview(
            hasActiveMultiPhotoPreview: false, hasSettledSingleFallback: false, multiPhotoAllowed: true),
            "An allowed restart must mount the target Multi-photo surface immediately")
        for mode in [CameraMode.photo, .portrait, .video, .cinematic, .slowMotion, .timeLapse] {
            XCTAssertEqual(CameraPreviewSurface.resolve(mode: mode, usesMultiCamSession: false), .single)
        }
    }

    @MainActor
    func testMODLAY1003NativePreviewWaitsForCommitAndDefersTeardown() async throws {
        let executor = PRVCRS1003PreviewExecutor()
        let session = await executor.session
        let view = CameraPreviewView(frame: CGRect(x: 0, y: 0, width: 200, height: 300))
        let layer = view.layer as! AVCaptureVideoPreviewLayer
        view.onBindingRequest = { await executor.apply($0) }
        func configure(allowed: Bool, generation: Int) {
            view.configure(session: session, sensorDriver: nil, connectionGeneration: generation,
                           allowsSessionBinding: allowed, mirrored: false, rotationAngle: 90,
                           usesHorizonLevelRotation: false)
        }
        configure(allowed: false, generation: 0)
        XCTAssertNil(layer.session, "Mounting a target viewport must not attach a preparing session")
        configure(allowed: true, generation: 1)
        XCTAssertNil(layer.session, "UIView configure cannot commit an AVFoundation graph on main")
        try await waitForPRVCRS1003 { layer.session === session }
        XCTAssertTrue(layer.session === session)
        configure(allowed: false, generation: 2)
        XCTAssertTrue(layer.session === session, "A warm transition must retain its existing native binding")
        view.disconnect()
        XCTAssertTrue(layer.session === session, "Dismantling must defer session teardown to its owner actor")
        try await waitForPRVCRS1003 { layer.session == nil }
        let appliedOnMain = await executor.appliedOnMain
        XCTAssertFalse(appliedOnMain)
    }

    func testCRAUTO1002CreatorAlwaysSavesOtherModesKeepPreference() {
        for mode in CameraMode.allCases {
            XCTAssertEqual(RecordingPhotoLibraryPolicy.shouldSave(mode: mode, saveToPhotos: false),
                           mode == .creator, mode.rawValue)
            XCTAssertTrue(RecordingPhotoLibraryPolicy.shouldSave(mode: mode, saveToPhotos: true), mode.rawValue)
        }
    }

    func testCRASH1001AResetReplacesEverySessionOutput() async {
        let service = CameraCaptureService()
        let before = await service.sessionOutputIdentityReadback()
        await service.reset()
        let after = await service.sessionOutputIdentityReadback()
        XCTAssertEqual(before.count, 6)
        XCTAssertEqual(after.count, 6)
        for (old, fresh) in zip(before, after) { XCTAssertNotEqual(old, fresh) }
    }

    @MainActor
    func testSPDEL1001ARemovedSpatialModesCannotReappear() {
        let defaults = UserDefaults(suiteName: "SPDEL1001A")!
        defaults.removePersistentDomain(forName: "SPDEL1001A")
        defer { defaults.removePersistentDomain(forName: "SPDEL1001A") }
        for (removed, replacement) in [(CameraMode.spatialPhoto, CameraMode.photo), (.spatialVideo, .video)] {
            defaults.set(removed.rawValue, forKey: "camera.mode")
            XCTAssertEqual(CameraCaptureController.loadSettings(defaults: defaults).mode, replacement)
            XCTAssertFalse(CameraCaptureController.isEnabledProductMode(removed))
        }
        var capability = CameraUIOnlyPreview.fixtureCapability
        capability.supportsSpatialPhoto = true
        capability.supportsSpatialVideo = true
        let controller = CameraCaptureController(capability: capability)
        XCTAssertFalse(controller.availableModes.contains(.spatialPhoto))
        XCTAssertFalse(controller.availableModes.contains(.spatialVideo))
        let previous = controller.settings.mode
        controller.setMode(.spatialVideo)
        XCTAssertEqual(controller.settings.mode, previous)
    }

    @MainActor
    func testPANDEL1001PanoramaCannotReappearFromCapabilitiesOrPreferences() throws {
        let defaults = UserDefaults(suiteName: "PANDEL1001")!
        defer { defaults.removePersistentDomain(forName: "PANDEL1001") }
        defaults.set("pano", forKey: "camera.mode")
        XCTAssertEqual(CameraCaptureController.loadSettings(defaults: defaults).mode, .photo)
        XCTAssertEqual(CameraCaptureController.migratingRemovedCameraMode(.pano), .photo)
        XCTAssertFalse(CameraCaptureController.isEnabledProductMode(.pano))
        var capability = CameraUIOnlyPreview.fixtureCapability
        capability.supportsPano = true
        XCTAssertFalse(capability.supports(.pano))
        XCTAssertNil(CameraModePolicyRegistry.standard.descriptor(for: .pano))
        let controller = CameraCaptureController(capability: capability)
        XCTAssertFalse(controller.availableModes.contains(.pano))
        let before = controller.settings.mode
        controller.setMode(.pano)
        XCTAssertEqual(controller.settings.mode, before)
        var settings = controller.settings
        settings.mode = .pano
        controller.applySettings(settings)
        XCTAssertEqual(controller.settings.mode, before)
        let decoded = try JSONDecoder().decode(CameraMode.self, from: Data("\"pano\"".utf8))
        XCTAssertEqual(CameraCaptureController.migratingRemovedCameraMode(decoded), .photo)
    }

    func testICDBG1001AStoredRegionalLUTDemandsFramesBeforeAssetsLoad() throws {
        var preference = try JSONDecoder().decode(RegionalLUTPreference.self, from: Data(
            "{\"usesRegions\":true,\"personIdentifier\":\"identity\",\"personIntensity\":1,\"backgroundIdentifier\":\"saved-look\",\"backgroundIntensity\":0.7,\"allIdentifier\":\"identity\",\"allIntensity\":1}".utf8))
        XCTAssertTrue(preference.requiresPreviewFrames)
        preference.backgroundIntensity = 0
        XCTAssertFalse(preference.requiresPreviewFrames)
        preference.personIdentifier = "saved-person-look"
        XCTAssertTrue(preference.requiresPreviewFrames)
        preference.usesRegions = false
        XCTAssertFalse(preference.requiresPreviewFrames)
        preference.allIdentifier = "saved-all-look"
        XCTAssertTrue(preference.requiresPreviewFrames)
        preference.allIntensity = 0
        XCTAssertFalse(preference.requiresPreviewFrames)
    }

    @MainActor
    func testICDBG1001AStaleFramesDuringGraphPreparationDoNotLatchNativeFallback() {
        let controller = CameraCaptureController()
        controller.reportLUTPreviewFailure()
        XCTAssertFalse(controller.lutPreviewRendererFailed)
    }

    func testICDBG1001APhotoHorizonGraphChangesRequireStoppedSession() {
        var photo = ShotGuideCaptureSettings.default
        photo.mode = .photo
        photo.horizonLockMode = .off
        var locked = photo
        locked.horizonLockMode = .lock360
        XCTAssertFalse(CameraCaptureService.requiresStoppedHorizonTransition(previous: photo, next: photo))
        XCTAssertTrue(CameraCaptureService.requiresStoppedHorizonTransition(previous: photo, next: locked))
        XCTAssertTrue(CameraCaptureService.requiresStoppedHorizonTransition(previous: locked, next: photo))
        XCTAssertTrue(CameraCaptureService.requiresStoppedHorizonTransition(previous: locked, next: locked))
    }

    func testCreatorSingleSensorUsesSingleGraphAndSelectedLens() throws {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .creator
        settings.creatorSingleSensor = true
        settings.lensID = "selected-sensor"
        settings.dualFrontLensID = "other-sensor"
        XCTAssertFalse(settings.usesMultiCamSession)
        XCTAssertEqual(settings.singleCameraMode, .video)
        let graph = CaptureGraphSignature.forSettings(settings, dualAspectUsesIndependentLenses: false)
        XCTAssertEqual(graph.family, .single)
        XCTAssertEqual(graph.primaryLensID, "selected-sensor")
        XCTAssertNil(graph.secondaryLensID)
        XCTAssertEqual(settings.contractSettings.mode, .creator)
        XCTAssertEqual(settings.contractSettings.lensID, "selected-sensor")
        let restored = try JSONDecoder().decode(ShotGuideCaptureSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertTrue(restored.isSingleSensorCreator)
        settings.creatorSingleSensor = false
        XCTAssertTrue(settings.usesMultiCamSession)
        XCTAssertEqual(CaptureGraphSignature.forSettings(settings, dualAspectUsesIndependentLenses: false).family, .multiCam)
        settings.creatorSingleSensor = true
        settings.mode = .dualCapture
        XCTAssertTrue(settings.usesMultiCamSession)
    }

    @MainActor
    func testMultiCamLaunchRestoresProcessingBeforeClearingHorizonInLegacyDefaults() throws {
        let name = "ALLTMP0003." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(CameraMode.dualCapture.rawValue, forKey: "camera.mode")
        defaults.set(MultiCamProcessingMode.softwareAndHardware.rawValue, forKey: "camera.video.multiCamProcessingMode")
        defaults.set(MultiCamProcessingMode.hardwareOnly.rawValue, forKey: "camera.video.processingModeBeforeHorizon")
        defaults.set(HorizonLockMode.lock360.rawValue, forKey: "camera.video.horizonLockMode")
        let loaded = CameraCaptureController.loadSettings(defaults: defaults)
        XCTAssertEqual(loaded.horizonLockMode, .off)
        XCTAssertEqual(loaded.multiCamProcessingMode, .hardwareOnly)
        XCTAssertNil(loaded.multiCamProcessingModeBeforeHorizon)
    }
    func testCAPSUP1004SingleReadbackPreservesSupportedCoordinatedModes() {
        var previous = CaptureCapability(hasFrontCamera: true, hasBackCamera: true)
        previous.supportsDualCapture = true
        previous.supportsCreator = true
        previous.supportsMultiPhoto = true
        previous.activeVideoDeviceID = "previous-input"
        previous.activeVideoFrameRate = 60
        var refreshed = CaptureCapability(hasFrontCamera: true, hasBackCamera: true)
        refreshed.supportsCinematic = true
        refreshed.activeVideoDeviceID = "cinematic-input"
        refreshed.activeVideoResolution = .uhd4K
        refreshed.activeVideoFrameRate = 30
        refreshed.cinematicStatus.appliedAperture = 5.6
        let merged = refreshed.preservingCoordinatedModeSupport(from: previous)
        XCTAssertTrue(merged.availableModes.contains(.dualCapture))
        XCTAssertTrue(merged.availableModes.contains(.multiPhoto))
        XCTAssertTrue(merged.availableModes.contains(.creator))
        XCTAssertTrue(merged.availableModes.contains(.cinematic))
        XCTAssertEqual(merged.activeVideoDeviceID, "cinematic-input")
        XCTAssertEqual(merged.activeVideoResolution, .uhd4K)
        XCTAssertEqual(merged.activeVideoFrameRate, 30)
        XCTAssertEqual(merged.cinematicStatus.appliedAperture, 5.6)
    }

    func testCAPSUP1004SingleReadbackDoesNotInventUnsupportedCoordinatedModes() {
        let previous = CaptureCapability(hasBackCamera: true)
        var refreshed = previous
        refreshed.supportsDualCapture = true
        refreshed.supportsCreator = true
        refreshed.supportsMultiPhoto = true
        refreshed.activeVideoDeviceID = "new-input"
        let merged = refreshed.preservingCoordinatedModeSupport(from: previous)
        XCTAssertFalse(merged.availableModes.contains(.dualCapture))
        XCTAssertFalse(merged.availableModes.contains(.multiPhoto))
        XCTAssertFalse(merged.availableModes.contains(.creator))
        XCTAssertTrue(merged.availableModes.contains(.video))
        XCTAssertTrue(merged.availableModes.contains(.photo))
        XCTAssertEqual(merged.activeVideoDeviceID, "new-input")
    }

    @MainActor
    func testLVHAP27001BubbleCenterRequiresBothAxesAndRearmsOutsideReleaseBand() {
        func gravity(_ degrees: Double) -> Double { sin(degrees * .pi / 180) }
        XCTAssertFalse(CameraLevelMonitor.bubbleIsCentered(x: 0, y: gravity(3), wasCentered: false))
        XCTAssertFalse(CameraLevelMonitor.bubbleIsCentered(x: gravity(3), y: 0, wasCentered: false))
        XCTAssertTrue(CameraLevelMonitor.bubbleIsCentered(x: gravity(0.4), y: gravity(-0.4), wasCentered: false))
        XCTAssertTrue(CameraLevelMonitor.bubbleIsCentered(x: gravity(0.7), y: 0, wasCentered: true))
        XCTAssertFalse(CameraLevelMonitor.bubbleIsCentered(x: gravity(1), y: 0, wasCentered: true))
        XCTAssertFalse(CameraLevelMonitor.bubbleIsCentered(x: gravity(0.7), y: 0, wasCentered: false))
        XCTAssertTrue(CameraLevelMonitor.bubbleIsCentered(x: 0, y: 0, wasCentered: false))
        XCTAssertFalse(CameraLevelMonitor.bubbleIsCentered(x: .nan, y: 0, wasCentered: true))
        XCTAssertFalse(CameraLevelMonitor.bubbleIsCentered(x: 0, y: .infinity, wasCentered: false))
    }

    func testPRTLAN0001UsesEvenNativeCropPixels() {
        XCTAssertEqual(VideoFramingGeometry.croppedSize(source: CGSize(width: 1080, height: 1920), ratio: 4 / 3),
                       CGSize(width: 1080, height: 810))
        XCTAssertEqual(VideoFramingGeometry.croppedSize(source: CGSize(width: 3024, height: 4032), ratio: 16 / 9),
                       CGSize(width: 3024, height: 1700))
        XCTAssertEqual(VideoFramingGeometry.croppedSize(source: .zero, ratio: 4 / 3), .zero)
    }

    /// CRTPIP1028: Creator's PiP leaves the camera box in the preview, stays inside the prompt
    /// band, and the recording (`clamped`) puts it at the nearest edge of the frame.
    func testCRTPIP1028FreePiPMovesOutsideTheBoxAndRecordsAtTheEdge() {
        let layout = MultiCamFreePiPLayout(main: CGRect(x: 0, y: 100, width: 400, height: 300),
                                           canvas: CGRect(x: 0, y: 100, width: 400, height: 700))
        let start = MultiCamPreviewNormalizedRect(x: 0.6, y: 0.1, width: 0.3, height: 0.3)
        // Drag 450 pt down: below the camera box, over the prompt band.
        let moved = layout.moved(start, by: CGPoint(x: 0, y: 450), mask: .roundedRectangle, outputAspectRatio: nil)
        let frame = layout.pipFrame(moved, mask: .roundedRectangle, outputAspectRatio: nil)
        XCTAssertGreaterThan(frame.minY, layout.main.maxY, "the PiP left the camera box")
        XCTAssertTrue(layout.canvas.insetBy(dx: -0.5, dy: -0.5).contains(frame), "it stays inside the band")
        XCTAssertGreaterThan(moved.y, 1)
        let recorded = moved.clamped(minimumSize: .zero)
        XCTAssertEqual(recorded.y + recorded.height, 1, accuracy: 0.0001, "recorded at the bottom edge")
        XCTAssertEqual(recorded.x, moved.x, accuracy: 0.0001)
        // A drag far past the band stops at its edge.
        let far = layout.moved(start, by: CGPoint(x: 0, y: 5_000), mask: .roundedRectangle, outputAspectRatio: nil)
        XCTAssertEqual(layout.pipFrame(far, mask: .roundedRectangle, outputAspectRatio: nil).maxY,
                       layout.canvas.maxY, accuracy: 0.5)
    }

    /// MCPIPROT1107: on the fixed portrait canvas the main box keeps the portrait shape whichever
    /// way the handset is held, and a take turned mid-recording (frozen angle) does not reshape it.
    func testMCPIPROT1107MainBoxKeepsCanvasShapeWhenTurnedDuringATake() {
        let raster = CGSize(width: 3840, height: 2160)
        let portrait = CGSize(width: 2160, height: 3840)
        // (recording angle, UI turn): idle portrait, idle sideways, started upright then turned,
        // started sideways then turned upright.
        for (recording, turn) in [(90.0, 0.0), (0.0, 90.0), (90.0, 90.0), (180.0, 0.0), (90.0, -90.0)] {
            XCTAssertEqual(MultiCamFreePiPLayout.mainImageAspect(
                raster: raster, paneOverrideAngle: nil, recordingAngle: recording,
                fixedCanvasAngle: 90, contentRotationDegrees: turn
            ), portrait, "recording \(recording), turn \(turn)")
        }
        // Without the fixed canvas the earlier pane-angle-then-UI-turn rule still applies.
        XCTAssertEqual(MultiCamFreePiPLayout.mainImageAspect(
            raster: raster, paneOverrideAngle: nil, recordingAngle: 0,
            fixedCanvasAngle: nil, contentRotationDegrees: 90
        ), portrait)
        XCTAssertEqual(MultiCamFreePiPLayout.mainImageAspect(
            raster: raster, paneOverrideAngle: nil, recordingAngle: 90,
            fixedCanvasAngle: nil, contentRotationDegrees: 0
        ), portrait)
        // An explicit pane rotation keeps the earlier rule even on the fixed canvas.
        XCTAssertEqual(MultiCamFreePiPLayout.mainImageAspect(
            raster: raster, paneOverrideAngle: 0, recordingAngle: 90,
            fixedCanvasAngle: 90, contentRotationDegrees: 0
        ), raster)
    }

    func testCRTPIP1028FreePiPPinchKeepsItsCentre() {
        let layout = MultiCamFreePiPLayout(main: CGRect(x: 0, y: 0, width: 400, height: 400),
                                           canvas: CGRect(x: 0, y: 0, width: 400, height: 800))
        let current = MultiCamPreviewNormalizedRect(x: 0.2, y: 1.2, width: 0.3, height: 0.3)
        let resized = layout.resized(current, scale: 1.5, mask: .roundedRectangle, outputAspectRatio: nil,
                                     startSize: CGSize(width: 0.3, height: 0.3))
        XCTAssertEqual(resized.width, 0.45, accuracy: 0.0001)
        XCTAssertEqual(resized.x + resized.width / 2, 0.35, accuracy: 0.0001)
        XCTAssertEqual(resized.y + resized.height / 2, 1.35, accuracy: 0.0001)
    }

    /// PIPJSON1029: the PiP layout sidecar round-trips through JSON with its samples in order.
    func testPIPJSON1029LayoutSidecarRoundTrips() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PIPJSON1029-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var moved = MultiCamPreviewConfiguration.backMain
        moved.pipRect = MultiCamPreviewNormalizedRect(x: 0.1, y: 0.6, width: 0.3, height: 0.3)
        let sidecar = PiPLayoutSidecar(
            version: PiPLayoutSidecar.currentVersion, createdAt: Date(), mode: "dualCapture",
            commonStartSeconds: 1234.5, originals: ["back.mov", "front.mov"],
            configuration: .backMain,
            samples: [.init(mediaSeconds: 0, configuration: .backMain), .init(mediaSeconds: 2.5, configuration: moved)],
            hudIncluded: false)
        let url = try sidecar.write(to: directory)
        XCTAssertEqual(url.lastPathComponent, "pip-layout.json")
        let read = try PiPLayoutSidecar.read(from: directory)
        XCTAssertEqual(read.version, 1)
        XCTAssertEqual(read.originals, ["back.mov", "front.mov"])
        XCTAssertEqual(read.samples.count, 2)
        XCTAssertEqual(read.samples[1].mediaSeconds, 2.5)
        XCTAssertEqual(read.samples[1].configuration.pipRect.x, 0.1, accuracy: 0.0001)
        XCTAssertEqual(PiPVideoLayoutSample.configuration(at: 3, samples: read.samples, fallback: .frontMain).pipRect.y, 0.6, accuracy: 0.0001)
        // MULTILUT1103 changed the policy: a phone with the room for it composes while recording, so whether this
        // phone composes in real time is the device table's call, not a fixed false. The sidecar is written either way.
    }

    func testSTORCLR1104OnlyCopiesAreNeverRemovedByDefault() {
        func kind(hasJournal: Bool = true, readable: Bool = true, busy: Bool = false, finished: Bool = false, failed: Bool = false,
                  inPhotos: Bool = false, manifest: Bool = false, age: TimeInterval = 7_200) -> CaptureStorageCleanupKind {
            CaptureStorageCleanupPolicy.classify(hasJournal: hasJournal, journalReadable: readable, isBusy: busy, finished: finished,
                failed: failed, originalsInPhotos: inPhotos, hasPendingManifest: manifest, ageSeconds: age)
        }
        XCTAssertEqual(kind(finished: true), .removable)
        XCTAssertEqual(kind(failed: true, inPhotos: true), .removable)
        XCTAssertEqual(kind(failed: true, inPhotos: false), .unsaved)
        XCTAssertEqual(kind(readable: false), .unsaved)
        XCTAssertEqual(kind(manifest: true), .unsaved)
        XCTAssertEqual(kind(inPhotos: true), .keep, "A queued job is not a failed one")
        XCTAssertEqual(kind(busy: true, failed: true, inPhotos: true), .keep)
        XCTAssertEqual(kind(hasJournal: false, age: 60), .keep, "May still be between Stop and the queue")
        XCTAssertEqual(kind(hasJournal: false), .removable)
        XCTAssertEqual(CaptureStorageCleanupPolicy.classify(hasJournal: true, journalReadable: true, isBusy: false, finished: false,
            failed: true, originalsInPhotos: true, hasPendingManifest: false, ageSeconds: 7_200, awaitsApproval: true), .keep,
            "FINISH1105: waiting for the user's answer")
        for name in ["PERF1011A1", "SAVEHW1101", "ENGV2", "PERF1011A1-cine-preference-repair.json", "PortraitDebug", "MPRECT.txt"] {
            XCTAssertTrue(CaptureStorageCleanupPolicy.isTestReport(name), name)
        }
        for name in ["AirPods Audio", "Notes", "IMG_0001.HEIC", "BOKKI", "2025-06-trip.mov", "2026", "CALIB1101"] {
            XCTAssertFalse(CaptureStorageCleanupPolicy.isTestReport(name), name)
        }
    }

    // AUDIT1113 A2: what the app promised to keep is never age-swept.
    func testAUDIT1113JournalLessTakesAreKeptOrAdoptedNotSwept() {
        func kind(marked: Bool = false, complete: Bool = false, age: TimeInterval = 7_200) -> CaptureStorageCleanupKind {
            CaptureStorageCleanupPolicy.classify(hasJournal: false, journalReadable: false, isBusy: false, finished: false,
                failed: false, originalsInPhotos: false, hasPendingManifest: false, ageSeconds: age,
                takeMarked: marked, holdsCompleteMovie: complete)
        }
        XCTAssertEqual(kind(complete: true), .keep, "a playable take the adoption has not queued yet")
        XCTAssertEqual(kind(complete: true, age: 30 * 86_400), .keep)
        XCTAssertEqual(kind(marked: true), .unsaved, "Stop had begun or a failed Stop preserved it")
        XCTAssertEqual(kind(marked: true, age: 60), .unsaved)
        XCTAssertEqual(kind(), .removable, "nothing playable, no marker: the existing age rule")
        XCTAssertEqual(kind(age: 60), .keep)
        // A journal still decides when there is one.
        XCTAssertEqual(CaptureStorageCleanupPolicy.classify(hasJournal: true, journalReadable: true, isBusy: false,
            finished: true, failed: false, originalsInPhotos: true, hasPendingManifest: false, ageSeconds: 7_200,
            takeMarked: true, holdsCompleteMovie: true), .removable)

        func loose(named: Bool = false, preserved: Bool = false, complete: Bool = false,
                   age: TimeInterval = 7_200) -> CaptureStorageCleanupKind {
            CaptureStorageCleanupPolicy.classifyLoose(namedByLiveJournal: named, preservedAfterFailure: preserved,
                                                      holdsCompleteMovie: complete, ageSeconds: age)
        }
        XCTAssertEqual(loose(preserved: true), .unsaved, "recording_staging_preserved_after_failure")
        XCTAssertEqual(loose(complete: true), .keep)
        XCTAssertEqual(loose(named: true), .keep)
        XCTAssertEqual(loose(), .removable, "unreadable scratch older than an hour")
        XCTAssertEqual(loose(age: 600), .keep)
    }

    func testAUDIT1113TmpRecordingNamesFollowTheCodeThatWritesThem() {
        let id = "0F3C2B8E-6C55-4E0D-9A36-1B2C3D4E5F60", link = "11111111-2222-3333-4444-555555555555"
        for (name, stem) in [("ShotGuide-\(id).mov", "ShotGuide-\(id)"),
                             ("ShotGuide-\(id).horizon.mov", "ShotGuide-\(id)"),
                             ("ShotGuide-\(id).original.mov", "ShotGuide-\(id)"),
                             ("ShotGuide-\(id).unfinished-\(link).mov", "ShotGuide-\(id)"),
                             ("ShotGuide-slowMotion-\(id).mov", "ShotGuide-slowMotion-\(id)")] {
            XCTAssertEqual(DeferredCaptureProcessing.tmpRecordingStem(name), stem, name)
        }
        for name in ["ShotGuide-Live-\(id).mov", "ShotGuide-\(id)-\(link).mp4", "shotguide-picker-\(id).mov",
                     "RideHUDMap-\(id)", "engv2-run.mov", "ShotGuide-\(id).json", "IMG_0001.MOV", "ShotGuide-abc.mov"] {
            XCTAssertNil(DeferredCaptureProcessing.tmpRecordingStem(name), name)
        }
        XCTAssertEqual(DeferredCaptureProcessing.segmentSide(URL(fileURLWithPath: "/t/front.segment-0003.mov")), "front")
        XCTAssertEqual(DeferredCaptureProcessing.segmentSide(
            URL(fileURLWithPath: "/t/back.segment-0000.unfinished-\(link).mov")), "back")
        XCTAssertNil(DeferredCaptureProcessing.segmentSide(URL(fileURLWithPath: "/t/front.mov")))
        XCTAssertNil(DeferredCaptureProcessing.segmentSide(URL(fileURLWithPath: "/t/front-horizon.mov")))
        // Device-shaped paths: iOS hands out `/private/var/mobile/…/tmp` and resolves existing files to
        // `/var/mobile/…`. Both spellings, of files that do and do not exist, must land in the same tmp item.
        let tmpPath = DeferredCaptureProcessing.canonicalPath(FileManager.default.temporaryDirectory)
        XCTAssertFalse(tmpPath.hasPrefix("/private/"))
        for base in [URL(fileURLWithPath: tmpPath, isDirectory: true),
                     URL(fileURLWithPath: "/private" + tmpPath, isDirectory: true),
                     FileManager.default.temporaryDirectory,
                     FileManager.default.temporaryDirectory.resolvingSymlinksInPath()] {
            XCTAssertEqual(DeferredCaptureProcessing.preservedKey(for: base.appendingPathComponent("ShotGuide-\(id).mov")),
                           "tmp/ShotGuide-\(id).mov", base.path)
            XCTAssertEqual(DeferredCaptureProcessing.preservedKey(for: base.appendingPathComponent("RideHUDMap-x/inner.png")),
                           "tmp/RideHUDMap-x", base.path)
        }
        let existing = FileManager.default.temporaryDirectory.appendingPathComponent("AUDIT1113-key-\(UUID().uuidString)")
        try? Data([1]).write(to: existing)
        defer { try? FileManager.default.removeItem(at: existing) }
        XCTAssertEqual(DeferredCaptureProcessing.preservedKey(for: existing.resolvingSymlinksInPath()),
                       "tmp/" + existing.lastPathComponent)
        let device = "/var/mobile/Containers/Data/Application/7A1D/tmp"
        XCTAssertEqual(DeferredCaptureProcessing.canonicalPath(URL(fileURLWithPath: "/private" + device + "/")), device)
        XCTAssertEqual(DeferredCaptureProcessing.topLevelChild(of: URL(fileURLWithPath: device),
            containing: URL(fileURLWithPath: "/private" + device + "/a/b.mov"))?.lastPathComponent, "a")
        XCTAssertNil(DeferredCaptureProcessing.topLevelChild(of: URL(fileURLWithPath: device),
            containing: URL(fileURLWithPath: device + "-other/a.mov")))
        XCTAssertEqual(DeferredCaptureProcessing.canonicalPath(URL(fileURLWithPath: "/private/tmpx/a")), "/private/tmpx/a")
    }

    // AUDIT1113 A2 (writer contract): a recovery link and its original-name twin are one recording, adopted once;
    // a fragment-truncated movie is adopted; a file that does not open as a movie is not.
    func testAUDIT1113RecoveryLinkAndTwinAreAdoptedOnceAndUnreadableIsNot() async throws {
        let take = FileManager.default.temporaryDirectory
            .appendingPathComponent("AUDIT1113-take-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: take, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: take) }
        let segment = take.appendingPathComponent("front.segment-0000.mov")
        try await Self.writeAUDIT1113Movie(to: segment, seconds: 1)
        let link = take.appendingPathComponent("front.segment-0000.unfinished-\(UUID().uuidString).mov")
        try FileManager.default.linkItem(at: segment, to: link)
        XCTAssertTrue(CaptureCallbackDeadline.isIncompleteOutputRecovery(link))
        let unreadable = take.appendingPathComponent("back.mov")
        try Data(repeating: 0x5A, count: 4_096).write(to: unreadable)

        let unreadableIsComplete = await DeferredCaptureProcessing.isCompleteMovie(unreadable)
        XCTAssertFalse(unreadableIsComplete)
        let adopted = await DeferredCaptureProcessing.completeMovies(in: take)
        XCTAssertEqual(adopted.map(\.lastPathComponent), ["front.segment-0000.mov"],
                       "one inode, adopted once under the writer's own name; the unreadable file is left out")

        // Only the recovery link left (the writer's name was unlinked): it is still adopted, once.
        try FileManager.default.removeItem(at: segment)
        let linkOnly = await DeferredCaptureProcessing.completeMovies(in: take)
        XCTAssertEqual(linkOnly.map(\.lastPathComponent), [link.lastPathComponent])
    }

    func testAUDIT1113FragmentTruncatedMovieIsAdopted() async throws {
        let take = FileManager.default.temporaryDirectory
            .appendingPathComponent("AUDIT1113-cut-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: take, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: take) }
        // A kill mid-recording: the file as it is on disk while the writer is still writing (header + fragments, no
        // final movie atom), then cut inside a fragment. `finishWriting` would rewrite it into one self-contained movie
        // with its `moov` at the end, which is not what a killed recording leaves (the first version of this test did
        // that and cut the trailing `moov` off, so the file was rightly unreadable).
        let movie = take.appendingPathComponent("ShotGuide-\(UUID().uuidString).mov")
        try await Self.writeAUDIT1113Movie(to: movie, seconds: 4, fragmentSeconds: 0.5, snapshotWhileWriting: true)
        let handle = try FileHandle(forWritingTo: movie)
        let size = try handle.seekToEnd()
        try handle.truncate(atOffset: size * 3 / 4)
        try handle.close()
        let fragmented = try await AVURLAsset(url: movie).load(.containsFragments)
        XCTAssertTrue(fragmented, "the snapshot is the fragmented layout a killed recording leaves")
        let complete = await DeferredCaptureProcessing.isCompleteMovie(movie)
        XCTAssertTrue(complete, "readable up to its last complete fragment")
        let adopted = await DeferredCaptureProcessing.completeMovies(in: take)
        XCTAssertEqual(adopted.map(\.lastPathComponent), [movie.lastPathComponent])

        // What goes to Photos is a clean, unfragmented copy with the source's date; the untouched file stays.
        let copy = await DeferredCaptureProcessing.selfContainedMovie(for: movie)
        XCTAssertNotEqual(copy, movie)
        XCTAssertTrue(DeferredCaptureProcessing.isRecoveredCopy(copy))
        XCTAssertTrue(FileManager.default.fileExists(atPath: movie.path))
        let copyAsset = AVURLAsset(url: copy)
        let copyFragmented = try await copyAsset.load(.containsFragments)
        let copyPlayable = try await copyAsset.load(.isPlayable)
        XCTAssertFalse(copyFragmented)
        XCTAssertTrue(copyPlayable)
        // A later pass does not count the copy as a second recording.
        let again = await DeferredCaptureProcessing.completeMovies(in: take)
        XCTAssertEqual(again.map(\.lastPathComponent), [movie.lastPathComponent])

        // A finished movie cut before its trailing `moov` is unreadable and is not adopted.
        let finished = take.appendingPathComponent("finished.mov")
        try await Self.writeAUDIT1113Movie(to: finished, seconds: 2)
        let finishedHandle = try FileHandle(forWritingTo: finished)
        let finishedSize = try finishedHandle.seekToEnd()
        try finishedHandle.truncate(atOffset: finishedSize * 3 / 4)
        try finishedHandle.close()
        let cutFinished = await DeferredCaptureProcessing.isCompleteMovie(finished)
        XCTAssertFalse(cutFinished)
    }

    /// A small H.264 movie, written with movie fragments like the capture writers.
    // REVIEW1117-SAVE S3: Stop wrote the take marker, then moving the movie out of tmp failed (disk full). The folder
    // holds only the marker; the movie is still in tmp and is adopted from there. The empty folder must not stay
    // behind as an "unsaved" take for good, whatever reason its marker gives.
    func testREVIEW1117MarkerOnlyFolderFromAnEarlierLaunchIsRemoved() async throws {
        let (staging, tmp) = try Self.makeAUDIT1113AdoptionRoots()
        defer { try? FileManager.default.removeItem(at: staging.deletingLastPathComponent()) }
        var folders: [URL] = []
        for reason in ["stopping", "preserved_after_failure", "adopted_from_tmp"] {
            let take = staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: take, withIntermediateDirectories: true)
            let marker = #"{"createdAt":"2026-11-16T10:00:00Z","files":["ShotGuide-A.mov"],"launchID":"earlier-launch","reason":"\#(reason)","version":1}"#
            try Data(marker.utf8).write(to: take.appendingPathComponent(DeferredCaptureProcessing.takeMarkerName))
            folders.append(take)
        }
        let plan = await DeferredCaptureProcessing.prepareOrphanAdoption(
            .init(staging: staging, tmp: tmp, launchedAt: Date()))
        XCTAssertTrue(plan.takes.isEmpty)
        for take in folders {
            XCTAssertFalse(FileManager.default.fileExists(atPath: take.path), "\(take.lastPathComponent) stayed behind")
        }
    }

    // AUDIT1113 A2 (device regression): adoption inspection runs off the processing actor. With a slow inspector in
    // flight, the queue panel's snapshot still answers at once.
    func testAUDIT1113QueueSnapshotDoesNotWaitForAdoptionInspection() async throws {
        let (staging, tmp) = try Self.makeAUDIT1113AdoptionRoots()
        defer { try? FileManager.default.removeItem(at: staging.deletingLastPathComponent()) }
        for _ in 0..<3 {
            let movie = tmp.appendingPathComponent("ShotGuide-\(UUID().uuidString).mov")
            try Data(repeating: 1, count: 1_024).write(to: movie)
            try Self.ageAUDIT1113(movie)
        }
        var environment = DeferredCaptureProcessing.OrphanAdoptionEnvironment(
            staging: staging, tmp: tmp, launchedAt: Date())
        environment.isComplete = { _ in
            try? await Task.sleep(nanoseconds: 1_000_000_000)   // a slow AVFoundation open, per file
            return false
        }
        let started = Date()
        let inspection = Task { await DeferredCaptureProcessing.prepareOrphanAdoption(environment) }
        try await Task.sleep(nanoseconds: 100_000_000)
        let asked = Date()
        _ = await DeferredCaptureProcessing.shared.queueSnapshot()
        XCTAssertLessThan(Date().timeIntervalSince(asked), 1.0, "queueSnapshot waited for adoption inspection")
        let plan = await inspection.value
        XCTAssertTrue(plan.takes.isEmpty)
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(started), 3.0, "the slow inspector really ran")
    }

    // AUDIT1113 A2: a kill after any step of a tmp adoption leaves a take the next launch adopts exactly once.
    func testAUDIT1113KillDuringTmpAdoptionLeavesARecoverableTake() async throws {
        for step in [DeferredCaptureProcessing.OrphanAdoptionStep.folderCreated, .markerWritten, .moved, .remuxed] {
            let (staging, tmp) = try Self.makeAUDIT1113AdoptionRoots()
            defer { try? FileManager.default.removeItem(at: staging.deletingLastPathComponent()) }
            let movie = tmp.appendingPathComponent("ShotGuide-\(UUID().uuidString).mov")
            // A recording a kill cut short: fragmented, so the adoption also makes a `.recovered` copy.
            try await Self.writeAUDIT1113Movie(to: movie, seconds: 3, fragmentSeconds: 0.5, snapshotWhileWriting: true)
            try Self.ageAUDIT1113(movie)
            var killed = DeferredCaptureProcessing.OrphanAdoptionEnvironment(
                staging: staging, tmp: tmp, launchedAt: Date())
            killed.isInPhotos = { _ in false }
            killed.stopAfter = step
            let interrupted = await DeferredCaptureProcessing.prepareOrphanAdoption(killed)
            XCTAssertTrue(interrupted.takes.isEmpty, "\(step): the killed run committed nothing")

            var next = DeferredCaptureProcessing.OrphanAdoptionEnvironment(
                staging: staging, tmp: tmp, launchedAt: Date().addingTimeInterval(1))
            next.launchID = "AUDIT1113-next-launch"
            next.isInPhotos = { _ in false }
            let plan = await DeferredCaptureProcessing.prepareOrphanAdoption(next)
            XCTAssertEqual(plan.takes.count, 1, "\(step): adopted once")
            let take = try XCTUnwrap(plan.takes.first)
            XCTAssertEqual(take.originals.count, 1, "\(step)")
            for original in take.originals {
                XCTAssertTrue(FileManager.default.fileExists(atPath: original.path), "\(step): \(original.lastPathComponent)")
                XCTAssertEqual(DeferredCaptureProcessing.canonicalPath(original.deletingLastPathComponent()),
                               DeferredCaptureProcessing.canonicalPath(take.directory), "\(step): media in the take folder")
                let readable = await DeferredCaptureProcessing.isCompleteMovie(original)
                XCTAssertTrue(readable, "\(step)")
            }
            let leftInTmp = (try FileManager.default.contentsOfDirectory(atPath: tmp.path)).filter { $0.hasSuffix(".mov") }
            XCTAssertTrue(leftInTmp.isEmpty, "\(step): nothing left to adopt twice: \(leftInTmp)")
            let folders = try FileManager.default.contentsOfDirectory(atPath: staging.path)
            let foldersWithMedia = try folders.filter { folder in
                try FileManager.default.contentsOfDirectory(atPath: staging.appendingPathComponent(folder).path)
                    .contains { $0.hasSuffix(".mov") }
            }
            XCTAssertEqual(foldersWithMedia.count, 1, "\(step): one folder holds the take: \(folders)")
        }
    }

    // AUDIT1113 B1: an adopted take only saves originals; the crash guard never brackets it, so kills before its
    // original reaches Photos leave it queued and retried, never parked.
    func testAUDIT1113AdoptedTakeIsNotGuardedOrParked() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AUDIT1113-B1-\(UUID().uuidString)")
        let adopted = DeferredCaptureJob(directory: directory, originalVideoURLs: [directory.appendingPathComponent("a.mov")],
                                         storagePolicy: .originalAndProcessed, publishOriginalToPhotos: true)
        XCTAssertFalse(DeferredCaptureProcessing.rendersSomething(adopted))
        let graded = DeferredCaptureJob(directory: directory, originalVideoURLs: [directory.appendingPathComponent("a.mov")],
                                        lutCube: LUTCatalog.identity3D(size: 2))
        XCTAssertTrue(DeferredCaptureProcessing.rendersSomething(graded))
        // Even a sidecar left by an earlier version after one death does not park it.
        let once = CaptureProcessingCrashGuard.evaluate(CaptureProcessingAttemptRecord(
            attempts: 1, interruptions: 0, inFlightLaunchID: "AUDIT1113-earlier"), launchID: "AUDIT1113-now")
        XCTAssertEqual(once.decision, .run)
    }

    private static func makeAUDIT1113AdoptionRoots() throws -> (staging: URL, tmp: URL) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("AUDIT1113-adopt-\(UUID().uuidString)")
        let staging = base.appendingPathComponent("DualCaptures", isDirectory: true)
        let tmp = base.appendingPathComponent("tmp", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        return (staging, tmp)
    }

    /// Written by an earlier launch.
    private static func ageAUDIT1113(_ url: URL) throws {
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3_600)], ofItemAtPath: url.path)
    }

    /// `snapshotWhileWriting`: `url` ends up holding a byte copy of the output taken while the writer was still open
    /// (as a kill leaves it), and the writer is then cancelled.
    private static func writeAUDIT1113Movie(to url: URL, seconds: Int, fragmentSeconds: Double = 1,
                                            snapshotWhileWriting: Bool = false) async throws {
        let output = snapshotWhileWriting ? url.deletingLastPathComponent()
            .appendingPathComponent("writing-\(UUID().uuidString).mov") : url
        defer { if snapshotWhileWriting { try? FileManager.default.removeItem(at: output) } }
        let writer = try AVAssetWriter(outputURL: output, fileType: .mov)
        writer.movieFragmentInterval = CMTime(seconds: fragmentSeconds, preferredTimescale: 600)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<(seconds * 30) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            memset(CVPixelBufferGetBaseAddress(pixels), Int32(frame * 7 % 255), CVPixelBufferGetDataSize(pixels))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            XCTAssertTrue(adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30)))
        }
        if snapshotWhileWriting {
            try await Task.sleep(nanoseconds: 500_000_000)   // let the last whole fragments reach the file
            try FileManager.default.copyItem(at: output, to: url)
            writer.cancelWriting()
            return
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, writer.error.map { String(describing: $0) } ?? "")
    }

    func testAUDIT1113TakeMarkerIsReadableAndAnUnreadableOneStillCounts() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AUDIT1113-A2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertNil(DeferredCaptureProcessing.readTakeMarker(in: directory))
        try DeferredCaptureProcessing.writeTakeMarker(in: directory, reason: "stopping", files: ["ShotGuide-x.mov"])
        let marker = try XCTUnwrap(DeferredCaptureProcessing.readTakeMarker(in: directory))
        XCTAssertEqual(marker.reason, "stopping")
        XCTAssertEqual(marker.files, ["ShotGuide-x.mov"])
        XCTAssertEqual(marker.launchID, CaptureProcessingCrashGuard.currentLaunchID)
        try Data("{".utf8).write(to: directory.appendingPathComponent(DeferredCaptureProcessing.takeMarkerName))
        XCTAssertNotNil(DeferredCaptureProcessing.readTakeMarker(in: directory), "a damaged marker still marks a take")
        DeferredCaptureProcessing.removeTakeMarker(in: directory)
        XCTAssertNil(DeferredCaptureProcessing.readTakeMarker(in: directory))
    }

    func testLITE1103TakeFieldsCarryWhatFilterNeeds() throws {
        let fields = TakePostProcessingFields.fields(lutIdentifier: "shotguide-berlin_gray", lutIntensity: 0.5,
                                                     configuration: .frontMain, hudStyle: RideHUDStyle.allCases.first)
        XCTAssertEqual(fields["postLUT"], "shotguide-berlin_gray")
        XCTAssertEqual(fields["postLUTIntensity"], "0.5")
        XCTAssertEqual(fields["postHUDStyle"], RideHUDStyle.allCases.first?.rawValue)
        let pip = try XCTUnwrap(fields["postPiP"]?.data(using: .utf8))
        XCTAssertEqual(try JSONDecoder().decode(MultiCamPreviewConfiguration.self, from: pip), .frontMain)
        XCTAssertTrue(TakePostProcessingFields.fields(lutIdentifier: nil, lutIntensity: 1, configuration: nil, hudStyle: nil).isEmpty)
    }

    func testHZLENS0001OnlySystemZoomFactorsAreShown() {
        for system in [0.5, 0.6] {
            let ultra = CameraLens(id: "ultra", position: .back, kind: .ultraWide,
                localizedName: "Ultra Wide", minimumZoomFactor: system, nativeZoomFactor: 0.58)
            let wide = CameraLens(id: "wide", position: .back, kind: .wide,
                localizedName: "Wide", nativeZoomFactor: 1.03)
            let result = CameraZoomPreset.mergingPhysicalLenses(
                [0.5, 0.6, 1, 2, 4].map(CameraZoomPreset.init(factor:)), lenses: [ultra, wide])
            XCTAssertEqual(result.map(\.factor), [system, 1, 2, 4])
        }
    }
    func testHZ43LOCK01HorizonLockForcesFourByThreeWithoutResettingManualFormat() {
        for mode in [CameraMode.photo, .video] {
            for ratio in CameraAspectRatio.allCases {
                var requested = ShotGuideCaptureSettings.default
                requested.mode = mode
                requested.aspectRatio = ratio
                requested.horizonLockMode = .lock360
                requested.videoResolution = .hd1080
                requested.frameRate = 60
                let resolved = CameraCaptureController.settingsByEnforcingHorizonLockHDRCompatibility(requested)
                // VID11R2801: Horizon Lock Video keeps 1:1; every other case is forced to 4:3.
                let expected: CameraAspectRatio = mode == .video && ratio == .oneByOne ? .oneByOne : .fourByThree
                XCTAssertEqual(resolved.aspectRatio, expected)
                XCTAssertEqual(resolved.horizonLockMode, .lock360)
                XCTAssertEqual(resolved.videoResolution, .hd1080)
                XCTAssertEqual(resolved.frameRate, 60)
                requested.horizonLockMode = .off
                XCTAssertEqual(CameraCaptureController.settingsByEnforcingHorizonLockHDRCompatibility(requested).aspectRatio, ratio)
            }
        }
    }
    @MainActor
    func testIP11OPT001EvictedSessionSurvivesRetirementDrain() async throws {
        guard #available(iOS 26.7, *) else { throw XCTSkip("26.7+ deallocation assertion workaround") }
        let runtime = SingleCameraSessionRuntime()
        let initialQuarantine = runtime.processLifetimeQuarantineCount
        weak var firstRetiredSession = runtime.session
        for _ in 0..<4 { runtime.recreateSessionPreservingFamily() }
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertNotNil(firstRetiredSession, "Evicted sessions must not deallocate on the affected OS")
        XCTAssertEqual(runtime.retiredSessionGenerationCount, 3)
        XCTAssertEqual(runtime.processLifetimeQuarantineCount, initialQuarantine + 1)
        XCTAssertTrue(firstRetiredSession?.inputs.isEmpty == true)
        XCTAssertTrue(firstRetiredSession?.outputs.isEmpty == true)
    }

    @MainActor
    func testUWGDC1119UltraWideDistortionCorrectionDefaultsOnAndPersists() throws {
        XCTAssertTrue(ShotGuideCaptureSettings.default.ultraWideDistortionCorrectionEnabled)
        let name = "UWGDC1119.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer {
            defaults.removePersistentDomain(forName: name)
            UltraWideGeometricCorrection.store(true)
        }
        XCTAssertTrue(CameraCaptureController.loadSettings(defaults: defaults).ultraWideDistortionCorrectionEnabled)
        var settings = ShotGuideCaptureSettings.default
        settings.ultraWideDistortionCorrectionEnabled = false
        CameraCaptureController.saveSettings(settings, defaults: defaults, arguments: [])
        XCTAssertFalse(CameraCaptureController.loadSettings(defaults: defaults).ultraWideDistortionCorrectionEnabled)
        XCTAssertFalse(UltraWideGeometricCorrection.isCorrectionEnabled)
    }

    @MainActor
    func testVIDREC925AVideoIntervalDefaultsOffAndLoadsLegacyValueSafely() throws {
        XCTAssertEqual(ShotGuideCaptureSettings.default.timeLapseIntervalSeconds, 0)
        let name = "VIDREC925A.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(CameraMode.video.rawValue, forKey: "camera.mode")
        XCTAssertEqual(CameraCaptureController.loadSettings(defaults: defaults).timeLapseIntervalSeconds, 0)
        defaults.set(0.5, forKey: "camera.timeLapse.interval")
        XCTAssertEqual(CameraCaptureController.loadSettings(defaults: defaults).timeLapseIntervalSeconds, 0)
        defaults.set(2, forKey: "camera.timeLapse.interval")
        XCTAssertEqual(CameraCaptureController.loadSettings(defaults: defaults).timeLapseIntervalSeconds, 2)
        defaults.set(0, forKey: "camera.timeLapse.interval")
        XCTAssertEqual(CameraCaptureController.loadSettings(defaults: defaults).timeLapseIntervalSeconds, 0)
    }

    func testVIDREC925ANativeVideoBufferRetainsPortraitWriterRotation() {
        XCTAssertEqual(TimeLapseRotationPolicy.residualRotationDegrees(
            capture: 90, applied: 0, mirrored: false
        ), 90)
    }

    func testPortraitCanvasPreviewStaysFixedWhileCaptureTurns() {
        for captureAngle in [0.0, 90.0, 180.0, 270.0] {
            let sensor = SensorUprightSnapshot(position: .back, deviceType: "wide",
                previewAngle: captureAngle, captureAngle: captureAngle)
            let resolution = CameraOrientationResolution(sensor: sensor, canvas: .followDevice,
                mirror: false, previewRotationDegrees: CameraCaptureService.portraitCanvasVideoPreviewAngle,
                captureRotationDegrees: captureAngle)
            let delivered = CameraSensorDriver.resolvePreviewOrientation(resolution,
                appliedRotation: 90, appliedMirroring: false)
            XCTAssertEqual(delivered.previewRotationDegrees, 0)
            XCTAssertEqual(resolution.captureRotationDegrees, captureAngle)
        }
    }

    func testHorizonReadyAudioPolicyKeepsVideoStrictAndRequiresCinematicLiveEvidence() {
        XCTAssertFalse(CameraCaptureService.horizonPipelineReady(renderedFrames: 0,
            audioRequired: true, inputChannels: 1, sampleRate: 48000, recordingAudioMode: true))
        XCTAssertFalse(CameraCaptureService.horizonPipelineReady(renderedFrames: 3,
            audioRequired: true, inputChannels: 0, sampleRate: 48000, recordingAudioMode: false))
        XCTAssertFalse(CameraCaptureService.horizonPipelineReady(renderedFrames: 3,
            audioRequired: true, inputChannels: 1, sampleRate: 48000, recordingAudioMode: false,
            automaticAudioSession: true, recentValidAudioSample: true))
        XCTAssertFalse(CameraCaptureService.horizonPipelineReady(renderedFrames: 3,
            audioRequired: true, inputChannels: 1, sampleRate: .nan, recordingAudioMode: true))
        XCTAssertFalse(CameraCaptureService.horizonPipelineReady(renderedFrames: 3,
            audioRequired: true, inputChannels: 1, sampleRate: 48000, recordingAudioMode: false,
            cinematicMode: true, automaticAudioSession: true, recentValidAudioSample: false))
        XCTAssertFalse(CameraCaptureService.horizonPipelineReady(renderedFrames: 3,
            audioRequired: true, inputChannels: 1, sampleRate: 48000, recordingAudioMode: false,
            cinematicMode: true, automaticAudioSession: false, recentValidAudioSample: true))
        XCTAssertFalse(CameraCaptureService.horizonPipelineReady(renderedFrames: 3,
            audioRequired: true, inputChannels: 1, sampleRate: 0, recordingAudioMode: false,
            cinematicMode: true, automaticAudioSession: true, recentValidAudioSample: true))
        XCTAssertFalse(CameraCaptureService.horizonPipelineReady(renderedFrames: 2,
            audioRequired: true, inputChannels: 1, sampleRate: 48000, recordingAudioMode: false,
            cinematicMode: true, automaticAudioSession: true, recentValidAudioSample: true))
        XCTAssertTrue(CameraCaptureService.horizonPipelineReady(renderedFrames: 3,
            audioRequired: true, inputChannels: 1, sampleRate: 48000, recordingAudioMode: false,
            cinematicMode: true, automaticAudioSession: true, recentValidAudioSample: true))
        XCTAssertTrue(CameraCaptureService.horizonPipelineReady(renderedFrames: 3,
            audioRequired: true, inputChannels: 1, sampleRate: 48000, recordingAudioMode: true))
        XCTAssertTrue(CameraCaptureService.horizonPipelineReady(renderedFrames: 3,
            audioRequired: false, inputChannels: 0, sampleRate: 0, recordingAudioMode: false))
    }

    func testHorizonGraphChangesRequireStoppedSession() {
        var video = ShotGuideCaptureSettings.default
        video.mode = .video
        video.horizonLockMode = .off
        var locked = video
        locked.horizonLockMode = .lock360
        XCTAssertFalse(CameraCaptureService.requiresStoppedHorizonTransition(previous: video, next: video))
        XCTAssertTrue(CameraCaptureService.requiresStoppedHorizonTransition(previous: video, next: locked))
        XCTAssertTrue(CameraCaptureService.requiresStoppedHorizonTransition(previous: locked, next: video))
        XCTAssertTrue(CameraCaptureService.requiresStoppedHorizonTransition(previous: locked, next: locked))
    }

    func testVIDREC926AAutomaticHorizonUsesSupportedFormatAndFrameRate() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video
        settings.videoResolution = .automatic
        settings.frameRate = 0
        let automatic = CameraCaptureService.horizonLockFormatRequest(settings)
        XCTAssertEqual(automatic.videoResolution, .hd1080)
        XCTAssertEqual(automatic.frameRate, 30)

        settings.videoResolution = CaptureVideoResolution(width: 4_032, height: 3_024)
        settings.frameRate = 60
        let explicit = CameraCaptureService.horizonLockFormatRequest(settings)
        XCTAssertEqual(explicit.videoResolution, settings.videoResolution)
        XCTAssertEqual(explicit.frameRate, 60)
    }

    func testVIDREC925AHorizonGraphErrorsRecoverToVideo() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video
        settings.horizonLockMode = .lock360
        let hardwareOverage = NSError(
            domain: AVFoundationErrorDomain,
            code: AVError.sessionHardwareCostOverage.rawValue
        )
        XCTAssertTrue(CameraCaptureController.shouldRecoverVideoAfterHorizonGraphError(
            error: hardwareOverage,
            settings: settings
        ))
        let unknownGraphError = NSError(domain: AVFoundationErrorDomain, code: AVError.unknown.rawValue)
        XCTAssertTrue(CameraCaptureController.shouldRecoverVideoAfterHorizonGraphError(
            error: unknownGraphError,
            settings: settings
        ))
        settings.horizonLockMode = .off
        XCTAssertFalse(CameraCaptureController.shouldRecoverVideoAfterHorizonGraphError(
            error: hardwareOverage,
            settings: settings
        ))
        settings.horizonLockMode = .lock360
        XCTAssertFalse(CameraCaptureController.shouldRecoverVideoAfterHorizonGraphError(
            error: NSError(domain: AVFoundationErrorDomain, code: AVError.mediaServicesWereReset.rawValue),
            settings: settings
        ))
    }

    func testVIDHZ913A1HorizonLockUsesVideoWriterAndPhotoPreviewFrames() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video
        settings.horizonLockMode = .lock360
        let videoGraph = CaptureGraphDescriptor.forSettings(settings)
        XCTAssertTrue(videoGraph.videoDataOutput)
        XCTAssertFalse(videoGraph.movieOutput)
        settings.mode = .photo
        XCTAssertTrue(CaptureGraphDescriptor.forSettings(settings).photoOutput)
        XCTAssertTrue(CaptureGraphDescriptor.forSettings(settings).videoDataOutput)
        XCTAssertFalse(CaptureGraphDescriptor.forSettings(settings).movieOutput)
        settings.horizonLockMode = .off
        XCTAssertFalse(CaptureGraphDescriptor.forSettings(settings).videoDataOutput)
    }

    func testALERT1126OnlyTheMostUrgentAlertIsPresented() {
        XCTAssertEqual(CameraAlert.front(takeFinishPending: true, thermalPending: true, errorPending: true), .finishTake)
        XCTAssertEqual(CameraAlert.front(takeFinishPending: false, thermalPending: true, errorPending: true), .thermal)
        XCTAssertEqual(CameraAlert.front(takeFinishPending: false, thermalPending: false, errorPending: true), .error)
        XCTAssertNil(CameraAlert.front(takeFinishPending: false, thermalPending: false, errorPending: false))
    }

    func testSAVEFMT1126ACaptureKeepsTheFormatChosenWhenItWasMade() throws {
        var png = ShotGuideCaptureSettings.default
        png.photoPNGChoice = true
        png.videoContainerChoice = .mp4
        SaveFormatConverter.update(from: png)
        defer { SaveFormatConverter.update(from: .default) }
        let snapshot = CaptureMetadataSnapshot.current(location: nil)
        SaveFormatConverter.update(from: .default)

        let stored = try JSONDecoder().decode(CaptureMetadataSnapshot.self,
                                              from: JSONEncoder().encode(snapshot.addingMediaFields([:])))
        XCTAssertEqual(stored.saveFormat, CaptureSaveFormat(container: .mp4, photoAsPNG: true))
        XCTAssertEqual(stored.settingCapturedAt(Date()).saveFormat, stored.saveFormat)
        XCTAssertEqual(stored.settingColorReference(nil).saveFormat, stored.saveFormat)
    }

    func testRECSESS1126ARecoveryFallbackKeepsTheChosenCameraForTheNextLaunch() throws {
        var chosen = ShotGuideCaptureSettings.default
        chosen.mode = .video
        chosen.position = .front
        chosen.frameRate = 60
        var fallback = chosen
        fallback.mode = .photo
        fallback.position = .back
        fallback.lensID = nil
        fallback.livePhotoEnabled = false
        let hold = try XCTUnwrap(CameraRecoveryHold(chosen: chosen, fallback: fallback))

        var running = fallback
        running.lensID = "picked-by-the-start"
        running.frameRate = 30
        running.gridEnabled.toggle()
        XCTAssertTrue(hold.isActive(for: running))
        let persisted = hold.settingsToPersist(running)
        XCTAssertEqual(persisted.mode, .video)
        XCTAssertEqual(persisted.position, .front)
        XCTAssertEqual(persisted.frameRate, 60)
        XCTAssertEqual(persisted.lensID, chosen.lensID)
        XCTAssertEqual(persisted.gridEnabled, running.gridEnabled)

        // A format the user picks during the fallback replaces the held one; the camera stays held.
        var picked = running
        picked.aspectRatio = chosen.aspectRatio == .sixteenByNine ? .fourByThree : .sixteenByNine
        var updatedHold = hold
        updatedHold.adoptFormatChange(from: running, to: picked)
        XCTAssertEqual(updatedHold.settingsToPersist(picked).aspectRatio, picked.aspectRatio)
        XCTAssertEqual(updatedHold.settingsToPersist(picked).frameRate, 60)
        XCTAssertEqual(updatedHold.settingsToPersist(picked).mode, .video)

        running.mode = .portrait
        XCTAssertFalse(hold.isActive(for: running))
        XCTAssertNil(CameraRecoveryHold(chosen: chosen, fallback: chosen))
    }

    @MainActor
    func testPHOTO48FIRST1126TheEndOfATransitionPutsTheShutterAnswerBackOnTheService() async {
        let controller = CameraCaptureController()
        let expected = controller.expectedPhotoBakesEffects
        // What a take or an earlier shot can leave behind.
        await controller.captureService.syncPhotoBakesEffects(!expected)
        controller.isModeTransitioning = true
        controller.isModeTransitioning = false
        for _ in 0..<200 {
            if await controller.captureService.bakesPhotoEffects == expected { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        let bakes = await controller.captureService.bakesPhotoEffects
        XCTAssertEqual(bakes, expected)
    }

    func testVIDEN914A1HorizonFailureKeepsVideoAndRestoresUnlockedFrameRate() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video
        settings.horizonLockMode = .lock360
        settings.frameRate = 60

        let resolved = CameraCaptureController.settingsAfterHorizonLockFailure(
            settings,
            unlockedFrameRate: 30
        )

        XCTAssertEqual(resolved.mode, .video)
        XCTAssertEqual(resolved.horizonLockMode, .off)
        XCTAssertEqual(resolved.frameRate, 30)
    }

    func testCODERV2701CinematicHorizonDoesNotBypassSupportValidation() async {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .cinematic
        settings.horizonLockMode = .lock360
        settings.hdrEnabled = true
        let support = await CameraCaptureService().horizonLockSupport(for: settings)
        // Even on hardware without Cinematic capture or motion, this request
        // must be rejected, never accepted as Horizon Lock Off.
        XCTAssertFalse(support.isSupported)
        XCTAssertNotNil(support.reason)
    }

    func testCODERV2701CinematicHorizonFailureDoesNotRestoreVideoFPS() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .cinematic
        settings.frameRate = 24
        settings.horizonLockMode = .lock360
        let recovered = CameraCaptureController.settingsAfterHorizonLockFailure(settings, unlockedFrameRate: 120)
        XCTAssertEqual(recovered.mode, .cinematic)
        XCTAssertEqual(recovered.frameRate, 24)
        XCTAssertEqual(recovered.horizonLockMode, .off)
        settings.videoResolution = .automatic
        XCTAssertEqual(CameraCaptureService.horizonLockFormatRequest(settings).videoResolution, .automatic)
        XCTAssertEqual(CameraCaptureService.horizonLockFormatRequest(settings).frameRate, 24)
    }

    func testVIDEN914A1HorizonFailurePreservesRequestedFrameRateWithoutStoredValue() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video
        settings.horizonLockMode = .lock360
        settings.frameRate = 60

        let resolved = CameraCaptureController.settingsAfterHorizonLockFailure(
            settings,
            unlockedFrameRate: nil
        )

        XCTAssertEqual(resolved.mode, .video)
        XCTAssertEqual(resolved.horizonLockMode, .off)
        XCTAssertEqual(resolved.frameRate, 60)
    }

    func testVIDEN914A1PersistedHorizonLockDoesNotBlockVideoModeSelection() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .photo
        settings.horizonLockMode = .lock360

        let selection = CameraModePolicyRegistry.standard.settingsBySelecting(
            .video,
            from: settings.contractSettings
        )
        settings.applyModeSelection(selection)

        XCTAssertEqual(settings.mode, .video)
        XCTAssertEqual(settings.horizonLockMode, .lock360)
    }

    func testHZHDR92301VideoHorizonLockCompatibilityTurnsHDROff() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video
        settings.horizonLockMode = .lock360
        settings.hdrEnabled = true

        let resolved = CameraCaptureController.settingsByEnforcingHorizonLockHDRCompatibility(
            settings
        )

        XCTAssertFalse(resolved.hdrEnabled)
        XCTAssertEqual(resolved.horizonLockMode, .lock360)
    }

    func testHZHDR92301PhotoHorizonLockCompatibilityKeepsHDR() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .photo
        settings.horizonLockMode = .lock360
        settings.hdrEnabled = true

        let resolved = CameraCaptureController.settingsByEnforcingHorizonLockHDRCompatibility(
            settings
        )

        XCTAssertTrue(resolved.hdrEnabled)
        XCTAssertEqual(resolved.horizonLockMode, .lock360)
    }

    @MainActor
    func testHZDFLT2701PersistedHorizonStartsOffWithoutOverridingHDR() throws {
        let name = "HZHDR92301.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(CameraMode.video.rawValue, forKey: "camera.mode")
        defaults.set("360_lock", forKey: "camera.video.horizonLockMode")
        defaults.set(true, forKey: "camera.hdr")

        let resolved = CameraCaptureController.loadSettings(defaults: defaults)

        XCTAssertEqual(resolved.mode, .video)
        XCTAssertEqual(resolved.horizonLockMode, .off)
        XCTAssertTrue(resolved.hdrEnabled)
    }

    @MainActor
    func testUITestStringBooleanOverridesLoadDeterministically() throws {
        let name = "VDRTRY9231.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(CameraMode.video.rawValue, forKey: "camera.mode")
        defaults.set("off", forKey: "camera.video.horizonLockMode")
        defaults.set("NO", forKey: "camera.hdr")
        defaults.set("YES", forKey: "camera.audio.enhancedMicrophoneEnabled")

        let resolved = CameraCaptureController.loadSettings(defaults: defaults)

        XCTAssertEqual(resolved.mode, .video)
        XCTAssertEqual(resolved.horizonLockMode, .off)
        XCTAssertFalse(resolved.hdrEnabled)
        // MICAUTO1019: Enhanced Microphone is removed; a stored YES is ignored.
    }

    func testTMPEX913A1RegionalPreferencesKeepIndependentLUTStrengths() throws {
        var preference = RegionalLUTPreference()
        preference.personIdentifier = "cool"
        preference.personIntensity = 0.25
        preference.backgroundIdentifier = "warm"
        preference.backgroundIntensity = 0.8
        preference.allIdentifier = "film"
        preference.allIntensity = 0.6
        preference.usesRegions = false
        let restored = try JSONDecoder().decode(
            RegionalLUTPreference.self, from: JSONEncoder().encode(preference)
        )
        XCTAssertFalse(restored.usesRegions)
        XCTAssertEqual(restored.personIdentifier, "cool")
        XCTAssertEqual(restored.personIntensity, 0.25)
        XCTAssertEqual(restored.backgroundIdentifier, "warm")
        XCTAssertEqual(restored.backgroundIntensity, 0.8)
        XCTAssertEqual(restored.allIdentifier, "film")
        XCTAssertEqual(restored.allIntensity, 0.6)
        XCTAssertEqual(LUTEditingTarget.allCases.map(\.title), ["All", "Person", "Background"])
    }

    func testAPPREF0908VideoJournalRetriesOnlyUnsavedDerivative() throws {
        let original = URL(fileURLWithPath: "/tmp/take/native.mov")
        let derivative = URL(fileURLWithPath: "/tmp/take/lut.mov")
        let partial = PendingDualCapturePhotoSave(videoURLs: [original, derivative], audioURLs: [], metadataSnapshot: nil)
            .recording(identifier: "native-asset", for: original, kind: .video)
            .recording(error: "denied", for: derivative, kind: .video)
        let resumed = try JSONDecoder().decode(PendingDualCapturePhotoSave.self,
            from: JSONEncoder().encode(partial))
        XCTAssertFalse(resumed.isComplete)
        XCTAssertEqual(resumed.pendingVideoURLs, [derivative])
        XCTAssertEqual(resumed.videoIdentifiers[original.path], "native-asset")
        let completed = resumed.recording(identifier: "lut-asset", for: derivative, kind: .video)
        XCTAssertTrue(completed.isComplete)
        XCTAssertEqual(completed.videoIdentifiers.count, 2)
    }

    func testAPPREF0908GuideSaveDoesNotOverwriteUnreadableLibrary() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = JSONGuideStore(url: url)
        let original = Data("invalid JSON".utf8)
        try original.write(to: url)
        XCTAssertThrowsError(try store.saveDocument(GuideDocument(name: "New")))
        XCTAssertEqual(try Data(contentsOf: url), original)
        let first = GuideDocument(name: "First")
        let second = GuideDocument(name: "Second")
        try store.save([first])
        try store.saveDocument(second)
        XCTAssertEqual(try store.load().map(\.id), [first.id, second.id])
        try store.saveDocument(second)
        XCTAssertEqual(try store.load().count, 2)
    }

    func testAPPREF0908LockedImportPreservesFailuresAndRetriesWithoutDuplicates() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("session")
        let destination = root.appendingPathComponent("imports")
        XCTAssertThrowsError(try LockedCaptureImporter.copySessionMedia(from: source, to: destination))
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let sourceURL: URL = {
            let path = source.standardizedFileURL.path
            guard path.hasPrefix("/private/var/") else { return source }
            return URL(fileURLWithPath: String(path.dropFirst("/private".count)))
        }()
        XCTAssertFalse(try LockedCaptureImporter.copySessionMedia(from: source, to: destination))
        let photo = source.appendingPathComponent("photo.heic")
        try Data([1, 2, 3]).write(to: photo)
        XCTAssertTrue(try LockedCaptureImporter.copySessionMedia(from: sourceURL, to: destination))
        XCTAssertTrue(try LockedCaptureImporter.copySessionMedia(from: sourceURL, to: destination))
        let imported = destination.appendingPathComponent("session/photo.heic")
        XCTAssertEqual(try Data(contentsOf: imported), Data([1, 2, 3]))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: imported.deletingLastPathComponent().path).count, 1)

        let outside = root.appendingPathComponent("outside.mov")
        try Data([7, 8, 9]).write(to: outside)
        let symlink = source.appendingPathComponent("escape.mov")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: outside)
        XCTAssertThrowsError(try LockedCaptureImporter.copySessionMedia(from: sourceURL, to: destination))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: destination.appendingPathComponent("session/escape.mov").path
        ))
        try FileManager.default.removeItem(at: symlink)

        try Data([9]).write(to: photo)
        XCTAssertThrowsError(try LockedCaptureImporter.copySessionMedia(from: sourceURL, to: destination))
        XCTAssertEqual(try Data(contentsOf: imported), Data([1, 2, 3]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: photo.path))
        XCTAssertEqual(try Data(contentsOf: outside), Data([7, 8, 9]))
    }

    func testMPHRES0908PhotoOutputSizesPreserveNativeAndAspect() {
        let native = [MultiPhotoDimensions(width: 640, height: 480),
                      MultiPhotoDimensions(width: 4032, height: 3024)]
        let sizes = MultiPhotoCaptureService.photoOutputDimensions(native: native)
        XCTAssertEqual(sizes.map { "\($0.width)x\($0.height)" },
                       ["640x480", "1280x960", "1920x1440", "2560x1920", "4032x3024"])
        XCTAssertEqual(MultiPhotoCaptureService.photoOutputDimensions(native: [native[0]]), [native[0]])
        XCTAssertEqual(
            MultiPhotoCaptureService.photoOutputDimensions(
                native: [MultiPhotoDimensions(width: 4224, height: 2376)]
            ).map { "\($0.width)x\($0.height)" },
            ["1280x720", "1920x1080", "2560x1440", "4224x2376"]
        )
    }

    func testMPHRES0908EncodedPhotoResizesAndPreservesOrientation() throws {
        let image = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 0.6))
            .cropped(to: CGRect(x: 0, y: 0, width: 2560, height: 1920))
        let cgImage = try XCTUnwrap(CIContext().createCGImage(image, from: image.extent))
        for type in [UTType.jpeg.identifier, UTType.heic.identifier] {
            let data = NSMutableData()
            let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
            CGImageDestinationAddImage(destination, cgImage, [kCGImagePropertyOrientation: 6] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            let original = data as Data
            let result = try MultiPhotoCaptureService.resizedPhotoData(original,
                requested: .init(width: 1280, height: 960))
            let source = try XCTUnwrap(CGImageSourceCreateWithData(result.data as CFData, nil))
            let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(decoded.width, 1280)
            XCTAssertEqual(decoded.height, 960)
            let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
            XCTAssertEqual(properties[kCGImagePropertyOrientation as String] as? Int, 6)
            XCTAssertEqual(result.dimensions, .init(width: 1280, height: 960))
            XCTAssertEqual(try MultiPhotoCaptureService.resizedPhotoData(original,
                requested: .init(width: 4032, height: 3024)).data, original)
            XCTAssertEqual(try MultiPhotoCaptureService.resizedPhotoData(original,
                requested: .init(width: 2560, height: 1920)).data, original)
        }
    }

    func testMPHRES0910EncodedPhotoKeepsSourceAspectAndDoesNotUpscale() throws {
        let image = CIImage(color: CIColor(red: 0.6, green: 0.4, blue: 0.2))
            .cropped(to: CGRect(x: 0, y: 0, width: 2400, height: 1600))
        let cgImage = try XCTUnwrap(CIContext().createCGImage(image, from: image.extent))
        let data = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        )
        let exif: [String: Any] = [
            kCGImagePropertyExifPixelXDimension as String: 2400,
            kCGImagePropertyExifPixelYDimension as String: 1600
        ]
        CGImageDestinationAddImage(destination, cgImage, [
            kCGImagePropertyOrientation as String: 6,
            kCGImagePropertyExifDictionary as String: exif
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let source = data as Data
        let resized = try MultiPhotoCaptureService.resizedPhotoData(
            source,
            requested: MultiPhotoDimensions(width: 1200, height: 900)
        )
        XCTAssertEqual(resized.dimensions, MultiPhotoDimensions(width: 1200, height: 800))
        let resizedSource = try XCTUnwrap(CGImageSourceCreateWithData(resized.data as CFData, nil))
        let resizedImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(resizedSource, 0, nil))
        XCTAssertEqual(resizedImage.width, 1200)
        XCTAssertEqual(resizedImage.height, 800)
        let resizedProperties = try XCTUnwrap(
            CGImageSourceCopyPropertiesAtIndex(resizedSource, 0, nil) as? [String: Any]
        )
        XCTAssertEqual(resizedProperties[kCGImagePropertyOrientation as String] as? Int, 6)
        let resizedExif = try XCTUnwrap(
            resizedProperties[kCGImagePropertyExifDictionary as String] as? [String: Any]
        )
        XCTAssertEqual(
            (resizedExif[kCGImagePropertyExifPixelXDimension as String] as? NSNumber)?.intValue,
            1200
        )
        XCTAssertEqual(
            (resizedExif[kCGImagePropertyExifPixelYDimension as String] as? NSNumber)?.intValue,
            800
        )

        let noUpscale = try MultiPhotoCaptureService.resizedPhotoData(
            source,
            requested: MultiPhotoDimensions(width: 3000, height: 2000)
        )
        XCTAssertEqual(noUpscale.data, source)
        XCTAssertEqual(noUpscale.dimensions, MultiPhotoDimensions(width: 2400, height: 1600))
    }

    @MainActor
    func testEDGE0908OverlayUsesPhotoViewport() throws {
        let view = CameraAnalysisOverlayView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        view.configure(sensorDriver: CameraSensorDriver(), visibleAspectRatio: 0.75,
                       rotationAngle: 90, histogramEnabled: true, zebraEnabled: false,
                       focusPeakingEnabled: true, waveformEnabled: false,
                       rgbParadeEnabled: false, vectorscopeEnabled: false)
        view.layoutIfNeeded()
        let metal = try XCTUnwrap(view.subviews.compactMap { $0 as? MTKView }.first)
        XCTAssertEqual(metal.frame, CGRect(x: 0, y: 162, width: 390, height: 520))
        XCTAssertTrue(metal.clipsToBounds)
        view.disconnect()
    }

    func testVID4K60PhysicalRearCameraReports4K60Capability() async throws {
#if targetEnvironment(simulator)
        throw XCTSkip("실제 센서 포맷은 iPhone에서 판정합니다.")
#else
        let capability = await CameraCaptureService().discoverCapabilities()
        let formats = capability.formats.filter {
            $0.position == .back
                && $0.width == 3840
                && $0.height == 2160
                && $0.maximumFrameRate >= 59
        }
        XCTAssertFalse(
            formats.isEmpty,
            "후면 물리 센서에서 3840x2160@60 이상의 포맷을 발견하지 못했습니다: \(capability.formats)"
        )
#endif
    }

    func testPHOTOS907APendingJournalRoundTripsWithPhotoType() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PHOTOS907A-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let jpeg = try makeJPEGFixture()
        let fileExtension = PendingPhotoLibraryMediaStore.photoFileExtension(for: jpeg)
        let job = PendingPhotoLibraryMedia(
            id: "photo-1",
            kind: .photo,
            payloadFilename: "media.\(fileExtension)",
            pairedVideoFilename: nil,
            originalFilename: "ShotGuide-Pending-photo-1.\(fileExtension)",
            isDeferredProxy: true,
            metadataSnapshot: nil
        )

        try PendingPhotoLibraryMediaStore.write(job, to: directory)
        let restored = try XCTUnwrap(PendingPhotoLibraryMediaStore.load(directory))

        XCTAssertEqual(fileExtension, "jpg")
        XCTAssertEqual(restored.id, job.id)
        XCTAssertEqual(restored.kind, .photo)
        XCTAssertEqual(restored.payloadFilename, "media.jpg")
        XCTAssertTrue(restored.isDeferredProxy)
    }

    func testVID4K60ResolutionSelectionUsesMaximumOnlyForNewResolution() {
        let options = [
            DualCaptureVideoOption(resolution: .hd1080, frameRate: 30, width: 1_920, height: 1_080),
            DualCaptureVideoOption(resolution: .uhd4K, frameRate: 30, width: 3_840, height: 2_160),
            DualCaptureVideoOption(resolution: .uhd4K, frameRate: 60, width: 3_840, height: 2_160)
        ]

        // FPSSEL1007: a portrait menu choice refers to the same sensor raster.
        let portrait4K = CaptureVideoResolution(width: 2_160, height: 3_840)
        XCTAssertEqual(preferredSensorVideoFrameRate(
            selectedResolution: portrait4K, currentResolution: .hd1080,
            currentFrameRate: 30, options: options
        ), 60)
        XCTAssertEqual(preferredSensorVideoFrameRate(
            selectedResolution: portrait4K, currentResolution: .uhd4K,
            currentFrameRate: 30, options: options
        ), 30)

        XCTAssertEqual(
            preferredSensorVideoFrameRate(
                selectedResolution: .uhd4K,
                currentResolution: .hd1080,
                currentFrameRate: 30,
                options: options
            ),
            60
        )
        XCTAssertEqual(
            preferredSensorVideoFrameRate(
                selectedResolution: .uhd4K,
                currentResolution: .uhd4K,
                currentFrameRate: 30,
                options: options
            ),
            30
        )
        XCTAssertEqual(
            preferredSensorVideoFrameRate(
                selectedResolution: .uhd4K,
                currentResolution: .uhd4K,
                currentFrameRate: 120,
                options: options
            ),
            60,
            "When the chosen resolution cannot sustain the current FPS, select that resolution's maximum supported FPS."
        )
    }

    private func sharedSourceFormat(
        _ id: String,
        width: Int,
        height: Int,
        maximumFrameRate: Double
    ) -> CameraFormat {
        CameraFormat(
            id: id,
            deviceID: "shared",
            position: .back,
            width: width,
            height: height,
            minimumFrameRate: 24,
            maximumFrameRate: maximumFrameRate,
            pixelFormatType: 0,
            supportsHDR: false,
            supportsMultiCam: false,
            supportsCinematicVideo: false,
            supportsSpatialVideo: false
        )
    }

    private func sharedSourceConfiguration(
        verticalResolution: CaptureVideoResolution,
        horizontalResolution: CaptureVideoResolution,
        verticalFrameRate: Double,
        horizontalFrameRate: Double
    ) -> DualAspectPreviewConfiguration {
        DualAspectPreviewConfiguration(
            lensConfiguration: DualAspectLensConfiguration(
                verticalLensID: "shared",
                horizontalLensID: "shared",
                sourcePolicy: .sharedSensorCrop
            ),
            verticalResolution: verticalResolution,
            horizontalResolution: horizontalResolution,
            verticalFrameRate: verticalFrameRate,
            horizontalFrameRate: horizontalFrameRate
        )
    }

    func testALLRUN9072SharedSourceUsesMinimumFormatForManualPaneCrops() {
        let formats = [
            sharedSourceFormat("1080p120", width: 1_920, height: 1_080, maximumFrameRate: 120),
            sharedSourceFormat("4k30", width: 3_840, height: 2_160, maximumFrameRate: 30),
            sharedSourceFormat("sensor4032", width: 4_032, height: 3_024, maximumFrameRate: 24)
        ]
        let configuration = sharedSourceConfiguration(
            verticalResolution: .hd1080,
            horizontalResolution: .hd1080,
            verticalFrameRate: 30,
            horizontalFrameRate: 30
        )

        XCTAssertEqual(
            CameraCaptureController.sharedDualAspectSourceResolution(
                configuration: configuration,
                formats: formats,
                physicalOrientation: .portrait
            ),
            CaptureVideoResolution(width: 3_840, height: 2_160)
        )
    }

    func testALLRUN9072SharedSourceAutomaticUsesMaximumRealResolutionBeforeFPS() {
        let formats = [
            sharedSourceFormat("4k60", width: 3_840, height: 2_160, maximumFrameRate: 60),
            sharedSourceFormat("sensor4032", width: 4_032, height: 3_024, maximumFrameRate: 24)
        ]
        let configuration = sharedSourceConfiguration(
            verticalResolution: .automatic,
            horizontalResolution: .automatic,
            verticalFrameRate: 60,
            horizontalFrameRate: 60
        )

        XCTAssertEqual(
            CameraCaptureController.sharedDualAspectSourceResolution(
                configuration: configuration,
                formats: formats,
                physicalOrientation: .portrait
            ),
            CaptureVideoResolution(width: 4_032, height: 3_024)
        )
    }

    func testALLRUN9072SharedSourceKeepsCropCapacityWhenRequestedFPSIsUnavailable() {
        let formats = [
            sharedSourceFormat("1080p120", width: 1_920, height: 1_080, maximumFrameRate: 120),
            sharedSourceFormat("4k30", width: 3_840, height: 2_160, maximumFrameRate: 30),
            sharedSourceFormat("sensor4032", width: 4_032, height: 3_024, maximumFrameRate: 24)
        ]
        let configuration = sharedSourceConfiguration(
            verticalResolution: .hd1080,
            horizontalResolution: .hd1080,
            verticalFrameRate: 60,
            horizontalFrameRate: 60
        )

        XCTAssertEqual(
            CameraCaptureController.sharedDualAspectSourceResolution(
                configuration: configuration,
                formats: formats,
                physicalOrientation: .portrait
            ),
            CaptureVideoResolution(width: 3_840, height: 2_160)
        )
    }

    func testALLRUN9072ResolutionTakesPriorityOverFrameRate() {
        let formats = [
            SensorVideoFormat(id: "4k", width: 3840, height: 2160,
                minimumFrameRate: 24, maximumFrameRate: 30, supportsMultiCam: true),
            SensorVideoFormat(id: "1080", width: 1920, height: 1080,
                minimumFrameRate: 24, maximumFrameRate: 60, supportsMultiCam: true)
        ]
        let front = SensorVideoCapability(deviceID: "front", position: .front,
            lensKind: .trueDepth, formats: formats)
        let back = SensorVideoCapability(deviceID: "back", position: .back,
            lensKind: .wide, formats: formats)
        let result = DualSensorVideoNegotiator().negotiate(front: front, back: back,
            requestedWidth: 3840, requestedHeight: 2160, requestedFrameRate: 60)
        XCTAssertEqual(result?.front.width, 3840)
        XCTAssertEqual(result?.back.width, 3840)
        XCTAssertEqual(result?.front.frameRate, 30)
        XCTAssertEqual(result?.back.frameRate, 30)
        XCTAssertTrue(result?.fallbackReasons.contains("front_frame_rate_fallback") == true)
    }

    func testALLRUN9072VideoConfigurationRestoresLegacyMainPane() throws {
        let config = DualCaptureVideoConfiguration(resolution: .uhd4K, frameRate: 30, codec: .hevc)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? [String: Any])
        json.removeValue(forKey: "mainPane")
        let restored = try JSONDecoder().decode(DualCaptureVideoConfiguration.self,
            from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(restored.mainPane, .back)
    }

    func testALLRUN9072RestoresLegacyAndUnifiedLayouts() {
        XCTAssertEqual(MultiCameraLayout.restored(rawValue: nil, legacyMode: .video,
            previewMode: .pictureInPicture, verticalFirst: true), .pictureInPicture)
        XCTAssertEqual(MultiCameraLayout.restored(rawValue: nil, legacyMode: .dualAspect,
            previewMode: .pictureInPicture, verticalFirst: false), .landscapeOnTop)
        XCTAssertEqual(MultiCameraLayout.restored(rawValue: "speaker", legacyMode: .dualAspect,
            previewMode: .equalSplit, verticalFirst: true), .speaker)
        XCTAssertEqual(MultiCameraLayout.restored(rawValue: nil, legacyMode: .dualCapture,
            previewMode: .equalSplit, verticalFirst: true), .equalSplit)
        // bbb0468 added the single-sensor Creator layout.
        XCTAssertEqual(MultiCameraLayout.allCases.count, 6)
        XCTAssertEqual(MultiCameraLayout.portraitOnTop.engineMode, .dualAspect)
        XCTAssertEqual(MultiCameraLayout.pictureInPicture.engineMode, .dualCapture)
    }

    func testALLRUN9072GraphIdentityIncludesBothSelectedSensors() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .dualCapture
        settings.dualFrontLensID = "rear-wide"
        settings.dualBackLensID = "rear-tele"
        let first = CaptureGraphSignature.forSettings(settings, dualAspectUsesIndependentLenses: false)
        settings.dualFrontLensID = "front"
        let second = CaptureGraphSignature.forSettings(settings, dualAspectUsesIndependentLenses: false)
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(first.canReconfigureInPlace(to: second))
        XCTAssertEqual(settings.contractSettings.lensID, "front")
    }

    func testMPLUT9071BCompositionUsesLUTDerivativeWhenAvailable() {
        let derivative = MultiPhotoDerivedAsset(
            id: "take-wide-lut",
            originalAssetID: "take-wide",
            role: .backWide,
            url: URL(string: "memory://take/derived/wide")!,
            lutIdentifier: "warm",
            lutIntensity: 0.7,
            byteCount: 3
        )
        let result = MultiPhotoCaptureService.compositionInputDataByAssetID(
            originals: ["take-wide": Data([0]), "take-tele": Data([1])],
            derivedAssets: [derivative],
            derivatives: [derivative.id: Data([2, 3, 4])]
        )

        XCTAssertEqual(result["take-wide"], Data([2, 3, 4]))
        XCTAssertEqual(result["take-tele"], Data([1]))
    }

    func testMPLUT9071BCompositionRejectsPartialLUTInputs() {
        let roles: [MultiCameraRole] = [.backUltraWide, .backWide, .backTelephoto]
        let assets = roles.enumerated().map { index, role in
            MultiPhotoAsset(
                id: "asset-\(index)",
                role: role,
                deviceID: role.rawValue,
                url: URL(string: "memory://take/\(index)")!,
                captureTimestamp: CaptureClock(nanoseconds: Int64(index)),
                timestampDeltaNanoseconds: Int64(index)
            )
        }
        let derivative = MultiPhotoDerivedAsset(
            id: "asset-0-lut",
            originalAssetID: "asset-0",
            role: .backUltraWide,
            url: URL(string: "memory://take/derived/0")!,
            lutIdentifier: "warm",
            lutIntensity: 1,
            byteCount: 1
        )

        XCTAssertFalse(MultiPhotoCaptureService.hasCompleteCompositionLUTInputs(
            assets: assets,
            derivedAssets: [derivative],
            derivatives: [derivative.id: Data([1])],
            requiredRoles: Set(roles)
        ))
    }

    func testSENUPR0971SensorRotationUsesPortraitAsZeroAndPersistsIndependently() throws {
        XCTAssertNil(CameraSensorRotation.automatic.videoRotationAngle)
        XCTAssertEqual(CameraSensorRotation.zero.videoRotationAngle, 90)
        XCTAssertEqual(CameraSensorRotation.ninety.videoRotationAngle, 180)
        XCTAssertEqual(CameraSensorRotation.oneEighty.videoRotationAngle, 270)
        XCTAssertEqual(CameraSensorRotation.twoSeventy.videoRotationAngle, 0)
        let selections: [String: CameraSensorRotation] = [
            MultiCameraRole.backWide.rawValue: .zero,
            MultiCameraRole.front.rawValue: .twoSeventy
        ]
        let restored = try JSONDecoder().decode(
            [String: CameraSensorRotation].self,
            from: JSONEncoder().encode(selections)
        )
        XCTAssertEqual(restored[MultiCameraRole.backWide.rawValue], .zero)
        XCTAssertEqual(restored[MultiCameraRole.front.rawValue], .twoSeventy)
        XCTAssertNil(restored[MultiCameraRole.backTelephoto.rawValue])
    }

    @MainActor
    func testLUTPreviewDeclaresItsDisplayColorSpace() throws {
        let preview = LUTCameraPreviewView(frame: CGRect(x: 0, y: 0, width: 32, height: 32))
        let metalView = try XCTUnwrap(preview.subviews.compactMap { $0 as? MTKView }.first)
        XCTAssertEqual((metalView.layer as? CAMetalLayer)?.colorspace?.name, CGColorSpace.displayP3)
        XCTAssertEqual(metalView.colorPixelFormat, .bgra8Unorm)
    }

    @MainActor
    func testMCFIX913B1PreviewTextureMatchesSavedBitmapWithoutDoubleGamma() throws {
        let preview = LUTCameraPreviewView(frame: CGRect(x: 0, y: 0, width: 4, height: 4))
        let view = try XCTUnwrap(preview.subviews.compactMap { $0 as? MTKView }.first)
        let dualPreview = DualAspectPreviewView(frame: CGRect(x: 0, y: 0, width: 4, height: 4))
        func metalViews(in parent: UIView) -> [MTKView] {
            parent.subviews.flatMap { child in
                if let metal = child as? MTKView { return [metal] }
                return metalViews(in: child)
            }
        }
        let previewSurfaces = [view] + metalViews(in: dualPreview)
        XCTAssertEqual(previewSurfaces.count, 3)
        let device = try XCTUnwrap(view.device)
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let context = CIContext(mtlDevice: device)
        let colorSpace = try XCTUnwrap((view.layer as? CAMetalLayer)?.colorspace)
        let bounds = CGRect(x: 0, y: 0, width: 4, height: 4)
        for color in [CIColor(red: 0.25, green: 0.25, blue: 0.25),
                      CIColor(red: 0.72, green: 0.28, blue: 0.12),
                      CIColor(red: 0.03, green: 0.65, blue: 0.9)] {
            let source = CIImage(color: color).cropped(to: bounds)
            var saved = [UInt8](repeating: 0, count: 64)
            context.render(source, toBitmap: &saved, rowBytes: 16, bounds: bounds,
                           format: .BGRA8, colorSpace: colorSpace)
            for surface in previewSurfaces {
                XCTAssertEqual(surface.colorPixelFormat, .bgra8Unorm)
                let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: surface.colorPixelFormat, width: 4, height: 4, mipmapped: false
                )
                descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
                descriptor.storageMode = .shared
                let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
                let command = try XCTUnwrap(queue.makeCommandBuffer())
                context.render(source, to: texture, commandBuffer: command,
                               bounds: bounds, colorSpace: colorSpace)
                command.commit()
                command.waitUntilCompleted()
                XCTAssertEqual(command.status, .completed)
                var displayed = [UInt8](repeating: 0, count: 64)
                texture.getBytes(&displayed, bytesPerRow: 16,
                                 from: MTLRegionMake2D(0, 0, 4, 4), mipmapLevel: 0)
                for channel in 0..<4 {
                    XCTAssertEqual(Double(displayed[channel]), Double(saved[channel]), accuracy: 1)
                }
            }
        }
    }

    @MainActor
    func testLUTPreviewFrameColorUsesRecordedPrimariesAndTransfer() async throws {
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, 4, 4,
            kCVPixelFormatType_32BGRA, nil, &buffer), kCVReturnSuccess)
        let pixels = try XCTUnwrap(buffer)
        let library = try await CameraLUTLibrary().load()
        let builtIn = try XCTUnwrap(library.first { !$0.isIdentity && !$0.isUserImported })
        let imported = CameraLUTItem(cube: try CubeLUTParser().parse(
            "LUT_3D_SIZE 2\n0.05 0 0\n0.9 0.1 0\n0.1 0.8 0\n1 0.9 0\n0 0.1 0.8\n0.9 0.2 0.9\n0.1 0.9 0.8\n1 1 0.9",
            identifier: "user-color-fixture"
        ))
        let source = CIImage(color: CIColor(red: 0.72, green: 0.28, blue: 0.12))
            .cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4))
        let context = CIContext()
        let displaySpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3))
        for (primaries, transfer, matrix) in [
            (AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrix_ITU_R_709_2),
            (AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunction_ITU_R_2100_HLG, AVVideoYCbCrMatrix_ITU_R_2020),
            (AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunction_SMPTE_ST_2084_PQ, AVVideoYCbCrMatrix_ITU_R_2020)
        ] {
            CVBufferSetAttachment(pixels, kCVImageBufferColorPrimariesKey, primaries as CFString, .shouldPropagate)
            CVBufferSetAttachment(pixels, kCVImageBufferTransferFunctionKey, transfer as CFString, .shouldPropagate)
            CVBufferSetAttachment(pixels, kCVImageBufferYCbCrMatrixKey, matrix as CFString, .shouldPropagate)
            var description: CMVideoFormatDescription?
            XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: kCFAllocatorDefault, imageBuffer: pixels,
                formatDescriptionOut: &description), noErr)
            let preview = CameraVideoColorProfile.read(from: pixels)
            let saved = CameraVideoColorProfile.read(from: try XCTUnwrap(description))
            XCTAssertEqual(preview.colorPrimaries, saved.colorPrimaries)
            XCTAssertEqual(preview.transferFunction, saved.transferFunction)
            XCTAssertEqual(preview.yCbCrMatrix, saved.yCbCrMatrix)
            XCTAssertEqual(preview.colorContract.input.range, .full)
            XCTAssertEqual(saved.colorContract.input.range, .video)
            for item: CameraLUTItem? in [nil, builtIn, imported] {
                let previewImage: CIImage
                let savedImage: CIImage
                if let item {
                    previewImage = try XCTUnwrap(CameraLUTRenderer.filteredImage(
                        source, item: item, intensity: 0.75, colorContract: preview.colorContract))
                    savedImage = try XCTUnwrap(CameraLUTRenderer.filteredImage(
                        source, item: item, intensity: 0.75, colorContract: saved.colorContract))
                } else {
                    previewImage = source
                    savedImage = source
                }
                var actual = [Float](repeating: 0, count: 4)
                var expected = actual
                context.render(previewImage, toBitmap: &actual, rowBytes: 16,
                    bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: displaySpace)
                context.render(savedImage, toBitmap: &expected, rowBytes: 16,
                    bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: displaySpace)
                for index in 0..<4 {
                    XCTAssertEqual(actual[index], expected[index], accuracy: 0.0001)
                }
            }
        }
    }

    func testLUTFocusUsesFullTargetRotationWhenPreviewBufferIsAlreadyRotated() {
        let sensor = SensorUprightSnapshot(
            position: .back,
            deviceType: "wide",
            previewAngle: 90,
            captureAngle: 90,
            orientationEpoch: 7
        )
        let target = CameraOrientationResolution(
            sensor: sensor,
            canvas: .followDevice,
            mirror: false,
            physicalOrientation: .portrait,
            previewRotationDegrees: 90,
            captureRotationDegrees: 90,
            orientationEpoch: 7
        )
        let rendered = CameraSensorDriver.resolvePreviewOrientation(
            target,
            appliedRotation: 90,
            appliedMirroring: false
        )
        XCTAssertEqual(rendered.previewRotationDegrees, 0, accuracy: 0.0001)

        let mapped = CameraSensorDriver.deviceFocusPoint(
            fromDisplayPoint: CGPoint(x: 0.2, y: 0.3),
            renderedOrientation: rendered,
            targetOrientation: target,
            fallbackRotation: 0,
            fallbackMirrored: false
        )
        XCTAssertEqual(mapped.x, 0.3, accuracy: 0.0001)
        XCTAssertEqual(mapped.y, 0.8, accuracy: 0.0001)

        let driver = CameraSensorDriver()
        driver.setPreviewOrientationTarget(target)
        XCTAssertEqual(driver.previewOrientationTargetSnapshot?.previewRotationDegrees, 90)
        driver.setOrientationResolution(nil)
        XCTAssertNil(driver.previewOrientationTargetSnapshot)
    }

    func testSharedDualAspectGuidesMapPortraitCenterAndCenterHorizontalCrop() throws {
        let bounds = CGRect(x: 0, y: 0, width: 390, height: 600)
        let first = DualAspectPreviewLayout.resolve(
            in: bounds, sharedSensor: true, sourceSize: CGSize(width: 1200, height: 1600),
            verticalCenter: CGPoint(x: 0, y: 0.5), horizontalCenter: CGPoint(x: 0.5, y: 0.5)
        )
        let source = try XCTUnwrap(first.sourceFrame)
        XCTAssertEqual(source.width, bounds.width - 4, accuracy: 0.01)
        XCTAssertLessThanOrEqual(source.height, bounds.height - 4)
        XCTAssertTrue(bounds.contains(source))
        XCTAssertEqual(source.width / source.height, 0.75, accuracy: 0.001)
        XCTAssertEqual(first.verticalFrame.minX, source.minX, accuracy: 0.01)
        XCTAssertEqual(first.verticalFrame.height, source.height, accuracy: 0.01)
        XCTAssertEqual(first.horizontalFrame.midY, source.midY, accuracy: 0.01)
        XCTAssertEqual(first.horizontalFrame.width, source.width, accuracy: 0.01)
        XCTAssertEqual(first.verticalFrame.width / first.verticalFrame.height, 9.0 / 16.0, accuracy: 0.001)
        XCTAssertEqual(first.horizontalFrame.width / first.horizontalFrame.height, 16.0 / 9.0, accuracy: 0.001)
        let second = DualAspectPreviewLayout.resolve(
            in: bounds, sharedSensor: true, sourceSize: CGSize(width: 1200, height: 1600),
            verticalCenter: CGPoint(x: 1, y: 0.5), horizontalCenter: CGPoint(x: 0.5, y: 1)
        )
        XCTAssertEqual(second.sourceFrame, source)
        XCTAssertEqual(second.verticalFrame.maxX, source.maxX, accuracy: 0.01)
        XCTAssertEqual(second.horizontalFrame.minY, source.minY, accuracy: 0.01)
    }

    @MainActor
    func testMultiCamPreviewDoesNotAttachToStoppedGraph() async {
        let service = MultiCamCaptureService()
        let front = AVCaptureVideoPreviewLayer()
        let back = AVCaptureVideoPreviewLayer()
        let attachmentID = await service.attachPreviewConnections(frontLayer: front, backLayer: back)
        XCTAssertNil(attachmentID)
        XCTAssertNil(front.session)
        XCTAssertNil(back.session)
    }

    @MainActor
    func testCIBLK913A1InactiveRegionalLUTKeepsNativePreview() {
        let controller = CameraCaptureController(capability: .init(hasBackCamera: true))
        for mode: CameraMode in [.cinematic, .portrait] {
            controller.settings.mode = mode
            // No available regional cubes means no processed frames are requested.
            // The view must therefore keep the native preview, not an empty Metal view.
            XCTAssertNil(controller.activeRegionalLUT)
            XCTAssertNil(controller.activePreviewLUT)
        }
    }

    @MainActor
    func testCIBLK913A1RegionalPreviewTracksEffectiveSelection() async throws {
        let defaults = UserDefaults.standard
        let key = "camera.lut.regions.\(CameraMode.cinematic.rawValue)"
        let original = defaults.object(forKey: key)
        defer {
            if let original { defaults.set(original, forKey: key) }
            else { defaults.removeObject(forKey: key) }
        }
        defaults.set(try JSONEncoder().encode(RegionalLUTPreference()), forKey: key)
        let controller = CameraCaptureController(capability: .init(hasBackCamera: true))
        controller.settings.mode = .cinematic
        // The bundled library (30 cubes) takes about 2 s to parse on device; allow 5 s.
        for _ in 0..<500 where controller.availableLUTs.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        let item = try XCTUnwrap(controller.availableLUTs.first { !$0.isIdentity })
        // Person/background looks are switched off (`supportsRegionalLUT` is false): a selection is for the whole
        // frame and no regional look is ever active.
        XCTAssertFalse(controller.supportsRegionalLUT)
        controller.selectEditingLUT(item.id)
        controller.setEditingLUTIntensity(1)
        XCTAssertNil(controller.activeRegionalLUT)
        // VIDLIVE1112 (user): Cinematic cannot grade while recording, so no look applies there, on the viewfinder either.
        XCTAssertNil(controller.activePreviewLUT)
        // The same selection applies in Photo.
        controller.settings.mode = .photo
        XCTAssertEqual(controller.activePreviewLUT?.id, item.id)
        controller.selectEditingLUT("identity")
        XCTAssertNil(controller.activePreviewLUT)
    }

    @MainActor
    func testSelectingCurrentModePreservesPreviewControlsWithoutReconfiguration() {
        let controller = CameraCaptureController(capability: .init(hasBackCamera: true))
        var settings = controller.settings
        settings.mode = .photo
        settings.histogramEnabled = true
        settings.focusPeakingEnabled = true
        controller.settings = settings
        XCTAssertTrue(controller.availableModes.contains(.photo))

        controller.setMode(.photo)

        XCTAssertEqual(controller.settings, settings)
        XCTAssertFalse(controller.isModeTransitioning)
        XCTAssertFalse(controller.isBusy)
    }

    @MainActor
    func testPHLUT9071ACancelledTransitionReleasesBusyBeforePhotoLUTAndControls() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.arguments.contains("-ShotGuideCameraDemo"),
                          "Run with the Simulator demo test-host argument; no physical sensor claim.")
        for suspend in [false, true] {
            let controller = CameraCaptureController()
            defer { controller.stop() }
            controller.settings.mode = .creator
            func waitForReady() async throws {
                for _ in 0..<200 {
                    if controller.accessState == .ready && controller.activeCaptureGraph != .none
                        && !controller.isModeTransitioning && !controller.isBusy { return }
                    try await Task.sleep(for: .milliseconds(10))
                }
                XCTFail("Camera did not release transition ownership")
            }
            controller.start()
            try await waitForReady()
            controller.setMode(.photo)
            XCTAssertTrue(controller.isModeTransitioning)
            XCTAssertTrue(controller.isBusy)
            if suspend { controller.suspendForBackground() } else { controller.stop() }
            XCTAssertFalse(controller.isModeTransitioning)
            XCTAssertFalse(controller.isBusy, "Cancelled startup must release its busy state")
            controller.start()
            try await waitForReady()
            for _ in 0..<500 where controller.availableLUTs.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            let lut = try XCTUnwrap(controller.availableLUTs.first { !$0.isIdentity })
            controller.selectLUT(lut.id)
            XCTAssertEqual(controller.selectedLUTIdentifier, lut.id)
            var zoomed = controller.settings
            zoomed.zoomFactor = 2
            controller.applySettings(zoomed)
            XCTAssertEqual(controller.settings.zoomFactor, 2)
            controller.setMode(.portrait)
            XCTAssertEqual(controller.settings.mode, .portrait, "Mode must apply rather than defer forever")
            try await waitForReady()
            XCTAssertFalse(controller.isBusy)
        }
    }

    func testDualAspectStartupWaitsForIndependentLensDriversBeforeGraphIsPublished() {
        let configuration = DualAspectLensConfiguration(
            verticalLensID: "rear-wide",
            horizontalLensID: "rear-telephoto"
        )
        let supported = DualAspectLensSupportReport(
            isSupported: true,
            verticalLensID: "rear-wide",
            horizontalLensID: "rear-telephoto",
            hardwareCost: 0.5,
            systemPressureCost: 0.7,
            reason: nil
        )

        XCTAssertTrue(CameraCaptureController.dualAspectReadinessUsesIndependentDrivers(
            configuration: configuration,
            support: supported
        ))
        XCTAssertEqual(supported.sourcePolicy, .independentSensors)
        XCTAssertFalse(CameraCaptureController.dualAspectReadinessUsesIndependentDrivers(
            configuration: DualAspectLensConfiguration(
                verticalLensID: "rear-wide",
                horizontalLensID: "rear-wide"
            ),
            support: supported
        ))
        XCTAssertFalse(CameraCaptureController.dualAspectReadinessUsesIndependentDrivers(
            configuration: configuration,
            support: .unavailable("unsupported")
        ))
    }

    func testPersistedCreativeLUTRequestsFramesBeforeLibraryLoad() {
        XCTAssertFalse(CameraCaptureController.requiresLUTPreviewFrames(
            identifier: "identity",
            intensity: 1
        ))
        XCTAssertFalse(CameraCaptureController.requiresLUTPreviewFrames(
            identifier: "shotguide-warm",
            intensity: 0
        ))
        XCTAssertTrue(CameraCaptureController.requiresLUTPreviewFrames(
            identifier: "shotguide-warm",
            intensity: 0.5
        ))
    }

    func testVideoOutputStoragePolicyAddsOnlyDistinctProcessingOriginals() {
        let frontProcessed = URL(fileURLWithPath: "/tmp/front-processed.mov")
        let backProcessed = URL(fileURLWithPath: "/tmp/back-processed.mov")
        let frontOriginal = URL(fileURLWithPath: "/tmp/front-original.mov")
        let backOriginal = URL(fileURLWithPath: "/tmp/back-original.mov")

        XCTAssertEqual(
            CameraCaptureController.videoOutputURLs(
                processed: [frontProcessed, backProcessed],
                processingOriginals: [frontOriginal, backOriginal],
                storagePolicy: .processedOnly
            ),
            [frontProcessed, backProcessed]
        )
        XCTAssertEqual(
            CameraCaptureController.videoOutputURLs(
                processed: [frontProcessed, backProcessed],
                processingOriginals: [frontOriginal, backOriginal],
                storagePolicy: .originalAndProcessed
            ),
            [frontProcessed, backProcessed, frontOriginal, backOriginal]
        )
        XCTAssertEqual(
            CameraCaptureController.videoOutputURLs(
                processed: [frontProcessed, backProcessed],
                processingOriginals: [frontProcessed, backOriginal, backOriginal],
                storagePolicy: .originalAndProcessed
            ),
            [frontProcessed, backProcessed, backOriginal]
        )
    }

    func testMultiPhotoProcessingIdentityRejectsStaleLifecycleOrReplacement() {
        let previous = MultiPhotoProcessingIdentity(lifecycleGeneration: 4, sequence: 1)
        let current = MultiPhotoProcessingIdentity(lifecycleGeneration: 5, sequence: 2)

        XCTAssertTrue(CameraCaptureController.isCurrentMultiPhotoProcessing(
            previous,
            activeIdentity: previous,
            lifecycleGeneration: 4
        ))
        XCTAssertFalse(CameraCaptureController.isCurrentMultiPhotoProcessing(
            previous,
            activeIdentity: previous,
            lifecycleGeneration: 5
        ))
        XCTAssertFalse(CameraCaptureController.isCurrentMultiPhotoProcessing(
            previous,
            activeIdentity: current,
            lifecycleGeneration: 5
        ))
        XCTAssertTrue(CameraCaptureController.isCurrentMultiPhotoProcessing(
            current,
            activeIdentity: current,
            lifecycleGeneration: 5
        ))
    }

    func testGridPresetsProvideStablePreviewGeometry() {
        XCTAssertEqual(CameraGridPreset.off.normalizedSegments.count, 0)
        XCTAssertEqual(CameraGridPreset.thirds.normalizedSegments.count, 4)
        XCTAssertEqual(CameraGridPreset.fourByFour.normalizedSegments.count, 6)
        XCTAssertEqual(CameraGridPreset.centerCross.normalizedSegments.count, 2)
        XCTAssertEqual(CameraGridPreset.goldenRatio.normalizedSegments.count, 153)
        XCTAssertEqual(CameraGridPreset.square.segments(in: CGSize(width: 400, height: 200)).count, 4)
        XCTAssertEqual(
            CameraGridPreset.square.segments(in: CGSize(width: 400, height: 200)).first?.0,
            CGPoint(x: 100, y: 0)
        )
    }

    func testGridSettingsKeepBuiltInLayerAndOverlaySelectionAdditive() {
        var settings = ShotGuideCaptureSettings.default
        settings.gridPreset = .thirds
        settings.overlayGridSlot = .two

        XCTAssertEqual(settings.previewGridLayers.map(\.kind), [.preset(.thirds)])

        settings.nByNGridDimension = 6
        XCTAssertEqual(settings.resolvedNByNGridDimension, 6)
        XCTAssertEqual(settings.previewGridLayers.map(\.kind), [.nByN(6)])

        settings.nByNGridDimension = 100
        XCTAssertEqual(settings.resolvedNByNGridDimension, CameraGridLayerKind.maximumDimension)
        settings.gridEnabled = false
        XCTAssertTrue(settings.previewGridLayers.isEmpty)
        XCTAssertNil(settings.overlayGridSlot)
    }

    func testOverlayGridSlotsMigrationAndAtomicPersistence() throws {
        XCTAssertEqual(CameraOverlayGridSlot.allCases.map(\.rawValue), [1, 2, 3, 4, 5])
        XCTAssertEqual(
            CameraGridSelectionMigration.resolve(
                overlaySlotRawValue: 3,
                presetRawValue: CameraGridPreset.goldenRatio.rawValue,
                legacyEnabled: true
            ),
            CameraGridSelectionState(preset: .goldenRatio, overlaySlot: .three)
        )
        XCTAssertEqual(
            CameraGridSelectionMigration.resolve(
                overlaySlotRawValue: nil,
                presetRawValue: CameraGridPreset.fourByFour.rawValue,
                legacyEnabled: true
            ),
            CameraGridSelectionState(preset: .fourByFour, overlaySlot: nil)
        )
        XCTAssertEqual(
            CameraGridSelectionMigration.resolve(
                overlaySlotRawValue: 9,
                presetRawValue: nil,
                legacyEnabled: true
            ),
            CameraGridSelectionState(preset: .thirds, overlaySlot: nil)
        )

        XCTAssertEqual(
            CameraGridSelectionMigration.resolve(
                overlaySlotRawValue: 2,
                presetRawValue: CameraGridPreset.thirds.rawValue,
                legacyEnabled: true,
                nByNDimension: 6
            ),
            CameraGridSelectionState(preset: .off, overlaySlot: .two, nByNDimension: 6)
        )

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CAM30GRID1-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = OverlayGridStore(fileURL: directory.appendingPathComponent("library.json"))
        let slotOne = OverlayVectorDocument(paths: [
            OverlayVectorPath(
                points: [.init(x: 0, y: 0), .init(x: 1, y: 1)],
                lineWidth: 3,
                kind: .line,
                strokeColor: .cyan,
                dashPattern: [2, 4]
            )
        ], version: 3)
        let slotFive = OverlayVectorDocument(paths: [
            OverlayVectorPath(
                points: [
                    .init(x: 0, y: 0),
                    .init(x: 0.25, y: 0.5),
                    .init(x: 0.75, y: 0.5),
                    .init(x: 1, y: 1)
                ],
                kind: .cubicBezier
            )
        ], version: 3)

        var library = try store.replace(slotOne, in: .one, library: .empty)
        library = try store.replace(slotFive, in: .five, library: library)
        let reloaded = try store.load()
        XCTAssertEqual(reloaded.configuredSlots, [.one, .five])
        XCTAssertEqual(reloaded.document(for: .one), slotOne)
        XCTAssertEqual(reloaded.document(for: .five), slotFive)
        XCTAssertEqual(reloaded.document(for: .one)?.paths.first?.strokeColor, .cyan)
        XCTAssertEqual(reloaded.document(for: .one)?.paths.first?.dashPattern, [2, 4])
        XCTAssertThrowsError(
            try store.replace(.init(), in: .two, library: library)
        )
        XCTAssertEqual(try store.load(), reloaded)
    }

    func testOverlayGridPhotoStorePersistsReplacesRemovesAndRecoversCorruption() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GRDPH8311-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = OverlayGridPhotoStore(
            manifestURL: directory.appendingPathComponent("manifest.json")
        )
        let firstPhoto = try makeJPEGFixture()

        var library = try store.replace(firstPhoto, in: .one, library: .empty)
        XCTAssertEqual(library.configuredSlots, [.one])
        XCTAssertEqual(try store.data(for: .one, library: library), firstPhoto)
        XCTAssertNotNil(store.previewImage(for: .one, library: library))

        library = try store.replace(firstPhoto, in: .five, library: library)
        XCTAssertEqual(try store.load().configuredSlots, [.one, .five])
        XCTAssertThrowsError(try store.replace(Data("not an image".utf8), in: .one, library: library))
        XCTAssertEqual(try store.data(for: .one, library: library), firstPhoto)

        library = try store.remove(from: .one, library: library)
        XCTAssertEqual(library.configuredSlots, [.five])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.photoFileURL(for: .one).path))

        try Data("corrupt".utf8).write(to: store.photoFileURL(for: .five), options: .atomic)
        let recovered = try store.load()
        XCTAssertTrue(recovered.configuredSlots.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.photoFileURL(for: .five).path))
        XCTAssertEqual(try store.load(), .empty)
    }

    // PHOTOJOB1019: a photo file that exists but cannot be read right now (data protection while
    // locked, for example) must keep its file and manifest entry; only readable-but-corrupt files go.
    func testPHOTOJOB1019UnreadableOverlayPhotoIsKeptNotDeleted() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PHOTOJOB1019-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        let store = OverlayGridPhotoStore(manifestURL: directory.appendingPathComponent("manifest.json"))
        let library = try store.replace(try makeJPEGFixture(), in: .one, library: .empty)
        let photoURL = store.photoFileURL(for: .one)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: photoURL.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: photoURL.path) }

        let reloaded = try store.load()
        XCTAssertEqual(reloaded.configuredSlots, library.configuredSlots)
        XCTAssertTrue(FileManager.default.fileExists(atPath: photoURL.path))
    }

    // MICAUTO1019: Enhanced Microphone is removed (it forced multi-cam formats), and the
    // Auto/All microphone choice defaults to Auto and survives a save/load round trip.
    @MainActor
    func testMICAUTO1019MicrophoneModeDefaultsToAutoAndEnhancedMicrophoneStaysOff() throws {
        let suite = "MICAUTO1019-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "camera.audio.enhancedMicrophoneEnabled")

        let loaded = CameraCaptureController.loadSettings(defaults: defaults)
        XCTAssertEqual(loaded.effectiveMicrophoneMode, .auto)

        var settings = loaded
        settings.enforceAudioPolicy()

        settings.microphoneMode = .all
        CameraCaptureController.saveSettings(settings, defaults: defaults, arguments: [])
        XCTAssertEqual(CameraCaptureController.loadSettings(defaults: defaults).effectiveMicrophoneMode, .all)
    }

    // MICROUTE1026C: the microphone menu offers Auto plus the five named routes.
    // `all` stays decodable so a stored value from the Auto/All era still loads,
    // but it is not a choice.
    func testMicrophoneModesExposeTheFiveNamedRoutes() {
        XCTAssertEqual(
            CaptureMicrophoneMode.selectable,
            [.auto, .front, .back, .system, .airPods, .aux]
        )
        XCTAssertFalse(CaptureMicrophoneMode.selectable.contains(.all))
        XCTAssertEqual(CaptureMicrophoneMode(rawValue: "all"), .all)
        XCTAssertEqual(CaptureMicrophoneMode(rawValue: "airpods"), .airPods)
    }

    func testMicrophoneModesMapToThePolicyRoutes() {
        XCTAssertNil(CaptureMicrophoneMode.auto.requestedRoute)
        XCTAssertNil(CaptureMicrophoneMode.all.requestedRoute, "legacy all follows the ladder")
        XCTAssertEqual(CaptureMicrophoneMode.front.requestedRoute, .front)
        XCTAssertEqual(CaptureMicrophoneMode.back.requestedRoute, .back)
        XCTAssertEqual(CaptureMicrophoneMode.system.requestedRoute, .system)
        XCTAssertEqual(CaptureMicrophoneMode.airPods.requestedRoute, .airPods)
        XCTAssertEqual(CaptureMicrophoneMode.aux.requestedRoute, .aux)
    }

    func testMicrophoneModeTitles() {
        XCTAssertEqual(CaptureMicrophoneMode.auto.title, "Auto")
        XCTAssertEqual(CaptureMicrophoneMode.back.title, "Back")
        XCTAssertEqual(CaptureMicrophoneMode.aux.title, "Ext")
        XCTAssertEqual(CaptureMicrophoneMode.all.title, "Auto", "legacy value reads as Auto")
    }

    func testModePickerCommitsOnlyFinalSnappedModeOnce() {
        var reducer = ModePickerInteractionReducer()
        let gestureID = UUID()
        reducer.reduce(.beginDrag(gestureID: gestureID), currentMode: .photo)
        reducer.reduce(
            .updateDrag(gestureID: gestureID, pendingMode: .video),
            currentMode: .photo
        )
        reducer.reduce(
            .updateDrag(gestureID: gestureID, pendingMode: .multiPhoto),
            currentMode: .photo
        )

        XCTAssertEqual(
            reducer.reduce(
                .snap(gestureID: gestureID, finalMode: .multiPhoto),
                currentMode: .photo
            ),
            .selectMode(.multiPhoto)
        )
        XCTAssertEqual(reducer.commitCount, 1)
        XCTAssertEqual(reducer.phase, .idle)
        XCTAssertNil(
            reducer.reduce(
                .snap(gestureID: gestureID, finalMode: .video),
                currentMode: .photo
            )
        )
        XCTAssertEqual(reducer.commitCount, 1)
    }

    func testModePickerDoesNotCommitBeforeFinalSnap() {
        var reducer = ModePickerInteractionReducer()
        let gestureID = UUID()
        reducer.reduce(.beginDrag(gestureID: gestureID), currentMode: .photo)
        reducer.reduce(
            .updateDrag(gestureID: gestureID, pendingMode: .video),
            currentMode: .photo
        )

        XCTAssertEqual(reducer.phase, .dragging)
        XCTAssertEqual(reducer.state.pendingMode, .video)
        XCTAssertEqual(reducer.commitCount, 0)
    }

    func testModePickerCenterResolverChoosesNearestMode() {
        XCTAssertEqual(
            ModePickerCenterResolver.nearestID(
                centers: ["video": 72, "photo": 118],
                viewportCenter: 105,
                horizontalDrag: 12
            ),
            "photo"
        )
    }

    func testModePickerCenterResolverBreaksTieInDragDirection() {
        let centers = ["left": 71.0, "right": 139.0]
        XCTAssertEqual(
            ModePickerCenterResolver.nearestID(
                centers: centers,
                viewportCenter: 105,
                horizontalDrag: -20
            ),
            "right"
        )
        XCTAssertEqual(
            ModePickerCenterResolver.nearestID(
                centers: centers,
                viewportCenter: 105,
                horizontalDrag: 20
            ),
            "left"
        )
    }

    func testModePickerSwipeResolverSnapsToNearestReleasedPosition() {
        XCTAssertEqual(
            ModePickerSwipeResolver.targetIndex(
                currentIndex: 1,
                count: 4,
                translation: -40
            ),
            2
        )
        XCTAssertEqual(
            ModePickerSwipeResolver.targetIndex(
                currentIndex: 2,
                count: 4,
                translation: 40
            ),
            1
        )
        XCTAssertEqual(
            ModePickerSwipeResolver.targetIndex(
                currentIndex: 0,
                count: 4,
                translation: 64
            ),
            0
        )
        XCTAssertEqual(
            ModePickerSwipeResolver.targetIndex(
                currentIndex: 1,
                count: 5,
                translation: -160
            ),
            3
        )
    }

    func testModeClassification() {
        XCTAssertTrue(CameraMode.photo.isPhotoMode)
        XCTAssertTrue(CameraMode.multiPhoto.isPhotoMode)
        XCTAssertTrue(CameraMode.portrait.isPhotoMode)
        XCTAssertFalse(CameraMode.video.isPhotoMode)
        XCTAssertTrue(CameraMode.cinematic.requiresVideoRecording)
        XCTAssertTrue(CameraMode.slowMotion.requiresVideoRecording)
        XCTAssertTrue(CameraMode.timeLapse.requiresVideoRecording)
        XCTAssertTrue(CameraMode.dualAspect.requiresVideoRecording)
        XCTAssertTrue(CameraMode.creator.requiresVideoRecording)
    }

    func testShotGuideSettingsBridgePreservesCommonCaptureContract() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video
        settings.position = .front
        settings.lensID = "front-wide"
        settings.zoomFactor = 2
        settings.exposureBias = 1.25
        settings.focusControlMode = .manual
        settings.manualFocusPosition = 0.7
        settings.videoResolution = .uhd4K
        settings.frameRate = 60
        settings.videoCodec = .h264
        settings.aspectRatio = .sixteenByNine
        settings.hdrEnabled = false
        settings.stabilization = .off
        settings.includeAudio = false
        settings.saveToPhotos = false

        let contract: CaptureSettings = settings.contractSettings

        XCTAssertEqual(contract.mode, .video)
        XCTAssertEqual(contract.position, .front)
        XCTAssertEqual(contract.lensID, "front-wide")
        XCTAssertEqual(contract.zoomFactor, 2)
        XCTAssertEqual(contract.exposureEV, 1.25)
        XCTAssertEqual(contract.focusPosition ?? -1, 0.7, accuracy: 0.0001)
        XCTAssertEqual(contract.width, 3840)
        XCTAssertEqual(contract.height, 2160)
        XCTAssertEqual(contract.frameRate, 60)
        XCTAssertEqual(contract.videoCodec, .h264)
        XCTAssertEqual(contract.aspectRatio, .sixteenByNine)
        XCTAssertFalse(contract.hdrEnabled)
        XCTAssertFalse(contract.stabilizationEnabled)
        XCTAssertTrue(contract.includeAudio)
        XCTAssertFalse(contract.saveToPhotos)
    }

    func testCapabilityGatesUnavailableModes() {
        var capability = CaptureCapability.unavailable
        XCTAssertEqual(capability.availableModes, [])

        capability.hasBackCamera = true
        capability.supportsSlowMotion = true
        capability.supportsDepth = true
        capability.supportsCinematic = true
        capability.supportsSpatialVideo = true
        capability.supportsDualAspect = true
        capability.supportsCreator = true
        capability.supportsMultiPhoto = true
        XCTAssertEqual(
            capability.availableModes,
            // SPTDEL2801: Spatial Video is not selectable even when supported.
            [.cinematic, .video, .creator, .multiPhoto, .dualAspect, .photo, .portrait]
        )
        XCTAssertFalse(capability.availableModes.contains(.pano))
        XCTAssertFalse(capability.availableModes.contains(.dualCapture))

        capability.supportsPano = true
        XCTAssertFalse(capability.availableModes.contains(.pano))
    }

    func testGroupedModeSelectionAdapterPreservesProductDefaults() {
        var settings = ShotGuideCaptureSettings.default
        settings.frameRate = 240
        settings.videoCodec = .h264
        settings.position = .front

        var selection = CameraModePolicyRegistry.standard.settingsBySelecting(
            .slowMotion,
            from: settings.contractSettings
        )
        settings.applyModeSelection(selection)
        XCTAssertEqual(settings.mode, .slowMotion)
        XCTAssertEqual(settings.videoResolution, .hd1080)
        XCTAssertEqual(settings.frameRate, 240)
        XCTAssertTrue(settings.includeAudio)

        selection = CameraModePolicyRegistry.standard.settingsBySelecting(
            .timeLapse,
            from: settings.contractSettings
        )
        settings.applyModeSelection(selection)
        XCTAssertEqual(settings.mode, .timeLapse)
        XCTAssertEqual(settings.videoCodec, .hevc)
        XCTAssertEqual(settings.frameRate, 30)
        XCTAssertFalse(settings.includeAudio)

        selection = CameraModePolicyRegistry.standard.settingsBySelecting(
            .pano,
            from: settings.contractSettings
        )
        settings.applyModeSelection(selection)
        XCTAssertEqual(settings.mode, .photo)
        XCTAssertEqual(settings.position, .front)

        selection = CameraModePolicyRegistry.standard.settingsBySelecting(
            .cinematic,
            from: settings.contractSettings
        )
        settings.applyModeSelection(selection)
        XCTAssertEqual(settings.frameRate, 30)
        XCTAssertEqual(settings.stabilization, .cinematic)

        settings.exposureControlMode = .manual
        settings.whiteBalanceControlMode = .manual
        settings.focusExposureLocked = true
        selection = CameraModePolicyRegistry.standard.settingsBySelecting(
            .portrait,
            from: settings.contractSettings
        )
        settings.applyModeSelection(selection)
        XCTAssertEqual(settings.exposureControlMode, .automatic)
        XCTAssertEqual(settings.whiteBalanceControlMode, .automatic)
        XCTAssertFalse(settings.focusExposureLocked)

        var restoredPortrait = ShotGuideCaptureSettings.default
        restoredPortrait.mode = .portrait
        restoredPortrait.exposureControlMode = .manual
        restoredPortrait.whiteBalanceControlMode = .locked
        restoredPortrait.focusExposureLocked = true
        restoredPortrait.enforcePortraitColorAdaptation()
        XCTAssertEqual(restoredPortrait.exposureControlMode, .automatic)
        XCTAssertEqual(restoredPortrait.whiteBalanceControlMode, .automatic)
        XCTAssertFalse(restoredPortrait.focusExposureLocked)
    }

    func testCaptureGraphsKeepMovieOutputOutOfPhotoModes() {
        var photoSettings = ShotGuideCaptureSettings.default
        photoSettings.mode = .photo
        photoSettings.livePhotoEnabled = true
        let photoGraph = CaptureGraphDescriptor.forSettings(photoSettings)
        XCTAssertTrue(photoGraph.photoOutput)
        XCTAssertFalse(photoGraph.videoDataOutput)
        XCTAssertFalse(photoGraph.movieOutput)
        XCTAssertTrue(photoGraph.audioInput)

        var videoSettings = photoSettings
        videoSettings.mode = .video
        let videoGraph = CaptureGraphDescriptor.forSettings(videoSettings)
        XCTAssertTrue(videoGraph.photoOutput)
        XCTAssertTrue(videoGraph.movieOutput)
        XCTAssertFalse(videoGraph.videoDataOutput)
        XCTAssertTrue(videoGraph.audioInput)

        var cinematicSettings = videoSettings
        cinematicSettings.mode = .cinematic
        let cinematicGraph = CaptureGraphDescriptor.forSettings(cinematicSettings)
        XCTAssertFalse(cinematicGraph.photoOutput)
        XCTAssertTrue(cinematicGraph.movieOutput)
        XCTAssertTrue(cinematicGraph.metadataOutput)

        var timeLapseSettings = photoSettings
        timeLapseSettings.mode = .timeLapse
        let timeLapseGraph = CaptureGraphDescriptor.forSettings(timeLapseSettings)
        XCTAssertFalse(timeLapseGraph.videoDataOutput)
        XCTAssertFalse(timeLapseGraph.movieOutput)
        XCTAssertFalse(timeLapseGraph.audioInput)
    }

    func testVideoAudioPolicyOverridesLegacyOffAndKeepsTimeLapseSilent() {
        var legacyVideo = ShotGuideCaptureSettings.default
        legacyVideo.mode = .video
        legacyVideo.includeAudio = false
        XCTAssertTrue(legacyVideo.enforcingAudioPolicy().includeAudio)
        XCTAssertTrue(CaptureGraphDescriptor.forSettings(legacyVideo).audioInput)

        var timeLapse = legacyVideo
        timeLapse.mode = .timeLapse
        timeLapse.includeAudio = true
        XCTAssertFalse(timeLapse.enforcingAudioPolicy().includeAudio)
        XCTAssertFalse(CaptureGraphDescriptor.forSettings(timeLapse).audioInput)
    }

    func testCaptureGraphSignatureReusesSingleAndMatchingMultiCamFamilies() {
        var photo = ShotGuideCaptureSettings.default
        photo.mode = .photo
        var video = photo
        video.mode = .video
        let photoSignature = CaptureGraphSignature.forSettings(
            photo,
            dualAspectUsesIndependentLenses: false
        )
        let videoSignature = CaptureGraphSignature.forSettings(
            video,
            dualAspectUsesIndependentLenses: false
        )
        XCTAssertTrue(photoSignature.canReconfigureInPlace(to: videoSignature))

        var dual = video
        dual.mode = .dualCapture
        dual.dualBackLensID = "back-wide"
        var creator = dual
        creator.mode = .creator
        let dualSignature = CaptureGraphSignature.forSettings(
            dual,
            dualAspectUsesIndependentLenses: false
        )
        let creatorSignature = CaptureGraphSignature.forSettings(
            creator,
            dualAspectUsesIndependentLenses: false
        )
        XCTAssertTrue(dualSignature.canReconfigureInPlace(to: creatorSignature))
        XCTAssertFalse(videoSignature.canReconfigureInPlace(to: dualSignature))

        creator.dualBackLensID = "back-telephoto"
        XCTAssertFalse(
            dualSignature.canReconfigureInPlace(
                to: .forSettings(creator, dualAspectUsesIndependentLenses: false)
            )
        )
    }

    func testCaptureTransitionCoordinatorAcceptsOnlyLatestRequest() {
        let settings = ShotGuideCaptureSettings.default
        let source = CaptureGraphSignature.forSettings(
            settings,
            dualAspectUsesIndependentLenses: false
        )
        var targetSettings = settings
        targetSettings.mode = .video
        let target = CaptureGraphSignature.forSettings(
            targetSettings,
            dualAspectUsesIndependentLenses: false
        )
        var coordinator = CaptureTransitionCoordinator()
        var operations: [CaptureTransitionOperation] = []
        var generation = 40
        for _ in 0..<100 {
            let operation = coordinator.begin(
                source: source,
                target: target,
                currentLifecycleGeneration: generation
            )
            operations.append(operation)
            generation = operation.expectedStartupGeneration
        }
        XCTAssertEqual(operations.filter(coordinator.isCurrent).count, 1)
        XCTAssertTrue(operations.last.map(coordinator.isCurrent) == true)
        XCTAssertEqual(operations.first?.expectedStartupGeneration, 41)
        XCTAssertEqual(operations.last?.expectedStartupGeneration, 140)
    }

    func testMicrophoneReadinessNeverReportsMissingOrDeniedRoutesAsReady() {
        let denied = MicrophoneReadinessReport.make(
            authorization: .denied,
            inputPrepared: false,
            portCounts: [.front: 1, .back: 1, .omnidirectional: 1]
        )
        XCTAssertEqual(denied.overallReadiness, .unavailable)
        XCTAssertTrue(denied.routes.allSatisfy { $0.readiness == .unavailable })

        let authorized = MicrophoneReadinessReport.make(
            authorization: .authorized,
            inputPrepared: true,
            portCounts: [.front: 1, .omnidirectional: 1]
        )
        XCTAssertEqual(authorized.overallReadiness, .ready)
        XCTAssertEqual(
            authorized.routes.first { $0.role == .back }?.readiness,
            .unavailable
        )
        XCTAssertTrue(authorized.readbackValue.contains("front=ready:1"))
    }

    func testNativeCameraPolicyHidesShotGuideSurfaces() {
        let policy = CameraFeaturePolicy.nativeCameraParity
        XCTAssertFalse(policy.showsGuideOverlay)
        XCTAssertFalse(policy.showsGuideControls)
        XCTAssertFalse(policy.allowsGuideEditing)
        XCTAssertFalse(policy.showsQualityLab)
        XCTAssertFalse(policy.allowsDualCapture)
    }

    func testDefaultCaptureSettingsAreSafeAndPreviewOnly() {
        let settings = ShotGuideCaptureSettings.default
        XCTAssertEqual(settings.mode, .photo)
        XCTAssertEqual(settings.position, .back)
        XCTAssertEqual(settings.aspectRatio, .fourByThree)
        XCTAssertEqual(settings.photoCodec, .heif)
        XCTAssertTrue(settings.saveToPhotos)
        XCTAssertEqual(settings.outputStoragePolicy, .processedOnly)
        XCTAssertFalse(settings.savePerRouteWAV)
        XCTAssertTrue(settings.autoMacroEnabled)
        XCTAssertFalse(settings.focusExposureLocked)
        XCTAssertEqual(settings.cinematicFocusBehavior, .automatic)
        XCTAssertGreaterThan(settings.simulatedAperture, 0)
        XCTAssertEqual(settings.exposureControlMode, .automatic)
        XCTAssertEqual(settings.focusControlMode, .automatic)
        XCTAssertEqual(settings.whiteBalanceControlMode, .automatic)
        XCTAssertGreaterThan(settings.manualISO, 0)
        XCTAssertGreaterThan(settings.manualExposureDurationSeconds, 0)
        XCTAssertFalse(settings.histogramEnabled)
        XCTAssertFalse(settings.zebraEnabled)
        XCTAssertFalse(settings.focusPeakingEnabled)
        XCTAssertFalse(settings.waveformEnabled)
        XCTAssertFalse(settings.rideHUDEnabled)
        XCTAssertEqual(settings.rideHUDStyle, .dashboard)
        XCTAssertEqual(settings.rideHUDDerivedOutput, .synchronizedHUD)
        XCTAssertFalse(settings.rgbParadeEnabled)
        XCTAssertFalse(settings.vectorscopeEnabled)
        XCTAssertFalse(settings.frontScreenLightEnabled)
        XCTAssertEqual(settings.videoPerformancePolicy, .automatic)
        XCTAssertEqual(settings.videoEncodingQuality, .high)
        XCTAssertEqual(settings.dualEncoderTopology, .automatic)
        XCTAssertEqual(settings.multiCamProcessingMode, .hardwareOnly)
        XCTAssertEqual(settings.videoResolution, .hd1080)
        XCTAssertEqual(settings.dualFrontVideoResolution, .automatic)
        XCTAssertEqual(settings.dualBackVideoResolution, .automatic)
    }

    func testRideHUDStylesAreMutuallyExclusiveAndUnitsFollowRegion() throws {
        XCTAssertEqual(Set(RideHUDStyle.allCases), [.speedometer, .dashboard])
        XCTAssertEqual(RideMeasurementSystem.resolved(locale: Locale(identifier: "ko_KR")), .metric)
        XCTAssertEqual(RideMeasurementSystem.resolved(locale: Locale(identifier: "en_US")), .imperial)
        XCTAssertEqual(RideMeasurementSystem.metric.speed(fromMetersPerSecond: 10), 36, accuracy: 0.0001)
        XCTAssertEqual(
            RideMeasurementSystem.imperial.speed(fromMetersPerSecond: 10),
            22.369362921,
            accuracy: 0.0001
        )
        XCTAssertNil(RideMeasurementSystem.metric.paceSecondsPerUnit(fromMetersPerSecond: 0.2))
        XCTAssertEqual(
            try XCTUnwrap(
                RideMeasurementSystem.metric.paceSecondsPerUnit(fromMetersPerSecond: 5)
            ),
            200,
            accuracy: 0.0001
        )
    }

    func testHUDREC1009DistanceAndAveragePaceStartAtRecordTapFreezeAndRestart() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var reducer = RideTelemetryReducer()
        func input(_ seconds: Double, _ meters: Double) -> RideTelemetryInput {
            .init(timestamp: start.addingTimeInterval(seconds), latitude: meters / 111_194.92664455874,
                longitude: 0, speedMetersPerSecond: 2.58, altitudeMeters: 10,
                horizontalAccuracy: 4, verticalAccuracy: 3, courseDegrees: 0, isFullAccuracy: true)
        }
        for (t, d) in [(0.0, 0.0), (1.0, 20.0)] {
            let state = try XCTUnwrap(reducer.consume(input(t, d), now: start.addingTimeInterval(t)))
            XCTAssertEqual(state.distanceMeters, 0); XCTAssertEqual(state.elapsedSeconds, 0)
            XCTAssertNil(state.paceSecondsPerKilometer)
        }
        _ = reducer.beginRecording(at: start.addingTimeInterval(1.5))
        XCTAssertEqual(reducer.state?.distanceMeters, 0)
        let recording = try XCTUnwrap(reducer.consume(input(2, 40), now: start.addingTimeInterval(2)))
        XCTAssertEqual(recording.distanceMeters, 10, accuracy: 0.001)
        XCTAssertEqual(recording.elapsedSeconds, 0.5)
        XCTAssertEqual(try XCTUnwrap(recording.paceSecondsPerKilometer), 50, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(recording.speedMetersPerSecond), 2.58, accuracy: 0.001)
        _ = reducer.finishRecording(at: start.addingTimeInterval(3))
        let stopped = try XCTUnwrap(reducer.state?.recordingMetrics)
        XCTAssertEqual(try XCTUnwrap(stopped.paceSecondsPerKilometer), 150, accuracy: 0.001)
        let after = try XCTUnwrap(reducer.consume(input(4, 100), now: start.addingTimeInterval(4)))
        XCTAssertEqual(after.recordingMetrics, stopped)
        _ = reducer.beginRecording(at: start.addingTimeInterval(4.5))
        let next = try XCTUnwrap(reducer.consume(input(5, 120), now: start.addingTimeInterval(5)))
        XCTAssertEqual(next.distanceMeters, 10, accuracy: 0.001); XCTAssertEqual(next.elapsedSeconds, 0.5)
        _ = reducer.cancelRecording()
        let cancelled = try XCTUnwrap(reducer.consume(input(6, 140), now: start.addingTimeInterval(6)))
        XCTAssertEqual(cancelled.distanceMeters, 0); XCTAssertNil(cancelled.paceSecondsPerKilometer)
    }

    func testHUDREC1009GPSOutageDoesNotBridgeMissingMovementOrRewindLocation() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var reducer = RideTelemetryReducer(); _ = reducer.beginRecording(at: start)
        func consume(_ seconds: Double, _ meters: Double) throws -> RideTelemetryState {
            let input = RideTelemetryInput(timestamp: start.addingTimeInterval(seconds),
                latitude: meters / 111_194.92664455874, longitude: 0,
                speedMetersPerSecond: 2.58, altitudeMeters: 10,
                horizontalAccuracy: 4, verticalAccuracy: 3, courseDegrees: 0, isFullAccuracy: true)
            return try XCTUnwrap(reducer.consume(input, now: start.addingTimeInterval(seconds)))
        }
        _ = try consume(0, 0); let before = try consume(4, 20)
        reducer.markLocationUnavailable()
        let resumed = try consume(8, 200)
        XCTAssertEqual(resumed.distanceMeters, before.distanceMeters, accuracy: 0.001)
        XCTAssertEqual(try consume(7, 15), resumed)
        let continued = try consume(9, 210)
        XCTAssertEqual(continued.distanceMeters, 30, accuracy: 0.001)
        XCTAssertEqual(continued.elapsedSeconds, 9)
        let finished = reducer.finishRecording(at: start.addingTimeInterval(10))
        reducer.clearLocation()
        XCTAssertNil(reducer.state)
        let foreground = try consume(15, 700)
        XCTAssertEqual(foreground.recordingMetrics, finished, "Foreground GPS must retain the finished take")
    }

    func testHUDREC1009RecordingAveragePaceKeepsLegacyJournalAndTimelineCompatibility() throws {
        let legacy = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0), latitude: 0, longitude: 0,
            speedMetersPerSecond: 5, altitudeMeters: 10, horizontalAccuracy: 4, courseDegrees: 0,
            distanceMeters: 100, gradePercent: 3, elapsedSeconds: 30)
        let restoredLegacy = try JSONDecoder().decode(RideTelemetryState.self, from: JSONEncoder().encode(legacy))
        XCTAssertNil(restoredLegacy.recordingMetrics)
        XCTAssertEqual(restoredLegacy.paceSecondsPerKilometer, 200)
        let recorded = legacy.applyingRecordingMetrics(.init(distanceMeters: 100, elapsedSeconds: 30))
        XCTAssertEqual(try XCTUnwrap(RideMeasurementSystem.metric.paceSecondsPerUnit(for: recorded)), 300)
        XCTAssertEqual(try XCTUnwrap(RideMeasurementSystem.imperial.paceSecondsPerUnit(for: recorded)), 482.8032, accuracy: 0.001)
        var timeline = RideTelemetryTimeline()
        timeline.append(.init(hostTimeSeconds: 10, state: recorded))
        timeline.append(.init(hostTimeSeconds: 12, state: recorded.applyingRecordingMetrics(.init(distanceMeters: 120, elapsedSeconds: 32))))
        let saved = try JSONDecoder().decode(RideTelemetryTimeline.self, from: JSONEncoder().encode(timeline))
        let middle = try XCTUnwrap(saved.state(atMediaSeconds: 1, commonStartSeconds: 10))
        XCTAssertEqual(middle.distanceMeters, 110); XCTAssertEqual(middle.elapsedSeconds, 31)
        XCTAssertEqual(try XCTUnwrap(middle.paceSecondsPerKilometer), 31 / 110 * 1_000, accuracy: 0.001)
        XCTAssertEqual(middle.recordingMetrics?.distanceMeters, middle.distanceMeters)
    }

    func testRideTelemetryReducerRejectsStaleGPSAndBuildsDistanceGradeAndPace() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var reducer = RideTelemetryReducer()
        _ = reducer.beginRecording(at: start)
        let first = RideTelemetryInput(
            timestamp: start,
            latitude: 37.5665,
            longitude: 126.9780,
            speedMetersPerSecond: 5,
            altitudeMeters: 10,
            horizontalAccuracy: 4,
            verticalAccuracy: 3,
            courseDegrees: 90,
            isFullAccuracy: true
        )
        let firstState = try XCTUnwrap(reducer.consume(first, now: start))
        XCTAssertEqual(firstState.distanceMeters, 0)
        XCTAssertEqual(firstState.speedMetersPerSecond, 5)
        XCTAssertNil(firstState.paceSecondsPerKilometer, "Pace needs recorded movement")

        let second = RideTelemetryInput(
            timestamp: start.addingTimeInterval(2),
            latitude: 37.5666,
            longitude: 126.9780,
            speedMetersPerSecond: 5.4,
            altitudeMeters: 11,
            horizontalAccuracy: 4,
            verticalAccuracy: 3,
            courseDegrees: 91,
            isFullAccuracy: true
        )
        let secondState = try XCTUnwrap(
            reducer.consume(second, now: start.addingTimeInterval(2))
        )
        XCTAssertGreaterThan(secondState.distanceMeters, 5)
        XCTAssertNotNil(secondState.gradePercent)
        XCTAssertEqual(secondState.elapsedSeconds, 2, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(secondState.speedMetersPerSecond), 5.14, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(secondState.paceSecondsPerKilometer),
                       secondState.elapsedSeconds / secondState.distanceMeters * 1_000, accuracy: 0.001)

        let stale = RideTelemetryInput(
            timestamp: start,
            latitude: 37.57,
            longitude: 126.98,
            speedMetersPerSecond: 50,
            altitudeMeters: 100,
            horizontalAccuracy: 4,
            verticalAccuracy: 3,
            courseDegrees: 180,
            isFullAccuracy: true
        )
        XCTAssertEqual(
            reducer.consume(stale, now: start.addingTimeInterval(30)),
            secondState
        )
    }

    func testRideTelemetryTimelineInterpolatesAgainstCaptureCommonEpoch() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        var timeline = RideTelemetryTimeline()
        timeline.append(RideTelemetryTimelineSample(
            hostTimeSeconds: 100,
            state: RideTelemetryState(
                timestamp: date,
                latitude: 37,
                longitude: 127,
                speedMetersPerSecond: 2,
                altitudeMeters: 10,
                horizontalAccuracy: 5,
                courseDegrees: 90,
                distanceMeters: 0,
                gradePercent: 1,
                elapsedSeconds: 0
            )
        ))
        timeline.append(RideTelemetryTimelineSample(
            hostTimeSeconds: 102,
            state: RideTelemetryState(
                timestamp: date.addingTimeInterval(2),
                latitude: 37.0002,
                longitude: 127.0002,
                speedMetersPerSecond: 4,
                altitudeMeters: 12,
                horizontalAccuracy: 3,
                courseDegrees: 100,
                distanceMeters: 20,
                gradePercent: 3,
                elapsedSeconds: 2
            )
        ))
        let state = try XCTUnwrap(timeline.state(atMediaSeconds: 1, commonStartSeconds: 100))
        XCTAssertEqual(try XCTUnwrap(state.speedMetersPerSecond), 3, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(state.altitudeMeters), 11, accuracy: 0.001)
        XCTAssertEqual(state.distanceMeters, 10, accuracy: 0.001)
        XCTAssertEqual(state.elapsedSeconds, 1, accuracy: 0.001)
        XCTAssertNil(timeline.state(atMediaSeconds: 20, commonStartSeconds: 100))
    }

    func testRideTelemetryTimelineDoesNotCarryStateAcrossLongSampleGaps() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        func state(at offset: TimeInterval, latitude: Double) -> RideTelemetryState {
            RideTelemetryState(
                timestamp: date.addingTimeInterval(offset),
                latitude: latitude,
                longitude: 127,
                speedMetersPerSecond: 2,
                altitudeMeters: 10,
                horizontalAccuracy: 5,
                courseDegrees: 90,
                distanceMeters: 0,
                gradePercent: 1,
                elapsedSeconds: offset
            )
        }
        var timeline = RideTelemetryTimeline()
        let first = state(at: 0, latitude: 37)
        let last = state(at: 60, latitude: 37.1)
        let end = state(at: 100, latitude: 37.2)
        timeline.append(.init(hostTimeSeconds: 100, state: first))
        timeline.append(.init(hostTimeSeconds: 160, state: last))
        timeline.append(.init(hostTimeSeconds: 200, state: end))

        XCTAssertEqual(timeline.state(atMediaSeconds: 10, commonStartSeconds: 100), first)
        XCTAssertNil(timeline.state(atMediaSeconds: 11, commonStartSeconds: 100))
        XCTAssertNil(timeline.state(atMediaSeconds: 30, commonStartSeconds: 100))
        XCTAssertEqual(timeline.state(atMediaSeconds: 60, commonStartSeconds: 100), last)
        XCTAssertEqual(timeline.state(atMediaSeconds: 100, commonStartSeconds: 100), end)
    }

    func testRacingHUDMapStyleUsesOpenFreeMapWithRequiredAttribution() throws {
        let data = try XCTUnwrap(RacingHUDMapStyle.data())
        XCTAssertTrue(RacingHUDMapStyle.isValid(data))

        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        let sources = try XCTUnwrap(object["sources"] as? [String: Any])
        let source = try XCTUnwrap(sources["openmaptiles"] as? [String: Any])
        XCTAssertEqual(source["url"] as? String, "https://tiles.openfreemap.org/planet")
        XCTAssertTrue(RacingHUDMapStyle.attribution.contains("OpenFreeMap"))
        XCTAssertTrue(RacingHUDMapStyle.attribution.contains("OpenStreetMap"))

        let noticesURL = try XCTUnwrap(
            Bundle.main.url(forResource: "OpenSourceNotices", withExtension: "txt")
        )
        let notices = try String(contentsOf: noticesURL, encoding: .utf8)
        XCTAssertTrue(notices.contains("BSD 2-Clause License"))
        XCTAssertTrue(notices.contains("OpenStreetMap contributors"))
    }

    func testRacingHUDMapZoomPullsBackAsSpeedIncreases() {
        let walking = RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: 1)
        let cycling = RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: 7)
        let driving = RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: 22)

        XCTAssertGreaterThan(walking, cycling)
        XCTAssertGreaterThan(cycling, driving)
        // FINREV1003: HUDSPD1003's stationary baseline replaces the retired zoom default.
        XCTAssertEqual(RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: nil), 18.6)
    }

    func testMultiCamProcessingModeRoundTripsAndKeepsExplicitSelection() throws {
        let configuration = DualCaptureVideoConfiguration(
            resolution: .hd1080,
            frameRate: 30,
            codec: .hevc,
            processingMode: .softwareAndHardware
        )

        let encoded = try JSONEncoder().encode(configuration)
        let decoded = try JSONDecoder().decode(DualCaptureVideoConfiguration.self, from: encoded)

        XCTAssertEqual(decoded.processingMode, .softwareAndHardware)

        var legacyObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        legacyObject.removeValue(forKey: "processingMode")
        let legacyData = try JSONSerialization.data(withJSONObject: legacyObject)
        let legacyDecoded = try JSONDecoder().decode(
            DualCaptureVideoConfiguration.self,
            from: legacyData
        )

        XCTAssertEqual(legacyDecoded.processingMode, .hardwareOnly)
    }

    func testVideoCodecCapabilityDoesNotAdvertiseUngatedAV1() {
        var capability = CaptureCapability.unavailable
        capability.supportedVideoCodecs = [.h264, .hevc]

        XCTAssertFalse(capability.supportedVideoCodecs.contains(.av1Experimental))
    }

    func testVideoResolutionMigratesLegacyValuesAndPersistsExactDimensions() throws {
        XCTAssertEqual(CaptureVideoResolution(rawValue: "hd720"), .hd720)
        XCTAssertEqual(CaptureVideoResolution(rawValue: "hd1080"), .hd1080)
        XCTAssertEqual(CaptureVideoResolution(rawValue: "uhd4K"), .uhd4K)
        XCTAssertEqual(
            CaptureVideoResolution(rawValue: "2560x1440"),
            CaptureVideoResolution(width: 2_560, height: 1_440)
        )
        XCTAssertEqual(CaptureVideoResolution.hd1080.rawValue, "1920x1080")

        let encoded = try JSONEncoder().encode(CaptureVideoResolution(width: 2_560, height: 1_440))
        XCTAssertEqual(
            try JSONDecoder().decode(CaptureVideoResolution.self, from: encoded),
            CaptureVideoResolution(width: 2_560, height: 1_440)
        )
    }

    func testVideoResolutionLabelsFollowStoredOrientationAndReducedRatio() {
        let resolution = CaptureVideoResolution(width: 1_920, height: 1_080)
        XCTAssertEqual(resolution.displayLabel(portrait: false), "1920 × 1080 · 16:9")
        XCTAssertEqual(resolution.displayLabel(portrait: true), "1080 × 1920 · 9:16")
    }

    func testVideoResolutionsSortEveryUniqueDimensionFromLowToHigh() {
        let resolutions = CaptureVideoResolution.sortedUnique([
            CaptureVideoResolution(width: 3_840, height: 2_160),
            CaptureVideoResolution(width: 1_920, height: 1_080),
            CaptureVideoResolution(width: 1_280, height: 720),
            CaptureVideoResolution(width: 1_920, height: 1_080),
            .automatic,
            CaptureVideoResolution(width: 2_560, height: 1_440)
        ])

        XCTAssertEqual(resolutions, [
            CaptureVideoResolution(width: 1_280, height: 720),
            CaptureVideoResolution(width: 1_920, height: 1_080),
            CaptureVideoResolution(width: 2_560, height: 1_440),
            CaptureVideoResolution(width: 3_840, height: 2_160)
        ])
    }

    func testModeVideoFormatMemoryRestoresIndependentDualSelections() throws {
        var source = ShotGuideCaptureSettings.default
        source.mode = .dualCapture
        source.videoResolution = CaptureVideoResolution(width: 3_840, height: 2_160)
        source.frameRate = 60
        source.dualFrontVideoResolution = CaptureVideoResolution(width: 3_840, height: 2_160)
        source.dualFrontFrameRate = 30
        source.dualBackVideoResolution = CaptureVideoResolution(width: 1_920, height: 1_080)
        source.dualBackFrameRate = 60

        let memory = CameraModeVideoFormatMemory(settings: source)
        let decoded = try JSONDecoder().decode(
            CameraModeVideoFormatMemory.self,
            from: JSONEncoder().encode(memory)
        )
        var target = ShotGuideCaptureSettings.default
        target.mode = .dualCapture

        let restored = decoded.applying(to: target)
        XCTAssertEqual(restored.videoResolution, source.videoResolution)
        XCTAssertEqual(restored.frameRate, source.frameRate)
        XCTAssertEqual(restored.dualFrontVideoResolution, source.dualFrontVideoResolution)
        XCTAssertEqual(restored.dualFrontFrameRate, source.dualFrontFrameRate)
        XCTAssertEqual(restored.dualBackVideoResolution, source.dualBackVideoResolution)
        XCTAssertEqual(restored.dualBackFrameRate, source.dualBackFrameRate)
    }

    func testModeVideoFormatMemoryKeepsFixedModeFrameRates() {
        var source = ShotGuideCaptureSettings.default
        source.mode = .slowMotion
        source.videoResolution = CaptureVideoResolution(width: 1_280, height: 720)
        source.frameRate = 60
        let memory = CameraModeVideoFormatMemory(settings: source)

        var target = ShotGuideCaptureSettings.default
        target.mode = .slowMotion
        let restored = memory.applying(to: target)

        XCTAssertEqual(restored.videoResolution, source.videoResolution)
        XCTAssertEqual(restored.frameRate, 120)
    }

    func testModeVideoFormatMemoryUsesSharedFrameRatePolicy() {
        var source = ShotGuideCaptureSettings.default
        source.mode = .video
        source.frameRate = 60
        let memory = CameraModeVideoFormatMemory(settings: source)

        for (mode, expectedFrameRate) in [
            (CameraMode.spatialVideo, 30.0),
            (.timeLapse, 30.0),
            (.cinematic, 60.0),
            (.video, 60.0)
        ] {
            var target = ShotGuideCaptureSettings.default
            target.mode = mode
            XCTAssertEqual(memory.applying(to: target).frameRate, expectedFrameRate)
        }
    }

    func testPhotoResolutionMigratesLegacyValuesAndPersistsExactDimensions() throws {
        XCTAssertEqual(CapturePhotoResolution(rawValue: "automatic"), .megapixels48)
        XCTAssertEqual(CapturePhotoResolution(rawValue: "megapixels24"), .megapixels24)
        XCTAssertEqual(
            CapturePhotoResolution(rawValue: "5712x4284"),
            CapturePhotoResolution(width: 5_712, height: 4_284)
        )
        XCTAssertNotEqual(ShotGuideCaptureSettings.default.photoResolution.rawValue, "automatic")

        let resolution = CapturePhotoResolution(width: 4_032, height: 3_024)
        let encoded = try JSONEncoder().encode(resolution)
        XCTAssertEqual(try JSONDecoder().decode(CapturePhotoResolution.self, from: encoded), resolution)
    }

    func testPhotoResolutionLabelsFollowSavedOrientation() {
        let resolution = CapturePhotoResolution(width: 4_032, height: 3_024)
        XCTAssertEqual(resolution.displayLabel(portrait: false), "4032 × 3024 · 4:3")
        XCTAssertEqual(resolution.displayLabel(portrait: true), "3024 × 4032 · 3:4")
    }

    func testPhotoResolutionsSortEveryUniqueDimensionFromLowToHigh() {
        XCTAssertEqual(
            CapturePhotoResolution.sortedUnique([
                CapturePhotoResolution(width: 8_064, height: 6_048),
                CapturePhotoResolution(width: 4_032, height: 3_024),
                CapturePhotoResolution(width: 2_112, height: 1_188),
                CapturePhotoResolution(width: 4_032, height: 3_024)
            ]),
            [
                CapturePhotoResolution(width: 2_112, height: 1_188),
                CapturePhotoResolution(width: 4_032, height: 3_024),
                CapturePhotoResolution(width: 8_064, height: 6_048)
            ]
        )
    }

    func testLASTMODE01ReadySessionRestoresLastModeAfterForegroundTermination() {
        let suiteName = "CameraFeatureModelsTests.lastMode.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        for mode in [CameraMode.video, .multiPhoto, .dualCapture, .photo] {
            var requested = ShotGuideCaptureSettings.default
            requested.mode = mode
            CameraLaunchJournal.markActive(defaults: defaults, arguments: [])
            CameraLaunchJournal.markClean(defaults: defaults, arguments: [])
            let restored = CameraLaunchJournal.recoveryState(loadedSettings: requested, defaults: defaults, arguments: [])
            XCTAssertEqual(restored.settings, requested)
            XCTAssertNil(restored.pendingSettings)
            XCTAssertFalse(restored.recoveredFromUncleanLaunch)
        }
    }

    func testLASTMODE01LegacyForegroundFlagDoesNotOverrideSavedMode() {
        let suiteName = "CameraFeatureModelsTests.legacyLastMode.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: "camera.launch.active")
        var requested = ShotGuideCaptureSettings.default
        requested.mode = .multiPhoto
        let restored = CameraLaunchJournal.recoveryState(loadedSettings: requested, defaults: defaults, arguments: [])
        XCTAssertEqual(restored.settings.mode, .multiPhoto)
        XCTAssertNil(restored.pendingSettings)
    }

    func testLaunchJournalSafeBootsAfterUncleanAdvancedModeLaunch() {
        let suiteName = "CameraFeatureModelsTests.launch.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var requested = ShotGuideCaptureSettings.default
        requested.mode = .multiPhoto
        requested.position = .front
        requested.lensID = "front-camera"
        requested.livePhotoEnabled = true
        CameraLaunchJournal.markActive(defaults: defaults, arguments: [])

        let recovery = CameraLaunchJournal.recoveryState(
            loadedSettings: requested,
            defaults: defaults,
            arguments: []
        )

        XCTAssertTrue(recovery.recoveredFromUncleanLaunch)
        XCTAssertEqual(recovery.settings.mode, .photo)
        XCTAssertEqual(recovery.settings.position, .back)
        XCTAssertNil(recovery.settings.lensID)
        XCTAssertFalse(recovery.settings.livePhotoEnabled)
        XCTAssertEqual(recovery.pendingSettings, requested)
    }

    func testLaunchJournalKeepsRecoveryUntilExplicitlyCleared() {
        let suiteName = "CameraFeatureModelsTests.recovery.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var requested = ShotGuideCaptureSettings.default
        requested.mode = .dualAspect
        CameraLaunchJournal.markActive(defaults: defaults, arguments: [])
        _ = CameraLaunchJournal.recoveryState(loadedSettings: requested, defaults: defaults, arguments: [])
        CameraLaunchJournal.markClean(defaults: defaults, arguments: [])

        let safeLaunch = CameraLaunchJournal.recoveryState(
            loadedSettings: .default,
            defaults: defaults,
            arguments: []
        )
        XCTAssertFalse(safeLaunch.recoveredFromUncleanLaunch)
        XCTAssertEqual(safeLaunch.pendingSettings?.mode, .dualAspect)

        CameraLaunchJournal.clearRecovery(defaults: defaults, arguments: [])
        let cleared = CameraLaunchJournal.recoveryState(
            loadedSettings: .default,
            defaults: defaults,
            arguments: []
        )
        XCTAssertNil(cleared.pendingSettings)
        XCTAssertEqual(cleared.settings, .default)
    }

    func testPERF1011A1DiagnosticLaunchesPreserveRecoveryJournal() {
        let suiteName = "CameraFeatureModelsTests.diagnosticJournal.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        var requested = ShotGuideCaptureSettings.default
        requested.mode = .dualCapture
        for arguments in [
            ["app", "-ShotGuideUITestNoPreferencePersistence"],
            ["app", "-ShotGuideUITestSoak", "-ShotGuideUITestSoakProfile", "4k30"]
        ] {
            for hasPendingRecovery in [false, true] {
                defaults.removePersistentDomain(forName: suiteName)
                defaults.set("keep", forKey: "unrelated.preference")
                if hasPendingRecovery {
                    CameraLaunchJournal.markActive(defaults: defaults, arguments: [])
                    _ = CameraLaunchJournal.recoveryState(
                        loadedSettings: requested, defaults: defaults, arguments: []
                    )
                }
                let before = defaults.persistentDomain(forName: suiteName) ?? [:]
                CameraLaunchJournal.markActive(defaults: defaults, arguments: arguments)
                CameraLaunchJournal.markClean(defaults: defaults, arguments: arguments)
                CameraLaunchJournal.clearRecovery(defaults: defaults, arguments: arguments)
                let recovery = CameraLaunchJournal.recoveryState(
                    loadedSettings: requested, defaults: defaults, arguments: arguments
                )
                XCTAssertEqual(recovery.settings, requested)
                XCTAssertNil(recovery.pendingSettings)
                XCTAssertFalse(recovery.recoveredFromUncleanLaunch)
                XCTAssertEqual(
                    NSDictionary(dictionary: defaults.persistentDomain(forName: suiteName) ?? [:]),
                    NSDictionary(dictionary: before)
                )
            }
        }
    }

    func testMultiPhotoStagingJournalRoundTripsResumeAndSaveCheckpoint() throws {
        let roles = MultiCameraRole.allCases
        let assets = roles.enumerated().map { index, role in
            MultiPhotoAsset(
                id: "asset-\(index)",
                role: role,
                deviceID: "opaque-\(role.rawValue)-id",
                url: URL(fileURLWithPath: "/staging/\(role.rawValue).photo"),
                captureTimestamp: CaptureClock(nanoseconds: Int64(index + 2)),
                commonStart: CaptureClock(nanoseconds: 1)
            )
        }
        let take = MultiPhotoTake(
            takeID: "resume-take",
            plan: MultiPhotoCapturePlan(
                kind: .sequential,
                phases: roles.map { role in
                    MultiPhotoCapturePhase(
                        roles: [role],
                        deviceIDs: ["opaque-\(role.rawValue)-id"]
                    )
                },
                isExactSimultaneous: false,
                reason: "test",
                strategy: .sequential
            ),
            commonStart: CaptureClock(nanoseconds: 1),
            assets: assets
        )
        let journal = StoredMultiPhotoStagingManifest(
            take: take,
            phaseTimings: [],
            assetFiles: Dictionary(uniqueKeysWithValues: assets.map {
                ($0.id, "\($0.role.rawValue).photo")
            }),
            lutConfiguration: MultiPhotoLUTConfiguration(),
            outputFormat: .heif,
            saveToPhotos: true,
            outputStoragePolicy: .originalAndProcessed,
            photoLibraryIdentifiers: [:],
            photoLibraryFailures: [:],
            capturedAt: Date(timeIntervalSince1970: 100)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(journal)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(StoredMultiPhotoStagingManifest.self, from: data)
        let checkpointed = decoded.updatingPhotoLibraryState(
            identifiers: ["asset-0": "local-id"],
            failures: ["asset-1": "photos-write-failed"]
        )
        let attemptedAt = Date(timeIntervalSince1970: 1234)
        let attempted = checkpointed.recordingRecoveryAttempt(at: attemptedAt)
        let thirdAttempt = attempted
            .recordingRecoveryAttempt(at: attemptedAt.addingTimeInterval(1))
            .recordingRecoveryAttempt(at: attemptedAt.addingTimeInterval(2))

        var legacyObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        legacyObject["schemaVersion"] = 3
        legacyObject.removeValue(forKey: "recoveryAttemptCount")
        legacyObject.removeValue(forKey: "lastRecoveryAttemptAt")
        let legacy = try decoder.decode(
            StoredMultiPhotoStagingManifest.self,
            from: JSONSerialization.data(withJSONObject: legacyObject)
        )

        XCTAssertEqual(decoded.schemaVersion, 7)
        XCTAssertEqual(decoded.take.takeID, "resume-take")
        XCTAssertEqual(decoded.take.assets.map(\.role), roles)
        XCTAssertEqual(Set(decoded.assetFiles.keys), Set(assets.map(\.id)))
        XCTAssertEqual(decoded.outputFormat, .heif)
        XCTAssertTrue(decoded.saveToPhotos)
        XCTAssertEqual(decoded.outputStoragePolicy, .originalAndProcessed)
        XCTAssertEqual(checkpointed.photoLibraryIdentifiers["asset-0"], "local-id")
        XCTAssertEqual(checkpointed.photoLibraryFailures["asset-1"], "photos-write-failed")
        XCTAssertEqual(checkpointed.take.assets, decoded.take.assets)
        XCTAssertEqual(checkpointed.assetFiles, decoded.assetFiles)
        XCTAssertEqual(attempted.recoveryAttemptCount, 1)
        XCTAssertEqual(attempted.lastRecoveryAttemptAt, attemptedAt)
        XCTAssertEqual(attempted.photoLibraryIdentifiers["asset-0"], "local-id")
        XCTAssertEqual(attempted.photoLibraryFailures["asset-1"], "photos-write-failed")
        XCTAssertFalse(attempted.hasReachedRecoveryAttemptLimit)
        XCTAssertEqual(thirdAttempt.recoveryAttemptCount, 3)
        XCTAssertTrue(thirdAttempt.hasReachedRecoveryAttemptLimit)
        XCTAssertEqual(legacy.schemaVersion, 3)
        XCTAssertEqual(legacy.outputStoragePolicy, .processedOnly)
        XCTAssertEqual(legacy.recoveryAttemptCount, 0)
        XCTAssertNil(legacy.lastRecoveryAttemptAt)
    }

    func testCinematicCapabilityAndSubjectStateRemainDataDriven() {
        var capability = CaptureCapability.unavailable
        capability.supportsCinematic = true
        capability.cinematicMinimumAperture = 1.4
        capability.cinematicMaximumAperture = 16
        capability.cinematicMinimumZoomFactor = 1
        capability.cinematicMaximumZoomFactor = 3
        capability.cinematicMinimumFrameRate = 24
        capability.cinematicMaximumFrameRate = 30
        XCTAssertTrue(capability.supports(.cinematic))
        XCTAssertEqual(capability.cinematicMinimumAperture, 1.4)
        XCTAssertEqual(capability.cinematicMaximumFrameRate, 30)

        let subject = CinematicSubject(
            objectID: 42,
            groupID: 7,
            bounds: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4),
            type: "human-body",
            focusMode: "strong",
            isFixedFocus: false
        )
        XCTAssertEqual(subject.id, 42)
        XCTAssertEqual(subject.focusMode, "strong")
    }

    func testCinematicDepthAndBackgroundLUTPoliciesStayAligned() {
        XCTAssertTrue(CameraCaptureService.requestsDepthData(for: .portrait))
        XCTAssertFalse(CameraCaptureService.requestsDepthData(for: .cinematic))
        XCTAssertFalse(CameraCaptureService.requestsDepthData(for: .photo))
        XCTAssertFalse(CameraCaptureService.requestsDepthData(for: .video))

        XCTAssertTrue(CameraCaptureController.usesBackgroundOnlyPhotoLUT(for: .portrait))
        XCTAssertTrue(CameraCaptureController.usesBackgroundOnlyPhotoLUT(for: .cinematic))
        XCTAssertFalse(CameraCaptureController.usesBackgroundOnlyPhotoLUT(for: .photo))
        XCTAssertFalse(CameraCaptureController.usesBackgroundOnlyPhotoLUT(for: .video))
    }

    func testZoomReadbackPolicyDistinguishesPhysicalDigitalAndClampedResults() {
        XCTAssertEqual(
            VideoZoomPolicy.classifyReadback(
                requestedDisplayFactor: 2,
                appliedDisplayFactor: 2,
                activeLensNativeFactor: 2,
                physicalNativeDisplayFactors: [1, 2],
                usesCinematicRange: false
            ).source,
            .physical
        )
        XCTAssertEqual(
            VideoZoomPolicy.classifyReadback(
                requestedDisplayFactor: 2,
                appliedDisplayFactor: 2,
                activeLensNativeFactor: 1,
                physicalNativeDisplayFactors: [1],
                usesCinematicRange: false
            ).source,
            .digital
        )
        XCTAssertEqual(
            VideoZoomPolicy.classifyReadback(
                requestedDisplayFactor: 2,
                appliedDisplayFactor: 1,
                activeLensNativeFactor: 1,
                physicalNativeDisplayFactors: [1],
                usesCinematicRange: false
            ).source,
            .clamped
        )
        XCTAssertEqual(
            VideoZoomPolicy.classifyReadback(
                requestedDisplayFactor: 1,
                appliedDisplayFactor: 1,
                activeLensNativeFactor: nil,
                physicalNativeDisplayFactors: [1],
                usesCinematicRange: false
            ).source,
            .unavailable
        )
    }

    func testPreviewDepthTimestampRejectsStaleOrInvalidFrames() {
        let video = CMTime(seconds: 10, preferredTimescale: 600)
        XCTAssertTrue(CameraSensorDriver.depthTimestampIsFresh(
            videoTimestamp: video,
            depthTimestamp: CMTime(seconds: 9.82, preferredTimescale: 600),
            maximumDeltaSeconds: 0.25
        ))
        XCTAssertFalse(CameraSensorDriver.depthTimestampIsFresh(
            videoTimestamp: video,
            depthTimestamp: CMTime(seconds: 9.7, preferredTimescale: 600),
            maximumDeltaSeconds: 0.25
        ))
        XCTAssertFalse(CameraSensorDriver.depthTimestampIsFresh(
            videoTimestamp: .invalid,
            depthTimestamp: video,
            maximumDeltaSeconds: 0.25
        ))
    }

    func testPhotoQualityCapabilitiesAreCapabilityGated() {
        var capability = CaptureCapability.unavailable
        XCTAssertFalse(capability.photoQuality.supportsHEIF)
        XCTAssertFalse(capability.photoQuality.supportsZeroShutterLag)
        XCTAssertEqual(capability.photoQuality.maximumPhotoWidth, 0)

        capability.photoQuality.supportsHEIF = true
        capability.photoQuality.supportsZeroShutterLag = true
        capability.photoQuality.supportsResponsiveCapture = true
        capability.photoQuality.supportsDeferredDelivery = true
        capability.photoQuality.supportsVirtualDeviceFusion = true
        capability.photoQuality.supportsContentAwareDistortionCorrection = true
        capability.photoQuality.maximumPhotoWidth = 8064
        capability.photoQuality.maximumPhotoHeight = 6048
        XCTAssertTrue(capability.photoQuality.supportsHEIF)
        XCTAssertTrue(capability.photoQuality.supportsResponsiveCapture)
        XCTAssertEqual(capability.photoQuality.maximumPhotoWidth * capability.photoQuality.maximumPhotoHeight, 48_771_072)
    }

    func testPhotoLibraryPagingKeepsVisibleWindowBoundedAndClamped() {
        XCTAssertEqual(PhotoLibraryPaging.pageIndices(selection: 0, count: 100), [0, 1])
        XCTAssertEqual(PhotoLibraryPaging.pageIndices(selection: 50, count: 100), [49, 50, 51])
        XCTAssertEqual(PhotoLibraryPaging.pageIndices(selection: 99, count: 100), [98, 99])
        XCTAssertEqual(PhotoLibraryPaging.pageIndices(selection: 1000, count: 100), [98, 99])
        XCTAssertEqual(PhotoLibraryPaging.pageIndices(selection: -1, count: 3), [0, 1])
        XCTAssertEqual(PhotoLibraryPaging.pageIndices(selection: 0, count: 0), [])
        XCTAssertEqual(PhotoLibraryPaging.prefetchIndices(selection: 50, count: 100), Set([49, 50, 51]))
    }

    func testPhotoLibraryPagingNeverCreatesMoreThanCurrentAndAdjacentPages() {
        for count in [1, 2, 3, 686, 5_000] {
            for selection in [-1, 0, count / 2, count - 1, count + 1] {
                let pages = PhotoLibraryPaging.pageIndices(selection: selection, count: count)
                XCTAssertLessThanOrEqual(pages.count, 3)
                XCTAssertEqual(pages, pages.sorted())
            }
        }
    }

    func testResultContainsMediaButNoGuidePayload() {
        let result = CaptureResult(
            kind: .photo,
            data: Data([0x01]),
            mode: .photo,
            metadata: ["codec": "heif"]
        )
        XCTAssertEqual(result.data, Data([0x01]))
        XCTAssertNil(result.metadata["guide"])
        XCTAssertNil(result.metadata["overlay"])
    }

    func testPhotoCapturePayloadPreservesNativeImageAndAuxiliaryValues() throws {
        let payload = PhotoCapturePayload(
            imageData: Data([1, 2, 3]),
            depthData: Data([4]),
            portraitEffectsMatte: Data([5]),
            calibrationData: Data([6]),
            timestampSeconds: 123.5,
            lensPosition: 0.42,
            focusStackPlan: .nativeSingleFrame
        )
        XCTAssertEqual(payload.imageData, Data([1, 2, 3]))
        XCTAssertEqual(payload.depthData, Data([4]))
        XCTAssertEqual(payload.portraitEffectsMatte, Data([5]))
        XCTAssertEqual(payload.calibrationData, Data([6]))
        XCTAssertEqual(payload.timestampSeconds, 123.5)
        XCTAssertEqual(payload.lensPosition, 0.42)
        XCTAssertTrue(payload.nativeOriginalPreserved)
    }

    func testDualCaptureManifestReportsNonNegativeOffsetsFromSharedEpoch() throws {
        let manifest = DualCaptureSyncManifest(
            commonStartSeconds: 4,
            frontFirstSampleSeconds: 4,
            backFirstSampleSeconds: 4.033,
            audioFirstSampleSeconds: 4,
            frontFrameCount: 2,
            backFrameCount: 2,
            audioSampleCount: 4,
            frontVideoURL: URL(fileURLWithPath: "/tmp/front.mov"),
            backVideoURL: URL(fileURLWithPath: "/tmp/back.mov"),
            audioURL: URL(fileURLWithPath: "/tmp/audio.m4a")
        )
        XCTAssertEqual(manifest.frontOffsetSeconds, 0, accuracy: 0.0001)
        XCTAssertEqual(manifest.backOffsetSeconds, 0.033, accuracy: 0.0001)
        let legacyRoundTrip = try JSONDecoder().decode(
            DualCaptureSyncManifest.self,
            from: JSONEncoder().encode(manifest)
        )
        XCTAssertNil(legacyRoundTrip.recordingConfiguration)
    }

    func testAppliedDualConfigurationProducesImmutableCaptureContract() throws {
        let requested = DualCaptureVideoConfiguration(
            resolution: .uhd4K,
            frameRate: 60,
            frontResolution: .hd1080,
            frontFrameRate: 30,
            backResolution: .uhd4K,
            backFrameRate: 60,
            codec: .hevc,
            hdrEnabled: true
        )
        let applied = DualCaptureVideoConfiguration(
            resolution: .hd1080,
            frameRate: 30,
            frontResolution: .hd1080,
            frontFrameRate: 30,
            backResolution: .hd1080,
            backFrameRate: 24,
            codec: .hevc,
            hdrEnabled: true
        )
        let readback = DualCaptureAppliedVideoConfiguration(
            requested: requested,
            applied: applied,
            frontWidth: 1_920,
            frontHeight: 1_080,
            backWidth: 1_920,
            backHeight: 1_080,
            didFallback: true,
            frontFrameRate: 29.97,
            backFrameRate: 23.976,
            fallbackReasons: ["hardware_cost"]
        )

        let contract = readback.captureContract(
            assignedAudioRouteIDs: ["front-route", "back-route", "front-route"],
            finalMixRouteIDs: ["front-route", "back-route"],
            savesPerRouteWAV: true,
            storagePolicy: .originalAndProcessed
        )

        XCTAssertEqual(contract.front?.width, 1_920)
        XCTAssertEqual(contract.front?.frameRate, 29.97)
        XCTAssertEqual(contract.back?.height, 1_080)
        XCTAssertEqual(contract.back?.frameRate, 23.976)
        XCTAssertEqual(contract.front?.codec, CaptureVideoCodec.hevc.rawValue)
        XCTAssertEqual(contract.front?.colorSpace, "ITU-R BT.2020 HLG")
        XCTAssertEqual(contract.audio.assignedRouteIDs, ["front-route", "back-route"])
        XCTAssertEqual(contract.audio.finalMixRouteIDs, ["front-route", "back-route"])
        XCTAssertTrue(contract.audio.savePerRouteWAV)
        XCTAssertEqual(contract.storagePolicy, .originalAndProcessed)

        let manifest = DualCaptureSyncManifest(
            commonStartSeconds: 1,
            frontFirstSampleSeconds: 1,
            backFirstSampleSeconds: 1,
            audioFirstSampleSeconds: 1,
            frontFrameCount: 1,
            backFrameCount: 1,
            audioSampleCount: 1,
            frontVideoURL: URL(fileURLWithPath: "/tmp/front.mov"),
            backVideoURL: URL(fileURLWithPath: "/tmp/back.mov"),
            audioURL: nil,
            recordingConfiguration: contract
        )
        let decoded = try JSONDecoder().decode(
            DualCaptureSyncManifest.self,
            from: JSONEncoder().encode(manifest)
        )
        XCTAssertEqual(decoded.recordingConfiguration, contract)
    }

    func testDualCaptureTakeMapsEveryActualRouteToOneFinalMixSource() throws {
        let frontURL = URL(fileURLWithPath: "/tmp/front.mov")
        let backURL = URL(fileURLWithPath: "/tmp/back.mov")
        let unusedURL = URL(fileURLWithPath: "/tmp/unused.wav")
        let audio = AudioMixProfile(
            assignedRouteIDs: ["front", "back"],
            finalMixRouteIDs: ["front", "back", "unused"],
            savePerRouteWAV: false
        )
        let manifest = DualCaptureSyncManifest(
            commonStartSeconds: 1,
            frontFirstSampleSeconds: 1,
            backFirstSampleSeconds: 1,
            audioFirstSampleSeconds: 1,
            frontFrameCount: 1,
            backFrameCount: 1,
            audioSampleCount: 3,
            frontVideoURL: frontURL,
            backVideoURL: backURL,
            audioURL: nil,
            audioStems: [
                DualCaptureAudioStem(
                    routeID: "front",
                    role: .frontCamera,
                    sourcePosition: "front",
                    firstSampleSeconds: 1,
                    sampleCount: 1,
                    fileURL: nil
                ),
                DualCaptureAudioStem(
                    routeID: "back",
                    role: .backCamera,
                    sourcePosition: "back",
                    firstSampleSeconds: 1,
                    sampleCount: 1,
                    fileURL: nil
                ),
                DualCaptureAudioStem(
                    routeID: "unused",
                    role: .unused,
                    sourcePosition: "unspecified",
                    firstSampleSeconds: 1,
                    sampleCount: 1,
                    fileURL: nil
                )
            ],
            recordingConfiguration: DualRecordingConfiguration(audio: audio)
        )
        let take = DualCaptureTake(
            frontVideoURL: frontURL,
            backVideoURL: backURL,
            audioURL: nil,
            audioStemURLs: [],
            stagingAudioFilesByRouteID: ["unused": unusedURL],
            manifest: manifest,
            readback: nil
        )

        XCTAssertEqual(take.finalMixAudioSources.map { $0.routeID }, ["front", "back", "unused"])
        XCTAssertEqual(take.finalMixAudioSources.map { $0.sourceURL }, [frontURL, backURL, unusedURL])
        XCTAssertTrue(take.exportedPerRouteWAVURLs.isEmpty)
        XCTAssertEqual(take.audioRenderPlan.unusedRouteSources.map { $0.routeID }, ["unused"])
        XCTAssertEqual(take.audioRenderPlan.plannedRouteIDs, ["front", "back", "unused"])
        XCTAssertEqual(take.audioRenderPlan.deliveredRouteIDs, ["front", "back", "unused"])
        let encodedMOVOnlyManifest = try JSONEncoder().encode(manifest)
        XCTAssertFalse(String(decoding: encodedMOVOnlyManifest, as: UTF8.self).contains(unusedURL.path))

        let outputs = DualCaptureAudioOutputManifest(
            commonStartSeconds: 1,
            unusedRouteMovieURLs: ["unused": URL(fileURLWithPath: "/tmp/unused.mov")],
            finalMixRouteIDs: ["front", "back", "unused"],
            finalMixMovieURL: URL(fileURLWithPath: "/tmp/final.mov"),
            exportedWAVURLs: [:],
            failures: [:]
        )
        let decoded = try JSONDecoder().decode(
            DualCaptureSyncManifest.self,
            from: JSONEncoder().encode(manifest.includingAudioOutputs(outputs))
        )
        XCTAssertEqual(decoded.audioOutputs, outputs)
    }

    func testPendingDualCapturePhotoSaveKeepsPartialFailuresAndMigratesLegacyJournal() throws {
        let videoURL = URL(fileURLWithPath: "/tmp/front.mov")
        let audioURL = URL(fileURLWithPath: "/tmp/front.wav")
        let pending = PendingDualCapturePhotoSave(
            videoURLs: [videoURL],
            audioURLs: [audioURL],
            metadataSnapshot: nil
        )
        let partial = pending
            .recording(identifier: "video-id", for: videoURL, kind: .video)
            .recording(error: "denied", for: audioURL, kind: .audio)
        XCTAssertTrue(partial.pendingVideoURLs.isEmpty)
        XCTAssertEqual(partial.pendingAudioURLs, [audioURL])
        XCTAssertFalse(partial.isComplete)
        XCTAssertEqual(partial.videoIdentifiers[videoURL.path], "video-id")
        XCTAssertEqual(partial.failures["audio:front.wav"], "denied")

        let recovered = partial.recording(
            identifier: "audio-id",
            for: audioURL,
            kind: .audio
        )
        XCTAssertTrue(recovered.isComplete)
        XCTAssertTrue(recovered.failures.isEmpty)
        XCTAssertEqual(
            try JSONDecoder().decode(
                PendingDualCapturePhotoSave.self,
                from: JSONEncoder().encode(recovered)
            ).audioIdentifiers[audioURL.path],
            "audio-id"
        )

        let legacyData = try JSONSerialization.data(withJSONObject: [
            "videoURLs": [videoURL.absoluteString]
        ])
        let legacy = try JSONDecoder().decode(
            PendingDualCapturePhotoSave.self,
            from: legacyData
        )
        XCTAssertEqual(legacy.videoURLs, [videoURL])
        XCTAssertTrue(legacy.audioURLs.isEmpty)
        XCTAssertEqual(legacy.pendingVideoURLs, [videoURL])
    }

    func testPendingDualAspectProcessingPlanSurvivesJournalUntilDerivativesExist() throws {
        let sourceURL = URL(fileURLWithPath: "/tmp/dual-aspect/source.mov")
        let configuration = DualAspectPreviewConfiguration(
            sourceFraming: .landscapeSource,
            verticalCenter: DualAspectCropCenter(x: 0.2, y: 0.7),
            horizontalCenter: DualAspectCropCenter(x: 0.8, y: 0.3),
            verticalResolution: .hd1080,
            horizontalResolution: .uhd4K,
            verticalFrameRate: 24,
            horizontalFrameRate: 30,
            verticalMirror: true,
            horizontalMirror: false,
            verticalOrientation: .portrait,
            horizontalOrientation: .landscapeLeft
        )
        let timeline = DualAspectRecordingRotationTimeline(
            startPhysicalOrientation: .portrait,
            samples: [
                DualAspectRecordingOrientationSample(
                    timeSeconds: 1.5,
                    physicalOrientation: .landscapeRight
                )
            ]
        )
        let plan = PendingDualAspectProcessingPlan(
            sourceURL: sourceURL,
            configuration: configuration,
            rotationTimeline: timeline,
            commonEpoch: 42,
            appliedConfiguration: nil,
            lutIdentifier: "built-in-warm",
            lutIntensity: 0.65,
            outputStoragePolicy: .originalAndProcessed
        )
        let pending = PendingDualCapturePhotoSave(
            videoURLs: [sourceURL],
            metadataSnapshot: nil,
            dualAspectProcessingPlan: plan
        )

        XCTAssertTrue(pending.pendingVideoURLs.isEmpty)
        XCTAssertFalse(pending.isComplete)
        let decoded = try JSONDecoder().decode(
            PendingDualCapturePhotoSave.self,
            from: JSONEncoder().encode(pending)
        )
        XCTAssertEqual(decoded.dualAspectProcessingPlan, plan)
        XCTAssertEqual(decoded.dualAspectProcessingPlan?.configuration, configuration)

        let processed = decoded.replacingDualAspectProcessing(
            with: [
                URL(fileURLWithPath: "/tmp/dual-aspect/vertical.mov"),
                URL(fileURLWithPath: "/tmp/dual-aspect/horizontal.mov")
            ],
            processingDirectory: URL(fileURLWithPath: "/tmp/dual-aspect/processed"),
            failures: [:]
        )
        XCTAssertNil(processed.dualAspectProcessingPlan)
        XCTAssertTrue(processed.videoURLs.contains {
            $0.lastPathComponent == "vertical.mov"
        })
        XCTAssertEqual(processed.pendingVideoURLs.count, 2)
    }

    func testPhotoLibraryArtifactFilenameIsStableAndUniquePerStagingPath() {
        let first = URL(fileURLWithPath: "/tmp/Take-A/front.mov")
        let second = URL(fileURLWithPath: "/tmp/Take-B/front.mov")

        let firstName = CameraCaptureController.photoLibraryOriginalFilename(for: first)

        XCTAssertEqual(
            firstName,
            CameraCaptureController.photoLibraryOriginalFilename(for: first)
        )
        XCTAssertNotEqual(
            firstName,
            CameraCaptureController.photoLibraryOriginalFilename(for: second)
        )
        XCTAssertTrue(firstName.hasSuffix("-front.mov"))
    }

    func testMultiCamAudioOutputsDeferOnlyWhenPrimarySaveCanCompleteIndependently() {
        XCTAssertTrue(CameraCaptureController.shouldDeferMultiCamAudioOutputs(
            recordingMode: .dualCapture,
            wantsPhotoLibrarySave: true,
            prioritizesDurableSave: false,
            usesPictureInPicture: false,
            reliabilitySoakRequested: false,
            deliveredAudioRouteCount: 3
        ))
        for excluded in [
            CameraCaptureController.shouldDeferMultiCamAudioOutputs(
                recordingMode: .creator,
                wantsPhotoLibrarySave: true,
                prioritizesDurableSave: false,
                usesPictureInPicture: false,
                reliabilitySoakRequested: false,
                deliveredAudioRouteCount: 3
            ),
            CameraCaptureController.shouldDeferMultiCamAudioOutputs(
                recordingMode: .dualCapture,
                wantsPhotoLibrarySave: false,
                prioritizesDurableSave: false,
                usesPictureInPicture: false,
                reliabilitySoakRequested: false,
                deliveredAudioRouteCount: 3
            ),
            CameraCaptureController.shouldDeferMultiCamAudioOutputs(
                recordingMode: .dualCapture,
                wantsPhotoLibrarySave: true,
                prioritizesDurableSave: true,
                usesPictureInPicture: false,
                reliabilitySoakRequested: false,
                deliveredAudioRouteCount: 3
            ),
            CameraCaptureController.shouldDeferMultiCamAudioOutputs(
                recordingMode: .dualCapture,
                wantsPhotoLibrarySave: true,
                prioritizesDurableSave: false,
                usesPictureInPicture: true,
                reliabilitySoakRequested: false,
                deliveredAudioRouteCount: 3
            ),
            CameraCaptureController.shouldDeferMultiCamAudioOutputs(
                recordingMode: .dualCapture,
                wantsPhotoLibrarySave: true,
                prioritizesDurableSave: false,
                usesPictureInPicture: false,
                reliabilitySoakRequested: true,
                deliveredAudioRouteCount: 3
            ),
            CameraCaptureController.shouldDeferMultiCamAudioOutputs(
                recordingMode: .dualCapture,
                wantsPhotoLibrarySave: true,
                prioritizesDurableSave: false,
                usesPictureInPicture: false,
                reliabilitySoakRequested: false,
                deliveredAudioRouteCount: 0
            )
        ] {
            XCTAssertFalse(excluded)
        }
    }

    func testDualAspectLensConfigurationRequiresTwoDistinctLenses() {
        XCTAssertFalse(DualAspectLensConfiguration().usesIndependentLenses)
        XCTAssertFalse(
            DualAspectLensConfiguration(verticalLensID: "wide", horizontalLensID: "wide")
                .usesIndependentLenses
        )
        XCTAssertTrue(
            DualAspectLensConfiguration(verticalLensID: "wide", horizontalLensID: "ultra")
                .usesIndependentLenses
        )
    }

    func testDualAspectLensConfigurationUsesOneSelectedLensForSharedMasterCrops() {
        let configuration = DualAspectLensConfiguration(
            verticalLensID: "wide",
            horizontalLensID: "wide"
        )
        XCTAssertTrue(configuration.hasLensSelection)
        XCTAssertFalse(configuration.usesIndependentLenses)
        XCTAssertEqual(configuration.sourcePolicy, .sharedSensorCrop)
    }

    func testDualAspectSourcePolicyMigratesLegacyDistinctLensPayload() throws {
        let legacy = Data(#"{"verticalLensID":"front-wide","horizontalLensID":"rear-wide"}"#.utf8)
        let decoded = try JSONDecoder().decode(DualAspectLensConfiguration.self, from: legacy)

        XCTAssertEqual(decoded.sourcePolicy, .independentSensors)
        XCTAssertTrue(decoded.usesIndependentLenses)

        let explicitShared = DualAspectLensConfiguration(
            verticalLensID: "front-wide",
            horizontalLensID: "rear-wide",
            sourcePolicy: .sharedSensorCrop
        )
        XCTAssertFalse(explicitShared.usesIndependentLenses)
    }

    func testCameraOrientationLockHasStablePersistedValues() {
        XCTAssertEqual(CameraOrientationLock.automatic.rawValue, "automatic")
        XCTAssertEqual(CameraOrientationLock.portrait.rawValue, "portrait")
        XCTAssertEqual(CameraOrientationLock.landscape.rawValue, "landscape")
        XCTAssertEqual(CameraOrientationLock.allCases.count, 3)
        for mode: CameraMode in [.video, .cinematic, .slowMotion, .timeLapse, .multiPhoto, .pano, .photo] {
            XCTAssertTrue(CameraOrientationLock.automatic.usesHorizonLevelPreviewRotation(for: mode))
        }
        XCTAssertFalse(CameraOrientationLock.portrait.usesHorizonLevelPreviewRotation(for: .slowMotion))
        XCTAssertFalse(CameraOrientationLock.landscape.usesHorizonLevelPreviewRotation(for: .slowMotion))
        XCTAssertFalse(CameraOrientationLock.portrait.usesHorizonLevelPreviewRotation(for: .video))
    }

    func testBUBROT2701BubbleAxesFollowPhysicalPhotoOrientation() {
        let tilt = 5.0 * Double.pi / 180
        let x = sin(tilt)
        let y = cos(tilt)
        let cases: [(CameraPhysicalOrientation, SIMD3<Double>, Double)] = [
            (.portrait, SIMD3(x, -y, 0), 0),
            (.landscapeLeft, SIMD3(-y, -x, 0), 90),
            (.landscapeRight, SIMD3(y, x, 0), -90),
            (.portraitUpsideDown, SIMD3(-x, y, 0), 180)
        ]
        for (orientation, gravity, degrees) in cases {
            let angle = degrees * Double.pi / 180
            let roll = PhotoLevelBubbleProjection.offset(gravity: gravity,
                orientation: orientation, contentRotationDegrees: degrees)
            let expected = x / sin(22.5 * Double.pi / 180)  // LEVELWIDE1120: full scale is 22.5°
            XCTAssertEqual(Double(roll.x) * cos(angle) + Double(roll.y) * sin(angle), expected, accuracy: 1e-8)
            XCTAssertEqual(-Double(roll.x) * sin(angle) + Double(roll.y) * cos(angle), 0, accuracy: 1e-8)
            var pitched = gravity
            pitched.z = x
            let pitch = PhotoLevelBubbleProjection.offset(gravity: pitched,
                orientation: orientation, contentRotationDegrees: degrees)
            XCTAssertEqual(-Double(pitch.x) * sin(angle) + Double(pitch.y) * cos(angle), expected, accuracy: 1e-8)
        }
        // Near the diagonal, keep the current physical orientation's roll sign.
        let diagonal = SIMD3(sin(46 * Double.pi / 180), -cos(46 * Double.pi / 180), 0)
        XCTAssertGreaterThan(PhotoLevelBubbleProjection.offset(gravity: diagonal,
            orientation: .portrait, contentRotationDegrees: 0).x, 0)
    }

    func testPHJIT27001CropProgressDoesNotDependOnMotionSampleSteps() {
        let oneStep = PhotoHorizonPreviewPolicy.nextScale(current: 1, target: 1.6, elapsed: 1.0 / 30)
        var twoFrames = PhotoHorizonPreviewPolicy.nextScale(current: 1, target: 1.6, elapsed: 1.0 / 60)
        XCTAssertGreaterThan(twoFrames, 1)
        XCTAssertLessThan(twoFrames, oneStep)
        twoFrames = PhotoHorizonPreviewPolicy.nextScale(current: twoFrames, target: 1.6, elapsed: 1.0 / 60)
        XCTAssertEqual(twoFrames, oneStep, accuracy: 1e-10)
        var value = 1.0
        for _ in 0..<30 {
            let next = PhotoHorizonPreviewPolicy.nextScale(current: value, target: 1.6, elapsed: 1.0 / 60)
            XCTAssertGreaterThanOrEqual(next, value)
            XCTAssertLessThanOrEqual(next, 1.6)
            value = next
        }
        XCTAssertEqual(value, 1.6, accuracy: 0.001)
        XCTAssertEqual(PhotoHorizonPreviewPolicy.nextScale(current: value, target: 1, elapsed: 0), value)
    }

    func testPHJIT27001PhotoPreviewCorrectionIsContinuousAcrossCardinals() {
        let radians = Double.pi / 180
        for degrees in [-30.0, -10, 0, 10, 30] {
            XCTAssertEqual(PhotoHorizonPreviewPolicy.correctionRadians(residual: degrees * radians),
                degrees * radians, accuracy: 1e-10)
        }
        for boundary in [-135.0, -45, 45, 135] {
            let left = PhotoHorizonPreviewPolicy.correctionRadians(residual: (boundary - 0.001) * radians)
            let right = PhotoHorizonPreviewPolicy.correctionRadians(residual: (boundary + 0.001) * radians)
            XCTAssertEqual(left, right, accuracy: 1e-6)
        }
        // For the approved 7.5-degree fade on each side of the diagonal,
        // f(x)=x*g(t), |g|<=1 and |g'|<=1.5. Thus |f'|<=1+(45/7.5)*1.5=10.
        // Keep the complete sweep; the former 0.5-degree limit assumed the old
        // 15-degree fade and incorrectly constrained the new curve's slope.
        let inputStep = 0.1 * radians
        let derivativeBound = 1 + (45.0 / 7.5) * 1.5
        var previous = PhotoHorizonPreviewPolicy.correctionRadians(residual: -Double.pi)
        for step in 1...3600 {
            let correction = PhotoHorizonPreviewPolicy.correctionRadians(
                residual: (-180 + Double(step) / 10) * radians)
            XCTAssertTrue(correction.isFinite)
            XCTAssertLessThanOrEqual(abs(correction - previous), derivativeBound * inputStep + 1e-10)
            previous = correction
        }
        XCTAssertEqual(PhotoHorizonPreviewPolicy.correctionRadians(residual: .nan), 0)
    }

    func testPHROT27001PhotoRotationFollowsCardinalBeforeResidualLevelling() async {
        let service = CameraCaptureService(portraitLockedPreviewCanvas: true)
        let sensor = SensorUprightSnapshot(position: .back, deviceType: "wide",
            previewAngle: 90, captureAngle: 90, orientationEpoch: 1)
        for orientation in CameraInterfaceOrientation.allCases {
            await service.setVideoRotationAngle(CGFloat(orientation.videoRotationAngle),
                usesHorizonLevelRotation: true)
            let result = await service.orientationResolution(for: sensor)
            XCTAssertEqual(result.previewRotationDegrees, 90, "Preview buffer must not rotate again as the handset turns")
            XCTAssertEqual(result.captureRotationDegrees, orientation.videoRotationAngle)
        }
        await service.setVideoRotationAngle(0, usesHorizonLevelRotation: true,
            sensorRotationOverrides: [.backWide: 270])
        let manual = await service.orientationResolution(for: sensor)
        XCTAssertEqual(manual.previewRotationDegrees, 270)
        XCTAssertEqual(manual.captureRotationDegrees, 270)
    }

    func testCameraOrientationStateMapsInterfaceOrientationToVideoRotation() {
        XCTAssertEqual(CameraInterfaceOrientation.portrait.videoRotationAngle, 90)
        XCTAssertEqual(CameraInterfaceOrientation.portraitUpsideDown.videoRotationAngle, 270)
        XCTAssertEqual(CameraInterfaceOrientation.landscapeLeft.videoRotationAngle, 180)
        XCTAssertEqual(CameraInterfaceOrientation.landscapeRight.videoRotationAngle, 0)
        XCTAssertTrue(CameraInterfaceOrientation.landscapeLeft.isLandscape)
        XCTAssertFalse(CameraInterfaceOrientation.portrait.isLandscape)

        XCTAssertEqual(
            CameraInterfaceOrientation.portrait.contentRotationDegrees(for: .portrait),
            0
        )
        XCTAssertEqual(
            CameraInterfaceOrientation.portraitUpsideDown.contentRotationDegrees(
                for: .portraitUpsideDown
            ),
            0
        )
        XCTAssertEqual(
            CameraInterfaceOrientation.landscapeLeft.contentRotationDegrees(for: .landscapeRight),
            0
        )
        XCTAssertEqual(
            CameraInterfaceOrientation.landscapeRight.contentRotationDegrees(for: .landscapeLeft),
            0
        )
        XCTAssertEqual(
            CameraInterfaceOrientation.portrait.contentRotationDegrees(for: .landscapeLeft),
            90
        )
        XCTAssertEqual(
            CameraInterfaceOrientation.portrait.contentRotationDegrees(for: .landscapeRight),
            -90
        )

        let state = CameraOrientationState(
            interfaceOrientation: .landscapeLeft,
            epoch: 4,
            isLocked: true
        )
        XCTAssertEqual(state.videoRotationAngle, 180)
        XCTAssertEqual(state.epoch, 4)
        XCTAssertTrue(state.isLocked)
    }

    func testMultiPhotoFixedCanvasKeepsDisplayAndFocusBasisAcrossPhysicalTurns() {
        let point = CGPoint(x: 0.2, y: 0.7)
        let reference = CameraSourceToDisplayTransform(rotationDegrees: 90, mirrorsHorizontally: false)
            .sourcePoint(fromDisplayPoint: point)
        for orientation in [CameraPhysicalOrientation.portrait, .landscapeLeft, .landscapeRight, .portraitUpsideDown] {
            for sensorAngle in [CGFloat(0), 90, 180, 270] {
                let angle = MultiPhotoCaptureService.previewRotationAngle(
                    sensorAngle: sensorAngle, physicalOrientation: orientation,
                    mirrored: false, fixedCanvasRotation: 90
                )
                let transformed = CameraSourceToDisplayTransform(
                    rotationDegrees: Double(angle), mirrorsHorizontally: false
                ).sourcePoint(fromDisplayPoint: point)
                XCTAssertEqual(transformed.x, reference.x, accuracy: 0.0001)
                XCTAssertEqual(transformed.y, reference.y, accuracy: 0.0001)
            }
        }
    }

    func testMultiPhotoPortraitPreviewRotationAppliesClockwiseCorrection() {
        let orientations: [CameraPhysicalOrientation] = [
            .portrait, .portraitUpsideDown, .landscapeLeft, .landscapeRight
        ]
        let angles: [CGFloat] = [0, 90, 180, 270]

        for orientation in orientations {
            for mirrored in [false, true] {
                for sensorAngle in angles {
                    let expected: CGFloat
                    switch orientation {
                    case .portrait, .portraitUpsideDown:
                        expected = (sensorAngle + (mirrored ? -90 : 90) + 360)
                            .truncatingRemainder(dividingBy: 360)
                    case .landscapeLeft, .landscapeRight:
                        expected = sensorAngle
                    }
                    XCTAssertEqual(
                        MultiPhotoCaptureService.previewRotationAngle(
                            sensorAngle: sensorAngle,
                            physicalOrientation: orientation,
                            mirrored: mirrored
                        ),
                        expected,
                        accuracy: 0.001,
                        "orientation=\(orientation), mirrored=\(mirrored), angle=\(sensorAngle)"
                    )
                }
            }
        }
    }

    func testMultiPhotoFocusInversePreservesPointAcrossPortraitCorrection() {
        let point = CGPoint(x: 0.2, y: 0.7)
        let rotatedPoint = CGPoint(x: 1 - point.y, y: point.x)

        for mirrored in [false, true] {
            for sensorAngle in [0.0, 90.0, 180.0, 270.0] {
                let correction = mirrored ? -90.0 : 90.0
                let oldTransform = CameraSourceToDisplayTransform(
                    rotationDegrees: sensorAngle,
                    mirrorsHorizontally: mirrored
                )
                let newTransform = CameraSourceToDisplayTransform(
                    rotationDegrees: sensorAngle + correction,
                    mirrorsHorizontally: mirrored
                )
                let oldDevicePoint = oldTransform.sourcePoint(fromDisplayPoint: point)
                let newDevicePoint = newTransform.sourcePoint(fromDisplayPoint: rotatedPoint)
                XCTAssertEqual(newDevicePoint.x, oldDevicePoint.x, accuracy: 0.001)
                XCTAssertEqual(newDevicePoint.y, oldDevicePoint.y, accuracy: 0.001)
            }
        }
    }

    func testDualAspectPreviewConfigurationReadsLegacyCropOnlyPayload() throws {
        let data = Data(#"{"verticalCenter":{"x":0.2,"y":0.3},"horizontalCenter":{"x":0.7,"y":0.8}}"#.utf8)
        let decoded = try JSONDecoder().decode(DualAspectPreviewConfiguration.self, from: data)
        XCTAssertTrue(decoded.verticalPaneFirst)
        XCTAssertEqual(decoded.appliedHorizontalCenter.y, 0.8)
        var swapped = decoded
        swapped.verticalPaneFirst = false
        XCTAssertEqual(try JSONDecoder().decode(DualAspectPreviewConfiguration.self,
            from: JSONEncoder().encode(swapped)), swapped)
        XCTAssertEqual(decoded.verticalCenter.x, 0.2)
        XCTAssertNil(decoded.lensConfiguration.verticalLensID)
        XCTAssertNil(decoded.lensConfiguration.horizontalLensID)
        XCTAssertEqual(decoded.sourceFraming, .fullView)
        XCTAssertEqual(decoded.verticalOrientation, .portrait)
        XCTAssertEqual(decoded.horizontalOrientation, .landscapeRight)
    }

    func testDualAspectPreviewConfigurationRoundTripsSourceFraming() throws {
        let configuration = DualAspectPreviewConfiguration(sourceFraming: .landscapeSource)

        let decoded = try JSONDecoder().decode(
            DualAspectPreviewConfiguration.self,
            from: JSONEncoder().encode(configuration)
        )

        XCTAssertEqual(decoded.sourceFraming, .landscapeSource)
        XCTAssertEqual(decoded, configuration)
    }

    func testDualAspectPreviewConfigurationPreservesUprightOrientationDefaults() throws {
        let data = Data(#"{"verticalOrientation":"portrait","horizontalOrientation":"landscapeRight"}"#.utf8)
        let decoded = try JSONDecoder().decode(DualAspectPreviewConfiguration.self, from: data)

        XCTAssertEqual(decoded.verticalOrientation, .portrait)
        XCTAssertEqual(decoded.horizontalOrientation, .landscapeRight)
    }

    func testDualAspectCropResolutionTracksPhysicalOrientation() {
        // MCMAX0908A: 4K sensor data cannot provide an uncropped landscape
        // 4K image while held upright; turning the device restores the width.
        XCTAssertEqual(CaptureVideoResolution.uhd4K.maximumAspectCrop(
            portrait: false, deviceOrientation: .portrait),
            CaptureVideoResolution(width: 2_160, height: 1_216))
        XCTAssertEqual(CaptureVideoResolution.uhd4K.maximumAspectCrop(
            portrait: false, deviceOrientation: .landscapeRight), .uhd4K)
        XCTAssertEqual(CaptureVideoResolution.uhd4K.maximumAspectCrop(
            portrait: true, deviceOrientation: .portrait),
            CaptureVideoResolution(width: 2_160, height: 3_840))
        XCTAssertEqual(
            CaptureVideoResolution.hd1080.maximumAspectCrop(
                portrait: true,
                deviceOrientation: .portrait
            ),
            CaptureVideoResolution(width: 1_080, height: 1_920)
        )
        XCTAssertEqual(
            CaptureVideoResolution.hd1080.maximumAspectCrop(
                portrait: false,
                deviceOrientation: .portrait
            ),
            CaptureVideoResolution(width: 1_080, height: 608)
        )
        XCTAssertEqual(
            CaptureVideoResolution.hd1080.maximumAspectCrop(
                portrait: true,
                deviceOrientation: .landscapeRight
            ),
            CaptureVideoResolution(width: 608, height: 1_080)
        )
        XCTAssertEqual(
            CaptureVideoResolution.hd1080.maximumAspectCrop(
                portrait: false,
                deviceOrientation: .landscapeRight
            ),
            .hd1080
        )
    }

    func testDualAspectUnavailableReportHasExplicitReason() {
        let report = DualAspectLensSupportReport.unavailable("렌즈 조합 불가")
        XCTAssertFalse(report.isSupported)
        XCTAssertEqual(report.reason, "렌즈 조합 불가")
        XCTAssertNil(report.hardwareCost)
    }

    func testMultiCamPreviewMaskRoundTripsAndOlderConfigurationStillDecodes() throws {
        var configuration = MultiCamPreviewConfiguration.backMain
        configuration.pipMask = .circle
        configuration.pipReferenceCanvasAspectRatio = 375.0 / 812.0
        let decoded = try JSONDecoder().decode(
            MultiCamPreviewConfiguration.self,
            from: JSONEncoder().encode(configuration)
        )
        XCTAssertEqual(decoded.pipMask, .circle)
        XCTAssertEqual(decoded.pipReferenceCanvasAspectRatio, configuration.pipReferenceCanvasAspectRatio)

        let legacy = Data(#"{"mode":"pictureInPicture","mainPane":"back","pipRect":{"x":0.66,"y":0.04,"width":0.3,"height":0.24},"frontGridEnabled":true,"backGridEnabled":true,"pipCornerRadius":18,"paneSpacing":1}"#.utf8)
        let legacyDecoded = try JSONDecoder().decode(MultiCamPreviewConfiguration.self, from: legacy)
        XCTAssertNil(legacyDecoded.pipMask)
        XCTAssertNil(legacyDecoded.pipReferenceCanvasAspectRatio)
    }

    func testMultiCamPreviewCirclePiPFrameStaysInsideSafeBoundsAfterPresentationScale() {
        let bounds = CGRect(x: 0, y: 0, width: 1_000, height: 1_500)
        let frame = MultiCamPreviewNormalizedRect(
            x: 0.92,
            y: 0.90,
            width: 0.60,
            height: 0.60
        ).resolvedPiP(
            in: bounds,
            mask: .circle,
            presentationScale: 1.12,
            edgeInset: 12
        )
        let safeBounds = bounds.insetBy(dx: 12, dy: 12)
        let presentedFrame = CGRect(
            x: frame.midX - frame.width * 1.12 / 2,
            y: frame.midY - frame.height * 1.12 / 2,
            width: frame.width * 1.12,
            height: frame.height * 1.12
        )

        XCTAssertEqual(frame.width, frame.height, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(presentedFrame.minX, safeBounds.minX - 0.001)
        XCTAssertGreaterThanOrEqual(presentedFrame.minY, safeBounds.minY - 0.001)
        XCTAssertLessThanOrEqual(presentedFrame.maxX, safeBounds.maxX + 0.001)
        XCTAssertLessThanOrEqual(presentedFrame.maxY, safeBounds.maxY + 0.001)
    }

    func testPIPMAX1003PinchReachesFirstCanvasEdgeWithoutChangingAspect() throws {
        for bounds in [CGRect(x: 20, y: 40, width: 390, height: 640),
                       CGRect(x: 20, y: 40, width: 640, height: 390)] {
            for mask in MultiCamPreviewMask.allCases {
                for ratio in [CGFloat(9.0 / 16.0), 16.0 / 9.0, 4.0 / 3.0] {
                    let start = MultiCamPreviewNormalizedRect.defaultPiP
                    let resized = start.resizedPiP(in: bounds, scale: 100, mask: mask, outputAspectRatio: ratio)
                    let frame = resized.resolvedPiP(in: bounds, mask: mask, outputAspectRatio: ratio)
                    XCTAssertEqual(frame.width / frame.height, mask == .circle ? 1 : ratio, accuracy: 0.0001)
                    XCTAssertTrue(abs(frame.width - bounds.width) < 0.001 || abs(frame.height - bounds.height) < 0.001)
                    XCTAssertGreaterThanOrEqual(frame.minX, bounds.minX - 0.001)
                    XCTAssertGreaterThanOrEqual(frame.minY, bounds.minY - 0.001)
                    XCTAssertLessThanOrEqual(frame.maxX, bounds.maxX + 0.001)
                    XCTAssertLessThanOrEqual(frame.maxY, bounds.maxY + 0.001)
                    let restored = try JSONDecoder().decode(MultiCamPreviewNormalizedRect.self,
                        from: JSONEncoder().encode(resized))
                    XCTAssertEqual(restored.resolvedPiP(in: bounds, mask: mask, outputAspectRatio: ratio), frame)
                    let small = resized.resizedPiP(in: bounds, scale: 0.5, mask: mask, outputAspectRatio: ratio)
                        .resolvedPiP(in: bounds, mask: mask, outputAspectRatio: ratio)
                    XCTAssertEqual(small.width, frame.width / 2, accuracy: 0.001)
                    XCTAssertEqual(small.height, frame.height / 2, accuracy: 0.001)
                }
            }
        }
    }

    func testPIPMAX1003CircleKeepsPhysicalSquareForDifferentNormalizedAxes() {
        let bounds = CGRect(x: 0, y: 0, width: 390, height: 800)
        let resized = MultiCamPreviewNormalizedRect.defaultPiP.resizedPiP(in: bounds, scale: 100, mask: .circle)
        XCTAssertEqual(resized.width, 1, accuracy: 0.0001)
        XCTAssertEqual(resized.height, 390.0 / 800.0, accuracy: 0.0001)
        let frame = resized.resolvedPiP(in: bounds, mask: .circle)
        XCTAssertEqual(frame.width, 390, accuracy: 0.0001)
        XCTAssertEqual(frame.height, 390, accuracy: 0.0001)
        let tiny = resized.resizedPiP(in: bounds, scale: 0.001, mask: .circle)
        let tinyFrame = tiny.resolvedPiP(in: bounds, mask: .circle)
        XCTAssertEqual(tinyFrame.width, 390 * 0.16, accuracy: 0.001)
        XCTAssertEqual(tinyFrame.width, tinyFrame.height, accuracy: 0.001)
        XCTAssertEqual(tiny.resizedPiP(in: bounds, scale: 100, mask: .circle)
            .resolvedPiP(in: bounds, mask: .circle).width, 390, accuracy: 0.001)
    }

    func testPIPMAX1003MaximumAndScaledSizeSurviveDifferentMovieCanvasAspect() {
        for preview in [CGRect(x: 0, y: 0, width: 375, height: 812),
                        CGRect(x: 0, y: 0, width: 812, height: 375)] {
            let movie = preview.width < preview.height
                ? CGRect(x: 0, y: 0, width: 2_160, height: 3_840)
                : CGRect(x: 0, y: 0, width: 3_840, height: 2_160)
            for mask in MultiCamPreviewMask.allCases {
                for ratio in [CGFloat(9.0 / 16.0), 16.0 / 9.0, 4.0 / 3.0] {
                    let maximum = MultiCamPreviewNormalizedRect.defaultPiP.resizedPiP(
                        in: preview, scale: 100, mask: mask, outputAspectRatio: ratio)
                    let saved = maximum.resolvedPiP(in: movie, mask: mask, outputAspectRatio: ratio,
                        referenceCanvasAspectRatio: preview.width / preview.height)
                    XCTAssertEqual(saved.width / saved.height, mask == .circle ? 1 : ratio, accuracy: 0.0001)
                    XCTAssertTrue(abs(saved.width - movie.width) < 0.001 || abs(saved.height - movie.height) < 0.001)
                    XCTAssertTrue(movie.insetBy(dx: -0.001, dy: -0.001).contains(saved))
                    // 75% stays above the legacy minimum size even for a portrait pane on a wide canvas.
                    let scaled = maximum.resizedPiP(in: preview, scale: 0.75, mask: mask, outputAspectRatio: ratio)
                    let savedScaled = scaled.resolvedPiP(in: movie, mask: mask, outputAspectRatio: ratio,
                        referenceCanvasAspectRatio: preview.width / preview.height)
                    XCTAssertEqual(savedScaled.width, saved.width * 0.75, accuracy: 0.001)
                    XCTAssertEqual(savedScaled.height, saved.height * 0.75, accuracy: 0.001)
                }
            }
        }
    }

    func testCirclePiPNormalizationPersistsSquareRectAroundOriginalCenter() {
        let rect = MultiCamPreviewNormalizedRect(
            x: 0.20,
            y: 0.30,
            width: 0.50,
            height: 0.30
        )

        let normalized = rect.normalized(for: .circle)

        XCTAssertEqual(normalized.width, normalized.height, accuracy: 0.001)
        XCTAssertEqual(normalized.x + normalized.width / 2, 0.45, accuracy: 0.001)
        XCTAssertEqual(normalized.y + normalized.height / 2, 0.45, accuracy: 0.001)
    }

    func testDualAspectCropConfigurationClampsAndRoundTrips() throws {
        let center = DualAspectCropCenter(x: 1.4, y: -0.2).clamped()
        XCTAssertEqual(center, DualAspectCropCenter(x: 1, y: 0))
        let configuration = DualAspectPreviewConfiguration(
            verticalCenter: center,
            horizontalCenter: .center
        )
        let decoded = try JSONDecoder().decode(
            DualAspectPreviewConfiguration.self,
            from: JSONEncoder().encode(configuration)
        )
        XCTAssertEqual(decoded, configuration)

        var shared = configuration
        shared.horizontalCenter = DualAspectCropCenter(x: 0.2, y: 0.8)
        XCTAssertEqual(shared.appliedHorizontalCenter, DualAspectCropCenter(x: 0.2, y: 0.8))
        shared.lensConfiguration.sourcePolicy = .independentSensors
        XCTAssertEqual(shared.appliedHorizontalCenter, shared.horizontalCenter)
    }

    func testDualAspectPreviewLayoutOverlaysSharedSensorAndSplitsIndependentSensors() {
        let bounds = CGRect(x: 0, y: 0, width: 390, height: 640)
        let shared = DualAspectPreviewLayout.resolve(in: bounds, sharedSensor: true)

        XCTAssertEqual(shared.verticalFrame.midX, bounds.midX, accuracy: 1)
        XCTAssertEqual(shared.verticalFrame.minY, bounds.minY + 2, accuracy: 1)
        XCTAssertEqual(shared.verticalFrame.width / shared.verticalFrame.height, 9.0 / 16.0, accuracy: 0.01)
        XCTAssertEqual(shared.horizontalFrame.maxY, bounds.maxY - 2, accuracy: 1)
        XCTAssertEqual(shared.horizontalFrame.width / shared.horizontalFrame.height, 16.0 / 9.0, accuracy: 0.01)
        XCTAssertTrue(shared.verticalFrame.intersects(shared.horizontalFrame))

        let liveSource = DualAspectPreviewLayout.resolve(
            in: bounds,
            sharedSensor: true,
            sourceSize: CGSize(width: 3, height: 4)
        )
        let sourceFrame = try! XCTUnwrap(liveSource.sourceFrame)
        XCTAssertTrue(bounds.contains(sourceFrame), "The full sensor image must remain visible.")
        XCTAssertEqual(sourceFrame.width / sourceFrame.height, 3.0 / 4.0, accuracy: 0.01)
        XCTAssertEqual(liveSource.verticalFrame.minY, sourceFrame.minY, accuracy: 1)
        XCTAssertEqual(liveSource.verticalFrame.maxY, sourceFrame.maxY, accuracy: 1)
        XCTAssertEqual(liveSource.horizontalFrame.midY, sourceFrame.midY, accuracy: 1)

        let independent = DualAspectPreviewLayout.resolve(in: bounds, sharedSensor: false)
        XCTAssertFalse(independent.verticalFrame.intersects(independent.horizontalFrame))
        XCTAssertGreaterThan(independent.verticalFrame.height, independent.horizontalFrame.height)
        let reversed = DualAspectPreviewLayout.resolve(in: bounds, sharedSensor: false, verticalPaneFirst: false)
        XCTAssertLessThan(reversed.horizontalFrame.maxY, reversed.verticalFrame.minY)
        XCTAssertEqual(reversed.verticalFrame.height, independent.verticalFrame.height)
        XCTAssertEqual(independent.horizontalFrame.maxY, bounds.maxY, accuracy: 0.01)

        let wide = DualAspectPreviewLayout.resolve(in: CGRect(x: 0, y: 0, width: 800, height: 300), sharedSensor: false)
        XCTAssertLessThan(wide.verticalFrame.maxY, wide.horizontalFrame.minY)
        XCTAssertEqual(wide.verticalFrame.width, 800)
    }

    func testDASPCT9071IndependentPreviewContentMeetsAtPaneBoundary() {
        let paneBounds = CGRect(x: 0, y: 0, width: 390, height: 319)
        let vertical = DualAspectPreviewLayout.contentFrame(
            in: paneBounds,
            aspectRatio: 9.0 / 16.0,
            verticalAlignment: .bottom
        )
        let horizontal = DualAspectPreviewLayout.contentFrame(
            in: paneBounds,
            aspectRatio: 16.0 / 9.0,
            verticalAlignment: .top
        )

        XCTAssertEqual(vertical.maxY, paneBounds.maxY - 2, accuracy: 0.01)
        XCTAssertEqual(horizontal.minY, paneBounds.minY + 2, accuracy: 0.01)
        XCTAssertEqual(vertical.width / vertical.height, 9.0 / 16.0, accuracy: 0.01)
        XCTAssertEqual(horizontal.width / horizontal.height, 16.0 / 9.0, accuracy: 0.01)

        let reversedVertical = DualAspectPreviewLayout.contentFrame(
            in: paneBounds,
            aspectRatio: 9.0 / 16.0,
            verticalAlignment: .top
        )
        let reversedHorizontal = DualAspectPreviewLayout.contentFrame(
            in: paneBounds,
            aspectRatio: 16.0 / 9.0,
            verticalAlignment: .bottom
        )
        XCTAssertEqual(reversedVertical.minY, paneBounds.minY + 2, accuracy: 0.01)
        XCTAssertEqual(reversedHorizontal.maxY, paneBounds.maxY - 2, accuracy: 0.01)

        let centered = DualAspectPreviewLayout.contentFrame(
            in: paneBounds,
            aspectRatio: 16.0 / 9.0,
            verticalAlignment: .center
        )
        XCTAssertEqual(centered.midY, paneBounds.midY, accuracy: 0.5)
    }

    func testDualAspectConfigurationPersistsEachPaneFormatIndependently() throws {
        let configuration = DualAspectPreviewConfiguration(
            lensConfiguration: DualAspectLensConfiguration(
                verticalLensID: "back-wide",
                horizontalLensID: "back-telephoto"
            ),
            verticalResolution: CaptureVideoResolution(width: 1_920, height: 1_080),
            horizontalResolution: CaptureVideoResolution(width: 3_840, height: 2_160),
            verticalFrameRate: 60,
            horizontalFrameRate: 30
        )

        let decoded = try JSONDecoder().decode(
            DualAspectPreviewConfiguration.self,
            from: JSONEncoder().encode(configuration)
        )

        XCTAssertEqual(decoded, configuration)
        XCTAssertEqual(decoded.resolution(for: .vertical), CaptureVideoResolution(width: 1_920, height: 1_080))
        XCTAssertEqual(decoded.resolution(for: .horizontal), CaptureVideoResolution(width: 3_840, height: 2_160))
        XCTAssertEqual(decoded.frameRate(for: .vertical), 60)
        XCTAssertEqual(decoded.frameRate(for: .horizontal), 30)
        XCTAssertEqual(decoded.orientation(for: .vertical), .portrait)
        XCTAssertEqual(decoded.orientation(for: .horizontal), .landscapeRight)
    }

    func testDualAspectConfigurationPersistsPaneMirrorAndOrientation() throws {
        let configuration = DualAspectPreviewConfiguration(
            lensConfiguration: DualAspectLensConfiguration(
                verticalLensID: "front-wide",
                horizontalLensID: "rear-wide",
                sourcePolicy: .independentSensors
            ),
            verticalMirror: true,
            horizontalMirror: false,
            verticalOrientation: .portraitUpsideDown,
            horizontalOrientation: .landscapeLeft
        )

        let decoded = try JSONDecoder().decode(
            DualAspectPreviewConfiguration.self,
            from: JSONEncoder().encode(configuration)
        )

        XCTAssertEqual(decoded, configuration)
        XCTAssertTrue(decoded.mirror(for: .vertical))
        XCTAssertEqual(decoded.orientation(for: .horizontal), .landscapeLeft)
    }

    @MainActor
    func testCameraPreviewCustomizationPersistsAspectBoundsAndPaneZOrder() throws {
        let suiteName = "CameraFeatureModelsTests.previewCustomization.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let bounds = CGRect(x: 0, y: 0, width: 400, height: 800)
        let customization = CameraPreviewCustomization(defaults: defaults)
        customization.select("aspect", custom: true)
        customization.update(
            "vertical",
            key: "aspect",
            frame: CGRect(x: 40, y: 120, width: 120, height: 240),
            bounds: bounds
        )
        customization.update(
            "horizontal",
            key: "aspect",
            frame: CGRect(x: 180, y: 400, width: 160, height: 90),
            bounds: bounds
        )
        customization.finish()

        let restored = CameraPreviewCustomization(defaults: defaults)
        XCTAssertTrue(restored.enabled.contains("aspect"))
        XCTAssertEqual(restored.zIndex("vertical", key: "aspect"), 0)
        XCTAssertEqual(restored.zIndex("horizontal", key: "aspect"), 1)
        let verticalRect = try XCTUnwrap(restored.rectangles["aspect.vertical"])
        XCTAssertEqual(verticalRect.minX, 0.1, accuracy: 0.001)
        XCTAssertEqual(verticalRect.minY, 0.15, accuracy: 0.001)

        let portrait = restored.frame(
            "vertical",
            key: "aspect",
            fallback: .zero,
            bounds: bounds,
            aspect: 9.0 / 16.0
        )
        let landscape = restored.frame(
            "horizontal",
            key: "aspect",
            fallback: .zero,
            bounds: bounds,
            aspect: 16.0 / 9.0
        )
        XCTAssertEqual(portrait.width / portrait.height, 9.0 / 16.0, accuracy: 0.001)
        XCTAssertEqual(landscape.width / landscape.height, 16.0 / 9.0, accuracy: 0.001)
        XCTAssertEqual(portrait.midX, 100, accuracy: 0.001)
        XCTAssertEqual(portrait.midY, 240, accuracy: 0.001)
        XCTAssertTrue(bounds.contains(portrait))
        XCTAssertTrue(bounds.contains(landscape))
    }

    @MainActor
    func testCameraPreviewCustomizationPresetToggleKeepsOtherKeyAndResetClearsBounds() throws {
        let suiteName = "CameraFeatureModelsTests.previewCustomization.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let bounds = CGRect(x: 0, y: 0, width: 390, height: 844)
        let fallback = CGRect(x: 20, y: 30, width: 200, height: 300)
        let customization = CameraPreviewCustomization(defaults: defaults)
        customization.select("aspect", custom: true)
        customization.update(
            "vertical",
            key: "aspect",
            frame: CGRect(x: 60, y: 180, width: 140, height: 250),
            bounds: bounds
        )
        customization.select("multi", custom: true)
        customization.update(
            "front",
            key: "multi",
            frame: CGRect(x: 220, y: 420, width: 140, height: 100),
            bounds: bounds
        )
        customization.finish()

        let preset = CameraPreviewCustomization(defaults: defaults)
        preset.select("aspect", custom: false)
        let presetState = CameraPreviewCustomization(defaults: defaults)
        XCTAssertFalse(presetState.enabled.contains("aspect"))
        XCTAssertTrue(presetState.enabled.contains("multi"))
        XCTAssertEqual(
            presetState.frame("vertical", key: "aspect", fallback: fallback, bounds: bounds, aspect: 9.0 / 16.0),
            fallback
        )

        presetState.select("aspect", custom: true)
        let reapplied = presetState.frame(
            "vertical",
            key: "aspect",
            fallback: fallback,
            bounds: bounds,
            aspect: 9.0 / 16.0
        )
        XCTAssertNotEqual(reapplied, fallback)
        presetState.reset("aspect")
        presetState.select("aspect", custom: false)
        presetState.finish()

        let cleared = CameraPreviewCustomization(defaults: defaults)
        XCTAssertFalse(cleared.enabled.contains("aspect"))
        XCTAssertFalse(cleared.rectangles.keys.contains { $0.hasPrefix("aspect.") })
        XCTAssertEqual(
            cleared.frame("vertical", key: "aspect", fallback: fallback, bounds: bounds, aspect: 9.0 / 16.0),
            fallback
        )
        XCTAssertTrue(cleared.enabled.contains("multi"))
        XCTAssertGreaterThanOrEqual(cleared.zIndex("front", key: "multi"), 0)
    }

    func testDualAspectSharedSourcePresentationTransformKeepsCenterAndAppliesMirror() {
        let outputSize = CGSize(width: 1_080, height: 1_920)
        let center = CGPoint(x: outputSize.width / 2, y: outputSize.height / 2)
        let mirrored = DualAspectVideoProcessor.presentationTransform(
            outputSize: outputSize,
            rotationDegrees: 0,
            mirrored: true
        )
        let rotated = DualAspectVideoProcessor.presentationTransform(
            outputSize: outputSize,
            rotationDegrees: 90,
            mirrored: false
        )

        XCTAssertEqual(center.applying(mirrored).x, center.x, accuracy: 0.001)
        XCTAssertEqual(center.applying(mirrored).y, center.y, accuracy: 0.001)
        XCTAssertLessThan(CGPoint(x: center.x + 100, y: center.y).applying(mirrored).x, center.x)
        XCTAssertEqual(center.applying(rotated).x, center.x, accuracy: 0.001)
        XCTAssertEqual(center.applying(rotated).y, center.y, accuracy: 0.001)
        XCTAssertGreaterThan(CGPoint(x: center.x + 100, y: center.y).applying(rotated).y, center.y)
    }

    func testDualAspectSharedSourceUsesTheLargestRequestedPaneFormat() {
        let vertical = CaptureVideoResolution(width: 1_920, height: 1_080)
        let horizontal = CaptureVideoResolution(width: 3_840, height: 2_160)

        XCTAssertEqual(
            CameraCaptureController.dualAspectSharedSourceResolution(
                vertical: vertical,
                horizontal: horizontal
            ),
            horizontal
        )
    }

    func testDualAspectCommonEpochManifestKeepsBothResultRoles() {
        let manifest = DualAspectCommonEpochManifest(
            commonEpoch: 17,
            sourcePolicy: .sharedSensorCrop,
            verticalLensID: "rear-wide",
            horizontalLensID: "rear-wide",
            verticalURL: URL(fileURLWithPath: "/tmp/vertical.mov"),
            horizontalURL: URL(fileURLWithPath: "/tmp/horizontal.mov"),
            commonStartSeconds: 12.5,
            verticalFirstSampleSeconds: 12.5,
            horizontalFirstSampleSeconds: 12.5,
            verticalFrameCount: 300,
            horizontalFrameCount: 300,
            audioFirstSampleSeconds: 12.5,
            audioSampleCount: 480_000
        )

        XCTAssertEqual(manifest.commonEpoch, 17)
        XCTAssertEqual(manifest.commonStartSeconds, 12.5)
        XCTAssertEqual(manifest.verticalFirstSampleSeconds, manifest.horizontalFirstSampleSeconds)
        XCTAssertEqual(manifest.verticalFrameCount, 300)
        XCTAssertEqual(manifest.audioSampleCount, 480_000)
        XCTAssertEqual(manifest.results.map(\.role), ["vertical", "horizontal"])
        XCTAssertEqual(manifest.results.map(\.url.lastPathComponent), ["vertical.mov", "horizontal.mov"])
    }

    func testDualAspectCommonEpochManifestSanitizesRoleURLs() throws {
        let manifest = DualAspectCommonEpochManifest(
            commonEpoch: 18,
            sourcePolicy: .sharedSensorCrop,
            verticalLensID: "rear-wide",
            horizontalLensID: "rear-wide",
            verticalURL: URL(fileURLWithPath: "/private/var/mobile/vertical.mov"),
            horizontalURL: URL(fileURLWithPath: "/private/var/mobile/horizontal.mov")
        )

        let sanitized = try CameraPrivacySanitizer.sanitizedJSONData(manifest)
        let text = try XCTUnwrap(String(data: sanitized, encoding: .utf8))
        XCTAssertFalse(text.contains("/private/var/mobile"))
        XCTAssertFalse(text.contains("vertical.mov"))
        XCTAssertFalse(text.contains("horizontal.mov"))
        XCTAssertTrue(text.contains("\"commonEpoch\""))
    }

    func testDualAspectCaptureReadbackKeepsAppliedFormatAndFallbackReason() throws {
        let readback = DualAspectCaptureReadback(
            sourcePolicy: .independentSensors,
            verticalLensID: "front-wide",
            horizontalLensID: "rear-wide",
            requestedVerticalResolution: .uhd4K,
            requestedHorizontalResolution: .hd1080,
            appliedVerticalResolution: .hd1080,
            appliedHorizontalResolution: .hd1080,
            requestedVerticalFrameRate: 60,
            requestedHorizontalFrameRate: 30,
            appliedVerticalFrameRate: 30,
            appliedHorizontalFrameRate: 30,
            verticalFormatID: "front-format-1",
            horizontalFormatID: "rear-format-2",
            verticalMirror: true,
            horizontalMirror: false,
            verticalOrientation: .portrait,
            horizontalOrientation: .landscapeRight,
            commonEpoch: 9,
            fallbackReasons: ["front format/FPS fallback"]
        )

        let decoded = try JSONDecoder().decode(
            DualAspectCaptureReadback.self,
            from: JSONEncoder().encode(readback)
        )

        XCTAssertEqual(decoded, readback)
        XCTAssertTrue(decoded.didFallback)
        XCTAssertTrue(decoded.readbackValue.contains("fallback=true"))
    }

    func testAudioWaveformMeterMeasuresPCMAndClipping() throws {
        let meter = AudioWaveformMeter()
        let update = expectation(description: "waveform update")
        var received: AudioWaveformSnapshot?
        meter.setObserver { snapshots in
            guard let snapshot = snapshots.first else { return }
            received = snapshot
            update.fulfill()
        }
        meter.consume(
            try makePCM16SampleBuffer([0, 8_192, -16_384, 32_767]),
            routeID: "front",
            label: "Front"
        )

        wait(for: [update], timeout: 1)
        let snapshot = try XCTUnwrap(received)
        XCTAssertEqual(snapshot.routeID, "front")
        XCTAssertEqual(snapshot.samples.count, 48)
        XCTAssertGreaterThan(snapshot.rmsDecibels, -12)
        XCTAssertGreaterThan(snapshot.peakDecibels, -0.1)
        XCTAssertGreaterThan(snapshot.peakHoldDecibels, -0.1)
        XCTAssertTrue(snapshot.isClipping)
        XCTAssertEqual(snapshot.updateSequence, 1)
    }

    func testSingleCameraAudioWaveformRouteFollowsCameraPosition() {
        let front = CameraCaptureService.audioWaveformRoute(for: .front)
        XCTAssertEqual(front.id, "single.front")
        XCTAssertEqual(front.label, "Front")
        XCTAssertFalse(front.isShared)

        let back = CameraCaptureService.audioWaveformRoute(for: .back)
        XCTAssertEqual(back.id, "single.back")
        XCTAssertEqual(back.label, "Back")
        XCTAssertFalse(back.isShared)

        let shared = CameraCaptureService.audioWaveformRoute(for: .unspecified)
        XCTAssertEqual(shared.id, "single.shared")
        XCTAssertTrue(shared.isShared)
    }

    @MainActor
    func testPERF1011A1RegionalLUTAcceptancePreservesPreferencesAcrossModes() throws {
        guard !CameraCaptureController.shouldPersistCapturePreferences(
            arguments: ProcessInfo.processInfo.arguments
        ) else {
            throw XCTSkip("Run with -ShotGuideUITestNoPreferencePersistence")
        }
        // LUTNOREG1101: Cinematic has no person/background split any more; it edits the whole-frame LUT.
        let defaults = UserDefaults.standard
        let before = defaults.data(forKey: "camera.lut.regions.\(CameraMode.cinematic.rawValue)")
        let camera = CameraCaptureController()
        camera.settings.mode = .cinematic
        XCTAssertFalse(camera.supportsRegionalLUT)
        camera.setLUTEditingTarget(.person)
        camera.setEditingLUTIntensity(0.75)
        XCTAssertEqual(camera.lutEditingTarget, .all)
        XCTAssertEqual(camera.editingLUTIntensity, 0.75)
        XCTAssertEqual(camera.lutIntensity, 0.75)
        XCTAssertEqual(defaults.data(forKey: "camera.lut.regions.\(CameraMode.cinematic.rawValue)"), before)
    }

    // MICAUTO1019: Enhanced Microphone is removed, so a stored "on" never comes back.
    // The microphone choice that replaced it keeps the opt-in suppression contract.
    @MainActor
    func testEnhancedMicrophonePreferenceDefaultsOffAndRoundTrips() throws {
        let name = "MICEN913A1.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "camera.audio.enhancedMicrophoneEnabled")
        var settings = ShotGuideCaptureSettings.default
        settings.microphoneMode = .all
        CameraCaptureController.saveSettings(settings, defaults: defaults, arguments: [])
        XCTAssertEqual(CameraCaptureController.loadSettings(defaults: defaults).effectiveMicrophoneMode, .all)
        // RESUME1007: even an isolated suite must honor the opt-in suppression contract.
        var suppressed = settings
        suppressed.microphoneMode = .auto
        CameraCaptureController.saveSettings(suppressed, defaults: defaults,
            arguments: ["-ShotGuideUITestNoPreferencePersistence"])
        XCTAssertEqual(CameraCaptureController.loadSettings(defaults: defaults).effectiveMicrophoneMode, .all)
    }

    func testVideoAudioWaveformRejectsPreviousCameraRoute() {
        let front = AudioWaveformSnapshot(
            routeID: "single.front",
            label: "Front",
            samples: [],
            rmsDecibels: -60,
            peakDecibels: -60,
            peakHoldDecibels: -60,
            isClipping: false,
            isShared: false,
            presentationTime: 0,
            updateSequence: 1
        )

        XCTAssertTrue(CameraCaptureController.audioWaveformsMatchVideoCamera([front], position: .front))
        XCTAssertFalse(CameraCaptureController.audioWaveformsMatchVideoCamera([front], position: .back))

        // EXTMIC1104: an external microphone follows neither camera side.
        let external = AudioWaveformSnapshot(
            routeID: "single.aux",
            label: "Ext",
            samples: [],
            rmsDecibels: -60,
            peakDecibels: -60,
            peakHoldDecibels: -60,
            isClipping: false,
            isShared: true,
            presentationTime: 0,
            updateSequence: 1
        )
        XCTAssertTrue(CameraCaptureController.audioWaveformsMatchVideoCamera([external], position: .front))
        XCTAssertTrue(CameraCaptureController.audioWaveformsMatchVideoCamera([external], position: .back))
    }

    func testOMNRST1001EnhancedSnapshotsMustBeRetiredBeforeStandardRouteResumes() throws {
        let meter = AudioWaveformMeter()
        let sample = try makePCM16SampleBuffer([0, 4_096, -8_192, 16_384])
        var latest: [AudioWaveformSnapshot] = []
        meter.setObserver { if !$0.isEmpty { latest = $0 } }
        let enhancedGeneration = meter.currentGeneration()
        meter.consume(sample, routeID: "enhanced.omni", label: "Omni", generation: enhancedGeneration)
        let enhancedPublished = expectation(description: "enhanced sample published")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { enhancedPublished.fulfill() }
        wait(for: [enhancedPublished], timeout: 1)
        XCTAssertEqual(latest.map(\.routeID), ["enhanced.omni"])

        // Reproduce the previous OFF behavior: unchanged standard route ID
        // skipped reset even though the meter now belonged to enhanced input.
        meter.consume(sample, routeID: "single.back", label: "Back")
        let mixedPublished = expectation(description: "mixed routes published")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { mixedPublished.fulfill() }
        wait(for: [mixedPublished], timeout: 1)
        XCTAssertEqual(Set(latest.map(\.routeID)), ["enhanced.omni", "single.back"])
        XCTAssertFalse(CameraCaptureController.audioWaveformsMatchVideoCamera(latest, position: .back))

        // OFF must start a new meter generation. Late enhanced callbacks must
        // not restore the obsolete route after the standard delegate resumes.
        meter.reset()
        meter.consume(sample, routeID: "enhanced.omni", label: "Omni", generation: enhancedGeneration)
        meter.consume(sample, routeID: "single.back", label: "Back", generation: meter.currentGeneration())
        let standardPublished = expectation(description: "clean standard route published")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { standardPublished.fulfill() }
        wait(for: [standardPublished], timeout: 1)
        XCTAssertEqual(latest.map(\.routeID), ["single.back"])
        XCTAssertGreaterThan(latest[0].updateSequence, 0)
        XCTAssertTrue(CameraCaptureController.audioWaveformsMatchVideoCamera(latest, position: .back))
    }

    /// AIRLR1018A: a stereo input reports separate left/right levels; mono reports none.
    func testAIRLR1018AStereoInputReportsLeftAndRightLevels() throws {
        let meter = AudioWaveformMeter()
        let update = expectation(description: "stereo waveform update")
        var received: AudioWaveformSnapshot?
        meter.setObserver { snapshots in
            guard let snapshot = snapshots.first else { return }
            received = snapshot
            update.fulfill()
        }
        // Interleaved L,R: left carries signal, right is silent.
        var interleaved: [Int16] = []
        for frame in 0..<64 { interleaved += [Int16(frame % 2 == 0 ? 12_000 : -12_000), 0] }
        meter.consume(try makePCM16SampleBuffer(interleaved, channels: 2), routeID: "single.airpods.mic", label: "AirPods Pro")
        wait(for: [update], timeout: 1)
        let snapshot = try XCTUnwrap(received)
        XCTAssertEqual(snapshot.channelDecibels.count, 2)
        XCTAssertGreaterThan(snapshot.channelDecibels[0], -15, "left must carry the signal")
        XCTAssertLessThanOrEqual(snapshot.channelDecibels[1], -75, "right must read silence")

        let monoMeter = AudioWaveformMeter()
        let monoUpdate = expectation(description: "mono waveform update")
        var mono: AudioWaveformSnapshot?
        monoMeter.setObserver { snapshots in
            guard let snapshot = snapshots.first else { return }
            mono = snapshot
            monoUpdate.fulfill()
        }
        monoMeter.consume(try makePCM16SampleBuffer([0, 8_192, -16_384, 4_000]), routeID: "single.back", label: "Back")
        wait(for: [monoUpdate], timeout: 1)
        XCTAssertTrue(try XCTUnwrap(mono).channelDecibels.isEmpty)
    }

    /// APRPOR1018E: Portrait saves the selected sensor-menu resolution's ratio. A square size
    /// (4032×4032) must never be cropped to 4:3, and a 4:3 size must crop a square source.
    func testAPRPOR1018EPortraitTargetRatioFollowsSelectedResolution() {
        let square = CameraCaptureService.portraitTargetLongShortRatio(CapturePhotoResolution(width: 4032, height: 4032))
        let fourThree = CameraCaptureService.portraitTargetLongShortRatio(CapturePhotoResolution(width: 3024, height: 4032))
        let landscape = CameraCaptureService.portraitTargetLongShortRatio(CapturePhotoResolution(width: 5712, height: 4284))
        XCTAssertEqual(square, 1, accuracy: 0.001)
        XCTAssertEqual(fourThree, 4.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(landscape, 4.0 / 3.0, accuracy: 0.001)
        // Square size, square source: saved as is.
        XCTAssertFalse(CameraCaptureService.portraitNeedsAspectCrop(CGSize(width: 4032, height: 4032), targetRatio: square))
        // Square size, 4:3 source (e.g. 1x lens): centre-crop to a square.
        XCTAssertTrue(CameraCaptureService.portraitNeedsAspectCrop(CGSize(width: 3024, height: 4032), targetRatio: square))
        // 4:3 size, square depth source (0.5x): crop to 4:3.
        XCTAssertTrue(CameraCaptureService.portraitNeedsAspectCrop(CGSize(width: 4032, height: 4032), targetRatio: fourThree))
        // 4:3 size, 4:3 source: untouched.
        XCTAssertFalse(CameraCaptureService.portraitNeedsAspectCrop(CGSize(width: 3024, height: 4032), targetRatio: fourThree))
    }

    /// AIRMONO1018A: the movie's audio during an AirPods take carries the AirPods channel in both
    /// channels; mono and non-matching buffers are left to the caller.
    func testAIRMONO1018AAirPodsChannelIsCopiedToBothChannels() throws {
        var interleaved: [Int16] = []
        for frame in 0..<32 { interleaved += [Int16(frame * 100), Int16(-frame * 50)] } // L = iPhone, R = AirPods
        let source = try makePCM16SampleBuffer(interleaved, channels: 2)
        let duplicated = try XCTUnwrap(AudioChannelRemap.duplicating(channel: 1, in: source))
        func samples(_ buffer: CMSampleBuffer) throws -> [Int16] {
            let block = try XCTUnwrap(CMSampleBufferGetDataBuffer(buffer))
            var bytes = [UInt8](repeating: 0, count: CMBlockBufferGetDataLength(block))
            XCTAssertEqual(CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: &bytes), kCMBlockBufferNoErr)
            return bytes.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        }
        let result = try samples(duplicated)
        XCTAssertEqual(result.count, interleaved.count)
        for frame in 0..<32 {
            XCTAssertEqual(result[frame * 2], Int16(-frame * 50), "left must carry the AirPods channel")
            XCTAssertEqual(result[frame * 2 + 1], Int16(-frame * 50), "right keeps the AirPods channel")
        }
        XCTAssertEqual(CMSampleBufferGetNumSamples(duplicated), 32)
        XCTAssertEqual(CMSampleBufferGetPresentationTimeStamp(duplicated), CMSampleBufferGetPresentationTimeStamp(source))
        let mono = try makePCM16SampleBuffer([1, 2, 3, 4])
        XCTAssertNil(AudioChannelRemap.duplicating(channel: 1, in: mono))
    }

    func testAudioWaveformMeterCapsAggregatePublicationRate() throws {
        let meter = AudioWaveformMeter()
        let settled = expectation(description: "aggregate publication settled")
        var publicationCount = 0
        meter.setObserver { _ in publicationCount += 1 }
        let sampleBuffer = try makePCM16SampleBuffer([0, 4_096, -8_192, 16_384])

        for route in ["front", "back", "unused"] {
            meter.consume(sampleBuffer, routeID: route, label: route)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { settled.fulfill() }

        wait(for: [settled], timeout: 1)
        XCTAssertEqual(publicationCount, 1)
    }

    func testAudioWaveformMeterDropsPreviousGenerationAfterReset() throws {
        let meter = AudioWaveformMeter()
        let settled = expectation(description: "reset publication settled")
        var publications: [[AudioWaveformSnapshot]] = []
        meter.setObserver { publications.append($0) }
        let sampleBuffer = try makePCM16SampleBuffer([0, 4_096, -8_192, 16_384])
        let staleGeneration = meter.currentGeneration()

        meter.consume(
            sampleBuffer,
            routeID: "front",
            label: "front",
            generation: staleGeneration
        )
        meter.reset()
        meter.consume(
            sampleBuffer,
            routeID: "front",
            label: "front",
            generation: staleGeneration
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { settled.fulfill() }

        wait(for: [settled], timeout: 1)
        XCTAssertEqual(publications, [[]])
    }

    func testAudioWaveformMeterFreshnessTracksOnlyCurrentValidSamples() throws {
        let meter = AudioWaveformMeter()
        let sampleBuffer = try makePCM16SampleBuffer([0, 4_096, -8_192, 16_384])
        let generation = meter.currentGeneration()
        meter.consume(sampleBuffer, routeID: "front", label: "front", generation: generation)
        let measuredAt = ProcessInfo.processInfo.systemUptime

        XCTAssertTrue(meter.hasRecentValidSample(within: 2, now: measuredAt))
        XCTAssertFalse(meter.hasRecentValidSample(within: 0.5, now: measuredAt + 0.6))
        XCTAssertFalse(meter.hasRecentValidSample(within: 2, now: measuredAt - 0.1))

        meter.reset()
        XCTAssertFalse(meter.hasRecentValidSample(within: 2, now: measuredAt + 0.1))
        meter.consume(sampleBuffer, routeID: "front", label: "front", generation: generation)
        XCTAssertFalse(meter.hasRecentValidSample(within: 2, now: measuredAt + 0.1))
        let currentGeneration = meter.currentGeneration()
        meter.consume(sampleBuffer, routeID: "front", label: "front", generation: currentGeneration)
        XCTAssertTrue(meter.hasRecentValidSample(within: 2, now: ProcessInfo.processInfo.systemUptime))
        XCTAssertFalse(meter.hasRecentValidSample(within: .nan))
    }

    func testAudioWaveformDisplayIsRetainedOnlyAcrossAudioModeTransitions() {
        XCTAssertTrue(CameraCaptureController.shouldRetainAudioWaveforms(
            duringModeTransition: true,
            targetMode: .cinematic,
            hasDisplayedWaveforms: true
        ))
        XCTAssertFalse(CameraCaptureController.shouldRetainAudioWaveforms(
            duringModeTransition: false,
            targetMode: .cinematic,
            hasDisplayedWaveforms: true
        ))
        XCTAssertFalse(CameraCaptureController.shouldRetainAudioWaveforms(
            duringModeTransition: true,
            targetMode: .photo,
            hasDisplayedWaveforms: true
        ))
        XCTAssertFalse(CameraCaptureController.shouldRetainAudioWaveforms(
            duringModeTransition: true,
            targetMode: .timeLapse,
            hasDisplayedWaveforms: true
        ))
        XCTAssertFalse(CameraCaptureController.shouldRetainAudioWaveforms(
            duringModeTransition: true,
            targetMode: .video,
            hasDisplayedWaveforms: false
        ))
    }

    func testAudioWaveformMeterCapsRouteCardinality() throws {
        let meter = AudioWaveformMeter()
        let boundedPublication = expectation(description: "bounded route publication")
        var received: [AudioWaveformSnapshot] = []
        meter.setObserver { snapshots in
            received = snapshots
            if snapshots.count == 8 { boundedPublication.fulfill() }
        }
        let sampleBuffer = try makePCM16SampleBuffer([0, 4_096, -8_192, 16_384])

        for index in 0..<9 {
            meter.consume(sampleBuffer, routeID: "route-\(index)", label: "route-\(index)")
        }
        // The meter publishes at most every 0.1 s, so the second pass must land after that.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            meter.consume(sampleBuffer, routeID: "route-0", label: "route-0")
        }

        wait(for: [boundedPublication], timeout: 1)
        XCTAssertEqual(received.count, 8)
        XCTAssertFalse(received.contains { $0.routeID == "route-8" })
    }

    func testAudioWaveformMeterRejectsOversizedSampleBuffer() throws {
        let meter = AudioWaveformMeter()
        let publication = expectation(description: "oversized sample ignored")
        publication.isInverted = true
        meter.setObserver { _ in publication.fulfill() }

        meter.consume(
            try makePCM16SampleBuffer([Int16](repeating: 1, count: 524_289)),
            routeID: "front",
            label: "front"
        )

        wait(for: [publication], timeout: 0.1)
    }

    func testWhiteBalanceDiagnosticsPreserveInvalidGainsWithoutConversion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let diagnostics = CameraDiagnostics(baseDirectoryURL: root)
        for value: Float in [0, -1, .nan, .infinity, 9] {
            let fields = CameraDiagnostics.whiteBalanceDiagnosticFields(
                .init(redGain: value, greenGain: 1, blueGain: 1), maximumGain: 8)
            XCTAssertEqual(fields["sensor_wb_gains_valid"], "false")
            XCTAssertEqual(fields["sensor_wb_kelvin"], "not_computed")
            XCTAssertEqual(fields["sensor_wb_gains_rgb"], "\(value),1.0,1.0")
            diagnostics.record("invalid_wb_test", fields: fields)
        }
        let valid = CameraDiagnostics.whiteBalanceDiagnosticFields(
            .init(redGain: 1, greenGain: 2, blueGain: 8), maximumGain: 8)
        XCTAssertEqual(valid["sensor_wb_gains_valid"], "true")
        XCTAssertEqual(valid["sensor_wb_tint"], "not_computed")
        let unavailable = CameraDiagnostics.whiteBalanceDiagnosticFields(
            .init(redGain: 1, greenGain: 1, blueGain: 1), maximumGain: 0)
        XCTAssertEqual(unavailable["sensor_wb_gains_valid"], "false")
        let data = try String(contentsOf: diagnostics.makePackage(), encoding: .utf8)
        let entries = try data.split(separator: "\n").map {
            try JSONDecoder().decode(CameraDiagnosticEntry.self, from: Data($0.utf8))
        }
        XCTAssertEqual(entries.filter { $0.event == "invalid_wb_test" }.count, 5)
    }

    func testDetailedDiagnosticsSamplingAndColorAttachments() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let diagnostics = CameraDiagnostics(baseDirectoryURL: root)
        XCTAssertTrue(diagnostics.shouldSample("motion", interval: 0.1, now: 1))
        XCTAssertFalse(diagnostics.shouldSample("motion", interval: 0.1, now: 1.05))
        XCTAssertTrue(diagnostics.shouldSample("motion", interval: 0.1, now: 1.11))
        XCTAssertTrue(diagnostics.shouldSample("color", interval: 1, now: 1.05))
        XCTAssertFalse(diagnostics.shouldSample("invalid", interval: 0, now: 1))
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32BGRA, nil, &buffer), kCVReturnSuccess)
        let image = try XCTUnwrap(buffer)
        CVBufferSetAttachment(image, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        let fields = CameraDiagnostics.frameColorFields(image)
        XCTAssertEqual(fields["frame_width"], "16")
        XCTAssertEqual(fields["frame_primaries"], kCVImageBufferColorPrimaries_ITU_R_709_2 as String)
        XCTAssertEqual(fields["frame_transfer"], "absent")
        diagnostics.record("color_trace_test", fields: fields)
        let package = try diagnostics.makePackage()
        let entries = try String(contentsOf: package, encoding: .utf8).split(separator: "\n").map {
            try JSONDecoder().decode(CameraDiagnosticEntry.self, from: Data($0.utf8))
        }
        let entry = try XCTUnwrap(entries.first { $0.event == "color_trace_test" })
        XCTAssertEqual(entry.fields["diagnostic_schema"], "2")
        XCTAssertNotNil(Double(entry.fields["log_host_seconds"] ?? ""))
        XCTAssertEqual(entry.fields["frame_primaries"], fields["frame_primaries"])
    }

    func testCameraDiagnosticsWritesJSONLAndBuildsExportPackage() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideDiagnosticsTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let diagnostics = CameraDiagnostics(
            baseDirectoryURL: root,
            sessionIdentifier: "TEST-SESSION"
        )
        diagnostics.record("multicam_test_event", fields: ["front_type": "ultra_wide"])
        diagnostics.record(
            error: NSError(
                domain: AVFoundationErrorDomain,
                code: AVError.mediaServicesWereReset.rawValue
            ),
            event: "media_services_reset"
        )
        let legacyEntry = CameraDiagnosticEntry(
            timestamp: "1970-01-01T00:00:00Z",
            sessionID: "LEGACY",
            sequence: 999,
            event: "legacy_event",
            fields: [
                "manifest": "/private/var/mobile/legacy.json",
                "device": "com.apple.avfoundation.avcapturedevice.built-in_video:7"
            ]
        )
        var legacyLine = try JSONEncoder().encode(legacyEntry)
        legacyLine.append(0x0A)
        diagnostics.flush()
        let legacyHandle = try FileHandle(forWritingTo: diagnostics.logURL)
        try legacyHandle.seekToEnd()
        try legacyHandle.write(contentsOf: legacyLine)
        try legacyHandle.close()
        let packageURL = try diagnostics.makePackage(now: Date(timeIntervalSince1970: 0))
        let lines = try String(contentsOf: packageURL, encoding: .utf8)
            .split(separator: "\n")
        let entries = try lines.map {
            try JSONDecoder().decode(CameraDiagnosticEntry.self, from: Data($0.utf8))
        }
        XCTAssertTrue(entries.contains { entry in
            entry.event == "multicam_test_event"
                && entry.sessionID == "TEST-SESSION"
                && entry.fields["front_type"] == "ultra_wide"
                && entry.fields["app_version"] != nil
                && entry.fields["build_number"] != nil
        })
        XCTAssertTrue(entries.contains { entry in
            entry.event == "media_services_reset"
                && entry.fields["error_domain"] == AVFoundationErrorDomain
                && entry.fields["error_code"] == String(AVError.mediaServicesWereReset.rawValue)
        })
        let exportedLegacy = try XCTUnwrap(entries.first(where: { $0.event == "legacy_event" }))
        XCTAssertEqual(exportedLegacy.fields["manifest"], CameraPrivacySanitizer.redacted)
        XCTAssertFalse(exportedLegacy.fields["device", default: ""].contains("avcapturedevice"))
    }

    func testCameraDiagnosticsClampsReliabilitySoakDuration() {
        XCTAssertEqual(
            CameraDiagnostics.reliabilitySoakDurationSeconds(arguments: []),
            10 * 60
        )
        XCTAssertEqual(
            CameraDiagnostics.reliabilitySoakDurationSeconds(
                arguments: ["app", "-ShotGuideUITestSoakDuration", "600"]
            ),
            600
        )
        XCTAssertEqual(
            CameraDiagnostics.reliabilitySoakDurationSeconds(
                arguments: ["app", "-ShotGuideUITestSoakDuration", "1"]
            ),
            60
        )
        XCTAssertEqual(
            CameraDiagnostics.reliabilitySoakDurationSeconds(
                arguments: ["app", "-ShotGuideUITestSoakDuration", "99999"]
            ),
            120 * 60
        )
    }

    func testCameraDiagnosticsRejectsPrematureReliabilitySoakPass() {
        let completion = CameraDiagnostics.validatedReliabilitySoakCompletion(
            reason: "recording_stopped",
            result: "pass",
            expectedDurationSeconds: 600,
            recordingElapsedSeconds: 254.8
        )

        XCTAssertEqual(completion.reason, "recording_stopped_before_expected_duration")
        XCTAssertEqual(completion.result, "fail")
    }

    func testCameraDiagnosticsRejectsReliabilitySoakPassWithoutElapsedTime() {
        let completion = CameraDiagnostics.validatedReliabilitySoakCompletion(
            reason: "recording_stopped",
            result: "pass",
            expectedDurationSeconds: 600,
            recordingElapsedSeconds: nil
        )

        XCTAssertEqual(completion.reason, "recording_elapsed_seconds_missing")
        XCTAssertEqual(completion.result, "fail")
    }

    func testCameraDiagnosticsAcceptsReliabilitySoakWithinTimerTolerance() {
        let completion = CameraDiagnostics.validatedReliabilitySoakCompletion(
            reason: "recording_stopped",
            result: "pass",
            expectedDurationSeconds: 600,
            recordingElapsedSeconds: 598.0
        )

        XCTAssertEqual(completion.reason, "recording_stopped")
        XCTAssertEqual(completion.result, "pass")
    }

    func testReliabilitySoakProfilesApplyIndependentDualSettings() {
        for profile in CameraReliabilitySoakProfile.allCases {
            var settings = ShotGuideCaptureSettings.default
            profile.apply(to: &settings)

            XCTAssertEqual(settings.dualFrontVideoResolution, profile.resolution)
            XCTAssertEqual(settings.dualFrontFrameRate, profile.frameRate)
            XCTAssertEqual(settings.dualBackVideoResolution, profile.resolution)
            XCTAssertEqual(settings.dualBackFrameRate, profile.frameRate)
            XCTAssertEqual(settings.videoPerformancePolicy, .resolutionAndFrameRatePriority)
            XCTAssertEqual(settings.dualEncoderTopology, .automatic)
            XCTAssertFalse(settings.hdrEnabled)
        }
        XCTAssertEqual(
            CameraReliabilitySoakProfile.requested(arguments: [
                "app", "-ShotGuideUITestSoak", "-ShotGuideUITestSoakProfile", "4k30"
            ]),
            .uhd4K30
        )
        XCTAssertNil(CameraReliabilitySoakProfile.requested(arguments: [
            "app", "-ShotGuideUITestSoak", "-ShotGuideUITestSoakProfile", "invalid"
        ]))
    }

    func testCameraDiagnosticsRedactsPathsFilenamesAndCaptureDeviceIdentifiers() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideDiagnosticsPrivacy-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let diagnostics = CameraDiagnostics(
            baseDirectoryURL: root,
            sessionIdentifier: "PRIVACY-TEST"
        )
        diagnostics.record("privacy_test", fields: [
            "manifest": "/private/var/mobile/Containers/Data/result.json",
            "device_id": "com.apple.avfoundation.avcapturedevice.built-in_video:5",
            "asset_identifier": "private-photos-asset/L0/001",
            "error": "failed at /Users/test/Capture.mov on com.apple.avfoundation.avcapturedevice.built-in_video:1",
            "role": "backWide",
            // ACTMODE1024: the stabilization route must survive the sanitizer.
            // It used to be logged as `path`, which is redacted wholesale.
            "output": "videoDataOutput",
            "path": "videoDataOutput"
        ])

        diagnostics.flush()
        let entries = try String(contentsOf: diagnostics.logURL, encoding: .utf8)
            .split(separator: "\n")
            .map { try JSONDecoder().decode(CameraDiagnosticEntry.self, from: Data($0.utf8)) }
        let entry = try XCTUnwrap(entries.last(where: { $0.event == "privacy_test" }))
        XCTAssertEqual(entry.fields["manifest"], CameraPrivacySanitizer.redacted)
        XCTAssertEqual(entry.fields["device_id"], CameraPrivacySanitizer.redacted)
        XCTAssertEqual(entry.fields["asset_identifier"], CameraPrivacySanitizer.redacted)
        // Also protects older unsanitized log rows when an export is assembled.
        let legacy = try JSONEncoder().encode(CameraDiagnosticEntry(
            timestamp: entry.timestamp, sessionID: entry.sessionID, sequence: entry.sequence,
            event: "legacy_asset", fields: ["asset_identifier": "private-photos-asset/L0/001"]
        ))
        let exported = CameraPrivacySanitizer.sanitizedDiagnosticLogData(legacy)
        XCTAssertFalse(String(decoding: exported, as: UTF8.self).contains("private-photos-asset"))
        XCTAssertEqual(entry.fields["role"], "backWide")
        XCTAssertEqual(entry.fields["output"], "videoDataOutput")
        XCTAssertEqual(entry.fields["path"], CameraPrivacySanitizer.redacted)
        XCTAssertFalse(entry.fields["error", default: ""].contains("/Users/"))
        XCTAssertFalse(entry.fields["error", default: ""].contains("avcapturedevice"))

        let sanitizedManifest = try CameraPrivacySanitizer.sanitizedJSONData([
            "deviceIDs": ["opaque-wide-id", "opaque-front-id"],
            "urls": ["memory://take/front", "/tmp/rear.heic"],
            "roles": ["backWide", "front"]
        ])
        let manifestText = try XCTUnwrap(String(data: sanitizedManifest, encoding: .utf8))
        XCTAssertFalse(manifestText.contains("opaque-wide-id"))
        XCTAssertFalse(manifestText.contains("memory://"))
        XCTAssertFalse(manifestText.contains("/tmp/"))
        XCTAssertTrue(manifestText.contains("backWide"))
    }

    func testCaptureLocationSnapshotAcceptsOnlyFreshAccurateFullAccuracyLocations() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let location = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 37.5665, longitude: 126.9780),
            altitude: 35,
            horizontalAccuracy: 5,
            verticalAccuracy: 4,
            timestamp: now.addingTimeInterval(-2)
        )
        let snapshot = try XCTUnwrap(CaptureLocationSnapshot.validated(
            from: location,
            now: now,
            hasFullAccuracy: true
        ))
        XCTAssertEqual(snapshot.latitude, 37.5665, accuracy: 0.000_001)
        XCTAssertEqual(snapshot.longitude, 126.9780, accuracy: 0.000_001)
        XCTAssertEqual(snapshot.altitude, 35)
        XCTAssertEqual(snapshot.iso6709, "+37.5665+126.9780+35.0/")
        XCTAssertNil(CaptureLocationSnapshot.validated(
            from: location,
            now: now,
            hasFullAccuracy: false
        ))
        XCTAssertNil(CaptureLocationSnapshot.validated(
            from: CLLocation(
                coordinate: location.coordinate,
                altitude: 0,
                horizontalAccuracy: 150,
                verticalAccuracy: -1,
                timestamp: now
            ),
            now: now,
            hasFullAccuracy: true
        ))
        XCTAssertNil(CaptureLocationSnapshot.validated(
            from: CLLocation(
                coordinate: location.coordinate,
                altitude: 0,
                horizontalAccuracy: 5,
                verticalAccuracy: -1,
                timestamp: now.addingTimeInterval(-31)
            ),
            now: now,
            hasFullAccuracy: true
        ))
    }

    /// COLORREF1118: the colour reference rides in the QuickTime metadata and in photo XMP; a regional
    /// look drops it, and a snapshot without one writes nothing.
    func testCaptureMetadataSnapshotCarriesTheColorReference() throws {
        let reference = CameraColorReference(
            matrix: [1, 0, 0, 0, 1, 0, 0, 0, 1], chartID: "cc24", deviceModel: "iPhone17,1", cameraID: "back",
            createdAt: Date(timeIntervalSince1970: 1_800_000_000), appliedToPixels: false)
        let plain = CaptureMetadataSnapshot.current(location: nil)
        XCTAssertNil(plain.colorReference)
        XCTAssertFalse(plain.quickTimeMetadataItems.contains { $0.identifier == CameraColorReference.quickTimeIdentifier })
        let snapshot = CaptureMetadataSnapshot.current(location: nil, colorReference: reference)
        XCTAssertEqual(CameraColorReference.reference(in: snapshot.quickTimeMetadataItems), reference)
        XCTAssertEqual(snapshot.addingMediaFields(["a": "b"]).colorReference, reference)
        let regional = snapshot.gradedOutput(fields: ["lutIdentifier": "x", "lutIntensity": "1", "lutScope": "regional"])
        XCTAssertNil(regional.colorReference)
        XCTAssertEqual(snapshot.gradedOutput(fields: ["lutIdentifier": "identity", "lutIntensity": "0"]).colorReference, reference)
    }

    // MARK: COLORREF1118 render-time reference

    private func colorReferenceFixture(applied: Bool, chart: String = "cc24") -> CameraColorReference {
        CameraColorReference(
            matrix: [1.05, -0.02, -0.03, 0.01, 0.98, 0.01, -0.01, 0.02, 0.99], chartID: chart,
            deviceModel: "iPhone17,1", cameraID: "WideAngleCamera-back",
            createdAt: Date(timeIntervalSince1970: 1_800_000_000), appliedToPixels: applied)
    }

    private func colorReferenceHEIC(_ reference: CameraColorReference?) throws -> Data {
        let image = CIImage(color: CIColor(red: 0.5, green: 0.4, blue: 0.3)).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 48))
        let data = try XCTUnwrap(CIContext().heifRepresentation(
            of: image, format: .RGBA8, colorSpace: try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))))
        return try reference.map { try XCTUnwrap($0.embedding(inImageData: data)) } ?? data
    }

    private func swapCube() throws -> CubeLUT {
        let rows = (0..<8).map { i in "\(Double(i >> 2 & 1)) \(Double(i >> 1 & 1)) \(Double(i & 1))" }
        return try CubeLUTParser().parse("LUT_3D_SIZE 2\n" + rows.joined(separator: "\n"),
                                         identifier: "swap", name: "Swap", source: .builtIn)
    }

    /// The look render corrects through the global hook and marks the file applied; the save path
    /// (`saveProcessedPhoto` and the deferred queue both use `embeddingProcessedImageMetadata`) must keep
    /// that, not write the capture's unapplied reference over it, or BOKKI Filter corrects twice.
    func testProcessedPhotoKeepsTheRendersAppliedReference() throws {
        _ = CameraCalibrationStore.shared
        defer { CameraCalibrationStore.installInputCorrection() }
        let captured = colorReferenceFixture(applied: false)
        let hook = colorReferenceFixture(applied: false, chart: "hook")
        CameraLUTInputCorrection.install({ image, _ in image }, reference: { _ in hook })
        let rendered = try CameraEncodedImageProcessor().process(
            originalData: try colorReferenceHEIC(captured), lut: try swapCube(), intensity: 1, outputFormat: .heif).data
        XCTAssertEqual(CameraColorReference.reference(inImageData: rendered)?.appliedToPixels, true)

        // The calibration changes (or the job resumes in a later session) before the file is saved.
        CameraLUTInputCorrection.install(nil)
        let snapshot = CaptureMetadataSnapshot.current(location: nil, colorReference: captured)
        let fields = ["lutIdentifier": "swap", "lutIntensity": "1", "lutScope": "full_frame"]
        let saved = try XCTUnwrap(snapshot.embeddingProcessedImageMetadata(in: rendered, fields: fields, codec: .heif))
        var expected = hook
        expected.appliedToPixels = true
        XCTAssertEqual(CameraColorReference.reference(inImageData: saved), expected)

        // A regional look writes none, even over a file that carried one.
        let regional = try XCTUnwrap(snapshot.embeddingProcessedImageMetadata(
            in: rendered, fields: fields.merging(["lutScope": "regions"]) { _, new in new }, codec: .heif))
        XCTAssertNil(CameraColorReference.reference(inImageData: regional))
        // An original keeps the capture's unapplied one.
        let original = try XCTUnwrap(snapshot.embeddingImageMetadata(in: try colorReferenceHEIC(nil), codec: .heif))
        XCTAssertEqual(CameraColorReference.reference(inImageData: original), captured)
    }

    /// With a calibration active (through the hook the store installs), a full-frame look marks the reference
    /// applied; intensity 0, identity and a regional look do not.
    func testGradedOutputWithAnActiveCalibration() {
        _ = CameraCalibrationStore.shared
        defer { CameraCalibrationStore.installInputCorrection() }
        let active = colorReferenceFixture(applied: false, chart: "active")
        CameraLUTInputCorrection.install({ image, _ in image }, reference: { $0 == "shotguide-seoul" ? active : nil })
        XCTAssertEqual(CaptureMetadataSnapshot.colorReference(forLUTID: "shotguide-seoul"), active)
        let snapshot = CaptureMetadataSnapshot.current(location: nil, colorReference: active)
        var applied = active
        applied.appliedToPixels = true
        XCTAssertEqual(snapshot.gradedOutput(lutID: "shotguide-seoul", intensity: 0.8).colorReference, applied)
        XCTAssertEqual(snapshot.gradedOutput(fields: ["lutIdentifier": "shotguide-seoul", "lutIntensity": "1"])
            .colorReference, applied)
        XCTAssertEqual(snapshot.gradedOutput(lutID: "shotguide-seoul", intensity: 0).colorReference, active)
        XCTAssertEqual(snapshot.gradedOutput(lutID: "identity", intensity: 1).colorReference, active)
        XCTAssertEqual(snapshot.gradedOutput(lutID: "shotguide-other", intensity: 1).colorReference, active)
        XCTAssertNil(snapshot.gradedOutput(lutID: "shotguide-seoul", intensity: 1, fullFrame: false).colorReference)
    }

    /// COLORREF1118: a lens other than the one the calibration was made on gets no reference.
    func testMultiPhotoLensReferenceBelongsToTheActiveCameraOnly() {
        let wide = colorReferenceFixture(applied: false)
        XCTAssertTrue(DeferredPhotoProcessing.colorReference(wide, belongsTo: .backWide))
        XCTAssertFalse(DeferredPhotoProcessing.colorReference(wide, belongsTo: .backUltraWide))
        XCTAssertFalse(DeferredPhotoProcessing.colorReference(wide, belongsTo: .backTelephoto))
        XCTAssertTrue(DeferredPhotoProcessing.colorReference(nil, belongsTo: .backTelephoto))
    }

    /// PHOTOLOSS1118: the frames of one graded burst get their own capture times and Photos names, so
    /// the duplicate lookup (name, ±2 s) can never take frame 1 for frame 2.
    func testBurstFramesGetDistinctTimesAndLibraryNames() {
        let base = CaptureMetadataSnapshot.current(capturedAt: Date(timeIntervalSince1970: 1_800_000_000.25), location: nil)
        let frameTimes = Array(repeating: base.capturedAt, count: 5)
        let snapshots = CaptureMetadataSnapshot.burstFrameSnapshots(base, frameTimes: frameTimes)
        XCTAssertEqual(Set(snapshots.map(\.capturedAt)).count, 5)
        XCTAssertEqual(snapshots.map(\.capturedAt), snapshots.map(\.capturedAt).sorted())
        let jobs = snapshots.map { snapshot in
            DeferredPhotoJobManifest(kind: .singlePhoto, takeID: UUID().uuidString, lutIdentifier: "shotguide-seoul",
                             metadataSnapshot: snapshot, originalFiles: ["original": "originals/a.heic"],
                             lutFile: nil, saveToPhotos: true, createdAt: snapshot.capturedAt)
        }
        let names = jobs.map {
            DeferredPhotoProcessing.libraryFilename(diskName: "ShotGuide-x-processed.heic", job: $0,
                                                    key: "derivative:processed", original: false)
        }
        XCTAssertEqual(Set(names).count, names.count)
        XCTAssertEqual(Set(names.map { $0.split(separator: "_").prefix(3).joined(separator: "_") }).count,
                       names.count, "the time part alone also differs per frame")
        // Even with one shared time, two jobs never share a name; the old name stays readable for readback.
        let shared = [UUID().uuidString, UUID().uuidString].map {
            DeferredPhotoJobManifest(kind: .singlePhoto, takeID: $0, lutIdentifier: "shotguide-seoul",
                             metadataSnapshot: base, originalFiles: ["original": "originals/a.heic"],
                             lutFile: nil, saveToPhotos: true, createdAt: base.capturedAt)
        }
        let sharedNames = shared.map {
            DeferredPhotoProcessing.libraryFilename(diskName: "a.heic", job: $0, key: "original", original: true)
        }
        XCTAssertNotEqual(sharedNames[0], sharedNames[1])
        XCTAssertEqual(
            DeferredPhotoProcessing.libraryFilename(diskName: "a.heic", job: shared[0], key: "original", original: true, legacy: true),
            DeferredPhotoProcessing.libraryFilename(diskName: "a.heic", job: shared[1], key: "original", original: true, legacy: true))
        XCTAssertEqual(DeferredPhotoProcessing.libraryTag(takeID: "abc"), DeferredPhotoProcessing.libraryTag(takeID: "abc"))
        // Plain burst (pending importer): 8 characters of the job's ID.
        XCTAssertTrue(PendingLibraryName.make(base, kind: "Photo", ext: "heic", unique: "0123abcd-ffff")
            .hasSuffix("_0123abcd.heic"))
    }

    func testCaptureMetadataSnapshotBuildsPublicQuickTimeMetadataWithoutUniqueDeviceID() {
        XCTAssertTrue(ShotGuideCaptureSettings.default.locationTaggingEnabled)
        let snapshot = CaptureMetadataSnapshot(
            capturedAt: Date(timeIntervalSince1970: 1_800_000_000),
            location: nil,
            manufacturer: "Apple",
            hardwareModel: "iPhone17,1",
            operatingSystem: "iOS 26.0",
            appVersion: "1.0.0",
            buildNumber: "28",
            mediaFields: [
                "cameraModelID": "iPhone Camera",
                "mode": "video"
            ]
        )
        let identifiers = Set(snapshot.quickTimeMetadataItems.compactMap(\.identifier))
        XCTAssertTrue(identifiers.contains(.quickTimeMetadataCreationDate))
        XCTAssertTrue(identifiers.contains(.commonIdentifierMake))
        XCTAssertTrue(identifiers.contains(.commonIdentifierModel))
        XCTAssertTrue(identifiers.contains(.commonIdentifierSoftware))
        XCTAssertFalse(identifiers.contains(.quickTimeMetadataLocationISO6709))
        XCTAssertFalse(snapshot.hardwareModel.contains("avcapturedevice"))
        XCTAssertFalse(snapshot.mediaFields.keys.contains("deviceID"))
        XCTAssertFalse(snapshot.mediaFields.values.joined().contains("avcapturedevice"))
    }

    private func savedComment(_ data: Data) throws -> String {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let exif = try XCTUnwrap(props[kCGImagePropertyExifDictionary] as? [CFString: Any])
        return try XCTUnwrap(exif[kCGImagePropertyExifUserComment] as? String)
    }

    func testNaturalRecipeSurvivesStampAndDeferredLook() throws {
        let recipe = NaturalRAWDeveloper.handoverRecipe(
            readback: ["naturalExposureOffset": "0.25"], usedMetalZero: false,
            properties: [kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifDateTimeOriginal as String: "2026:12:15 12:34:56",
                kCGImagePropertyExifSubsecTimeOriginal as String: "007"]])
        let metadata = ["naturalDeveloped": "true",
                        "naturalRecipeComment": try XCTUnwrap(RawDevelopHandover.comment(for: recipe))]
        let snapshot = CaptureMetadataSnapshot.current(location: nil, mediaFields: ["sensorISO": "160"])
            .carryingNaturalRecipe(from: metadata)
        let heic = try XCTUnwrap(snapshot.embeddingImageMetadata(in: colorReferenceHEIC(nil), codec: .heif))
        let stamped = try XCTUnwrap(CameraFilmStampEncoder.stamped(heic, fields: [
            CameraFilmStampEncoder.dateKey: "1793000000"]))
        let comment = try savedComment(stamped)
        XCTAssertEqual(RawDevelopHandover.recipe(fromComment: comment), recipe)
        XCTAssertEqual(CameraLUTSensorContext(userComment: comment)?.iso, 160)
        let id = "shotguide-golden_years_film"
        let fields = CaptureMetadataSnapshot.lookRecipeFields(identifier: id, intensity: 0.8, applied: true)
        let rendered = try CameraEncodedImageProcessor().process(
            originalData: stamped, lut: try swapCube(), intensity: 0.8, outputFormat: .heif).data
        let saved = try XCTUnwrap(snapshot.embeddingProcessedImageMetadata(in: rendered, fields: fields, codec: .heif))
        let restored = try XCTUnwrap(RawDevelopHandover.recipe(fromComment: savedComment(saved)))
        XCTAssertEqual(restored.captureKey, "20261215123456.007")
        XCTAssertEqual(restored.exposureEV, 0.25)
        XCTAssertEqual(restored.lutIdentifier, id)
        XCTAssertEqual(restored.lutIntensity, 0.8)
        XCTAssertNil(RawDevelopHandover.original(for: restored, among: [(1, restored.captureKey), (2, restored.captureKey)]))
    }

    func testNaturalRecipeDoesNotInventALook() throws {
        let recipe = NaturalRAWDeveloper.handoverRecipe(readback: [:], usedMetalZero: true, properties: [:])
        let metadata = ["naturalDeveloped": "true",
                        "naturalRecipeComment": try XCTUnwrap(RawDevelopHandover.comment(for: recipe))]
        let snapshot = CaptureMetadataSnapshot.current(location: nil).carryingNaturalRecipe(from: metadata)
        let jpeg = try makeJPEGFixture()
        for change in [["lutScope": "regions"], ["lutApplied": "0"], ["lutIntensity": "nan"],
                       ["lutRecipeVersion": "2"], ["lutIdentifier": "identity"]] {
            var fields = CaptureMetadataSnapshot.lookRecipeFields(
                identifier: "shotguide-golden_years_film", intensity: 0.8, applied: true)
            fields.merge(change) { _, new in new }
            let saved = try XCTUnwrap(snapshot.embeddingProcessedImageMetadata(in: jpeg, fields: fields, codec: .jpeg))
            XCTAssertEqual(RawDevelopHandover.recipe(fromComment: try savedComment(saved)), recipe)
        }
    }

    func testLookRecipeRejectsAmbiguousInputs() {
        for intensity in [Double.nan, .infinity, -1, 0, 1.01] {
            XCTAssertTrue(CaptureMetadataSnapshot.lookRecipeFields(
                identifier: "shotguide-golden_years_film", intensity: intensity, applied: false).isEmpty)
        }
        for id in ["identity", "shotguide-invalid", "imported"] {
            XCTAssertTrue(CaptureMetadataSnapshot.lookRecipeFields(
                identifier: id, intensity: 1, applied: true).isEmpty)
        }
    }

    func testLookRecipeOriginalAndRenderedAreDistinct() throws {
        let id = "shotguide-golden_years_film"
        let snapshot = CaptureMetadataSnapshot.current(location: nil, mediaFields: ["sensorISO": "100"])
        let jpeg = try XCTUnwrap(snapshot.embeddingImageMetadata(in: makeJPEGFixture(), codec: .jpeg))
        let original = CaptureMetadataSnapshot.taggingLookOriginal(jpeg, identifier: id, intensity: 0.8)
        let comment = try savedComment(original)
        for field in ["sensorISO=100", "lutRecipeVersion=1", "lutApplied=0",
                      "lutIntensity=0.8", "lutIdentifier=" + id, "lutScope=full_frame"] {
            XCTAssertTrue(comment.split(separator: ";").contains(Substring(field)), field)
        }
        XCTAssertEqual(CaptureMetadataSnapshot.taggingLookOriginal(original, identifier: id, intensity: 1), original)
        let rendered = snapshot.addingMediaFields(CaptureMetadataSnapshot.lookRecipeFields(
            identifier: id, intensity: 0.8, applied: true))
        let item = try XCTUnwrap(rendered.quickTimeMetadataItems.first {
            $0.identifier?.rawValue == "mdta/com.taption.shotguide.capture"
        })
        let json = try XCTUnwrap(item.value as? String)
        let fields = try JSONDecoder().decode([String: String].self, from: Data(json.utf8))
        XCTAssertEqual(fields["lutApplied"], "1")
        XCTAssertEqual(fields["lutIdentifier"], id)
        XCTAssertNil(rendered.colorReference)
    }

    func testCaptureMetadataEmbedsExifTIFFAndGPSInJPEGButDoesNotRewriteRAW() throws {
        let capturedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let location = CaptureLocationSnapshot(
            latitude: 37.5665,
            longitude: 126.9780,
            altitude: 35,
            horizontalAccuracy: 5,
            verticalAccuracy: 4,
            timestamp: capturedAt
        )
        let snapshot = CaptureMetadataSnapshot(
            capturedAt: capturedAt,
            location: location,
            manufacturer: "Apple",
            hardwareModel: "iPhone17,1",
            operatingSystem: "iOS 26.0",
            appVersion: "1.0.0",
            buildNumber: "28",
            mediaFields: ["mode": "photo"]
        )
        let jpeg = try makeJPEGFixture()
        let embedded = try XCTUnwrap(snapshot.embeddingImageMetadata(in: jpeg, codec: .jpeg))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(embedded as CFData, nil))
        let properties = try XCTUnwrap(
            CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        )
        let tiff = try XCTUnwrap(properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])
        let exif = try XCTUnwrap(properties[kCGImagePropertyExifDictionary] as? [CFString: Any])
        let gps = try XCTUnwrap(properties[kCGImagePropertyGPSDictionary] as? [CFString: Any])
        XCTAssertEqual(tiff[kCGImagePropertyTIFFMake] as? String, "Apple")
        XCTAssertEqual(tiff[kCGImagePropertyTIFFModel] as? String, "iPhone17,1")
        XCTAssertNotNil(exif[kCGImagePropertyExifDateTimeOriginal])
        XCTAssertEqual(
            try XCTUnwrap(gps[kCGImagePropertyGPSLatitude] as? Double),
            37.5665,
            accuracy: 0.000_001
        )
        XCTAssertEqual(
            try XCTUnwrap(gps[kCGImagePropertyGPSLongitude] as? Double),
            126.9780,
            accuracy: 0.000_001
        )
        XCTAssertNil(snapshot.embeddingImageMetadata(in: jpeg, codec: .raw))
    }

    func testDualCaptureAutomaticQualityPrefersHighestResolutionAtRequestedFPS() {
        let options = [
            MultiCameraVideoOption(resolution: .hd1080, frameRate: 60, width: 1_920, height: 1_080),
            MultiCameraVideoOption(resolution: .uhd4K, frameRate: 30, width: 3_840, height: 2_160),
            MultiCameraVideoOption(resolution: .hd1080, frameRate: 30, width: 1_920, height: 1_080)
        ]
        let requested = MultiCameraCaptureConfiguration(
            resolution: .automatic,
            frameRate: 30,
            codec: .hevc
        )

        XCTAssertEqual(
            MultiCameraVideoFormatPolicy.rankedFallbacks(for: requested, options: options).first,
            options[1]
        )
    }

    func testDualCaptureExplicitQualityNeverExceedsRequestedLimits() {
        let options = [
            MultiCameraVideoOption(resolution: .hd720, frameRate: 60, width: 1_280, height: 720),
            MultiCameraVideoOption(resolution: .hd1080, frameRate: 30, width: 1_920, height: 1_080),
            MultiCameraVideoOption(resolution: .uhd4K, frameRate: 30, width: 3_840, height: 2_160)
        ]
        let requested = MultiCameraCaptureConfiguration(
            resolution: .hd1080,
            frameRate: 30,
            codec: .h264
        )
        let ranked = MultiCameraVideoFormatPolicy.rankedFallbacks(for: requested, options: options)

        XCTAssertEqual(ranked.first, options[1])
        XCTAssertFalse(ranked.contains(options[0]))
        XCTAssertFalse(ranked.contains(options[2]))
    }

    func testDualCaptureAppliedConfigurationPreservesRequestedAndAppliedFormats() {
        let requested = DualCaptureVideoConfiguration(
            resolution: .automatic,
            frameRate: 60,
            frontResolution: .uhd4K,
            frontFrameRate: 60,
            backResolution: .hd1080,
            backFrameRate: 30,
            codec: .hevc
        )
        let applied = DualCaptureVideoConfiguration(
            resolution: .hd1080,
            frameRate: 30,
            frontResolution: .hd1080,
            frontFrameRate: 30,
            backResolution: .hd1080,
            backFrameRate: 30,
            codec: .hevc
        )
        let readback = DualCaptureAppliedVideoConfiguration(
            requested: requested,
            applied: applied,
            frontWidth: 1_920,
            frontHeight: 1_080,
            backWidth: 1_920,
            backHeight: 1_080,
            didFallback: true,
            fallbackReasons: ["front_resolution_fallback", "front_frame_rate_fallback"]
        )

        XCTAssertEqual(readback.requested, requested)
        XCTAssertEqual(readback.applied, applied)
        XCTAssertEqual(readback.requested.resolution(for: .front), .uhd4K)
        XCTAssertEqual(readback.applied.resolution(for: .front), .hd1080)
        XCTAssertEqual(readback.requested.frameRate(for: .front), 60)
        XCTAssertEqual(readback.applied.frameRate(for: .front), 30)
        XCTAssertTrue(readback.hasRequestedFormatMismatch)
    }

    func testMCFIX913B1FormatRetryIgnoresEncodingOnlyFallback() {
        let requested = DualCaptureVideoConfiguration(resolution: .uhd4K, frameRate: 30, codec: .hevc)
        let applied = DualCaptureVideoConfiguration(
            resolution: .uhd4K, frameRate: 30, codec: .hevc, encodingQuality: .economy
        )
        let qualityOnly = DualCaptureAppliedVideoConfiguration(
            requested: requested, applied: applied,
            frontWidth: 3840, frontHeight: 2160, backWidth: 3840, backHeight: 2160,
            didFallback: true, fallbackReasons: ["resource_thermal_fair"]
        )
        XCTAssertFalse(qualityOnly.hasRequestedFormatMismatch)
        let lowerResolution = DualCaptureAppliedVideoConfiguration(
            requested: requested,
            applied: DualCaptureVideoConfiguration(resolution: .hd1080, frameRate: 30, codec: .hevc),
            frontWidth: 1920, frontHeight: 1080, backWidth: 1920, backHeight: 1080,
            didFallback: true
        )
        XCTAssertTrue(lowerResolution.hasRequestedFormatMismatch)
    }

    private func makeJPEGFixture() throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 2,
            height: 2,
            bitsPerComponent: 8,
            bytesPerRow: 8,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        let image = try XCTUnwrap(context.makeImage())
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            output,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }

    private func makePCM16SampleBuffer(_ samples: [Int16], channels: UInt32 = 1) throws -> CMSampleBuffer {
        var description = AudioStreamBasicDescription(
            mSampleRate: 48_000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2 * channels,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2 * channels,
            mChannelsPerFrame: channels,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var formatDescription: CMAudioFormatDescription?
        XCTAssertEqual(
            CMAudioFormatDescriptionCreate(
                allocator: kCFAllocatorDefault,
                asbd: &description,
                layoutSize: 0,
                layout: nil,
                magicCookieSize: 0,
                magicCookie: nil,
                extensions: nil,
                formatDescriptionOut: &formatDescription
            ),
            noErr
        )

        let data = samples.withUnsafeBytes { Data($0) }
        var blockBuffer: CMBlockBuffer?
        XCTAssertEqual(
            CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault,
                memoryBlock: nil,
                blockLength: data.count,
                blockAllocator: kCFAllocatorDefault,
                customBlockSource: nil,
                offsetToData: 0,
                dataLength: data.count,
                flags: 0,
                blockBufferOut: &blockBuffer
            ),
            kCMBlockBufferNoErr
        )
        try data.withUnsafeBytes { bytes in
            let source = try XCTUnwrap(bytes.baseAddress)
            XCTAssertEqual(
                CMBlockBufferReplaceDataBytes(
                    with: source,
                    blockBuffer: try XCTUnwrap(blockBuffer),
                    offsetIntoDestination: 0,
                    dataLength: data.count
                ),
                kCMBlockBufferNoErr
            )
        }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 48_000),
            presentationTimeStamp: CMTime(value: 240, timescale: 48_000),
            decodeTimeStamp: .invalid
        )
        var sampleSize = 2 * Int(channels)
        var sampleBuffer: CMSampleBuffer?
        XCTAssertEqual(
            CMSampleBufferCreateReady(
                allocator: kCFAllocatorDefault,
                dataBuffer: try XCTUnwrap(blockBuffer),
                formatDescription: try XCTUnwrap(formatDescription),
                sampleCount: samples.count / Int(channels),
                sampleTimingEntryCount: 1,
                sampleTimingArray: &timing,
                sampleSizeEntryCount: 1,
                sampleSizeArray: &sampleSize,
                sampleBufferOut: &sampleBuffer
            ),
            noErr
        )
        return try XCTUnwrap(sampleBuffer)
    }

    func testDualAspectSharedSourceRejectsReadbackFromDifferentActiveLens() {
        var capability = CaptureCapability()
        capability.activeVideoDeviceID = "rear-wide"
        capability.activeVideoResolution = .uhd4K
        capability.activeVideoFrameRate = 30
        let configuration = DualAspectPreviewConfiguration(
            lensConfiguration: DualAspectLensConfiguration(
                verticalLensID: "rear-ultra-wide",
                horizontalLensID: "rear-ultra-wide",
                sourcePolicy: .sharedSensorCrop
            )
        )

        let report = CameraCaptureController.dualAspectSharedLensSupportReport(
            configuration: configuration,
            capability: capability,
            commonEpoch: 12
        )

        XCTAssertFalse(report.isSupported)
        XCTAssertEqual(report.appliedConfiguration?.verticalLensID, "rear-ultra-wide")
        XCTAssertEqual(report.appliedConfiguration?.commonEpoch, 12)
        XCTAssertTrue(report.appliedConfiguration?.fallbackReasons.contains {
            $0.contains("shared source lens fallback")
        } == true)
    }

    func testCOLPTH913ASDRPhotoAndVideoShareDisplayContract() {
        let profile = CameraVideoColorProfile.resolve(
            colorPrimaries: AVVideoColorPrimaries_ITU_R_709_2,
            transferFunction: AVVideoTransferFunction_ITU_R_709_2,
            yCbCrMatrix: AVVideoYCbCrMatrix_ITU_R_709_2
        )

        let photo = CameraPreviewDisplayColorPlan.resolve(
            profile: profile,
            usesVideoColorProfile: false,
            supportsExtendedDynamicRangeContent: false
        )
        XCTAssertEqual(photo.colorContract.input, profile.colorContract.input)
        XCTAssertEqual(photo.colorContract.output, .displayP3SDR8Full)

        let singleCamera = CameraPreviewDisplayColorPlan.resolve(
            profile: profile,
            usesVideoColorProfile: true,
            supportsExtendedDynamicRangeContent: false
        )
        XCTAssertEqual(singleCamera.colorContract.working, .displayP3SDR8Full)
        XCTAssertEqual(singleCamera.colorContract.output, .displayP3SDR8Full)
        XCTAssertFalse(singleCamera.toneMapHDRInput)
        XCTAssertFalse(singleCamera.usesExtendedDynamicRangeContent)
        XCTAssertEqual(photo, singleCamera)
    }

    func testLUTPreviewHDRDisplayPlanUsesEDROrExplicitSDRToneMap() throws {
        let profile = CameraVideoColorProfile.resolve(
            colorPrimaries: AVVideoColorPrimaries_ITU_R_2020,
            transferFunction: AVVideoTransferFunction_ITU_R_2100_HLG,
            yCbCrMatrix: AVVideoYCbCrMatrix_ITU_R_2020
        )

        let edr = CameraPreviewDisplayColorPlan.resolve(
            profile: profile,
            usesVideoColorProfile: true,
            supportsExtendedDynamicRangeContent: true
        )
        XCTAssertEqual(edr.colorContract.output, profile.colorContract.output)
        XCTAssertTrue(edr.usesExtendedDynamicRangeContent)
        XCTAssertFalse(edr.toneMapHDRInput)

        let sdr = CameraPreviewDisplayColorPlan.resolve(
            profile: profile,
            usesVideoColorProfile: true,
            supportsExtendedDynamicRangeContent: false
        )
        XCTAssertEqual(sdr.colorContract.output, .displayP3SDR8Full)
        XCTAssertFalse(sdr.usesExtendedDynamicRangeContent)
        XCTAssertTrue(sdr.toneMapHDRInput)

        let photo = CameraPreviewDisplayColorPlan.resolve(
            profile: profile, usesVideoColorProfile: false,
            supportsExtendedDynamicRangeContent: true
        )
        XCTAssertEqual(photo, sdr, "Photo and MultiPhoto remain SDR even on an EDR display")

        let displayColorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let fallbackHDRColorSpace = try XCTUnwrap(
            CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
        )
        XCTAssertEqual(
            CameraPreviewDisplayColorPlan.renderColorSpace(
                for: sdr,
                displayColorSpace: displayColorSpace,
                hdrColorSpace: fallbackHDRColorSpace
            ).name,
            CGColorSpace.displayP3
        )
        let expectedHDRColorSpace = try CameraLUTRenderer().colorSpace(for: edr.colorContract.output)
        XCTAssertEqual(
            CameraPreviewDisplayColorPlan.renderColorSpace(
                for: edr,
                displayColorSpace: displayColorSpace,
                hdrColorSpace: fallbackHDRColorSpace
            ).name,
            expectedHDRColorSpace.name
        )
    }

    @MainActor
    func testLUTPreviewHDRDisplayMappingRendersSDRAndEDROutputs() throws {
        var buffer: CVPixelBuffer?
        XCTAssertEqual(
            CVPixelBufferCreate(
                kCFAllocatorDefault,
                4,
                4,
                kCVPixelFormatType_32BGRA,
                nil,
                &buffer
            ),
            kCVReturnSuccess
        )
        let pixels = try XCTUnwrap(buffer)
        CVBufferSetAttachment(
            pixels,
            kCVImageBufferColorPrimariesKey,
            AVVideoColorPrimaries_ITU_R_2020 as CFString,
            .shouldPropagate
        )
        CVBufferSetAttachment(
            pixels,
            kCVImageBufferTransferFunctionKey,
            AVVideoTransferFunction_ITU_R_2100_HLG as CFString,
            .shouldPropagate
        )
        CVBufferSetAttachment(
            pixels,
            kCVImageBufferYCbCrMatrixKey,
            AVVideoYCbCrMatrix_ITU_R_2020 as CFString,
            .shouldPropagate
        )
        CVPixelBufferLockBaseAddress(pixels, [])
        if let baseAddress = CVPixelBufferGetBaseAddress(pixels) {
            let bytes = baseAddress.assumingMemoryBound(to: UInt8.self)
            let bytesPerRow = CVPixelBufferGetBytesPerRow(pixels)
            for row in 0..<4 {
                for column in 0..<4 {
                    let offset = row * bytesPerRow + column * 4
                    bytes[offset] = 32
                    bytes[offset + 1] = 96
                    bytes[offset + 2] = 192
                    bytes[offset + 3] = 255
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])

        let profile = CameraVideoColorProfile.read(from: pixels)
        let edrPlan = CameraPreviewDisplayColorPlan.resolve(
            profile: profile,
            usesVideoColorProfile: true,
            supportsExtendedDynamicRangeContent: true
        )
        let sdrPlan = CameraPreviewDisplayColorPlan.resolve(
            profile: profile,
            usesVideoColorProfile: true,
            supportsExtendedDynamicRangeContent: false
        )
        let edrImage = CameraPreviewDisplayColorPlan.previewImage(
            from: pixels,
            profile: profile,
            toneMapHDRInput: edrPlan.toneMapHDRInput
        )
        let sdrImage = CameraPreviewDisplayColorPlan.previewImage(
            from: pixels,
            profile: profile,
            toneMapHDRInput: sdrPlan.toneMapHDRInput
        )
        let context = CIContext()
        let bounds = CGRect(x: 0, y: 0, width: 4, height: 4)
        let displayColorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let sdrOutput = try XCTUnwrap(
            context.createCGImage(
                sdrImage,
                from: bounds,
                format: .RGBA8,
                colorSpace: displayColorSpace
            )
        )
        XCTAssertEqual(sdrOutput.colorSpace?.name, CGColorSpace.displayP3)

        let hdrColorSpace = try CameraLUTRenderer().colorSpace(for: edrPlan.colorContract.output)
        let edrOutput = try XCTUnwrap(
            context.createCGImage(
                edrImage,
                from: bounds,
                format: .RGBAh,
                colorSpace: hdrColorSpace
            )
        )
        XCTAssertEqual(edrOutput.colorSpace?.name, hdrColorSpace.name)
    }

    // MARK: - Video resolution floor

    func testSubHDVideoResolutionsAreRejected() {
        XCTAssertTrue(CaptureVideoResolution.hd720.meetsMinimumVideoResolution)
        XCTAssertTrue(CaptureVideoResolution.hd1080.meetsMinimumVideoResolution)
        XCTAssertTrue(CaptureVideoResolution.uhd4K.meetsMinimumVideoResolution)
        // Automatic is a pass-through request, not a raster.
        XCTAssertTrue(CaptureVideoResolution.automatic.meetsMinimumVideoResolution)

        XCTAssertFalse(CaptureVideoResolution(width: 640, height: 480).meetsMinimumVideoResolution)
        XCTAssertFalse(CaptureVideoResolution(width: 960, height: 540).meetsMinimumVideoResolution)
        XCTAssertFalse(CaptureVideoResolution(width: 1_024, height: 768).meetsMinimumVideoResolution)
    }

    func testResolutionFloorIsOrientationAgnostic() {
        // A portrait raster is identical to its landscape counterpart.
        XCTAssertTrue(CaptureVideoResolution(width: 720, height: 1_280).meetsMinimumVideoResolution)
        XCTAssertFalse(CaptureVideoResolution(width: 480, height: 640).meetsMinimumVideoResolution)
    }

    func testResolutionFloorKeepsFourByThreeAboveTheHDThreshold() {
        XCTAssertTrue(CaptureVideoResolution(width: 1_280, height: 960).meetsMinimumVideoResolution)
        XCTAssertTrue(CaptureVideoResolution(width: 1_440, height: 1_080).meetsMinimumVideoResolution)
    }

    // MARK: - Launch defaults

    func testStandardVideoColorPolicyDoesNotTreatLogAsDisplayColor() {
        let logOnly: [AVCaptureColorSpace] = [.appleLog, .appleLog2]
        XCTAssertNil(CameraCaptureColorSpacePolicy.preferred(supported: logOnly, hdrEnabled: false))
        XCTAssertNil(CameraCaptureColorSpacePolicy.preferred(supported: logOnly, hdrEnabled: true))
        let mixed: [AVCaptureColorSpace] = [.appleLog2, .HLG_BT2020, .sRGB]
        XCTAssertEqual(CameraCaptureColorSpacePolicy.preferred(supported: mixed, hdrEnabled: false), .sRGB)
        XCTAssertEqual(CameraCaptureColorSpacePolicy.preferred(supported: mixed, hdrEnabled: true), .HLG_BT2020)
    }

    func testInitialVideoFormatExcludesLargerLogOnlyRaster() {
        var capability = CaptureCapability()
        capability.lenses = [CameraLens(id: "wide", position: .back, kind: .wide,
                                       localizedName: "Wide", nativeZoomFactor: 1)]
        capability.formats = [
            CameraFormat(id: "log-only", deviceID: "wide", position: .back,
                         width: 4224, height: 3024, minimumFrameRate: 24,
                         maximumFrameRate: 60, pixelFormatType: 0, supportsHDR: false,
                         supportsMultiCam: false, supportsCinematicVideo: false,
                         supportsSpatialVideo: false,
                         supportedColorSpaceRawValues: [AVCaptureColorSpace.appleLog2.rawValue]),
            CameraFormat(id: "sdr", deviceID: "wide", position: .back,
                         width: 4032, height: 3024, minimumFrameRate: 24,
                         maximumFrameRate: 30, pixelFormatType: 0, supportsHDR: false,
                         supportsMultiCam: false, supportsCinematicVideo: false,
                         supportsSpatialVideo: false)
        ]
        let selected = CameraCaptureController.preferredDefaultVideoFormat(in: capability)
        XCTAssertEqual(selected?.lensID, "wide")
        XCTAssertEqual(selected?.resolution, CaptureVideoResolution(width: 4032, height: 3024))
        XCTAssertEqual(selected?.frameRate, 30)
    }

    func testInitialVideoFormatUsesPhysicalOneTimesLensAndHighestResolutionRatePair() {
        var capability = CaptureCapability()
        capability.lenses = [
            CameraLens(id: "virtual", position: .back, kind: .triple,
                       localizedName: "Triple", nativeZoomFactor: 1, isVirtualDevice: true),
            CameraLens(id: "wide", position: .back, kind: .wide,
                       localizedName: "Wide", nativeZoomFactor: 1),
            CameraLens(id: "tele", position: .back, kind: .telephoto,
                       localizedName: "Telephoto", nativeZoomFactor: 2)
        ]
        capability.formats = [
            CameraFormat(id: "fast", deviceID: "wide", position: .back,
                         width: 1920, height: 1080, minimumFrameRate: 24,
                         maximumFrameRate: 240, pixelFormatType: 0, supportsHDR: false,
                         supportsMultiCam: false, supportsCinematicVideo: false,
                         supportsSpatialVideo: false),
            CameraFormat(id: "large", deviceID: "wide", position: .back,
                         width: 4224, height: 3024, minimumFrameRate: 24,
                         maximumFrameRate: 60, pixelFormatType: 0, supportsHDR: false,
                         supportsMultiCam: false, supportsCinematicVideo: false,
                         supportsSpatialVideo: false)
        ]

        // UIFMT1020D: with 16:9 selected the native 16:9 raster wins (no post-record crop)...
        let selected = CameraCaptureController.preferredDefaultVideoFormat(in: capability)
        XCTAssertEqual(selected?.lensID, "wide")
        XCTAssertEqual(selected?.resolution, CaptureVideoResolution(width: 1920, height: 1080))
        XCTAssertEqual(selected?.frameRate, 240)
        // ...and when no raster has the aspect, the largest raster with its highest rate is used.
        let square = CameraCaptureController.preferredDefaultVideoFormat(in: capability, aspect: .oneByOne)
        XCTAssertEqual(square?.resolution, CaptureVideoResolution(width: 4224, height: 3024))
        XCTAssertEqual(square?.frameRate, 60)
    }

    func testLaunchDefaultsForceMultiVideoMode() {
        var settings = ShotGuideCaptureSettings.default
        XCTAssertEqual(settings.mode, .photo)
        settings.applyLaunchDefaults { _ in true }
        XCTAssertEqual(settings.mode, .dualCapture)
    }

    func testLaunchDefaultsKeepTheStoredModeWhenPreferredModeIsUnsupported() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video
        settings.applyLaunchDefaults { $0 != .dualCapture }
        XCTAssertEqual(settings.mode, .video, "an unsupported launch mode must not be forced")
    }

    func testLaunchDefaultsUseTheAutomaticQualitySentinels() {
        var settings = ShotGuideCaptureSettings.default
        settings.videoResolution = .hd720
        settings.frameRate = 24
        settings.dualFrontVideoResolution = .hd720
        settings.dualFrontFrameRate = 24
        settings.dualBackVideoResolution = .hd720
        settings.dualBackFrameRate = 24
        settings.applyLaunchDefaults { _ in true }

        // The sentinels are what the capture service expands to the highest
        // format the device exposes. A concrete preset would cap the quality.
        XCTAssertTrue(settings.videoResolution.isAutomatic)
        XCTAssertEqual(settings.frameRate, 0)
        XCTAssertTrue(settings.dualFrontVideoResolution.isAutomatic)
        XCTAssertEqual(settings.dualFrontFrameRate, 0)
        XCTAssertTrue(settings.dualBackVideoResolution.isAutomatic)
        XCTAssertEqual(settings.dualBackFrameRate, 0)
    }

    func testLaunchDefaultsRaiseTheEncodingFloor() {
        var settings = ShotGuideCaptureSettings.default
        settings.videoPerformancePolicy = .manual
        settings.videoEncodingQuality = .economy
        settings.applyLaunchDefaults { _ in true }
        XCTAssertEqual(settings.videoPerformancePolicy, .resolutionAndFrameRatePriority)
        XCTAssertEqual(settings.videoEncodingQuality, .high)
    }

    // MAXFMT1026A: `loadSettings` collapses `.automatic` to 1080p and a restored
    // mode profile carries whatever the user last picked, so the maximum-format
    // sentinels have to be re-applied on every launch — not only the first one.
    func testMaximumFormatDefaultsReapplyOnEveryLaunchWithoutChangingTheMode() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .portrait
        settings.videoResolution = .hd1080
        settings.frameRate = 30
        settings.dualFrontVideoResolution = .hd1080
        settings.dualFrontFrameRate = 30
        settings.dualBackVideoResolution = .hd1080
        settings.dualBackFrameRate = 30
        settings.videoPerformancePolicy = .manual

        settings.applyMaximumFormatDefaults()

        XCTAssertTrue(settings.videoResolution.isAutomatic)
        XCTAssertEqual(settings.frameRate, 0)
        XCTAssertTrue(settings.dualFrontVideoResolution.isAutomatic)
        XCTAssertEqual(settings.dualFrontFrameRate, 0)
        XCTAssertTrue(settings.dualBackVideoResolution.isAutomatic)
        XCTAssertEqual(settings.dualBackFrameRate, 0)
        XCTAssertEqual(settings.videoPerformancePolicy, .resolutionAndFrameRatePriority)
        XCTAssertEqual(settings.mode, .portrait, "the restored mode must survive the format reset")
    }

    /// The photo raster is owned by `photoResolution`, which this reset
    /// deliberately leaves alone: the flip path sets it to the new sensor's
    /// maximum itself, and a launch keeps the reconciled stored value.
    func testMaximumFormatDefaultsLeaveThePhotoRasterAlone() {
        var settings = ShotGuideCaptureSettings.default
        settings.photoResolution = .megapixels12
        settings.applyMaximumFormatDefaults()
        XCTAssertEqual(settings.photoResolution, .megapixels12)
    }

    func testMaximumFormatDefaultsAreIdempotent() {
        var settings = ShotGuideCaptureSettings.default
        settings.applyMaximumFormatDefaults()
        let once = settings
        settings.applyMaximumFormatDefaults()
        XCTAssertEqual(settings.videoResolution, once.videoResolution)
        XCTAssertEqual(settings.frameRate, once.frameRate)
        XCTAssertEqual(settings.videoPerformancePolicy, once.videoPerformancePolicy)
    }

    func testHorizonLaunchResetRestoresThePersistedMultiCamProcessingMode() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .dualCapture
        settings.horizonLockMode = .lock360
        settings.horizonLockCaptureOrientation = .landscapeLeft
        settings.multiCamProcessingMode = .softwareAndHardware
        settings.multiCamProcessingModeBeforeHorizon = .hardwareOnly

        settings.resetHorizonForLaunch()

        XCTAssertEqual(settings.multiCamProcessingMode, .hardwareOnly)
        XCTAssertNil(settings.multiCamProcessingModeBeforeHorizon)
        XCTAssertEqual(settings.horizonLockMode, .off)
        XCTAssertNil(settings.horizonLockCaptureOrientation)
    }

    func testHorizonLaunchResetDoesNotOverwriteAnExplicitProcessingChange() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .dualCapture
        settings.horizonLockMode = .lock360
        settings.multiCamProcessingMode = .hardwareOnly
        settings.multiCamProcessingModeBeforeHorizon = .softwareAndHardware

        settings.resetHorizonForLaunch()

        XCTAssertEqual(settings.multiCamProcessingMode, .hardwareOnly)
        XCTAssertNil(settings.multiCamProcessingModeBeforeHorizon)
        XCTAssertEqual(settings.horizonLockMode, .off)
    }

    func testHorizonLaunchResetClearsStateWithoutRestoringForNonMultiCam() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video
        settings.horizonLockMode = .lock360
        settings.multiCamProcessingMode = .softwareAndHardware
        settings.multiCamProcessingModeBeforeHorizon = .hardwareOnly

        settings.resetHorizonForLaunch()

        XCTAssertEqual(settings.multiCamProcessingMode, .softwareAndHardware)
        XCTAssertNil(settings.multiCamProcessingModeBeforeHorizon)
        XCTAssertEqual(settings.horizonLockMode, .off)
    }

    func testRawValueRoundTripsForEverySupportedPreset() {
        for preset in [
            CaptureVideoResolution.automatic,
            .hd720,
            .hd1080,
            .uhd4K
        ] {
            XCTAssertEqual(CaptureVideoResolution(rawValue: preset.rawValue), preset)
        }
    }

}

final class VideoCombinationFormatPolicyTests: XCTestCase {
    private func format(_ id: String, _ width: Int, _ height: Int, _ fps: Double,
                        multiCam: Bool = true, lens: String = "wide", modes: [Int] = [1, 2, 3]) -> CameraFormat {
        CameraFormat(id: id, deviceID: lens, position: .back, width: width, height: height,
                     minimumFrameRate: 24, maximumFrameRate: fps, pixelFormatType: 0,
                     supportsHDR: false, supportsMultiCam: multiCam, supportsCinematicVideo: false,
                     supportsSpatialVideo: false, supportedStabilizationModes: modes)
    }

    // UIFMT1020A: 4:3 video lists every sensor format (non-native aspects are cropped after recording).
    func testFourByThreeVideoListsAllFormats() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video
        settings.lensID = "wide"
        settings.aspectRatio = .fourByThree
        var capability = CaptureCapability()
        capability.formats = [format("full", 4032, 3024, 30), format("4k", 3840, 2160, 60),
                              format("hd", 1920, 1080, 120)]
        let options = VideoCombinationFormatPolicy.options(settings: settings, capability: capability)
        XCTAssertTrue(options.contains { $0.resolution == .uhd4K && $0.frameRate == 60 })
        XCTAssertTrue(options.contains { $0.width == 4032 && $0.height == 3024 })
        XCTAssertTrue(options.contains { $0.width == 1920 && $0.height == 1080 && $0.frameRate == 120 })
        settings.aspectRatio = .sixteenByNine
        XCTAssertEqual(
            Set(options.map { "\($0.width)x\($0.height)@\($0.frameRate)" }),
            Set(VideoCombinationFormatPolicy.options(settings: settings, capability: capability)
                .map { "\($0.width)x\($0.height)@\($0.frameRate)" }))
    }

    // UIFMT1020B: the union of all lenses is listed, and a combination only another lens records switches lens.
    func testUnionOptionsListFormatsFromEveryLensAndPickTheLensThatRecordsThem() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video
        settings.position = .back
        settings.lensID = "triple"
        var capability = CaptureCapability()
        capability.formats = [
            format("triple-4k60", 3840, 2160, 60, lens: "triple"),
            format("wide-4k120", 3840, 2160, 120, lens: "wide")
        ]
        capability.lenses = [
            CameraLens(id: "triple", position: .back, kind: .wide, localizedName: "Triple", minimumZoomFactor: 0.5,
                       maximumZoomFactor: 10, supportsFlash: true, supportsTorch: true, supportsDepth: false,
                       nativeZoomFactor: 1, isVirtualDevice: true, minimumFocusDistanceMillimeters: 100),
            CameraLens(id: "wide", position: .back, kind: .wide, localizedName: "Wide", minimumZoomFactor: 1,
                       maximumZoomFactor: 5, supportsFlash: true, supportsTorch: true, supportsDepth: false,
                       nativeZoomFactor: 1, isVirtualDevice: false, minimumFocusDistanceMillimeters: 100)
        ]
        let emptyStore = SensorCatalogStore(
            directory: FileManager.default.temporaryDirectory.appendingPathComponent("SENSORCAT-\(UUID().uuidString)"))
        XCTAssertFalse(VideoCombinationFormatPolicy.options(settings: settings, capability: capability)
            .contains { $0.frameRate == 120 })
        XCTAssertTrue(VideoCombinationFormatPolicy.unionOptions(settings: settings, capability: capability, store: emptyStore)
            .contains { $0.resolution == .uhd4K && $0.frameRate == 120 })
        XCTAssertEqual(VideoCombinationFormatPolicy.lensSupporting(
            resolution: .uhd4K, frameRate: 120, settings: settings, capability: capability, store: emptyStore)?.id, "wide")
        XCTAssertNil(VideoCombinationFormatPolicy.lensSupporting(
            resolution: .uhd4K, frameRate: 60, settings: settings, capability: capability, store: emptyStore))
    }

    // UIFMT1020C: the sensor catalog stores single-lens sensors only and round-trips through disk.
    func testSensorCatalogSurveysOnlySingleLensSensorsAndPersistsPerDeviceAndOS() throws {
        var capability = CaptureCapability()
        capability.formats = [
            format("triple-4k60", 3840, 2160, 60, lens: "triple"),
            format("wide-4k120", 3840, 2160, 120, lens: "wide")
        ]
        capability.lenses = [
            CameraLens(id: "triple", position: .back, kind: .wide, localizedName: "Triple", minimumZoomFactor: 0.5,
                       maximumZoomFactor: 10, supportsFlash: true, supportsTorch: true, supportsDepth: false,
                       nativeZoomFactor: 1, isVirtualDevice: true, minimumFocusDistanceMillimeters: 100),
            CameraLens(id: "wide", position: .back, kind: .wide, localizedName: "Wide", minimumZoomFactor: 1,
                       maximumZoomFactor: 5, supportsFlash: true, supportsTorch: true, supportsDepth: false,
                       nativeZoomFactor: 1, isVirtualDevice: false, minimumFocusDistanceMillimeters: 100)
        ]
        let catalog = try XCTUnwrap(SensorCapabilityCatalog.survey(
            capability: capability, deviceModel: "iPhoneTest1,1", osVersion: "iOS 99"))
        XCTAssertEqual(catalog.sensors.map(\.id), ["wide"])
        XCTAssertEqual(catalog.formats.map(\.sensorID), ["wide"])
        XCTAssertEqual(catalog.formats(sensorIDs: ["wide"]).first?.maximumFrameRate, 120)
        XCTAssertTrue(catalog.isCurrent(deviceModel: "iPhoneTest1,1", osVersion: "iOS 99"))
        XCTAssertFalse(catalog.isCurrent(deviceModel: "iPhoneTest1,1", osVersion: "iOS 100"))
        XCTAssertFalse(catalog.isCurrent(deviceModel: "iPhoneTest2,1", osVersion: "iOS 99"))

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SENSORCAT-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SensorCatalogStore(directory: directory, deviceModel: "iPhoneTest1,1", osVersion: "iOS 99")
        XCTAssertNil(store.current)
        store.surveyIfNeeded(capability)
        let saved = expectation(description: "catalog written")
        DispatchQueue.global().async {
            while !FileManager.default.fileExists(atPath: directory.appendingPathComponent("sensor-catalog.json").path) {
                Thread.sleep(forTimeInterval: 0.02)
            }
            saved.fulfill()
        }
        wait(for: [saved], timeout: 5)
        // A new process (store) for the same model and OS reads it back; another OS build ignores it.
        XCTAssertEqual(SensorCatalogStore(directory: directory, deviceModel: "iPhoneTest1,1", osVersion: "iOS 99")
            .formats(sensorIDs: ["wide"]).count, 1)
        XCTAssertNil(SensorCatalogStore(directory: directory, deviceModel: "iPhoneTest1,1", osVersion: "iOS 100").current)
    }

    // UIFMT1020D: the default is the largest raster with the chosen aspect, then its highest frame rate.
    func testPreferredDefaultVideoFormatPrefersNativeAspectThenHighestFrameRate() {
        var capability = CaptureCapability()
        capability.lenses = [CameraLens(id: "wide", position: .back, kind: .wide, localizedName: "Wide",
            minimumZoomFactor: 1, maximumZoomFactor: 5, supportsFlash: true, supportsTorch: true,
            supportsDepth: false, nativeZoomFactor: 1, isVirtualDevice: false, minimumFocusDistanceMillimeters: 100)]
        capability.formats = [
            format("full", 4032, 3024, 30, lens: "wide"), format("4k30", 3840, 2160, 30, lens: "wide"),
            format("4k120", 3840, 2160, 120, lens: "wide"), format("hd", 1920, 1080, 240, lens: "wide")
        ]
        let sixteenNine = CameraCaptureController.preferredDefaultVideoFormat(in: capability, aspect: .sixteenByNine)
        XCTAssertEqual(sixteenNine?.resolution, .uhd4K)
        XCTAssertEqual(sixteenNine?.frameRate, 120)
        let fourThree = CameraCaptureController.preferredDefaultVideoFormat(in: capability, aspect: .fourByThree)
        XCTAssertEqual(fourThree?.resolution, CaptureVideoResolution(width: 4032, height: 3024))
        XCTAssertEqual(fourThree?.frameRate, 30)
        XCTAssertTrue(VideoCombinationFormatPolicy.isNativeAspect(width: 3840, height: 2160, aspect: .sixteenByNine))
        XCTAssertFalse(VideoCombinationFormatPolicy.isNativeAspect(width: 4032, height: 3024, aspect: .sixteenByNine))
    }

    // UIFMT1020E: aspect, resolution and frame rate filter each other from one sensor table.
    func testVideoFormatTableFiltersAspectResolutionAndFrameRateAgainstEachOther() {
        let table = VideoFormatTable(rows: [
            .init(width: 4032, height: 3024, frameRate: 30), .init(width: 3840, height: 2160, frameRate: 30),
            .init(width: 3840, height: 2160, frameRate: 60), .init(width: 3840, height: 2160, frameRate: 120),
            .init(width: 1920, height: 1440, frameRate: 60), .init(width: 1920, height: 1080, frameRate: 240),
            .init(width: 1920, height: 1080, frameRate: 60), .init(width: 1280, height: 720, frameRate: 240)
        ])
        let uhd = CaptureVideoResolution.uhd4K
        // Nothing pinned: everything is listed.
        XCTAssertEqual(table.resolutions(pins: .init()).count, 5)
        // Only aspects with a native raster are offered; 1:1 has none here.
        XCTAssertFalse(table.aspects(pins: .init()).contains(.oneByOne))
        XCTAssertTrue(table.aspects(pins: .init()).contains(.sixteenByNine))
        XCTAssertTrue(table.aspects(pins: .init()).contains(.fourByThree))
        // Aspect pinned: only rasters with that aspect, and only their frame rates.
        XCTAssertEqual(Set(table.resolutions(pins: .init(aspect: .fourByThree)).map(\.width)), [4032, 1920])
        XCTAssertEqual(table.frameRates(pins: .init(aspect: .fourByThree)), [60, 30])
        // Frame rate pinned: only the rasters that run at it.
        XCTAssertEqual(table.resolutions(pins: .init(frameRate: 120)), [uhd])
        XCTAssertEqual(Set(table.resolutions(pins: .init(frameRate: 240)).map(\.width)), [1920, 1280])
        // Resolution pinned: its frame rates and its native aspects.
        XCTAssertEqual(table.frameRates(pins: .init(resolution: uhd)), [120, 60, 30])
        let aspectsFor4032 = table.aspects(pins: .init(resolution: CaptureVideoResolution(width: 4032, height: 3024)))
        XCTAssertEqual(aspectsFor4032, [.fourByThree])
        // A tap changes only what it must: aspect 4:3 from 4K60 -> largest 4:3 raster.
        let from4K = VideoFormatTable.Selection(resolution: uhd, frameRate: 60, aspect: .sixteenByNine)
        XCTAssertEqual(table.selecting(aspect: .fourByThree, current: from4K),
                       .init(resolution: CaptureVideoResolution(width: 4032, height: 3024), frameRate: 30, aspect: .fourByThree))
        // Resolution 4K from a 4:3 raster keeps the rate when it exists and takes the raster's aspect.
        let from4032 = VideoFormatTable.Selection(
            resolution: CaptureVideoResolution(width: 4032, height: 3024), frameRate: 30, aspect: .fourByThree)
        XCTAssertEqual(table.selecting(resolution: uhd, current: from4032),
                       .init(resolution: uhd, frameRate: 30, aspect: .sixteenByNine))
        // 240 fps from 4K60: 4K cannot do it, so the largest 16:9 raster that can is used.
        XCTAssertEqual(table.selecting(frameRate: 240, current: from4K),
                       .init(resolution: CaptureVideoResolution(width: 1920, height: 1080), frameRate: 240, aspect: .sixteenByNine))
        // An aspect with no native raster (1:1 here) is cropped from the current one.
        XCTAssertEqual(table.selecting(aspect: .oneByOne, current: from4K).resolution, uhd)
    }

    // UIFMT1020C: demo fixtures never become the stored catalog; a catalog that misses a live sensor is refreshed.
    func testSensorCatalogIgnoresDemoLensesAndRefreshesWhenASensorIsMissing() throws {
        func lens(_ id: String) -> CameraLens {
            CameraLens(id: id, position: .back, kind: .wide, localizedName: id, minimumZoomFactor: 1,
                       maximumZoomFactor: 5, supportsFlash: true, supportsTorch: true, supportsDepth: false,
                       nativeZoomFactor: 1, isVirtualDevice: false, minimumFocusDistanceMillimeters: 100)
        }
        func format(_ id: String, lens: String) -> CameraFormat {
            CameraFormat(id: id, deviceID: lens, position: .back, width: 1920, height: 1080,
                         minimumFrameRate: 24, maximumFrameRate: 60, pixelFormatType: 0, supportsHDR: false,
                         supportsMultiCam: false, supportsCinematicVideo: false, supportsSpatialVideo: false)
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SENSORCAT-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SensorCatalogStore(directory: directory, deviceModel: "iPhoneTest1,1", osVersion: "iOS 99")

        var demo = CaptureCapability()
        demo.lenses = [lens("demo-back")]
        demo.formats = [format("demo-f", lens: "demo-back")]
        store.surveyIfNeeded(demo)
        XCTAssertNil(store.current, "A UI-test fixture must not be stored as the device catalog")

        var first = CaptureCapability()
        first.lenses = [lens("wide")]
        first.formats = [format("wide-f", lens: "wide")]
        store.surveyIfNeeded(first)
        XCTAssertEqual(store.current?.sensors.map(\.id), ["wide"])

        var both = first
        both.lenses.append(lens("tele"))
        both.formats.append(format("tele-f", lens: "tele"))
        store.surveyIfNeeded(both)
        XCTAssertEqual(Set(store.current?.sensors.map(\.id) ?? []), ["wide", "tele"])
        XCTAssertEqual(store.formats(sensorIDs: ["tele"]).count, 1)
    }

    func testHorizonKeepsNativeFourByThreeAndRejectsOverBudgetFPS() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video
        settings.lensID = "wide"
        settings.horizonLockMode = .lock360
        settings.shakeStabilizationStrength = .high
        var capability = CaptureCapability()
        capability.formats = [format("full", 4032, 3024, 30, modes: []), format("4k", 3840, 2160, 120)]
        let options = VideoCombinationFormatPolicy.options(settings: settings, capability: capability)
        XCTAssertEqual(options.first?.resolution, CaptureVideoResolution(width: 4032, height: 3024))
        XCTAssertEqual(options.first?.frameRate, 30)
        XCTAssertFalse(options.contains { $0.resolution == .uhd4K && $0.frameRate > 60 })
        XCTAssertNil(VideoCombinationFormatPolicy.stabilizationMode(for: settings))
    }

    func testCombinationChangeResetsMaximumButManualFormatAndMenuReopeningDoNot() {
        var previous = ShotGuideCaptureSettings.default
        previous.mode = .video
        var updated = previous
        updated.videoResolution = .hd1080
        updated.frameRate = 24
        XCTAssertFalse(VideoCombinationFormatPolicy.shouldSelectMaximum(previous: previous, updated: updated))
        XCTAssertFalse(VideoCombinationFormatPolicy.shouldSelectMaximum(previous: updated, updated: updated))
        updated = previous
        updated.shakeStabilizationStrength = .high
        XCTAssertFalse(VideoCombinationFormatPolicy.shouldSelectMaximum(previous: previous, updated: updated))
        updated.videoStabilizationChoice = .auto
        XCTAssertFalse(VideoCombinationFormatPolicy.shouldSelectMaximum(previous: previous, updated: updated))
        updated = previous
        updated.horizonLockMode = .lock360
        XCTAssertTrue(VideoCombinationFormatPolicy.shouldSelectMaximum(previous: previous, updated: updated))
    }

    func testACTMODE1024ActionKeepsResolutionAndFrameRate() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video
        settings.lensID = "wide"
        settings.videoStabilizationChoice = .action
        var capability = CaptureCapability()
        capability.formats = [
            format("large-unavailable", 4096, 3072, 60, modes: [1, 2, 3]),
            format("large-action", 4032, 3024, 30, modes: [1, 5]),
            format("small-fast-action", 1920, 1080, 120, modes: [1, 5])
        ]
        let options = VideoCombinationFormatPolicy.options(settings: settings, capability: capability)
        // ACTMODE1024: Action must not shrink the format list. Mode 5 is resolved
        // at runtime and degrades, so format selection stays unconstrained
        // (CRITFL1005: never trade the user's raster for a stabilization rung).
        XCTAssertEqual(options.first?.width, 4096)
        XCTAssertEqual(options.first?.height, 3072)
        XCTAssertEqual(options.first?.frameRate, 60)
        XCTAssertNil(VideoCombinationFormatPolicy.stabilizationMode(for: settings))
        XCTAssertEqual(settings.effectiveVideoStabilizationIntent, .action)
        XCTAssertEqual(settings.effectiveVideoStabilizationChoice, .action)
        XCTAssertTrue(VideoCombinationFormatPolicy.shouldSelectMaximum(previous: .default, updated: settings))
    }

    func testACTMODE1024ActionWithHorizonReportsConflict() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video
        settings.lensID = "wide"
        settings.videoStabilizationChoice = .action
        settings.horizonLockMode = .lock360
        guard case .unsupported = VideoCombinationFormatPolicy.actionHorizonLockStatus(for: settings) else {
            return XCTFail("Action with Horizon Lock must surface the conflict, not hide it")
        }
        // Hardware EIS stays off so it cannot fight the gravity roll renderer.
        XCTAssertNil(VideoCombinationFormatPolicy.stabilizationMode(for: settings))
        let resolution = settings.videoStabilizationResolution { _ in true }
        XCTAssertEqual(resolution.reason, .horizonRollConflict)
        XCTAssertTrue(resolution.isTerminalOff)
        XCTAssertTrue(VideoCombinationFormatPolicy.options(settings: settings, capability: CaptureCapability()).isEmpty)
    }

    func testACTMODE1024ActionDoesNotConstrainFormatWhileLegacyStrengthDoes() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video
        settings.lensID = "wide"
        settings.aspectRatio = .sixteenByNine
        settings.videoStabilizationChoice = .action
        var capability = CaptureCapability()
        capability.formats = [format("hardware-action", 1280, 720, 480, modes: [5])]
        let actionOptions = VideoCombinationFormatPolicy.options(settings: settings, capability: capability)
        XCTAssertEqual(actionOptions.first?.resolution, .hd720)
        XCTAssertEqual(actionOptions.first?.frameRate, 240)
        // A legacy strength still filters by its own rung, so a mode-5-only
        // format is rejected for High.
        settings.videoStabilizationChoice = .high
        XCTAssertTrue(VideoCombinationFormatPolicy.options(settings: settings, capability: capability).isEmpty)
    }

    func testEISDEF1024StoredOffStaysOff() {
        var settings = ShotGuideCaptureSettings.default
        settings.videoStabilizationChoice = .off
        XCTAssertEqual(settings.effectiveVideoStabilizationIntent, .off)
        XCTAssertEqual(settings.effectiveVideoStabilizationChoice, .off)
    }

    func testEISDEF1024LegacyNilResolvesOn() {
        var settings = ShotGuideCaptureSettings.default
        settings.videoStabilizationChoice = nil
        XCTAssertEqual(settings.effectiveVideoStabilizationIntent, .on)
        XCTAssertEqual(settings.effectiveVideoStabilizationChoice, .auto)
    }

    func testEISDEF1024DefaultIsOn() {
        XCTAssertEqual(ShotGuideCaptureSettings.default.effectiveVideoStabilizationIntent, .on)
        XCTAssertEqual(ShotGuideCaptureSettings.default.videoStabilizationChoice, .auto)
    }

    func testEISDEF1024IntentSurvivesRoundTrip() throws {
        var settings = ShotGuideCaptureSettings.default
        settings.videoStabilizationChoice = .off
        let off = try JSONDecoder().decode(
            ShotGuideCaptureSettings.self, from: try JSONEncoder().encode(settings))
        XCTAssertEqual(off.effectiveVideoStabilizationIntent, .off)
        settings.videoStabilizationChoice = .auto
        let on = try JSONDecoder().decode(
            ShotGuideCaptureSettings.self, from: try JSONEncoder().encode(settings))
        XCTAssertEqual(on.effectiveVideoStabilizationIntent, .on)
    }

    func testEISDEF1024ApplyLaunchDefaultsPreservesChoice() {
        var settings = ShotGuideCaptureSettings.default
        settings.videoStabilizationChoice = .off
        settings.applyLaunchDefaults()
        XCTAssertEqual(settings.effectiveVideoStabilizationIntent, .off)
    }

    func testACTMODE1024ActionIntentCyclesThroughTheSingleControl() {
        var settings = ShotGuideCaptureSettings.default
        settings.videoStabilizationChoice = .auto
        XCTAssertEqual(settings.effectiveVideoStabilizationIntent.next.persistedChoice, .action)
        settings.videoStabilizationChoice = settings.effectiveVideoStabilizationIntent.next.persistedChoice
        XCTAssertEqual(settings.effectiveVideoStabilizationIntent, .action)
        settings.videoStabilizationChoice = settings.effectiveVideoStabilizationIntent.next.persistedChoice
        XCTAssertEqual(settings.effectiveVideoStabilizationIntent, .off)
        settings.videoStabilizationChoice = settings.effectiveVideoStabilizationIntent.next.persistedChoice
        XCTAssertEqual(settings.effectiveVideoStabilizationIntent, .on)
        XCTAssertEqual(settings.videoStabilizationChoice, .auto)
    }

    func testACTMODE1024ActionResolvesFiveThenThree() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video
        settings.videoStabilizationChoice = .action
        let nominal = settings.videoStabilizationResolution { _ in true }
        XCTAssertEqual(nominal.resolved, .cinematicExtendedEnhanced)
        XCTAssertEqual(nominal.candidates,
                       [.cinematicExtendedEnhanced, .cinematicExtended, .standard])
        // Heat drops only the strongest Action rung.
        let hot = settings.videoStabilizationResolution(thermalBand: .hot) { _ in true }
        XCTAssertEqual(hot.resolved, .cinematicExtended)
        XCTAssertTrue(hot.isThermallyDegraded)
    }

    func testACTMODE1024OnNeverRequestsModeFive() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video
        settings.videoStabilizationChoice = .auto
        let resolution = settings.videoStabilizationResolution { _ in true }
        XCTAssertEqual(resolution.resolved, .cinematicExtended)
        XCTAssertFalse(resolution.candidates.contains(.cinematicExtendedEnhanced))
    }

    func testACTMODE1024LegacyStrengthKeepsItsOwnRung() {
        var settings = ShotGuideCaptureSettings.default
        settings.videoStabilizationChoice = .high
        XCTAssertEqual(settings.effectiveVideoStabilizationIntent, .on)
        XCTAssertEqual(settings.effectiveVideoStabilizationChoice, .high)
        XCTAssertEqual(settings.videoStabilizationResolution { _ in true }.resolved, .cinematicExtended)
    }

    func testACTMODE1024ActionSurvivesSettingsRoundTrip() throws {
        var settings = ShotGuideCaptureSettings.default
        settings.videoStabilizationChoice = .action
        let restored = try JSONDecoder().decode(
            ShotGuideCaptureSettings.self, from: try JSONEncoder().encode(settings))
        XCTAssertEqual(restored.videoStabilizationChoice, .action)
        XCTAssertEqual(restored.effectiveVideoStabilizationIntent, .action)
    }

    func testAutomaticDeviceDoesNotBorrowOtherLensFormatsAndUsesObservedSensorLabel() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video
        settings.lensID = nil
        settings.aspectRatio = .sixteenByNine
        var capability = CaptureCapability()
        capability.activeVideoDeviceID = "virtual"
        capability.zoomReadback.activeLensID = "wide"
        capability.lenses = [CameraLens(id: "wide", position: .back, kind: .wide,
                                       localizedName: "Wide", nativeZoomFactor: 1)]
        capability.formats = [format("virtual", 1920, 1080, 60, lens: "virtual"),
                              format("other", 4032, 3024, 30, lens: "tele")]
        XCTAssertEqual(VideoCombinationFormatPolicy.options(settings: settings, capability: capability).first?.resolution, .hd1080)
        XCTAssertEqual(VideoCombinationFormatPolicy.selectedPhysicalSensorID(settings: settings, capability: capability), "wide")
        capability.zoomReadback.activeLensID = "missing"
        XCTAssertNil(VideoCombinationFormatPolicy.selectedPhysicalSensorID(settings: settings, capability: capability))
    }

    func testSelectedSensorUsesObservedNameOrUniqueKindWhenIdentifierIsUnavailable() {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video
        settings.position = .back
        settings.lensID = "virtual"
        var capability = CaptureCapability()
        capability.lenses = [
            CameraLens(id: "wide", position: .back, kind: .wide, localizedName: "Wide Camera"),
            CameraLens(id: "ultra", position: .back, kind: .ultraWide, localizedName: "Ultra Wide Camera")
        ]

        capability.zoomReadback.activeLensName = "Ultra Wide Camera"
        XCTAssertEqual(VideoCombinationFormatPolicy.selectedPhysicalSensorID(settings: settings, capability: capability), "ultra")

        capability.zoomReadback.activeLensName = nil
        capability.zoomReadback.activeLensKind = .wide
        XCTAssertEqual(VideoCombinationFormatPolicy.selectedPhysicalSensorID(settings: settings, capability: capability), "wide")
    }
}

private final class LOG11O1005CaptureEventLog: @unchecked Sendable {
    struct Event {
        let name: String
        let fields: [String: String]
    }

    private let lock = NSLock()
    private var events: [Event] = []

    func append(name: String, fields: [String: String]) {
        lock.lock()
        events.append(Event(name: name, fields: fields))
        lock.unlock()
    }

    func snapshot() -> [Event] {
        lock.lock()
        defer { lock.unlock() }
        return events
    }
}

extension CameraFeatureModelsTests {
    func testCNHZN27001CinematicUsesProcessedFramesOnlyWhenRequired() {
        for mode in [CameraMode.video, .cinematic] {
            XCTAssertEqual(SingleCameraPreviewRoutePolicy.resolve(mode: mode, hasPreviewLUT: false,
                hasRegionalLUT: false, horizonLockEnabled: true, portraitLightingEnabled: false).route, .processedFrames)
            XCTAssertEqual(SingleCameraPreviewRoutePolicy.resolve(mode: mode, hasPreviewLUT: false,
                hasRegionalLUT: false, horizonLockEnabled: false, portraitLightingEnabled: false).route, .nativePreview)
        }
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .cinematic
        settings.horizonLockMode = .lock360
        settings.hdrEnabled = true
        let resolved = CameraCaptureController.settingsByEnforcingHorizonLockHDRCompatibility(settings)
        XCTAssertFalse(resolved.hdrEnabled)
        XCTAssertEqual(resolved.aspectRatio, .fourByThree)
        XCTAssertTrue(CameraCaptureService.requiresStoppedHorizonTransition(previous: nil, next: resolved))
        var ordinary = resolved
        ordinary.horizonLockMode = .off
        XCTAssertTrue(CameraCaptureService.requiresStoppedHorizonTransition(previous: resolved, next: ordinary))
        XCTAssertFalse(CameraCaptureService.requiresStoppedHorizonTransition(previous: nil, next: ordinary))
    }
}

extension CameraFeatureModelsTests {
    func testLOG11O1005HardwareBudgetCacheBoundsLongSessionsAndReusesKnownKey() {
        func key(_ index: Int) -> MultiPhotoHardwareBudgetKey {
            MultiPhotoHardwareBudgetKey(
                roles: [.backWide, .backTelephoto],
                deviceIDs: ["wide-camera", "tele-camera"],
                requestedPhotoDimensions: .init(width: 4032, height: 3024),
                maximumPhotoPixelCount: 12_192_768 + index,
                roleConfigurations: []
            )
        }
        var cache = MultiPhotoHardwareBudgetRejectionCache()
        for index in 0..<20 {
            cache.remember(key(index), cost: 2)
            XCTAssertLessThanOrEqual(cache.count, 16)
        }
        XCTAssertEqual(cache.count, 16)
        XCTAssertNil(cache[key(0)], "The oldest rejected configuration may be tried again after eviction")
        XCTAssertEqual(cache[key(4)], 2)
        XCTAssertEqual(cache[key(19)], 2)
        cache.remember(key(19), cost: 2.1)
        XCTAssertEqual(cache.count, 16, "Repeating an exact key must not evict another configuration")
        XCTAssertEqual(cache[key(4)], 2)
        XCTAssertEqual(cache[key(19)], 2.1)
    }

    func testLOG11O1005NativeRearThreeCaptureCacheReadback() async throws {
        let roles: [MultiCameraRole] = [.backUltraWide, .backWide, .backTelephoto]
        let dimensions = MultiPhotoDimensions(width: 4032, height: 3024)
        let maximumPixelCount = 12_192_768
        let eventLog = LOG11O1005CaptureEventLog()
        let service = MultiPhotoCaptureService(maxInMemoryBytes: 128 * 1024 * 1024)
        defer { service.clearHandlers() }
        service.eventHandler = { name, fields in eventLog.append(name: name, fields: fields) }

        var runs: [[String: Any]] = []
        let directory = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true).appendingPathComponent("LOG11O1005", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let readbackURL = directory.appendingPathComponent("multiphoto-native-readback.json")

        func writeReadback(status: String, reason: String? = nil, initialPlan: MultiPhotoCapturePlan? = nil) throws -> Data {
            var payload: [String: Any] = [
                "request_id": "LOG11O1005",
                "status": status,
                "requested_roles": roles.map(\.rawValue),
                "requested_photo_dimensions": ["width": dimensions.width, "height": dimensions.height],
                "maximum_photo_pixel_count": maximumPixelCount,
                "storage": "memory_only_no_photos_write",
                "error_count": runs.filter { $0["status"] as? String == "error" }.count,
                "runs": runs,
                "events": eventLog.snapshot().map { ["name": $0.name, "fields": $0.fields] },
                "runtime_error_event_count": eventLog.snapshot().filter { $0.name == "capture_session_runtime_error" }.count
            ]
            if let reason { payload["reason"] = reason }
            if let initialPlan {
                payload["initial_plan"] = [
                    "kind": initialPlan.kind.rawValue,
                    "strategy": initialPlan.strategy?.rawValue ?? "none",
                    "is_exact_simultaneous": initialPlan.isExactSimultaneous,
                    "reason": initialPlan.reason ?? "none",
                    "phases": initialPlan.phases.map { phase in
                        zip(phase.roles, phase.deviceIDs).map { "\($0.rawValue)=\($1)" }
                    }
                ]
            }
            let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: readbackURL, options: .atomic)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: UTType.json.identifier)
            attachment.name = "LOG11O1005-multiphoto-native-readback"
            attachment.lifetime = .keepAlways
            add(attachment)
            print("LOG11O1005 native readback: \(readbackURL.path)")
            return data
        }

        do {
            let authorization = AVCaptureDevice.authorizationStatus(for: .video)
            guard authorization == .authorized else {
                _ = try writeReadback(status: "skipped", reason: "camera_permission_\(authorization.rawValue)")
                throw XCTSkip("Camera permission is not already authorized; fixture does not request it.")
            }
            guard AVCaptureMultiCamSession.isMultiCamSupported else {
                _ = try writeReadback(status: "skipped", reason: "multicam_api_unsupported")
                throw XCTSkip("AVCaptureMultiCamSession is not supported on this device.")
            }
            let initialPlan = service.plan(for: roles)
            guard initialPlan.phases.contains(where: { $0.roles.count > 1 }) else {
                _ = try writeReadback(status: "skipped", reason: "rear_three_has_no_concurrent_capture_phase", initialPlan: initialPlan)
                throw XCTSkip("The device does not expose a concurrent rear-three capture plan.")
            }

            // RELPKG1005: cache reuse compares an identical capture graph.
            // Pin the fixture orientation; live horizon rotation can refresh
            // each role's angle between runs and legitimately change the key.
            await service.setVideoRotationAngle(
                90,
                physicalOrientation: .portrait,
                usesHorizonLevelRotation: false
            )

            for runIndex in 0..<3 {
                let eventStart = eventLog.snapshot().count
                let runStartedAt = ProcessInfo.processInfo.systemUptime
                do {
                    let staged = try await service.captureOriginals(
                        roles: roles,
                        requestedPhotoDimensions: dimensions,
                        maximumPhotoPixelCount: maximumPixelCount
                    )
                    let runEvents = Array(eventLog.snapshot().dropFirst(eventStart))
                    let assets = staged.take.assets.map { asset -> [String: Any] in
                        let data = staged.dataByAssetID[asset.id]
                        let source = data.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
                        let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }
                        return [
                            "role": asset.role.rawValue,
                            "device_id": asset.deviceID,
                            "asset_id": asset.id,
                            "bytes": data?.count ?? 0,
                            "uti": source.flatMap(CGImageSourceGetType) as String? ?? "unavailable",
                            "width": properties?[kCGImagePropertyPixelWidth] ?? 0,
                            "height": properties?[kCGImagePropertyPixelHeight] ?? 0
                        ]
                    }
                    let plan = staged.take.plan
                    runs.append([
                        "run": runIndex + 1,
                        "status": "captured",
                        "elapsed_seconds": ProcessInfo.processInfo.systemUptime - runStartedAt,
                        "plan_kind": plan.kind.rawValue,
                        "strategy": plan.strategy?.rawValue ?? "none",
                        "is_exact_simultaneous": plan.isExactSimultaneous,
                        "phases": plan.phases.map { phase in
                            zip(phase.roles, phase.deviceIDs).map { "\($0.rawValue)=\($1)" }
                        },
                        "assets": assets,
                        "cache_hits": runEvents.filter { $0.name == "capture_hardware_budget_cache_hit" }.count,
                        "cache_misses": runEvents.filter { $0.name == "capture_hardware_budget_cache_miss" }.count,
                        "budget_rejections": runEvents.filter { $0.name == "capture_hardware_budget_rejection_cached" }.count,
                        "sequential_fallbacks": runEvents.filter { $0.name == "capture_sequential_fallback" }.count,
                        "errors": []
                    ])
                    XCTAssertEqual(Set(staged.take.assets.map(\.role)), Set(roles), "Run \(runIndex + 1) must return each requested original.")
                    XCTAssertEqual(staged.take.assets.count, roles.count)
                    if plan.kind == .sequential || plan.strategy?.rawValue == "sequential" {
                        XCTAssertFalse(plan.isExactSimultaneous, "A sequential fallback must not be reported as simultaneous.")
                    }
                } catch {
                    let runEvents = Array(eventLog.snapshot().dropFirst(eventStart))
                    runs.append([
                        "run": runIndex + 1,
                        "status": "error",
                        "elapsed_seconds": ProcessInfo.processInfo.systemUptime - runStartedAt,
                        "error": error.localizedDescription,
                        "error_domain": (error as NSError).domain,
                        "error_code": (error as NSError).code,
                        "cache_hits": runEvents.filter { $0.name == "capture_hardware_budget_cache_hit" }.count,
                        "cache_misses": runEvents.filter { $0.name == "capture_hardware_budget_cache_miss" }.count,
                        "budget_rejections": runEvents.filter { $0.name == "capture_hardware_budget_rejection_cached" }.count,
                        "sequential_fallbacks": runEvents.filter { $0.name == "capture_sequential_fallback" }.count,
                        "errors": [error.localizedDescription]
                    ])
                }
            }
            if let firstRejectedRun = runs.first(where: { ($0["budget_rejections"] as? Int ?? 0) > 0 })?["run"] as? Int {
                for run in runs where (run["run"] as? Int ?? 0) > firstRejectedRun {
                    XCTAssertGreaterThan(run["cache_hits"] as? Int ?? 0, 0,
                        "Once this exact concurrent configuration is rejected, later identical runs must hit the cache.")
                    XCTAssertEqual(run["budget_rejections"] as? Int ?? 0, 0,
                        "A cached configuration must not be committed and rejected again.")
                }
            }
            XCTAssertEqual(runs.filter { $0["status"] as? String == "captured" }.count, 3,
                "All three same-request native captures must return originals; inspect the readback on failure.")
            // LOG11O1005: XCTest assertions may fail without throwing. The
            // readback describes execution; xcresult determines test success.
            _ = try writeReadback(status: "execution_finished", initialPlan: initialPlan)
            try await service.stop()
        } catch {
            try? await service.stop()
            throw error
        }
    }

    func testLOG11O1005HardwareBudgetCacheKeyScopesConcurrentGraphAndCaptureGeometry() throws {
        let roles: [MultiCameraRole] = [.backUltraWide, .backWide, .backTelephoto]
        let deviceIDs = ["uw-camera", "wide-camera", "tele-camera"]
        let requested = MultiPhotoDimensions(width: 4032, height: 3024)
        let roleConfigurations = zip(roles, deviceIDs).map { role, deviceID in
            MultiPhotoHardwareBudgetRoleConfiguration(
                role: role,
                deviceID: deviceID,
                requestedDimensionsOverride: nil,
                effectiveRequestedDimensions: requested,
                maximumPixelCountOverride: nil,
                effectiveMaximumPixelCount: 12_192_768,
                selectedVideoWidth: 1920,
                selectedVideoHeight: 1080,
                selectedVideoMediaSubtype: 875704422,
                selectedVideoFormatIndex: 4,
                supportedFrameRateRanges: [MultiPhotoFrameRateRange(minimumFPS: 1, maximumFPS: 60)],
                configuredFrameRate: 30,
                captureRotationDegrees: 90,
                supportedPhotoDimensions: [requested],
                selectedPhotoDimensions: requested
            )
        }
        let base = MultiPhotoHardwareBudgetKey(
            roles: roles,
            deviceIDs: deviceIDs,
            requestedPhotoDimensions: requested,
            maximumPhotoPixelCount: 12_192_768,
            roleConfigurations: roleConfigurations
        )

        XCTAssertTrue(Set([base]).contains(base))
        XCTAssertFalse(Set([base]).contains(MultiPhotoHardwareBudgetKey(
            roles: roles,
            deviceIDs: deviceIDs,
            requestedPhotoDimensions: MultiPhotoDimensions(width: 3840, height: 2160),
            maximumPhotoPixelCount: 12_192_768,
            roleConfigurations: roleConfigurations
        )))
        XCTAssertFalse(Set([base]).contains(MultiPhotoHardwareBudgetKey(
            roles: roles,
            deviceIDs: deviceIDs,
            requestedPhotoDimensions: requested,
            maximumPhotoPixelCount: 8_294_400,
            roleConfigurations: roleConfigurations
        )))
        XCTAssertFalse(Set([base]).contains(MultiPhotoHardwareBudgetKey(
            roles: roles,
            deviceIDs: ["replacement-camera", deviceIDs[1], deviceIDs[2]],
            requestedPhotoDimensions: requested,
            maximumPhotoPixelCount: 12_192_768,
            roleConfigurations: roleConfigurations
        )))
        XCTAssertFalse(Set([base]).contains(MultiPhotoHardwareBudgetKey(
            roles: Array(roles.reversed()),
            deviceIDs: Array(deviceIDs.reversed()),
            requestedPhotoDimensions: requested,
            maximumPhotoPixelCount: 12_192_768,
            roleConfigurations: Array(roleConfigurations.reversed())
        )))
        XCTAssertFalse(Set([base]).contains(MultiPhotoHardwareBudgetKey(
            roles: roles,
            deviceIDs: deviceIDs,
            requestedPhotoDimensions: requested,
            maximumPhotoPixelCount: 12_192_768,
            roleConfigurations: roleConfigurations.enumerated().map { index, config in
                guard index == 0 else { return config }
                return MultiPhotoHardwareBudgetRoleConfiguration(
                    role: config.role,
                    deviceID: config.deviceID,
                    requestedDimensionsOverride: MultiPhotoDimensions(width: 3840, height: 2160),
                    effectiveRequestedDimensions: MultiPhotoDimensions(width: 3840, height: 2160),
                    maximumPixelCountOverride: 8_294_400,
                    effectiveMaximumPixelCount: 8_294_400,
                    selectedVideoWidth: config.selectedVideoWidth,
                    selectedVideoHeight: config.selectedVideoHeight,
                    selectedVideoMediaSubtype: config.selectedVideoMediaSubtype,
                    selectedVideoFormatIndex: config.selectedVideoFormatIndex,
                    supportedFrameRateRanges: config.supportedFrameRateRanges,
                    configuredFrameRate: config.configuredFrameRate,
                    captureRotationDegrees: config.captureRotationDegrees,
                    supportedPhotoDimensions: config.supportedPhotoDimensions,
                    selectedPhotoDimensions: config.selectedPhotoDimensions
                )
            }
        )))
        XCTAssertFalse(Set([base]).contains(MultiPhotoHardwareBudgetKey(
            roles: roles,
            deviceIDs: deviceIDs,
            requestedPhotoDimensions: requested,
            maximumPhotoPixelCount: 12_192_768,
            roleConfigurations: roleConfigurations.enumerated().map { index, config in
                guard index == 0 else { return config }
                return MultiPhotoHardwareBudgetRoleConfiguration(
                    role: config.role,
                    deviceID: config.deviceID,
                    requestedDimensionsOverride: config.requestedDimensionsOverride,
                    effectiveRequestedDimensions: config.effectiveRequestedDimensions,
                    maximumPixelCountOverride: config.maximumPixelCountOverride,
                    effectiveMaximumPixelCount: config.effectiveMaximumPixelCount,
                    selectedVideoWidth: config.selectedVideoWidth,
                    selectedVideoHeight: config.selectedVideoHeight,
                    selectedVideoMediaSubtype: config.selectedVideoMediaSubtype,
                    selectedVideoFormatIndex: config.selectedVideoFormatIndex + 1,
                    supportedFrameRateRanges: config.supportedFrameRateRanges,
                    configuredFrameRate: config.configuredFrameRate,
                    captureRotationDegrees: config.captureRotationDegrees,
                    supportedPhotoDimensions: config.supportedPhotoDimensions,
                    selectedPhotoDimensions: config.selectedPhotoDimensions
                )
            }
        )))
        XCTAssertFalse(Set([base]).contains(MultiPhotoHardwareBudgetKey(
            roles: roles,
            deviceIDs: deviceIDs,
            requestedPhotoDimensions: requested,
            maximumPhotoPixelCount: 12_192_768,
            roleConfigurations: roleConfigurations.enumerated().map { index, config in
                guard index == 0 else { return config }
                return MultiPhotoHardwareBudgetRoleConfiguration(
                    role: config.role,
                    deviceID: config.deviceID,
                    requestedDimensionsOverride: config.requestedDimensionsOverride,
                    effectiveRequestedDimensions: config.effectiveRequestedDimensions,
                    maximumPixelCountOverride: config.maximumPixelCountOverride,
                    effectiveMaximumPixelCount: config.effectiveMaximumPixelCount,
                    selectedVideoWidth: 1280,
                    selectedVideoHeight: 720,
                    selectedVideoMediaSubtype: config.selectedVideoMediaSubtype,
                    selectedVideoFormatIndex: config.selectedVideoFormatIndex,
                    supportedFrameRateRanges: config.supportedFrameRateRanges,
                    configuredFrameRate: config.configuredFrameRate,
                    captureRotationDegrees: config.captureRotationDegrees,
                    supportedPhotoDimensions: config.supportedPhotoDimensions,
                    selectedPhotoDimensions: config.selectedPhotoDimensions
                )
            }
        )))
        XCTAssertFalse(Set([base]).contains(MultiPhotoHardwareBudgetKey(
            roles: roles,
            deviceIDs: deviceIDs,
            requestedPhotoDimensions: requested,
            maximumPhotoPixelCount: 12_192_768,
            roleConfigurations: roleConfigurations.enumerated().map { index, config in
                guard index == 0 else { return config }
                return MultiPhotoHardwareBudgetRoleConfiguration(
                    role: config.role,
                    deviceID: config.deviceID,
                    requestedDimensionsOverride: config.requestedDimensionsOverride,
                    effectiveRequestedDimensions: config.effectiveRequestedDimensions,
                    maximumPixelCountOverride: config.maximumPixelCountOverride,
                    effectiveMaximumPixelCount: config.effectiveMaximumPixelCount,
                    selectedVideoWidth: config.selectedVideoWidth,
                    selectedVideoHeight: config.selectedVideoHeight,
                    selectedVideoMediaSubtype: config.selectedVideoMediaSubtype,
                    selectedVideoFormatIndex: config.selectedVideoFormatIndex,
                    supportedFrameRateRanges: [MultiPhotoFrameRateRange(minimumFPS: 1, maximumFPS: 30)],
                    configuredFrameRate: config.configuredFrameRate,
                    captureRotationDegrees: config.captureRotationDegrees,
                    supportedPhotoDimensions: config.supportedPhotoDimensions,
                    selectedPhotoDimensions: config.selectedPhotoDimensions
                )
            }
        )))
    }

    func testLOG11O1005OnlyConcurrentHardwareOverageIsRememberedAndSplitsInRoleOrder() throws {
        let concurrent = MultiPhotoCapturePhase(
            roles: [.backWide, .backUltraWide, .backTelephoto],
            deviceIDs: ["wide", "ultra", "tele"]
        )
        XCTAssertTrue(MultiPhotoHardwareBudgetPolicy.shouldRemember(cost: 1.01, phase: concurrent))
        XCTAssertFalse(MultiPhotoHardwareBudgetPolicy.shouldRemember(cost: 1, phase: concurrent))
        XCTAssertFalse(MultiPhotoHardwareBudgetPolicy.shouldRemember(cost: 2, phase: MultiPhotoCapturePhase(
            roles: [.backWide],
            deviceIDs: ["wide"]
        )))

        let phases = try XCTUnwrap(MultiPhotoHardwareBudgetPolicy.sequentialPhases(for: concurrent))
        XCTAssertEqual(phases.map(\.roles), [[.backWide], [.backUltraWide], [.backTelephoto]])
        XCTAssertEqual(phases.map(\.deviceIDs), [["wide"], ["ultra"], ["tele"]])
        XCTAssertTrue(phases.allSatisfy { $0.roles.count == 1 && $0.deviceIDs.count == 1 })
    }
}

// PRVCRS1003: real AVFoundation binding runs on a capture executor; UIKit only
// issues requests. Camera-input tests use preview only and never press a shutter.
private actor PRVCRS1003PreviewExecutor {
    let runtime = SingleCameraSessionRuntime()
    var appliedOnMain = false
    var session: AVCaptureSession { runtime.session }

    func apply(_ reference: CameraNativePreviewLayerReference) -> SingleCameraNativePreviewBinding.Outcome {
        appliedOnMain = appliedOnMain || Thread.isMainThread
        return runtime.applyPreviewBinding(reference.binding, request: reference.request)
    }

    func replace() -> AVCaptureSession { runtime.recreateSessionPreservingFamily() }

    func prepareCamera() throws {
        let session = runtime.session
        let device = try XCTUnwrap(AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back))
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        XCTAssertTrue(session.canAddInput(input))
        session.addInput(input)
    }

    func start() -> Bool {
        runtime.startRunning()
        return runtime.session.isRunning
    }

    func finish() { runtime.tearDownActiveGraph() }
}

extension CameraFeatureModelsTests {
    @MainActor
    private func waitForPRVCRS1003(_ predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !predicate(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(predicate(), "Timed out waiting for a native preview binding/readback")
    }

    @MainActor
    func testPRVCRS1003UnconfiguredCurrentSessionIsRejectedByCaptureOwner() async {
        let service = CameraCaptureService()
        let binding = SingleCameraNativePreviewBinding(layer: AVCaptureVideoPreviewLayer())
        let request = binding.request(session: service.previewSessionIdentity)
        let outcome = await service.updatePreviewBinding(.init(binding: binding, request: request))
        XCTAssertEqual(outcome, .notReady)
        XCTAssertNil(binding.layer.session)
    }

    @MainActor
    func testPRVCRS1003DismantledViewCannotBeResurrectedByQueuedAttach() async throws {
        let executor = PRVCRS1003PreviewExecutor()
        let session = await executor.session
        let view = CameraPreviewView(frame: .zero)
        var requests: [CameraNativePreviewLayerReference] = []
        view.onBindingRequest = { reference in
            requests.append(reference)
            return .superseded // Hold application until the test delivers it explicitly.
        }
        view.configure(session: session, sensorDriver: nil, connectionGeneration: 1,
                       mirrored: false, rotationAngle: 90, usesHorizonLevelRotation: false)
        try await waitForPRVCRS1003 { !requests.isEmpty }
        let stale = try XCTUnwrap(requests.first)
        view.disconnect()
        let staleResult = await executor.apply(stale)
        XCTAssertEqual(staleResult, .superseded)
        XCTAssertNil(stale.layer.session)
        try await waitForPRVCRS1003 { requests.count == 2 }
        let detached = await executor.apply(requests[1])
        XCTAssertEqual(detached, .detached)
    }

    @MainActor
    func testPRVCRS1003ReorderedRequestsKeepLatestBindingAndWarmIdentity() async {
        let executor = PRVCRS1003PreviewExecutor()
        let session = await executor.session
        let binding = SingleCameraNativePreviewBinding(layer: AVCaptureVideoPreviewLayer())
        let first = CameraNativePreviewLayerReference(binding: binding, request: binding.request(session: session))
        let oldDetach = CameraNativePreviewLayerReference(binding: binding, request: binding.request(session: nil))
        let latest = CameraNativePreviewLayerReference(binding: binding, request: binding.request(session: session))
        let applied = await executor.apply(latest)
        let staleAttach = await executor.apply(first)
        let staleDetach = await executor.apply(oldDetach)
        XCTAssertEqual(applied, .attached)
        XCTAssertEqual(staleAttach, .superseded)
        XCTAssertEqual(staleDetach, .superseded)
        XCTAssertTrue(binding.layer.session === session)
        let connection = binding.layer.connection
        let warm = CameraNativePreviewLayerReference(binding: binding, request: binding.request(session: session))
        let unchanged = await executor.apply(warm)
        XCTAssertEqual(unchanged, .unchanged)
        XCTAssertTrue(binding.layer.connection === connection)
        let cleanup = CameraNativePreviewLayerReference(binding: binding, request: binding.request(session: nil))
        _ = await executor.apply(cleanup)
    }

    @MainActor
    func testPRVCRS1003SessionRetirementDetachesEveryViewAndRejectsOldIdentity() async {
        let executor = PRVCRS1003PreviewExecutor()
        let oldSession = await executor.session
        let bindings = (0..<2).map { _ in SingleCameraNativePreviewBinding(layer: AVCaptureVideoPreviewLayer()) }
        for binding in bindings {
            _ = await executor.apply(.init(binding: binding, request: binding.request(session: oldSession)))
        }
        let queued = CameraNativePreviewLayerReference(binding: bindings[0], request: bindings[0].request(session: oldSession))
        let newSession = await executor.replace()
        XCTAssertFalse(newSession === oldSession)
        for binding in bindings { XCTAssertNil(binding.layer.session) }
        let rejected = await executor.apply(queued)
        XCTAssertEqual(rejected, .retiredSession)
        XCTAssertNil(bindings[0].layer.session)
    }

    @MainActor
    func testPRVCRS1003DismantleReleasesRegistryLayerOwnership() async throws {
        let executor = PRVCRS1003PreviewExecutor()
        let session = await executor.session
        weak var releasedLayer: AVCaptureVideoPreviewLayer?
        weak var releasedView: CameraPreviewView?
        do {
            let view = CameraPreviewView(frame: .zero)
            releasedLayer = view.layer as? AVCaptureVideoPreviewLayer
            releasedView = view
            view.onBindingRequest = { await executor.apply($0) }
            view.configure(session: session, sensorDriver: nil, connectionGeneration: 1,
                           mirrored: false, rotationAngle: 90, usesHorizonLevelRotation: false)
            try await waitForPRVCRS1003 { releasedLayer?.session === session }
            view.disconnect()
        }
        try await waitForPRVCRS1003 { releasedLayer == nil && releasedView == nil }
    }

    @MainActor
    func testPRVCRS1003RunningCameraPreviewSurvivesRepeatedSessionRetirement() async throws {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            throw XCTSkip("Physical preview stress requires previously granted camera access; no prompt/shutter automation.")
        }
        let executor = PRVCRS1003PreviewExecutor()
        let binding = SingleCameraNativePreviewBinding(layer: AVCaptureVideoPreviewLayer())
        let began = ContinuousClock.now
        for _ in 0..<4 {
            try await executor.prepareCamera()
            let session = await executor.session
            let request = CameraNativePreviewLayerReference(binding: binding, request: binding.request(session: session))
            let applied = await executor.apply(request)
            XCTAssertEqual(applied, .attached)
            let running = await executor.start()
            XCTAssertTrue(running)
            try await waitForPRVCRS1003 { binding.layer.isPreviewing }
            let replacement = await executor.replace()
            XCTAssertNil(binding.layer.session, "Retire must detach before removing the camera input")
            XCTAssertFalse(replacement === session)
            let old = await executor.apply(request)
            XCTAssertEqual(old, .retiredSession)
        }
        await executor.finish()
        let onMain = await executor.appliedOnMain
        XCTAssertFalse(onMain)
        print("PRVCRS1003_PHYSICAL_PREVIEW cycles=4 runtime=\(began.duration(to: .now)) setter_main=\(onMain)")
    }
}

extension CameraFeatureModelsTests {
    @MainActor
    func testPRVCRS1003OlderViewportGenerationCannotRollbackOrCancelCurrentBinding() async throws {
        let executor = PRVCRS1003PreviewExecutor()
        let session = await executor.session
        let view = CameraPreviewView(frame: .zero)
        var delivered: [CameraNativePreviewLayerReference] = []
        view.onBindingRequest = { reference in
            delivered.append(reference)
            return await executor.apply(reference)
        }
        view.configure(session: session, sensorDriver: nil, connectionGeneration: 5,
                       mirrored: false, rotationAngle: 90, usesHorizonLevelRotation: false)
        view.configure(session: AVCaptureSession(), sensorDriver: nil, connectionGeneration: 4,
                       allowsSessionBinding: false, mirrored: true, rotationAngle: 180, usesHorizonLevelRotation: false)
        let layer = view.layer as! AVCaptureVideoPreviewLayer
        try await waitForPRVCRS1003 { layer.session === session }
        view.configure(session: AVCaptureSession(), sensorDriver: nil, connectionGeneration: 4,
                       mirrored: true, rotationAngle: 180, usesHorizonLevelRotation: false)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(delivered.count, 1, "A stale viewport must not enqueue a new session bind")
        XCTAssertTrue(layer.session === session)
        view.disconnect()
        try await waitForPRVCRS1003 { layer.session == nil }
    }

    @MainActor
    func testPRVCRS1003PreparingTransitionCancelsPendingRequestThenBindsReadyGeneration() async throws {
        let executor = PRVCRS1003PreviewExecutor()
        let session = await executor.session
        let view = CameraPreviewView(frame: .zero)
        var delivered: [CameraNativePreviewLayerReference] = []
        // 06d3833: a bind is requested after the preview's settle window, and a cancel inside that window sends
        // nothing. The first request is therefore held in flight (as the capture actor would hold it) so the
        // preparing transition cancels a pending request, which is what this test is about.
        var holdsFirstRequest = true
        view.onBindingRequest = { reference in
            delivered.append(reference)
            if delivered.count == 1 {
                while holdsFirstRequest { try? await Task.sleep(for: .milliseconds(5)) }
            }
            return .superseded
        }
        func configure(allowed: Bool, generation: Int) {
            view.configure(session: session, sensorDriver: nil, connectionGeneration: generation,
                           allowsSessionBinding: allowed, mirrored: false, rotationAngle: 90,
                           usesHorizonLevelRotation: false)
        }
        configure(allowed: true, generation: 1)
        try await waitForPRVCRS1003 { delivered.contains { $0.request.session != nil } }
        configure(allowed: false, generation: 2)
        holdsFirstRequest = false
        let staleRequest = try XCTUnwrap(delivered.first { $0.request.session != nil })
        let stale = await executor.apply(staleRequest)
        XCTAssertEqual(stale, .superseded)
        configure(allowed: true, generation: 2)
        try await waitForPRVCRS1003 { delivered.filter { $0.request.session != nil }.count == 2 }
        let readyRequest = try XCTUnwrap(delivered.last { $0.request.session != nil })
        let ready = await executor.apply(readyRequest)
        XCTAssertEqual(ready, .attached)
        XCTAssertTrue((view.layer as! AVCaptureVideoPreviewLayer).session === session)
        view.disconnect()
        try await waitForPRVCRS1003 { delivered.last?.request.session == nil }
        _ = await executor.apply(try XCTUnwrap(delivered.last))
    }
}

private actor PRVCRS1003PreviewCompletionGate {
    private var continuation: CheckedContinuation<Void, Never>?
    func wait() async { await withCheckedContinuation { continuation = $0 } }
    func release() { continuation?.resume(); continuation = nil }
}

extension CameraFeatureModelsTests {
    @MainActor
    func testPRVCRS1003CancellationAfterActorAttachDrainsBeforeUICompletion() async throws {
        let executor = PRVCRS1003PreviewExecutor()
        let gate = PRVCRS1003PreviewCompletionGate()
        let session = await executor.session
        let view = CameraPreviewView(frame: .zero)
        view.onBindingRequest = { reference in
            let outcome = await executor.apply(reference)
            if reference.request.session != nil { await gate.wait() }
            return outcome
        }
        view.configure(session: session, sensorDriver: nil, connectionGeneration: 1,
                       mirrored: false, rotationAngle: 90, usesHorizonLevelRotation: false)
        let layer = view.layer as! AVCaptureVideoPreviewLayer
        try await waitForPRVCRS1003 { layer.session === session }
        // The actor has registered the attachment, but its UI completion is
        // deliberately blocked. Cancellation must still enqueue a nil command.
        view.configure(session: session, sensorDriver: nil, connectionGeneration: 2,
                       allowsSessionBinding: false, mirrored: false, rotationAngle: 90,
                       usesHorizonLevelRotation: false)
        try await waitForPRVCRS1003 { layer.session == nil }
        await gate.release()
        view.disconnect()
        try await waitForPRVCRS1003 { layer.session == nil }
    }
}

// IP11V1013A: recording routes that already own samples stay unchanged.
extension CameraFeatureModelsTests {
    func testIP11V1013ASharedHighRateMovieDataPreservesOtherRecordingRoutes() {
        func shared(mode: CameraMode = .video,
                    horizon: Bool = false, interval: Double = 0,
                    fps: Double = 60) -> Bool {
            VideoModeStabilizationPolicy.requiresSharedHighRateMovieData(
                mode: mode,
                horizonLockEnabled: horizon, timeLapseIntervalSeconds: interval, requestedFPS: fps)
        }
        XCTAssertTrue(shared()); XCTAssertTrue(shared(fps: 240))
        XCTAssertTrue(shared(fps: 0)); XCTAssertFalse(shared(fps: -1))
        XCTAssertFalse(shared(fps: 30))
        XCTAssertFalse(shared(horizon: true)); XCTAssertFalse(shared(interval: 1))
        XCTAssertFalse(shared(mode: .cinematic))
        XCTAssertFalse(shared(fps: .nan))
        XCTAssertTrue(VideoModeStabilizationPolicy.requiresSharedHighRateMovieData(mode: .video,
            horizonLockEnabled: false, timeLapseIntervalSeconds: 0,
            requestedFPS: 30, requestedWidth: 4032, requestedHeight: 3024))
        XCTAssertFalse(VideoModeStabilizationPolicy.requiresSharedHighRateMovieData(mode: .video,
            horizonLockEnabled: false, timeLapseIntervalSeconds: 0,
            requestedFPS: 30, requestedWidth: 3840, requestedHeight: 2160))
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video; settings.includeAudio = true
        let original = CaptureGraphDescriptor.forSettings(settings)
        let sharedGraph = CaptureGraphDescriptor.forSettings(settings, sharesMovieData: true)
        XCTAssertFalse(sharedGraph.movieOutput); XCTAssertTrue(sharedGraph.videoDataOutput)
        XCTAssertEqual(sharedGraph.photoOutput, original.photoOutput)
        XCTAssertEqual(sharedGraph.audioInput, original.audioInput)
        XCTAssertEqual(sharedGraph.mode, original.mode)

    }
}

// OISAU1014A: source gaps add held frames on the same real-time axis.
extension CameraFeatureModelsTests {
    func testOISAU1014ARegularPacingHandlesCadenceJitterStillGapAndReset() throws {
        for rate in [30.0, 60.0] {
            var pacing = try XCTUnwrap(RegularVideoFramePacing(frameRate: rate))
            for index in 0..<20 {
                let seconds = Double(index) / rate
                guard case .emit(_, let held, let current) = pacing.plan(sourceSeconds: seconds + (index.isMultiple(of: 2) ? 0 : 0.0001)) else {
                    XCTFail("Valid source cadence was rejected"); return
                }
                XCTAssertEqual(held, 0)
                XCTAssertEqual(current, seconds, accuracy: 0.00001)
            }
            let afterGap = 26.0 / rate
            guard case .emit(let start, let held, let current) = pacing.plan(sourceSeconds: afterGap) else {
                XCTFail("A short still-capture gap must keep the real timeline"); return
            }
            XCTAssertEqual(start, 20 / rate, accuracy: 0.00001)
            XCTAssertEqual(held, 6)
            XCTAssertEqual(current, afterGap, accuracy: 0.00001)
            pacing.reset()
            guard case .emit(_, let afterResetHolds, let resumed) = pacing.plan(sourceSeconds: 100) else { return XCTFail("Reset failed") }
            XCTAssertEqual(afterResetHolds, 0)
            XCTAssertEqual(resumed, 100)
        }
    }

    func testOISAU1014ARegularPacingRejectsInvalidAndLongSourceGaps() throws {
        XCTAssertNil(RegularVideoFramePacing(frameRate: 0))
        XCTAssertNil(RegularVideoFramePacing(frameRate: .nan))
        var pacing = try XCTUnwrap(RegularVideoFramePacing(frameRate: 60))
        XCTAssertEqual(pacing.plan(sourceSeconds: .nan), .invalid)
        _ = pacing.plan(sourceSeconds: 10)
        XCTAssertEqual(pacing.plan(sourceSeconds: 10), .skip)
        // AUDIT1113 (A4): a pause longer than the limit no longer fails the take; recording resumes at the
        // frame's own time and the movie keeps the gap.
        guard case .resume(let gapSeconds, let current) = pacing.plan(sourceSeconds: 20) else {
            return XCTFail("A long source gap must resume, not invalidate the take")
        }
        XCTAssertEqual(current, 20)
        XCTAssertEqual(gapSeconds, 10 - 1.0 / 60, accuracy: 1e-6)
        var extreme = try XCTUnwrap(RegularVideoFramePacing(frameRate: Double.greatestFiniteMagnitude))
        _ = extreme.plan(sourceSeconds: 0)
        XCTAssertEqual(extreme.plan(sourceSeconds: 1), .invalid)
    }

    /// LIDAR1025: the depth monitor follows the device, not the camera side. The rear substitutes
    /// its LiDAR camera so any rear lens runs; the front has no substitute, so only a lens that
    /// exposes depth formats (front TrueDepth) counts.
    func testLIDAR1025DepthMonitorDeviceFollowsTheActiveLensOnTheFront() {
        var capability = CaptureCapability()
        capability.hasRearLiDARDepthDevice = true
        capability.lenses = [
            CameraLens(id: "rear-wide", position: .back, kind: .wide, localizedName: "Back Wide",
                       supportsDepth: false),
            CameraLens(id: "front-truedepth", position: .front, kind: .wide,
                       localizedName: "Front TrueDepth", supportsDepth: true),
            CameraLens(id: "front-ultrawide", position: .front, kind: .ultraWide,
                       localizedName: "Front Ultra Wide", supportsDepth: false)
        ]

        XCTAssertTrue(capability.hasDepthMonitorDevice(at: .back, lensID: "rear-wide"),
                      "The rear substitutes its LiDAR camera for the wide lens")
        XCTAssertTrue(capability.hasDepthMonitorDevice(at: .front, lensID: "front-truedepth"))
        XCTAssertFalse(capability.hasDepthMonitorDevice(at: .front, lensID: "front-ultrawide"))
        XCTAssertTrue(capability.hasDepthMonitorDevice(at: .front, lensID: nil),
                      "Auto uses the depth-capable front wide")

        capability.hasRearLiDARDepthDevice = false
        XCTAssertFalse(capability.hasDepthMonitorDevice(at: .back, lensID: nil),
                       "An iPhone 11 Pro rear has no depth device")

        capability.lenses = []
        capability.supportsDepth = true
        XCTAssertTrue(capability.hasDepthMonitorDevice(at: .front, lensID: nil),
                      "Before the lens catalog lands, answer for the device")
    }

    /// LIDAR1025A: `depthMonitorDeviceSubstitute` refuses an explicit ultra wide/tele rear lens and
    /// any zoom at or past 1.95x, so those rear cases must read unsupported. The iPhone 18 Pro Max
    /// logged `preview_depth_output_unavailable` ("Back Ultra Wide Camera has no depth sensor") on
    /// the 0.5x preset while the toggle still said on, and the panel froze on its last sample.
    func testLIDAR1025ARearDepthMonitorFollowsTheSubstitutesLensRule() {
        var capability = CaptureCapability()
        capability.hasRearLiDARDepthDevice = true
        capability.lenses = [
            CameraLens(id: "rear-virtual", position: .back, kind: .triple,
                       localizedName: "Back Triple", supportsDepth: false,
                       isVirtualDevice: true),
            CameraLens(id: "rear-wide", position: .back, kind: .wide,
                       localizedName: "Back Wide", supportsDepth: false),
            CameraLens(id: "rear-ultrawide", position: .back, kind: .ultraWide,
                       localizedName: "Back Ultra Wide", supportsDepth: false,
                       nativeZoomFactor: 0.5),
            CameraLens(id: "rear-tele", position: .back, kind: .telephoto,
                       localizedName: "Back Telephoto", supportsDepth: false,
                       nativeZoomFactor: 5)
        ]

        XCTAssertTrue(capability.hasDepthMonitorDevice(at: .back, lensID: "rear-virtual"))
        XCTAssertTrue(capability.hasDepthMonitorDevice(at: .back, lensID: "rear-wide"))
        XCTAssertTrue(capability.hasDepthMonitorDevice(at: .back, lensID: nil),
                      "Auto on the rear resolves to the wide/virtual lens")
        XCTAssertFalse(capability.hasDepthMonitorDevice(at: .back, lensID: "rear-ultrawide"),
                       "The substitute keeps the ultra wide device, which has no depth format")
        XCTAssertFalse(capability.hasDepthMonitorDevice(at: .back, lensID: "rear-tele"))
        XCTAssertFalse(capability.hasDepthMonitorDevice(at: .back, lensID: "rear-wide", zoomFactor: 2),
                       "1.95x and past it drops the substitute")
        XCTAssertTrue(capability.hasDepthMonitorDevice(at: .back, lensID: "rear-wide", zoomFactor: 1.9))

        // The front ignores the zoom: it has no substitute to lose.
        capability.lenses.append(
            CameraLens(id: "front-truedepth", position: .front, kind: .wide,
                       localizedName: "Front TrueDepth", supportsDepth: true))
        XCTAssertTrue(capability.hasDepthMonitorDevice(at: .front, lensID: "front-truedepth",
                                                       zoomFactor: 3))
    }

    func testAIRNAME1107ProductNameDropsOwnerName() {
        XCTAssertEqual(AirPodsTrackRecorder.productName(fromPortName: "Marie's AirPods Pro"), "AirPods Pro")
        XCTAssertEqual(AirPodsTrackRecorder.productName(fromPortName: "AirPods de Marie"), "AirPods")
        XCTAssertEqual(AirPodsTrackRecorder.productName(fromPortName: "AirPods Pro von Max"), "AirPods Pro")
        XCTAssertEqual(AirPodsTrackRecorder.productName(fromPortName: "민수의 AirPods Max"), "AirPods Max")
        XCTAssertEqual(AirPodsTrackRecorder.productName(fromPortName: "Powerbeats Pro 2"), "Powerbeats Pro")
        XCTAssertEqual(AirPodsTrackRecorder.productName(fromPortName: "Jane's Speaker"), "bluetooth")
    }
}

/// AUDIT1113 (C3): a declined microphone records the take without sound and leaves the stored settings alone.
final class RecordingMicrophoneSettingsTests: XCTestCase {
    func testDeclinedMicrophoneSilencesOnlyTheTakeSnapshot() {
        for mode in [CameraMode.video, .cinematic, .slowMotion, .dualCapture, .dualAspect, .creator] {
            var stored = ShotGuideCaptureSettings.default
            stored.mode = mode
            stored.enforceAudioPolicy()
            XCTAssertTrue(stored.includeAudio, "\(mode)")
            for microphone in [HardwareAuthorizationState.denied, .restricted] {
                let plan = RecordingMicrophonePolicy.plan(audioPlanned: stored.includeAudio, microphone: microphone)
                let take = stored.enforcingAudioPolicy().applyingRecordingAudioPlan(plan)
                XCTAssertFalse(take.includeAudio, "\(mode) \(microphone)")
                XCTAssertTrue(stored.includeAudio, "the stored preference is untouched")
                XCTAssertEqual(plan.startNotice, RecordingMicrophonePolicy.microphoneUnavailableNotice)
                // `enforceAudioPolicy` re-applied later would turn sound back on; the plan is applied after it.
                XCTAssertTrue(take.enforcingAudioPolicy().includeAudio)
            }
            let granted = RecordingMicrophonePolicy.plan(audioPlanned: stored.includeAudio, microphone: .authorized)
            XCTAssertTrue(stored.applyingRecordingAudioPlan(granted).includeAudio)
            XCTAssertNil(granted.startNotice)
        }
    }

    func testTimeLapseIsUnchangedByThePermission() {
        var stored = ShotGuideCaptureSettings.default
        stored.mode = .timeLapse
        stored.enforceAudioPolicy()
        let plan = RecordingMicrophonePolicy.plan(audioPlanned: stored.includeAudio, microphone: .denied)
        XCTAssertFalse(plan.silentBecauseMicrophoneUnavailable)
        XCTAssertNil(plan.startNotice)
        XCTAssertEqual(stored.applyingRecordingAudioPlan(plan), stored)
    }

    // CODEREV1107 G5-15: turning HDR on keeps 1080p30 when HDR offers it, else the nearest offered format.
    func testG515HDRKeepsChosenFormatOrFallsToNearest() {
        func option(_ w: Int, _ h: Int, _ fps: Double) -> DualCaptureVideoOption {
            DualCaptureVideoOption(resolution: CaptureVideoResolution(width: w, height: h), frameRate: fps, width: w, height: h)
        }
        let chosen = CaptureVideoResolution(width: 1920, height: 1080)
        let hdrOptions = [option(3840, 2160, 60), option(1920, 1080, 30), option(1920, 1080, 60)]
        let kept = VideoCombinationFormatPolicy.nearestOption(to: chosen, frameRate: 30, aspect: .sixteenByNine, in: hdrOptions)
        XCTAssertEqual(kept, option(1920, 1080, 30))
        let limited = [option(3840, 2160, 60), option(1920, 1080, 60)]
        XCTAssertEqual(VideoCombinationFormatPolicy.nearestOption(to: chosen, frameRate: 30, aspect: .sixteenByNine, in: limited),
                       option(1920, 1080, 60))
        let only4K = [option(3840, 2160, 24), option(3840, 2160, 60)]
        XCTAssertEqual(VideoCombinationFormatPolicy.nearestOption(to: chosen, frameRate: 30, aspect: .sixteenByNine, in: only4K),
                       option(3840, 2160, 24))
        XCTAssertNil(VideoCombinationFormatPolicy.nearestOption(to: chosen, frameRate: 30, aspect: .sixteenByNine, in: []))
    }
}
