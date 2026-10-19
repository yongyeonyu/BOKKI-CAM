import AVFoundation
import CameraContracts
import CameraCore
import CameraLUTRender
import CameraMediaProcessing
import CameraQualityRender
import CoreLocation
import CoreImage
import struct MultiPhotoModeRuntime.MultiPhotoStagedResult
import enum CameraCore.CaptureOutputStoragePolicy
import Foundation
import ImageIO
import ImagePipeline
import LUTKit
import Photos
import UniformTypeIdentifiers
import UIKit

enum DeferredPhotoProcessingError: Error, LocalizedError, Sendable {
    case invalidTakeID
    case missingJob(String)
    case missingOriginalData
    case invalidJob(String)
    case photosAuthorizationRequired
    case photoLibrarySaveFailed(String)
    case photoLibraryReadbackFailed(String)
    case missingLUT(String)
    case unsupportedRawLUT
    case compositionUnavailable(String)
    case livePhotoPairUnavailable(String)
    case unsupportedSchemaVersion(Int)

    var errorDescription: String? {
        switch self {
        case .invalidTakeID:
            return "The photo processing job identifier is not valid."
        case .missingJob(let takeID):
            return "The photo processing job could not be found: \(takeID)"
        case .missingOriginalData:
            return "There is no original photo data."
        case .invalidJob(let detail):
            return "The photo processing job is not valid: \(detail)"
        case .photosAuthorizationRequired:
            return "Photos access permission is required."
        case .photoLibrarySaveFailed(let detail):
            return "Saving the original to Photos failed: \(detail)"
        case .photoLibraryReadbackFailed(let detail):
            return "The Photos save result could not be verified: \(detail)"
        case .missingLUT(let identifier):
            return "The LUT snapshot could not be found: \(identifier)"
        case .unsupportedRawLUT:
            return "A LUT derivative image cannot be created for a RAW original."
        case .compositionUnavailable(let detail):
            return "The multi-photo composite could not be created: \(detail)"
        case .livePhotoPairUnavailable(let detail):
            return "The Live Photo pair could not be preserved: \(detail)"
        case .unsupportedSchemaVersion(let version):
            return "Unsupported photo processing job version: \(version)"
        }
    }
}

final class DeferredPhotoExportCancellation: @unchecked Sendable {
    private let exporter: AVAssetExportSession

    init(_ exporter: AVAssetExportSession) {
        self.exporter = exporter
    }

    func cancel() {
        exporter.cancelExport()
    }
}
