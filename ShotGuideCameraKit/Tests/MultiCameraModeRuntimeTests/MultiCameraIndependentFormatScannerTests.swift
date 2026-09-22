import MultiCameraModeRuntime
import MultiCameraModes
import XCTest

final class MultiCameraIndependentFormatScannerTests: XCTestCase {
    func testCandidateOrderAndApplyFailureContinuation() async throws {
        try await Self.verifyCandidateOrderAndApplyFailureContinuation()
    }

    func testAcceptedBudgetBeatsEarlierRequestedHDRCandidate() async throws {
        try await Self.verifyAcceptedBudgetBeatsEarlierRequestedHDRCandidate()
    }

    func testChangedCostAfterSelectionReapplyFallsThroughToNextGroup() async throws {
        try await Self.verifyChangedCostAfterSelectionReapplyFallsThroughToNextGroup()
    }

    func testSelectionApplyFailureFallsThroughToNextGroup() async throws {
        try await Self.verifySelectionApplyFailureFallsThroughToNextGroup()
    }

    func testCancellationAfterCandidateApplyPropagatesBeforeCostRead() async {
        await Self.verifyCancellationAfterCandidateApplyPropagatesBeforeCostRead()
    }

    func testCancellationAfterSelectionReapplyPropagatesBeforeCostRead() async {
        await Self.verifyCancellationAfterSelectionReapplyPropagatesBeforeCostRead()
    }

    @MainActor
    private static func verifyCandidateOrderAndApplyFailureContinuation() async throws {
        var attempts: [String] = []
        let result = try await MultiCameraIndependentFormatScanner.scan(
            isolatedBy: MainActor.shared,
            frontOptions: [Self.option(.hd1080, fps: 30)],
            backOptions: [Self.option(.hd1080, fps: 30)],
            mainPane: .front,
            requestedHDR: false,
            checkpoint: {},
            frontFormats: { _ in [1, 2] },
            backFormats: { _ in [10, 20] },
            hdrApplied: { _, _ in false },
            apply: { candidate, phase in
                attempts.append("\(candidate.frontFormat):\(candidate.backFormat):\(phase)")
                return phase != .candidate || candidate.frontFormat != 1 || candidate.backFormat != 10
            },
            readCosts: { (hardwareCost: 0.8, pressureCost: 0.8) },
            didEvaluate: { _, _ in },
            didFindBest: { _, _, _ in },
            didRejectSelection: { _, _ in }
        )

        XCTAssertEqual(attempts, [
            "1:10:candidate",
            "1:20:candidate",
            "2:10:candidate",
            "2:20:candidate",
            "1:20:selection"
        ])
        XCTAssertEqual(result.selection?.candidate.frontFormat, 1)
        XCTAssertEqual(result.selection?.candidate.backFormat, 20)
        XCTAssertEqual(result.formatScanApplicationCount, 4)
        XCTAssertEqual(result.formatApplicationCount, 5)
    }

    @MainActor
    private static func verifyAcceptedBudgetBeatsEarlierRequestedHDRCandidate() async throws {
        var currentFrontFormat = 0
        let result = try await MultiCameraIndependentFormatScanner.scan(
            isolatedBy: MainActor.shared,
            frontOptions: [Self.option(.hd1080, fps: 30)],
            backOptions: [Self.option(.hd1080, fps: 30)],
            mainPane: .front,
            requestedHDR: true,
            checkpoint: {},
            frontFormats: { _ in [1, 2] },
            backFormats: { _ in [10] },
            hdrApplied: { front, _ in front == 1 },
            apply: { candidate, _ in
                currentFrontFormat = candidate.frontFormat
                return true
            },
            readCosts: {
                currentFrontFormat == 1
                    ? (hardwareCost: 1.01, pressureCost: 0.7)
                    : (hardwareCost: 0.8, pressureCost: 0.8)
            },
            didEvaluate: { _, _ in },
            didFindBest: { _, _, _ in },
            didRejectSelection: { _, _ in }
        )

        XCTAssertEqual(result.selection?.candidate.frontFormat, 2)
        XCTAssertFalse(result.selection?.preflight.hdrApplied ?? true)
        XCTAssertTrue(result.selection?.preflight.accepted ?? false)
        XCTAssertEqual(result.formatScanApplicationCount, 2)
        XCTAssertEqual(result.formatApplicationCount, 3)
    }

    @MainActor
    private static func verifyChangedCostAfterSelectionReapplyFallsThroughToNextGroup() async throws {
        var costReadIndex = 0
        let costs: [(hardwareCost: Float, pressureCost: Float)] = [
            (0.8, 0.8),
            (1.01, 0.8),
            (0.7, 0.7),
            (0.7, 0.7)
        ]
        var rejectedWidths: [Int] = []
        let result = try await MultiCameraIndependentFormatScanner.scan(
            isolatedBy: MainActor.shared,
            frontOptions: [Self.option(.hd720, fps: 30), Self.option(.hd1080, fps: 30)],
            backOptions: [Self.option(.hd1080, fps: 30)],
            mainPane: .front,
            requestedHDR: false,
            checkpoint: {},
            frontFormats: { [$0.width] },
            backFormats: { _ in [10] },
            hdrApplied: { _, _ in false },
            apply: { _, _ in true },
            readCosts: {
                defer { costReadIndex += 1 }
                return costs[costReadIndex]
            },
            didEvaluate: { _, _ in },
            didFindBest: { _, _, _ in },
            didRejectSelection: { candidate, _ in
                rejectedWidths.append(candidate.frontOption.width)
            }
        )

        XCTAssertEqual(rejectedWidths, [1_920])
        XCTAssertEqual(result.selection?.candidate.frontOption.resolution, .hd720)
        XCTAssertEqual(result.formatScanApplicationCount, 2)
        XCTAssertEqual(result.formatApplicationCount, 4)
        XCTAssertEqual(costReadIndex, 4)
    }

    @MainActor
    private static func verifySelectionApplyFailureFallsThroughToNextGroup() async throws {
        var phases: [String] = []
        let result = try await MultiCameraIndependentFormatScanner.scan(
            isolatedBy: MainActor.shared,
            frontOptions: [Self.option(.hd720, fps: 30), Self.option(.hd1080, fps: 30)],
            backOptions: [Self.option(.hd1080, fps: 30)],
            mainPane: .front,
            requestedHDR: false,
            checkpoint: {},
            frontFormats: { [$0.width] },
            backFormats: { _ in [10] },
            hdrApplied: { _, _ in false },
            apply: { candidate, phase in
                phases.append("\(candidate.frontOption.width):\(phase)")
                return phase != .selection || candidate.frontOption.resolution != .hd1080
            },
            readCosts: { (hardwareCost: 0.7, pressureCost: 0.7) },
            didEvaluate: { _, _ in },
            didFindBest: { _, _, _ in },
            didRejectSelection: { _, _ in }
        )

        XCTAssertEqual(phases, [
            "1920:candidate",
            "1920:selection",
            "1280:candidate",
            "1280:selection"
        ])
        XCTAssertEqual(result.selection?.candidate.frontOption.resolution, .hd720)
        XCTAssertEqual(result.formatScanApplicationCount, 2)
        XCTAssertEqual(result.formatApplicationCount, 4)
    }

    @MainActor
    private static func verifyCancellationAfterCandidateApplyPropagatesBeforeCostRead() async {
        let gate = CancellationCheckpointGate(cancellationAt: 3)
        var costRead = false
        var applyCount = 0

        do {
            _ = try await MultiCameraIndependentFormatScanner.scan(
                isolatedBy: MainActor.shared,
                frontOptions: [Self.option(.hd1080, fps: 30)],
                backOptions: [Self.option(.hd1080, fps: 30)],
                mainPane: .front,
                requestedHDR: false,
                checkpoint: { try await gate.checkpoint() },
                frontFormats: { _ in [1] },
                backFormats: { _ in [10] },
                hdrApplied: { _, _ in false },
                apply: { _, _ in
                    applyCount += 1
                    return true
                },
                readCosts: {
                    costRead = true
                    return (hardwareCost: 0.7, pressureCost: 0.7)
                },
                didEvaluate: { _, _ in },
                didFindBest: { _, _, _ in },
                didRejectSelection: { _, _ in }
            )
            XCTFail("Expected cancellation to propagate")
        } catch is CancellationError {
            XCTAssertEqual(applyCount, 1)
            XCTAssertFalse(costRead)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    @MainActor
    private static func verifyCancellationAfterSelectionReapplyPropagatesBeforeCostRead() async {
        let gate = CancellationCheckpointGate(cancellationAt: 5)
        var costReadCount = 0
        var applyPhases: [MultiCameraIndependentFormatScanner.ApplicationPhase] = []

        do {
            _ = try await MultiCameraIndependentFormatScanner.scan(
                isolatedBy: MainActor.shared,
                frontOptions: [Self.option(.hd1080, fps: 30)],
                backOptions: [Self.option(.hd1080, fps: 30)],
                mainPane: .front,
                requestedHDR: false,
                checkpoint: { try await gate.checkpoint() },
                frontFormats: { _ in [1] },
                backFormats: { _ in [10] },
                hdrApplied: { _, _ in false },
                apply: { _, phase in
                    applyPhases.append(phase)
                    return true
                },
                readCosts: {
                    costReadCount += 1
                    return (hardwareCost: 0.7, pressureCost: 0.7)
                },
                didEvaluate: { _, _ in },
                didFindBest: { _, _, _ in },
                didRejectSelection: { _, _ in }
            )
            XCTFail("Expected cancellation to propagate")
        } catch is CancellationError {
            XCTAssertEqual(applyPhases, [.candidate, .selection])
            XCTAssertEqual(costReadCount, 1)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    private static func option(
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
}

private actor CancellationCheckpointGate {
    private let cancellationAt: Int
    private var count = 0

    init(cancellationAt: Int) {
        self.cancellationAt = cancellationAt
    }

    func checkpoint() throws {
        count += 1
        if count == cancellationAt { throw CancellationError() }
    }
}
