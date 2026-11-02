import CameraContracts
import XCTest
@testable import CameraCore

final class CaptureLUTPublicationPolicyTests: XCTestCase {
    func testProcessedOnlyPublishesOnlyTheProcessedFiles() {
        XCTAssertEqual(intent(true, 0.1, policy: .processedOnly), false)
        XCTAssertEqual(intent(false, 0, regional: true, policy: .processedOnly), false)
    }
    /// OUTDEF1102 (user): Original + Processed means both, in every mode.
    func testOriginalAndProcessedPublishesBoth() {
        XCTAssertEqual(intent(true, 0.1, policy: .originalAndProcessed), true)
        XCTAssertEqual(intent(false, 0, regional: true, policy: .originalAndProcessed), true)
    }
    func testIdentityAndDisabledEffectsKeepLegacyIntent() {
        XCTAssertNil(intent(false, 1, policy: .originalAndProcessed))
        for intensity in [0.0, -1, Double.nan, Double.infinity, -Double.infinity] {
            XCTAssertNil(intent(true, intensity, policy: .processedOnly))
        }
    }
    private func intent(_ nonIdentity: Bool, _ intensity: Double, regional: Bool = false,
                        policy: CaptureOutputStoragePolicy) -> Bool? {
        CaptureLUTPublicationPolicy.originalPublicationIntent(
            hasNonIdentityLUT: nonIdentity, intensity: intensity, regionalHasEffect: regional, storagePolicy: policy)
    }
}
