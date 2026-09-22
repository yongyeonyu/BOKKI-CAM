import Foundation

public struct SensorFrameRateRange: Codable, Equatable, Hashable, Sendable {
    public let minimum: Double
    public let maximum: Double

    public init(minimum: Double, maximum: Double) {
        self.minimum = max(0, minimum)
        self.maximum = max(self.minimum, maximum)
    }

    public func contains(_ frameRate: Double) -> Bool {
        frameRate.isFinite && frameRate >= minimum && frameRate <= maximum
    }
}

/// A value-only description of one sensor format; no AVFoundation state crosses the package boundary.
public struct SensorVideoFormat: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let width: Int
    public let height: Int
    public let minimumFrameRate: Double
    public let maximumFrameRate: Double
    public let supportsHDR: Bool
    public let supportsMultiCam: Bool
    public let bitDepth: Int
    public let supportsStabilization: Bool
    public let frameRateRanges: [SensorFrameRateRange]

    public init(
        id: String,
        width: Int,
        height: Int,
        minimumFrameRate: Double,
        maximumFrameRate: Double,
        supportsHDR: Bool = false,
        supportsMultiCam: Bool = false,
        bitDepth: Int = 8,
        supportsStabilization: Bool = false,
        frameRateRanges: [SensorFrameRateRange] = []
    ) {
        self.id = id
        self.width = max(1, width)
        self.height = max(1, height)
        self.minimumFrameRate = max(0, minimumFrameRate)
        self.maximumFrameRate = max(self.minimumFrameRate, maximumFrameRate)
        self.supportsHDR = supportsHDR
        self.supportsMultiCam = supportsMultiCam
        self.bitDepth = max(8, bitDepth)
        self.supportsStabilization = supportsStabilization
        self.frameRateRanges = frameRateRanges.filter { $0.maximum > 0 }
    }

    private enum CodingKeys: String, CodingKey {
        case id, width, height, minimumFrameRate, maximumFrameRate, supportsHDR
        case supportsMultiCam, bitDepth, supportsStabilization, frameRateRanges
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try values.decode(String.self, forKey: .id),
            width: try values.decode(Int.self, forKey: .width),
            height: try values.decode(Int.self, forKey: .height),
            minimumFrameRate: try values.decode(Double.self, forKey: .minimumFrameRate),
            maximumFrameRate: try values.decode(Double.self, forKey: .maximumFrameRate),
            supportsHDR: try values.decodeIfPresent(Bool.self, forKey: .supportsHDR) ?? false,
            supportsMultiCam: try values.decodeIfPresent(Bool.self, forKey: .supportsMultiCam) ?? false,
            bitDepth: try values.decodeIfPresent(Int.self, forKey: .bitDepth) ?? 8,
            supportsStabilization: try values.decodeIfPresent(Bool.self, forKey: .supportsStabilization) ?? false,
            frameRateRanges: try values.decodeIfPresent([SensorFrameRateRange].self, forKey: .frameRateRanges) ?? []
        )
    }

    public var pixelArea: Int64 { Int64(width) * Int64(height) }

    public func supports(frameRate: Double) -> Bool {
        guard frameRate.isFinite else { return false }
        if !frameRateRanges.isEmpty { return frameRateRanges.contains { $0.contains(frameRate) } }
        return frameRate >= minimumFrameRate && frameRate <= maximumFrameRate
    }

    public func nearestSupportedFrameRate(to requested: Double) -> Double? {
        guard requested.isFinite, maximumFrameRate > 0 else { return nil }
        if frameRateRanges.isEmpty {
            return min(max(requested, minimumFrameRate), maximumFrameRate)
        }
        return frameRateRanges
            .map { min(max(requested, $0.minimum), $0.maximum) }
            .min { abs($0 - requested) < abs($1 - requested) }
    }
}

public enum VideoPerformancePolicy: String, Codable, CaseIterable, Hashable, Sendable {
    case automatic
    case resolutionAndFrameRatePriority
    case qualityPriority
    case manual
}

public enum VideoEncodingQualityFloor: String, Codable, CaseIterable, Hashable, Sendable {
    case high
    case balanced
    case economy

    public var bitrateMultiplier: Double {
        switch self {
        case .high: 1
        case .balanced: 0.82
        case .economy: 0.65
        }
    }
}

public enum DualEncoderTopology: String, Codable, CaseIterable, Hashable, Sendable {
    case automatic
    case hardwareHardware
    case hardwareSoftware
    case softwareHardware
}
