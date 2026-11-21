import CameraContracts
import Foundation

/// NATRAW1121: one RAW pixel format the photo output offers, with the two public classifications.
public struct NaturalRAWFormat: Equatable, Sendable {
    public let pixelFormat: UInt32
    public let isBayer: Bool
    public let isAppleProRAW: Bool

    public init(pixelFormat: UInt32, isBayer: Bool, isAppleProRAW: Bool) {
        self.pixelFormat = pixelFormat
        self.isBayer = isBayer
        self.isAppleProRAW = isAppleProRAW
    }
}

/// Why a shot asked for as Natural is taken through the standard pipeline instead.
public enum NaturalPhotoFallback: String, Equatable, Sendable {
    case notRequested
    case notPhotoMode
    case rawCodec
    case livePhoto
    case burst
    /// The current camera (a virtual multi-lens device, or a format without RAW) offers no Bayer RAW.
    case noBayerFormat

    /// Shown once in the status pill when the user asked for Natural and did not get it.
    public var userMessage: String? {
        switch self {
        case .noBayerFormat: "Natural is not available on this lens"
        case .notRequested, .notPhotoMode, .rawCodec, .livePhoto, .burst: nil
        }
    }
}

public struct NaturalPhotoFacts: Equatable, Sendable {
    public let requested: Bool
    public let isPhotoMode: Bool
    public let usesRawCodec: Bool
    public let livePhotoEnabled: Bool
    public let isBurst: Bool
    public let rawFormats: [NaturalRAWFormat]

    public init(
        requested: Bool,
        isPhotoMode: Bool,
        usesRawCodec: Bool,
        livePhotoEnabled: Bool,
        isBurst: Bool,
        rawFormats: [NaturalRAWFormat]
    ) {
        self.requested = requested
        self.isPhotoMode = isPhotoMode
        self.usesRawCodec = usesRawCodec
        self.livePhotoEnabled = livePhotoEnabled
        self.isBurst = isBurst
        self.rawFormats = rawFormats
    }
}

/// NATRAW1121: a Natural photo is one sensor frame (Bayer RAW, never Apple ProRAW) that the app
/// develops itself, so Apple's multi-frame fusion, sharpening and local tone mapping do not run.
public enum NaturalPhotoPlan: Equatable, Sendable {
    case natural(pixelFormat: UInt32)
    case standard(NaturalPhotoFallback)

    /// The capture request of a Natural shot: no multi-frame work, no lens fusion, no face un-warping.
    public static let qualityPrioritization: StillPhotoOutputQualityPrioritization = .speed
    public static let isAutoVirtualDeviceFusionEnabled = false
    public static let isAutoContentAwareDistortionCorrectionEnabled = false

    /// The first format that is Bayer RAW and not Apple ProRAW.
    public static func bayerFormat(in formats: [NaturalRAWFormat]) -> UInt32? {
        formats.first { $0.isBayer && !$0.isAppleProRAW }?.pixelFormat
    }

    /// Whether the session should be built for Natural (no Live Photo, zero shutter lag or deferred
    /// delivery, which can hide Bayer RAW). Burst and the lens are decided per shot.
    public static func wantsNaturalSession(
        requested: Bool,
        isPhotoMode: Bool,
        usesRawCodec: Bool,
        livePhotoEnabled: Bool
    ) -> Bool {
        requested && isPhotoMode && !usesRawCodec && !livePhotoEnabled
    }

    public static func resolve(facts: NaturalPhotoFacts) -> Self {
        guard facts.requested else { return .standard(.notRequested) }
        guard facts.isPhotoMode else { return .standard(.notPhotoMode) }
        guard !facts.usesRawCodec else { return .standard(.rawCodec) }
        guard !facts.livePhotoEnabled else { return .standard(.livePhoto) }
        guard !facts.isBurst else { return .standard(.burst) }
        guard let pixelFormat = bayerFormat(in: facts.rawFormats) else { return .standard(.noBayerFormat) }
        return .natural(pixelFormat: pixelFormat)
    }

    public var pixelFormat: UInt32? {
        if case let .natural(pixelFormat) = self { return pixelFormat }
        return nil
    }

    public var isNatural: Bool { pixelFormat != nil }

    public var fallback: NaturalPhotoFallback? {
        if case let .standard(reason) = self { return reason }
        return nil
    }
}

/// NATRAW1121: how a Natural RAW is developed. Each value is applied to `CIRAWFilter` only when the
/// filter reports that the file supports it.
public struct NaturalRAWDevelopSettings: Equatable, Sendable {
    public static let luminanceNoiseReductionRange: ClosedRange<Float> = 0...0.2

    /// 0: no added sharpening.
    public let sharpnessAmount: Float
    /// A trace of luminance smoothing; more turns texture into a watercolour.
    public let luminanceNoiseReductionAmount: Float
    /// Colour speckle only.
    public let colorNoiseReductionAmount: Float
    /// 0: no local (HDR-style) tone mapping.
    public let localToneMapAmount: Float
    public let isLensCorrectionEnabled: Bool
    /// NATBRIGHT1121: strength of the decoder's contrast curve. At 1 it pushed a bright floor to
    /// white that the sensor had recorded; at 0.5 highlights and mid-tones sit where Apple's
    /// processed photo puts them (iPhone 11 Pro: 0.9 % clipped against 0.7 %, 16 % at 1).
    public let boostAmount: Float

    public init(
        sharpnessAmount: Float = 0,
        luminanceNoiseReductionAmount: Float = 0.05,
        colorNoiseReductionAmount: Float = 0.35,
        localToneMapAmount: Float = 0,
        isLensCorrectionEnabled: Bool = true,
        boostAmount: Float = 0.5
    ) {
        self.sharpnessAmount = Self.unit(sharpnessAmount)
        self.luminanceNoiseReductionAmount = min(
            max(luminanceNoiseReductionAmount.isFinite ? luminanceNoiseReductionAmount : 0,
                Self.luminanceNoiseReductionRange.lowerBound),
            Self.luminanceNoiseReductionRange.upperBound
        )
        self.colorNoiseReductionAmount = Self.unit(colorNoiseReductionAmount)
        self.localToneMapAmount = Self.unit(localToneMapAmount)
        self.isLensCorrectionEnabled = isLensCorrectionEnabled
        self.boostAmount = Self.unit(boostAmount)
    }

    public static let standard = NaturalRAWDevelopSettings()

    private static func unit(_ value: Float) -> Float {
        value.isFinite ? min(max(value, 0), 1) : 0
    }
}

/// NATBRIGHT1121: a single developed sensor frame comes out brighter than Apple's processed photo.
/// The RAW carries a small Apple-rendered thumbnail; the develop exposure is moved until the
/// mid-tone level (log average, so a few blown highlights do not decide it) matches that thumbnail.
public enum NaturalBrightnessMatch {
    /// How far the develop exposure may move, in EV.
    public static let offsetRange: ClosedRange<Float> = -2...1
    /// Keeps black pixels from sending the log average to minus infinity.
    static let floor: Float = 0.002

    /// Log average of linear luminance values; nil when there is nothing usable to measure.
    public static func logAverage(_ luminance: [Float]) -> Float? {
        var sum: Float = 0
        var count = 0
        for value in luminance where value.isFinite {
            sum += Float(log(Double(max(value, 0) + floor)))
            count += 1
        }
        guard count > 0 else { return nil }
        return Float(exp(Double(sum / Float(count))))
    }

    /// EV to add so `developed` reaches `reference`, limited to `offsetRange`; 0 when either is unusable.
    public static func exposureOffset(developed: Float, reference: Float) -> Float {
        guard developed.isFinite, reference.isFinite, developed > 0, reference > 0 else { return 0 }
        return clamped(Float(log2(Double(reference / developed))))
    }

    public static func clamped(_ offset: Float) -> Float {
        offset.isFinite ? min(max(offset, offsetRange.lowerBound), offsetRange.upperBound) : 0
    }
}
