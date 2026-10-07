import Foundation
import XCTest
import CameraContracts

// RFC0051006: Preserve checkpoint and Photos keys when an app container moves.
final class DeferredCaptureJournalPathPolicyTests: XCTestCase {
    private let old = URL(fileURLWithPath: "/old/Library/Application Support/ShotGuide/DualCaptures/take")
    private let current = URL(fileURLWithPath: "/new/Library/Application Support/ShotGuide/DualCaptures/take")

    func testRelocationKeepsIDsUnknownFieldsAndNestedSourcePaths() throws {
        let source = old.appendingPathComponent("source.mov")
        let output = old.appendingPathComponent("DeferredOutputs/vertical.final.mov")
        let id = UUID().uuidString
        let data = try JSONSerialization.data(withJSONObject: ["id": id,
            "photoIdentifiers": [source.path: "existing-photos-id"],
            "completedOutputs": ["dual.independent.vertical.final": output.absoluteString],
            "audio": [["segments": [source.absoluteString], "hostStartSeconds": 123.5]],
            "futureField": ["enabled": true, "text": "keep", "value": 7]])
        let relocated = try DeferredCaptureJournalPathPolicy.rebasedJournalData(data,
            storedDirectory: old, actualDirectory: current)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: relocated) as? [String: Any])
        XCTAssertEqual(object["id"] as? String, id)
        XCTAssertEqual(object["photoIdentifiers"] as? [String: String],
            [current.appendingPathComponent("source.mov").path: "existing-photos-id"])
        XCTAssertEqual(object["completedOutputs"] as? [String: String],
            ["dual.independent.vertical.final": current.appendingPathComponent("DeferredOutputs/vertical.final.mov").absoluteString])
        let audio = try XCTUnwrap((object["audio"] as? [[String: Any]])?.first)
        XCTAssertEqual(audio["segments"] as? [String], [current.appendingPathComponent("source.mov").absoluteString])
        XCTAssertEqual(audio["hostStartSeconds"] as? Double, 123.5)
        XCTAssertEqual((object["futureField"] as? [String: Any])?["text"] as? String, "keep")
    }

    func testSameDirectoryDifferentTakeAndUnanchoredPathsReturnExactBytes() throws {
        let data = Data("{\n \"source\": \"keep original formatting\"\n}".utf8)
        for pair in [(old, old), (old, current.deletingLastPathComponent().appendingPathComponent("other-take")),
                     (URL(fileURLWithPath: "/old/take"), URL(fileURLWithPath: "/new/take"))] {
            XCTAssertEqual(try DeferredCaptureJournalPathPolicy.rebasedJournalData(data,
                storedDirectory: pair.0, actualDirectory: pair.1), data)
        }
    }

    func testExternalURLsAndSimilarRootNamesArePreserved() throws {
        let fields = ["external": "file:///shared/group/original.mov", "similar": "/old-other/source.mov",
            "remote": "https://example.invalid/old/source.mov", "relative": "source.mov"]
        let data = try JSONSerialization.data(withJSONObject: fields)
        let relocated = try DeferredCaptureJournalPathPolicy.rebasedJournalData(data,
            storedDirectory: old, actualDirectory: current)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: relocated) as? [String: String], fields)
    }

    func testAlreadyCurrentPhotosKeyWinsAStaleKeyCollision() throws {
        let oldKey = old.appendingPathComponent("source.mov").path
        let currentKey = current.appendingPathComponent("source.mov").path
        let data = try JSONSerialization.data(withJSONObject: ["photoIdentifiers": [oldKey: "stale", currentKey: "verified"]])
        let relocated = try DeferredCaptureJournalPathPolicy.rebasedJournalData(data,
            storedDirectory: old, actualDirectory: current)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: relocated) as? [String: Any])
        XCTAssertEqual(object["photoIdentifiers"] as? [String: String], [currentKey: "verified"])
    }

    func testInvalidRecognizedJournalThrowsWithoutChangingInput() {
        let data = Data("{invalid".utf8)
        XCTAssertThrowsError(try DeferredCaptureJournalPathPolicy.rebasedJournalData(data,
            storedDirectory: old, actualDirectory: current))
        XCTAssertEqual(data, Data("{invalid".utf8))
    }

    func testStableStageComponentsKeepUnicodeAndExistingSeparators() {
        XCTAssertEqual(DeferredCaptureJournalPathPolicy.stageComponent(""), "stage")
        XCTAssertEqual(DeferredCaptureJournalPathPolicy.stageComponent("audio.wav.iphone mic"), "audio-wav-iphone-mic")
        XCTAssertEqual(DeferredCaptureJournalPathPolicy.stageComponent("전면🎤/A"), "전면--A")
        XCTAssertEqual(DeferredCaptureJournalPathPolicy.stageComponent("route--id_9"), "route--id_9")
    }
}
