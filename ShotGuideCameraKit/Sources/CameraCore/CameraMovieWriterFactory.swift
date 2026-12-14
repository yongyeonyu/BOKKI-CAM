@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation

/// W4 (LITE1103): shared movie writer errors so every recording path reports
/// rejected settings, input attachment failures, and startup errors consistently.
public enum CameraMovieWriterError: Error, LocalizedError, Sendable {
    case unsupportedSettings(mediaType: String, detail: String)
    case cannotAddInput(mediaType: String)
    case startFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .unsupportedSettings(mediaType, detail):
            return "The \(mediaType) writer settings are not supported: \(detail)"
        case let .cannotAddInput(mediaType):
            return "The \(mediaType) writer input could not be added."
        case let .startFailed(detail):
            return "The movie writer could not be started: \(detail)"
        }
    }
}

/// W4 (LITE1103): canonical factory for `AVAssetWriter` + validated `AVAssetWriterInput`.
/// Enforces rule 4B (`canApply(outputSettings:forMediaType:)` + ObjC exception guard)
/// in one place instead of duplicating validation across 12 writer call sites.
public enum CameraMovieWriterFactory {
    public static func makeWriter(
        outputURL: URL,
        fileType: AVFileType = .mov,
        metadata: [AVMetadataItem] = [],
        fragmentInterval: CMTime? = nil,
        removesExistingFile: Bool = true
    ) throws -> AVAssetWriter {
        if removesExistingFile {
            try? FileManager.default.removeItem(at: outputURL)
        }
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: fileType)
        if !metadata.isEmpty {
            writer.metadata = metadata
        }
        if let fragmentInterval, fragmentInterval.isValid, fragmentInterval.seconds > 0 {
            writer.movieFragmentInterval = fragmentInterval
        }
        return writer
    }

    @discardableResult
    public static func addValidatedInput(
        to writer: AVAssetWriter,
        mediaType: AVMediaType,
        outputSettings: [String: Any]?,
        sourceFormatHint: CMFormatDescription? = nil,
        expectsMediaDataInRealTime: Bool = true,
        transform: CGAffineTransform? = nil
    ) throws -> AVAssetWriterInput {
        if let outputSettings {
            var canApply = false
            do {
                try runCatchingObjCException {
                    canApply = writer.canApply(outputSettings: outputSettings, forMediaType: mediaType)
                }
            } catch {
                throw CameraMovieWriterError.unsupportedSettings(
                    mediaType: mediaType.rawValue,
                    detail: error.localizedDescription
                )
            }
            guard canApply else {
                throw CameraMovieWriterError.unsupportedSettings(
                    mediaType: mediaType.rawValue,
                    detail: "canApply returned false"
                )
            }
        }

        var created: AVAssetWriterInput?
        do {
            try runCatchingObjCException {
                created = AVAssetWriterInput(
                    mediaType: mediaType,
                    outputSettings: outputSettings,
                    sourceFormatHint: sourceFormatHint
                )
            }
        } catch {
            throw CameraMovieWriterError.unsupportedSettings(
                mediaType: mediaType.rawValue,
                detail: error.localizedDescription
            )
        }
        guard let input = created else {
            throw CameraMovieWriterError.unsupportedSettings(
                mediaType: mediaType.rawValue,
                detail: "input allocation failed"
            )
        }
        input.expectsMediaDataInRealTime = expectsMediaDataInRealTime
        if let transform {
            input.transform = transform
        }
        guard writer.canAdd(input) else {
            throw CameraMovieWriterError.cannotAddInput(mediaType: mediaType.rawValue)
        }
        writer.add(input)
        return input
    }

    public static func startWriting(
        _ writer: AVAssetWriter,
        atSourceTime sourceTime: CMTime? = nil
    ) throws {
        guard writer.startWriting() else {
            throw writer.error ?? CameraMovieWriterError.startFailed("AVAssetWriter.startWriting returned false")
        }
        if let sourceTime {
            writer.startSession(atSourceTime: sourceTime)
        }
    }
}
