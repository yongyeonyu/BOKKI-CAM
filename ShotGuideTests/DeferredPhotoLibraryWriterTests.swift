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
        }, lookup: { _, _, _ in nil }, saved: { calls.saved.append($0) })
        let result = try await writer.savePhotosBatch(items)
        XCTAssertEqual(result, ["a": "id-a"])
        XCTAssertEqual(calls.created.count, 1)
        XCTAssertEqual(calls.readbacks.map(\.0), ["id-a", "id-b"])
        XCTAssertEqual(calls.readbacks.last?.2, "pair.mov")
        XCTAssertEqual(calls.saved, [["id-a"]])
    }

    func testMissingReadbackThrowsAndDoesNotReportAnUnverifiedIdentifier() async throws {
        let calls = Calls()
        let writer = DeferredPhotoLibraryWriter(authorization: { true }, createAssets: { _ in ["photo": "unverified"] },
            readback: { _, _, _ in false }, lookup: { _, _, _ in nil }, saved: { calls.saved.append($0) })
        do {
            _ = try await writer.savePhoto(data: Data([1, 2]), filename: "output.heic", capturedAt: Date(), location: nil)
            XCTFail("Readback failure must propagate")
        } catch let error as DeferredPhotoProcessingError {
            guard case .photoLibraryReadbackFailed(let filename) = error else { return XCTFail("Unexpected error: \(error)") }
            XCTAssertEqual(filename, "output.heic")
        }
        XCTAssertEqual(calls.saved, [[]])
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
