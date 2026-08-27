import CameraContracts

public enum CinematicModeError: Error, Equatable { case unsupported }

public struct CinematicFocusPolicy: Sendable {
    public init() {}
    public func validated(_ command: CinematicFocusCommand, latestSubjectIDs: Set<Int>) -> CinematicFocusCommand {
        guard let id = command.subjectID, latestSubjectIDs.contains(id) else {
            return CinematicFocusCommand(subjectID: nil, normalizedX: command.normalizedX, normalizedY: command.normalizedY, strength: .weak)
        }
        return command
    }
    public func settings(_ settings: CaptureSettings, capability: CaptureCapability) throws -> CaptureSettings {
        guard capability.supportsCinematic else { throw CinematicModeError.unsupported }
        var result = settings
        result.mode = .cinematic
        result.position = .back
        return result
    }
}
