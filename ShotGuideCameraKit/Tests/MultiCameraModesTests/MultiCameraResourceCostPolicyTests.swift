import XCTest
@testable import MultiCameraModes

final class MultiCameraResourceCostPolicyTests: XCTestCase {
    func testUnitBoundaryIsAccepted() {
        XCTAssertTrue(MultiCameraResourceCostPolicy.isWithinBudget(
            hardwareCost: 1,
            systemPressureCost: 1
        ))
    }

    func testEitherCostAboveBudgetIsRejected() {
        XCTAssertFalse(MultiCameraResourceCostPolicy.isWithinBudget(
            hardwareCost: 1.01,
            systemPressureCost: 0
        ))
        XCTAssertFalse(MultiCameraResourceCostPolicy.isWithinBudget(
            hardwareCost: 0,
            systemPressureCost: 1.01
        ))
    }

    func testNonFiniteCostsAreRejected() {
        XCTAssertFalse(MultiCameraResourceCostPolicy.isWithinBudget(
            hardwareCost: .nan,
            systemPressureCost: 0
        ))
        XCTAssertFalse(MultiCameraResourceCostPolicy.isWithinBudget(
            hardwareCost: 0,
            systemPressureCost: .infinity
        ))
    }
}
