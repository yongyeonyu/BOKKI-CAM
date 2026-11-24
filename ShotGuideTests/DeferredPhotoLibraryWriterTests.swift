import CoreLocation
import Foundation
import XCTest
@testable import ShotGuide

// RFC0061006: Inject transactions/readback; these tests never touch the user's Photos library.
final class DeferredPhotoLibraryWriterTests: XCTestCase {
    private enum FixtureFailure: Error { case transaction }
    private final class Calls {
        var created: [[DeferredPhotoSaveItem]] = []
        var readbacks: [(String, [String], String?)] = []
        var saved: [[String]] = []
    }

    func testVerifiedExistingLivePhotoIdentifierAvoidsAnotherTransaction() async throws {
        let calls = Calls()
        let item = makeItem(key: "original", paired: true)
        let writer = DeferredPhotoLibraryWriter(authorization: { true }, createAssets: { items in
            calls.created.append(items); return [:]
        }, readback: { id, names, pair in
            calls.readbacks.append((id, names, pair)); return id == "existing" && pair == "pair.mov"
        }, lookup: { filename, date, pair in
            XCTAssertEqual(filename, item.filename); XCTAssertEqual(date, item.capturedAt); XCTAssertEqual(pair, "pair.mov")
            return "existing"
        }, saved: { calls.saved.append($0) })
        let identifier = try await writer.savePhoto(item)
        XCTAssertEqual(identifier, "existing")
        XCTAssertEqual(calls.created.count, 0)
        XCTAssertEqual(calls.readbacks.count, 1)
        XCTAssertEqual(calls.saved.count, 0)
    }

    func testStaleIdentifierCreatesVerifiedPairWithoutChangingPayload() async throws {
        let calls = Calls()
        var item = makeItem(key: "original", paired: true)
        item.isDeferredProxy = true
        let writer = DeferredPhotoLibraryWriter(authorization: { true }, createAssets: { items in
            calls.created.append(items); return ["original": "new-id"]
        }, readback: { id, names, pair in
            calls.readbacks.append((id, names, pair)); return id == "new-id" && pair == "pair.mov"
        }, lookup: { _, _, _ in "stale-id" }, saved: { calls.saved.append($0) })
        let identifier = try await writer.savePhoto(item)
        XCTAssertEqual(identifier, "new-id")
        let received = try XCTUnwrap(calls.created.first?.first)
        XCTAssertEqual(received.key, item.key)
        XCTAssertEqual(received.data, item.data)
        XCTAssertEqual(received.pairedVideoData, item.pairedVideoData)
        XCTAssertEqual(received.filename, item.filename)
        XCTAssertEqual(received.pairedVideoFilename, item.pairedVideoFilename)
        XCTAssertEqual(received.capturedAt, item.capturedAt)
        XCTAssertEqual(received.location?.coordinate.latitude, item.location?.coordinate.latitude)
        XCTAssertEqual(received.location?.coordinate.longitude, item.location?.coordinate.longitude)
        XCTAssertTrue(received.isDeferredProxy)
        XCTAssertEqual(calls.created.count, 1)
        XCTAssertEqual(calls.readbacks.map(\.0), ["stale-id", "new-id"])
        XCTAssertEqual(calls.saved, [["new-id"]])
    }

    func testBatchReturnsOnlyIdentifiersWithMatchingResourceReadback() async throws {
        let calls = Calls()
        let items = [makeItem(key: "a"), makeItem(key: "b", paired: true), makeItem(key: "c")]
        let writer = DeferredPhotoLibraryWriter(authorization: { true }, createAssets: { values in
            calls.created.append(values); return ["a": "id-a", "b": "id-b", "unrequested": "id-extra"]
        }, readback: { id, names, pair in
            calls.readbacks.append((id, names, pair)); return id == "id-a"
        }, lookup: { _, _, _ in nil }, saved: { calls.saved.append($0) }, readbackRetryDelay: .zero)
        let result = try await writer.savePhotosBatch(items)
        XCTAssertEqual(result, ["a": "id-a"])
        XCTAssertEqual(calls.created.count, 1)
        // RELREVIEW1124: "b" is read back once and retried three more times before it counts as unverified.
        XCTAssertEqual(calls.readbacks.map(\.0), ["id-a"] + Array(repeating: "id-b", count: 4))
        XCTAssertEqual(calls.readbacks.last?.2, "pair.mov")
        XCTAssertEqual(calls.saved, [["id-a"]])
    }

    func testMissingReadbackThrowsAndDoesNotReportAnUnverifiedIdentifier() async throws {
        let calls = Calls()
        let writer = DeferredPhotoLibraryWriter(authorization: { true }, createAssets: { _ in ["photo": "unverified"] },
            readback: { _, _, _ in false }, lookup: { _, _, _ in nil }, saved: { calls.saved.append($0) },
            exists: { _ in false }, readbackRetryDelay: .zero)
        do {
            _ = try await writer.savePhoto(data: Data([1, 2]), filename: "output.heic", capturedAt: Date(), location: nil)
            XCTFail("Readback failure must propagate")
        } catch let error as DeferredPhotoProcessingError {
            guard case .photoLibraryReadbackFailed(let filename) = error else { return XCTFail("Unexpected error: \(error)") }
            XCTAssertEqual(filename, "output.heic")
        }
        XCTAssertEqual(calls.saved, [[]])
    }

    func testReadbackThatSucceedsOnTheSecondLookCreatesOnlyOneAsset() async throws {
        let calls = Calls()
        var attempts = 0
        let writer = DeferredPhotoLibraryWriter(authorization: { true }, createAssets: { items in
            calls.created.append(items); return ["photo": "new-id"]
        }, readback: { _, _, _ in attempts += 1; return attempts >= 2 },
            lookup: { _, _, _ in nil }, saved: { calls.saved.append($0) }, readbackRetryDelay: .zero)
        let identifier = try await writer.savePhoto(
            data: Data([1]), filename: "late.heic", capturedAt: Date(), location: nil)
        XCTAssertEqual(identifier, "new-id")
        XCTAssertEqual(calls.created.count, 1)
        XCTAssertEqual(calls.saved, [["new-id"]])
    }

    func testReadbackFoundByCaptureTimeIsAdoptedWithoutAnotherAsset() async throws {
        let calls = Calls()
        let writer = DeferredPhotoLibraryWriter(authorization: { true }, createAssets: { items in
            calls.created.append(items); return ["photo": "new-id"]
        }, readback: { id, _, _ in id == "found-by-date" },
            lookup: { _, _, _ in "found-by-date" }, saved: { calls.saved.append($0) }, readbackRetryDelay: .zero)
        let result = try await writer.savePhotosBatchResult([makeItem(key: "photo")])
        XCTAssertEqual(result.saved, ["photo": "found-by-date"])
        XCTAssertTrue(result.createdUnverified.isEmpty)
        XCTAssertEqual(calls.created.count, 1)
    }

    func testUnverifiedAssetIsReportedAndAdoptedOnRetryInsteadOfCreatedAgain() async throws {
        let calls = Calls()
        let writer = DeferredPhotoLibraryWriter(authorization: { true }, createAssets: { items in
            calls.created.append(items); return ["photo": "made-id"]
        }, readback: { _, _, _ in false },
            lookup: { _, _, _ in nil }, saved: { calls.saved.append($0) },
            exists: { $0 == "made-id" }, readbackRetryDelay: .zero)
        let result = try await writer.savePhotosBatchResult([makeItem(key: "photo")])
        XCTAssertTrue(result.saved.isEmpty)
        XCTAssertEqual(result.createdUnverified, ["photo": "made-id"])
        XCTAssertEqual(calls.created.count, 1)
        XCTAssertEqual(calls.saved, [[]], "an unverified asset is not reported as saved")
    }

    func testSinglePhotoKeepsItsOwnUnverifiedAssetInsteadOfFailingAndBeingRecreated() async throws {
        let calls = Calls()
        let writer = DeferredPhotoLibraryWriter(authorization: { true }, createAssets: { items in
            calls.created.append(items); return ["photo": "made-id"]
        }, readback: { _, _, _ in false },
            lookup: { _, _, _ in nil }, saved: { calls.saved.append($0) },
            exists: { $0 == "made-id" }, readbackRetryDelay: .zero)
        let identifier = try await writer.savePhoto(makeItem(key: "photo"))
        XCTAssertEqual(identifier, "made-id")
        XCTAssertEqual(calls.created.count, 1)
    }

    func testEmptyBatchAndAuthorizationQueryDoNotCreateAssets() async throws {
        let calls = Calls()
        let writer = DeferredPhotoLibraryWriter(authorization: { false }, createAssets: { values in
            calls.created.append(values); return [:]
        }, readback: { _, _, _ in XCTFail("Empty batch must not read assets"); return false },
            lookup: { _, _, _ in nil }, saved: { calls.saved.append($0) })
        XCTAssertFalse(writer.photosAuthorizationIsGranted())
        let identifiers = try await writer.savePhotosBatch([])
        XCTAssertEqual(identifiers, [:])
        XCTAssertEqual(calls.created.count, 0)
        XCTAssertEqual(calls.saved.count, 0)
    }

    func testTransactionFailureAndCancellationPropagateBeforeReadback() async throws {
        for cancelled in [false, true] {
            let calls = Calls()
            let writer = DeferredPhotoLibraryWriter(authorization: { true }, createAssets: { _ in
                if cancelled { throw CancellationError() }
                throw FixtureFailure.transaction
            }, readback: { _, _, _ in XCTFail("Failed transaction must not read assets"); return false },
                lookup: { _, _, _ in nil }, saved: { calls.saved.append($0) })
            do {
                _ = try await writer.savePhotosBatch([makeItem(key: "original")])
                XCTFail("Transaction failure must propagate")
            } catch is CancellationError {
                XCTAssertTrue(cancelled)
            } catch is FixtureFailure {
                XCTAssertFalse(cancelled)
            }
            XCTAssertEqual(calls.saved.count, 0)
        }
    }

    private func makeItem(key: String, paired: Bool = false) -> DeferredPhotoSaveItem {
        DeferredPhotoSaveItem(key: key, data: Data([1, 2, 3]), filename: "\(key).heic",
            capturedAt: Date(timeIntervalSince1970: 1_700_000_000), location: CLLocation(latitude: 37.5, longitude: 127),
            pairedVideoData: paired ? Data([4, 5, 6]) : nil, pairedVideoFilename: paired ? "pair.mov" : nil)
    }
}

// LOCKSAVE1116 (review #1): Lock Screen captures reach Photos and are removed only after a confirmed save.
// The saver is injected; these tests never touch the user's Photos library or a locked capture session.
final class LockedCaptureSaveTests: XCTestCase {
    private enum SaveFailure: Error { case transaction }
    private actor Recorder {
        var calls: [(String, LockedCaptureImporter.MediaKind)] = []
        func add(_ url: URL, _ kind: LockedCaptureImporter.MediaKind) { calls.append((url.lastPathComponent, kind)) }
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testSavedFilesAreRemovedAndTheReleasedSessionFolderGoes() async throws {
        let root = try makeRoot()
        let source = root.appendingPathComponent("system/session-a")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data([1]).write(to: source.appendingPathComponent("locked-1.jpg"))
        try Data([2]).write(to: source.appendingPathComponent("locked-2.mov"))
        let pending = root.appendingPathComponent("LockedCaptures")
        XCTAssertEqual(try LockedCaptureImporter.copySessionMediaCount(from: source, to: pending), 2)

        let recorder = Recorder()
        let result = try await LockedCaptureImporter.drainPending(root: pending) { url, kind in
            await recorder.add(url, kind)
            return .saved("id-\(url.lastPathComponent)")
        }
        XCTAssertEqual(result.saved, 2)
        XCTAssertEqual(result.remaining, 0)
        let calls = await recorder.calls
        XCTAssertEqual(calls.map(\.0), ["locked-1.jpg", "locked-2.mov"])
        XCTAssertEqual(calls.map(\.1), [.photo, .video])
        let session = pending.appendingPathComponent("session-a")
        // Not released yet: the folder (with its saved markers) stays, and a fresh copy does not save twice.
        XCTAssertTrue(FileManager.default.fileExists(atPath: session.path))
        XCTAssertEqual(try LockedCaptureImporter.pendingMedia(in: session), [])
        XCTAssertEqual(try LockedCaptureImporter.copySessionMediaCount(from: source, to: pending), 2)
        XCTAssertEqual(try LockedCaptureImporter.pendingMedia(in: session), [])

        LockedCaptureImporter.markSessionReleased(root: pending, session: "session-a")
        let second = try await LockedCaptureImporter.drainPending(root: pending) { _, _ in
            XCTFail("nothing is left to save"); return .accessUnavailable
        }
        XCTAssertEqual(second.saved, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: session.path))
    }

    func testMissingAccessAndFailedSavesKeepTheFiles() async throws {
        let root = try makeRoot()
        // A folder an earlier build left behind (no release marker) is adopted.
        let legacy = root.appendingPathComponent("old-session")
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let photo = legacy.appendingPathComponent("locked-a.jpg")
        let video = legacy.appendingPathComponent("locked-b.mov")
        try Data([1]).write(to: photo)
        try Data([2]).write(to: video)

        let denied = try await LockedCaptureImporter.drainPending(root: root) { _, _ in .accessUnavailable }
        XCTAssertEqual(denied.saved, 0)
        XCTAssertEqual(denied.deferredForAccess, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: photo.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: video.path))

        let partial = try await LockedCaptureImporter.drainPending(root: root) { url, _ in
            if url.pathExtension == "mov" { throw SaveFailure.transaction }
            return .saved("photo-id")
        }
        XCTAssertEqual(partial.saved, 1)
        XCTAssertEqual(partial.failed, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: photo.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: video.path))

        _ = try await LockedCaptureImporter.drainPending(root: root) { _, _ in .saved("video-id") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
    }

    func testLaunchArgumentsAreLoggedOnlyInDevelopmentBuilds() {
        let logged = CameraDiagnostics.loggedLaunchArguments(["app", "-CaptureEngineV2", "-x"])
        // The test target does not share the app's compilation conditions, so either form is accepted
        // here; what matters is that nothing else (for example the executable path) is logged.
        XCTAssertTrue(logged == "-CaptureEngineV2 -x" || logged == "not_logged", logged)
    }

    func testDeferredHardwareProbeSurvivesLaterSnapshotRefresh() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        // Review #3: the launch snapshot no longer waits for the GPU lookup or the storage-write probe.
        let base = try XCTUnwrap(CameraDiagnostics(baseDirectoryURL: root).runtimeResourceSnapshot)
        let probe = DeferredHardwareProbe(
            gpuName: "Apple A13 GPU", gpuRecommendedWorkingSetBytes: 7, measuredStorageWriteBytesPerSecond: 1_000
        )
        let applied = probe.applied(to: base.withRuntimeState(
            availableMemoryBytes: 3, residentMemoryBytes: 1, thermalState: "fair", lowPowerMode: true,
            memoryPressure: "normal"
        ))
        XCTAssertEqual(applied.gpuName, "Apple A13 GPU")
        XCTAssertEqual(applied.measuredStorageWriteBytesPerSecond, 1_000)
        XCTAssertEqual(applied.thermalState, "fair")
        XCTAssertEqual(applied.availableMemoryBytes, 3)
    }
}
