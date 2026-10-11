import Foundation
import XCTest
@testable import CameraCore

final class CameraSessionLogExporterTests: XCTestCase {
    func testStreamingExportPreservesUTF8OrderAndAllOwnedRecordsAcrossSegments() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.jsonl")
        var data = Data()
        var expected = [Int]()
        for index in 0..<2_000 {
            let ours = index % 3 == 0
            data.append(try JSONSerialization.data(withJSONObject: [
                "sessionID": ours ? "current" : "other", "index": index,
                "text": String(repeating: "가나다 🌿", count: 10)
            ], options: [.sortedKeys]))
            if index != 1_999 { data.append(0x0A) }
            if ours { expected.append(index) }
        }
        try data.write(to: source)
        let destination = directory.appendingPathComponent("export")
        let names = try CameraSessionLogExporter.export(source: source, directory: destination,
            sessionID: "current", maximumSegmentBytes: 8_192)
        XCTAssertGreaterThan(names.count, 1)
        var actual = [Int]()
        for name in names {
            let segment = try Data(contentsOf: destination.appendingPathComponent(name))
            XCTAssertLessThanOrEqual(segment.count, 8_192)
            for line in segment.split(separator: 0x0A) {
                let row = try XCTUnwrap(JSONSerialization.jsonObject(with: line) as? [String: Any])
                XCTAssertEqual(row["sessionID"] as? String, "current")
                actual.append(try XCTUnwrap(row["index"] as? Int))
            }
        }
        XCTAssertEqual(actual, expected)
        XCTAssertEqual(try Data(contentsOf: source), data)
    }

    func testUnterminatedOversizedRecordFailsWithoutUnboundedMemory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.jsonl")
        try Data(repeating: 65, count: 1_100_000).write(to: source)
        XCTAssertThrowsError(try CameraSessionLogExporter.export(source: source,
            directory: directory.appendingPathComponent("export"), sessionID: "current"))
    }
}
