@preconcurrency import AVFoundation
import CameraCore
import CameraHardwareKit
import CoreGraphics
import CoreImage
import CoreMedia
import Foundation
import CameraContracts
import CameraMediaProcessing
import MultiCameraRecordingPolicy
import VideoToolbox

// REFACTOR1117: writer video/audio settings and track transforms, moved unchanged out of
// DualCaptureRecordingCoordinator.swift.
extension DualCaptureRecordingCoordinator {
    func videoSettings(
        for format: CMFormatDescription,
        frameRate: Double,
        bitRate: Int,
        prioritizeEncodingSpeed: Bool,
        outputWidth: Int? = nil,
        outputHeight: Int? = nil
    ) -> [String: Any] {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format)
        var compressionProperties: [String: Any] = [
            AVVideoAverageBitRateKey: bitRate,
            AVVideoExpectedSourceFrameRateKey: Int(frameRate.rounded()),
            AVVideoAllowFrameReorderingKey: false,
            kVTCompressionPropertyKey_RealTime as String: true
        ]
        if prioritizeEncodingSpeed {
            compressionProperties[kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality as String] = true
        }
        if hdrEnabled, videoCodec == .hevc {
            compressionProperties[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel
        }
        var settings: [String: Any] = [
            AVVideoCodecKey: videoCodec,
            AVVideoWidthKey: outputWidth ?? Int(dimensions.width),
            AVVideoHeightKey: outputHeight ?? Int(dimensions.height),
            AVVideoCompressionPropertiesKey: compressionProperties
        ]
        settings[AVVideoColorPropertiesKey] = hdrEnabled
            ? [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020
            ]
            : [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        return settings
    }

    static func videoTransform(
        angle: CGFloat,
        format: CMFormatDescription,
        mirror: Bool = false
    ) -> CGAffineTransform {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format)
        return videoTransform(
            angle: angle,
            width: CGFloat(dimensions.width),
            height: CGFloat(dimensions.height),
            mirror: mirror
        )
    }

    static func videoTransform(
        angle: CGFloat,
        width: CGFloat,
        height: CGFloat,
        mirror: Bool = false
    ) -> CGAffineTransform {
        switch (Int(angle.rounded()).quotientAndRemainder(dividingBy: 360).remainder, mirror) {
        case (90, false), (-270, false):
            return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)
        case (90, true), (-270, true):
            return CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case (180, false), (-180, false):
            return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: width, ty: height)
        case (180, true), (-180, true):
            return CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: height)
        case (270, false), (-90, false):
            return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: width)
        case (270, true), (-90, true):
            return CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: height, ty: width)
        case (_, true):
            return CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: width, ty: 0)
        default:
            return .identity
        }
    }

    /// AUDIT1113 (B2): Bluetooth HFP (16/24 kHz mono), 96 kHz interfaces and 3+ channel
    /// microphones made the old fixed settings raise an uncatchable exception in
    /// `AVAssetWriterInput`. `nil` means this file is written without that audio track.
    func resolvedAudioSettings(
        for format: CMFormatDescription,
        codec: AudioWriterSettingsResolver.Codec,
        writer: AVAssetWriter,
        label: String
    ) -> [String: Any]? {
        let source = AudioWriterSettingsResolver.SourceFormat(formatDescription: format)
        guard let resolution = AudioWriterSettingsResolver.resolve(
            source: source, codec: codec, writer: writer
        ) else {
            record("multicam_audio_writer_settings_unavailable", fields: [
                "writer": label,
                "source_sample_rate": source.map { String($0.sampleRate) } ?? "unknown",
                "source_channels": source.map { String($0.channelCount) } ?? "unknown",
                "result": "recording_without_this_audio_track"
            ])
            return nil
        }
        var fields = resolution.diagnosticFields(source: source)
        fields["writer"] = label
        record("multicam_audio_writer_settings_resolved", fields: fields)
        return resolution.settings
    }
}
