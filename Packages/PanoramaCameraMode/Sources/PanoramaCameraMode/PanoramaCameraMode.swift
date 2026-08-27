import CameraContracts

public struct PanoramaProgressPolicy: Sendable {
    public let minimumMovement: Double
    public init(minimumMovement: Double = 0.02) { self.minimumMovement = max(0, minimumMovement) }
    public func finish(_ state: PanoramaCaptureState) -> PanoramaCaptureState {
        let completion: PanoramaCompletion = state.accumulatedTranslation < minimumMovement ? .cancelledNoMovement : .completed
        return PanoramaCaptureState(direction: state.direction, accumulatedTranslation: state.accumulatedTranslation, alignmentConfidence: state.alignmentConfidence, progress: state.progress, speed: state.speed, levelError: state.levelError, completion: completion)
    }
}
