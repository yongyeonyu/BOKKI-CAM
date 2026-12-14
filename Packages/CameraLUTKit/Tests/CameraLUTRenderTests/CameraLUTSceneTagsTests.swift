import Foundation
import XCTest
@testable import CameraLUTRender

/// SCENETAGS1214 (비야 브리지 20261208-2128): enforces 3 valid scene tags for every bundled look.
final class CameraLUTSceneTagsTests: XCTestCase {
    private static let forbiddenMoodOrGroupWords: Set<String> = [
        "clean", "warm", "cinematic", "cool", "mono", "art", "styles",
        "film look", "warmth", "moody"
    ]

    func testEveryBundledCityAndGroupLookHasExactlyThreeValidSceneTags() {
        let cityFiles = Set(CameraLUTPresets.cities.map(\.file))
        let groupFiles = Set(CameraLUTPresets.groups.flatMap(\.files))
        XCTAssertEqual(cityFiles, groupFiles, "cities and groups must match")
        XCTAssertEqual(cityFiles.count, 64, "Expected 54 existing (incl. Sokcho) + 10 Korean looks = 64")

        var missing: [String] = []
        var wrongCount: [String] = []
        var emptyOrTooLong: [String] = []
        var forbidden: [String] = []

        for file in cityFiles.sorted() {
            let fullID = "shotguide-\(file)"
            let tags = CameraLUTPresets.sceneTags(for: fullID)
            if tags.isEmpty {
                missing.append(file)
                continue
            }
            if tags.count != 3 {
                wrongCount.append("\(file):\(tags.count)")
            }
            for tag in tags {
                let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty || trimmed.count > 18 || trimmed != tag {
                    emptyOrTooLong.append("\(file):'\(tag)'")
                }
                if Self.forbiddenMoodOrGroupWords.contains(trimmed.lowercased()) {
                    forbidden.append("\(file):'\(tag)'")
                }
            }
            // Also verify lookup by bare file key matches full identifier lookup.
            XCTAssertEqual(CameraLUTPresets.sceneTags(for: file), tags)
        }

        // No orphan keys outside bundled cities.
        let orphanKeys = Set(CameraLUTPresets.sceneTags.keys).subtracting(cityFiles)
        XCTAssertTrue(orphanKeys.isEmpty, "Orphan sceneTags keys: \(orphanKeys)")
        XCTAssertTrue(missing.isEmpty, "Missing sceneTags: \(missing)")
        XCTAssertTrue(wrongCount.isEmpty, "Wrong tag count: \(wrongCount)")
        XCTAssertTrue(emptyOrTooLong.isEmpty, "Empty or >18 char tags: \(emptyOrTooLong)")
        XCTAssertTrue(forbidden.isEmpty, "Forbidden group/mood words: \(forbidden)")

        // Renamed/merged identifier resolution and unknown fallback.
        XCTAssertEqual(
            CameraLUTPresets.sceneTags(for: "shotguide-hong_kong_street"),
            CameraLUTPresets.sceneTags(for: "shotguide-tokyo_street")
        )
        XCTAssertEqual(CameraLUTPresets.sceneTags(for: "user-custom-123"), [])

        // Sample output verification
        print("SCENE_TAG_SAMPLE seoul -> \(CameraLUTPresets.sceneTags(for: "shotguide-summer_platform").joined(separator: " · "))")
        print("SCENE_TAG_SAMPLE mokpo -> \(CameraLUTPresets.sceneTags(for: "shotguide-mokpo_moonlit").joined(separator: " · "))")
        print("SCENE_TAG_SAMPLE jeonju -> \(CameraLUTPresets.sceneTags(for: "shotguide-jeonju_table").joined(separator: " · "))")
    }
}
