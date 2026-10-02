import CameraContracts
import XCTest
@testable import CameraInteractionKit

final class CaptureReconfigurationPolicyTests: XCTestCase {
    private func signature(_ family: CaptureGraphFamily, lens: String = "rear") -> CaptureGraphSignature {
        .init(family: family, primaryPosition: .back, primaryLensID: lens,
              secondaryLensID: family == .multiCam ? "front" : nil)
    }

    func testSharedDualAspectCanReturnToSingleWithoutRestarting() {
        let source = signature(.single, lens: "wide")
        let target = signature(.single, lens: "ultraWide")
        XCTAssertTrue(CaptureReconfigurationPolicy.canReconfigure(
            from: source, to: target, activePresentation: .dualAspect,
            isLifecycleActive: true, hasActiveSession: true, isStarting: false))
    }

    func testOnlyMatchingPhysicalFamiliesAndPresentationsMayBeReused() {
        for source in CaptureGraphFamily.allCases {
            for target in CaptureGraphFamily.allCases {
                for presentation in CaptureGraphFamily.allCases {
                    let expected = source == target && (
                        (source == .single && (presentation == .single || presentation == .dualAspect))
                        || (source == .multiCam && presentation == .multiCam))
                    XCTAssertEqual(CaptureReconfigurationPolicy.canReconfigure(
                        from: signature(source), to: signature(target), activePresentation: presentation,
                        isLifecycleActive: true, hasActiveSession: true, isStarting: false), expected,
                        "\(source) -> \(target), presentation \(presentation)")
                }
            }
        }
    }

    func testMultiCamLensChangeAndInactiveOrStartingSessionRequireRestart() {
        XCTAssertFalse(CaptureReconfigurationPolicy.canReconfigure(
            from: signature(.multiCam), to: signature(.multiCam, lens: "different"),
            activePresentation: .multiCam, isLifecycleActive: true, hasActiveSession: true, isStarting: false))
        for state in [(false, true, false), (true, false, false), (true, true, true)] {
            XCTAssertFalse(CaptureReconfigurationPolicy.canReconfigure(
                from: signature(.single), to: signature(.single), activePresentation: .single,
                isLifecycleActive: state.0, hasActiveSession: state.1, isStarting: state.2))
        }
        XCTAssertFalse(CaptureReconfigurationPolicy.canReconfigure(
            from: signature(.single), to: signature(.single), activePresentation: nil,
            isLifecycleActive: true, hasActiveSession: true, isStarting: false))
    }

    func testBenchmarkCoversEachDistinctDirectedPairThreeTimes() {
        let modes: [CameraMode] = [.photo, .video, .dualAspect, .dualCapture, .multiPhoto]
        let pairs = CaptureModeBenchmarkPlan.directedPairs(modes: modes + [.photo], repetitions: 3)
        XCTAssertEqual(pairs.count, modes.count * (modes.count - 1) * 3)
        XCTAssertTrue(pairs.allSatisfy { $0.source != $0.target })
        for source in modes {
            for target in modes where source != target {
                XCTAssertEqual(pairs.filter { $0.source == source && $0.target == target }.count, 3)
            }
        }
        XCTAssertEqual(pairs.first?.source, .photo)
        XCTAssertEqual(pairs[20].source, .video)
        XCTAssertTrue(CaptureModeBenchmarkPlan.directedPairs(modes: [.photo], repetitions: 3).isEmpty)
        XCTAssertTrue(CaptureModeBenchmarkPlan.directedPairs(modes: modes, repetitions: 0).isEmpty)
    }
}
