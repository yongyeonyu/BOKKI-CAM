import CameraContracts
import MultiPhotoModeKit
import XCTest

final class MultiPhotoCapturePriorityPolicyTests: XCTestCase {
    func testTelephotoRequestIsFirstWithoutSeparatingSimultaneousGroup() {
        let phase = MultiPhotoCapturePhase(roles: [.backUltraWide, .backWide, .backTelephoto],
            deviceIDs: ["ultra", "wide", "tele"], hardwareCost: 0.9, systemPressureCost: 0.8)
        let plan = MultiPhotoCapturePlan(kind: .simultaneous, phases: [phase],
            isExactSimultaneous: true, strategy: .threeSimultaneous)
        let prioritized = MultiPhotoCapturePriorityPolicy.prioritizing(plan, preferredRole: .backTelephoto)
        XCTAssertEqual(prioritized, plan)
        let indices = MultiPhotoCapturePriorityPolicy.submissionOrder(roles: phase.roles,
            preferredRole: .backTelephoto)
        XCTAssertEqual(indices.map { phase.roles[$0] }, [.backTelephoto, .backUltraWide, .backWide])
        XCTAssertEqual(indices.map { phase.deviceIDs[$0] }, ["tele", "ultra", "wide"])
    }

    func testPriorityMovesWholePhaseAndPreservesCostsAndMetadata() {
        let first = MultiPhotoCapturePhase(roles: [.backUltraWide, .backWide], deviceIDs: ["u", "w"],
            hardwareCost: 0.5, systemPressureCost: 0.6)
        let second = MultiPhotoCapturePhase(roles: [.backTelephoto], deviceIDs: ["t"],
            hardwareCost: 0.3, systemPressureCost: 0.4)
        let plan = MultiPhotoCapturePlan(kind: .sequential, phases: [first, second],
            isExactSimultaneous: false, reason: "budget", strategy: .sequential)
        let prioritized = MultiPhotoCapturePriorityPolicy.prioritizing(plan, preferredRole: .backTelephoto)
        XCTAssertEqual(prioritized.phases, [second, first])
        XCTAssertEqual(prioritized.kind, plan.kind)
        XCTAssertEqual(prioritized.strategy, plan.strategy)
        XCTAssertEqual(prioritized.reason, plan.reason)
        XCTAssertEqual(prioritized.isExactSimultaneous, plan.isExactSimultaneous)
        XCTAssertEqual(prioritized.resolution, plan.resolution)
    }

    func testBudgetRefinementStillSubmitsTelephotoBeforeOtherGroups() throws {
        let phase = MultiPhotoCapturePhase(roles: [.backUltraWide, .backWide, .backTelephoto],
            deviceIDs: ["u", "w", "t"])
        let refined = try XCTUnwrap(MultiPhotoHardwareBudgetPolicy.reducedConcurrencyPhases(for: phase))
        let plan = MultiPhotoCapturePlan(kind: .sequential, phases: refined,
            isExactSimultaneous: false, strategy: .sequential)
        let prioritized = MultiPhotoCapturePriorityPolicy.prioritizing(plan, preferredRole: .backTelephoto)
        XCTAssertEqual(prioritized.phases.map(\.roles), [[.backTelephoto], [.backUltraWide, .backWide]])
        XCTAssertEqual(prioritized.phases.flatMap(\.deviceIDs), ["t", "u", "w"])
    }

    func testAbsentOrCompletedPreferredRoleCannotAddACapture() {
        let plan = MultiPhotoCapturePlan(kind: .sequential,
            phases: [.init(roles: [.backWide], deviceIDs: ["w"])], isExactSimultaneous: false)
        for role in [nil, MultiCameraRole.backTelephoto] {
            XCTAssertEqual(MultiPhotoCapturePriorityPolicy.prioritizing(plan, preferredRole: role), plan)
            XCTAssertEqual(MultiPhotoCapturePriorityPolicy.submissionOrder(roles: [.backWide],
                preferredRole: role), [0])
        }
    }

    // MPFASTAF1016A: focused roles first, telephoto last, nothing dropped or duplicated.
    func testFastestFirstOrdersFocusedRolesFirstAndTelephotoLast() {
        let roles: [MultiCameraRole] = [.backUltraWide, .backWide, .backTelephoto]
        XCTAssertEqual(MultiPhotoCapturePriorityPolicy.fastestFirstSubmissionOrder(
            roles: roles, preferredRole: nil, userFocusedRoles: []), [0, 1, 2])
        XCTAssertEqual(MultiPhotoCapturePriorityPolicy.fastestFirstSubmissionOrder(
            roles: roles, preferredRole: nil, userFocusedRoles: [.backWide]), [1, 0, 2])
        XCTAssertEqual(MultiPhotoCapturePriorityPolicy.fastestFirstSubmissionOrder(
            roles: roles, preferredRole: .backTelephoto, userFocusedRoles: []), [0, 1, 2])
        XCTAssertEqual(MultiPhotoCapturePriorityPolicy.fastestFirstSubmissionOrder(
            roles: roles, preferredRole: .backWide, userFocusedRoles: []), [1, 0, 2])
        XCTAssertEqual(MultiPhotoCapturePriorityPolicy.fastestFirstSubmissionOrder(
            roles: roles, preferredRole: nil, userFocusedRoles: [.backTelephoto]), [2, 0, 1])
    }
}
