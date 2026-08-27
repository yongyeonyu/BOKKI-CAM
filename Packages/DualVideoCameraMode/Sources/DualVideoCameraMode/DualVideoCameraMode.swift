import CameraContracts

public enum DualEncoderAssignment: String, Codable, Sendable { case hardware; case software }

public struct DualVideoStreamRequest: Codable, Equatable, Sendable {
    public let id: String
    public let width: Int
    public let height: Int
    public let frameRate: Double
    public let aspectRatio: AspectRatio
    public init(id: String, width: Int, height: Int, frameRate: Double, aspectRatio: AspectRatio) {
        self.id = id; self.width = width; self.height = height; self.frameRate = frameRate; self.aspectRatio = aspectRatio
    }
}

public struct DualVideoRecordingPlan: Codable, Equatable, Sendable {
    public let commonStart: CaptureClock
    public let primary: DualVideoStreamRequest
    public let secondary: DualVideoStreamRequest
    public let encoders: [String: DualEncoderAssignment]
    public let audioStems: [AudioStemDescriptor]
    public init(commonStart: CaptureClock, primary: DualVideoStreamRequest, secondary: DualVideoStreamRequest, encoders: [String: DualEncoderAssignment], audioStems: [AudioStemDescriptor]) {
        self.commonStart = commonStart; self.primary = primary; self.secondary = secondary; self.encoders = encoders; self.audioStems = audioStems
    }
}

public enum DualVideoPlanError: Error, Equatable { case duplicateStream; case missingAudioStem }

public struct DualVideoRecordingPlanner: Sendable {
    public init() {}
    public func plan(primary: DualVideoStreamRequest, secondary: DualVideoStreamRequest, commonStart: CaptureClock, audioStems: [AudioStemDescriptor], softwareFallbackEnabled: Bool) throws -> DualVideoRecordingPlan {
        guard primary.id != secondary.id else { throw DualVideoPlanError.duplicateStream }
        guard audioStems.contains(where: { $0.role == .frontCamera }), audioStems.contains(where: { $0.role == .backCamera }) else { throw DualVideoPlanError.missingAudioStem }
        let encoders: [String: DualEncoderAssignment] = [primary.id: .hardware, secondary.id: softwareFallbackEnabled ? .software : .hardware]
        return DualVideoRecordingPlan(commonStart: commonStart, primary: primary, secondary: secondary, encoders: encoders, audioStems: audioStems)
    }
    public func maximumStartDriftNanoseconds(_ timings: [StreamTiming], commonStart: CaptureClock) -> Int64 {
        timings.map { abs(commonStart.offset(to: $0.firstPresentationTimestamp)) }.max() ?? 0
    }
}
