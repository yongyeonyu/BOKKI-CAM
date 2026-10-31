#if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
import Foundation

/// ARCHHW1031 / ENGV2HOOK01: failure injection for device probes and host tests. The type
/// exists only in Debug and acceptance builds, so Release carries no test branch.
public final class EngineTestHooks: @unchecked Sendable {
    public static let shared = EngineTestHooks()

    private let lock = NSLock()
    private var pendingCommitFailures = 0
    private var forcedPressure: EngineCameraPressure?

    public init() {}

    /// The next `count` graph commits fail as if `commitConfiguration` left the session
    /// without the requested outputs.
    public func failNextGraphCommits(_ count: Int) {
        lock.withLock { pendingCommitFailures = max(0, count) }
    }

    /// Replaces the device's reported camera pressure until set back to nil.
    public func forceCameraPressure(_ level: EngineCameraPressure?) {
        lock.withLock { forcedPressure = level }
    }

    func consumeGraphCommitFailure() -> Bool {
        lock.withLock {
            guard pendingCommitFailures > 0 else { return false }
            pendingCommitFailures -= 1
            return true
        }
    }

    func cameraPressure(overriding reported: EngineCameraPressure) -> EngineCameraPressure {
        lock.withLock { forcedPressure ?? reported }
    }

    /// Reads `-CaptureEngineV2FailCommit <n>` and `-CaptureEngineV2Pressure <level>`.
    public func configure(arguments: [String]) {
        if let index = arguments.firstIndex(of: "-CaptureEngineV2FailCommit"),
           arguments.indices.contains(index + 1), let count = Int(arguments[index + 1]) {
            failNextGraphCommits(count)
        }
        if let index = arguments.firstIndex(of: "-CaptureEngineV2Pressure"),
           arguments.indices.contains(index + 1) {
            let name = arguments[index + 1]
            forceCameraPressure(EngineCameraPressure.allCases.first { "\($0)" == name })
        }
    }
}
#endif
