import CameraContracts
import Foundation

public enum CameraEngineTransitionError: Error, Equatable, Sendable {
    case invalidTransition(from: CameraEngineLifecycle, to: CameraEngineLifecycle)
    case staleGeneration(expected: UInt64, actual: UInt64)
}

public actor CameraEngineStateMachine {
    public struct Snapshot: Equatable, Sendable {
        public let lifecycle: CameraEngineLifecycle
        public let generation: UInt64
        public let mode: CameraMode?
    }

    private var lifecycle: CameraEngineLifecycle = .idle
    private var generation: UInt64 = 0
    private var mode: CameraMode?

    public init() {}

    public func snapshot() -> Snapshot {
        Snapshot(lifecycle: lifecycle, generation: generation, mode: mode)
    }

    @discardableResult
    public func beginPreparation(for mode: CameraMode) throws -> UInt64 {
        guard lifecycle == .idle || lifecycle == .ready || lifecycle == .failed else {
            throw CameraEngineTransitionError.invalidTransition(from: lifecycle, to: .preparing)
        }
        generation &+= 1
        self.mode = mode
        lifecycle = .preparing
        return generation
    }

    public func markReady(generation expected: UInt64) throws {
        try validate(expected)
        guard lifecycle == .preparing || lifecycle == .interrupted else {
            throw CameraEngineTransitionError.invalidTransition(from: lifecycle, to: .ready)
        }
        lifecycle = .ready
    }

    public func beginCapture(generation expected: UInt64) throws {
        try validate(expected)
        guard lifecycle == .ready else {
            throw CameraEngineTransitionError.invalidTransition(from: lifecycle, to: .capturing)
        }
        lifecycle = .capturing
    }

    public func finishCapture(generation expected: UInt64) throws {
        try validate(expected)
        guard lifecycle == .capturing else {
            throw CameraEngineTransitionError.invalidTransition(from: lifecycle, to: .ready)
        }
        lifecycle = .ready
    }

    public func interrupt(generation expected: UInt64) throws {
        try validate(expected)
        guard lifecycle == .ready || lifecycle == .capturing || lifecycle == .preparing else {
            throw CameraEngineTransitionError.invalidTransition(from: lifecycle, to: .interrupted)
        }
        lifecycle = .interrupted
    }

    public func fail(generation expected: UInt64) throws {
        try validate(expected)
        lifecycle = .failed
    }

    public func reset() {
        generation &+= 1
        lifecycle = .idle
        mode = nil
    }

    private func validate(_ expected: UInt64) throws {
        guard expected == generation else {
            throw CameraEngineTransitionError.staleGeneration(
                expected: expected,
                actual: generation
            )
        }
    }
}
