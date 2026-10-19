import enum CameraCore.RecordingPhotoLibraryPolicy
import enum CameraCore.RecordingControlPhase
import enum CameraCore.RecordingCaptureActionPolicy
import enum CameraCore.AppScreenRecordingPolicy
import enum CameraCore.CaptureLUTPublicationPolicy
import enum CameraCore.RideHUDMapCameraPolicy
import enum CameraCore.RideHUDMapOrientation
@preconcurrency import AVFoundation
import struct CameraCore.PhotoQRCodePayload
import Observation
import AVKit
import os
import CoreVideo
import CameraHardwareKit
import CameraInteractionKit
import CameraMediaProcessing
import CameraPreviewKit
import CameraSessionRuntime
import SingleCameraModeRuntime
import enum CameraCore.CameraMode
import enum CameraCore.HorizonLockMode
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CaptureGeneration
import struct CameraCore.CaptureGraphPlan
import enum CameraCore.CaptureOutputStoragePolicy
import struct CameraCore.CaptureGraphSignature
import struct CameraCore.CaptureReadiness
import enum CameraCore.CaptureResourceReadiness
import enum CameraCore.MultiCameraRole
import struct CameraCore.CaptureClock
import struct CameraCore.MultiPhotoLUTConfiguration
import struct CameraCore.MultiPhotoCapturePlan
import struct CameraCore.MultiPhotoPreviewPlan
import struct CameraCore.MultiPhotoCaptureManifest
import struct CameraCore.MultiPhotoTake
import struct CameraCore.MultiPhotoPhaseTiming
import struct CameraCore.MultiPhotoDimensions
import struct CameraCore.MultiPhotoCalibrationProfile
import enum CameraCore.MultiPhotoCompositionFOV
import struct CameraCore.MultiPhotoCompositionRequest
import CameraModesKit
import CameraUI
import CameraContracts
import DeviceHealthKit
import MultiCameraModes
import MultiCameraModeRuntime
import Combine
import LUTKit
import VideoModes
@preconcurrency import CoreLocation
import CoreMotion
import CryptoKit
import class MultiPhotoModeRuntime.MultiPhotoCaptureService
import struct MultiPhotoModeRuntime.MultiPhotoFocusState
import struct MultiPhotoModeRuntime.MultiPhotoMemoryResult
import struct MultiPhotoModeRuntime.MultiPhotoProcessingProgress
import struct MultiPhotoModeRuntime.MultiPhotoStagedResult
import enum MultiPhotoModeRuntime.MultiPhotoProductionResultPolicy
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import enum ImagePipeline.MultiPhotoOutputFormat
import ImageIO
import struct LUTKit.LUTLibrary
import Photos
import SensorEngine
import SwiftUI
import UIKit

// RFTOP1019A: moved out of CameraCaptureController.swift; private types became internal.
struct StoredMultiPhotoStagingManifest: Codable, Sendable {
    static let maximumRecoveryAttempts = 3

    let schemaVersion: Int
    let take: MultiPhotoTake
    let phaseTimings: [MultiPhotoPhaseTiming]
    let assetFiles: [String: String]
    let lutConfiguration: MultiPhotoLUTConfiguration
    let outputFormat: MultiPhotoOutputFormat
    let saveToPhotos: Bool
    let outputStoragePolicy: CaptureOutputStoragePolicy
    let compositionRequest: MultiPhotoCompositionRequest?
    let photoLibraryIdentifiers: [String: String]
    let photoLibraryFailures: [String: String]
    let capturedAt: Date
    let metadataSnapshot: CaptureMetadataSnapshot?
    let recoveryAttemptCount: Int
    let lastRecoveryAttemptAt: Date?

    var hasReachedRecoveryAttemptLimit: Bool {
        recoveryAttemptCount >= Self.maximumRecoveryAttempts
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, take, phaseTimings, assetFiles, lutConfiguration
        case outputFormat, saveToPhotos, outputStoragePolicy, photoLibraryIdentifiers
        case compositionRequest
        case photoLibraryFailures, capturedAt, metadataSnapshot
        case recoveryAttemptCount, lastRecoveryAttemptAt
    }

    init(
        take: MultiPhotoTake,
        phaseTimings: [MultiPhotoPhaseTiming],
        assetFiles: [String: String],
        lutConfiguration: MultiPhotoLUTConfiguration,
        outputFormat: MultiPhotoOutputFormat,
        saveToPhotos: Bool,
        outputStoragePolicy: CaptureOutputStoragePolicy,
        compositionRequest: MultiPhotoCompositionRequest? = nil,
        photoLibraryIdentifiers: [String: String],
        photoLibraryFailures: [String: String],
        capturedAt: Date,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        recoveryAttemptCount: Int = 0,
        lastRecoveryAttemptAt: Date? = nil
    ) {
        schemaVersion = 7
        self.take = take
        self.phaseTimings = phaseTimings
        self.assetFiles = assetFiles
        self.lutConfiguration = lutConfiguration
        self.outputFormat = outputFormat
        self.saveToPhotos = saveToPhotos
        self.outputStoragePolicy = outputStoragePolicy
        self.compositionRequest = compositionRequest
        self.photoLibraryIdentifiers = photoLibraryIdentifiers
        self.photoLibraryFailures = photoLibraryFailures
        self.capturedAt = capturedAt
        self.metadataSnapshot = metadataSnapshot
        self.recoveryAttemptCount = max(0, recoveryAttemptCount)
        self.lastRecoveryAttemptAt = lastRecoveryAttemptAt
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        take = try values.decode(MultiPhotoTake.self, forKey: .take)
        phaseTimings = try values.decodeIfPresent(
            [MultiPhotoPhaseTiming].self,
            forKey: .phaseTimings
        ) ?? []
        assetFiles = try values.decode([String: String].self, forKey: .assetFiles)
        lutConfiguration = try values.decodeIfPresent(
            MultiPhotoLUTConfiguration.self,
            forKey: .lutConfiguration
        ) ?? .init()
        outputFormat = try values.decodeIfPresent(
            MultiPhotoOutputFormat.self,
            forKey: .outputFormat
        ) ?? .heif
        saveToPhotos = try values.decodeIfPresent(Bool.self, forKey: .saveToPhotos) ?? true
        let decodedOutputStoragePolicy = try values.decodeIfPresent(
            CaptureOutputStoragePolicy.self,
            forKey: .outputStoragePolicy
        ) ?? .processedOnly
        outputStoragePolicy = schemaVersion >= 4
            ? decodedOutputStoragePolicy
            : .processedOnly
        compositionRequest = try values.decodeIfPresent(
            MultiPhotoCompositionRequest.self,
            forKey: .compositionRequest
        )
        photoLibraryIdentifiers = try values.decodeIfPresent(
            [String: String].self,
            forKey: .photoLibraryIdentifiers
        ) ?? [:]
        photoLibraryFailures = try values.decodeIfPresent(
            [String: String].self,
            forKey: .photoLibraryFailures
        ) ?? [:]
        capturedAt = try values.decodeIfPresent(Date.self, forKey: .capturedAt) ?? .distantPast
        metadataSnapshot = try values.decodeIfPresent(
            CaptureMetadataSnapshot.self,
            forKey: .metadataSnapshot
        )
        recoveryAttemptCount = max(
            0,
            try values.decodeIfPresent(Int.self, forKey: .recoveryAttemptCount) ?? 0
        )
        lastRecoveryAttemptAt = try values.decodeIfPresent(
            Date.self,
            forKey: .lastRecoveryAttemptAt
        )
    }

    func updatingPhotoLibraryState(
        identifiers: [String: String],
        failures: [String: String]
    ) -> StoredMultiPhotoStagingManifest {
        StoredMultiPhotoStagingManifest(
            take: take,
            phaseTimings: phaseTimings,
            assetFiles: assetFiles,
            lutConfiguration: lutConfiguration,
            outputFormat: outputFormat,
            saveToPhotos: saveToPhotos,
            outputStoragePolicy: outputStoragePolicy,
            compositionRequest: compositionRequest,
            photoLibraryIdentifiers: identifiers,
            photoLibraryFailures: failures,
            capturedAt: capturedAt,
            metadataSnapshot: metadataSnapshot,
            recoveryAttemptCount: recoveryAttemptCount,
            lastRecoveryAttemptAt: lastRecoveryAttemptAt
        )
    }

    func recordingRecoveryAttempt(at date: Date) -> StoredMultiPhotoStagingManifest {
        StoredMultiPhotoStagingManifest(
            take: take,
            phaseTimings: phaseTimings,
            assetFiles: assetFiles,
            lutConfiguration: lutConfiguration,
            outputFormat: outputFormat,
            saveToPhotos: saveToPhotos,
            outputStoragePolicy: outputStoragePolicy,
            compositionRequest: compositionRequest,
            photoLibraryIdentifiers: photoLibraryIdentifiers,
            photoLibraryFailures: photoLibraryFailures,
            capturedAt: capturedAt,
            metadataSnapshot: metadataSnapshot,
            recoveryAttemptCount: recoveryAttemptCount + 1,
            lastRecoveryAttemptAt: date
        )
    }
}

struct RecoveredMultiPhotoJob: Sendable {
    let staged: MultiPhotoStagedResult
    let lutConfiguration: MultiPhotoLUTConfiguration
    let outputFormat: MultiPhotoOutputFormat
    let saveToPhotos: Bool
    let outputStoragePolicy: CaptureOutputStoragePolicy
    let compositionRequest: MultiPhotoCompositionRequest?
    let photoLibraryIdentifiers: [String: String]
    let photoLibraryFailures: [String: String]
    let metadataSnapshot: CaptureMetadataSnapshot?
    let directory: URL
}

struct MultiPhotoLibrarySaveSummary {
    let identifiers: [String: String]
    let failures: [String: String]
    let expectedCount: Int

    static let empty = MultiPhotoLibrarySaveSummary(
        identifiers: [:],
        failures: [:],
        expectedCount: 0
    )
}

private extension Array where Element == CameraMode {
    mutating func insert(_ element: CameraMode, after anchor: CameraMode) {
        guard let index = firstIndex(of: anchor) else {
            append(element)
            return
        }
        insert(element, at: index + 1)
    }
}

/// Keeps the camera's recent thumbnail synchronized with the device Photos
/// library without changing the capture service's save path.
final class RecentPhotoLibrarySync: NSObject, PHPhotoLibraryChangeObserver {
    private let imageManager = PHCachingImageManager()
    private let thumbnailCache = NSCache<NSString, UIImage>()
    private var refreshTask: Task<Void, Never>?
    private var latestAssetIdentifier: String?

    var onThumbnail: (@MainActor (UIImage?) -> Void)?
    private var isStarted = false

    func start() {
        guard !isStarted else { return }
        isStarted = true
        PHPhotoLibrary.shared().register(self)
        refresh()
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false
        refreshTask?.cancel()
        refreshTask = nil
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    func refresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self, await requestReadAuthorization() else { return }
            await loadLatestThumbnail()
        }
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor [weak self] in
            self?.refresh()
        }
    }

    private func requestReadAuthorization() async -> Bool {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if current == .authorized || current == .limited { return true }
        guard current == .notDetermined else { return false }
        let status = await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
        return status == .authorized || status == .limited
    }

    private func loadLatestThumbnail() async {
        // BOOTSPD001: Photos fetch can synchronously warm its database. Keep
        // that IO off the main actor while the first preview is being attached.
        let asset = await Task.detached(priority: .utility) {
            let options = PHFetchOptions()
            options.fetchLimit = 1
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.predicate = NSPredicate(
                format: "mediaType == %d OR mediaType == %d",
                PHAssetMediaType.image.rawValue,
                PHAssetMediaType.video.rawValue
            )
            return PHAsset.fetchAssets(with: options).firstObject
        }.value
        guard !Task.isCancelled, let asset else { return }
        if latestAssetIdentifier == asset.localIdentifier { return }

        if let cached = thumbnailCache.object(forKey: asset.localIdentifier as NSString) {
            publish(cached, for: asset.localIdentifier)
            return
        }

        let requestOptions = PHImageRequestOptions()
        requestOptions.deliveryMode = .highQualityFormat
        requestOptions.resizeMode = .fast
        // Local-only: the album-button thumbnail must never pull from iCloud.
        // The just-recorded clip is already local; older offloaded assets simply
        // show no thumbnail rather than triggering a background download.
        requestOptions.isNetworkAccessAllowed = false
        requestOptions.isSynchronous = false
        imageManager.requestImage(
            for: asset,
            targetSize: CGSize(width: 144, height: 144),
            contentMode: .aspectFill,
            options: requestOptions
        ) { [weak self] image, info in
            guard let image,
                  (info?[PHImageCancelledKey] as? Bool) != true,
                  info?[PHImageErrorKey] == nil else { return }
            Task { @MainActor [weak self] in
                self?.publish(image, for: asset.localIdentifier)
            }
        }
    }

    private func publish(_ image: UIImage, for identifier: String) {
        latestAssetIdentifier = identifier
        thumbnailCache.setObject(image, forKey: identifier as NSString)
        let callback = onThumbnail
        Task { @MainActor in
            callback?(image)
        }
    }

}
