import XCTest
@testable import CameraCore

final class CaptureLUTPublicationPolicyTests: XCTestCase {
    func testCompositionInputsStayLocalOnlyForFinalOnlyCaptures() {
        for publishesOriginals in [false, true] {
            for composition in [false, true] {
                XCTAssertEqual(CaptureLUTPublicationPolicy.publishesDerivativesAsFinalOutputs(
                    publishesOriginalsToPhotos: publishesOriginals, hasComposition: composition),
                    publishesOriginals || !composition)
            }
        }
    }
    func testEffectfulCapturePublishesOnlyFinal() {
        XCTAssertEqual(intent(true, 0.1), false)
        XCTAssertEqual(intent(false, 0, regional: true), false)
    }
    func testIdentityAndDisabledEffectsKeepLegacyIntent() {
        XCTAssertNil(intent(false, 1))
        for intensity in [0.0, -1, Double.nan, Double.infinity, -Double.infinity] {
            XCTAssertNil(intent(true, intensity))
        }
    }
    private func intent(_ nonIdentity: Bool, _ intensity: Double, regional: Bool = false) -> Bool? {
        CaptureLUTPublicationPolicy.originalPublicationIntent(
            hasNonIdentityLUT: nonIdentity, intensity: intensity, regionalHasEffect: regional)
    }
}
