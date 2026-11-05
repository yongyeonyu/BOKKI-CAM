import CameraCore
import Combine
import Foundation
import Photos
import UIKit

private let photoLibraryImageManager = PHCachingImageManager()

@MainActor
final class PhotoLibraryImageLoader: ObservableObject {
    @Published private(set) var image: UIImage?
    @Published private(set) var state: PhotoLibraryLoadPhase = .idle
    private let imageManager: PHImageManager
    private var requestID: PHImageRequestID?
    private var assetID: String?
    private var targetSize: CGSize = .zero
    private var timeoutTask: Task<Void, Never>?
    private var generation = 0
    private var lastProgressUpdate = Date.distantPast
    private var requestActivity = PhotoLibraryRequestActivity(startedAt: 0)
    private static var prefetchedAssets: [String: PHAsset] = [:]
    private static var prefetchedSize: CGSize = .zero

    init(imageManager: PHImageManager = photoLibraryImageManager) {
        self.imageManager = imageManager
    }

    static func updatePrefetch(
        assets: PhotoLibraryAssetCollection,
        selection: Int,
        targetSize: CGSize
    ) {
        let options = PHImageRequestOptions()
        options.version = .current
        options.deliveryMode = .opportunistic
        options.resizeMode = .exact
        options.isNetworkAccessAllowed = false
        let indices = PhotoLibraryPaging.prefetchIndices(selection: selection, count: assets.count)
        let prefetchAssets: [PHAsset] = indices.compactMap { index -> PHAsset? in
            guard assets.indices.contains(index), assets[index].kind == .photo else { return nil }
            return assets[index].asset
        }
        // CINALB1006: preserve overlapping neighbours and match load options.
        // Clearing the entire cache on every swipe throws away the next image.
        let next = Dictionary(uniqueKeysWithValues: prefetchAssets.map { ($0.localIdentifier, $0) })
        let sizeChanged = prefetchedSize != targetSize
        let removed = prefetchedAssets.values.filter { sizeChanged || next[$0.localIdentifier] == nil }
        let added = prefetchAssets.filter { sizeChanged || prefetchedAssets[$0.localIdentifier] == nil }
        if !removed.isEmpty {
            photoLibraryImageManager.stopCachingImages(
                for: Array(removed), targetSize: prefetchedSize, contentMode: .aspectFit, options: options
            )
        }
        if !added.isEmpty {
            photoLibraryImageManager.startCachingImages(
                for: added, targetSize: targetSize, contentMode: .aspectFit, options: options
            )
        }
        prefetchedAssets = next
        prefetchedSize = targetSize
    }

    func load(_ asset: PHAsset, targetSize: CGSize, allowNetwork: Bool = false) {
        guard assetID != asset.localIdentifier || self.targetSize != targetSize || !state.canReuseRequest else { return }
        if let requestID {
            imageManager.cancelImageRequest(requestID)
            self.requestID = nil
        }
        generation &+= 1
        let requestGeneration = generation
        assetID = asset.localIdentifier
        self.targetSize = targetSize
        image = nil
        state = .preparing
        lastProgressUpdate = .distantPast
        requestActivity = .init(startedAt: ProcessInfo.processInfo.systemUptime)
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            // RVWFIX1006: expire inactivity, not the total iCloud transfer time.
            var remainingSeconds = 15.0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(remainingSeconds))
                guard !Task.isCancelled, let self,
                      self.generation == requestGeneration,
                      self.assetID == asset.localIdentifier,
                      self.state.isLoading else { return }
                remainingSeconds = self.requestActivity.remainingTime(
                    at: ProcessInfo.processInfo.systemUptime, timeout: 15
                )
                if remainingSeconds > 0 { continue }
                if let requestID = self.requestID {
                    self.imageManager.cancelImageRequest(requestID)
                    self.requestID = nil
                }
                self.generation &+= 1
                self.state = .failed("Timed out while loading the photo.")
                CameraDiagnostics.shared.record("photo_library_image_timeout")
                return
            }
        }

        let options = PHImageRequestOptions()
        options.version = .current
        options.deliveryMode = .opportunistic
        options.resizeMode = .exact
        options.isNetworkAccessAllowed = allowNetwork
        options.isSynchronous = false
        options.allowSecondaryDegradedImage = true   // APICAM1105: a sharper stand-in for a photo still processing
        options.progressHandler = { [weak self] progress, _, _, _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == requestGeneration,
                      self.assetID == asset.localIdentifier, self.state.isLoading else { return }
                self.requestActivity.recordProgress(progress, at: ProcessInfo.processInfo.systemUptime)
                let now = Date()
                guard now.timeIntervalSince(self.lastProgressUpdate) >= 0.1 || progress >= 1 else { return }
                self.lastProgressUpdate = now
                self.state = .requestProgress(progress, networkAllowed: allowNetwork)
            }
        }
        let requestStartedAt = ProcessInfo.processInfo.systemUptime
        requestID = imageManager.requestImage(
            for: asset,
            targetSize: targetSize,
            contentMode: .aspectFit,
            options: options
        ) { [weak self] image, info in
            let cancelled = (info?[PHImageCancelledKey] as? Bool) == true
            let error = info?[PHImageErrorKey] as? Error
            let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) == true
            let inCloud = (info?[PHImageResultIsInCloudKey] as? Bool) == true
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == requestGeneration,
                      self.assetID == asset.localIdentifier else { return }
                // PHOTOLOAD1017A: time every delivery so a slow "Loading photo" shows its cause
                // (asset size, degraded-first vs final, iCloud, network access) in the diagnostics log.
                CameraDiagnostics.shared.record("photo_library_image_result", fields: [
                    "elapsed_ms": String(Int((ProcessInfo.processInfo.systemUptime - requestStartedAt) * 1_000)),
                    "degraded": String(degraded),
                    "has_image": String(image != nil),
                    "in_cloud": String(inCloud),
                    "network_allowed": String(allowNetwork),
                    "asset_pixels": "\(asset.pixelWidth)x\(asset.pixelHeight)",
                    "target_pixels": "\(Int(targetSize.width))x\(Int(targetSize.height))",
                    "age_seconds": String(Int(-(asset.creationDate?.timeIntervalSinceNow ?? 0)))
                ])
                let isTerminal = cancelled || error != nil || !degraded
                if isTerminal {
                    self.timeoutTask?.cancel()
                    self.requestID = nil
                    self.timeoutTask = nil
                }
                if cancelled {
                    self.state = .cancelled
                    CameraDiagnostics.shared.record("photo_library_image_cancelled")
                } else if image == nil, inCloud, !allowNetwork {
                    self.state = .requiresDownload
                } else if let error {
                    self.state = .failed(error.localizedDescription)
                    CameraDiagnostics.shared.record("photo_library_image_failed", fields: [
                        "reason": "photo_request_error"
                    ])
                } else if let image {
                    self.image = image
                    if !degraded { self.state = .loaded }
                } else if !degraded {
                    self.state = .failed("Could not load the photo.")
                    CameraDiagnostics.shared.record("photo_library_image_failed", fields: [
                        "reason": "empty_result"
                    ])
                }
            }
        }
    }

    func cancel() {
        timeoutTask?.cancel()
        timeoutTask = nil
        generation &+= 1
        let hadRequest = requestID != nil
        if let requestID {
            imageManager.cancelImageRequest(requestID)
            self.requestID = nil
        }
        if hadRequest && state != .loaded {
            assetID = nil
            state = .cancelled
            CameraDiagnostics.shared.record("photo_library_image_cancelled")
        }
    }

    deinit {
        timeoutTask?.cancel()
        if let requestID {
            imageManager.cancelImageRequest(requestID)
        }
    }
}
