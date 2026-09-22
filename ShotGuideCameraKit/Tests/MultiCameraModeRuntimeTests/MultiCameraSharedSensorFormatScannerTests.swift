import MultiCameraModeRuntime
import MultiCameraModes
import XCTest

final class MultiCameraSharedSensorFormatScannerTests: XCTestCase {
    func testPreservesOrderAndSelectsFirstWithinBudget() async throws {
        try await Self.verifyPreservesOrderAndSelectsFirstWithinBudget()
    }

    func testApplicationFailureContinuesToNextCandidate() async throws {
        try await Self.verifyApplicationFailureContinuesToNextCandidate()
    }

    func testCheckpointFailureContinuesToNextCandidate() async throws {
        try await Self.verifyCheckpointFailureContinuesToNextCandidate()
    }

    func testCancellationAfterApplyPropagatesBeforeCostRead() async {
        await Self.verifyCancellationAfterApplyPropagatesBeforeCostRead()
    }

    @MainActor
    private static func verifyPreservesOrderAndSelectsFirstWithinBudget() async throws {
        let candidates = [
            candidate("over-budget", format: 1),
            candidate("first-accepted", format: 2),
            candidate("later", format: 3)
        ]
        let costs: [(hardwareCost: Float, systemPressureCost: Float)] = [
            (1.01, 0.5),
            (0.8, 0.9)
        ]
        var applied: [String] = []
        var hdrQueries: [String] = []
        var evaluations: [(String, Bool, Bool)] = []
        var costReadCount = 0

        let selection = try await MultiCameraSharedSensorFormatScanner.selectFirstWithinBudget(
            isolatedBy: MainActor.shared,
            candidates: candidates,
            checkpoint: {},
            hdrApplied: { candidate in
                hdrQueries.append(candidate.plan.formatID)
                return candidate.plan.formatID == "over-budget"
            },
            apply: { candidate, hdr in
                applied.append("\(candidate.plan.formatID):\(hdr)")
            },
            readCosts: {
                defer { costReadCount += 1 }
                return costs[costReadCount]
            },
            didFail: { _, _ in XCTFail("No candidate application should fail") },
            didEvaluate: { candidate, hdr, _, _, accepted in
                evaluations.append((candidate.plan.formatID, hdr, accepted))
            }
        )

        XCTAssertEqual(hdrQueries, ["over-budget", "first-accepted"])
        XCTAssertEqual(applied, ["over-budget:true", "first-accepted:false"])
        XCTAssertEqual(evaluations.map { $0.0 }, ["over-budget", "first-accepted"])
        XCTAssertEqual(evaluations.map { $0.1 }, [true, false])
        XCTAssertEqual(evaluations.map { $0.2 }, [false, true])
        XCTAssertEqual(costReadCount, 2)
        XCTAssertEqual(selection?.candidate.plan.formatID, "first-accepted")
        XCTAssertEqual(selection?.candidate.format, 2)
        XCTAssertEqual(selection?.hdrApplied, false)
    }

    @MainActor
    private static func verifyApplicationFailureContinuesToNextCandidate() async throws {
        var failed: [String] = []
        var applied: [String] = []
        var costReadCount = 0

        let selection = try await MultiCameraSharedSensorFormatScanner.selectFirstWithinBudget(
            isolatedBy: MainActor.shared,
            candidates: [candidate("fails", format: 1), candidate("works", format: 2)],
            checkpoint: {},
            hdrApplied: { _ in false },
            apply: { candidate, _ in
                applied.append(candidate.plan.formatID)
                if candidate.plan.formatID == "fails" {
                    throw ScannerTestError.applicationFailure
                }
            },
            readCosts: {
                costReadCount += 1
                return (hardwareCost: 0.7, systemPressureCost: 0.8)
            },
            didFail: { candidate, _ in failed.append(candidate.plan.formatID) },
            didEvaluate: { _, _, _, _, _ in }
        )

        XCTAssertEqual(applied, ["fails", "works"])
        XCTAssertEqual(failed, ["fails"])
        XCTAssertEqual(costReadCount, 1)
        XCTAssertEqual(selection?.candidate.plan.formatID, "works")
    }

    @MainActor
    private static func verifyCheckpointFailureContinuesToNextCandidate() async throws {
        let gate = ScannerCheckpointGate(failureAt: 1)
        var failed: [String] = []
        var applied: [String] = []

        let selection = try await MultiCameraSharedSensorFormatScanner.selectFirstWithinBudget(
            isolatedBy: MainActor.shared,
            candidates: [candidate("checkpoint-fails", format: 1), candidate("works", format: 2)],
            checkpoint: { try await gate.checkpoint() },
            hdrApplied: { _ in false },
            apply: { candidate, _ in applied.append(candidate.plan.formatID) },
            readCosts: { (hardwareCost: 0.7, systemPressureCost: 0.8) },
            didFail: { candidate, _ in failed.append(candidate.plan.formatID) },
            didEvaluate: { _, _, _, _, _ in }
        )

        XCTAssertEqual(failed, ["checkpoint-fails"])
        XCTAssertEqual(applied, ["works"])
        XCTAssertEqual(selection?.candidate.plan.formatID, "works")
    }

    @MainActor
    private static func verifyCancellationAfterApplyPropagatesBeforeCostRead() async {
        let gate = ScannerCheckpointGate(cancellationAt: 2)
        var applyCount = 0
        var costRead = false

        do {
            _ = try await MultiCameraSharedSensorFormatScanner.selectFirstWithinBudget(
                isolatedBy: MainActor.shared,
                candidates: [candidate("cancel", format: 1)],
                checkpoint: { try await gate.checkpoint() },
                hdrApplied: { _ in true },
                apply: { _, _ in applyCount += 1 },
                readCosts: {
                    costRead = true
                    return (hardwareCost: 0.7, systemPressureCost: 0.8)
                },
                didFail: { _, _ in XCTFail("Cancellation is not a candidate failure") },
                didEvaluate: { _, _, _, _, _ in XCTFail("Cancelled work must not be evaluated") }
            )
            XCTFail("Expected cancellation to propagate")
        } catch is CancellationError {
            XCTAssertEqual(applyCount, 1)
            XCTAssertFalse(costRead)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    private static func candidate(
        _ id: String,
        format: Int
    ) -> MultiCameraSharedSensorFormatScanner.Candidate<Int> {
        MultiCameraSharedSensorFormatScanner.Candidate(
            plan: MultiCameraSharedSensorFormatPlan(
                formatID: id,
                sourceResolution: .hd1080,
                sourceFrameRate: 30,
                frontOutputResolution: .hd1080,
                frontOutputFrameRate: 30,
                backOutputResolution: .hd1080,
                backOutputFrameRate: 30
            ),
            format: format
        )
    }
}

private enum ScannerTestError: Error {
    case applicationFailure
    case checkpointFailure
}

private actor ScannerCheckpointGate {
    private let cancellationAt: Int?
    private let failureAt: Int?
    private var checkpointCount = 0

    init(cancellationAt: Int? = nil, failureAt: Int? = nil) {
        self.cancellationAt = cancellationAt
        self.failureAt = failureAt
    }

    func checkpoint() throws {
        checkpointCount += 1
        if let cancellationAt, checkpointCount == cancellationAt { throw CancellationError() }
        if let failureAt, checkpointCount == failureAt { throw ScannerTestError.checkpointFailure }
    }
}
