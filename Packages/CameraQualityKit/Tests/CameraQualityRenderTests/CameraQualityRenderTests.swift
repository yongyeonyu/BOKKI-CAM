import CameraLUTCore
import CoreImage
import XCTest
@testable import CameraQualityRender

final class CameraQualityRenderTests: XCTestCase {
    func testSharedQualityRendererReportsOnlyAppliedStages() throws {
        let source = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 0.8))
            .cropped(to: CGRect(x: 0, y: 0, width: 4, height: 3))
        let result = try CameraQualityRenderer().process(
            source,
            options: CameraQualityRenderOptions(
                quality: .maximum,
                style: .highContrast,
                automaticAdjustment: true,
                hdrLikeTone: true,
                lowLightRecovery: true
            ),
            lut: LUTCatalog.identity3D(),
            lutIntensity: 1
        )

        XCTAssertEqual(result.image.extent, source.extent)
        XCTAssertEqual(result.colorContract, .displayP3SDR)
        XCTAssertEqual(result.appliedFeatures, [
            "shotguide_auto_adjustment",
            "shotguide_hdr_like_tone",
            "shotguide_low_light_recovery",
            "shotguide_style_highContrast",
            "shotguide_lut_identity"
        ])
    }

    func testEconomyQualitySkipsHDRAndLowLightFilters() throws {
        let source = CIImage(color: .gray)
            .cropped(to: CGRect(x: 0, y: 0, width: 2, height: 2))
        let result = try CameraQualityRenderer().process(
            source,
            options: CameraQualityRenderOptions(
                quality: .economy,
                hdrLikeTone: true,
                lowLightRecovery: true
            )
        )

        XCTAssertTrue(result.appliedFeatures.isEmpty)
        XCTAssertEqual(result.image.extent, source.extent)
    }
}
