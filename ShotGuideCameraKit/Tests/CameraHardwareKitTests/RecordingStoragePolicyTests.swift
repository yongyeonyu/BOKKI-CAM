import XCTest
@testable import CameraHardwareKit

/// STORAGE1114: free storage and a take.
final class RecordingStoragePolicyTests: XCTestCase {
    func testATakeDoesNotStartBelowTheStartLimit() {
        XCTAssertEqual(RecordingStoragePolicy.decision(freeBytes: RecordingStoragePolicy.startBytes - 1, isRecording: false), .refuseStart)
        XCTAssertEqual(RecordingStoragePolicy.decision(freeBytes: RecordingStoragePolicy.startBytes, isRecording: false), .proceed)
    }

    func testARunningTakeStopsOnlyBelowTheStopLimit() {
        // Between the two limits a running take goes on: it was allowed to start and still has room to finish.
        XCTAssertEqual(RecordingStoragePolicy.decision(freeBytes: RecordingStoragePolicy.startBytes - 1, isRecording: true), .proceed)
        XCTAssertEqual(RecordingStoragePolicy.decision(freeBytes: RecordingStoragePolicy.stopBytes, isRecording: true), .proceed)
        XCTAssertEqual(RecordingStoragePolicy.decision(freeBytes: RecordingStoragePolicy.stopBytes - 1, isRecording: true), .stopAndSave)
    }

    func testAReadingThatFailedNeverBlocksOrStops() {
        for reading in [nil, 0, -1] as [Int64?] {
            XCTAssertEqual(RecordingStoragePolicy.decision(freeBytes: reading, isRecording: false), .proceed)
            XCTAssertEqual(RecordingStoragePolicy.decision(freeBytes: reading, isRecording: true), .proceed)
        }
    }

    func testTheStopLimitLeavesRoomBelowTheStartLimit() {
        XCTAssertLessThan(RecordingStoragePolicy.stopBytes, RecordingStoragePolicy.startBytes)
        XCTAssertGreaterThan(RecordingStoragePolicy.stopBytes, 0)
    }

    func testFreeBytesReadsThisVolume() throws {
        let free = try XCTUnwrap(RecordingStoragePolicy.freeBytes(at: FileManager.default.temporaryDirectory))
        XCTAssertGreaterThan(free, 0)
    }
}
