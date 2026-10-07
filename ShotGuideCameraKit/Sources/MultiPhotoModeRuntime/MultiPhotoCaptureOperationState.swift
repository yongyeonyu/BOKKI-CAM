#if os(iOS) || os(tvOS) || os(visionOS) || targetEnvironment(macCatalyst)

import Foundation

// RFC0071006: tokens and phase cancellation share the existing lock. Invoke
// gate/coordinator completion after unlocking so it can clear the active phase.
final class MultiPhotoCaptureOperationState: @unchecked Sendable {
    struct Token {
        let id: UUID
        let generation: UInt64
    }

    private let operationLock = NSLock()
    private var activeOperationID: UUID?
    private var operationGeneration: UInt64 = 0
    private var activePhaseCoordinator: (id: UUID, coordinator: CapturePhaseCoordinator,
        submissionGate: MultiPhotoCaptureSubmissionGate)?

    var captureOperationIsActive: Bool {
        operationLock.withLock { activeOperationID != nil }
    }

    func beginOperation() throws -> Token {
        operationLock.lock()
        defer { operationLock.unlock() }
        guard activeOperationID == nil else {
            throw MultiPhotoCaptureError.operationInProgress
        }
        operationGeneration &+= 1
        let token = Token(id: UUID(), generation: operationGeneration)
        activeOperationID = token.id
        return token
    }

    func finishOperation(_ token: Token) {
        operationLock.lock()
        if activeOperationID == token.id { activeOperationID = nil }
        operationLock.unlock()
    }

    func isOperationValid(_ token: Token) -> Bool {
        operationLock.lock()
        let valid = activeOperationID == token.id && operationGeneration == token.generation
        operationLock.unlock()
        return valid
    }

    func ensureCaptureIsIdle() throws {
        operationLock.lock()
        let busy = activeOperationID != nil
        operationLock.unlock()
        if busy { throw MultiPhotoCaptureError.operationInProgress }
    }

    func invalidateActiveOperation() {
        operationLock.lock()
        operationGeneration &+= 1
        let active = activePhaseCoordinator
        operationLock.unlock()
        active?.submissionGate.cancel()
        active?.coordinator.cancel(with: CancellationError())
    }

    func setActivePhaseCoordinator(_ coordinator: CapturePhaseCoordinator, id: UUID,
                                   submissionGate: MultiPhotoCaptureSubmissionGate) {
        operationLock.lock()
        activePhaseCoordinator = (id, coordinator, submissionGate)
        operationLock.unlock()
    }

    func clearActivePhaseCoordinator(id: UUID) {
        operationLock.lock()
        if activePhaseCoordinator?.id == id { activePhaseCoordinator = nil }
        operationLock.unlock()
    }

    func cancelActivePhaseCoordinator(with error: Error) {
        operationLock.lock()
        let active = activePhaseCoordinator
        operationLock.unlock()
        active?.submissionGate.cancel()
        active?.coordinator.cancel(with: error)
    }
}

#endif
