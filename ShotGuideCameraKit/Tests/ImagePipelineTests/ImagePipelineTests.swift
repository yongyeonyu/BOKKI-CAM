import XCTest
import CameraCore
@testable import ImagePipeline

final class ImagePipelineTests: XCTestCase {
    func testNativeMaxUsesMultiFramePlanForLowLight() {
        let settings = CaptureSettings(hdrEnabled: true)
        let plan = QualityPlanBuilder().makePlan(settings: settings, lowLight: true)
        XCTAssertEqual(plan.tier, .enhanced)
        XCTAssertTrue(plan.stages.contains(.frameAlignment))
        XCTAssertEqual(plan.maximumFrameCount, 3)
        XCTAssertTrue(plan.preservesNativeISPResult)
    }

    func testThermalCriticalDisablesExpensiveStages() {
        let plan = QualityPlanBuilder().makePlan(settings: .default, thermal: .critical, lowLight: true, macro: true, hasDepth: true)
        XCTAssertEqual(plan.tier, .realtimeSafe)
        XCTAssertEqual(plan.maximumFrameCount, 1)
        XCTAssertFalse(plan.stages.contains(.focusStack))
    }
}
