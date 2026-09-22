import CameraContracts
import Foundation

public typealias CaptureSessionStopOperation = @Sendable () async -> Void

public struct CaptureOperationLease: Sendable {
    public let generation: CaptureGeneration
    public let requestID: UInt64

    private let validate: @Sendable () async throws -> Void

    fileprivate init(
        generation: CaptureGeneration,
        requestID: UInt64,
        validate: @escaping @Sendable () async throws -> Void
    ) {
        self.generation = generation
        self.requestID = requestID
        self.validate = validate
    }

    public func checkpoint() async throws {
        try await validate()
        try Task.checkCancellation()
    }
}

public enum CaptureSessionPhase: String, Codable, Equatable, Sendable {
    case idle
    case prepared
    case starting
    case ready
}

public enum CaptureSessionCommand: String, Codable, Equatable, Sendable {
    case prepared
    case started
    case reconfigured
    case published
    case recordingStartRequested
    case recordingStarted
    case recordingFinished
    case stopped
    case discarded
    case failed
}

public struct CaptureSessionTraceEvent: Codable, Equatable, Sendable {
    public let sequence: UInt64
    public let command: CaptureSessionCommand
    public let generation: CaptureGeneration?
    public let family: CaptureGraphFamily?
    public let detail: String

    public init(
        sequence: UInt64,
        command: CaptureSessionCommand,
        generation: CaptureGeneration?,
        family: CaptureGraphFamily?,
        detail: String
    ) {
        self.sequence = sequence
        self.command = command
        self.generation = generation
        self.family = family
        self.detail = detail
    }
}

public struct CaptureSessionSnapshot: Codable, Equatable, Sendable {
    public let phase: CaptureSessionPhase
    public let plan: CaptureGraphPlan?
    public let readiness: CaptureReadiness?
    public let recordingGeneration: CaptureGeneration?
    public let latestRequestID: UInt64

    public init(
        phase: CaptureSessionPhase,
        plan: CaptureGraphPlan?,
        readiness: CaptureReadiness?,
        recordingGeneration: CaptureGeneration?,
        latestRequestID: UInt64
    ) {
        self.phase = phase
        self.plan = plan
        self.readiness = readiness
        self.recordingGeneration = recordingGeneration
        self.latestRequestID = latestRequestID
    }

    public func confirmsCurrentReadyPublication(
        _ publication: CaptureSessionSnapshot,
        generation: CaptureGeneration,
        mode: CameraMode
    ) -> Bool {
        guard phase == .ready,
              publication.phase == .ready,
              latestRequestID == publication.latestRequestID,
              plan == publication.plan,
              readiness == publication.readiness,
              let plan,
              let readiness else { return false }
        return plan.generation == generation
            && plan.settings.mode == mode
            && readiness.generation == generation
            && readiness.mode == mode
            && readiness.isReady
    }
}

public enum CaptureSessionCoordinatorError: Error, Equatable, Sendable {
    case superseded(CaptureGeneration)
    case graphNotPrepared
    case generationMismatch(expected: CaptureGeneration, actual: CaptureGeneration)
    case graphFamilyMismatch(expected: CaptureGraphFamily, actual: CaptureGraphFamily)
    case incompatibleReconfiguration(CaptureGraphFamily, CaptureGraphFamily)
    case readinessMismatch(CaptureGeneration)
    case graphNotReady(CaptureGeneration)
    case recordingStartNotReserved(CaptureGeneration)
    case recordingInProgress(CaptureGeneration)
}

public protocol CaptureSessionCoordinating: Actor {
    func prepare(
        _ plan: CaptureGraphPlan,
        stop: @escaping CaptureSessionStopOperation
    ) async throws

    func start<Result: Sendable>(
        generation: CaptureGeneration,
        operation: @escaping @Sendable (CaptureOperationLease) async throws -> Result
    ) async throws -> Result

    func reconfigure<Result: Sendable>(
        _ plan: CaptureGraphPlan,
        operation: @escaping @Sendable (CaptureOperationLease) async throws -> Result
    ) async throws -> Result

    func performGraphOperation<Result: Sendable>(
        expectedFamily: CaptureGraphFamily,
        generation: CaptureGeneration,
        operation: @escaping @MainActor @Sendable (CaptureOperationLease) async throws -> Result
    ) async throws -> Result

    @discardableResult
    func publish(_ readiness: CaptureReadiness) async throws -> CaptureSessionSnapshot
    func stop(force: Bool) async throws
    func reserveRecordingStart(generation: CaptureGeneration) async throws
    func markRecordingStarted(generation: CaptureGeneration) throws
    func markRecordingFinished(generation: CaptureGeneration)
    func snapshot() -> CaptureSessionSnapshot
}

public actor CaptureSessionCoordinator: CaptureSessionCoordinating {
    private struct OwnedGraph: Sendable {
        let plan: CaptureGraphPlan
        let requestID: UInt64
        let stop: CaptureSessionStopOperation
    }

    private let traceLimit: Int
    private var phase: CaptureSessionPhase = .idle
    private var graph: OwnedGraph?
    private var readiness: CaptureReadiness?
    private var recordingStartReservation: CaptureGeneration?
    private var recordingGeneration: CaptureGeneration?
    private var latestRequestID: UInt64 = 0
    private var traceSequence: UInt64 = 0
    private var trace: [CaptureSessionTraceEvent] = []
    private var operationLocked = false
    private var operationWaiters: [CheckedContinuation<Void, Never>] = []

    public init(traceLimit: Int = 128) {
        self.traceLimit = max(1, traceLimit)
    }

    public func prepare(
        _ plan: CaptureGraphPlan,
        stop: @escaping CaptureSessionStopOperation
    ) async throws {
        try Task.checkCancellation()
        try ensureRecordingAllowsMutation()
        let requestID = registerRequest()
        await acquireOperation()
        defer { releaseOperation() }
        try ensureRecordingAllowsMutation()
        try ensureCurrent(requestID, generation: plan.generation)

        await stopOwnedGraph(command: .stopped, detail: "replaced")
        try ensureCurrent(requestID, generation: plan.generation)
        graph = OwnedGraph(plan: plan, requestID: requestID, stop: stop)
        phase = .prepared
        readiness = nil
        appendTrace(.prepared, plan: plan, detail: "request=\(requestID)")
    }

    public func start<Result: Sendable>(
        generation: CaptureGeneration,
        operation: @escaping @Sendable (CaptureOperationLease) async throws -> Result
    ) async throws -> Result {
        try Task.checkCancellation()
        await acquireOperation()
        defer { releaseOperation() }
        guard let current = graph, phase == .prepared else {
            throw CaptureSessionCoordinatorError.graphNotPrepared
        }
        guard current.plan.generation == generation else {
            throw CaptureSessionCoordinatorError.generationMismatch(
                expected: current.plan.generation,
                actual: generation
            )
        }
        try ensureCurrent(current.requestID, generation: generation)
        phase = .starting
        let lease = makeLease(requestID: current.requestID, generation: generation)

        let result: Result
        do {
            try await lease.checkpoint()
            result = try await operation(lease)
            try await lease.checkpoint()
        } catch let error as CaptureSessionCoordinatorError {
            if case .superseded = error {
                appendTrace(.discarded, plan: current.plan, detail: "start_superseded")
            } else {
                appendTrace(.failed, plan: current.plan, detail: "start")
                await stopOwnedGraph(command: .stopped, detail: "start_failed")
            }
            throw error
        } catch is CancellationError {
            appendTrace(.discarded, plan: current.plan, detail: "start_cancelled")
            await stopOwnedGraph(command: .stopped, detail: "start_cancelled")
            throw CancellationError()
        } catch {
            appendTrace(.failed, plan: current.plan, detail: "start")
            await stopOwnedGraph(command: .stopped, detail: "start_failed")
            throw error
        }
        appendTrace(.started, plan: current.plan, detail: "awaiting_readiness")
        return result
    }

    public func reconfigure<Result: Sendable>(
        _ plan: CaptureGraphPlan,
        operation: @escaping @Sendable (CaptureOperationLease) async throws -> Result
    ) async throws -> Result {
        try Task.checkCancellation()
        try ensureRecordingAllowsMutation()
        let requestID = registerRequest()
        await acquireOperation()
        defer { releaseOperation() }
        try ensureRecordingAllowsMutation()
        try ensureCurrent(requestID, generation: plan.generation)
        guard let current = graph, phase == .ready || phase == .starting else {
            if let current = graph {
                graph = OwnedGraph(
                    plan: current.plan,
                    requestID: requestID,
                    stop: current.stop
                )
            }
            throw CaptureSessionCoordinatorError.graphNotReady(plan.generation)
        }
        guard current.plan.signature.canReconfigureInPlace(to: plan.signature) else {
            graph = OwnedGraph(
                plan: current.plan,
                requestID: requestID,
                stop: current.stop
            )
            appendTrace(.failed, plan: plan, detail: "incompatible_reconfigure")
            throw CaptureSessionCoordinatorError.incompatibleReconfiguration(
                current.plan.signature.family,
                plan.signature.family
            )
        }

        let replacement = OwnedGraph(plan: plan, requestID: requestID, stop: current.stop)
        graph = replacement
        phase = .starting
        readiness = nil
        let lease = makeLease(requestID: requestID, generation: plan.generation)
        let result: Result
        do {
            try await lease.checkpoint()
            result = try await operation(lease)
            try await lease.checkpoint()
        } catch let error as CaptureSessionCoordinatorError {
            if case .superseded = error {
                appendTrace(.discarded, plan: plan, detail: "reconfigure_superseded")
            } else {
                appendTrace(.failed, plan: plan, detail: "reconfigure")
                await stopOwnedGraph(command: .stopped, detail: "reconfigure_failed")
            }
            throw error
        } catch is CancellationError {
            appendTrace(.discarded, plan: plan, detail: "reconfigure_cancelled")
            await stopOwnedGraph(command: .stopped, detail: "reconfigure_cancelled")
            throw CancellationError()
        } catch {
            appendTrace(.failed, plan: plan, detail: "reconfigure")
            await stopOwnedGraph(command: .stopped, detail: "reconfigure_failed")
            throw error
        }
        appendTrace(.reconfigured, plan: plan, detail: "awaiting_readiness")
        return result
    }

    public func performGraphOperation<Result: Sendable>(
        expectedFamily: CaptureGraphFamily,
        generation: CaptureGeneration,
        operation: @escaping @MainActor @Sendable (CaptureOperationLease) async throws -> Result
    ) async throws -> Result {
        try Task.checkCancellation()
        await acquireOperation()
        defer { releaseOperation() }
        guard let current = graph,
              phase == .starting || phase == .ready else {
            throw CaptureSessionCoordinatorError.graphNotReady(generation)
        }
        guard current.plan.signature.family == expectedFamily else {
            throw CaptureSessionCoordinatorError.graphFamilyMismatch(
                expected: expectedFamily,
                actual: current.plan.signature.family
            )
        }
        guard current.plan.generation == generation else {
            throw CaptureSessionCoordinatorError.generationMismatch(
                expected: current.plan.generation,
                actual: generation
            )
        }
        try ensureCurrent(current.requestID, generation: generation)
        try ensureRecordingAllowsMutation()
        let lease = makeLease(requestID: current.requestID, generation: generation)
        try await lease.checkpoint()
        return try await operation(lease)
    }

    @discardableResult
    public func publish(_ readiness: CaptureReadiness) async throws -> CaptureSessionSnapshot {
        await acquireOperation()
        defer { releaseOperation() }
        guard let current = graph, phase == .starting else {
            throw CaptureSessionCoordinatorError.graphNotReady(readiness.generation)
        }
        guard current.plan.generation == readiness.generation else {
            appendTrace(
                .discarded,
                plan: current.plan,
                detail: "readiness_generation_mismatch request_id=\(current.requestID) expected=\(current.plan.generation.rawValue) actual=\(readiness.generation.rawValue) expected_mode=\(current.plan.settings.mode.rawValue) actual_mode=\(readiness.mode.rawValue)"
            )
            throw CaptureSessionCoordinatorError.superseded(readiness.generation)
        }
        guard current.plan.settings.mode == readiness.mode else {
            appendTrace(
                .failed,
                plan: current.plan,
                detail: "readiness_mode_mismatch request_id=\(current.requestID) expected=\(current.plan.settings.mode.rawValue) actual=\(readiness.mode.rawValue) generation=\(readiness.generation.rawValue)"
            )
            await stopOwnedGraph(command: .stopped, detail: "readiness_mismatch")
            throw CaptureSessionCoordinatorError.readinessMismatch(readiness.generation)
        }
        try ensureCurrent(current.requestID, generation: readiness.generation)
        guard readiness.isReady else {
            appendTrace(.failed, plan: current.plan, detail: "not_ready")
            await stopOwnedGraph(command: .stopped, detail: "not_ready")
            throw CaptureSessionCoordinatorError.graphNotReady(readiness.generation)
        }
        self.readiness = readiness
        phase = .ready
        appendTrace(.published, plan: current.plan, detail: "ready")
        return snapshot()
    }

    public func stop(force: Bool = false) async throws {
        if !force { try ensureRecordingAllowsMutation() }
        _ = registerRequest()
        await acquireOperation()
        defer { releaseOperation() }
        if !force { try ensureRecordingAllowsMutation() }
        await stopOwnedGraph(command: .stopped, detail: force ? "forced" : "requested")
        recordingStartReservation = nil
        recordingGeneration = nil
    }

    public func reserveRecordingStart(generation: CaptureGeneration) async throws {
        try Task.checkCancellation()
        guard let current = graph,
              phase == .ready,
              current.plan.generation == generation else {
            throw CaptureSessionCoordinatorError.graphNotReady(generation)
        }
        try ensureRecordingAllowsMutation()
        let requestID = current.requestID
        try ensureCurrent(requestID, generation: generation)
        appendTrace(.recordingStartRequested, plan: current.plan, detail: "awaiting_graph_operations")

        await acquireOperation()
        defer { releaseOperation() }
        try Task.checkCancellation()
        guard let current = graph,
              phase == .ready,
              current.plan.generation == generation,
              current.requestID == requestID else {
            throw CaptureSessionCoordinatorError.graphNotReady(generation)
        }
        try ensureRecordingAllowsMutation()
        try ensureCurrent(requestID, generation: generation)
        recordingStartReservation = generation
    }

    public func markRecordingStarted(generation: CaptureGeneration) throws {
        try Task.checkCancellation()
        guard recordingStartReservation == generation else {
            throw CaptureSessionCoordinatorError.recordingStartNotReserved(generation)
        }
        guard let current = graph,
              phase == .ready,
              current.plan.generation == generation else {
            throw CaptureSessionCoordinatorError.graphNotReady(generation)
        }
        recordingStartReservation = nil
        recordingGeneration = generation
        appendTrace(.recordingStarted, plan: current.plan, detail: "recording")
    }

    public func markRecordingFinished(generation: CaptureGeneration) {
        guard recordingGeneration == generation || recordingStartReservation == generation else { return }
        let wasRecording = recordingGeneration == generation
        recordingStartReservation = nil
        recordingGeneration = nil
        if wasRecording {
            appendTrace(.recordingFinished, plan: graph?.plan, detail: "recording")
        }
    }

    public func snapshot() -> CaptureSessionSnapshot {
        CaptureSessionSnapshot(
            phase: phase,
            plan: graph?.plan,
            readiness: readiness,
            recordingGeneration: recordingGeneration,
            latestRequestID: latestRequestID
        )
    }

    public func traceEvents() -> [CaptureSessionTraceEvent] {
        trace
    }

    private func registerRequest() -> UInt64 {
        latestRequestID &+= 1
        return latestRequestID
    }

    private func ensureCurrent(_ requestID: UInt64, generation: CaptureGeneration) throws {
        guard requestID == latestRequestID else {
            throw CaptureSessionCoordinatorError.superseded(generation)
        }
    }

    private func makeLease(
        requestID: UInt64,
        generation: CaptureGeneration
    ) -> CaptureOperationLease {
        CaptureOperationLease(generation: generation, requestID: requestID) {
            try await self.validateLease(requestID: requestID, generation: generation)
        }
    }

    private func validateLease(
        requestID: UInt64,
        generation: CaptureGeneration
    ) throws {
        try ensureCurrent(requestID, generation: generation)
        guard graph?.requestID == requestID,
              graph?.plan.generation == generation else {
            throw CaptureSessionCoordinatorError.superseded(generation)
        }
    }

    private func ensureRecordingAllowsMutation() throws {
        if let generation = recordingGeneration ?? recordingStartReservation {
            throw CaptureSessionCoordinatorError.recordingInProgress(generation)
        }
    }

    private func stopOwnedGraph(
        command: CaptureSessionCommand,
        detail: String
    ) async {
        let owned = graph
        graph = nil
        phase = .idle
        readiness = nil
        guard let owned else { return }
        await owned.stop()
        appendTrace(command, plan: owned.plan, detail: detail)
    }

    private func appendTrace(
        _ command: CaptureSessionCommand,
        plan: CaptureGraphPlan?,
        detail: String
    ) {
        traceSequence &+= 1
        trace.append(CaptureSessionTraceEvent(
            sequence: traceSequence,
            command: command,
            generation: plan?.generation,
            family: plan?.signature.family,
            detail: detail
        ))
        if trace.count > traceLimit {
            trace.removeFirst(trace.count - traceLimit)
        }
    }

    private func acquireOperation() async {
        if !operationLocked {
            operationLocked = true
            return
        }
        await withCheckedContinuation { continuation in
            operationWaiters.append(continuation)
        }
    }

    private func releaseOperation() {
        guard !operationWaiters.isEmpty else {
            operationLocked = false
            return
        }
        operationWaiters.removeFirst().resume()
    }
}
