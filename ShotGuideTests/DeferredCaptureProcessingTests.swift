import Foundation
import LUTKit
import XCTest
import UIKit
@testable import ShotGuide

final class DeferredCaptureProcessingTests: XCTestCase {
    @MainActor
    func testCAMTUNE913PhotoEnqueuePersistsOriginalAndLUTDespiteCancellation() async throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).jpegData(
            withCompressionQuality: 1
        ) { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let cube = LUTCatalog.identity3D(size: 2)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await DeferredPhotoProcessing.shared.enqueueSinglePhoto(
                nativeResult: CaptureResult(kind: .photo, data: image, mode: .photo),
                lutCube: cube, intensity: 0.73, codec: .jpeg,
                backgroundOnly: false, metadataSnapshot: nil
            )
        }
        let takeID = try await task.value
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: false
        )
        let directory = support.appendingPathComponent("ShotGuide/DeferredPhotos/\(takeID)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(contentsOf: directory.appendingPathComponent("manifest.json"))
        ) as? [String: Any])
        let originals = try XCTUnwrap(manifest["originalFiles"] as? [String: String])
        let originalPath = try XCTUnwrap(originals["original"])
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(originalPath)), image)
        let lutPath = try XCTUnwrap(manifest["lutFile"] as? String)
        let storedCube = try JSONDecoder().decode(
            CubeLUT.self, from: Data(contentsOf: directory.appendingPathComponent(lutPath))
        )
        XCTAssertEqual(storedCube.values, cube.values)
        XCTAssertEqual(manifest["standardIntensity"] as? Double, 0.73)
        XCTAssertEqual(manifest["stage"] as? String, "originalsPersisted")
        XCTAssertEqual((manifest["derivativeFiles"] as? [String: String])?.count, 0)
        XCTAssertEqual((manifest["originalPhotoLibraryIdentifiers"] as? [String: String])?.count, 0)
    }

    func testCAMTUNE913JobRoundTripPreservesCaptureSettingsAndSourceOrder() throws {
        let directory = URL(fileURLWithPath: "/captures/take-913", isDirectory: true)
        let originals = ["back.mov", "front.mov"].map { directory.appendingPathComponent($0) }
        let cube = LUTCatalog.identity3D(size: 2)
        let job = DeferredCaptureJob(
            directory: directory,
            originalVideoURLs: originals,
            metadataSnapshot: nil,
            audioPlan: nil,
            lutCube: cube,
            lutIntensity: 0.73,
            pipConfiguration: nil,
            hud: nil,
            denoise: true,
            dualAspectPlan: nil,
            lutBackgroundOnly: true,
            independentDualAspectConfiguration: nil,
            slowMotion: true
        )
        let decoded = try JSONDecoder().decode(
            DeferredCaptureJob.self,
            from: JSONEncoder().encode(job)
        )
        XCTAssertEqual(decoded.id, job.id)
        XCTAssertEqual(decoded.originalVideoURLs, originals)
        XCTAssertEqual(decoded.directory, directory)
        XCTAssertEqual(decoded.lutIntensity, 0.73)
        XCTAssertEqual(decoded.lutCube?.values, cube.values)
        XCTAssertTrue(decoded.denoise)
        XCTAssertTrue(decoded.lutBackgroundOnly)
        XCTAssertTrue(decoded.slowMotion)
    }

    func testCAMTUNE913PhotosFilenameIsStableAndSeparatesSameNamedTakes() {
        let first = URL(fileURLWithPath: "/captures/take-a/front.mov")
        let second = URL(fileURLWithPath: "/captures/take-b/front.mov")
        let filename = CameraCaptureController.photoLibraryOriginalFilename(for: first)
        XCTAssertEqual(filename, CameraCaptureController.photoLibraryOriginalFilename(for: first))
        XCTAssertNotEqual(filename, CameraCaptureController.photoLibraryOriginalFilename(for: second))
        XCTAssertTrue(filename.hasSuffix("front.mov"))
        XCTAssertNotEqual(filename, first.lastPathComponent)
    }
}
