import XCTest
import Photos
@testable import ShotGuide

final class CameraRecordingRepeatProbeTests: XCTestCase {
    func testREC11T1004SavedOneTickLeadingEditIsProvenByFullMediaReadback() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(CameraPerformanceProbe.enabled,
                          "Opt-in physical saved-media readback")
        try XCTSkipUnless(environment["SHOTGUIDE_RECORDING_REGRESSION_ASSET_IDS"] != nil,
                          "Requires exact user-authorized physical take asset IDs")
        let value = try XCTUnwrap(environment["SHOTGUIDE_RECORDING_REGRESSION_ASSET_IDS"],
                                  "Pass exact assets from the failed physical take")
        let identifiers = value.split(separator: ";").map(String.init)
        XCTAssertEqual(identifiers.count, 3)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("REC11T1004-readback-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let assets = try await CameraPerformanceProbe().exportSavedAssets(
            to: directory, expectsAudio: true, identifiers: identifiers
        )
        XCTAssertEqual(Set(assets.compactMap { $0["photo_library_identifier"] }), Set(identifiers))
        let oneTick = try XCTUnwrap(assets.first {
            guard let emptyDuration = Double($0["leading_empty_segment_duration_seconds"] ?? ""),
                  let quantum = Double($0["encoded_video_output_pts_quantum_seconds"] ?? "") else { return false }
            return emptyDuration > 0 && abs(emptyDuration - quantum) < 0.00000001
        })
        XCTAssertEqual(oneTick["leading_gap_status"], "verified")
        XCTAssertEqual(oneTick["verified_leading_gap_decoded_frames"], "1")
        for asset in assets {
            XCTAssertEqual(asset["decoded_encoded_output_pts_match"], "true")
            XCTAssertEqual(asset["decoded_actual_black_frames"], "0")
            XCTAssertEqual(asset["pts_regressions"], "0")
            XCTAssertGreaterThan(Int(asset["audio_samples"] ?? "") ?? 0, 0)
        }
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: assets,
            options: [.sortedKeys]), uniformTypeIdentifier: "public.json")
        attachment.name = "REC11T1004-one-tick-physical-Photos-readback"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // SOAK301005: a malformed allowlist must never delete any library asset.
    func testSOAK301005CleanupRejectsEmptyDuplicateAndMissingIDsWithoutMutation() async throws {
        try XCTSkipUnless(CameraPerformanceProbe.enabled, "Explicit saved-media acceptance only")
        let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(access == .authorized || access == .limited, "Existing Photos read-write authorization required")
        let countBefore = PHAsset.fetchAssets(with: nil).count
        let missing = UUID().uuidString + "/L0/001"
        let cases: [([String], String)] = [
            ([], "delete_identifier_list_invalid"),
            ([missing, missing], "delete_identifier_list_invalid"),
            ([missing], "delete_preflight_count_mismatch")
        ]
        for (ids, domain) in cases {
            do {
                _ = try await CameraLongRunAssetValidation.deleteVerifiedAssets(identifiers: ids)
                XCTFail("Invalid deletion list unexpectedly accepted")
            } catch {
                XCTAssertEqual((error as NSError).domain, "CameraLongRunAssetValidation." + domain)
            }
        }
        XCTAssertEqual(PHAsset.fetchAssets(with: nil).count, countBefore,
                       "Invalid deletion requests must not change the Photos library")
    }

    func testREC11T1004OriginalAndFinalAssetReadbacksRemainScopedToTheirTake() throws {
        try XCTSkipUnless(CameraPerformanceProbe.enabled, "Opt-in capture evidence tracking")
        let probe = CameraPerformanceProbe()
        let first = UUID()
        let second = UUID()
        probe.videoOriginalsCompleted(first, identifiers: ["first.original"])
        let firstTimestamp = try XCTUnwrap(probe.originalSavedUptime(for: first.uuidString))
        probe.videoOriginalsCompleted(second, identifiers: ["second.original"])
        probe.videoJobCompleted(first, identifiers: ["first.processed"])
        probe.videoJobIdleCompleted(second, identifiers: ["second.composite"])
        probe.videoOriginalsCompleted(first, identifiers: ["first.original"])

        XCTAssertEqual(probe.originalVideoIdentifiers(for: first.uuidString), ["first.original"])
        XCTAssertEqual(probe.originalVideoIdentifiers(for: second.uuidString), ["second.original"])
        XCTAssertEqual(Set(probe.videoIdentifiers(for: first.uuidString)), ["first.original", "first.processed"])
        XCTAssertEqual(Set(probe.videoIdentifiers(for: second.uuidString)), ["second.original", "second.composite"])
        XCTAssertEqual(probe.originalSavedUptime(for: first.uuidString), firstTimestamp)
        XCTAssertTrue(probe.videoIdentifiers(for: UUID().uuidString).isEmpty)
        XCTAssertNil(probe.originalSavedUptime(for: UUID().uuidString))
    }
}
