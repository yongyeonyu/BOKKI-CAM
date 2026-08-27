import CameraContracts
public struct TimeLapseCadence: Equatable, Sendable {
    public let captureInterval: Double
    public let playbackFrameRate: Double
    public init(elapsedSeconds: Double, playbackFrameRate: Double = 30) {
        self.playbackFrameRate = max(1, playbackFrameRate)
        switch elapsedSeconds {
        case ..<600: captureInterval = 0.5
        case ..<1_200: captureInterval = 1
        case ..<3_600: captureInterval = 2
        default: captureInterval = 4
        }
    }
}
