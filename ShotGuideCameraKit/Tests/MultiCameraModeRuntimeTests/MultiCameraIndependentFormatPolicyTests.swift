import MultiCameraModeRuntime
import MultiCameraModes
import XCTest

final class MultiCameraIndependentFormatPolicyTests: XCTestCase {
    func testCandidatePairsPrioritizeMainPaneThenSecondaryResolution() {
        let front = [option(.hd720, fps: 60), option(.hd1080, fps: 24)]
        let back = [option(.hd720, fps: 60), option(.hd1080, fps: 30)]

        let ranked = MultiCameraIndependentFormatPolicy.rankedCandidatePairs(
            frontOptions: front,
            backOptions: back,
            mainPane: .front
        )

        XCTAssertEqual(ranked.map { [$0.frontIndex, $0.backIndex] }, [[1, 1], [1, 0], [0, 1], [0, 0]])
    }

    func testCandidatePairsUseMainThenSecondaryFrameRateAfterResolution() {
        let front = [option(.hd1080, fps: 24), option(.hd1080, fps: 60)]
        let back = [option(.hd1080, fps: 24), option(.hd1080, fps: 60)]

        let ranked = MultiCameraIndependentFormatPolicy.rankedCandidatePairs(
            frontOptions: front,
            backOptions: back,
            mainPane: .front
        )

        XCTAssertEqual(ranked.map { [$0.frontIndex, $0.backIndex] }, [[1, 1], [1, 0], [0, 1], [0, 0]])
    }

    func testBackMainPaneReceivesResolutionPriority() {
        let front = [option(.hd720, fps: 60), option(.hd1080, fps: 24)]
        let back = [option(.hd720, fps: 60), option(.hd1080, fps: 30)]

        let ranked = MultiCameraIndependentFormatPolicy.rankedCandidatePairs(
            frontOptions: front,
            backOptions: back,
            mainPane: .back
        )

        XCTAssertEqual(ranked.map { [$0.frontIndex, $0.backIndex] }, [[1, 1], [0, 1], [1, 0], [0, 0]])
    }

    func testCandidatePairTiesPreferSmallerIndexDistanceThenFrontIndex() {
        let duplicate = option(.hd1080, fps: 30)

        let ranked = MultiCameraIndependentFormatPolicy.rankedCandidatePairs(
            frontOptions: [duplicate, duplicate],
            backOptions: [duplicate, duplicate],
            mainPane: .back
        )

        XCTAssertEqual(ranked.map { [$0.frontIndex, $0.backIndex] }, [[0, 0], [0, 1], [1, 0], [1, 1]])
    }

    func testAcceptedCandidateOutranksRejectedCandidate() {
        let accepted = preflight(hdrApplied: false, hardware: 1, pressure: 1)
        let rejected = preflight(hdrApplied: true, hardware: 1.01, pressure: 0.1)

        XCTAssertTrue(MultiCameraIndependentFormatPolicy.shouldPrefer(accepted, over: rejected, requestedHDR: true))
        XCTAssertFalse(MultiCameraIndependentFormatPolicy.shouldPrefer(rejected, over: accepted, requestedHDR: true))
    }

    func testRequestedHDRBreaksAnOtherwiseEqualTie() {
        let hdr = preflight(hdrApplied: true, hardware: 0.7, pressure: 0.8)
        let sdr = preflight(hdrApplied: false, hardware: 0.7, pressure: 0.8)

        XCTAssertTrue(MultiCameraIndependentFormatPolicy.shouldPrefer(hdr, over: sdr, requestedHDR: true))
        XCTAssertFalse(MultiCameraIndependentFormatPolicy.shouldPrefer(hdr, over: sdr, requestedHDR: false))
    }

    func testLowerPressurePrecedesHardwareCost() {
        let lowerPressure = preflight(hdrApplied: false, hardware: 0.95, pressure: 0.8)
        let lowerHardware = preflight(hdrApplied: false, hardware: 0.3, pressure: 0.9)

        XCTAssertTrue(MultiCameraIndependentFormatPolicy.shouldPrefer(lowerPressure, over: lowerHardware, requestedHDR: false))
        XCTAssertFalse(MultiCameraIndependentFormatPolicy.shouldPrefer(lowerHardware, over: lowerPressure, requestedHDR: false))
    }

    func testHardwareCostBreaksEqualPressureTie() {
        let lowerHardware = preflight(hdrApplied: false, hardware: 0.3, pressure: 0.8)
        let higherHardware = preflight(hdrApplied: false, hardware: 0.6, pressure: 0.8)

        XCTAssertTrue(MultiCameraIndependentFormatPolicy.shouldPrefer(lowerHardware, over: higherHardware, requestedHDR: false))
        XCTAssertFalse(MultiCameraIndependentFormatPolicy.shouldPrefer(higherHardware, over: lowerHardware, requestedHDR: false))
    }

    func testExactPreflightTieKeepsTheEarlierCandidate() {
        let first = preflight(hdrApplied: true, hardware: 0.8, pressure: 0.7)
        let later = preflight(hdrApplied: true, hardware: 0.8, pressure: 0.7)

        XCTAssertFalse(MultiCameraIndependentFormatPolicy.shouldPrefer(later, over: first, requestedHDR: true))
    }

    private func option(
        _ resolution: MultiCameraCaptureResolution,
        fps: Double
    ) -> MultiCameraVideoOption {
        MultiCameraVideoOption(
            resolution: resolution,
            frameRate: fps,
            width: resolution.width,
            height: resolution.height
        )
    }

    private func preflight(
        hdrApplied: Bool,
        hardware: Float,
        pressure: Float
    ) -> MultiCameraIndependentFormatPreflight {
        MultiCameraIndependentFormatPreflight(
            hdrApplied: hdrApplied,
            hardwareCost: hardware,
            pressureCost: pressure
        )
    }
}
