import CameraCore
import CameraMediaProcessing
import LUTKit
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers
import XCTest
import UIKit
@testable import ShotGuide

final class DeferredPhotoProcessingTests: XCTestCase {
    private final class DeferredPhotoWriterCalls {
        var created: [[DeferredPhotoSaveItem]] = []
        var saved: [[String]] = []
    }

    // PHAPQ01010: the user removed failed queue jobs; read the exact saved assets without restoring them.
    @MainActor
    func testPHAPQ01010UserDeletedQueueJobsKeepSavedPhotosOriginals() throws {
        guard let value = ProcessInfo.processInfo.environment["SHOTGUIDE_PHAPQ_ORIGINAL_IDS"] else {
            throw XCTSkip("Only reads the specifically preserved original PhotoKit identifiers")
        }
        let authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(authorization == .authorized || authorization == .limited,
            "Existing Photos read permission is required; never request a new permission in this test")
        let identifiers = value.split(separator: ",").map(String.init)
        XCTAssertEqual(identifiers.count, 21)
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        var found: [String] = []
        assets.enumerateObjects { asset, _, _ in found.append(asset.localIdentifier) }
        XCTAssertEqual(Set(found), Set(identifiers))
        let documents = try FileManager.default.url(for: .documentDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true)
        let directory = documents.appendingPathComponent("PHAPQ01010", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let report: [String: Any] = ["requested_count": identifiers.count, "found_count": found.count,
            "identifiers_match": Set(found) == Set(identifiers), "photos_write_requests": 0,
            "photos_delete_requests": 0, "queue_restore_requests": 0]
        try JSONSerialization.data(withJSONObject: report, options: .sortedKeys)
            .write(to: directory.appendingPathComponent("photos-original-readback.json"), options: .atomic)
    }

    // PHAPQ01010: an immutable capture mismatch stays visible without changing its journal or originals.
    @MainActor
    func testPHAPQ01010TimestampMismatchDoesNotRetryOrRewriteOriginals() async throws {
        let processing = DeferredPhotoProcessing()
        let data = makeTestImageData()
        let id = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(kind: .photo, data: data, mode: .photo),
            lutCube: LUTCatalog.identity3D(size: 2), intensity: 0, codec: .jpeg,
            backgroundOnly: false, metadataSnapshot: nil, saveToPhotos: false)
        defer { removeJobDirectory(id) }
        let directory = try jobDirectory(id)
        let journal = directory.appendingPathComponent("manifest.json")
        var manifest = try readManifest(id)
        manifest["kind"] = "multiPhoto"
        manifest["stage"] = "blocked"
        manifest["failures"] = ["composition": "composition_blocked: strategy=threeSimultaneous, reason=measured_pts_delta_exceeded_50ms"]
        let originalPath = try XCTUnwrap((manifest["originalFiles"] as? [String: String])?["original"])
        let journalData = try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys)
        try journalData.write(to: journal, options: .atomic)
        let snapshot = await processing.queueSnapshot()
        let item = try XCTUnwrap(snapshot.first { $0.id == "photo:" + id })
        XCTAssertFalse(item.canStart)
        XCTAssertFalse(item.canRetry)
        XCTAssertFalse(item.completed)
        XCTAssertTrue(item.canDelete)
        XCTAssertEqual(item.reason, String(localized: "Photos were captured more than 50 ms apart. Originals are preserved. Capture again to compose."))
        for mode in [CaptureProcessingQueue.RunMode.manual, .automaticRetry, .priorityRecovery, .background] {
            let result = try await processing.runQueueJob(id, mode: mode)
            XCTAssertFalse(result)
        }
        try await processing.retryQueueJob(id)
        let queue = CaptureProcessingQueue(orderURL: directory.appendingPathComponent("test-order.json"),
            inventory: { [item] }, runner: { _, _ in
                XCTFail("An immutable mismatch must not be dispatched")
                return false
            })
        let backgroundComplete = await queue.runPending(mode: .background)
        let retryComplete = await queue.runPending(mode: .automaticRetry)
        XCTAssertFalse(backgroundComplete)
        XCTAssertFalse(retryComplete)
        XCTAssertEqual(try Data(contentsOf: journal), journalData)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(originalPath)), data)
    }

    @MainActor
    func testPHAPQ01010ExistingTimestampMismatchQueueReadbackPreservesSavedOriginals() async throws {
        guard let value = ProcessInfo.processInfo.environment["SHOTGUIDE_PHAPQ_RETAKE_IDS"] else {
            throw XCTSkip("Only reads the specifically inventoried affected jobs")
        }
        let ids = value.split(separator: ",").map(String.init)
        XCTAssertEqual(ids.count, 7)
        let snapshot = await DeferredPhotoProcessing.shared.queueSnapshot()
        // A user can remove failed jobs while this read-only validation is pending.
        // Record that state and recent queue events; never restore or recreate the jobs.
        let missing = try ids.filter {
            let path = try jobDirectory($0).appendingPathComponent("manifest.json").path
            return !FileManager.default.fileExists(atPath: path)
        }
        let support = try FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: false)
        let log = support.appendingPathComponent("ShotGuide/Diagnostics/camera-latest.jsonl")
        let handle = try FileHandle(forReadingFrom: log)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        try handle.seek(toOffset: end > 1_048_576 ? end - 1_048_576 : 0)
        let tail = try handle.readToEnd() ?? Data()
        let rows = String(decoding: tail, as: UTF8.self).split(separator: "\n").compactMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }
        let events = rows.filter {
            guard let event = $0["event"] as? String else { return false }
            return event == "processing_queue_job_deleted" || event == "processing_queue_auto_retry"
                || event.hasPrefix("deferred_photo_")
        }.map { row -> [String: Any] in
            let fields = row["fields"] as? [String: Any] ?? [:]
            return ["timestamp": row["timestamp"] ?? "unavailable",
                "event": row["event"] ?? "unavailable",
                "fields": fields.filter { ["kind", "job", "take_id", "stage", "reason", "attempt", "originals_saved"].contains($0.key) }]
        }
        let report: [String: Any] = ["requested_jobs": ids, "missing_jobs": missing,
            "last_log_timestamp": rows.last?["timestamp"] ?? "unavailable",
            "queue_events": events, "photos_write_requests": 0]
        let documents = try FileManager.default.url(for: .documentDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true)
        let reportDirectory = documents.appendingPathComponent("PHAPQ01010", isDirectory: true)
        try FileManager.default.createDirectory(at: reportDirectory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
            .write(to: reportDirectory.appendingPathComponent("queue-readback.json"), options: .atomic)
        guard missing.isEmpty else {
            throw XCTSkip("Inventoried failed jobs are no longer present; see PHAPQ01010/queue-readback.json")
        }
        var originalCount = 0
        for id in ids {
            let journal = try jobDirectory(id).appendingPathComponent("manifest.json")
            let before = try Data(contentsOf: journal)
            let manifest = try readManifest(id)
            let item = try XCTUnwrap(snapshot.first { $0.id == "photo:" + id })
            XCTAssertFalse(item.canStart)
            XCTAssertFalse(item.canRetry)
            XCTAssertFalse(item.completed)
            XCTAssertTrue(item.originalsSaved)
            XCTAssertEqual(item.reason, String(localized: "Photos were captured more than 50 ms apart. Originals are preserved. Capture again to compose."))
            let files = try XCTUnwrap(manifest["originalFiles"] as? [String: String])
            let identifiers = try XCTUnwrap(manifest["originalPhotoLibraryIdentifiers"] as? [String: String])
            XCTAssertEqual(Set(files.keys), Set(identifiers.keys))
            XCTAssertEqual(files.count, 3)
            originalCount += files.count
            for path in files.values {
                let size = try FileManager.default.attributesOfItem(atPath: jobDirectory(id).appendingPathComponent(path).path)[.size] as? NSNumber
                XCTAssertGreaterThan(try XCTUnwrap(size).intValue, 0)
            }
            XCTAssertEqual(try Data(contentsOf: journal), before)
        }
        XCTAssertEqual(originalCount, 21)
    }

    // PHAPQ01010: a subject-free scene completes without leaving a failed aperture job.
    @MainActor
    func testPHAPQ01010SubjectFreePhotoCompletesAndRepeatedProcessingKeepsCheckpoint() async throws {
        let processing = DeferredPhotoProcessing()
        let context = CIContext(options: [.cacheIntermediates: false])
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let source = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5))
            .cropped(to: CGRect(x: 0, y: 0, width: 256, height: 256))
        let data = try XCTUnwrap(context.jpegRepresentation(of: source, colorSpace: colorSpace, options: [:]))
        let id = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(kind: .photo, data: data, mode: .photo),
            lutCube: LUTCatalog.identity3D(size: 2), intensity: 0, codec: .jpeg,
            backgroundOnly: false, metadataSnapshot: CaptureMetadataSnapshot.current(location: nil),
            storagePolicy: .originalAndProcessed, saveToPhotos: false, softwareApertureFNumber: 1.4)
        defer { removeJobDirectory(id) }
        _ = try await processing.processPriority(takeID: id)
        let first = try readManifest(id)
        XCTAssertEqual(first["stage"] as? String, "completed")
        XCTAssertTrue((first["failures"] as? [String: String] ?? [:]).isEmpty)
        let originalPath = try XCTUnwrap((first["originalFiles"] as? [String: String])?["original"])
        XCTAssertEqual(try Data(contentsOf: jobDirectory(id).appendingPathComponent(originalPath)), data)
        let path = try XCTUnwrap((first["derivativeFiles"] as? [String: String])?["processed"])
        let processed = try Data(contentsOf: jobDirectory(id).appendingPathComponent(path))
        XCTAssertNotNil(processed.range(of: Data("subject_unavailable".utf8)))
        _ = try await processing.processPriority(takeID: id)
        XCTAssertEqual((try readManifest(id))["derivativeFiles"] as? [String: String], first["derivativeFiles"] as? [String: String])
        XCTAssertEqual(try Data(contentsOf: jobDirectory(id).appendingPathComponent(path)), processed)
        let remaining = await processing.queueSnapshot()
        XCTAssertFalse(remaining.contains { $0.id == "photo:" + id })
    }

    @MainActor
    func testPORTRA1003PhotoApertureOnlyRetainsProcessedCheckpoint() async throws {
        let processing = DeferredPhotoProcessing()
        let data = try makeSyntheticJPEG()
        let id = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(kind: .photo, data: data, mode: .photo,
                photoPayload: PhotoCapturePayload(imageData: data, portraitEffectsMatte: makePersonMattePNG())),
            lutCube: LUTCatalog.identity3D(size: 2), intensity: 0, codec: .jpeg,
            backgroundOnly: false, metadataSnapshot: CaptureMetadataSnapshot.current(location: nil),
            storagePolicy: .originalAndProcessed, saveToPhotos: false, softwareApertureFNumber: 2.8
        )
        defer { removeJobDirectory(id) }
        _ = try await processing.processPriority(takeID: id)
        let manifest = try readManifest(id)
        XCTAssertEqual(manifest["stage"] as? String, "completed")
        XCTAssertEqual((manifest["derivativeFiles"] as? [String: String])?.count, 1)
        XCTAssertNotNil((manifest["derivativeFiles"] as? [String: String])?["processed"])
        let path = try XCTUnwrap((manifest["originalFiles"] as? [String: String])?["original"])
        XCTAssertEqual(try Data(contentsOf: jobDirectory(id).appendingPathComponent(path)), data)
    }

    @MainActor
    func testQUECTL1003QueuedPhotoStartsAndRepeatedStartKeepsOriginalAndOutput() async throws {
        let processing = DeferredPhotoProcessing()
        let data = makeTestImageData()
        let id = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(kind: .photo, data: data, mode: .photo),
            lutCube: LUTCatalog.identity3D(size: 2), intensity: 0, codec: .jpeg,
            backgroundOnly: false, metadataSnapshot: nil, saveToPhotos: false)
        defer { removeJobDirectory(id) }
        let items = await processing.queueSnapshot()
        let queued = try XCTUnwrap(items.first { $0.id == "photo:" + id })
        XCTAssertTrue(queued.canStart)
        XCTAssertFalse(queued.canRetry)
        XCTAssertTrue(queued.canDelete)
        XCTAssertEqual(queued.sourceCount, 1)
        XCTAssertEqual(queued.outputFormat, "JPEG")
        XCTAssertEqual(queued.operations.map(\.kind), [.encodePhoto])
        let finished = try await processing.runQueueJob(id, mode: .manual)
        XCTAssertTrue(finished)
        let manifest = try readManifest(id)
        XCTAssertEqual(manifest["stage"] as? String, "completed")
        let original = try XCTUnwrap((manifest["originalFiles"] as? [String: String])?["original"])
        XCTAssertEqual(try Data(contentsOf: jobDirectory(id).appendingPathComponent(original)), data)
        let outputs = try XCTUnwrap(manifest["derivativeFiles"] as? [String: String])
        XCTAssertEqual(outputs.count, 1)
        let output = try XCTUnwrap(outputs["processed"])
        let before = try Data(contentsOf: jobDirectory(id).appendingPathComponent(output))
        let repeated = try await processing.runQueueJob(id, mode: .manual)
        XCTAssertTrue(repeated)
        XCTAssertEqual(try Data(contentsOf: jobDirectory(id).appendingPathComponent(output)), before)
        XCTAssertEqual((try readManifest(id))["derivativeFiles"] as? [String: String], outputs)
    }

    @MainActor
    func testPORTRA1003OlderPhotoManifestDecodesWithoutPortraitFields() async throws {
        let processing = DeferredPhotoProcessing()
        let id = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(kind: .photo, data: makeTestImageData(), mode: .photo),
            lutCube: LUTCatalog.identity3D(size: 2), intensity: 0, codec: .jpeg,
            backgroundOnly: false, metadataSnapshot: nil, saveToPhotos: false)
        defer { removeJobDirectory(id) }

        let manifestURL = try jobDirectory(id).appendingPathComponent("manifest.json")
        var manifest = try readManifest(id)
        manifest.removeValue(forKey: "portraitEffects")
        manifest.removeValue(forKey: "portraitLightingEffect")
        manifest.removeValue(forKey: "portraitLightingIntensity")
        try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])
            .write(to: manifestURL, options: .atomic)

        let items = await processing.queueSnapshot()
        let queued = try XCTUnwrap(items.first { $0.id == "photo:" + id })
        XCTAssertEqual(queued.stage, "Queued")
        XCTAssertEqual(queued.operations.map(\.kind), [.encodePhoto])
    }

    @MainActor
    func testPORTRA1003LightingOnlyCreatesOneDerivativeAndPreservesOriginal() async throws {
        let processing = DeferredPhotoProcessing()
        let originalData = try makeSyntheticJPEG()
        let matteData = try makePersonMattePNG()
        let configuration = PortraitEffectsConfiguration(
            backgroundBlurEnabled: false,
            apertureFNumber: 16,
            facePriorityEnabled: true,
            compositionGuideEnabled: true
        )
        let snapshot = CaptureMetadataSnapshot.current(location: nil)
        let id = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(
                kind: .photo,
                data: originalData,
                mode: .portrait,
                photoPayload: PhotoCapturePayload(
                    imageData: originalData,
                    portraitEffectsMatte: matteData
                )
            ),
            lutCube: LUTCatalog.identity3D(size: 2),
            intensity: 0,
            codec: .jpeg,
            backgroundOnly: false,
            metadataSnapshot: snapshot,
            storagePolicy: .originalAndProcessed,
            saveToPhotos: false,
            portraitEffects: configuration,
            portraitLightingEffect: .stage,
            portraitLightingIntensity: 1
        )
        defer { removeJobDirectory(id) }

        let items = await processing.queueSnapshot()
        let queued = try XCTUnwrap(items.first { $0.id == "photo:" + id })
        XCTAssertEqual(queued.operations.map(\.kind), [.encodePhoto, .portraitLighting])
        XCTAssertEqual(
            try XCTUnwrap(queued.operations.first { $0.kind == .portraitLighting }?.value),
            "stage 100%"
        )

        _ = try await processing.processPriority(takeID: id)
        let firstManifest = try readManifest(id)
        let originalPath = try XCTUnwrap((firstManifest["originalFiles"] as? [String: String])?["original"])
        XCTAssertEqual(
            try Data(contentsOf: jobDirectory(id).appendingPathComponent(originalPath)),
            originalData,
            "The original checkpoint must stay byte-identical."
        )
        let derivativeFiles = try XCTUnwrap(firstManifest["derivativeFiles"] as? [String: String])
        XCTAssertEqual(derivativeFiles.count, 1)
        let derivativePath = try XCTUnwrap(derivativeFiles["processed"])
        let derivativeURL = try jobDirectory(id).appendingPathComponent(derivativePath)
        let firstDerivative = try Data(contentsOf: derivativeURL)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(firstDerivative as CFData, nil))
        let originalSource = try XCTUnwrap(CGImageSourceCreateWithData(originalData as CFData, nil))
        let originalImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(originalSource, 0, nil))
        let derivativeImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(derivativeImage.width, originalImage.width)
        XCTAssertEqual(derivativeImage.height, originalImage.height)
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        XCTAssertEqual((properties[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue, 1)
        let exif = try XCTUnwrap(properties[kCGImagePropertyExifDictionary as String] as? [String: Any])
        let readback = try XCTUnwrap(exif[kCGImagePropertyExifUserComment as String] as? String)
        XCTAssertTrue(readback.contains("portraitLightingEffect=stage"))
        XCTAssertTrue(readback.contains("portraitLightingApplied=true"))
        XCTAssertTrue(readback.contains("portraitEffectsBackgroundBlurApplied=false"))
        XCTAssertTrue(readback.contains("portraitEffectsApertureFNumber=off"))
        let originalForeground = try rgbaPixel(from: originalData, at: CGPoint(x: 2, y: 2))
        let processedForeground = try rgbaPixel(from: firstDerivative, at: CGPoint(x: 2, y: 2))
        let foregroundDelta = (0..<3).map {
            abs(Int(originalForeground[$0]) - Int(processedForeground[$0]))
        }.max() ?? 0
        XCTAssertGreaterThan(foregroundDelta, 5, "Portrait lighting must change the foreground pixels.")

        _ = try await processing.processPriority(takeID: id)
        let secondManifest = try readManifest(id)
        XCTAssertEqual(secondManifest["derivativeFiles"] as? [String: String], derivativeFiles)
        XCTAssertEqual(try Data(contentsOf: derivativeURL), firstDerivative)
    }

    @MainActor
    func testQUECTL1003RetryUsesSameJournalAndDeleteRemovesOnlyItsWorkingDirectory() async throws {
        let processing = DeferredPhotoProcessing()
        let id = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(kind: .photo, data: makeTestImageData(), mode: .photo),
            lutCube: LUTCatalog.identity3D(size: 2), intensity: 0, codec: .jpeg,
            backgroundOnly: false, metadataSnapshot: nil, saveToPhotos: false)
        defer { removeJobDirectory(id) }
        let directory = try jobDirectory(id)
        let journal = directory.appendingPathComponent("manifest.json")
        var manifest = try readManifest(id)
        manifest["stage"] = "blocked"
        manifest["failures"] = ["processing": "Interrupted test export"]
        try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys).write(to: journal, options: .atomic)
        let snapshot = await processing.queueSnapshot()
        let item = try XCTUnwrap(snapshot.first { $0.id == "photo:" + id })
        XCTAssertTrue(item.canRetry)
        let finished = try await processing.runQueueJob(id, mode: .manual)
        XCTAssertTrue(finished)
        XCTAssertEqual(try readManifest(id)["takeID"] as? String, id)
        let sentinel = directory.deletingLastPathComponent().appendingPathComponent("QUECTL1003-" + UUID().uuidString)
        try Data([1, 2, 3]).write(to: sentinel)
        defer { try? FileManager.default.removeItem(at: sentinel) }
        let removed = await processing.deleteQueueJob(id)
        XCTAssertTrue(removed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        XCTAssertEqual(try Data(contentsOf: sentinel), Data([1, 2, 3]))
    }

    // AUDIT1113 B1: a job that two earlier launches died in is parked: failed, kept, not retried automatically,
    // and run again only by the user's Retry, which resets the counter.
    func testAUDIT1113ParkedPhotoJobStaysFailedUntilManualRetry() async throws {
        let processing = DeferredPhotoProcessing()
        let id = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(kind: .photo, data: makeTestImageData(), mode: .photo),
            lutCube: LUTCatalog.identity3D(size: 2), intensity: 0, codec: .jpeg,
            backgroundOnly: false, metadataSnapshot: nil, saveToPhotos: false)
        defer { removeJobDirectory(id) }
        let directory = try jobDirectory(id)
        let parkedBefore = await processing.photoJobIsParked(at: directory)
        XCTAssertFalse(parkedBefore, "a manifest written before AUDIT1113 has no sidecar and runs")
        // One death already counted, and the marker of a second launch that died mid-render.
        try CaptureProcessingAttemptStore.write(CaptureProcessingAttemptRecord(
            attempts: 2, interruptions: 1, inFlightLaunchID: "AUDIT1113-earlier-launch"), in: directory)
        let parked = await processing.photoJobIsParked(at: directory)
        XCTAssertTrue(parked)

        let backgroundFinished = try await processing.runQueueJob(id, mode: .background)
        XCTAssertFalse(backgroundFinished)
        var manifest = try readManifest(id)
        XCTAssertEqual(manifest["stage"] as? String, "blocked")
        XCTAssertEqual((manifest["failures"] as? [String: String])?["processing"],
                       DeferredPhotoProcessing.interruptedJobReason)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent(
            try XCTUnwrap((manifest["originalFiles"] as? [String: String])?["original"])).path), "original kept")
        XCTAssertEqual(CaptureProcessingAttemptStore.read(in: directory).interruptions,
                       CaptureProcessingCrashGuard.maximumInterruptedAttempts)

        let automatic = try await processing.runQueueJob(id, mode: .automaticRetry)
        XCTAssertFalse(automatic, "an automatic retry never unparks")
        XCTAssertEqual(try readManifest(id)["stage"] as? String, "blocked")
        let snapshot = await processing.queueSnapshot()
        let item = try XCTUnwrap(snapshot.first { $0.id == "photo:" + id })
        XCTAssertTrue(item.canRetry)
        XCTAssertEqual(item.stage, "Failed")
        XCTAssertEqual(item.reason, DeferredPhotoProcessing.interruptedJobReason)

        let manual = try await processing.runQueueJob(id, mode: .manual)
        XCTAssertTrue(manual)
        manifest = try readManifest(id)
        XCTAssertNotEqual(manifest["stage"] as? String, "blocked")
        let record = CaptureProcessingAttemptStore.read(in: directory)
        XCTAssertEqual(record.interruptions, 0, "the user's retry resets the counter")
        XCTAssertNil(record.inFlightLaunchID, "a run that ended normally clears its marker")
    }

    @MainActor
    func testQUECTL1003StageUIQueueFixture() async throws {
        guard ProcessInfo.processInfo.environment["SHOTGUIDE_QUEUE_UI_FIXTURE"] == "1" else {
            throw XCTSkip("Only stages isolated synthetic photos for the queue UI test")
        }
        let processing = DeferredPhotoProcessing()
        var ids: [String] = []
        for index in 0..<3 {
            ids.append(try await processing.enqueueSinglePhoto(
                nativeResult: CaptureResult(kind: .photo, data: makeTestImageData(), mode: .photo),
                lutCube: LUTCatalog.identity3D(size: 2), intensity: 0, codec: .jpeg,
                backgroundOnly: false, metadataSnapshot: CaptureMetadataSnapshot.current(
                    capturedAt: Date(timeIntervalSince1970: 1790965000 + Double(index)), location: nil),
                saveToPhotos: false))
        }
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        try JSONEncoder().encode(ids).write(to: support.appendingPathComponent("ShotGuide/QUECTL1003-ui-fixture.json"), options: .atomic)
    }

    @MainActor
    func testLUTRG913A1BundledLUTChangesEncodedPriorityPhotoPixels() async throws {
        // LUTREAL1031: a skin-like swatch and a blue swatch. Several looks now protect skin on purpose, so a
        // look passes when it visibly changes either colour of the encoded photo.
        let source = CIImage(color: CIColor(red: 0.55, green: 0.40, blue: 0.30))
            .cropped(to: CGRect(x: 0, y: 0, width: 32, height: 32))
            .composited(over: CIImage(color: CIColor(red: 0.25, green: 0.45, blue: 0.75))
                .cropped(to: CGRect(x: 0, y: 0, width: 64, height: 32)))
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let imageData = try XCTUnwrap(CIContext().jpegRepresentation(
            of: source, colorSpace: colorSpace, options: [:]
        ))
        let samplePoints = [CGPoint(x: 16, y: 16), CGPoint(x: 48, y: 16)]
        let originalPixels = try samplePoints.map { try rgbaPixel(from: imageData, at: $0) }
        // LUTRECIPE1102: Custom is the look the user tunes and starts neutral, so it is not expected to change pixels.
        let items = try await CameraLUTLibrary().load().filter {
            !$0.isIdentity && !$0.isUserImported && $0.id != CameraLUTRecipe.customIdentifier
        }
        // LUTNAME1031: the bundled city looks keep growing; every one of them must change the pixels.
        XCTAssertFalse(items.isEmpty)
        for item in items {
            let processing = DeferredPhotoProcessing()
            let takeID = try await processing.enqueueSinglePhoto(
                nativeResult: CaptureResult(kind: .photo, data: imageData, mode: .photo),
                lutCube: item.cube, intensity: 1, codec: .jpeg,
                backgroundOnly: false, metadataSnapshot: nil, saveToPhotos: false
            )
            defer { removeJobDirectory(takeID) }
            _ = try await processing.processPriority(takeID: takeID)
            let manifest = try readManifest(takeID)
            let files = try XCTUnwrap(manifest["derivativeFiles"] as? [String: String])
            let path = try XCTUnwrap(files["processed"])
            let data = try Data(contentsOf: jobDirectory(takeID).appendingPathComponent(path))
            let delta = try zip(samplePoints, originalPixels).map { point, original in
                let pixel = try rgbaPixel(from: data, at: point)
                return (0..<3).map { abs(Int(pixel[$0]) - Int(original[$0])) }.max() ?? 0
            }.max() ?? 0
            XCTAssertGreaterThan(delta, 5, "LUT missing from encoded photo: \(item.name)")
            XCTAssertEqual(manifest["stage"] as? String, "completed")
        }
    }

    @MainActor
    func testTMPEX913A1EnqueuePersistsProcessedOnlyAndRegionalLUT() async throws {
        let imageData = makeTestImageData()
        let regionalLUT = RegionLUTSnapshot(
            person: LUTCatalog.identity3D(size: 2),
            personIntensity: 0.5,
            background: nil,
            backgroundIntensity: 0
        )
        let takeID = try await DeferredPhotoProcessing.shared.enqueueSinglePhoto(
            nativeResult: CaptureResult(
                kind: .photo,
                data: imageData,
                mode: .photo
            ),
            lutCube: LUTCatalog.identity3D(size: 2),
            intensity: 0,
            codec: .jpeg,
            backgroundOnly: false,
            metadataSnapshot: nil,
            regionalLUT: regionalLUT
        )
        defer { removeJobDirectory(takeID) }

        let manifest = try readManifest(takeID)
        XCTAssertEqual(manifest["storagePolicy"] as? String, "processedOnly")
        XCTAssertNotNil(manifest["regionalLUT"] as? [String: Any])
        XCTAssertEqual((manifest["originalFiles"] as? [String: String])?.count, 1)
        XCTAssertEqual((manifest["derivativeFiles"] as? [String: String])?.count, 0)
    }

    // PHOTODEL1116: a completed take the user later deleted in Photos is done, not pending. An asset
    // still in Photos under another name (an older build's wrong mapping) is still saved again.
    @MainActor
    func testPHOTODEL1116CompletedTakeDeletedInPhotosIsNotSavedAgain() async throws {
        let support = FileManager.default.temporaryDirectory
            .appendingPathComponent("PHOTODEL1116-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: support) }
        let calls = DeferredPhotoWriterCalls()
        func writer(readable: Bool, exists: Bool) -> DeferredPhotoLibraryWriter {
            DeferredPhotoLibraryWriter(
                authorization: { true },
                createAssets: { items in
                    calls.created.append(items)
                    return Dictionary(uniqueKeysWithValues: items.map { ($0.key, "photodel-asset") })
                },
                readback: { identifier, _, _ in readable && identifier == "photodel-asset" },
                lookup: { _, _, _ in nil },
                saved: { calls.saved.append($0) },
                exists: { _ in exists }
            )
        }
        let store = DeferredPhotoJobStore(applicationSupportDirectory: support)
        let first = DeferredPhotoProcessing(jobStore: store, photoLibraryWriter: writer(readable: true, exists: true))
        let takeID = try await first.enqueueSinglePhoto(
            nativeResult: CaptureResult(kind: .photo, data: try makeSyntheticJPEG(), mode: .photo),
            lutCube: try makeChannelSwapLUT(identifier: "PHOTODEL1116"),
            intensity: 1,
            codec: .jpeg,
            backgroundOnly: false,
            metadataSnapshot: nil,
            publishOriginalToPhotos: false
        )
        _ = try await first.processPriority(takeID: takeID)
        _ = await first.processPending()
        let manifestURL = support.appendingPathComponent("ShotGuide/DeferredPhotos/\(takeID)/manifest.json")
        XCTAssertEqual(try (JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])?["stage"] as? String, "completed")
        let savedBefore = calls.created.count

        let deleted = DeferredPhotoProcessing(jobStore: store, photoLibraryWriter: writer(readable: false, exists: false))
        let deletedPending = await deleted.hasPendingJobs()
        XCTAssertFalse(deletedPending)
        let deletedComplete = await deleted.processPending()
        XCTAssertTrue(deletedComplete)
        XCTAssertEqual(calls.created.count, savedBefore)
        XCTAssertEqual(try (JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])?["stage"] as? String, "completed")

        let renamed = DeferredPhotoProcessing(jobStore: store, photoLibraryWriter: writer(readable: false, exists: true))
        let renamedPending = await renamed.hasPendingJobs()
        XCTAssertTrue(renamedPending)

        // CODEREV1107 G8-7: while another pass holds this take, the pending pass does not rewrite its stage
        // (it has no take lock) and leaves the take for its next pass.
        await renamed.acquireTakeLock(takeID)
        let pass = Task { await renamed.processPending() }
        let heldResult: Bool?? = await withTaskGroup(of: Bool?.self) { group in
            group.addTask { await pass.value }
            group.addTask { try? await Task.sleep(nanoseconds: 10_000_000_000); return nil }
            let first = await group.next()
            XCTAssertEqual(try? (JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])?["stage"] as? String,
                           "completed")
            await renamed.releaseTakeLock(takeID)
            group.cancelAll()
            return first
        }
        XCTAssertEqual(heldResult, .some(.some(false)), "the pass returns at once, without waiting on the held take")
    }

    @MainActor
    func testLUTFST1011FinalOnlyLUTFailureAndRetryNeverPublishesOriginal() async throws {
        let support = FileManager.default.temporaryDirectory
            .appendingPathComponent("LUTFST1011-photo-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: support) }
        let calls = DeferredPhotoWriterCalls()
        var failNextCreate = true
        var nextIdentifier = 0
        let writer = DeferredPhotoLibraryWriter(
            authorization: { true },
            createAssets: { items in
                calls.created.append(items)
                if failNextCreate {
                    failNextCreate = false
                    throw NSError(domain: "LUTFST1011", code: 1)
                }
                nextIdentifier += 1
                return Dictionary(uniqueKeysWithValues: items.map {
                    ($0.key, "final-asset-\(nextIdentifier)")
                })
            },
            readback: { identifier, filenames, _ in
                identifier == "final-asset-1" && !filenames.isEmpty  // FILENAME1031: readable, on-disk and legacy names
            },
            lookup: { _, _, _ in nil },
            saved: { calls.saved.append($0) }
        )
        let store = DeferredPhotoJobStore(applicationSupportDirectory: support)
        let processing = DeferredPhotoProcessing(jobStore: store, photoLibraryWriter: writer)
        let source = try makeSyntheticJPEG()
        let takeID = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(kind: .photo, data: source, mode: .photo),
            lutCube: try makeChannelSwapLUT(identifier: "LUTFST1011-final-only"),
            intensity: 1,
            codec: .jpeg,
            backgroundOnly: false,
            metadataSnapshot: nil,
            publishOriginalToPhotos: false
        )
        let directory = support.appendingPathComponent("ShotGuide/DeferredPhotos/\(takeID)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let manifestURL = directory.appendingPathComponent("manifest.json")
        let enqueuedManifest = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any]
        )
        let originalFiles = try XCTUnwrap(enqueuedManifest["originalFiles"] as? [String: String])
        let originalRelativePath = originalFiles["original"]
        let originalURL = directory.appendingPathComponent(try XCTUnwrap(originalRelativePath))

        do {
            _ = try await processing.processPriority(takeID: takeID)
            XCTFail("The injected final Photos transaction must fail")
        } catch { }

        var manifest = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any]
        )
        XCTAssertEqual(manifest["publishOriginalToPhotos"] as? Bool, false)
        XCTAssertTrue((manifest["originalPhotoLibraryIdentifiers"] as? [String: String] ?? [:]).isEmpty)
        XCTAssertTrue((manifest["derivativePhotoLibraryIdentifiers"] as? [String: String] ?? [:]).isEmpty)
        XCTAssertEqual(try Data(contentsOf: originalURL), source)
        XCTAssertEqual(calls.created.count, 1)
        XCTAssertEqual(calls.created[0].map(\.key), ["derivative:processed"])
        XCTAssertNotEqual(calls.created[0].first?.data, source)
        let derivativeFiles = try XCTUnwrap(manifest["derivativeFiles"] as? [String: String])
        let derivativeURL = directory.appendingPathComponent(try XCTUnwrap(derivativeFiles["processed"]))
        let sourcePixel = try rgbaPixel(from: source, at: CGPoint(x: 2, y: 2))
        let finalPixel = try rgbaPixel(from: Data(contentsOf: derivativeURL), at: CGPoint(x: 2, y: 2))
        XCTAssertGreaterThan(Int(finalPixel[2]), Int(finalPixel[0]) + 100)
        XCTAssertGreaterThan(Int(sourcePixel[0]), Int(sourcePixel[2]) + 100)

        try await processing.retryQueueJob(takeID)
        manifest = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any]
        )
        XCTAssertEqual(manifest["stage"] as? String, "completed")
        XCTAssertTrue((manifest["originalPhotoLibraryIdentifiers"] as? [String: String] ?? [:]).isEmpty)
        XCTAssertEqual(manifest["derivativePhotoLibraryIdentifiers"] as? [String: String], ["processed": "final-asset-1"])
        XCTAssertEqual(calls.created.count, 2)
        XCTAssertEqual(calls.created[1].map(\.key), ["derivative:processed"])
        XCTAssertEqual(calls.saved.last, ["final-asset-1"])
        XCTAssertEqual(try Data(contentsOf: originalURL), source)
    }

    @MainActor
    func testLUTFST1011RenderFailureLeavesOnlyLocalSourceAndJournal() async throws {
        let support = FileManager.default.temporaryDirectory
            .appendingPathComponent("LUTFST1011-render-failure-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: support) }
        let calls = DeferredPhotoWriterCalls()
        let writer = DeferredPhotoLibraryWriter(
            authorization: { true },
            createAssets: { items in
                calls.created.append(items)
                return Dictionary(uniqueKeysWithValues: items.map { ($0.key, "render-retry-final") })
            },
            readback: { identifier, filenames, _ in
                identifier == "render-retry-final" && !filenames.isEmpty  // FILENAME1031: readable, on-disk and legacy names
            },
            lookup: { _, _, _ in nil },
            saved: { calls.saved.append($0) }
        )
        let processing = DeferredPhotoProcessing(
            jobStore: DeferredPhotoJobStore(applicationSupportDirectory: support),
            photoLibraryWriter: writer
        )
        let source = makeTestImageData()
        let takeID = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(kind: .photo, data: source, mode: .photo),
            lutCube: try makeChannelSwapLUT(identifier: "LUTFST1011-corrupt-cube"),
            intensity: 1,
            codec: .jpeg,
            backgroundOnly: false,
            metadataSnapshot: nil,
            publishOriginalToPhotos: false
        )
        let directory = support.appendingPathComponent("ShotGuide/DeferredPhotos/\(takeID)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let manifestURL = directory.appendingPathComponent("manifest.json")
        let manifest = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any]
        )
        let originals = try XCTUnwrap(manifest["originalFiles"] as? [String: String])
        let lutPath = try XCTUnwrap(manifest["lutFile"] as? String)
        let originalURL = directory.appendingPathComponent(try XCTUnwrap(originals["original"]))
        let lutURL = directory.appendingPathComponent(lutPath)
        let validLUT = try Data(contentsOf: lutURL)
        try Data("invalid LUT snapshot".utf8).write(to: lutURL, options: .atomic)

        do {
            _ = try await processing.processPriority(takeID: takeID)
            XCTFail("A corrupt selected LUT must fail instead of publishing the source")
        } catch { }

        let failed = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any]
        )
        XCTAssertEqual(failed["publishOriginalToPhotos"] as? Bool, false)
        XCTAssertTrue((failed["originalPhotoLibraryIdentifiers"] as? [String: String] ?? [:]).isEmpty)
        XCTAssertTrue((failed["derivativePhotoLibraryIdentifiers"] as? [String: String] ?? [:]).isEmpty)
        XCTAssertEqual(calls.created.count, 0)
        XCTAssertEqual(try Data(contentsOf: originalURL), source)
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifestURL.path))
        try validLUT.write(to: lutURL, options: .atomic)
        try await processing.retryQueueJob(takeID)
        let recovered = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any]
        )
        XCTAssertEqual(recovered["stage"] as? String, "completed")
        XCTAssertTrue((recovered["originalPhotoLibraryIdentifiers"] as? [String: String] ?? [:]).isEmpty)
        XCTAssertEqual(calls.created.count, 1)
        XCTAssertEqual(calls.created[0].map(\.key), ["derivative:processed"])
        XCTAssertEqual(try Data(contentsOf: originalURL), source)
    }

    @MainActor
    func testLUTFST1011PublicationIntentIsAdditiveAndLegacyManifestPublishesOriginals() async throws {
        let support = FileManager.default.temporaryDirectory
            .appendingPathComponent("LUTFST1011-migration-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: support) }
        let store = DeferredPhotoJobStore(applicationSupportDirectory: support)
        let processing = DeferredPhotoProcessing(jobStore: store)
        let takeID = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(kind: .photo, data: makeTestImageData(), mode: .photo),
            lutCube: LUTCatalog.identity3D(size: 2), intensity: 0, codec: .jpeg,
            backgroundOnly: false, metadataSnapshot: nil,
            publishOriginalToPhotos: false, saveToPhotos: false
        )
        let directory = support.appendingPathComponent("ShotGuide/DeferredPhotos/\(takeID)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let manifestURL = directory.appendingPathComponent("manifest.json")
        let newManifest = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any]
        XCTAssertEqual(newManifest?["schemaVersion"] as? Int, DeferredPhotoJobManifest.currentSchemaVersion)
        XCTAssertEqual(newManifest?["publishOriginalToPhotos"] as? Bool, false)

        var legacyObject = try XCTUnwrap(newManifest)
        legacyObject.removeValue(forKey: "publishOriginalToPhotos")
        // ALLPD1015B: exercise the production ISO-8601 manifest loader rather
        // than JSONDecoder's unrelated default numeric date representation.
        try JSONSerialization.data(withJSONObject: legacyObject).write(to: manifestURL)
        let legacy = try DeferredPhotoJobStore.loadJob(at: directory)
        XCTAssertNil(legacy.publishOriginalToPhotos)
        XCTAssertTrue(legacy.publishesOriginalsToPhotos)
    }

    @MainActor
    func testTMPEX913A1BlockedSinglePhotoPriorityThrows() async throws {
        let imageData = makeTestImageData()
        let lut = try CubeLUTParser().parse(
            """
            LUT_3D_SIZE 2
            0 0 0
            0 0 1
            0 1 0
            0 1 1
            1 0 0
            1 0 1
            1 1 0
            1 1 1
            """,
            identifier: "priority-blocked"
        )
        let takeID = try await DeferredPhotoProcessing.shared.enqueueSinglePhoto(
            nativeResult: CaptureResult(
                kind: .photo,
                data: imageData,
                mode: .photo
            ),
            lutCube: lut,
            intensity: 1,
            codec: .raw,
            backgroundOnly: false,
            metadataSnapshot: nil
        )
        defer { removeJobDirectory(takeID) }

        do {
            _ = try await DeferredPhotoProcessing.shared.processPriority(takeID: takeID)
            XCTFail("A blocked single-photo job must throw")
        } catch {
            XCTAssertTrue(error is DeferredPhotoProcessingError)
        }
    }

    func testFutureManifestVersionIsVisibleReadOnlyAndCannotBeRetried() async throws {
        // IP11V1013A: broad pending passes must see only this synthetic fixture.
        let support = FileManager.default.temporaryDirectory
            .appendingPathComponent("IP11V1013A-future-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: support) }
        let store = DeferredPhotoJobStore(applicationSupportDirectory: support)
        let processing = DeferredPhotoProcessing(jobStore: store)
        let takeID = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(
                kind: .photo,
                data: makeTestImageData(),
                mode: .photo
            ),
            lutCube: LUTCatalog.identity3D(size: 2),
            intensity: 0,
            codec: .jpeg,
            backgroundOnly: false,
            metadataSnapshot: nil,
            saveToPhotos: false
        )
        let manifestURL = try store.jobDirectory(for: takeID, create: false)
            .appendingPathComponent("manifest.json")
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(contentsOf: manifestURL)
        ) as? [String: Any])
        manifest["schemaVersion"] = 99
        let futureData = try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])
        try futureData.write(to: manifestURL, options: .atomic)

        let hasPending = await processing.hasPendingJobs()
        XCTAssertTrue(hasPending)
        let snapshot = await processing.queueSnapshot()
        let queueItem = try XCTUnwrap(snapshot.first { $0.id == "photo:" + takeID })
        XCTAssertEqual(queueItem.stage, "Unsupported Version")
        XCTAssertFalse(queueItem.canRetry)
        let originalsComplete = await processing.savePendingOriginals()
        let allComplete = await processing.processPending()
        let priorityComplete = await processing.processPendingPriority()
        XCTAssertFalse(originalsComplete)
        XCTAssertFalse(allComplete)
        XCTAssertFalse(priorityComplete)

        do {
            _ = try await processing.processPriority(takeID: takeID)
            XCTFail("A future schema must be rejected")
        } catch let error as DeferredPhotoProcessingError {
            guard case .unsupportedSchemaVersion(99) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        do {
            try await processing.retryQueueJob(takeID)
            XCTFail("A future schema must not be retried")
        } catch let error as DeferredPhotoProcessingError {
            guard case .unsupportedSchemaVersion(99) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: manifestURL), futureData)
    }

    @MainActor
    func testTMPEX913B3LegacyMigrationPreservesExplicitProcessedOnlyPolicy() async throws {
        let takeID = "TMPEX913B3-legacy-\(UUID().uuidString)"
        let legacyDirectory = try legacyJobDirectory(takeID)
        let asset = MultiPhotoAsset(
            id: "legacy-asset",
            role: .backWide,
            deviceID: "legacy-device",
            url: URL(fileURLWithPath: "/legacy/backWide.photo"),
            captureTimestamp: CaptureClock(nanoseconds: 1),
            commonStart: CaptureClock(nanoseconds: 1)
        )
        let take = MultiPhotoTake(
            takeID: takeID,
            plan: MultiPhotoCapturePlan(
                kind: .sequential,
                phases: [MultiPhotoCapturePhase(
                    roles: [.backWide],
                    deviceIDs: ["legacy-device"]
                )],
                isExactSimultaneous: false,
                strategy: .sequential
            ),
            commonStart: CaptureClock(nanoseconds: 1),
            assets: [asset]
        )
        let manifest = StoredMultiPhotoStagingManifest(
            take: take,
            phaseTimings: [],
            assetFiles: [asset.id: "backWide.photo"],
            lutConfiguration: MultiPhotoLUTConfiguration(),
            outputFormat: .jpeg,
            saveToPhotos: false,
            outputStoragePolicy: .processedOnly,
            photoLibraryIdentifiers: [:],
            photoLibraryFailures: [:],
            capturedAt: Date(timeIntervalSince1970: 100)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(at: legacyDirectory, withIntermediateDirectories: true)
        try Data([1]).write(to: legacyDirectory.appendingPathComponent("backWide.photo"))
        try encoder.encode(manifest).write(
            to: legacyDirectory.appendingPathComponent("staging.json")
        )
        defer { removeLegacyJobArtifacts(takeID) }

        let processing = DeferredPhotoProcessing()
        let hasPendingJobs = await processing.hasPendingJobs()
        XCTAssertTrue(hasPendingJobs)
        XCTAssertEqual(
            try readManifest(takeID)["storagePolicy"] as? String,
            "processedOnly"
        )
    }

    @MainActor
    func testTMPEX913B4LegacyLUTSnapshotPersistsExactCube() async throws {
        let takeID = "TMPEX913B4-exact-\(UUID().uuidString)"
        let cube = try makeChannelSwapLUT(identifier: "legacy-snapshot-lut")
        let encoder = JSONEncoder()
        let legacyDirectory = try writeLegacyStaging(
            takeID: takeID,
            lutConfiguration: MultiPhotoLUTConfiguration(
                identifier: cube.descriptor.identifier,
                intensity: 1
            ),
            snapshotData: try encoder.encode(cube)
        )
        defer { removeLegacyJobArtifacts(takeID) }

        let processing = DeferredPhotoProcessing()
        let hasPendingJobs = await processing.hasPendingJobs()
        XCTAssertTrue(hasPendingJobs)
        let migrated = try readManifest(takeID)
        let lutFile = try XCTUnwrap(migrated["lutFile"] as? String)
        XCTAssertNil(migrated["missingLUTIdentifier"] as? String)
        let persisted = try JSONDecoder().decode(
            CompactCubeLUT.self,
            from: Data(contentsOf: try jobDirectory(takeID).appendingPathComponent(lutFile))
        ).cube
        XCTAssertEqual(persisted, cube)
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacyDirectory.path) == false)
    }

    @MainActor
    func testTMPEX913B4MissingLegacyLUTSnapshotRetainsRequestedIdentifier() async throws {
        let takeID = "TMPEX913B4-missing-\(UUID().uuidString)"
        let requestedIdentifier = "legacy-missing-lut"
        _ = try writeLegacyStaging(
            takeID: takeID,
            lutConfiguration: MultiPhotoLUTConfiguration(
                identifier: requestedIdentifier,
                intensity: 1
            )
        )
        defer { removeLegacyJobArtifacts(takeID) }

        let processing = DeferredPhotoProcessing()
        let hasPendingJobs = await processing.hasPendingJobs()
        XCTAssertTrue(hasPendingJobs)
        let migrated = try readManifest(takeID)
        XCTAssertNil(migrated["lutFile"] as? String)
        XCTAssertEqual(
            migrated["missingLUTIdentifier"] as? String,
            requestedIdentifier
        )
    }

    @MainActor
    func testTMPEX913B4CorruptLegacyLUTSnapshotDoesNotFallbackToCurrentLibrary() async throws {
        let takeID = "TMPEX913B4-corrupt-\(UUID().uuidString)"
        let legacyDirectory = try writeLegacyStaging(
            takeID: takeID,
            lutConfiguration: MultiPhotoLUTConfiguration(
                identifier: "legacy-corrupt-lut",
                intensity: 1
            ),
            snapshotData: Data("not-a-cube".utf8)
        )
        defer { removeLegacyJobArtifacts(takeID) }

        let processing = DeferredPhotoProcessing()
        let inventoryPrepared = await processing.prepareQueueInventory()
        XCTAssertFalse(inventoryPrepared, "A failed legacy migration must not report an empty queue as successful")
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: legacyDirectory.appendingPathComponent("staging.json").path
            )
        )
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: try jobDirectory(takeID).path
            )
        )
    }

    @MainActor
    func testTMPEX913A1PriorityRendersNonIdentityLUTAndIsIdempotentWithoutPhotos() async throws {
        let imageData = try makeSyntheticJPEG()
        let lut = try makeChannelSwapLUT(identifier: "priority-pixel-swap")
        let processing = DeferredPhotoProcessing()
        let takeID = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(
                kind: .photo,
                data: imageData,
                mode: .photo
            ),
            lutCube: lut,
            intensity: 1,
            codec: .jpeg,
            backgroundOnly: false,
            metadataSnapshot: nil,
            saveToPhotos: false
        )
        defer { removeJobDirectory(takeID) }

        let firstIdentifiers = try await processing.processPriority(takeID: takeID)
        XCTAssertTrue(firstIdentifiers.isEmpty)

        let firstManifest = try readManifest(takeID)
        let firstDerivativeFiles = try XCTUnwrap(
            firstManifest["derivativeFiles"] as? [String: String]
        )
        XCTAssertEqual(firstDerivativeFiles.count, 1)
        XCTAssertEqual(firstManifest["stage"] as? String, "completed")
        let firstDerivativePath = try XCTUnwrap(firstDerivativeFiles["processed"])
        let firstDerivativeURL = try jobDirectory(takeID)
            .appendingPathComponent(firstDerivativePath)
        let firstDerivative = try Data(contentsOf: firstDerivativeURL)

        let originalPixel = try rgbaPixel(from: imageData, at: CGPoint(x: 2, y: 2))
        let processedPixel = try rgbaPixel(from: firstDerivative, at: CGPoint(x: 2, y: 2))
        XCTAssertGreaterThan(Int(originalPixel[0]), Int(originalPixel[2]) + 100)
        XCTAssertGreaterThan(Int(processedPixel[2]), Int(processedPixel[0]) + 100)

        let secondIdentifiers = try await processing.processPriority(takeID: takeID)
        XCTAssertTrue(secondIdentifiers.isEmpty)
        let secondManifest = try readManifest(takeID)
        XCTAssertEqual(
            secondManifest["derivativeFiles"] as? [String: String],
            firstDerivativeFiles
        )
        XCTAssertEqual(
            try Data(contentsOf: try jobDirectory(takeID).appendingPathComponent(firstDerivativePath)),
            firstDerivative
        )
    }

    @MainActor
    func testTMPEX913A1RegionalPriorityChangesPersonSideOnly() async throws {
        let imageData = try makeSyntheticJPEG()
        let maskData = try makePersonMattePNG()
        let personLUT = try makeChannelSwapLUT(identifier: "regional-person-swap")
        let processing = DeferredPhotoProcessing()
        let takeID = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(
                kind: .photo,
                mode: .photo,
                photoPayload: PhotoCapturePayload(
                    imageData: imageData,
                    portraitEffectsMatte: maskData
                )
            ),
            lutCube: LUTCatalog.identity3D(),
            intensity: 0,
            codec: .jpeg,
            backgroundOnly: false,
            metadataSnapshot: nil,
            regionalLUT: RegionLUTSnapshot(
                person: personLUT,
                personIntensity: 1,
                background: nil,
                backgroundIntensity: 0
            ),
            saveToPhotos: false
        )
        defer { removeJobDirectory(takeID) }

        _ = try await processing.processPriority(takeID: takeID)
        let manifest = try readManifest(takeID)
        let derivativeFiles = try XCTUnwrap(manifest["derivativeFiles"] as? [String: String])
        let derivativePath = try XCTUnwrap(derivativeFiles["processed"])
        let derivative = try Data(
            contentsOf: try jobDirectory(takeID).appendingPathComponent(derivativePath)
        )

        let originalPersonPixel = try rgbaPixel(from: imageData, at: CGPoint(x: 2, y: 2))
        let processedPersonPixel = try rgbaPixel(from: derivative, at: CGPoint(x: 2, y: 2))
        XCTAssertGreaterThan(Int(originalPersonPixel[0]), Int(originalPersonPixel[2]) + 100)
        let originalBackgroundPixel = try rgbaPixel(from: imageData, at: CGPoint(x: 13, y: 2))
        let processedBackgroundPixel = try rgbaPixel(from: derivative, at: CGPoint(x: 13, y: 2))
        XCTAssertGreaterThan(Int(processedPersonPixel[2]), Int(processedPersonPixel[0]) + 100)
        XCTAssertEqual(Int(processedBackgroundPixel[0]), Int(originalBackgroundPixel[0]), accuracy: 12)
        XCTAssertEqual(Int(processedBackgroundPixel[1]), Int(originalBackgroundPixel[1]), accuracy: 12)
        XCTAssertEqual(Int(processedBackgroundPixel[2]), Int(originalBackgroundPixel[2]), accuracy: 12)
    }

    @MainActor
    private func makeTestImageData() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).jpegData(
            withCompressionQuality: 1
        ) { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    private func makeChannelSwapLUT(identifier: String) throws -> CubeLUT {
        try CubeLUTParser().parse(
            """
            LUT_3D_SIZE 2
            0 0 0
            0 0 1
            0 1 0
            0 1 1
            1 0 0
            1 0 1
            1 1 0
            1 1 1
            """,
            identifier: identifier
        )
    }

    private func makeSyntheticJPEG() throws -> Data {
        let width = 16
        let height = 8
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                if x < width / 2 {
                    pixels[offset] = 255
                } else {
                    pixels[offset + 1] = 255
                }
                pixels[offset + 3] = 255
            }
        }
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let image = try XCTUnwrap(context.makeImage())
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            output,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ))
        CGImageDestinationAddImage(destination, image, [
            kCGImageDestinationLossyCompressionQuality: 1.0
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw NSError(domain: "DeferredPhotoProcessingTests", code: 1)
        }
        return output as Data
    }

    private func makePersonMattePNG() throws -> Data {
        let width = 16
        let height = 8
        var pixels = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width / 2 {
                pixels[y * width + x] = 255
            }
        }
        let context = try XCTUnwrap(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        let image = try XCTUnwrap(context.makeImage())
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            output,
            UTType.png.identifier as CFString,
            1,
            nil
        ))
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw NSError(domain: "DeferredPhotoProcessingTests", code: 2)
        }
        return output as Data
    }

    private func rgbaPixel(from data: Data, at point: CGPoint) throws -> [UInt8] {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let ciImage = CIImage(cgImage: image)
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var bytes = [UInt8](repeating: 0, count: 4)
        CIContext(options: [
            .cacheIntermediates: false,
            .useSoftwareRenderer: true
        ]).render(
            ciImage,
            toBitmap: &bytes,
            rowBytes: 4,
            bounds: CGRect(origin: point, size: CGSize(width: 1, height: 1)),
            format: .RGBA8,
            colorSpace: colorSpace
        )
        return bytes
    }

    private func readManifest(_ takeID: String) throws -> [String: Any] {
        let url = try jobDirectory(takeID).appendingPathComponent("manifest.json")
        return try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        )
    }

    private func jobDirectory(_ takeID: String) throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        )
        return support.appendingPathComponent("ShotGuide/DeferredPhotos/\(takeID)")
    }

    private func legacyJobDirectory(_ takeID: String) throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return support
            .appendingPathComponent("ShotGuide/MultiPhoto/Pending", isDirectory: true)
            .appendingPathComponent(takeID, isDirectory: true)
    }

    private func writeLegacyStaging(
        takeID: String,
        lutConfiguration: MultiPhotoLUTConfiguration,
        snapshotData: Data? = nil
    ) throws -> URL {
        let legacyDirectory = try legacyJobDirectory(takeID)
        let asset = MultiPhotoAsset(
            id: "legacy-asset",
            role: .backWide,
            deviceID: "legacy-device",
            url: URL(fileURLWithPath: "/legacy/backWide.photo"),
            captureTimestamp: CaptureClock(nanoseconds: 1),
            commonStart: CaptureClock(nanoseconds: 1)
        )
        let take = MultiPhotoTake(
            takeID: takeID,
            plan: MultiPhotoCapturePlan(
                kind: .sequential,
                phases: [MultiPhotoCapturePhase(
                    roles: [.backWide],
                    deviceIDs: ["legacy-device"]
                )],
                isExactSimultaneous: false,
                strategy: .sequential
            ),
            commonStart: CaptureClock(nanoseconds: 1),
            assets: [asset]
        )
        let manifest = StoredMultiPhotoStagingManifest(
            take: take,
            phaseTimings: [],
            assetFiles: [asset.id: "backWide.photo"],
            lutConfiguration: lutConfiguration,
            outputFormat: .jpeg,
            saveToPhotos: false,
            outputStoragePolicy: .processedOnly,
            photoLibraryIdentifiers: [:],
            photoLibraryFailures: [:],
            capturedAt: Date(timeIntervalSince1970: 100)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(at: legacyDirectory, withIntermediateDirectories: true)
        try Data([1]).write(to: legacyDirectory.appendingPathComponent("backWide.photo"))
        try encoder.encode(manifest).write(
            to: legacyDirectory.appendingPathComponent("staging.json")
        )
        if let snapshotData {
            try snapshotData.write(to: legacyDirectory.appendingPathComponent("lut-snapshot.json"))
        }
        return legacyDirectory
    }

    private func removeLegacyJobArtifacts(_ takeID: String) {
        guard let legacyDirectory = try? legacyJobDirectory(takeID) else { return }
        try? FileManager.default.removeItem(at: legacyDirectory)
        try? FileManager.default.removeItem(
            at: legacyDirectory.deletingLastPathComponent()
                .appendingPathComponent(".migrated-\(takeID)", isDirectory: true)
        )
        removeJobDirectory(takeID)
    }

    // PHOTOJOB1019: a single-photo enqueue that throws before its manifest exists must not
    // leave an unreadable job directory behind (it would count as pending work forever).
    @MainActor
    func testPHOTOJOB1019FailedSinglePhotoEnqueueLeavesNoJobDirectory() async throws {
        let processing = DeferredPhotoProcessing()
        let probeID = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(kind: .photo, data: makeTestImageData(), mode: .photo),
            lutCube: LUTCatalog.identity3D(size: 2), intensity: 0, codec: .jpeg,
            backgroundOnly: false, metadataSnapshot: nil, saveToPhotos: false)
        defer { removeJobDirectory(probeID) }
        let root = try jobDirectory(probeID).deletingLastPathComponent()
        let before = Set(try FileManager.default.contentsOfDirectory(atPath: root.path))

        let missingMovie = FileManager.default.temporaryDirectory
            .appendingPathComponent("PHOTOJOB1019-missing-\(UUID().uuidString).mov")
        var failed = false
        do {
            _ = try await processing.enqueueSinglePhoto(
                nativeResult: CaptureResult(kind: .photo, data: makeTestImageData(),
                                            pairedVideoURL: missingMovie, mode: .photo),
                lutCube: LUTCatalog.identity3D(size: 2), intensity: 0, codec: .jpeg,
                backgroundOnly: false, metadataSnapshot: nil, saveToPhotos: false)
        } catch {
            failed = true
        }
        XCTAssertTrue(failed, "A missing paired video must fail the enqueue")
        let after = Set(try FileManager.default.contentsOfDirectory(atPath: root.path))
        XCTAssertEqual(after, before, "The failed enqueue must not leave a job directory")
    }

    // REVIEW1117-SAVE S1: an original identifier Photos cannot read back (an older build's wrong mapping, or a
    // migrated legacy entry) is not proof the take is in Photos. The storage sweep must keep a failed job's folder,
    // and a failed re-save must not leave the stale identifier counting as saved.
    @MainActor
    func testREVIEW1117UnverifiedOriginalIdentifierNeverLetsTheSweepDeleteTheTake() async throws {
        let support = FileManager.default.temporaryDirectory
            .appendingPathComponent("REVIEW1117-sweep-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: support) }
        let calls = DeferredPhotoWriterCalls()
        let writer = DeferredPhotoLibraryWriter(
            authorization: { true },
            createAssets: { items in
                calls.created.append(items)
                throw NSError(domain: "REVIEW1117", code: 1)   // e.g. the disk is full
            },
            readback: { identifier, _, _ in identifier != "wrong-asset" },
            lookup: { _, _, _ in nil },
            saved: { calls.saved.append($0) },
            exists: { _ in true }   // the asset exists, but it is another take's
        )
        let store = DeferredPhotoJobStore(applicationSupportDirectory: support)
        let processing = DeferredPhotoProcessing(jobStore: store, photoLibraryWriter: writer)
        let takeID = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(kind: .photo, data: try makeSyntheticJPEG(), mode: .photo),
            lutCube: try makeChannelSwapLUT(identifier: "REVIEW1117"),
            intensity: 1,
            codec: .jpeg,
            backgroundOnly: false,
            metadataSnapshot: nil,
            storagePolicy: .originalAndProcessed,
            publishOriginalToPhotos: true
        )
        let directory = support.appendingPathComponent("ShotGuide/DeferredPhotos/\(takeID)", isDirectory: true)
        let manifestURL = directory.appendingPathComponent("manifest.json")
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        manifest["originalPhotoLibraryIdentifiers"] = ["original": "wrong-asset"]
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL, options: .atomic)

        // The re-save fails: the stale identifier must not stay, and the stage must not advance.
        _ = await processing.savePendingOriginals()
        XCTAssertFalse(calls.created.isEmpty, "The unreadable original is saved again")
        manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        XCTAssertNil((manifest["originalPhotoLibraryIdentifiers"] as? [String: String])?["original"])
        XCTAssertNotEqual(manifest["stage"] as? String, "originalsSaved")

        // A failed job whose only original identifier cannot be read back keeps its folder.
        manifest["stage"] = "blocked"
        manifest["originalPhotoLibraryIdentifiers"] = ["original": "wrong-asset"]
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL, options: .atomic)
        let removed = await processing.removeFinishedJobs()
        XCTAssertEqual(removed, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifestURL.path), "The take's only copy was deleted")
    }

    // RELREVIEW1124: the original save at parking can fail (no Photos access then). A parked job never renders
    // on its own, but each automatic retry must still try that save, and must not create a second copy later.
    @MainActor
    func testRELREVIEW1124ParkedPhotoJobRetriesItsOriginalSave() async throws {
        let support = FileManager.default.temporaryDirectory
            .appendingPathComponent("RELREVIEW1124-parked-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: support) }
        let calls = DeferredPhotoWriterCalls()
        nonisolated(unsafe) var authorized = false
        let writer = DeferredPhotoLibraryWriter(
            authorization: { authorized },
            createAssets: { items in
                calls.created.append(items)
                return Dictionary(uniqueKeysWithValues: items.map { ($0.key, "parked-original") })
            },
            readback: { identifier, _, _ in identifier == "parked-original" },
            lookup: { _, _, _ in nil },
            saved: { calls.saved.append($0) },
            exists: { $0 == "parked-original" },
            readbackRetryDelay: .milliseconds(1)
        )
        let store = DeferredPhotoJobStore(applicationSupportDirectory: support)
        let processing = DeferredPhotoProcessing(jobStore: store, photoLibraryWriter: writer)
        let takeID = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(kind: .photo, data: try makeSyntheticJPEG(), mode: .photo),
            lutCube: try makeChannelSwapLUT(identifier: "RELREVIEW1124"),
            intensity: 1, codec: .jpeg, backgroundOnly: false, metadataSnapshot: nil,
            storagePolicy: .originalAndProcessed, publishOriginalToPhotos: true)
        let directory = support.appendingPathComponent("ShotGuide/DeferredPhotos/\(takeID)", isDirectory: true)
        try CaptureProcessingAttemptStore.write(CaptureProcessingAttemptRecord(
            attempts: 2, interruptions: 1, inFlightLaunchID: "RELREVIEW1124-earlier-launch"), in: directory)

        // The state parking leaves when its original save failed (no access then): `.blocked`, failure recorded.
        let manifestURL = directory.appendingPathComponent("manifest.json")
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        manifest["stage"] = "blocked"
        manifest["failures"] = ["processing": DeferredPhotoProcessing.interruptedJobReason, "originalSave": "photosAuthorizationRequired"]
        try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys).write(to: manifestURL, options: .atomic)
        let parked = await processing.photoJobIsParked(at: directory)
        XCTAssertTrue(parked)
        XCTAssertTrue(calls.created.isEmpty)

        // Access still missing: an automatic retry tries and fails again, without rendering or unparking.
        let stillDenied = try await processing.runQueueJob(takeID, mode: .automaticRetry)
        XCTAssertFalse(stillDenied)
        XCTAssertTrue(calls.created.isEmpty)

        // Access granted: the next automatic retry saves the original and clears the failure, still parked.
        authorized = true
        let granted = try await processing.runQueueJob(takeID, mode: .automaticRetry)
        XCTAssertFalse(granted, "an automatic retry never unparks")
        XCTAssertEqual(calls.created.count, 1)
        XCTAssertEqual(calls.created.first?.map(\.key), ["original"])
        manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        XCTAssertEqual((manifest["originalPhotoLibraryIdentifiers"] as? [String: String])?["original"], "parked-original")
        XCTAssertNil((manifest["failures"] as? [String: String])?["originalSave"])
        XCTAssertEqual(manifest["stage"] as? String, "blocked")
        let derivatives = manifest["derivativePhotoLibraryIdentifiers"] as? [String: String] ?? [:]
        XCTAssertTrue(derivatives.isEmpty, "no render happened")

        // Once saved, further automatic retries do not save again.
        _ = try await processing.runQueueJob(takeID, mode: .automaticRetry)
        XCTAssertEqual(calls.created.count, 1)
    }

    private func removeJobDirectory(_ takeID: String) {
        guard let directory = try? jobDirectory(takeID) else { return }
        try? FileManager.default.removeItem(at: directory)
    }
}

import CameraContracts
import CameraCore
import CameraMediaProcessing
import CoreGraphics
import Foundation
import ImageIO
import LUTKit
import MultiPhotoModeRuntime
import UniformTypeIdentifiers
import XCTest
@testable import ShotGuide

final class RVWAP1015AFinalOnlyCompositionPhotosTests: XCTestCase {
    private final class WriterCalls {
        var createdKeys: [[String]] = []
        var savedIdentifiers: [[String]] = []
    }

    @MainActor
    func testLUTFST1011FinalOnlyCompositionPublishesOnlyCompositionAndRetriesIt() async throws {
        let support = FileManager.default.temporaryDirectory
            .appendingPathComponent("LUTFST1011-composition-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: support) }

        let calls = WriterCalls()
        var shouldFailCompositionOnce = true
        var nextID = 0
        let writer = DeferredPhotoLibraryWriter(
            authorization: { true },
            createAssets: { items in
                let keys = items.map(\.key)
                calls.createdKeys.append(keys)
                if shouldFailCompositionOnce && keys.contains("composition:ultraWide") {
                    shouldFailCompositionOnce = false
                    throw NSError(domain: "LUTFST1011.CompositionWriter", code: 1)
                }
                nextID += 1
                return Dictionary(uniqueKeysWithValues: items.map {
                    ($0.key, "composition-final-\(nextID)")
                })
            },
            readback: { identifier, _, _ in identifier.hasPrefix("composition-final-") },
            lookup: { _, _, _ in nil },
            saved: { calls.savedIdentifiers.append($0) }
        )
        let processing = DeferredPhotoProcessing(
            jobStore: DeferredPhotoJobStore(applicationSupportDirectory: support),
            photoLibraryWriter: writer
        )
        let staged = try makeThreeRearRoleStagedResult()
        let lut = try makeChannelSwapLUT(identifier: "LUTFST1011-final-only-composition")
        let takeID = try await processing.enqueue(
            staged: staged,
            lutConfiguration: MultiPhotoLUTConfiguration(
                identifier: lut.descriptor.identifier,
                intensity: 1
            ),
            lutLibrary: LUTLibrary([lut]),
            outputFormat: .jpeg,
            compositionRequest: MultiPhotoCompositionRequest(
                targetFOV: .ultraWide,
                outputDimensions: MultiPhotoDimensions(width: 32, height: 24),
                calibration: .baseline
            ),
            metadataSnapshot: nil,
            storagePolicy: .processedOnly,
            publishOriginalToPhotos: false
        )
        let directory = support.appendingPathComponent(
            "ShotGuide/DeferredPhotos/\(takeID)", isDirectory: true
        )
        let manifestURL = directory.appendingPathComponent("manifest.json")
        defer { try? FileManager.default.removeItem(at: directory) }

        let priorityIdentifiers = try await processing.processPriority(takeID: takeID)
        // MPOUT1112: the role photos already saved are the take's results until the composite joins them.
        XCTAssertEqual(Set(priorityIdentifiers), Set(["composition-final-1", "composition-final-2", "composition-final-3"]))
        // OUTDEF1102 (1903d9a): "saved alongside any composition, in every setting" — Processed means the same in every
        // mode, so the three role derivatives go to Photos in the priority pass, before the composition exists.
        let derivativeCalls = [["derivative:rear-tele"], ["derivative:rear-ultra"], ["derivative:rear-wide"]]
        XCTAssertEqual(calls.createdKeys, derivativeCalls)

        var manifest = try readManifest(at: manifestURL)
        XCTAssertEqual(manifest["publishOriginalToPhotos"] as? Bool, false)
        XCTAssertTrue((manifest["originalPhotoLibraryIdentifiers"] as? [String: String] ?? [:]).isEmpty)
        XCTAssertEqual(Set((manifest["derivativePhotoLibraryIdentifiers"] as? [String: String] ?? [:]).keys), Set(["rear-ultra", "rear-wide", "rear-tele"]))
        let derivativeFiles = try XCTUnwrap(manifest["derivativeFiles"] as? [String: String])
        XCTAssertEqual(Set(derivativeFiles.keys), Set(["rear-ultra", "rear-wide", "rear-tele"]))
        for relativePath in derivativeFiles.values {
            XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent(relativePath).path))
        }
        XCTAssertTrue((manifest["compositionFiles"] as? [String: String] ?? [:]).isEmpty)

        let firstCompositionPass = await processing.processPending()
        XCTAssertFalse(firstCompositionPass, "Injected composition Photos transaction should remain retryable")
        manifest = try readManifest(at: manifestURL)
        XCTAssertFalse((manifest["compositionFiles"] as? [String: String] ?? [:]).isEmpty)
        XCTAssertTrue((manifest["originalPhotoLibraryIdentifiers"] as? [String: String] ?? [:]).isEmpty)
        XCTAssertEqual(Set((manifest["derivativePhotoLibraryIdentifiers"] as? [String: String] ?? [:]).keys), Set(["rear-ultra", "rear-wide", "rear-tele"]))
        XCTAssertEqual(calls.createdKeys, derivativeCalls + [["composition:ultraWide"]])
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifestURL.path))

        try await processing.retryQueueJob(takeID)
        manifest = try readManifest(at: manifestURL)
        XCTAssertEqual(manifest["stage"] as? String, "completed")
        XCTAssertTrue((manifest["originalPhotoLibraryIdentifiers"] as? [String: String] ?? [:]).isEmpty)
        XCTAssertEqual(Set((manifest["derivativePhotoLibraryIdentifiers"] as? [String: String] ?? [:]).keys), Set(["rear-ultra", "rear-wide", "rear-tele"]))
        XCTAssertEqual(
            manifest["compositionPhotoLibraryIdentifiers"] as? [String: String],
            ["ultraWide": "composition-final-4"]   // the fourth asset: three derivatives came first
        )
        XCTAssertEqual(calls.createdKeys, derivativeCalls + [["composition:ultraWide"], ["composition:ultraWide"]])

        let finalIdentifiers = try await processing.processPriority(takeID: takeID)
        XCTAssertEqual(finalIdentifiers.first, "composition-final-4", "the composite leads the take's results")
        XCTAssertEqual(Set(finalIdentifiers), Set((1...4).map { "composition-final-\($0)" }))
        XCTAssertEqual(calls.savedIdentifiers, [["composition-final-1"], ["composition-final-2"], ["composition-final-3"],
                                                ["composition-final-4"]])
    }

    // REVIEW1117-SAVE Q2: a final-only Multi Photo whose Merge fails the 50 ms check is blocked before any lens is
    // rendered. With no original published either, nothing of the take reached Photos and no later pass could.
    @MainActor
    func testREVIEW1117BlockedMergeOfAFinalOnlyTakePublishesTheOriginals() async throws {
        let support = FileManager.default.temporaryDirectory
            .appendingPathComponent("REVIEW1117-merge-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: support) }
        let calls = WriterCalls()
        let writer = DeferredPhotoLibraryWriter(
            authorization: { true },
            createAssets: { items in
                calls.createdKeys.append(items.map(\.key))
                return Dictionary(uniqueKeysWithValues: items.map { ($0.key, "saved-\($0.key)") })
            },
            readback: { identifier, _, _ in identifier.hasPrefix("saved-") },
            lookup: { _, _, _ in nil },
            saved: { calls.savedIdentifiers.append($0) }
        )
        let processing = DeferredPhotoProcessing(
            jobStore: DeferredPhotoJobStore(applicationSupportDirectory: support), photoLibraryWriter: writer)
        let lut = try makeChannelSwapLUT(identifier: "REVIEW1117-merge")
        let takeID = try await processing.enqueue(
            staged: try makeThreeRearRoleStagedResult(exact: false),
            lutConfiguration: MultiPhotoLUTConfiguration(identifier: lut.descriptor.identifier, intensity: 1),
            lutLibrary: LUTLibrary([lut]),
            outputFormat: .jpeg,
            compositionRequest: MultiPhotoCompositionRequest(
                targetFOV: .ultraWide, outputDimensions: MultiPhotoDimensions(width: 32, height: 24),
                calibration: .baseline),
            metadataSnapshot: nil, storagePolicy: .processedOnly, publishOriginalToPhotos: false)
        let manifestURL = support.appendingPathComponent("ShotGuide/DeferredPhotos/\(takeID)/manifest.json")

        _ = await processing.processPending()   // the pass that includes the Merge, before any priority pass

        let manifest = try readManifest(at: manifestURL)
        XCTAssertEqual(manifest["stage"] as? String, "blocked")
        let originals = manifest["originalPhotoLibraryIdentifiers"] as? [String: String] ?? [:]
        XCTAssertEqual(originals.count, 3, "The blocked take's originals must reach Photos: \(calls.createdKeys)")
    }

    private func makeThreeRearRoleStagedResult(exact: Bool = true) throws -> MultiPhotoStagedResult {
        let timestamp = CaptureClock(nanoseconds: 1_000_000)
        let roleRows: [(id: String, role: MultiCameraRole, rgb: (CGFloat, CGFloat, CGFloat))] = [
            ("rear-ultra", .backUltraWide, (0.9, 0.1, 0.1)),
            ("rear-wide", .backWide, (0.1, 0.9, 0.1)),
            ("rear-tele", .backTelephoto, (0.1, 0.1, 0.9))
        ]
        let roles = roleRows.map(\.role)
        let devices = ["rear-ultra": "uw", "rear-wide": "wide", "rear-tele": "tele"]
        let plan = MultiPhotoCapturePlan(
            kind: .simultaneous,
            phases: [MultiPhotoCapturePhase(roles: roles, deviceIDs: ["uw", "wide", "tele"])],
            isExactSimultaneous: exact,
            reason: exact ? nil : "measured_pts_delta_exceeded_50ms",
            strategy: .threeSimultaneous
        )
        let assets = roleRows.map { row in
            MultiPhotoAsset(
                id: row.id,
                role: row.role,
                deviceID: devices[row.id]!,
                url: URL(fileURLWithPath: "/fixture/\(row.id).jpg"),
                captureTimestamp: timestamp,
                commonStart: timestamp
            )
        }
        let take = MultiPhotoTake(
            takeID: "LUTFST1011-\(UUID().uuidString)",
            plan: plan,
            commonStart: timestamp,
            assets: assets
        )
        let data = try Dictionary(uniqueKeysWithValues: roleRows.map { row in
            (row.id, try makeJPEG(red: row.rgb.0, green: row.rgb.1, blue: row.rgb.2))
        })
        return MultiPhotoStagedResult(take: take, phaseTimings: [], dataByAssetID: data)
    }

    private func makeJPEG(red: CGFloat, green: CGFloat, blue: CGFloat) throws -> Data {
        let width = 32
        let height = 24
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            output,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ))
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw NSError(domain: "LUTFST1011.FinalOnlyComposition", code: 2)
        }
        return output as Data
    }

    private func makeChannelSwapLUT(identifier: String) throws -> CubeLUT {
        try CubeLUTParser().parse(
            """
            LUT_3D_SIZE 2
            0 0 0
            0 0 1
            0 1 0
            0 1 1
            1 0 0
            1 0 1
            1 1 0
            1 1 1
            """,
            identifier: identifier
        )
    }

    private func readManifest(at url: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
}
