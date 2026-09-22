import CameraContracts

public enum VideoEncodingQualityPolicy {
    public enum Codec: Equatable, Sendable {
        case h264
        case hevc
        case proRes422
        case av1Experimental
    }

    public struct Plan: Equatable, Sendable {
        public let frameRate: Double
        public let recommendedAverageBitRate: Int
        public let appliedAverageBitRate: Int
        public let wantsHDR: Bool
        public let appliesHEVCMain10Profile: Bool
    }

    public static func plan(
        for codec: Codec,
        width: Int,
        height: Int,
        requestedFrameRate: Double,
        recommendedAverageBitRate: Int,
        hdrEnabled: Bool,
        mode: CameraMode
    ) -> Plan? {
        let bitsPerPixelPerFrame: Double
        switch codec {
        case .h264:
            bitsPerPixelPerFrame = 0.14
        case .hevc, .av1Experimental:
            bitsPerPixelPerFrame = 0.09
        case .proRes422:
            return nil
        }

        guard width > 0, height > 0 else { return nil }
        let (pixels, rasterOverflow) = width.multipliedReportingOverflow(by: height)
        guard !rasterOverflow else { return nil }

        let frameRate = max(24.0, min(240.0, requestedFrameRate))
        let targetBitRateValue = Double(pixels) * bitsPerPixelPerFrame * frameRate
        guard targetBitRateValue.isFinite, targetBitRateValue < Double(Int.max) else { return nil }
        let targetBitRate = Int(targetBitRateValue)
        guard targetBitRate > 0 else { return nil }

        let wantsHDR = hdrEnabled && mode != .portrait
        return Plan(
            frameRate: frameRate,
            recommendedAverageBitRate: recommendedAverageBitRate,
            appliedAverageBitRate: max(recommendedAverageBitRate, targetBitRate),
            wantsHDR: wantsHDR,
            appliesHEVCMain10Profile: codec == .hevc && wantsHDR
        )
    }
}
