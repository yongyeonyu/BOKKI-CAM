import Foundation

/// RESOPT1002: Bound independent exports by current process headroom, not a model-name table.
public struct MediaProcessingResourcePlan: Equatable, Sendable {
    public let maximumConcurrentVideoExports: Int
    public let usesGPU: Bool

    public static func resolve(
        snapshot: ResourceSnapshot,
        inputCount: Int,
        estimatedMemoryPerExport: UInt64,
        isForeground: Bool,
        isRecording: Bool,
        hasGPU: Bool
    ) -> Self {
        let decision = DeviceHealthPolicy().decide(snapshot: snapshot)
        let memoryBudget = snapshot.availableMemoryBytes / 2
        let exportMemory = max(1, estimatedMemoryPerExport)
        let memoryWorkers = min(UInt64(max(1, inputCount)), memoryBudget / exportMemory)
        let hasHeadroom = !isRecording && !snapshot.memoryWarning
            && snapshot.memoryPressure == .normal && !snapshot.lowPowerMode
            && (decision.allocationTier == .maximum || decision.allocationTier == .balanced)
            // LITE1103: composition keeps the GPU at serious; only critical falls back to the CPU renderer.
            // LITE1103: the memory estimate limits parallel exports only; the CPU renderer needs the same buffers.
            && snapshot.thermalState != .critical
            && (snapshot.hardwareCost.map { $0.isFinite && $0 < 0.85 } ?? true)
            && (snapshot.systemPressureCost.map { $0.isFinite && $0 < 0.85 } ?? true)
        let gpu = isForeground && hasGPU && hasHeadroom
        let allowsParallel = gpu && decision.allocationTier == .maximum && snapshot.thermalState == .nominal
        let workers = allowsParallel ? min(max(1, inputCount), decision.maxConcurrentWorkers,
                                decision.maximumConcurrentEncoders, Int(memoryWorkers)) : 1
        return Self(maximumConcurrentVideoExports: max(1, workers), usesGPU: gpu)
    }
}
