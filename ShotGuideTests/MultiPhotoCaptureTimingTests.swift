@preconcurrency import AVFoundation
@preconcurrency import Photos
import CameraCore
import CryptoKit
import ImageIO
import MultiPhotoModeRuntime
import UniformTypeIdentifiers
import XCTest

// MPFAST1005: opt-in, native stills only. The normal suite never takes photos.
@MainActor
final class MultiPhotoCaptureTimingTests: XCTestCase {
    func testMP4FOC1009TelephotoFirstAndSettledOriginals() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_MULTIPHOTO_PRIORITY_RUN"] == "1",
                          "Requires explicit physical capture validation")
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized)
        try XCTSkipUnless(AVCaptureMultiCamSession.isMultiCamSupported)
        let roles: [MultiCameraRole] = [.backUltraWide, .backWide, .backTelephoto]
        let service = MultiPhotoCaptureService(maxInMemoryBytes: 128 * 1024 * 1024)
        let available = Set(service.discoverCapability().devices.map(\.role))
        try XCTSkipUnless(Set(roles).isSubset(of: available), "Three physical rear sensors required")
        let events = MPFASTCaptureEventLog()
        service.eventHandler = { events.append($0, $1) }
        defer { service.clearHandlers() }
        let directory = try FileManager.default.url(for: .documentDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("MP4FOC1009/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var assets: [[String: Any]] = []
        var report: [String: Any] = ["request_id": "MP4FOC1009", "photos_written": false,
            "physical_sensor_fallback": false, "optical_acceptance": "pending"]
        func writeReport(_ status: String, error: String? = nil) throws {
            report["status"] = status
            report["events"] = events.snapshot()
            report["assets"] = assets
            if let error { report["error"] = error }
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                .write(to: directory.appendingPathComponent("report.json"), options: .atomic)
        }
        do {
            await service.setVideoRotationAngle(90, physicalOrientation: .portrait,
                usesHorizonLevelRotation: false)
            let dimensions = MultiPhotoDimensions(width: 4032, height: 3024)
            _ = try await service.preparePreview(roles: roles, requestedPhotoDimensions: dimensions)
            // Use an off-centre point so a format change that resets AF to the
            // centre cannot pass unnoticed. The raw optical scene is retained.
            try await service.focusAndExpose(role: .backTelephoto,
                atDisplayPoint: CGPoint(x: 0.35, y: 0.55))
            try await Task.sleep(for: .milliseconds(500))
            let staged = try await service.captureOriginals(roles: roles,
                preferredCaptureRole: .backTelephoto, requestedPhotoDimensions: dimensions)
            XCTAssertEqual(Set(staged.take.assets.map(\.role)), Set(roles))
            let snapshot = events.snapshot()
            let requests = snapshot.filter { $0["name"] as? String == "photo_request_begin" }
            let fields = requests.compactMap { $0["fields"] as? [String: String] }
            XCTAssertEqual(fields.count, roles.count)
            XCTAssertEqual(fields.first?["role"], MultiCameraRole.backTelephoto.rawValue)
            XCTAssertTrue(fields.allSatisfy { $0["quality"] == "2" })
            // MPFASTAF1016A: only the role the user focused must be settled; the other roles are
            // captured automatically after the short cap, and the user-focused role is submitted first.
            let focused = fields.filter { $0["role"] == MultiCameraRole.backTelephoto.rawValue }
            XCTAssertEqual(focused.count, 1)
            XCTAssertTrue(focused.allSatisfy { $0["adjusting_focus"] == "false" })
            XCTAssertTrue(focused.allSatisfy { $0["adjusting_exposure"] == "false" })
            XCTAssertFalse(snapshot.filter { $0["name"] as? String == "capture_focus_settled" }.isEmpty)
            let focusStart = try XCTUnwrap(snapshot.last(where: {
                $0["name"] as? String == "preview_focus_started"
                    && ($0["fields"] as? [String: String])?["role"] == MultiCameraRole.backTelephoto.rawValue
            })?["fields"] as? [String: String])
            let teleRequest = try XCTUnwrap(fields.first)
            for axis in ["x", "y"] {
                let expected = try XCTUnwrap(focusStart["device_" + axis].flatMap(Double.init))
                let actual = try XCTUnwrap(teleRequest["focus_point_" + axis].flatMap(Double.init))
                XCTAssertEqual(actual, expected, accuracy: 0.00001, "AF point changed during still graph setup")
            }
            for asset in staged.take.assets {
                let data = try XCTUnwrap(staged.dataByAssetID[asset.id])
                let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
                let raster = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
                let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
                let exif = properties?[kCGImagePropertyExifDictionary] as? [CFString: Any]
                let type = CGImageSourceGetType(source) as String?
                let filename = asset.role.rawValue + (type == UTType.jpeg.identifier ? ".jpg" : ".heic")
                try data.write(to: directory.appendingPathComponent(filename), options: .atomic)
                assets.append(["role": asset.role.rawValue, "filename": filename,
                    "width": raster.width, "height": raster.height, "bytes": data.count,
                    "exposure_seconds": exif?[kCGImagePropertyExifExposureTime] ?? "unknown",
                    "iso": exif?[kCGImagePropertyExifISOSpeedRatings] ?? "unknown",
                    "focal_length_mm": exif?[kCGImagePropertyExifFocalLength] ?? "unknown",
                    "capture_timestamp_ns": asset.captureTimestamp.nanoseconds])
            }
            try await service.stop()
            try writeReport("completed")
        } catch {
            try? await service.stop()
            try writeReport("failed", error: error.localizedDescription)
            throw error
        }
    }

    func testRearThreeNativeCaptureTimingAndSavedOriginals() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let label = environment["SHOTGUIDE_MULTIPHOTO_TIMING_RUN"] else {
            throw XCTSkip("Requires an explicit physical timing run")
        }
        guard ["baseline", "optimized", "final"].contains(label) else {
            throw XCTSkip("Physical timing fixture is not enabled")
        }
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized)
        try XCTSkipUnless(AVCaptureMultiCamSession.isMultiCamSupported)
        let savePhotos = environment["SHOTGUIDE_MULTIPHOTO_TIMING_SAVE"] == "1"
        if savePhotos {
            let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            try XCTSkipUnless(access == .authorized || access == .limited,
                              "Existing Photos access required; no implicit permission request")
        }
        let runID = UUID().uuidString
        let directory = try FileManager.default.url(for: .documentDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("MPFAST1005/\(label)-\(runID)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let roles: [MultiCameraRole] = [.backUltraWide, .backWide, .backTelephoto]
        let dimensions = MultiPhotoDimensions(width: 4032, height: 3024)
        let events = MPFASTCaptureEventLog()
        let service = MultiPhotoCaptureService(maxInMemoryBytes: 128 * 1024 * 1024)
        service.eventHandler = { name, fields in events.append(name, fields) }
        defer { service.clearHandlers() }
        await service.setVideoRotationAngle(90, physicalOrientation: .portrait,
                                           usesHorizonLevelRotation: false)
        var runs: [[String: Any]] = []
        var saved: [[String: Any]] = []
        func writeReport(_ status: String, error: String? = nil) throws {
            var report: [String: Any] = ["request_id": "MPFAST1005", "label": label,
                "run_id": runID, "status": status, "runs": runs, "saved_originals": saved,
                "events": events.snapshot(), "native_capture": true,
                "photos_written": savePhotos, "requested_dimensions": "4032x3024",
                "quality_changed": false, "storage": directory.path]
            if let error { report["error"] = error }
            let data = try JSONSerialization.data(withJSONObject: report,
                                                  options: [.prettyPrinted, .sortedKeys])
            try data.write(to: directory.appendingPathComponent("readback.json"), options: .atomic)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: UTType.json.identifier)
            attachment.name = "MPFAST1005-\(label)-readback"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        try writeReport("started")
        do {
            for index in 0..<3 {
                let preparationStart = ProcessInfo.processInfo.systemUptime
                _ = try await service.preparePreview(roles: roles, previewCyclingEnabled: false,
                    requestedPhotoDimensions: dimensions, maximumPhotoPixelCount: 12_192_768)
                let preparationSeconds = ProcessInfo.processInfo.systemUptime - preparationStart
                let start = ProcessInfo.processInfo.systemUptime
                let staged = try await service.captureOriginals(roles: roles,
                    requestedPhotoDimensions: dimensions, maximumPhotoPixelCount: 12_192_768)
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                XCTAssertEqual(Set(staged.take.assets.map(\.role)), Set(roles))
                XCTAssertEqual(staged.take.assets.count, roles.count)
                let timestamps = staged.take.assets.map { $0.captureTimestamp.nanoseconds }
                let skewMS = Double((timestamps.max() ?? 0) - (timestamps.min() ?? 0)) / 1_000_000
                var assets: [[String: Any]] = []
                for asset in staged.take.assets {
                    let data = try XCTUnwrap(staged.dataByAssetID[asset.id])
                    let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
                    let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                        as? [CFString: Any])
                    let raster = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
                    XCTAssertEqual(raster.width * raster.height, dimensions.width * dimensions.height)
                    let uti = try XCTUnwrap(CGImageSourceGetType(source)) as String
                    let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
                    let filename = "MPFAST1005-\(runID)-\(asset.role.rawValue)-native.jpg"
                    assets.append(["role": asset.role.rawValue, "device_id": asset.deviceID,
                        "width": raster.width, "height": raster.height, "uti": uti,
                        "bytes": data.count, "sha256": Self.sha256(data),
                        "capture_timestamp_ns": asset.captureTimestamp.nanoseconds,
                        "processing_callback_timestamp_ns": asset.hostTimestamp.nanoseconds,
                        "exposure_seconds": exif?[kCGImagePropertyExifExposureTime] ?? "unknown"])
                    if index == 2 {
                        try data.write(to: directory.appendingPathComponent(filename), options: .atomic)
                        if savePhotos {
                            let identifier = try await saveOriginal(data, filename: filename)
                            let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil)
                            let photo = try XCTUnwrap(fetched.firstObject)
                            let resource = try XCTUnwrap(PHAssetResource.assetResources(for: photo)
                                .first { $0.type == .photo })
                            let savedURL = directory.appendingPathComponent("photos-\(asset.role.rawValue).jpg")
                            try await export(resource, to: savedURL)
                            let persisted = try Data(contentsOf: savedURL)
                            // PhotoKit may rewrite APP/EXIF metadata. Compare the
                            // full JPEG image coding data, not its metadata bytes.
                            let pixelsPreserved = try Self.jpegImagePayload(persisted) == Self.jpegImagePayload(data)
                            XCTAssertTrue(pixelsPreserved)
                            let savedSource = try XCTUnwrap(CGImageSourceCreateWithData(persisted as CFData, nil))
                            let savedRaster = try XCTUnwrap(CGImageSourceCreateImageAtIndex(savedSource, 0, nil))
                            XCTAssertEqual(savedRaster.width, raster.width)
                            XCTAssertEqual(savedRaster.height, raster.height)
                            saved.append(["role": asset.role.rawValue, "local_identifier": identifier,
                                "original_filename": resource.originalFilename,
                                "bytes": persisted.count, "sha256": Self.sha256(persisted),
                                "native_bytes_preserved": persisted == data,
                                "encoded_image_data_preserved": pixelsPreserved])
                        }
                    }
                }
                runs.append(["iteration": index + 1, "capture_seconds": elapsed,
                    "preview_preparation_seconds": preparationSeconds, "exposure_skew_ms": skewMS,
                    "exact_simultaneous": staged.take.plan.isExactSimultaneous,
                    "plan_kind": staged.take.plan.kind.rawValue,
                    "phases": staged.take.plan.phases.map { $0.roles.map(\.rawValue) },
                    "assets": assets])
                try writeReport("running")
            }
            try await service.stop()
            try writeReport("completed")
        } catch {
            try? await service.stop()
            try writeReport("failed", error: error.localizedDescription)
            throw error
        }
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func jpegImagePayload(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count >= 4, bytes[0] == 0xff, bytes[1] == 0xd8 else {
            throw NSError(domain: "MPFAST1005.JPEG", code: 1)
        }
        var offset = 2
        var image = Data()
        while offset + 4 <= bytes.count {
            guard bytes[offset] == 0xff else { throw NSError(domain: "MPFAST1005.JPEG", code: 2) }
            let marker = bytes[offset + 1]
            if marker == 0xda {
                image.append(contentsOf: bytes[offset...])
                return image
            }
            let length = Int(bytes[offset + 2]) * 256 + Int(bytes[offset + 3])
            let end = offset + length + 2
            guard length >= 2, end <= bytes.count else {
                throw NSError(domain: "MPFAST1005.JPEG", code: 3)
            }
            if !(0xe0...0xef).contains(marker), marker != 0xfe {
                image.append(contentsOf: bytes[offset..<end])
            }
            offset = end
        }
        throw NSError(domain: "MPFAST1005.JPEG", code: 4)
    }

    private func saveOriginal(_ data: Data, filename: String) async throws -> String {
        let holder = MPFASTPhotoIdentifier()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = filename
            options.uniformTypeIdentifier = UTType.jpeg.identifier
            request.addResource(with: .photo, data: data, options: options)
            holder.value = request.placeholderForCreatedAsset?.localIdentifier
        }
        return try XCTUnwrap(holder.value)
    }

    private func export(_ resource: PHAssetResource, to url: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = false
            PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
    }
}

private final class MPFASTPhotoIdentifier: @unchecked Sendable {
    var value: String?
}

private final class MPFASTCaptureEventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [[String: Any]] = []
    func append(_ name: String, _ fields: [String: String]) {
        lock.lock()
        defer { lock.unlock() }
        entries.append(["name": name, "fields": fields,
                        "host_seconds": ProcessInfo.processInfo.systemUptime])
    }
    func snapshot() -> [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }
}
