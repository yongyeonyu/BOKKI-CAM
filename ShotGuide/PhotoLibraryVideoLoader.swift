import AVFoundation
import CameraCore
import Combine
import Foundation
import Photos
import UIKit

@MainActor
final class PhotoLibraryVideoLoader: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var poster: UIImage?
    @Published private(set) var state: PhotoLibraryLoadPhase = .idle
    private let imageManager: PHImageManager
    private let playbackCoordinator: PhotoLibraryPlaybackCoordinator
    private var requestID: PHImageRequestID?
    private var posterRequestID: PHImageRequestID?
    private var assetID: String?
    private var timeoutTask: Task<Void, Never>?
    private var itemObservation: NSKeyValueObservation?
    private var generation = 0
    private var requestStarted = 0.0
    private var lastActivity = 0.0
    private var lastProgressUpdate = 0.0

    init(
        playbackCoordinator: PhotoLibraryPlaybackCoordinator,
        imageManager: PHImageManager = PHCachingImageManager()
    ) {
        self.playbackCoordinator = playbackCoordinator
        self.imageManager = imageManager
    }

    func load(_ asset: PHAsset, allowNetwork: Bool = false) {
        // CINALB1006: a page's task and activation can arrive together. Reuse
        // both ready and in-flight requests instead of cancelling local preparation.
        guard assetID != asset.localIdentifier || !state.canReuseRequest else { return }
        stop()
        let requestGeneration = generation
        assetID = asset.localIdentifier
        state = .preparing
        requestStarted = ProcessInfo.processInfo.systemUptime
        lastActivity = requestStarted
        lastProgressUpdate = 0
        CameraDiagnostics.shared.record("photo_library_video_requested", fields: [
            "asset_identifier": asset.localIdentifier,
            "request_kind": "player_item", "version": "current", "quality": "high",
            "network_allowed": String(allowNetwork)
        ])
        timeoutTask = Task { [weak self] in
            // A large iCloud transfer may take longer than twenty seconds. Time
            // out only stalled requests, not a download that is making progress.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled, let self,
                      self.generation == requestGeneration,
                      self.assetID == asset.localIdentifier,
                      self.state.isLoading else { return }
                if ProcessInfo.processInfo.systemUptime - self.lastActivity < 20 { continue }
                self.fail("Timed out while loading the video.", reason: "timeout")
                return
            }
        }

        let posterOptions = PHImageRequestOptions()
        posterOptions.version = .current
        posterOptions.deliveryMode = .fastFormat
        posterOptions.resizeMode = .fast
        // A locally cached poster is enough; never start a second cloud transfer.
        posterOptions.isNetworkAccessAllowed = false
        posterRequestID = imageManager.requestImage(
            for: asset, targetSize: CGSize(width: 1_024, height: 1_024),
            contentMode: .aspectFit, options: posterOptions
        ) { [weak self] image, info in
            let cancelled = (info?[PHImageCancelledKey] as? Bool) == true
            Task { @MainActor [weak self] in
                guard let self, self.generation == requestGeneration,
                      self.assetID == asset.localIdentifier, !cancelled else { return }
                self.posterRequestID = nil
                if let image { self.poster = image }
            }
        }

        let options = PHVideoRequestOptions()
        options.version = .current
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = allowNetwork
        options.progressHandler = { [weak self] progress, _, _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == requestGeneration,
                      self.assetID == asset.localIdentifier, self.state.isLoading else { return }
                let now = ProcessInfo.processInfo.systemUptime
                self.lastActivity = now
                if case .downloading(let previous) = self.state,
                   let previous, progress <= previous { return }
                guard now - self.lastProgressUpdate >= 0.1 || progress >= 1 else { return }
                if self.lastProgressUpdate == 0 {
                    CameraDiagnostics.shared.record("photo_library_video_progress", fields: [
                        "network_allowed": String(allowNetwork),
                        "preparation_kind": allowNetwork ? "cloud_download" : "local",
                        "progress": String(progress)
                    ])
                }
                self.lastProgressUpdate = now
                self.state = .requestProgress(progress, networkAllowed: allowNetwork)
            }
        }
        // CINALB1006: Photos supplies its playback item with current edits and
        // audio mix intact. No export, file copy, transcode or original-only path.
        requestID = imageManager.requestPlayerItem(forVideo: asset, options: options) { [weak self] item, info in
            let cancelled = (info?[PHImageCancelledKey] as? Bool) == true
            let error = info?[PHImageErrorKey] as? Error
            let inCloud = (info?[PHImageResultIsInCloudKey] as? Bool) == true
            Task { @MainActor [weak self] in
                guard let self, self.generation == requestGeneration,
                      self.assetID == asset.localIdentifier else { return }
                self.requestID = nil
                if cancelled {
                    self.timeoutTask?.cancel()
                    self.timeoutTask = nil
                    self.state = .cancelled
                    return
                }
                guard let item else {
                    self.timeoutTask?.cancel()
                    self.timeoutTask = nil
                    if inCloud && !allowNetwork {
                        self.state = .requiresDownload
                        CameraDiagnostics.shared.record("photo_library_video_cloud_only")
                    } else {
                        self.fail(error?.localizedDescription ?? "Could not load the video.", reason: "player_item_request")
                    }
                    return
                }
                let requestSeconds = ProcessInfo.processInfo.systemUptime - self.requestStarted
                let player = AVPlayer(playerItem: item)
                self.player = player
                self.playbackCoordinator.register(player)
                self.itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                    let status = item.status
                    let message = item.error?.localizedDescription
                    Task { @MainActor [weak self] in
                        guard let self, self.generation == requestGeneration,
                              self.assetID == asset.localIdentifier,
                              self.player?.currentItem === item else { return }
                        switch status {
                        case .readyToPlay:
                            // RVWFIX1006: keep observing failures throughout playback.
                            guard self.state != .loaded else { return }
                            self.timeoutTask?.cancel()
                            self.timeoutTask = nil
                            self.state = .loaded
                            player.play()
                            CameraDiagnostics.shared.record("photo_library_video_ready", fields: [
                                "asset_identifier": asset.localIdentifier,
                                "request_seconds": String(format: "%.4f", requestSeconds),
                                "ready_seconds": String(format: "%.4f", ProcessInfo.processInfo.systemUptime - self.requestStarted),
                                "network_allowed": String(allowNetwork), "request_kind": "player_item"
                            ])
                        case .failed:
                            self.fail(message ?? "Could not play the video.", reason: "player_item_failed")
                        case .unknown: break
                        @unknown default: break
                        }
                    }
                }
            }
        }
    }

    private func fail(_ message: String, reason: String) {
        // Invalidate first so cancelled Photos/KVO callbacks cannot revive playback.
        stop()
        state = .failed(message)
        CameraDiagnostics.shared.record("photo_library_video_failed", fields: ["reason": reason])
    }

    func stop() {
        timeoutTask?.cancel()
        timeoutTask = nil
        generation &+= 1
        itemObservation?.invalidate()
        itemObservation = nil
        if let requestID { imageManager.cancelImageRequest(requestID) }
        if let posterRequestID { imageManager.cancelImageRequest(posterRequestID) }
        requestID = nil
        posterRequestID = nil
        if let player {
            player.pause()
            playbackCoordinator.unregister(player)
        }
        player = nil
        poster = nil
        assetID = nil
        state = .cancelled
    }

    deinit {
        timeoutTask?.cancel()
        itemObservation?.invalidate()
        if let requestID { imageManager.cancelImageRequest(requestID) }
        if let posterRequestID { imageManager.cancelImageRequest(posterRequestID) }
    }
}

@MainActor
final class PhotoLibraryPlaybackCoordinator: ObservableObject {
    private var players: [ObjectIdentifier: AVPlayer] = [:]

    func register(_ player: AVPlayer) {
        players[ObjectIdentifier(player)] = player
    }

    func unregister(_ player: AVPlayer) {
        players.removeValue(forKey: ObjectIdentifier(player))
    }

    func pauseAll() {
        players.values.forEach { $0.pause() }
    }
}
