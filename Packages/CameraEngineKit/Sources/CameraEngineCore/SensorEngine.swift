import CameraContracts

public struct SensorCapabilitySnapshot: Equatable, Sendable {
    public let capability: CaptureCapability
    public let minimumExposureEV: Double
    public let maximumExposureEV: Double
    public let minimumZoomFactor: Double
    public let maximumZoomFactor: Double
    public let supportedFrameRates: [Double]
    public let maximumWidth: Int
    public let maximumHeight: Int

    public init(capability: CaptureCapability, minimumExposureEV: Double = -3, maximumExposureEV: Double = 3, minimumZoomFactor: Double = 1, maximumZoomFactor: Double = 1, supportedFrameRates: [Double] = [24, 30, 60], maximumWidth: Int = 0, maximumHeight: Int = 0) {
        self.capability = capability
        self.minimumExposureEV = min(minimumExposureEV, maximumExposureEV)
        self.maximumExposureEV = max(minimumExposureEV, maximumExposureEV)
        self.minimumZoomFactor = max(1, min(minimumZoomFactor, maximumZoomFactor))
        self.maximumZoomFactor = max(self.minimumZoomFactor, maximumZoomFactor)
        self.supportedFrameRates = supportedFrameRates.filter { $0.isFinite && $0 > 0 }.sorted()
        self.maximumWidth = max(0, maximumWidth)
        self.maximumHeight = max(0, maximumHeight)
    }

    public func clamped(_ settings: CaptureSettings) -> CaptureSettings {
        var result = settings
        result.exposureEV = settings.exposureEV.clamped(to: minimumExposureEV...maximumExposureEV)
        result.zoomFactor = settings.zoomFactor.clamped(to: minimumZoomFactor...maximumZoomFactor)
        if let nearestRate = nearestFrameRate(to: settings.frameRate) { result.frameRate = nearestRate }
        if maximumWidth > 0 { result.width = min(settings.width, maximumWidth) }
        if maximumHeight > 0 { result.height = min(settings.height, maximumHeight) }
        if settings.photoCodec == .raw && !capability.supportsRAW { result.photoCodec = .heif }
        if settings.videoCodec == .proRes422 && !capability.supportsProRes { result.videoCodec = .hevc }
        if settings.hdrEnabled && !capability.supportsHDR { result.hdrEnabled = false }
        if settings.stabilizationEnabled && !capability.supportsVideoStabilization { result.stabilizationEnabled = false }
        if settings.includeAudio && !capability.supportsAudio { result.includeAudio = false }
        return result
    }

    public func nearestFrameRate(to requested: Double) -> Double? {
        guard let first = supportedFrameRates.first else { return nil }
        return supportedFrameRates.min { abs($0 - requested) < abs($1 - requested) } ?? first
    }
}

public enum SensorSelectionError: Error, Equatable {
    case noLens(position: CameraPosition)
    case unknownLens(String)
}

public struct SensorConfigurationPlanner: Sendable {
    public init() {}

    public func selectLens(id: String?, position: CameraPosition, from lenses: [CameraLens]) throws -> CameraLens {
        let candidates = lenses.filter { $0.position == position }
        guard !candidates.isEmpty else { throw SensorSelectionError.noLens(position: position) }
        guard let id else { return candidates.first! }
        guard let lens = candidates.first(where: { $0.id == id }) else { throw SensorSelectionError.unknownLens(id) }
        return lens
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double { min(max(self, range.lowerBound), range.upperBound) }
}
