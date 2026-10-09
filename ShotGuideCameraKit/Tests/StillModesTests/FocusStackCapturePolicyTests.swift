import CameraContracts
import Foundation
import XCTest
@testable import StillModes

final class FocusStackCapturePolicyTests: XCTestCase {
    func testPlannerChoosesBoundedStackSizesAndNativeFallbacks() {
        let daylight = AdaptiveFocusStackPlanner.plan(nearSubject: true, stackingRequested: true)
        XCTAssertEqual(daylight.frameCount, 3)
        XCTAssertEqual(daylight.focusOffsets.count, 3)
        XCTAssertTrue(daylight.requiresStableScene)
        XCTAssertFalse(daylight.usesNativeSingleFrame)

        let uncertain = AdaptiveFocusStackPlanner.plan(nearSubject: true, stackingRequested: true, focusConfidence: 0.5)
        XCTAssertEqual(uncertain.frameCount, 5)

        let lowLight = AdaptiveFocusStackPlanner.plan(
            nearSubject: true, stackingRequested: true,
            lowLight: true,
            focusConfidence: 0.2
        )
        XCTAssertEqual(lowLight.frameCount, 7)
        XCTAssertEqual(lowLight.focusOffsets.count, 7)

        // CRITFL1005: thermal warning bands retain the computational capture.
        for thermal in [ProcessInfo.ThermalState.nominal, .fair, .serious] {
            XCTAssertEqual(AdaptiveFocusStackPlanner.plan(nearSubject: true, stackingRequested: true, thermalState: thermal), daylight)
        }
        XCTAssertEqual(AdaptiveFocusStackPlanner.plan(nearSubject: true, stackingRequested: true, motionScore: 0.8), .nativeSingleFrame)
        XCTAssertEqual(AdaptiveFocusStackPlanner.plan(nearSubject: false, stackingRequested: true), .nativeSingleFrame)
        XCTAssertEqual(
            AdaptiveFocusStackPlanner.plan(nearSubject: true, stackingRequested: true, thermalState: .critical),
            .nativeSingleFrame
        )
    }

    // PHAPQ01010: inferred close focus must not turn a normal shutter into three shots.
    func testOrdinaryPhotoKeepsOneFrameInEveryNoncriticalCondition() {
        for nearSubject in [false, true] {
            for thermal in [ProcessInfo.ThermalState.nominal, .fair, .serious] {
                for confidence in [0.2, 0.5, 1.0] {
                    XCTAssertEqual(AdaptiveFocusStackPlanner.plan(
                        nearSubject: nearSubject, lowLight: true,
                        focusConfidence: confidence, thermalState: thermal
                    ), .nativeSingleFrame)
                }
            }
        }
    }

    func testPlanBoundsFrameCountsAndRoundTripsCodable() throws {
        let malformed = FocusStackPlan(
            frameCount: 4,
            focusOffsets: [0.1, 0.2],
            maximumDuration: -1,
            requiresStableScene: true
        )
        XCTAssertEqual(malformed.frameCount, 1)
        XCTAssertEqual(malformed.focusOffsets, [0])
        XCTAssertEqual(malformed.maximumDuration, 0)
        XCTAssertTrue(malformed.usesNativeSingleFrame)

        let planned = AdaptiveFocusStackPlanner.plan(nearSubject: true, stackingRequested: true, focusConfidence: 0.5)
        XCTAssertEqual(try JSONDecoder().decode(FocusStackPlan.self, from: JSONEncoder().encode(planned)), planned)
    }

    func testCapturePolicyRejectsCheapGatesBeforeReadingCameraCapabilities() {
        let plan = AdaptiveFocusStackPlanner.plan(nearSubject: true, stackingRequested: true)
        var capabilityReads = 0
        let disallowed: [(CameraMode, Bool, Bool, Bool, FocusStackPlan)] = [
            (.video, false, false, true, plan),
            (.photo, true, false, true, plan),
            (.photo, false, true, true, plan),
            (.photo, false, false, false, plan),
            (.photo, false, false, true, .nativeSingleFrame),
            (.photo, false, false, true, FocusStackPlan(
                frameCount: 3,
                focusOffsets: [0, 0, 0],
                maximumDuration: 0.24,
                requiresStableScene: true,
                usesNativeSingleFrame: true
            ))
        ]

        for (mode, isRaw, livePhoto, flashOff, candidatePlan) in disallowed {
            XCTAssertFalse(
                FocusStackCapturePolicy.shouldExecute(
                    mode: mode,
                    usesRawPhotoCodec: isRaw,
                    livePhotoEnabled: livePhoto,
                    flashModeIsOff: flashOff,
                    plan: candidatePlan
                ) {
                    capabilityReads += 1
                    return CameraCapabilities(supportsLockedFocus: true, supportsCustomLensPosition: true)
                }
            )
        }
        XCTAssertEqual(capabilityReads, 0)
    }

    func testCapturePolicyRequiresBothHardwareCapabilities() {
        let plan = AdaptiveFocusStackPlanner.plan(nearSubject: true, stackingRequested: true)
        XCTAssertFalse(shouldExecute(plan: plan) {
            CameraCapabilities(supportsLockedFocus: false, supportsCustomLensPosition: true)
        })
        XCTAssertFalse(shouldExecute(plan: plan) {
            CameraCapabilities(supportsLockedFocus: true, supportsCustomLensPosition: false)
        })
        XCTAssertFalse(shouldExecute(plan: plan) { nil })
        XCTAssertTrue(shouldExecute(plan: plan) {
            CameraCapabilities(supportsLockedFocus: true, supportsCustomLensPosition: true)
        })
    }

    private func shouldExecute(
        plan: FocusStackPlan,
        readCameraCapabilities: () -> CameraCapabilities?
    ) -> Bool {
        FocusStackCapturePolicy.shouldExecute(
            mode: .photo,
            usesRawPhotoCodec: false,
            livePhotoEnabled: false,
            flashModeIsOff: true,
            plan: plan,
            readCameraCapabilities: readCameraCapabilities
        )
    }

    private typealias CameraCapabilities = FocusStackCapturePolicy.CameraCapabilities
}
