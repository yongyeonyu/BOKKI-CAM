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
public protocol CaptureEngineDiagnostics: Sendable {
    func record(_ event: String, fields: [String: String])
}
