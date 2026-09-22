import MultiCameraModes

public enum MultiCameraSharedSensorFormatScanner {
    public struct Candidate<Format> {
        public let plan: MultiCameraSharedSensorFormatPlan
        public let format: Format

        public init(plan: MultiCameraSharedSensorFormatPlan, format: Format) {
            self.plan = plan
            self.format = format
        }
    }

    public struct Selection<Format> {
        public let candidate: Candidate<Format>
        public let hdrApplied: Bool
    }

    public static func selectFirstWithinBudget<Isolation: Actor, Format>(
        isolatedBy isolation: isolated Isolation,
        candidates: [Candidate<Format>],
        checkpoint: MultiCameraOperationCheckpoint,
        hdrApplied: (Candidate<Format>) -> Bool,
        apply: (Candidate<Format>, Bool) throws -> Void,
        readCosts: () -> (hardwareCost: Float, systemPressureCost: Float),
        didFail: (Candidate<Format>, Error) -> Void,
        didEvaluate: (Candidate<Format>, Bool, Float, Float, Bool) -> Void
    ) async throws -> Selection<Format>? {
        for candidate in candidates {
            let candidateHDR = hdrApplied(candidate)
            do {
                try await checkpoint()
                try apply(candidate, candidateHDR)
                try await checkpoint()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                didFail(candidate, error)
                continue
            }

            let costs = readCosts()
            let accepted = MultiCameraResourceCostPolicy.isWithinBudget(
                hardwareCost: costs.hardwareCost,
                systemPressureCost: costs.systemPressureCost
            )
            didEvaluate(
                candidate,
                candidateHDR,
                costs.hardwareCost,
                costs.systemPressureCost,
                accepted
            )
            guard accepted else { continue }
            return Selection(candidate: candidate, hdrApplied: candidateHDR)
        }
        return nil
    }
}
