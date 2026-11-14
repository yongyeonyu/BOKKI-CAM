import CameraCore
import Foundation
@testable import MultiPhotoModeRuntime
import XCTest

/// AUDIT1113 (A4/D4): a Multi Photo take keeps the lenses that delivered.
final class MultiPhotoPartialTakeTests: XCTestCase {
    private struct Photo: MultiPhotoPhaseItem {
        let role: MultiCameraRole
        let byteCount: Int
    }

    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [Result<MultiPhotoPhaseOutcome<Photo>, Error>] = []
        var results: [Result<MultiPhotoPhaseOutcome<Photo>, Error>] { lock.withLock { stored } }
        func record(_ result: Result<MultiPhotoPhaseOutcome<Photo>, Error>) { lock.withLock { stored.append(result) } }
    }

    // MARK: phase collector

    func testEveryLensDeliveredCompletesWithoutFailures() throws {
        let log = Log()
        let phase = MultiPhotoPhaseCollector<Photo>(expectedRoles: [.backUltraWide, .backWide, .backTelephoto], maxBytes: 100) { log.record($0) }
        phase.receive(role: .backWide, .success(Photo(role: .backWide, byteCount: 10)))
        phase.receive(role: .backUltraWide, .success(Photo(role: .backUltraWide, byteCount: 10)))
        XCTAssertTrue(log.results.isEmpty)
        phase.receive(role: .backTelephoto, .success(Photo(role: .backTelephoto, byteCount: 10)))
        let outcome = try XCTUnwrap(log.results.first).get()
        XCTAssertEqual(outcome.photos.map(\.role), [.backWide, .backUltraWide, .backTelephoto])
        XCTAssertTrue(outcome.failures.isEmpty)
    }

    func testOneLensFailingKeepsTheOthersAndTheNSErrorCode() throws {
        let log = Log()
        let phase = MultiPhotoPhaseCollector<Photo>(expectedRoles: [.backUltraWide, .backWide, .backTelephoto], maxBytes: 100) { log.record($0) }
        phase.receive(role: .backTelephoto, .failure(NSError(domain: "AVFoundationErrorDomain", code: -11800)))
        phase.receive(role: .backWide, .success(Photo(role: .backWide, byteCount: 10)))
        phase.receive(role: .backUltraWide, .success(Photo(role: .backUltraWide, byteCount: 10)))
        let outcome = try XCTUnwrap(log.results.first).get()
        XCTAssertEqual(Set(outcome.photos.map(\.role)), [.backWide, .backUltraWide])
        let failure = try XCTUnwrap(outcome.failures.first)
        XCTAssertEqual(failure.role, .backTelephoto)
        XCTAssertEqual(failure.error.underlyingCode, -11800)
        XCTAssertFalse(failure.error.isMediaServicesReset, "only -11819 is retried")
    }

    func testAllLensesFailingStillCompletesWithEveryRoleReported() throws {
        let log = Log()
        let phase = MultiPhotoPhaseCollector<Photo>(expectedRoles: [.backUltraWide, .backWide], maxBytes: 100) { log.record($0) }
        let reset = NSError(domain: "AVFoundationErrorDomain", code: -11819)
        phase.receive(role: .backUltraWide, .failure(reset))
        phase.receive(role: .backWide, .failure(reset))
        let outcome = try XCTUnwrap(log.results.first).get()
        XCTAssertTrue(outcome.photos.isEmpty)
        XCTAssertEqual(outcome.failures.map(\.role), [.backUltraWide, .backWide])
        XCTAssertTrue(outcome.failures.allSatisfy(\.error.isMediaServicesReset))
        // The service retries exactly these lenses once.
        XCTAssertEqual(MediaServicesResetPolicy.rolesToRetry(
            failures: outcome.failures.map { ($0.role, $0.error.isMediaServicesReset) }, alreadyRetried: false),
            [.backUltraWide, .backWide])
    }

    func testDeadlineKeepsReceivedPhotosAndNamesTheSilentLens() throws {
        let log = Log()
        let phase = MultiPhotoPhaseCollector<Photo>(expectedRoles: [.backUltraWide, .backWide], maxBytes: 100) { log.record($0) }
        phase.receive(role: .backWide, .success(Photo(role: .backWide, byteCount: 10)))
        phase.timeOut()
        phase.receive(role: .backUltraWide, .success(Photo(role: .backUltraWide, byteCount: 10)))
        XCTAssertEqual(log.results.count, 1)
        let outcome = try XCTUnwrap(log.results.first).get()
        XCTAssertEqual(outcome.photos.map(\.role), [.backWide])
        guard case .captureTimedOut = try XCTUnwrap(outcome.failures.first).error else {
            return XCTFail("the silent lens is reported as timed out")
        }
    }

    func testByteCapCostsOnlyTheLensOverIt() throws {
        let log = Log()
        let phase = MultiPhotoPhaseCollector<Photo>(expectedRoles: [.backUltraWide, .backWide], maxBytes: 15) { log.record($0) }
        phase.receive(role: .backWide, .success(Photo(role: .backWide, byteCount: 10)))
        phase.receive(role: .backUltraWide, .success(Photo(role: .backUltraWide, byteCount: 10)))
        let outcome = try XCTUnwrap(log.results.first).get()
        XCTAssertEqual(outcome.photos.map(\.role), [.backWide])
        guard case .memoryLimitExceeded = try XCTUnwrap(outcome.failures.first).error else {
            return XCTFail("the lens over the cap is reported")
        }
    }

    func testCancellationStillFailsTheWholePhase() {
        let log = Log()
        let phase = MultiPhotoPhaseCollector<Photo>(expectedRoles: [.backUltraWide, .backWide], maxBytes: 100) { log.record($0) }
        phase.receive(role: .backWide, .success(Photo(role: .backWide, byteCount: 10)))
        phase.cancel(with: CancellationError())
        phase.receive(role: .backUltraWide, .success(Photo(role: .backUltraWide, byteCount: 10)))
        XCTAssertEqual(log.results.count, 1)
        guard case .failure(let error) = log.results.first else { return XCTFail("cancelled phase succeeded") }
        XCTAssertTrue(error is CancellationError)
    }

    // MARK: what the take is

    func testDeliveryForEveryLensCombination() {
        typealias P = MultiPhotoProductionResultPolicy
        let three = P.allowedRoles
        XCTAssertEqual(P.delivery(requestedRoles: three, capturedRoles: [.backTelephoto, .backUltraWide, .backWide]), .complete)
        XCTAssertEqual(P.delivery(requestedRoles: three, capturedRoles: [.backWide, .backUltraWide]), .partial(missing: [.backTelephoto]))
        XCTAssertEqual(P.delivery(requestedRoles: three, capturedRoles: [.backWide]), .partial(missing: [.backUltraWide, .backTelephoto]))
        XCTAssertEqual(P.delivery(requestedRoles: three, capturedRoles: []), .rejected)
        XCTAssertEqual(P.delivery(requestedRoles: three, capturedRoles: [.backWide, .backWide]), .rejected)
        XCTAssertEqual(P.delivery(requestedRoles: [.backWide], capturedRoles: [.backTelephoto]), .rejected)
        XCTAssertEqual(P.delivery(requestedRoles: [.backWide, .front], capturedRoles: [.backWide]), .rejected)
        // `accepts` still requires every requested lens (composition inputs).
        XCTAssertFalse(P.accepts(requestedRoles: three, capturedRoles: [.backWide, .backUltraWide]))
    }

    func testMergeTakeMissingOneLensSavesTheOtherAndSkipsOnlyTheMerge() {
        let merge = WideExtendedCompositionPolicy.requiredRoles
        XCTAssertEqual(MultiPhotoProductionResultPolicy.delivery(requestedRoles: merge, capturedRoles: [.backWide]),
                       .partial(missing: [.backUltraWide]))
        let take = MultiPhotoTake(
            takeID: "t", plan: MultiPhotoCapturePlan(kind: .sequential, isExactSimultaneous: false, reason: nil),
            commonStart: CaptureClock(nanoseconds: 0), assets: [],
            captureFailures: [MultiPhotoManifestError(assetID: "t-backUltraWide", role: .backUltraWide, stage: "capture", message: "x")]
        )
        XCTAssertEqual(take.missingRoles, [.backUltraWide])
        XCTAssertNotNil(WideExtendedCompositionPolicy.blockReason(for: take))
    }

    func testTakeWithoutCaptureFailuresEncodesAsBeforeAndOldTakesDecode() throws {
        let plan = MultiPhotoCapturePlan(kind: .sequential, isExactSimultaneous: false, reason: nil)
        let take = MultiPhotoTake(takeID: "t", plan: plan, commonStart: CaptureClock(nanoseconds: 1))
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(take)) as? [String: Any]
        XCTAssertNil(json?["captureFailures"], "a complete take is stored exactly as before AUDIT1113")
        let decoded = try JSONDecoder().decode(MultiPhotoTake.self, from: JSONEncoder().encode(take))
        XCTAssertEqual(decoded, take)
        let partial = MultiPhotoTake(takeID: "t", plan: plan, commonStart: CaptureClock(nanoseconds: 1), captureFailures: [
            MultiPhotoManifestError(assetID: "t-backWide", role: .backWide, stage: "capture", message: "timed out")
        ])
        XCTAssertEqual(try JSONDecoder().decode(MultiPhotoTake.self, from: JSONEncoder().encode(partial)), partial)
    }
}
