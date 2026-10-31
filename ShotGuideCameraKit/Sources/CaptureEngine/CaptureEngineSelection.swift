/// ARCHHW1031: the rewritten capture engine runs only when the app is launched with
/// `-CaptureEngineV2`. Old and new engines then live in the same binary, so iPhone 11 Pro
/// before/after numbers compare one build with the flag off and on.
public enum CaptureEngineSelection {
    public static let launchArgument = "-CaptureEngineV2"

    public static func usesEngineV2(arguments: [String]) -> Bool {
        arguments.contains(launchArgument)
    }
}

/// ARCHHW1031: the engine reports through this instead of importing the app's diagnostics.
/// ENGV2DIAG01: events are state changes only; per-frame facts are summarised at most once
/// a second (engineering rules §4).
public protocol EngineDiagnostics: Sendable {
    func record(_ event: String, fields: [String: String])
}

public typealias CaptureEngineDiagnostics = EngineDiagnostics

public struct SilentEngineDiagnostics: EngineDiagnostics {
    public init() {}
    public func record(_ event: String, fields: [String: String]) {}
}
