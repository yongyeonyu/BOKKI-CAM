import AVFoundation
import CameraCore
import CameraContracts
import CameraHardwareKit
import CameraInteractionKit
import CameraMediaProcessing
import CameraModesKit
import CameraUI
import CoreGraphics
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import Foundation
import StillModes
import VideoModes
import ImageIO

struct CapturePhotoResolution: RawRepresentable, Codable, Hashable, Sendable {
    let width: Int
    let height: Int

    init(width: Int, height: Int) {
        precondition(width > 0 && height > 0)
        self.width = width
        self.height = height
    }

    init?(rawValue: String) {
        switch rawValue {
        case "automatic":
            self = .megapixels48
        case "megapixels12":
            self = .megapixels12
        case "megapixels24":
            self = .megapixels24
        case "megapixels48":
            self = .megapixels48
        default:
            let parts = rawValue.lowercased().split(separator: "x", omittingEmptySubsequences: false)
            guard parts.count == 2,
                  let width = Int(parts[0]),
                  let height = Int(parts[1]),
                  width > 0,
                  height > 0 else { return nil }
            self.init(width: width, height: height)
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        guard let resolution = Self(rawValue: rawValue) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported photo resolution: \(rawValue)"
            )
        }
        self = resolution
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    static let megapixels12 = CapturePhotoResolution(width: 4_032, height: 3_024)
    static let megapixels24 = CapturePhotoResolution(width: 5_712, height: 4_284)
    static let megapixels48 = CapturePhotoResolution(width: 8_064, height: 6_048)

    var rawValue: String { "\(width)x\(height)" }
    var pixelCount: Int { width * height }
    /// True for rasters at or above 1920x1080. Modes that drop sub-1080 options
    /// use this (1080p stays; smaller drops out).
    var atLeastHD1080: Bool { max(width, height) >= 1_920 && min(width, height) >= 1_080 }
    var dimensions: CMVideoDimensions {
        CMVideoDimensions(width: Int32(width), height: Int32(height))
    }

    func displayLabel(portrait: Bool) -> String {
        let displayWidth = portrait ? min(width, height) : max(width, height)
        let displayHeight = portrait ? max(width, height) : min(width, height)
        let divisor = Self.greatestCommonDivisor(displayWidth, displayHeight)
        return "\(displayWidth) × \(displayHeight) · \(displayWidth / divisor):\(displayHeight / divisor)"
    }

    static func sortedUnique<S: Sequence>(_ resolutions: S) -> [CapturePhotoResolution]
    where S.Element == CapturePhotoResolution {
        Set(resolutions).sorted {
            if $0.pixelCount != $1.pixelCount { return $0.pixelCount < $1.pixelCount }
            if $0.width != $1.width { return $0.width < $1.width }
            return $0.height < $1.height
        }
    }

    private static func greatestCommonDivisor(_ lhs: Int, _ rhs: Int) -> Int {
        var a = abs(lhs)
        var b = abs(rhs)
        while b != 0 {
            (a, b) = (b, a % b)
        }
        return max(a, 1)
    }
}

enum CaptureVideoCodec: String, Codable, CaseIterable, Hashable, Sendable {
    case h264
    case hevc
    case proRes422
    case av1Experimental

    var avCodec: AVVideoCodecType {
        switch self {
        case .h264: return .h264
        case .hevc: return .hevc
        case .proRes422: return .proRes422
        case .av1Experimental: return .hevc
        }
    }
}

enum CameraAspectRatio: String, Codable, CaseIterable, Identifiable, Sendable {
    case fourByThree = "4:3"
    case sixteenByNine = "16:9"
    case oneByOne = "1:1"
    case nineBySixteen = "9:16"

    var id: String { rawValue }
}

struct CaptureVideoResolution: RawRepresentable, Codable, Hashable, Sendable {
    let width: Int
    let height: Int

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    init?(rawValue: String) {
        switch rawValue {
        case "automatic": self = .automatic
        case "hd720": self = .hd720
        case "hd1080": self = .hd1080
        case "uhd4K": self = .uhd4K
        default:
            let parts = rawValue.lowercased().split(separator: "x", omittingEmptySubsequences: false)
            guard parts.count == 2,
                  let width = Int(parts[0]),
                  let height = Int(parts[1]),
                  width > 0,
                  height > 0 else { return nil }
            self.init(width: width, height: height)
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        guard let resolution = Self(rawValue: rawValue) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported video resolution: \(rawValue)"
            )
        }
        self = resolution
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    static let automatic = CaptureVideoResolution(width: 0, height: 0)
    static let hd720 = CaptureVideoResolution(width: 1_280, height: 720)
    static let hd1080 = CaptureVideoResolution(width: 1_920, height: 1_080)
    static let uhd4K = CaptureVideoResolution(width: 3_840, height: 2_160)

    var rawValue: String {
        isAutomatic ? "automatic" : "\(width)x\(height)"
    }

    var isAutomatic: Bool {
        width == 0 || height == 0
    }

    var pixelCount: Int {
        width * height
    }

    /// Sub-HD rasters are never offered as a selectable video option.
    ///
    /// A raster counts as below HD when it is narrower *and* shorter than
    /// 1280x720 on the corresponding edge, so 1280x720 itself stays available
    /// while 960x540, 1024x768 and 640x480 drop out. Orientation does not
    /// matter: the comparison uses the long and short edge.
    var meetsMinimumVideoResolution: Bool {
        guard !isAutomatic else { return true }
        return max(width, height) >= 1_280 && min(width, height) >= 720
    }

    /// True for rasters at or above 1920x1080. Multi-camera, multi-photo and
    /// single video modes do not offer anything BELOW 1920x1080 (1080p itself
    /// stays available; 720p and smaller drop out).
    var atLeastHD1080: Bool {
        guard !isAutomatic else { return true }
        return max(width, height) >= 1_920 && min(width, height) >= 1_080
    }

    /// 720p-inclusive gate for the video resolution picker (4K·1080p·720p).
    var atLeastHD720: Bool {
        guard !isAutomatic else { return true }
        return max(width, height) >= 1_280 && min(width, height) >= 720
    }

    var dimensions: CMVideoDimensions? {
        guard !isAutomatic else { return nil }
        return CMVideoDimensions(width: Int32(width), height: Int32(height))
    }

    var sessionPreset: AVCaptureSession.Preset {
        switch (width, height) {
        case (1_280, 720): return .hd1280x720
        case (1_920, 1_080): return .hd1920x1080
        case (3_840, 2_160): return .hd4K3840x2160
        default: return isAutomatic ? .high : .inputPriority
        }
    }

    func maximumAspectCrop(
        portrait: Bool,
        deviceOrientation: CameraPhysicalOrientation
    ) -> CaptureVideoResolution {
        guard !isAutomatic else { return self }
        let deviceIsPortrait = deviceOrientation == .portrait
            || deviceOrientation == .portraitUpsideDown
        let canvasWidth = deviceIsPortrait ? min(width, height) : max(width, height)
        let canvasHeight = deviceIsPortrait ? max(width, height) : min(width, height)
        let targetRatio = portrait ? 9.0 / 16.0 : 16.0 / 9.0
        let canvasRatio = Double(canvasWidth) / Double(max(canvasHeight, 1))
        let even: (Double, Int) -> Int = { value, maximum in
            min(maximum, max(2, Int((value / 2).rounded()) * 2))
        }
        if canvasRatio > targetRatio {
            return CaptureVideoResolution(
                width: even(Double(canvasHeight) * targetRatio, canvasWidth),
                height: canvasHeight
            )
        }
        return CaptureVideoResolution(
            width: canvasWidth,
            height: even(Double(canvasWidth) / targetRatio, canvasHeight)
        )
    }

    func displayLabel(portrait: Bool) -> String {
        guard !isAutomatic else { return cameraUIString("camera.value.automatic") }
        let displayWidth = portrait ? min(width, height) : max(width, height)
        let displayHeight = portrait ? max(width, height) : min(width, height)
        let divisor = Self.greatestCommonDivisor(displayWidth, displayHeight)
        return "\(displayWidth) × \(displayHeight) · \(displayWidth / divisor):\(displayHeight / divisor)"
    }

    static func sortedUnique<S: Sequence>(_ resolutions: S) -> [CaptureVideoResolution]
    where S.Element == CaptureVideoResolution {
        Set(resolutions.filter { !$0.isAutomatic }).sorted {
            if $0.pixelCount != $1.pixelCount { return $0.pixelCount < $1.pixelCount }
            if $0.width != $1.width { return $0.width < $1.width }
            return $0.height < $1.height
        }
    }

    private static func greatestCommonDivisor(_ lhs: Int, _ rhs: Int) -> Int {
        var a = abs(lhs)
        var b = abs(rhs)
        while b != 0 {
            (a, b) = (b, a % b)
        }
        return max(a, 1)
    }
}

extension CapturePhotoResolution {
    /// MORE1026A: true when the sensor menu should fold this raster behind
    /// "More…" instead of listing it on the resolution page.
    ///
    /// Two independent reasons are combined here so the menu has a single call
    /// site: the raster is too small to be a real choice (1280x720 and below), or
    /// `PhotoResolutionMenuPolicy` marks it secondary for this mode and position.
    /// The second list is what demotes 24MP on the back sensor even though it is
    /// the largest raster the sensor advertises.
    ///
    /// Modes outside photo and portrait keep the size rule only.
    func belongsBehindMoreResolutionPage(
        mode: CameraMode,
        position: CameraLensPosition
    ) -> Bool {
        if max(width, height) <= 1_280, min(width, height) <= 720 { return true }
        guard mode == .photo || mode == .portrait else { return false }
        return PhotoResolutionMenuPolicy.isMore(
            width: width,
            height: height,
            mode: mode == .portrait ? .portrait : .photo,
            position: position == .front ? .front : .back
        )
    }
}
