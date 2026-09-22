import Foundation

public enum FocusStackCaptureRuntimeError: Error, Equatable, Sendable {
    case noFrames
}

public enum FocusStackCaptureOutcome<Frame: Sendable, MergeResult: Sendable>: Sendable {
    case nativeSingleFrame(Frame)
    case fallback(frame: Frame, reason: String, focusPositions: [Float])
    case merged(
        nativeFrame: Frame,
        result: MergeResult,
        frames: [Frame],
        focusPositions: [Float]
    )
}

public enum FocusStackCaptureRuntime {
    private static let focusPositionDeduplicationThreshold: Float = 0.002
    private static let focusSettleNanoseconds: UInt64 = 20_000_000

    public static nonisolated(nonsending) func execute<Frame: Sendable, MergeResult: Sendable>(
        plan: FocusStackPlan,
        originalFocusPosition: Float,
        captureNativeSingleFrame: () async throws -> Frame,
        setFocus: (Float) async throws -> Void,
        captureStackFrame: () async throws -> Frame,
        restoreFocus: () async throws -> Void,
        merge: ([Frame]) async throws -> MergeResult?
    ) async throws -> FocusStackCaptureOutcome<Frame, MergeResult> {
        let positions = plan.focusOffsets
            .map { min(max(originalFocusPosition + $0, 0), 1) }
            .reduce(into: [Float]()) { values, value in
                if values.last.map({ abs($0 - value) >= focusPositionDeduplicationThreshold }) ?? true {
                    values.append(value)
                }
            }
        guard positions.count >= 2 else {
            return .nativeSingleFrame(try await captureNativeSingleFrame())
        }

        var frames: [Frame] = []
        var capturedPositions: [Float] = []
        var captureError: Error?
        for position in positions {
            do {
                try Task.checkCancellation()
                try await setFocus(position)
                try await Task.sleep(nanoseconds: focusSettleNanoseconds)
                frames.append(try await captureStackFrame())
                capturedPositions.append(position)
            } catch {
                captureError = error
                break
            }
        }
        try? await restoreFocus()

        guard frames.count >= 2 else {
            guard let frame = frames.first else {
                throw captureError ?? FocusStackCaptureRuntimeError.noFrames
            }
            return .fallback(
                frame: frame,
                reason: captureError?.localizedDescription ?? "insufficient_frames",
                focusPositions: capturedPositions
            )
        }

        let nativeFrame = frames[frames.count / 2]
        guard let result = try await merge(frames) else {
            return .fallback(
                frame: nativeFrame,
                reason: "registration_rejected",
                focusPositions: capturedPositions
            )
        }
        return .merged(
            nativeFrame: nativeFrame,
            result: result,
            frames: frames,
            focusPositions: capturedPositions
        )
    }
}
