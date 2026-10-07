import AVFoundation
import Foundation
import UIKit
import XCTest
@testable import ShotGuide

@MainActor
final class PhotoLibraryPickerSelectionTests: XCTestCase {
    func testImageCopyIsPublishedAndClearPreservesTheOriginal() async throws {
        let fixture = try Fixture()
        let selection = PhotoLibraryPickerSelection()
        defer { selection.clear(); fixture.remove() }
        selection.load(isImage: true, copiedFile: { try fixture.copy(named: "image-copy") })
        try await waitUntil { selection.fileURL != nil }
        let owned = try XCTUnwrap(selection.fileURL)
        XCTAssertNotNil(selection.image)
        XCTAssertNil(selection.player)
        XCTAssertTrue(FileManager.default.fileExists(atPath: owned.path))
        selection.clear()
        XCTAssertNil(selection.image)
        XCTAssertNil(selection.player)
        XCTAssertNil(selection.fileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: owned.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.original.path))
    }

    func testVideoCopyBelongsToThePlayerAndClearPreservesTheOriginal() async throws {
        let fixture = try Fixture()
        let selection = PhotoLibraryPickerSelection()
        defer { selection.clear(); fixture.remove() }
        // This fixture tests URL/file ownership, not whether a movie decodes.
        selection.load(isImage: false, copiedFile: { try fixture.copy(named: "video-copy") })
        try await waitUntil { selection.player != nil }
        let owned = try XCTUnwrap(selection.fileURL)
        let player = try XCTUnwrap(selection.player)
        let asset = try XCTUnwrap(player.currentItem?.asset as? AVURLAsset)
        XCTAssertEqual(asset.url, owned)
        XCTAssertNil(selection.image)
        selection.clear()
        XCTAssertEqual(player.rate, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: owned.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.original.path))
    }

    func testNilPickerItemClearsThePreviousCopy() async throws {
        let fixture = try Fixture()
        let selection = PhotoLibraryPickerSelection()
        defer { selection.clear(); fixture.remove() }
        selection.load(isImage: true, copiedFile: { try fixture.copy(named: "previous-copy") })
        try await waitUntil { selection.fileURL != nil }
        let owned = try XCTUnwrap(selection.fileURL)
        selection.load(nil)
        XCTAssertNil(selection.image)
        XCTAssertNil(selection.player)
        XCTAssertNil(selection.fileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: owned.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.original.path))
    }

    func testCancelledTransferDisposesItsLateCopy() async throws {
        let fixture = try Fixture()
        let selection = PhotoLibraryPickerSelection()
        defer { selection.clear(); fixture.remove() }
        var pending: CheckedContinuation<URL?, Never>?
        selection.load(isImage: true, copiedFile: {
            await withCheckedContinuation { pending = $0 }
        })
        try await waitUntil { pending != nil }
        selection.clear()
        let late = try fixture.copy(named: "late-cancelled-copy")
        pending?.resume(returning: late)
        pending = nil
        try await waitUntil { !FileManager.default.fileExists(atPath: late.path) }
        XCTAssertNil(selection.image)
        XCTAssertNil(selection.player)
        XCTAssertNil(selection.fileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.original.path))
    }

    func testReplacementRejectsTheOldLateCopyAndKeepsTheNewSelection() async throws {
        let fixture = try Fixture()
        let selection = PhotoLibraryPickerSelection()
        defer { selection.clear(); fixture.remove() }
        var pending: CheckedContinuation<URL?, Never>?
        selection.load(isImage: true, copiedFile: {
            await withCheckedContinuation { pending = $0 }
        })
        try await waitUntil { pending != nil }
        let current = try fixture.copy(named: "current-copy")
        selection.load(isImage: true, copiedFile: { current })
        try await waitUntil { selection.fileURL == current }
        let image = try XCTUnwrap(selection.image)
        let stale = try fixture.copy(named: "stale-copy")
        pending?.resume(returning: stale)
        pending = nil
        try await waitUntil { !FileManager.default.fileExists(atPath: stale.path) }
        XCTAssertEqual(selection.fileURL, current)
        XCTAssertTrue(selection.image === image)
        XCTAssertTrue(FileManager.default.fileExists(atPath: current.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.original.path))
    }

    func testEmptyTransferRemovesThePriorSelectionWithoutInventingMedia() async throws {
        let fixture = try Fixture()
        let selection = PhotoLibraryPickerSelection()
        defer { selection.clear(); fixture.remove() }
        selection.load(isImage: true, copiedFile: { try fixture.copy(named: "prior-copy") })
        try await waitUntil { selection.fileURL != nil }
        let previous = try XCTUnwrap(selection.fileURL)
        var returned = false
        selection.load(isImage: true, copiedFile: { returned = true; return nil })
        try await waitUntil { returned }
        XCTAssertNil(selection.image)
        XCTAssertNil(selection.player)
        XCTAssertNil(selection.fileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: previous.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.original.path))
    }

    func testTransferErrorLeavesTheOriginalAndNoSelectedMedia() async throws {
        let fixture = try Fixture()
        let selection = PhotoLibraryPickerSelection()
        defer { selection.clear(); fixture.remove() }
        var returned = false
        selection.load(isImage: true, copiedFile: {
            returned = true
            throw CocoaError(.fileReadNoSuchFile)
        })
        try await waitUntil { returned }
        XCTAssertNil(selection.image)
        XCTAssertNil(selection.player)
        XCTAssertNil(selection.fileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.original.path))
    }

    func testOwnerReleaseDisposesItsPublishedCopy() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var selection: PhotoLibraryPickerSelection? = .init()
        weak let released = selection
        selection?.load(isImage: true, copiedFile: { try fixture.copy(named: "released-copy") })
        try await waitUntil { selection?.fileURL != nil }
        let owned = try XCTUnwrap(selection?.fileURL)
        selection = nil
        try await waitUntil { released == nil }
        XCTAssertFalse(FileManager.default.fileExists(atPath: owned.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.original.path))
    }

    func testTransferDoesNotRetainTheOwnerAndDisposesAReturnAfterRelease() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var selection: PhotoLibraryPickerSelection? = .init()
        weak let released = selection
        var pending: CheckedContinuation<URL?, Never>?
        selection?.load(isImage: true, copiedFile: {
            await withCheckedContinuation { pending = $0 }
        })
        try await waitUntil { pending != nil }
        selection = nil
        XCTAssertNil(released)
        let late = try fixture.copy(named: "late-released-copy")
        pending?.resume(returning: late)
        pending = nil
        try await waitUntil { !FileManager.default.fileExists(atPath: late.path) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.original.path))
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while !condition() && ProcessInfo.processInfo.systemUptime < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(condition(), "Picker ownership transition did not settle")
    }

    private struct Fixture {
        let directory: URL
        let original: URL

        init() throws {
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("RFC0101006-picker-tests-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            original = directory.appendingPathComponent("original.png")
            let data = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGP4DwQACfsD/fteaysAAAAASUVORK5CYII=")!
            try data.write(to: original)
        }

        func copy(named name: String) throws -> URL {
            let destination = directory.appendingPathComponent(name)
            try FileManager.default.copyItem(at: original, to: destination)
            return destination
        }

        func remove() {
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
