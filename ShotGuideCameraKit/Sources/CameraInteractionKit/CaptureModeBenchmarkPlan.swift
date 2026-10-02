import CameraContracts

public struct CaptureModeBenchmarkPair: Equatable, Sendable {
    public let source: CameraMode
    public let target: CameraMode
}

// MODBEN1002: identical directed pairs before/after, rotated source order to
// reduce the effect of always measuring one mode first.
public enum CaptureModeBenchmarkPlan {
    public static func directedPairs(
        modes: [CameraMode], repetitions: Int
    ) -> [CaptureModeBenchmarkPair] {
        var seen = Set<CameraMode>()
        let modes = modes.filter { seen.insert($0).inserted }
        guard modes.count > 1, repetitions > 0 else { return [] }
        return (0..<repetitions).flatMap { round in
            modes.indices.flatMap { offset in
                let source = modes[(offset + round) % modes.count]
                return modes.filter { $0 != source }.map {
                    CaptureModeBenchmarkPair(source: source, target: $0)
                }
            }
        }
    }
}
