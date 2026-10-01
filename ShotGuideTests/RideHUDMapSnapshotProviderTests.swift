import Foundation
import UIKit
import XCTest
@testable import ShotGuide

final class RideHUDMapSnapshotProviderTests: XCTestCase {
    func testMAPHUD1001MapMaskFadesGraduallyIntoOpaqueBody() throws {
        let mask = try XCTUnwrap(RideHUDMapSnapshotProvider.makeMapMask(size: CGSize(width: 8, height: 200)))
        let data = try XCTUnwrap(mask.dataProvider?.data)
        let bytes = try XCTUnwrap(CFDataGetBytePtr(data))
        let levels = [0, 20, 40, 60, 100].map { Int(bytes[$0 * mask.bytesPerRow + 4]) }
        print("MAPHUD1001 alpha rows 0/20/40/60/100: \(levels)")
        XCTAssertLessThan(levels[0], 10)
        XCTAssertTrue((25...65).contains(levels[1]))
        XCTAssertTrue((110...145).contains(levels[2]))
        XCTAssertTrue((200...240).contains(levels[3]))
        XCTAssertGreaterThanOrEqual(levels[4], 250)
        XCTAssertEqual(levels.sorted(), levels)
    }

    func testLoadValidatedReturnsNilForAbsentOrMismatchedCache() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let timeline = RideTelemetryTimeline()
        let size = CGSize(width: 8, height: 8)

        XCTAssertNil(try RideHUDMapSnapshotProvider.loadValidated(
            cacheDirectory: directory,
            timeline: timeline,
            commonStartSeconds: 10,
            duration: 0,
            size: size
        ))

        try writeManifest(
            in: directory,
            signature: "mismatched",
            commonStartSeconds: 10,
            duration: 0,
            size: size,
            samples: [["mediaSeconds": 0.0, "fileName": NSNull()]]
        )
        XCTAssertNil(try RideHUDMapSnapshotProvider.loadValidated(
            cacheDirectory: directory,
            timeline: timeline,
            commonStartSeconds: 10,
            duration: 0,
            size: size
        ))
    }

    func testLoadValidatedAcceptsCompleteNoGPSSnapshot() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let timeline = RideTelemetryTimeline()
        let size = CGSize(width: 8, height: 8)
        let signature = try RideHUDMapSnapshotProvider.cacheInputSignature(
            timeline: timeline,
            commonStartSeconds: 10,
            duration: 0,
            size: size
        )
        try writeManifest(
            in: directory,
            signature: signature,
            commonStartSeconds: 10,
            duration: 0,
            size: size,
            samples: [["mediaSeconds": 0.0, "fileName": NSNull()]]
        )

        let snapshots = try XCTUnwrap(try RideHUDMapSnapshotProvider.loadValidated(
            cacheDirectory: directory,
            timeline: timeline,
            commonStartSeconds: 10,
            duration: 0,
            size: size
        ))
        XCTAssertNil(snapshots.value(atMediaSeconds: 0))
        XCTAssertFalse(snapshots.hasReadbackFailure)
    }

    func testLoadValidatedReadsPNGAndReportsLaterReadbackFailure() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let timeline = RideTelemetryTimeline()
        let size = CGSize(width: 8, height: 8)
        let signature = try RideHUDMapSnapshotProvider.cacheInputSignature(
            timeline: timeline,
            commonStartSeconds: 10,
            duration: 0,
            size: size
        )
        let fileName = "map-\(signature)-test.png"
        let fileURL = directory.appendingPathComponent(fileName)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.systemCyan.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        try XCTUnwrap(image.pngData()).write(to: fileURL)
        try writeManifest(
            in: directory,
            signature: signature,
            commonStartSeconds: 10,
            duration: 0,
            size: size,
            samples: [["mediaSeconds": 0.0, "fileName": fileName]]
        )

        let snapshots = try XCTUnwrap(try RideHUDMapSnapshotProvider.loadValidated(
            cacheDirectory: directory,
            timeline: timeline,
            commonStartSeconds: 10,
            duration: 0,
            size: size
        ))
        XCTAssertEqual(snapshots.commonStartSeconds, 10)
        XCTAssertEqual(snapshots.duration, 0)
        XCTAssertNil(snapshots.value(atHostSeconds: 9.99))
        XCTAssertNotNil(snapshots.value(atHostSeconds: 10))
        XCTAssertNil(snapshots.value(atHostSeconds: 10.01))
        XCTAssertNotNil(snapshots.value(atMediaSeconds: 0))
        XCTAssertFalse(snapshots.hasReadbackFailure)

        let secondSnapshots = try XCTUnwrap(try RideHUDMapSnapshotProvider.loadValidated(
            cacheDirectory: directory,
            timeline: timeline,
            commonStartSeconds: 10,
            duration: 0,
            size: size
        ))
        try FileManager.default.removeItem(at: fileURL)
        XCTAssertNil(secondSnapshots.value(atMediaSeconds: 0))
        XCTAssertEqual(
            secondSnapshots.readbackFailure,
            .missingFile(fileName)
        )
    }

    func testCorruptedManifestThrowsInsteadOfReturningNil() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("not-json".utf8).write(
            to: directory.appendingPathComponent("manifest.json")
        )
        XCTAssertThrowsError(try RideHUDMapSnapshotProvider.loadValidated(
            cacheDirectory: directory,
            timeline: RideTelemetryTimeline(),
            commonStartSeconds: 10,
            duration: 0,
            size: CGSize(width: 8, height: 8)
        )) { error in
            guard case RideHUDMapSnapshotProvider.ProviderError.corruptedCache = error else {
                return XCTFail("Expected corrupted cache error, got \(error)")
            }
        }
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RideHUDMapTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func writeManifest(
        in directory: URL,
        signature: String,
        commonStartSeconds: Double,
        duration: Double,
        size: CGSize,
        samples: [[String: Any]]
    ) throws {
        let object: [String: Any] = [
            "version": 2,
            "inputSignature": signature,
            "commonStartSeconds": commonStartSeconds,
            "duration": duration,
            "width": Double(size.width),
            "height": Double(size.height),
            "samples": samples
        ]
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        try data.write(to: directory.appendingPathComponent("manifest.json"))
    }
}
