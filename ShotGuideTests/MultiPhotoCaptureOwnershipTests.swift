import CameraCore
import Foundation
@testable import MultiPhotoModeRuntime
import XCTest

// RFC0071006: these fixtures never start a camera session or write Photos.
final class MultiPhotoCaptureOwnershipTests: XCTestCase {
    func testOperationIsExclusiveUntilItsOwnerFinishes() throws {
        let state = MultiPhotoCaptureOperationState()
        let token = try state.beginOperation()
        XCTAssertTrue(state.captureOperationIsActive)
        XCTAssertTrue(state.isOperationValid(token))
        XCTAssertThrowsError(try state.beginOperation()) { error in
            guard case .operationInProgress = error as? MultiPhotoCaptureError else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertThrowsError(try state.ensureCaptureIsIdle())
        state.finishOperation(token)
        XCTAssertFalse(state.captureOperationIsActive)
        XCTAssertFalse(state.isOperationValid(token))
        XCTAssertNoThrow(try state.ensureCaptureIsIdle())
    }

    func testInvalidatedOperationRemainsBusyUntilCleanupFinishes() throws {
        let state = MultiPhotoCaptureOperationState()
        let token = try state.beginOperation()
        state.invalidateActiveOperation()
        XCTAssertFalse(state.isOperationValid(token))
        XCTAssertTrue(state.captureOperationIsActive)
        XCTAssertThrowsError(try state.beginOperation())
        state.finishOperation(token)
        let next = try state.beginOperation()
        XCTAssertGreaterThan(next.generation, token.generation)
        XCTAssertNotEqual(next.id, token.id)
        XCTAssertTrue(state.isOperationValid(next))
        state.finishOperation(next)
    }

    func testLateFinishCannotReleaseANewerOperation() throws {
        let state = MultiPhotoCaptureOperationState()
        let old = try state.beginOperation()
        state.finishOperation(old)
        let current = try state.beginOperation()
        state.finishOperation(old)
        XCTAssertTrue(state.captureOperationIsActive)
        XCTAssertTrue(state.isOperationValid(current))
        XCTAssertFalse(state.isOperationValid(old))
        state.finishOperation(current)
    }

    func testConcurrentBeginsAdmitOnlyOneOwner() {
        let state = MultiPhotoCaptureOperationState()
        let log = MultiPhotoOwnershipLog()
        DispatchQueue.concurrentPerform(iterations: 64) { _ in
            do { log.record(try state.beginOperation()) }
            catch { log.record(error) }
        }
        XCTAssertEqual(log.tokens.count, 1)
        XCTAssertEqual(log.errors.count, 63)
        XCTAssertTrue(log.errors.allSatisfy {
            if case .operationInProgress = $0 as? MultiPhotoCaptureError { return true }
            return false
        })
        if let token = log.tokens.first { state.finishOperation(token) }
    }

    func testPhaseCancellationUnlocksBeforeReentrantCompletion() throws {
        let state = MultiPhotoCaptureOperationState()
        let token = try state.beginOperation()
        let phaseID = UUID()
        let log = MultiPhotoOwnershipLog()
        let gate = MultiPhotoCaptureSubmissionGate()
        let coordinator = CapturePhaseCoordinator(expectedCount: 2, maxBytes: 32) { result in
            state.clearActivePhaseCoordinator(id: phaseID)
            log.record(result)
        }
        state.setActivePhaseCoordinator(coordinator, id: phaseID, submissionGate: gate)
        state.invalidateActiveOperation()
        state.cancelActivePhaseCoordinator(with: MultiPhotoCaptureError.captureTimedOut)
        coordinator.receive(.success(Self.photo(.backWide, bytes: 4)))
        XCTAssertFalse(gate.submitIfActive { XCTFail("Cancelled phase submitted a shutter") })
        XCTAssertEqual(log.results.count, 1)
        guard case .failure(let error) = try XCTUnwrap(log.results.first) else {
            return XCTFail("Cancelled phase succeeded")
        }
        XCTAssertTrue(error is CancellationError)
        state.finishOperation(token)
    }

    func testLatePhaseClearCannotDetachTheCurrentCoordinator() throws {
        let state = MultiPhotoCaptureOperationState()
        let oldID = UUID()
        let currentID = UUID()
        let oldLog = MultiPhotoOwnershipLog()
        let currentLog = MultiPhotoOwnershipLog()
        let oldGate = MultiPhotoCaptureSubmissionGate()
        let currentGate = MultiPhotoCaptureSubmissionGate()
        let old = CapturePhaseCoordinator(expectedCount: 1, maxBytes: 32) { oldLog.record($0) }
        let current = CapturePhaseCoordinator(expectedCount: 1, maxBytes: 32) {
            state.clearActivePhaseCoordinator(id: currentID)
            currentLog.record($0)
        }
        state.setActivePhaseCoordinator(old, id: oldID, submissionGate: oldGate)
        state.setActivePhaseCoordinator(current, id: currentID, submissionGate: currentGate)
        state.clearActivePhaseCoordinator(id: oldID)
        state.cancelActivePhaseCoordinator(with: MultiPhotoCaptureError.captureTimedOut)
        XCTAssertTrue(oldGate.submitIfActive {})
        XCTAssertFalse(currentGate.submitIfActive {})
        XCTAssertTrue(oldLog.results.isEmpty)
        guard case .failure(let error) = try XCTUnwrap(currentLog.results.first),
              case .captureTimedOut = error as? MultiPhotoCaptureError else {
            return XCTFail("Current phase was not cancelled")
        }
        old.cancel(with: CancellationError())
    }

    func testPhaseCollectsEveryOriginalAndPreservesCallbackMetadata() throws {
        let log = MultiPhotoOwnershipLog()
        let coordinator = CapturePhaseCoordinator(expectedCount: 2, maxBytes: 8) { log.record($0) }
        let wide = Self.photo(.backWide, bytes: 3)
        let front = Self.photo(.front, bytes: 5)
        coordinator.receive(.success(front))
        XCTAssertTrue(log.results.isEmpty)
        coordinator.receive(.success(wide))
        let photos = try XCTUnwrap(log.results.first).get()
        XCTAssertEqual(photos.map(\.role), [.front, .backWide])
        XCTAssertEqual(photos.map(\.data), [front.data, wide.data])
        XCTAssertEqual(photos.map(\.presentationTimestamp), [front.presentationTimestamp, wide.presentationTimestamp])
        XCTAssertEqual(photos.map(\.hostTimestamp), [front.hostTimestamp, wide.hostTimestamp])
        XCTAssertEqual(photos.map(\.orientationResolution), [front.orientationResolution, wide.orientationResolution])
        XCTAssertEqual(photos.map(\.appliedPhotoDimensions), [front.appliedPhotoDimensions, wide.appliedPhotoDimensions])
        XCTAssertTrue(photos.allSatisfy(\.hasNativeCaptureTimestamp))
        coordinator.cancel(with: MultiPhotoCaptureError.captureTimedOut)
        XCTAssertEqual(log.results.count, 1)
    }

    func testMemoryLimitRejectsTheWholePhaseAndIgnoresLateResults() throws {
        let log = MultiPhotoOwnershipLog()
        let coordinator = CapturePhaseCoordinator(expectedCount: 2, maxBytes: 7) { log.record($0) }
        coordinator.receive(.success(Self.photo(.backWide, bytes: 3)))
        coordinator.receive(.success(Self.photo(.front, bytes: 5)))
        coordinator.receive(.success(Self.photo(.backUltraWide, bytes: 1)))
        coordinator.cancel(with: CancellationError())
        XCTAssertEqual(log.results.count, 1)
        guard case .failure(let error) = try XCTUnwrap(log.results.first),
              case .memoryLimitExceeded = error as? MultiPhotoCaptureError else {
            return XCTFail("Expected a memory limit failure")
        }
    }

    func testFirstDelegateFailureIsPreserved() throws {
        let log = MultiPhotoOwnershipLog()
        let coordinator = CapturePhaseCoordinator(expectedCount: 2, maxBytes: 32) { log.record($0) }
        let failure = NSError(domain: "RFC0071006.Delegate", code: 17)
        coordinator.receive(.failure(failure))
        coordinator.receive(.success(Self.photo(.backWide, bytes: 3)))
        coordinator.cancel(with: CancellationError())
        XCTAssertEqual(log.results.count, 1)
        guard case .failure(let error) = try XCTUnwrap(log.results.first) else {
            return XCTFail("Failed phase succeeded")
        }
        XCTAssertEqual(error as NSError, failure)
    }

    func testTimeoutCompletesOnceDespiteLaterCallbackAndCancellation() throws {
        let log = MultiPhotoOwnershipLog()
        let coordinator = CapturePhaseCoordinator(expectedCount: 1, maxBytes: 32) { log.record($0) }
        coordinator.cancel(with: MultiPhotoCaptureError.captureTimedOut)
        coordinator.receive(.success(Self.photo(.backWide, bytes: 3)))
        coordinator.cancel(with: CancellationError())
        XCTAssertEqual(log.results.count, 1)
        guard case .failure(let error) = try XCTUnwrap(log.results.first),
              case .captureTimedOut = error as? MultiPhotoCaptureError else {
            return XCTFail("Timeout was not preserved")
        }
    }

    func testConcurrentPhaseCallbacksAndCancellationCompleteOnce() {
        let log = MultiPhotoOwnershipLog()
        let coordinator = CapturePhaseCoordinator(expectedCount: 63, maxBytes: 128) { log.record($0) }
        DispatchQueue.concurrentPerform(iterations: 64) { index in
            if index == 0 { coordinator.cancel(with: CancellationError()) }
            else { coordinator.receive(.success(Self.photo(.backWide, bytes: 1))) }
        }
        XCTAssertEqual(log.results.count, 1)
    }

    private static func photo(_ role: MultiCameraRole, bytes: Int) -> CapturedPhoto {
        CapturedPhoto(role: role, deviceID: role.rawValue,
            appliedPhotoDimensions: MultiPhotoDimensions(width: 4032, height: 3024),
            data: Data(repeating: role == .front ? 2 : 1, count: bytes),
            presentationTimestamp: CaptureClock(nanoseconds: role == .front ? 110 : 100),
            hostTimestamp: CaptureClock(nanoseconds: 999), hasNativeCaptureTimestamp: true,
            orientationResolution: CameraOrientationResolution(
                sensor: SensorUprightSnapshot(role: role, position: role == .front ? .front : .back,
                    deviceType: "fixture", previewAngle: 90, captureAngle: 90),
                canvas: .portrait, mirror: role == .front, orientationEpoch: 3))
    }
}

private final class MultiPhotoOwnershipLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storedTokens: [MultiPhotoCaptureOperationState.Token] = []
    private var storedErrors: [Error] = []
    private var storedResults: [Result<[CapturedPhoto], Error>] = []
    var tokens: [MultiPhotoCaptureOperationState.Token] { lock.withLock { storedTokens } }
    var errors: [Error] { lock.withLock { storedErrors } }
    var results: [Result<[CapturedPhoto], Error>] { lock.withLock { storedResults } }
    func record(_ token: MultiPhotoCaptureOperationState.Token) { lock.withLock { storedTokens.append(token) } }
    func record(_ error: Error) { lock.withLock { storedErrors.append(error) } }
    func record(_ result: Result<[CapturedPhoto], Error>) { lock.withLock { storedResults.append(result) } }
}
