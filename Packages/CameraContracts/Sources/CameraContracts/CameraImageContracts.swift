import Foundation

public enum CameraColorGamut: String, Codable, CaseIterable, Sendable {
    case sRGB
    case displayP3
    case rec709
    case rec2020
}

public enum CameraTransferFunction: String, Codable, CaseIterable, Sendable {
    case sRGB
    case linear
    case rec709
    case hlg
    case pq
}

public enum CameraColorRange: String, Codable, CaseIterable, Sendable {
    case full
    case video
}

public enum CameraComponentBitDepth: Int, Codable, CaseIterable, Sendable {
    case eight = 8
    case ten = 10
    case sixteenFloat = 16
}

public enum CameraDynamicRange: String, Codable, CaseIterable, Sendable {
    case sdr
    case hdr
}

public struct CameraColorDescriptor: Codable, Equatable, Sendable {
    public let gamut: CameraColorGamut
    public let transferFunction: CameraTransferFunction
    public let range: CameraColorRange
    public let bitDepth: CameraComponentBitDepth
    public let dynamicRange: CameraDynamicRange

    public init(
        gamut: CameraColorGamut,
        transferFunction: CameraTransferFunction,
        range: CameraColorRange,
        bitDepth: CameraComponentBitDepth,
        dynamicRange: CameraDynamicRange
    ) {
        self.gamut = gamut
        self.transferFunction = transferFunction
        self.range = range
        self.bitDepth = bitDepth
        self.dynamicRange = dynamicRange
    }

    public var supportsRequestedDynamicRange: Bool {
        dynamicRange == .sdr || bitDepth != .eight
    }

    public static let sRGBSDR8Full = CameraColorDescriptor(
        gamut: .sRGB,
        transferFunction: .sRGB,
        range: .full,
        bitDepth: .eight,
        dynamicRange: .sdr
    )

    public static let displayP3SDR8Full = CameraColorDescriptor(
        gamut: .displayP3,
        transferFunction: .sRGB,
        range: .full,
        bitDepth: .eight,
        dynamicRange: .sdr
    )

    public static let rec709SDR8Video = CameraColorDescriptor(
        gamut: .rec709,
        transferFunction: .rec709,
        range: .video,
        bitDepth: .eight,
        dynamicRange: .sdr
    )

    public static let rec2020HDR10Video = CameraColorDescriptor(
        gamut: .rec2020,
        transferFunction: .pq,
        range: .video,
        bitDepth: .ten,
        dynamicRange: .hdr
    )

    public static let rec2020HLG10Video = CameraColorDescriptor(
        gamut: .rec2020,
        transferFunction: .hlg,
        range: .video,
        bitDepth: .ten,
        dynamicRange: .hdr
    )

    public static let displayP3HDR10Video = CameraColorDescriptor(
        gamut: .displayP3,
        transferFunction: .pq,
        range: .video,
        bitDepth: .ten,
        dynamicRange: .hdr
    )

    public static let displayP3HLG10Video = CameraColorDescriptor(
        gamut: .displayP3,
        transferFunction: .hlg,
        range: .video,
        bitDepth: .ten,
        dynamicRange: .hdr
    )
}

public struct CameraImageColorContract: Codable, Equatable, Sendable {
    public let input: CameraColorDescriptor
    public let working: CameraColorDescriptor
    public let output: CameraColorDescriptor

    public init(
        input: CameraColorDescriptor,
        working: CameraColorDescriptor,
        output: CameraColorDescriptor
    ) {
        self.input = input
        self.working = working
        self.output = output
    }

    public static let displayP3SDR = CameraImageColorContract(
        input: .displayP3SDR8Full,
        working: .displayP3SDR8Full,
        output: .displayP3SDR8Full
    )
}

public struct CameraLUTSelection: Codable, Equatable, Sendable {
    public let identifier: String?
    public let intensity: Double
    public let generation: UInt64

    public init(identifier: String?, intensity: Double, generation: UInt64 = 0) {
        self.identifier = identifier
        self.intensity = min(max(intensity, 0), 1)
        self.generation = generation
    }

    public var isIdentity: Bool {
        identifier == nil || identifier == "identity" || intensity == 0
    }
}
