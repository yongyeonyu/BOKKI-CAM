/// ARCHHW1031 phase 2 (step 1): pure decision of what a single-camera session must change
/// between two requests. The app adapter applies the result; this file has no AVFoundation.
///
/// Engineering rule (`docs/engineering-rules.md` §4): only the necessary change is made.
/// Same graph → nothing. Same lens with different outputs or format → warm reconfigure
/// inside one configuration block. Different lens → rebuild the input without stopping.
/// Horizon Lock transitions → stop first, because the current app does (`requiresStoppedRunning`).
public enum EngineOutput: String, CaseIterable, Hashable, Sendable {
    case preview
    case movieFile
    case photo
    case videoData
    case depthData
    case audioData
}

public struct SingleCameraGraphRequest: Equatable, Sendable {
    public let lensID: String
    /// Identity of the active format and frame rate, e.g. "4032x3024@30".
    public let formatKey: String
    public let outputs: Set<EngineOutput>
    /// True for graph families that must stop the running session to change (Horizon Lock).
    public let requiresStoppedRunning: Bool

    public init(lensID: String, formatKey: String, outputs: Set<EngineOutput>, requiresStoppedRunning: Bool) {
        self.lensID = lensID
        self.formatKey = formatKey
        self.outputs = outputs
        self.requiresStoppedRunning = requiresStoppedRunning
    }
}

public enum SingleCameraGraphChange: Equatable, Sendable {
    /// Nothing to apply; the running session keeps its graph.
    case unchanged
    /// Apply inside one `beginConfiguration`/`commitConfiguration` pair.
    case reconfigure(add: Set<EngineOutput>, remove: Set<EngineOutput>, formatChanged: Bool)
    /// Replace the input (lens change). `stopsRunning` is true only for graph families that
    /// require it.
    case rebuildInput(stopsRunning: Bool)
    /// First start: there is no current graph.
    case start
}

public enum SingleCameraGraphPlanner {
    public static func change(
        from current: SingleCameraGraphRequest?,
        to next: SingleCameraGraphRequest
    ) -> SingleCameraGraphChange {
        guard let current else { return .start }
        if current.lensID != next.lensID {
            let switchesFamily = current.requiresStoppedRunning != next.requiresStoppedRunning
            return .rebuildInput(stopsRunning: switchesFamily || next.requiresStoppedRunning)
        }
        if current.requiresStoppedRunning != next.requiresStoppedRunning {
            return .rebuildInput(stopsRunning: true)
        }
        let add = next.outputs.subtracting(current.outputs)
        let remove = current.outputs.subtracting(next.outputs)
        let formatChanged = current.formatKey != next.formatKey
        if add.isEmpty, remove.isEmpty, !formatChanged { return .unchanged }
        return .reconfigure(add: add, remove: remove, formatChanged: formatChanged)
    }
}
