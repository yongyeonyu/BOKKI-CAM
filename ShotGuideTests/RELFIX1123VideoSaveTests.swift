import Foundation
import XCTest
@testable import ShotGuide

// RELFIX1123: a retired take folder (Photos has the take; its 30 s removal never ran) is not adopted again at the
// next launch, while the same folder without the marker still is (a journal-less take from a kill).
final class RELFIX1123VideoSaveTests: XCTestCase {
    func testRetiredTakeFolderIsNotAdoptedAgain() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("RELFIX1123-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let staging = base.appendingPathComponent("DualCaptures", isDirectory: true)
        let tmp = base.appendingPathComponent("tmp", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        func makeTake() throws -> URL {
            let take = staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: take, withIntermediateDirectories: true)
            try Data(repeating: 1, count: 1_024).write(to: take.appendingPathComponent("ShotGuide-\(UUID().uuidString).mov"))
            return take
        }
        let retired = try makeTake()
        try DeferredCaptureProcessing.writeRetiredTake(in: retired, jobID: UUID())
        let orphan = try makeTake()
        var environment = DeferredCaptureProcessing.OrphanAdoptionEnvironment(
            staging: staging, tmp: tmp, launchedAt: Date().addingTimeInterval(60))
        environment.isComplete = { _ in true }
        environment.isInPhotos = { _ in false }
        environment.makeSelfContained = { $0 }
        let plan = await DeferredCaptureProcessing.prepareOrphanAdoption(environment)
        XCTAssertEqual(plan.takes.map(\.directory.lastPathComponent), [orphan.lastPathComponent])
        XCTAssertTrue(FileManager.default.fileExists(atPath: retired.path), "adoption never removes a retired take")
    }

    func testRetiredMarkerReadsBackAndAnUnreadableOneStillCounts() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("RELFIX1123-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertNil(DeferredCaptureProcessing.readRetiredTake(in: folder))
        let id = UUID()
        try DeferredCaptureProcessing.writeRetiredTake(in: folder, jobID: id)
        XCTAssertEqual(DeferredCaptureProcessing.readRetiredTake(in: folder)?.jobID, id)
        try Data("{".utf8).write(to: folder.appendingPathComponent(DeferredCaptureProcessing.retiredTakeName))
        XCTAssertNotNil(DeferredCaptureProcessing.readRetiredTake(in: folder))
    }
}
