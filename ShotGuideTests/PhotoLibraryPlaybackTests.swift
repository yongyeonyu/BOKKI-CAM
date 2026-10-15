import AVFoundation
import CameraCore
import Photos
import SwiftUI
import UIKit
import XCTest
@testable import ShotGuide

@MainActor
final class PhotoLibraryPlaybackTests: XCTestCase {
    func testALBUI1014AThumbnailUsesLocalCurrentFastImage() async {
        let requests = ControlledPhotoManager()
        let loader = PhotoLibraryThumbnailLoader(manager: requests)
        loader.load(AlbumTestAsset(identifier: "thumbnail-local"), pixelSize: 160)
        let request = requests.imageRequests[0]
        XCTAssertFalse(request.options.isNetworkAccessAllowed)
        XCTAssertFalse(request.options.isSynchronous)
        XCTAssertEqual(request.options.version, .current)
        XCTAssertEqual(request.options.deliveryMode, .fastFormat)
        request.completion(nil, [PHImageResultIsInCloudKey: true])
        await drainCallbacks()
        XCTAssertNil(loader.image)
        XCTAssertTrue(loader.isCloudOnly)
        XCTAssertEqual(requests.imageRequests.count, 1, "Browsing must not retry with network access")
        loader.cancel()
    }

    func testALBUI1014AThumbnailReplacementRejectsLateAssetCallback() async {
        let requests = ControlledPhotoManager()
        let loader = PhotoLibraryThumbnailLoader(manager: requests)
        loader.load(AlbumTestAsset(identifier: "old-thumbnail"), pixelSize: 160)
        let old = requests.imageRequests[0]
        loader.load(AlbumTestAsset(identifier: "new-thumbnail"), pixelSize: 160)
        let expected = UIImage()
        requests.imageRequests[1].completion(expected, nil)
        await drainCallbacks()
        old.completion(UIImage(), [PHImageResultIsInCloudKey: true])
        await drainCallbacks()
        XCTAssertTrue(loader.image === expected)
        XCTAssertFalse(loader.isCloudOnly)
        XCTAssertEqual(requests.cancelledRequests, [1])
        loader.cancel()
    }

    func testALBUI1014AThumbnailDisappearReleasesImageAndRejectsCallback() async {
        let requests = ControlledPhotoManager()
        let loader = PhotoLibraryThumbnailLoader(manager: requests)
        loader.load(AlbumTestAsset(identifier: "thumbnail-disappear"), pixelSize: 160)
        let request = requests.imageRequests[0]
        request.completion(UIImage(), nil)
        await drainCallbacks()
        XCTAssertNotNil(loader.image)
        loader.cancel()
        request.completion(UIImage(), nil)
        await drainCallbacks()
        XCTAssertNil(loader.image)
        XCTAssertFalse(loader.isCloudOnly)
        XCTAssertEqual(requests.cancelledRequests, [1])
    }

    func testALBUI1014APhysicalAlbumStyleReadOnlySnapshots() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_ALBUM_STYLE"] == "1")
        let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(access == .authorized || access == .limited, "Use existing access without changing permissions")
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 200
        let fetched = PHAsset.fetchAssets(with: options)
        try XCTSkipUnless(fetched.count > 0, "Existing library required; never create fixture media")
        let assets = PhotoLibraryAssetCollection(fetchResult: fetched)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        func snapshot<V: View>(_ view: V, name: String) async throws {
            let host = UIHostingController(rootView: view)
            window.rootViewController = host
            window.makeKeyAndVisible()
            try await Task.sleep(for: .seconds(3))
            host.view.layoutIfNeeded()
            XCTAssertGreaterThan(host.view.bounds.width, 300)
            XCTAssertGreaterThan(host.view.bounds.height, 300)
            let renderer = UIGraphicsImageRenderer(bounds: host.view.bounds)
            let image = renderer.image { _ in host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true) }
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        try await snapshot(PhotoLibraryView(), name: "ALBUI1014A-album-preview")
        try await snapshot(PhotoLibraryGrid(assets: assets, selectedID: assets[0].id, select: { _ in }),
                           name: "ALBUI1014A-library-grid")
        try await snapshot(PhotoLibraryAssetInfo(asset: assets[0]), name: "ALBUI1014A-asset-info")
        let report = XCTAttachment(data: try JSONSerialization.data(withJSONObject: [
            "existing_assets": fetched.count, "photos_written": 0, "photos_deleted": 0,
            "preferences_written": 0, "network_download_allowed_for_thumbnails": false,
            "interaction_tests": false
        ]), uniformTypeIdentifier: "public.json")
        report.name = "ALBUI1014A-read-only-view-report"
        report.lifetime = .keepAlways
        add(report)
    }

    func testPERF1011A1PhysicalAlbumCoalescesRefreshBurst() async throws {
        try XCTSkipUnless(CameraPerformanceProbe.enabled, "Explicit read-only physical album benchmark")
        let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(access == .authorized || access == .limited, "Existing Photos access required")
        let store = PhotoLibraryMediaStore()
        let before = Int(CameraPerformanceProbe.shared.timingReadback()["albumFetch_samples"] ?? "0") ?? 0
        for _ in 0..<100 { store.refresh() }
        let deadline = ProcessInfo.processInfo.systemUptime + 20
        while store.isRefreshing, ProcessInfo.processInfo.systemUptime < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(store.isRefreshing)
        XCTAssertTrue(store.hasLoadedAssets)
        let after = Int(CameraPerformanceProbe.shared.timingReadback()["albumFetch_samples"] ?? "0") ?? 0
        XCTAssertEqual(after - before, 2, "One active fetch plus one trailing fetch for the newest request")
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: [
            "requests": 100, "fetch_calls": after - before, "assets": store.assets.count,
            "revision": store.revision
        ], options: [.sortedKeys]), uniformTypeIdentifier: "public.json")
        attachment.name = "PERF1011A1-physical-album-refresh"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testCINALB1006LocalVideoProgressRemainsPreparationUntilReady() async {
        let requests = ControlledPhotoManager()
        let loader = PhotoLibraryVideoLoader(playbackCoordinator: .init(), imageManager: requests)
        loader.load(AlbumTestAsset(identifier: "local-cinematic-progress"))
        let request = requests.videoRequests[0]
        var stop: ObjCBool = false
        request.options.progressHandler?(0.5, nil, &stop, nil)
        await drainCallbacks()
        XCTAssertFalse(request.options.isNetworkAccessAllowed)
        XCTAssertEqual(loader.state, .preparing)
        let item = ControlledAlbumPlayerItem(asset: AVMutableComposition())
        request.completion(item, nil)
        await drainCallbacks()
        item.setStatus(.readyToPlay)
        await drainCallbacks()
        XCTAssertEqual(loader.state, .loaded)
        loader.stop()
    }

    func testCINALB1006LocalPhotoProgressRemainsPreparationUntilLoaded() async {
        let requests = ControlledPhotoManager()
        let loader = PhotoLibraryImageLoader(imageManager: requests)
        loader.load(AlbumTestAsset(identifier: "local-photo-progress"),
                    targetSize: CGSize(width: 100, height: 100))
        let request = requests.imageRequests[0]
        var stop: ObjCBool = false
        request.options.progressHandler?(0.5, nil, &stop, nil)
        await drainCallbacks()
        XCTAssertFalse(request.options.isNetworkAccessAllowed)
        XCTAssertEqual(loader.state, .preparing)
        request.completion(UIImage(), [PHImageResultIsDegradedKey: false])
        await drainCallbacks()
        XCTAssertEqual(loader.state, .loaded)
        loader.cancel()
    }

    // CINALB1006: mount the real album on a physical device with an existing
    // original/graded Photos pair. Simulate only the result-ID publication;
    // never capture, import, delete or download user media here.
    func testCINALB1006PhysicalAlbumFollowsCompletedCinematicOutput() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["SHOTGUIDE_TEST_ALBUM_HANDOFF"] == "1")
        let suffix = try XCTUnwrap(environment["SHOTGUIDE_ALBUM_ORIGINAL_SUFFIX"])
        let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(access == .authorized || access == .limited)
        let pair = try await Task.detached { () throws -> (PHAsset, PHAsset) in
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = 64
            let fetched = PHAsset.fetchAssets(with: .video, options: options)
            let assets = (0..<fetched.count).map { fetched.object(at: $0) }
            let original = try XCTUnwrap(assets.first { asset in
                PHAssetResource.assetResources(for: asset).contains { $0.originalFilename.hasSuffix(suffix) }
            }, "The exact existing Cinematic original is required")
            let date = try XCTUnwrap(original.creationDate)
            let processed = try XCTUnwrap(assets.first { asset in
                guard let created = asset.creationDate, abs(created.timeIntervalSince(date)) < 0.1 else { return false }
                return PHAssetResource.assetResources(for: asset).contains {
                    $0.originalFilename.hasSuffix("-video-0-lut.mov")
                }
            }, "The existing LUT derivative for the same take is required")
            return (original, processed)
        }.value
        let logURL = CameraDiagnostics.shared.logURL
        let offset = try await Task.detached {
            let file = try FileHandle(forReadingFrom: logURL)
            defer { try? file.close() }
            return try file.seekToEnd()
        }.value
        func waitForEvent(_ event: String, afterSequence: Int = -1) async throws -> CameraDiagnosticEntry {
            let started = ProcessInfo.processInfo.systemUptime
            while ProcessInfo.processInfo.systemUptime - started < 20 {
                let entries = try await Task.detached {
                    let file = try FileHandle(forReadingFrom: logURL)
                    defer { try? file.close() }
                    try file.seek(toOffset: offset)
                    let data = try file.readToEnd() ?? Data()
                    return data.split(separator: 10).compactMap {
                        try? JSONDecoder().decode(CameraDiagnosticEntry.self, from: Data($0))
                    }
                }.value
                if let match = entries.last(where: {
                    $0.event == event && $0.sequence > afterSequence
                        && $0.fields["asset_identifier"] == CameraPrivacySanitizer.redacted
                }) { return match }
                try await Task.sleep(for: .milliseconds(100))
            }
            throw NSError(domain: "CINALB1006", code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Album did not publish \(event) for the expected asset"])
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let originalResult = CaptureResult(kind: .video, mode: .cinematic,
            metadata: ["originalPhotoLibraryIdentifiers": pair.0.localIdentifier], savedToPhotos: true)
        let host = UIHostingController(rootView: PhotoLibraryView(recentCapture: originalResult))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        let originalSelection = try await waitForEvent("photo_library_selection_changed")
        XCTAssertEqual(originalSelection.fields["preferred_asset_selected"], "true")
        let processedResult = CaptureResult(kind: .video, mode: .cinematic,
            metadata: ["originalPhotoLibraryIdentifiers": pair.0.localIdentifier,
                       "photoLibraryVideoIdentifiers": pair.1.localIdentifier], savedToPhotos: true)
        host.rootView = PhotoLibraryView(recentCapture: processedResult)
        let processedSelection = try await waitForEvent("photo_library_selection_changed", afterSequence: originalSelection.sequence)
        XCTAssertEqual(processedSelection.fields["reason"], "capture_output_ready")
        XCTAssertEqual(processedSelection.fields["preferred_asset_selected"], "true")
        let ready = try await waitForEvent("photo_library_video_ready", afterSequence: processedSelection.sequence)
        XCTAssertEqual(ready.fields["network_allowed"], "false")
        let attachment = XCTAttachment(data: try JSONEncoder().encode([originalSelection, processedSelection, ready]),
                                       uniformTypeIdentifier: "public.json")
        attachment.name = "CINALB1006-physical-album-handoff"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testRepeatedLocalLoadDoesNotRestartPreparation() {
        let requests = ControlledPhotoManager()
        let loader = PhotoLibraryVideoLoader(playbackCoordinator: .init(), imageManager: requests)
        let asset = AlbumTestAsset(identifier: "local-video")
        loader.load(asset)
        loader.load(asset)
        XCTAssertEqual(requests.videoRequests.count, 1)
        XCTAssertEqual(requests.posterRequests, 1)
        XCTAssertTrue(requests.cancelledRequests.isEmpty)
        XCTAssertEqual(loader.state, .preparing)
        XCTAssertEqual(requests.videoRequests[0].options.version, .current)
        XCTAssertEqual(requests.videoRequests[0].options.deliveryMode, .highQualityFormat)
        XCTAssertFalse(requests.videoRequests[0].options.isNetworkAccessAllowed)
        loader.stop()
    }

    func testCloudOnlyResultOffersDownloadWithoutStartingIt() async {
        let requests = ControlledPhotoManager()
        let loader = PhotoLibraryVideoLoader(playbackCoordinator: .init(), imageManager: requests)
        let asset = AlbumTestAsset(identifier: "cloud-video")
        loader.load(asset)
        requests.videoRequests[0].completion(nil, [PHImageResultIsInCloudKey: true])
        await drainCallbacks()
        XCTAssertEqual(loader.state, .requiresDownload)
        XCTAssertNil(loader.player)
        XCTAssertEqual(requests.videoRequests.count, 1)
        loader.load(asset, allowNetwork: true)
        XCTAssertEqual(requests.videoRequests.count, 2)
        XCTAssertTrue(requests.videoRequests[1].options.isNetworkAccessAllowed)
        XCTAssertFalse(requests.posterNetworkAccess.last ?? true)
        var stop: ObjCBool = false
        requests.videoRequests[1].options.progressHandler?(0.35, nil, &stop, nil)
        await drainCallbacks()
        XCTAssertEqual(loader.state, .downloading(progress: 0.35))
        loader.stop()
    }

    func testLocalErrorIsNotPresentedAsAnICloudDownload() async {
        let requests = ControlledPhotoManager()
        let loader = PhotoLibraryVideoLoader(playbackCoordinator: .init(), imageManager: requests)
        loader.load(AlbumTestAsset(identifier: "failed-local-video"))
        let error = NSError(domain: "CINALB1006", code: 1,
                            userInfo: [NSLocalizedDescriptionKey: "Local video could not be read."])
        requests.videoRequests[0].completion(nil, [PHImageErrorKey: error])
        await drainCallbacks()
        XCTAssertEqual(loader.state, .failed(error.localizedDescription))
        XCTAssertNil(loader.player)
    }

    func testStoppedPageRejectsLatePlayerItemAndProgress() async {
        let requests = ControlledPhotoManager()
        let loader = PhotoLibraryVideoLoader(playbackCoordinator: .init(), imageManager: requests)
        loader.load(AlbumTestAsset(identifier: "cancelled-video"))
        let pending = requests.videoRequests[0]
        loader.stop()
        pending.completion(AVPlayerItem(asset: AVMutableComposition()), nil)
        var stop: ObjCBool = false
        pending.options.progressHandler?(0.8, nil, &stop, nil)
        await drainCallbacks()
        XCTAssertNil(loader.player)
        XCTAssertEqual(loader.state, .cancelled)
        XCTAssertEqual(Set(requests.cancelledRequests), Set([1, 2]))
    }

    func testReplacedAssetRejectsAnEarlierCloudResult() async {
        let requests = ControlledPhotoManager()
        let loader = PhotoLibraryVideoLoader(playbackCoordinator: .init(), imageManager: requests)
        loader.load(AlbumTestAsset(identifier: "first-video"))
        let stale = requests.videoRequests[0]
        loader.load(AlbumTestAsset(identifier: "next-video"))
        stale.completion(nil, [PHImageResultIsInCloudKey: true])
        var stop: ObjCBool = false
        stale.options.progressHandler?(0.3, nil, &stop, nil)
        await drainCallbacks()
        XCTAssertEqual(loader.state, .preparing)
        XCTAssertEqual(requests.videoRequests.count, 2)
        loader.stop()
    }

    func testUnplayableReturnedItemReportsFailureAndReleasesPlayback() async throws {
        let requests = ControlledPhotoManager()
        let loader = PhotoLibraryVideoLoader(playbackCoordinator: .init(), imageManager: requests)
        loader.load(AlbumTestAsset(identifier: "unplayable-item"))
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("CINALB1006-missing-\(UUID()).mov")
        requests.videoRequests[0].completion(AVPlayerItem(url: missing), nil)
        let started = ProcessInfo.processInfo.systemUptime
        while loader.state.isLoading && ProcessInfo.processInfo.systemUptime - started < 5 {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard case .failed = loader.state else {
            return XCTFail("A failed AVPlayerItem must be reported, not marked loaded or iCloud")
        }
        XCTAssertNil(loader.player)
        loader.stop()
    }

    func testRVWFIX1006ReadyItemFailureReleasesPlayerAndAllowsRetry() async {
        let requests = ControlledPhotoManager()
        let loader = PhotoLibraryVideoLoader(playbackCoordinator: .init(), imageManager: requests)
        let asset = AlbumTestAsset(identifier: "ready-then-failed")
        let item = ControlledAlbumPlayerItem(asset: AVMutableComposition())
        loader.load(asset)
        requests.videoRequests[0].completion(item, nil)
        await drainCallbacks()
        item.setStatus(.readyToPlay)
        await drainCallbacks()
        XCTAssertEqual(loader.state, .loaded)
        XCTAssertNotNil(loader.player)
        item.setStatus(.failed)
        await drainCallbacks()
        guard case .failed = loader.state else { return XCTFail("A playback failure must leave loaded state") }
        XCTAssertNil(loader.player)
        loader.load(asset)
        XCTAssertEqual(requests.videoRequests.count, 2)
        loader.stop()
    }

    func testRVWFIX1006StoppedReadyItemCannotReportALateFailure() async {
        let requests = ControlledPhotoManager()
        let loader = PhotoLibraryVideoLoader(playbackCoordinator: .init(), imageManager: requests)
        let item = ControlledAlbumPlayerItem(asset: AVMutableComposition())
        loader.load(AlbumTestAsset(identifier: "stopped-ready-item"))
        requests.videoRequests[0].completion(item, nil)
        await drainCallbacks()
        item.setStatus(.readyToPlay)
        await drainCallbacks()
        XCTAssertEqual(loader.state, .loaded)
        loader.stop()
        item.setStatus(.failed)
        await drainCallbacks()
        XCTAssertEqual(loader.state, .cancelled)
        XCTAssertNil(loader.player)
    }

    func testRVWFIX1006PhotoCloudDownloadStaysExplicitAndCompletesCurrentRequest() async {
        let requests = ControlledPhotoManager()
        let loader = PhotoLibraryImageLoader(imageManager: requests)
        let asset = AlbumTestAsset(identifier: "cloud-photo")
        let size = CGSize(width: 100, height: 100)
        loader.load(asset, targetSize: size)
        XCTAssertFalse(requests.imageRequests[0].options.isNetworkAccessAllowed)
        requests.imageRequests[0].completion(nil, [PHImageResultIsInCloudKey: true])
        await drainCallbacks()
        XCTAssertEqual(loader.state, .requiresDownload)
        loader.load(asset, targetSize: size, allowNetwork: true)
        let request = requests.imageRequests[1]
        XCTAssertTrue(request.options.isNetworkAccessAllowed)
        XCTAssertEqual(request.options.version, .current)
        var stop: ObjCBool = false
        request.options.progressHandler?(0.75, nil, &stop, nil)
        await drainCallbacks()
        XCTAssertEqual(loader.state, .downloading(progress: 0.75))
        loader.load(asset, targetSize: size, allowNetwork: true)
        XCTAssertEqual(requests.imageRequests.count, 2)
        let image = UIImage()
        request.completion(image, [PHImageResultIsDegradedKey: false])
        await drainCallbacks()
        XCTAssertEqual(loader.state, .loaded)
        XCTAssertTrue(loader.image === image)
        XCTAssertTrue(requests.cancelledRequests.isEmpty)
        loader.cancel()
    }

    func testRVWFIX1006ReplacedPhotoRejectsOldImageAndProgress() async {
        let requests = ControlledPhotoManager()
        let loader = PhotoLibraryImageLoader(imageManager: requests)
        let size = CGSize(width: 100, height: 100)
        loader.load(AlbumTestAsset(identifier: "old-photo"), targetSize: size, allowNetwork: true)
        let old = requests.imageRequests[0]
        loader.load(AlbumTestAsset(identifier: "new-photo"), targetSize: size)
        old.completion(UIImage(), nil)
        var stop: ObjCBool = false
        old.options.progressHandler?(0.9, nil, &stop, nil)
        await drainCallbacks()
        XCTAssertEqual(loader.state, .preparing)
        XCTAssertNil(loader.image)
        XCTAssertEqual(requests.cancelledRequests, [1])
        loader.cancel()
        requests.imageRequests[1].completion(UIImage(), nil)
        await drainCallbacks()
        XCTAssertEqual(loader.state, .cancelled)
        XCTAssertNil(loader.image)
    }

    /// CINALB1006: read-only real Photos playback, not a generated movie fixture.
    /// Compare both high-quality/current paths and retain a decoded playback frame.
    func testPhysicalPhotosPlaybackReadinessAndLegacyTiming() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALBUM_PLAYBACK"] == "1")
        #if targetEnvironment(simulator)
        throw XCTSkip("Requires existing physical-device Photos videos")
        #endif
        let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(access == .authorized || access == .limited, "Existing Photos permission is required")
        let assets = await Task.detached {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = 16
            let fetched = PHAsset.fetchAssets(with: .video, options: options)
            return (0..<fetched.count).map { fetched.object(at: $0) }.filter {
                PHAssetResource.assetResources(for: $0).contains { $0.originalFilename.lowercased().hasPrefix("shotguide-") }
            }
        }.value
        XCTAssertFalse(assets.isEmpty, "Real ShotGuide videos must be available; no synthetic replacement")
        var report: [[String: Any]] = []
        for (index, asset) in assets.prefix(3).enumerated() {
            var legacySeconds = 0.0
            // Alternate order to expose cache/order bias, rather than claiming
            // warm new-path timings always beat a cold old-path request.
            if index.isMultiple(of: 2) { legacySeconds = try await legacyReadySeconds(asset) }
            let loader = PhotoLibraryVideoLoader(playbackCoordinator: .init())
            let started = ProcessInfo.processInfo.systemUptime
            loader.load(asset)
            while loader.state.isLoading && ProcessInfo.processInfo.systemUptime - started < 15 {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertEqual(loader.state, .loaded, "Local high-quality/current playback must become ready")
            let readySeconds = ProcessInfo.processInfo.systemUptime - started
            let player = try XCTUnwrap(loader.player)
            let item = try XCTUnwrap(player.currentItem)
            let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            item.add(output)
            var pixelBuffer: CVPixelBuffer?
            let decodeStarted = ProcessInfo.processInfo.systemUptime
            while pixelBuffer == nil && ProcessInfo.processInfo.systemUptime - decodeStarted < 5 {
                try await Task.sleep(for: .milliseconds(30))
                pixelBuffer = output.copyPixelBuffer(forItemTime: player.currentTime(), itemTimeForDisplay: nil)
            }
            let pixels = try XCTUnwrap(pixelBuffer, "The requested Photos item must actually decode during playback")
            let videoTracks = try await item.asset.loadTracks(withMediaType: .video)
            let audioTracks = try await item.asset.loadTracks(withMediaType: .audio)
            let metadata = try await item.asset.load(.metadata)
            var captureMode = "unknown"
            for entry in metadata where entry.identifier?.rawValue == "mdta/com.taption.shotguide.capture" {
                if let value = try await entry.load(.stringValue) {
                    // Report only mode/effect facts, never location or raw metadata.
                    if let fields = try? JSONSerialization.jsonObject(with: Data(value.utf8)) as? [String: Any] {
                        captureMode = (fields["mode"] as? String) ?? "unknown"
                    }
                }
            }
            let ci = CIImage(cvPixelBuffer: pixels)
            let scale = min(1, 960 / max(ci.extent.width, ci.extent.height))
            if let frame = CIContext().createCGImage(ci.transformed(by: .init(scaleX: scale, y: scale)),
                                                     from: ci.extent.applying(.init(scaleX: scale, y: scale))) {
                let attachment = XCTAttachment(image: UIImage(cgImage: frame))
                attachment.name = "CINALB1006-photos-playback-\(index)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
            report.append([
                "index": index, "creation_date": asset.creationDate.map { ISO8601DateFormatter().string(from: $0) } ?? "unknown",
                "duration": asset.duration, "photos_width": asset.pixelWidth, "photos_height": asset.pixelHeight,
                "decoded_width": CVPixelBufferGetWidth(pixels), "decoded_height": CVPixelBufferGetHeight(pixels),
                "native_cinematic": asset.mediaSubtypes.contains(.videoCinematic), "capture_mode": captureMode,
                "player_item_ready_seconds": readySeconds, "legacy_avasset_ready_seconds": legacySeconds,
                "video_tracks": videoTracks.count, "audio_tracks": audioTracks.count,
                "video_composition": item.videoComposition != nil, "audio_mix": item.audioMix != nil,
                "network_allowed": false, "version": "current", "quality": "high"
            ])
            item.remove(output)
            loader.stop()
            if !index.isMultiple(of: 2) {
                legacySeconds = try await legacyReadySeconds(asset)
                report[report.count - 1]["legacy_avasset_ready_seconds"] = legacySeconds
            }
        }
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: [
            "videos": report, "photos_written": false, "photos_deleted": false,
            "cloud_download": false, "new_capture": false, "timing_is_cache_order_sensitive": true
        ], options: [.prettyPrinted, .sortedKeys]), uniformTypeIdentifier: "public.json")
        attachment.name = "CINALB1006-physical-album-playback"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertFalse(report.isEmpty)
    }

    private func legacyReadySeconds(_ asset: PHAsset) async throws -> Double {
        let start = ProcessInfo.processInfo.systemUptime
        let options = PHVideoRequestOptions()
        options.version = .current
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = false
        let avAsset: AVAsset = try await withCheckedThrowingContinuation { continuation in
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { asset, _, info in
                if let asset { continuation.resume(returning: asset) }
                else { continuation.resume(throwing: (info?[PHImageErrorKey] as? Error) ?? NSError(domain: "CINALB1006", code: 2)) }
            }
        }
        let item = AVPlayerItem(asset: avAsset)
        let player = AVPlayer(playerItem: item)
        player.play()
        while item.status == .unknown && ProcessInfo.processInfo.systemUptime - start < 15 {
            try await Task.sleep(for: .milliseconds(10))
        }
        player.pause()
        XCTAssertEqual(item.status, .readyToPlay)
        return ProcessInfo.processInfo.systemUptime - start
    }

    func testPhysicalCinematicPhotosPlayback() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALBUM_PLAYBACK"] == "1")
        #if targetEnvironment(simulator)
        throw XCTSkip("Requires existing physical-device Cinematic capture")
        #endif
        let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(access == .authorized || access == .limited)
        let candidates = await Task.detached {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = 96
            let fetch = PHAsset.fetchAssets(with: .video, options: options)
            return (0..<fetch.count).map { fetch.object(at: $0) }.filter {
                PHAssetResource.assetResources(for: $0).contains { $0.originalFilename.lowercased().hasPrefix("shotguide-") }
            }
        }.value
        var cinematic: PHAsset?
        var inspected = 0
        for candidate in candidates {
            inspected += 1
            if candidate.mediaSubtypes.contains(.videoCinematic) { cinematic = candidate; break }
            // Metadata identification only: do not ask Photos to render edits
            // while searching, and never download/copy an offloaded original.
            let options = PHVideoRequestOptions()
            options.version = .original
            options.isNetworkAccessAllowed = false
            let original: AVAsset? = await withCheckedContinuation { continuation in
                PHImageManager.default().requestAVAsset(forVideo: candidate, options: options) { asset, _, _ in
                    continuation.resume(returning: asset)
                }
            }
            guard let original, let entries = try? await original.load(.metadata) else { continue }
            for entry in entries where entry.identifier?.rawValue == "mdta/com.taption.shotguide.capture" {
                guard let value = try? await entry.load(.stringValue),
                      let fields = try? JSONSerialization.jsonObject(with: Data(value.utf8)) as? [String: Any],
                      fields["mode"] as? String == "cinematic" else { continue }
                cinematic = candidate
                break
            }
            if cinematic != nil { break }
        }
        guard let cinematic else {
            let missing = XCTAttachment(string: "CINALB1006: inspected \(inspected) local ShotGuide candidates; no Cinematic sample found. No capture/write/delete/download.")
            missing.name = "CINALB1006-cinematic-sample-search"
            missing.lifetime = .keepAlways
            add(missing)
            throw XCTSkip("No existing ShotGuide Cinematic sample in the bounded recent window")
        }
        let loader = PhotoLibraryVideoLoader(playbackCoordinator: .init())
        defer { loader.stop() }
        let start = ProcessInfo.processInfo.systemUptime
        loader.load(cinematic)
        while loader.state.isLoading && ProcessInfo.processInfo.systemUptime - start < 20 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(loader.state, .loaded, "Actual Cinematic/current playback must prepare locally")
        let readySeconds = ProcessInfo.processInfo.systemUptime - start
        let player = try XCTUnwrap(loader.player)
        let item = try XCTUnwrap(player.currentItem)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        item.add(output)
        defer { item.remove(output) }
        var buffer: CVPixelBuffer?
        let decodeStart = ProcessInfo.processInfo.systemUptime
        while buffer == nil && ProcessInfo.processInfo.systemUptime - decodeStart < 5 {
            try await Task.sleep(for: .milliseconds(30))
            buffer = output.copyPixelBuffer(forItemTime: player.currentTime(), itemTimeForDisplay: nil)
        }
        let pixels = try XCTUnwrap(buffer, "Actual Cinematic playback must decode a frame")
        let frame = CIImage(cvPixelBuffer: pixels)
        let scale = min(1, 960 / max(frame.extent.width, frame.extent.height))
        if let cg = CIContext().createCGImage(frame.transformed(by: .init(scaleX: scale, y: scale)),
                                             from: frame.extent.applying(.init(scaleX: scale, y: scale))) {
            let image = XCTAttachment(image: UIImage(cgImage: cg))
            image.name = "CINALB1006-cinematic-current-playback"
            image.lifetime = .keepAlways
            add(image)
        }
        let report: [String: Any] = [
            "candidates_inspected": inspected, "native_cinematic": cinematic.mediaSubtypes.contains(.videoCinematic),
            "capture_mode": "cinematic", "request_ready_seconds": readySeconds,
            "decoded_width": CVPixelBufferGetWidth(pixels), "decoded_height": CVPixelBufferGetHeight(pixels),
            "photos_width": cinematic.pixelWidth, "photos_height": cinematic.pixelHeight,
            "video_composition": item.videoComposition != nil, "audio_mix": item.audioMix != nil,
            "version": "current", "quality": "high", "cloud_download": false,
            "photos_written": false, "photos_deleted": false, "new_capture": false
        ]
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]),
                                       uniformTypeIdentifier: "public.json")
        attachment.name = "CINALB1006-cinematic-playback-readback"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func drainCallbacks() async {
        for _ in 0..<5 { await Task.yield() }
    }
}

private final class AlbumTestAsset: PHAsset, @unchecked Sendable {
    let identifier: String
    init(identifier: String) { self.identifier = identifier; super.init() }
    override var localIdentifier: String { identifier }
}

// RVWFIX1006: deterministic KVO transitions without corrupting real media.
private final class ControlledAlbumPlayerItem: AVPlayerItem, @unchecked Sendable {
    private let statusLock = NSLock()
    private var controlledStatus = AVPlayerItem.Status.unknown

    override var status: AVPlayerItem.Status {
        statusLock.lock()
        defer { statusLock.unlock() }
        return controlledStatus
    }

    func setStatus(_ status: AVPlayerItem.Status) {
        willChangeValue(forKey: "status")
        statusLock.lock()
        controlledStatus = status
        statusLock.unlock()
        didChangeValue(forKey: "status")
    }
}

private final class ControlledPhotoManager: PHImageManager, @unchecked Sendable {
    struct VideoRequest {
        let options: PHVideoRequestOptions
        let completion: (AVPlayerItem?, [AnyHashable: Any]?) -> Void
    }
    struct ImageRequest {
        let options: PHImageRequestOptions
        let completion: (UIImage?, [AnyHashable: Any]?) -> Void
    }
    var videoRequests: [VideoRequest] = []
    var imageRequests: [ImageRequest] = []
    var posterRequests = 0
    var posterNetworkAccess: [Bool] = []
    var cancelledRequests: [PHImageRequestID] = []
    private var nextRequestID: PHImageRequestID = 0

    override func requestPlayerItem(forVideo asset: PHAsset, options: PHVideoRequestOptions?,
                                   resultHandler: @escaping (AVPlayerItem?, [AnyHashable: Any]?) -> Void) -> PHImageRequestID {
        videoRequests.append(.init(options: options ?? .init(), completion: resultHandler))
        nextRequestID += 1
        return nextRequestID
    }

    override func requestImage(for asset: PHAsset, targetSize: CGSize, contentMode: PHImageContentMode,
                               options: PHImageRequestOptions?,
                               resultHandler: @escaping (UIImage?, [AnyHashable: Any]?) -> Void) -> PHImageRequestID {
        posterRequests += 1
        posterNetworkAccess.append(options?.isNetworkAccessAllowed ?? true)
        imageRequests.append(.init(options: options ?? .init(), completion: resultHandler))
        nextRequestID += 1
        return nextRequestID
    }

    override func cancelImageRequest(_ requestID: PHImageRequestID) {
        cancelledRequests.append(requestID)
    }
}
