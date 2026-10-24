import XCTest
@testable import VideoModes

final class UnifiedStabilizationTests: XCTestCase {
    func testUnifiedMenuPreservesOffAndDecodesAllLegacyStrengths() throws {
        // ACTMODE1024: Action is user-visible again as the third state.
        XCTAssertEqual(VideoStabilizationChoice.userChoices, [.off, .auto, .action])
        for value in VideoStabilizationChoice.allCases {
            let decoded = try JSONDecoder().decode(VideoStabilizationChoice.self, from: JSONEncoder().encode(value))
            XCTAssertEqual(decoded, value)
            XCTAssertEqual(decoded.unified, value == .off ? .off : .auto)
        }
    }
    func testAutoNeverResolvesToLookaheadOrSilentlySucceedsWhenUnsupported() {
        XCTAssertEqual(VideoModeStabilizationPolicy.automaticPreference(supportsLowLatency: true, supportsStandard: true), .lowLatency)
        XCTAssertEqual(VideoModeStabilizationPolicy.automaticPreference(supportsLowLatency: false, supportsStandard: true), .standard)
        XCTAssertNil(VideoModeStabilizationPolicy.automaticPreference(supportsLowLatency: false, supportsStandard: false))
        XCTAssertEqual(VideoModeStabilizationPolicy.nativePreviewPreference(for: .automatic), .previewOptimized)
        for recording in [false, true] {
            XCTAssertEqual(VideoModeStabilizationPolicy.previewDataPreference(recordingPreference: .automatic,
                carriesRecordingSamples: recording, previewSized: false, supportsPreviewOptimized: false,
                supportsLowLatency: true, supportsStandard: true), .automatic)
        }
    }
}
