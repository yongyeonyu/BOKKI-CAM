import CameraContracts

public struct CreatorPrompt: Codable, Equatable, Sendable {
    public var text: String
    public var isMirrored: Bool
    public var scrollRate: Double
    public init(text: String = "", isMirrored: Bool = false, scrollRate: Double = 1) {
        self.text = text; self.isMirrored = isMirrored; self.scrollRate = min(max(scrollRate, 0.1), 5)
    }
}

public struct CreatorModePolicy: Sendable {
    public init() {}
    public func validated(_ settings: CaptureSettings, capability: CaptureCapability) throws -> CaptureSettings {
        guard capability.supportsCreator else { throw CreatorModeError.unsupported }
        var result = settings
        result.mode = .creator
        return result
    }
}
public enum CreatorModeError: Error, Equatable { case unsupported }
