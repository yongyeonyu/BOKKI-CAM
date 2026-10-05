@preconcurrency import Photos
import CameraMediaProcessing
import ImageIO
import UIKit
import XCTest
@testable import ShotGuide

/// PORALB1004/AIR18T1004: explicit, read-only physical capture acceptance.
/// Exports recent ShotGuide media already in Photos; never records or requests access.
final class PhysicalAlbumReadbackTests: XCTestCase {
    // PORQLT1004: user-supplied originals, local test cache only. No capture,
    // Photos writes, permissions, or cloud downloads are performed here.
    func testPORQLT1004AttachedOriginalsRenderAllLightingStyles() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["SHOTGUIDE_TEST_ATTACHED_PORTRAITS"] == "1")
        let relativePath = try XCTUnwrap(environment["SHOTGUIDE_ATTACHED_PORTRAITS_DIRECTORY"])
        XCTAssertEqual(relativePath, "Library/Caches/PORQLT1004")
        let directory = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(relativePath)
        let sources: [(String, PortraitLightingEffect)] = [
            ("7C355964-676A-439B-8838-A54E0C46721C", .natural),
            ("EC422AC2-5949-4EEE-A016-CAAF92AF1814", .studio),
            ("55AA1A36-01FC-4A1C-AD2E-EBDFA7F50120", .contour),
            ("A60E6A6E-2FC1-4237-8CAA-47088B7C5021", .stage),
            ("C3843894-8B60-491A-BF14-D03AAFF905D3", .stageMono),
            ("488AD074-BA23-4FA7-A6BC-F6604C38B38F", .highKeyMono)
        ]
        var report: [[String: Any]] = []
        for (identifier, effect) in sources {
            let original = try Data(contentsOf: directory.appendingPathComponent("ShotGuide-\(identifier)-original.HEIC"))
            let start = Date()
            let result = autoreleasepool {
                PortraitLightingRenderer.renderPortraitPhoto(imageData: original,
                    apertureFNumber: 1.4, effect: effect, intensity: 1, codec: .heif)
            }
            let elapsed = Date().timeIntervalSince(start)
            let image = try XCTUnwrap(CGImageSourceCreateWithData(result.data as CFData, nil))
            let raster = try XCTUnwrap(CGImageSourceCreateThumbnailAtIndex(image, 0,
                [kCGImageSourceCreateThumbnailFromImageAlways: true,
                 kCGImageSourceCreateThumbnailWithTransform: true,
                 kCGImageSourceThumbnailMaxPixelSize: 4032] as CFDictionary))
            XCTAssertEqual(raster.width, 3024)
            XCTAssertEqual(raster.height, 4032)
            XCTAssertTrue(result.backgroundBlurApplied, effect.rawValue)
            XCTAssertEqual(result.status.applied, effect != .natural, effect.rawValue)
            XCTAssertNil(result.status.unavailableReason, effect.rawValue)
            attach(result.data, type: "public.heic", name: "portrait-quality-\(effect.rawValue).heic")
            attachPreview(result.data, name: "portrait-quality-\(effect.rawValue)")
            report.append(["source_id": identifier, "style": effect.rawValue,
                           "width": raster.width, "height": raster.height,
                           "mask_source": result.maskSource, "render_encode_seconds": elapsed])
        }
        attachJSON(["styles": report, "photos_written": false, "new_capture": false,
                    "source": "user_attached_originals", "cloud_download": false], name: "portrait-quality-readback")
    }

    func testRecordedPortraitOriginalReprocessesAllLightingStyles() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_PORTRAIT_REPROCESS"] == "1",
                          "Requires an explicitly requested physical Portrait inspection")
        #if targetEnvironment(simulator)
        throw XCTSkip("The original must come from physical iPhone Photos")
        #endif
        let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(access == .authorized || access == .limited,
                          "Existing Photos access is required; no implicit request")
        let filename = try XCTUnwrap(ProcessInfo.processInfo.environment["SHOTGUIDE_PORTRAIT_ORIGINAL_FILENAME"])
        XCTAssertTrue(filename.hasPrefix("ShotGuide-") && filename.hasSuffix("-original.heic"))
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 48
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        var matchedAsset: PHAsset?
        var matchedResource: PHAssetResource?
        for index in 0..<assets.count {
            let asset = assets.object(at: index)
            if let resource = PHAssetResource.assetResources(for: asset).first(where: {
                $0.type == .photo && $0.originalFilename == filename
            }) {
                matchedAsset = asset
                matchedResource = resource
                break
            }
        }
        let asset = try XCTUnwrap(matchedAsset, "The exact user-captured original must be local")
        let resource = try XCTUnwrap(matchedResource)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PortraitReprocess-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let originalURL = directory.appendingPathComponent("original.heic")
        try await copy(resource, to: originalURL)
        let original = try Data(contentsOf: originalURL)
        attachPreview(original, name: "portrait-reprocess-original")
        var results: [[String: Any]] = []
        for effect in PortraitLightingEffect.allCases {
            let started = Date()
            let result = autoreleasepool {
                PortraitLightingRenderer.renderPortraitPhoto(
                    imageData: original, apertureFNumber: 1.4, effect: effect, intensity: 1, codec: .heif
                )
            }
            let elapsed = Date().timeIntervalSince(started)
            let imageSource = try XCTUnwrap(CGImageSourceCreateWithData(result.data as CFData, nil))
            let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [String: Any] ?? [:]
            let width = properties[kCGImagePropertyPixelWidth as String] as? Int ?? 0
            let height = properties[kCGImagePropertyPixelHeight as String] as? Int ?? 0
            XCTAssertEqual(width, asset.pixelWidth, effect.rawValue)
            XCTAssertEqual(height, asset.pixelHeight, effect.rawValue)
            XCTAssertTrue(result.backgroundBlurApplied, effect.rawValue)
            XCTAssertEqual(result.status.applied, effect != .natural, effect.rawValue)
            XCTAssertNil(result.status.unavailableReason, effect.rawValue)
            results.append(["effect": effect.rawValue, "width": width, "height": height,
                            "lighting_applied": result.status.applied,
                            "background_blur_applied": result.backgroundBlurApplied,
                            "mask_source": result.maskSource, "render_encode_seconds": elapsed])
            attach(result.data, type: "public.heic", name: "portrait-reprocess-\(effect.rawValue).heic")
            attachPreview(result.data, name: "portrait-reprocess-\(effect.rawValue)")
        }
        attachJSON(["source_filename": filename, "cloud_download": false,
                    "photos_written": false, "styles": results], name: "portrait-reprocess-readback")
        // These assertions check the real codec/mask/geometry path. The attached
        // pixels still require visual inspection; this is not a Photos save test.
    }

    func testRecentPortraitPhotosAndAirPodsVideoReadback() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALBUM_READBACK"] == "1",
                          "Requires a user-requested physical album inspection")
        #if targetEnvironment(simulator)
        throw XCTSkip("Physical Photos acceptance requires an iPhone")
        #endif
        let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(access == .authorized || access == .limited,
                          "Existing Photos read access is required; no implicit permission request")
        let formatter = ISO8601DateFormatter()
        let cutoff = try XCTUnwrap(ProcessInfo.processInfo.environment["SHOTGUIDE_ALBUM_VIDEO_AFTER"]
            .flatMap { formatter.date(from: $0) })
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhysicalAlbumReadback-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var report: [String: Any] = ["video_after": formatter.string(from: cutoff), "cloud_download": false]
        defer { attachJSON(report, name: "physical-album-readback") }

        CameraDiagnostics.shared.flush()
        let log = try FileHandle(forReadingFrom: CameraDiagnostics.shared.logURL)
        defer { try? log.close() }
        let length = try log.seekToEnd()
        let offset = length > 2_097_152 ? length - 2_097_152 : 0
        try log.seek(toOffset: offset)
        var tail = try log.read(upToCount: Int(min(length, 2_097_152))) ?? Data()
        if offset > 0, let newline = tail.firstIndex(of: 10) {
            tail = Data(tail.suffix(from: tail.index(after: newline)))
        }
        attach(CameraPrivacySanitizer.sanitizedDiagnosticLogData(tail),
               type: "public.plain-text", name: "physical-capture-diagnostics.jsonl")

        let photoOptions = PHFetchOptions()
        photoOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        photoOptions.fetchLimit = 48
        let photos = PHAsset.fetchAssets(with: .image, options: photoOptions)
        var photoReports: [[String: Any]] = []
        for index in 0..<photos.count where photoReports.count < 24 {
            let asset = photos.object(at: index)
            guard let resource = PHAssetResource.assetResources(for: asset).first(where: {
                $0.type == .photo && $0.originalFilename.lowercased().hasPrefix("shotguide-")
            }) else { continue }
            let number = photoReports.count
            let file = directory.appendingPathComponent("portrait-\(number).\(fileExtension(resource))")
            try await copy(resource, to: file)
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]
            let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
            let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
            let comment = exif[kCGImagePropertyExifUserComment as String] as? String ?? ""
            let fields = comment.split(separator: ";").filter {
                $0.hasPrefix("portrait") || $0.hasPrefix("mode=") || $0.hasPrefix("softwareAperture")
            }.map(String.init)
            var item = assetFields(asset, formatter: formatter)
            item["index"] = number
            item["filename"] = resource.originalFilename
            item["software"] = tiff[kCGImagePropertyTIFFSoftware as String] as? String ?? "unknown"
            item["portrait_fields"] = fields
            photoReports.append(item)
            addFile(file, name: "portrait-\(number)-original")
            if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600
            ] as CFDictionary) {
                let attachment = XCTAttachment(image: UIImage(cgImage: image))
                attachment.name = "portrait-\(number)-oriented-preview"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
        report["photos"] = photoReports

        let videoOptions = PHFetchOptions()
        videoOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        videoOptions.predicate = NSPredicate(format: "creationDate >= %@", cutoff as NSDate)
        videoOptions.fetchLimit = 6
        let videos = PHAsset.fetchAssets(with: .video, options: videoOptions)
        var videoReports: [[String: Any]] = []
        for index in 0..<videos.count where videoReports.count < 3 {
            let asset = videos.object(at: index)
            guard let resource = PHAssetResource.assetResources(for: asset).first(where: {
                $0.type == .video && $0.originalFilename.lowercased().hasPrefix("shotguide-")
            }) else { continue }
            let number = videoReports.count
            let file = directory.appendingPathComponent("airpods-video-\(number).\(fileExtension(resource))")
            try await copy(resource, to: file)
            var item = assetFields(asset, formatter: formatter)
            item["index"] = number
            item["filename"] = resource.originalFilename
            item["duration"] = asset.duration
            videoReports.append(item)
            addFile(file, name: "airpods-video-\(number)")
        }
        report["videos"] = videoReports

        let support = try FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: false)
        let takeRoot = support.appendingPathComponent("ShotGuide/AirPodsTakes", isDirectory: true)
        let children = (try? FileManager.default.contentsOfDirectory(at: takeRoot,
            includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var takeReports: [[String: Any]] = []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for child in children {
            let journal = child.appendingPathComponent("airpods-audio-take.json")
            guard let data = try? Data(contentsOf: journal),
                  let take = try? decoder.decode(AirPodsTrackRecorder.AirPodsAudioTake.self, from: data),
                  take.createdAt >= cutoff else { continue }
            takeReports.append([
                "created_at": formatter.string(from: take.createdAt), "mode": take.mode.rawValue,
                "failure": take.failure ?? "none", "finished": take.finishedAt != nil,
                "tracks": take.tracks.map { track in
                    ["role": track.role.rawValue, "segments": track.segments.map {
                        ["frames": $0.frameCount, "sample_rate": $0.sampleRate,
                         "seconds": Double($0.frameCount) / $0.sampleRate] as [String: Any]
                    }] as [String: Any]
                }
            ])
        }
        report["airpods_takes"] = takeReports
        XCTAssertFalse(photoReports.isEmpty, "Recent ShotGuide photos must be readable")
        XCTAssertFalse(videoReports.isEmpty, "The requested manual video must be present in Photos")
    }

    private func copy(_ resource: PHAssetResource, to url: URL) async throws {
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
    }

    private func fileExtension(_ resource: PHAssetResource) -> String {
        let value = URL(fileURLWithPath: resource.originalFilename).pathExtension.lowercased()
        return ["heic", "heif", "jpg", "jpeg", "png", "dng", "mov", "mp4"].contains(value) ? value : "data"
    }

    private func assetFields(_ asset: PHAsset, formatter: ISO8601DateFormatter) -> [String: Any] {
        ["created_at": asset.creationDate.map(formatter.string) ?? "unknown",
         "width": asset.pixelWidth, "height": asset.pixelHeight]
    }

    private func attach(_ data: Data, type: String, name: String) {
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: type)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func attachJSON(_ fields: [String: Any], name: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: fields, options: [.prettyPrinted, .sortedKeys]) else { return }
        attach(data, type: "public.json", name: name)
    }

    private func addFile(_ url: URL, name: String) {
        let attachment = XCTAttachment(contentsOfFile: url)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func attachPreview(_ data: Data, name: String) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600
              ] as CFDictionary) else {
            XCTFail("Cannot decode the physical Portrait image: \(name)")
            return
        }
        let attachment = XCTAttachment(image: UIImage(cgImage: image))
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
