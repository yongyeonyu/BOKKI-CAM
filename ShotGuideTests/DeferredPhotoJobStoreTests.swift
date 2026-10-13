import CameraCore
import Foundation
import LUTKit
import XCTest
@testable import ShotGuide

// RFC0061006: Exercise durable IO in a generated root without starting an app queue.
final class DeferredPhotoJobStoreTests: XCTestCase {
    private var fixture: URL!
    private var store: DeferredPhotoJobStore!

    override func setUpWithError() throws {
        fixture = FileManager.default.temporaryDirectory
            .appendingPathComponent("RFC0061006-Store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        fixture = fixture.standardizedFileURL
        store = DeferredPhotoJobStore(applicationSupportDirectory: fixture)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: fixture)
    }

    func testManifestRoundtripRetainsOriginalPairCheckpointsAndFailures() throws {
        let directory = try store.jobDirectory(for: "take-1", create: true)
        let source = Data("original pixels".utf8)
        let paired = Data("paired video".utf8)
        try DeferredPhotoJobStore.write(source, to: directory.appendingPathComponent("originals/source.heic"))
        try DeferredPhotoJobStore.write(paired, to: directory.appendingPathComponent("auxiliary/source.mov"))
        let job = makeJob(takeID: "take-1", nativeMetadata: ["resourceType": "photoProxy", "orientation": "6"],
            originalFiles: ["original": "originals/source.heic"], auxiliaryFiles: ["pairedVideo": "auxiliary/source.mov"],
            derivativeFiles: ["processed": "processed/output.heic"],
            derivativePairedVideoFiles: ["processed": "processed/output.mov"],
            compositionFiles: ["ultraWide": "composition/output.heic"],
            originalPhotoLibraryIdentifiers: ["original": "original-id"],
            derivativePhotoLibraryIdentifiers: ["processed": "processed-id"],
            compositionPhotoLibraryIdentifiers: ["ultraWide": "composition-id"],
            failures: ["output:processed": "retry reason"], stage: .outputsPersisted)
        for _ in 0..<2 { try DeferredPhotoJobStore.persist(job, at: directory) }
        let loaded = try DeferredPhotoJobStore.loadJob(at: directory)
        XCTAssertEqual(loaded.schemaVersion, 3)
        XCTAssertEqual(loaded.takeID, job.takeID)
        XCTAssertEqual(loaded.createdAt, job.createdAt)
        XCTAssertEqual(loaded.nativeMetadata, job.nativeMetadata)
        XCTAssertEqual(loaded.originalFiles, job.originalFiles)
        XCTAssertEqual(loaded.auxiliaryFiles, job.auxiliaryFiles)
        XCTAssertEqual(loaded.derivativeFiles, job.derivativeFiles)
        XCTAssertEqual(loaded.derivativePairedVideoFiles, job.derivativePairedVideoFiles)
        XCTAssertEqual(loaded.compositionFiles, job.compositionFiles)
        XCTAssertEqual(loaded.originalPhotoLibraryIdentifiers, job.originalPhotoLibraryIdentifiers)
        XCTAssertEqual(loaded.derivativePhotoLibraryIdentifiers, job.derivativePhotoLibraryIdentifiers)
        XCTAssertEqual(loaded.compositionPhotoLibraryIdentifiers, job.compositionPhotoLibraryIdentifiers)
        XCTAssertEqual(loaded.failures, job.failures)
        XCTAssertEqual(loaded.stage, .outputsPersisted)
        XCTAssertEqual(loaded.storagePolicy, .originalAndProcessed)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("originals/source.heic")), source)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("auxiliary/source.mov")), paired)
    }

    func testOlderSchemasKeepLegacyDefaultsAndNewFieldsOptional() throws {
        let directory = try store.jobDirectory(for: "old", create: true)
        try DeferredPhotoJobStore.persist(makeJob(takeID: "old"), at: directory)
        let url = directory.appendingPathComponent("manifest.json")
        let current = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let versions: [Int?] = [nil, 1, 2, 3]
        for version in versions {
            var payload = current
            payload["schemaVersion"] = version
            for key in ["storagePolicy", "saveToPhotos", "createdAt", "stage", "nativeMetadata", "auxiliaryFiles",
                "derivativeFiles", "derivativePairedVideoFiles", "compositionFiles", "failures", "portraitEffects",
                "portraitLightingEffect", "portraitLightingIntensity"] { payload.removeValue(forKey: key) }
            try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]).write(to: url, options: .atomic)
            let loaded = try DeferredPhotoJobStore.loadJob(at: directory)
            XCTAssertEqual(loaded.schemaVersion, version ?? 1)
            XCTAssertEqual(loaded.storagePolicy, version == 3 ? .processedOnly : .originalAndProcessed)
            XCTAssertTrue(loaded.saveToPhotos)
            XCTAssertEqual(loaded.createdAt, .distantPast)
            XCTAssertEqual(loaded.stage, .originalsPersisted)
            XCTAssertEqual(loaded.derivativePairedVideoFiles, [:])
            XCTAssertEqual(loaded.failures, [:])
            XCTAssertFalse(loaded.hasPortraitEffectsConfiguration)
        }
    }

    func testIP11V1013AUnchangedCheckpointPreservesBytesAndModificationDate() throws {
        let directory = try store.jobDirectory(for: "unchanged", create: true)
        let job = makeJob(takeID: "unchanged", stage: .completed)
        try DeferredPhotoJobStore.persist(job, at: directory)
        let url = directory.appendingPathComponent("manifest.json")
        let bytes = try Data(contentsOf: url)
        let date = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        for _ in 0..<3 { try DeferredPhotoJobStore.persist(job, at: directory) }
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date, date)
    }

    func testIP11V1013AChangedCheckpointStillPersistsAtomically() throws {
        let directory = try store.jobDirectory(for: "changed", create: true)
        var job = makeJob(takeID: "changed", stage: .originalsPersisted)
        try DeferredPhotoJobStore.persist(job, at: directory)
        let url = directory.appendingPathComponent("manifest.json")
        let oldBytes = try Data(contentsOf: url)
        job.stage = .completed
        try DeferredPhotoJobStore.persist(job, at: directory)
        XCTAssertNotEqual(try Data(contentsOf: url), oldBytes)
        XCTAssertEqual(try DeferredPhotoJobStore.loadJob(at: directory).stage, .completed)
    }

    func testFutureSchemaAndCorruptManifestRemainUnchangedAfterReadFailure() throws {
        let directory = try store.jobDirectory(for: "future", create: true)
        try DeferredPhotoJobStore.persist(makeJob(takeID: "future"), at: directory)
        let url = directory.appendingPathComponent("manifest.json")
        var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        payload["schemaVersion"] = 4
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        try data.write(to: url, options: .atomic)
        XCTAssertThrowsError(try DeferredPhotoJobStore.loadJob(at: directory)) { error in
            guard let typed = error as? DeferredPhotoProcessingError,
                  case .unsupportedSchemaVersion(let version) = typed else { return XCTFail("Unexpected error: \(error)") }
            XCTAssertEqual(version, 4)
        }
        XCTAssertEqual(try Data(contentsOf: url), data)
        let corrupt = Data("{invalid".utf8)
        try corrupt.write(to: url, options: .atomic)
        XCTAssertThrowsError(try DeferredPhotoJobStore.loadJob(at: directory))
        XCTAssertEqual(try Data(contentsOf: url), corrupt)
    }

    func testWorkingFilesLoadOriginalAndPairAndRejectEmptyData() throws {
        let directory = try store.jobDirectory(for: "files", create: true)
        let original = Data([1, 2, 3])
        let pair = Data([4, 5, 6])
        try DeferredPhotoJobStore.write(original, to: directory.appendingPathComponent("originals/photo.heic"))
        try DeferredPhotoJobStore.write(pair, to: directory.appendingPathComponent("auxiliary/pair.mov"))
        XCTAssertEqual(try DeferredPhotoJobStore.loadFiles(["photo": "originals/photo.heic", "pair": "auxiliary/pair.mov"], from: directory),
            ["photo": original, "pair": pair])
        XCTAssertEqual(DeferredPhotoJobStore.optionalData(at: "auxiliary/pair.mov", in: directory), pair)
        XCTAssertTrue(DeferredPhotoJobStore.fileExists("originals/photo.heic", in: directory))
        try DeferredPhotoJobStore.write(Data(), to: directory.appendingPathComponent("empty.heic"))
        XCTAssertThrowsError(try DeferredPhotoJobStore.loadFiles(["empty": "empty.heic"], from: directory))
        XCTAssertNil(DeferredPhotoJobStore.optionalData(at: "empty.heic", in: directory))
        XCTAssertFalse(DeferredPhotoJobStore.fileExists("empty.heic", in: directory))
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("originals/photo.heic")), original)
    }

    func testInvalidStoredPathsDoNotReadOutsideTheTake() throws {
        let directory = try store.jobDirectory(for: "paths", create: true)
        let outside = fixture.appendingPathComponent("outside.heic")
        let original = Data("external original".utf8)
        try original.write(to: outside)
        for value in ["../outside.heic", "/outside.heic", "a//b", "a\\b"] {
            XCTAssertThrowsError(try DeferredPhotoJobStore.loadFiles(["bad": value], from: directory))
            XCTAssertNil(DeferredPhotoJobStore.optionalData(at: value, in: directory))
            XCTAssertFalse(DeferredPhotoJobStore.fileExists(value, in: directory))
        }
        XCTAssertEqual(try Data(contentsOf: outside), original)
    }

    func testLUTSnapshotRoundtripAndLegacyIdentifierMismatchPreserveSource() throws {
        let directory = try store.jobDirectory(for: "lut", create: true)
        let identity = LUTCatalog.identity3D(size: 2)
        let descriptor = LUTDescriptor(identifier: "custom/portrait", name: "Fixture", source: identity.descriptor.source,
            dimension: identity.descriptor.dimension, size: identity.descriptor.size)
        let cube = try CubeLUT(descriptor: descriptor, title: "Fixture", domainMinimum: identity.domainMinimum,
            domainMaximum: identity.domainMaximum, values: identity.values)
        let relative = try DeferredPhotoJobStore.persistLUT(cube, in: directory)
        XCTAssertEqual(relative, "lut/custom_portrait.cube.json")
        XCTAssertEqual(try DeferredPhotoJobStore.loadLUT(at: relative, directory: directory), cube)
        let legacy = fixture.appendingPathComponent("legacy", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let snapshot = legacy.appendingPathComponent("lut-snapshot.json")
        let data = try JSONEncoder().encode(cube)
        try data.write(to: snapshot)
        XCTAssertThrowsError(try DeferredPhotoJobStore.persistLegacyLUTSnapshot(requestedIdentifier: "another", from: legacy, to: directory))
        XCTAssertEqual(try Data(contentsOf: snapshot), data)
        XCTAssertEqual(try DeferredPhotoJobStore.persistLegacyLUTSnapshot(requestedIdentifier: cube.descriptor.identifier,
            from: legacy, to: directory), relative)
        XCTAssertEqual(try Data(contentsOf: snapshot), data)
        XCTAssertEqual(try DeferredPhotoJobStore.loadLUT(at: relative, directory: directory), cube)
    }

    func testDiscoveryIsSortedSkipsHiddenAndReadDoesNotCreateRoot() throws {
        XCTAssertNil(store.jobDirectories())
        XCTAssertFalse(FileManager.default.fileExists(atPath: try store.jobRoot(create: false).path))
        XCTAssertThrowsError(try store.jobDirectory(for: "missing", create: false))
        for name in ["z-take", "a-take", ".hidden"] { _ = try store.jobDirectory(for: name, create: true) }
        try Data("not a job".utf8).write(to: store.jobRoot(create: false).appendingPathComponent("plain-file"))
        XCTAssertEqual(store.jobDirectories()?.map(\.lastPathComponent), ["a-take", "z-take"])
        XCTAssertEqual(try store.legacyPendingRoot().lastPathComponent, "Pending")
    }

    func testLegacyRetirementNeverOverwritesAnExistingRetiredDirectory() throws {
        let legacyRoot = try store.legacyPendingRoot()
        let directory = legacyRoot.appendingPathComponent("take", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appendingPathComponent("source.heic")
        let original = Data("original legacy".utf8)
        try original.write(to: source)
        store.moveLegacyDirectoryAside(directory, takeID: "take")
        let retired = legacyRoot.appendingPathComponent(".migrated-take/source.heic")
        XCTAssertEqual(try Data(contentsOf: retired), original)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let later = Data("later pending".utf8)
        try later.write(to: source)
        store.moveLegacyDirectoryAside(directory, takeID: "take")
        XCTAssertEqual(try Data(contentsOf: source), later)
        XCTAssertEqual(try Data(contentsOf: retired), original)
    }

    private func makeJob(takeID: String, nativeMetadata: [String: String] = [:],
        originalFiles: [String: String] = ["original": "originals/source.heic"], auxiliaryFiles: [String: String] = [:],
        derivativeFiles: [String: String] = [:], derivativePairedVideoFiles: [String: String] = [:], compositionFiles: [String: String] = [:],
        originalPhotoLibraryIdentifiers: [String: String] = [:], derivativePhotoLibraryIdentifiers: [String: String] = [:],
        compositionPhotoLibraryIdentifiers: [String: String] = [:], failures: [String: String] = [:],
        stage: DeferredPhotoJobStage = .originalsPersisted) -> DeferredPhotoJobManifest {
        DeferredPhotoJobManifest(kind: .singlePhoto, takeID: takeID, photoCodec: .heif,
            metadataSnapshot: nil, nativeMetadata: nativeMetadata, originalFiles: originalFiles, auxiliaryFiles: auxiliaryFiles,
            lutFile: nil, saveToPhotos: true, createdAt: Date(timeIntervalSince1970: 1_700_000_000), storagePolicy: .originalAndProcessed,
            derivativeFiles: derivativeFiles, derivativePairedVideoFiles: derivativePairedVideoFiles, compositionFiles: compositionFiles,
            originalPhotoLibraryIdentifiers: originalPhotoLibraryIdentifiers, derivativePhotoLibraryIdentifiers: derivativePhotoLibraryIdentifiers,
            compositionPhotoLibraryIdentifiers: compositionPhotoLibraryIdentifiers, failures: failures, stage: stage)
    }
}
