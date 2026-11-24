import CameraContracts

public enum CameraVideoColorProfilePolicy {
    public static func resolve(
        gamut: CameraColorGamut,
        transferFunction: CameraTransferFunction,
        range: CameraColorRange
    ) -> CameraImageColorContract {
        let isLinearHDR = transferFunction == .linear && gamut == .rec2020
        let isHDR = transferFunction == .hlg || transferFunction == .pq || isLinearHDR
        let descriptor = CameraColorDescriptor(
            gamut: gamut,
            transferFunction: transferFunction,
            range: range,
            bitDepth: isLinearHDR ? .sixteenFloat : (isHDR ? .ten : .eight),
            dynamicRange: isHDR ? .hdr : .sdr
        )
        return CameraImageColorContract(
            input: descriptor,
            working: descriptor,
            output: descriptor
        )
    }
}

/// LOGFILM1122: how a video source is encoded, as far as a look and the file's colour tags care.
public enum CameraVideoSourceEncoding: String, CaseIterable, Codable, Sendable {
    case sdr, hlg, pq
    /// Apple Log: Rec. 2020 primaries, the Apple Log curve. The system writes its own tags for it.
    case appleLog

    public var isLog: Bool { self == .appleLog }
}

/// LOGFILM1122: where a look goes on a take.
public enum CameraVideoLookRecordingMode: String, CaseIterable, Codable, Sendable {
    /// The file is the camera's own picture; the look is on the viewfinder only (monitoring).
    case originalWithMonitoring
    /// The look is in the file, and the viewfinder shows that file's picture.
    case bakedLook
}

/// The three colour tags of a video file, by their QuickTime names (the values of AVFoundation's
/// `AVVideoColorPrimaries_…`, `AVVideoTransferFunction_…` and `AVVideoYCbCrMatrix_…` constants).
public struct CameraVideoFileColorTags: Equatable, Codable, Sendable {
    public let colorPrimaries: String
    public let transferFunction: String
    public let yCbCrMatrix: String

    public init(colorPrimaries: String, transferFunction: String, yCbCrMatrix: String) {
        self.colorPrimaries = colorPrimaries
        self.transferFunction = transferFunction
        self.yCbCrMatrix = yCbCrMatrix
    }

    public static let rec709 = CameraVideoFileColorTags(
        colorPrimaries: "ITU_R_709_2", transferFunction: "ITU_R_709_2", yCbCrMatrix: "ITU_R_709_2")
    public static let displayP3 = CameraVideoFileColorTags(
        colorPrimaries: "P3_D65", transferFunction: "ITU_R_709_2", yCbCrMatrix: "ITU_R_709_2")
    public static let hlg2020 = CameraVideoFileColorTags(
        colorPrimaries: "ITU_R_2020", transferFunction: "ITU_R_2100_HLG", yCbCrMatrix: "ITU_R_2020")
    public static let pq2020 = CameraVideoFileColorTags(
        colorPrimaries: "ITU_R_2020", transferFunction: "SMPTE_ST_2084_PQ", yCbCrMatrix: "ITU_R_2020")

    /// The tags that say what `descriptor` is; nil for a picture a video file cannot be tagged as
    /// (linear light, the sRGB curve).
    public static func tags(for descriptor: CameraColorDescriptor) -> CameraVideoFileColorTags? {
        switch (descriptor.gamut, descriptor.transferFunction) {
        case (.rec709, .rec709): .rec709
        case (.displayP3, .rec709): .displayP3
        case (.rec2020, .hlg): .hlg2020
        case (.rec2020, .pq): .pq2020
        case (.displayP3, .hlg):
            CameraVideoFileColorTags(colorPrimaries: "P3_D65", transferFunction: "ITU_R_2100_HLG", yCbCrMatrix: "ITU_R_709_2")
        case (.rec2020, .rec709):
            CameraVideoFileColorTags(colorPrimaries: "ITU_R_2020", transferFunction: "ITU_R_709_2", yCbCrMatrix: "ITU_R_2020")
        default: nil
        }
    }
}

/// LOGFILM1122: what one take records and shows.
public struct CameraVideoLookRecordingPlan: Equatable, Sendable {
    public enum FileTagging: Equatable, Sendable {
        /// The file keeps whatever the camera tagged its frames with; the writer is given no dictionary.
        case keepsSource
        /// The file is written with exactly these three tags.
        case writes(CameraVideoFileColorTags)
    }

    public let mode: CameraVideoLookRecordingMode
    public let lookInFile: Bool
    public let lookOnViewfinder: Bool
    public let fileTagging: FileTagging
    /// The picture in the file, when it is one the colour contract can name (not Apple Log).
    public let fileColor: CameraColorDescriptor?
    /// The picture the viewfinder draws.
    public let viewfinderColor: CameraColorDescriptor?

    /// True when the viewfinder shows the file's own picture, so what is seen is what is saved.
    public var viewfinderMatchesFile: Bool { lookInFile == lookOnViewfinder && fileColor == viewfinderColor }
}

extension CameraVideoColorProfilePolicy {
    /// LOGP3U1124 (user decision): a look baked into Apple Log footage is written in Display P3.
    public static let logBakedGamut: CameraColorGamut = .displayP3

    /// LOGFILM1122: the plan for a take. `hasLook` is false for no LUT. `bakedGamut` is where a look
    /// baked into Apple Log footage is written (`.rec709` or `.displayP3`; anything else is Rec. 709).
    ///
    /// - Original with monitoring: the file is never touched and keeps the source's tags; the look is
    ///   drawn on the viewfinder only.
    /// - Baked look on Apple Log: the frames leave the Log curve, so the file is 10-bit SDR with a
    ///   complete set of tags for `bakedGamut`. A file that kept the Log tags would be read as Log
    ///   again and shown twice-converted.
    /// - Baked look on SDR, HLG or PQ: the look is graded in the source's own encoding, so the tags stay.
    public static func recordingPlan(
        source: CameraVideoSourceEncoding,
        sourceGamut: CameraColorGamut,
        range: CameraColorRange = .video,
        hasLook: Bool,
        mode: CameraVideoLookRecordingMode,
        bakedGamut: CameraColorGamut = logBakedGamut
    ) -> CameraVideoLookRecordingPlan {
        let sourceColor: CameraColorDescriptor? = switch source {
        case .sdr: resolve(gamut: sourceGamut, transferFunction: .rec709, range: range).output
        case .hlg: resolve(gamut: sourceGamut, transferFunction: .hlg, range: range).output
        case .pq: resolve(gamut: sourceGamut, transferFunction: .pq, range: range).output
        case .appleLog: nil
        }
        let developedGamut: CameraColorGamut = bakedGamut == .displayP3 ? .displayP3 : .rec709
        let developed = CameraColorDescriptor(
            gamut: developedGamut, transferFunction: .rec709, range: range, bitDepth: .ten, dynamicRange: .sdr)

        guard hasLook else {
            return CameraVideoLookRecordingPlan(
                mode: mode, lookInFile: false, lookOnViewfinder: false, fileTagging: .keepsSource,
                fileColor: sourceColor, viewfinderColor: sourceColor)
        }
        switch mode {
        case .originalWithMonitoring:
            return CameraVideoLookRecordingPlan(
                mode: mode, lookInFile: false, lookOnViewfinder: true, fileTagging: .keepsSource,
                fileColor: sourceColor, viewfinderColor: source.isLog ? developed : sourceColor)
        case .bakedLook:
            guard source.isLog, let tags = CameraVideoFileColorTags.tags(for: developed) else {
                return CameraVideoLookRecordingPlan(
                    mode: mode, lookInFile: true, lookOnViewfinder: true, fileTagging: .keepsSource,
                    fileColor: sourceColor, viewfinderColor: sourceColor)
            }
            return CameraVideoLookRecordingPlan(
                mode: mode, lookInFile: true, lookOnViewfinder: true, fileTagging: .writes(tags),
                fileColor: developed, viewfinderColor: developed)
        }
    }
}
