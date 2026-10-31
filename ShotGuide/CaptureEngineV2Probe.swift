import AVFoundation
import CameraContracts
import CaptureEngine
import Foundation
import Photos

/// ENGV2PRB01: on-device A/B probe for ARCHHW1031 P2 (DEVCTL1030). `-CaptureEngineV2Probe`
/// runs the same script with the engine on (`-CaptureEngineV2`) or off, in one build:
///
/// 1. launch → first ready preview (`start_to_ready_ms`, from process start),
/// 2. `-CaptureEngineV2ProbeSwitches n` (default 10) Photo↔Video changes, each timed from
///    `setMode` to the controller's ready state (`mode_ready_ms`),
/// 3. engine on only: 60 s of Video-mode frame timestamps (median/p95 gap), one photo and
///    one 5 s movie saved through the Photos importer and read back from the library.
///
/// Results: `Documents/ENGV2/<arm>-<run>/measurements.json`.
enum CaptureEngineV2Probe {
    static let argument = "-CaptureEngineV2Probe"

    /// The engine adds a video-data output only while the probe measures frames.
    static var measuresFrames: Bool {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        ProcessInfo.processInfo.arguments.contains(argument)
        #else
        false
        #endif
    }
}

#if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
extension CaptureEngineV2Probe {
    @MainActor private static var started = false

    @MainActor static func startIfRequested(camera: CameraCaptureController) {
        guard ProcessInfo.processInfo.arguments.contains(argument), !started else { return }
        started = true
        Task { @MainActor in await Run(camera: camera).run() }
    }

    @MainActor private final class Run {
        let camera: CameraCaptureController
        let arm = CaptureEngineV2Host.shared.isSelected ? "v2" : "v1"
        let runID = String(UUID().uuidString.prefix(8))
        var rows: [[String: String]] = []
        var errors: [String] = []

        init(camera: CameraCaptureController) { self.camera = camera }

        var directory: URL {
            FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("ENGV2/\(arm)-\(runID)", isDirectory: true)
        }

        func ready(_ mode: CameraMode) -> Bool {
            camera.accessState == .ready && !camera.isModeTransitioning && camera.settings.mode == mode
                && (!CaptureEngineV2Host.shared.isActive || CaptureEngineV2Host.shared.isSettled)
        }

        func wait(_ label: String, timeout: Double = 20, _ condition: () -> Bool) async throws -> Double {
            let start = ProcessInfo.processInfo.systemUptime
            while ProcessInfo.processInfo.systemUptime - start < timeout {
                if condition() { return (ProcessInfo.processInfo.systemUptime - start) * 1_000 }
                try await Task.sleep(for: .milliseconds(5))
            }
            throw NSError(domain: "ENGV2PRB01.timeout.\(label)", code: 1)
        }

        func run() async {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let first = camera.settings.mode
                _ = try await wait("initial", timeout: 60) { ready(first) && camera.settings.singleCameraMode == first }
                rows.append(["metric": "start_to_ready", "mode": first.rawValue,
                             "ms": String(format: "%.1f", CaptureEngineV2Probe.millisecondsSinceProcessStart())])
                try await Task.sleep(for: .seconds(2))
                let switches = Int(CaptureEngineV2Probe.value(after: "-CaptureEngineV2ProbeSwitches") ?? "") ?? 10
                for index in 0..<switches {
                    let target: CameraMode = camera.settings.mode == .photo ? .video : .photo
                    let begin = ProcessInfo.processInfo.systemUptime
                    camera.setMode(target)
                    let ms = try await wait("mode_\(index)") { ready(target) }
                    rows.append(["metric": "mode_ready", "iteration": String(index), "to": target.rawValue,
                                 "ms": String(format: "%.1f", ms), "begin_uptime": String(begin)])
                    try await Task.sleep(for: .milliseconds(800))
                }
                if arm == "v2" { try await engineCaptureChecks() }
            } catch {
                errors.append(String(describing: error))
            }
            save()
        }

        func engineCaptureChecks() async throws {
            let host = CaptureEngineV2Host.shared
            guard host.isActive else { throw NSError(domain: "ENGV2PRB01.handedBack", code: 1) }
            // Frames: Video mode, 60 s, presentation-timestamp gaps from the bus.
            if camera.settings.mode != .video { camera.setMode(.video); _ = try await wait("video") { ready(.video) } }
            let stamps = TimestampSink()
            host.engine.frameBus.register(FrameConsumerDemand(id: "engv2-probe", minimumIntervalSeconds: 0, retainsBeyondCallback: false)) { frame in
                stamps.add(frame.timestampSeconds)
            }
            let seconds = Double(CaptureEngineV2Probe.value(after: "-CaptureEngineV2ProbeFrameSeconds") ?? "") ?? 60
            let thermalBefore = ProcessInfo.processInfo.thermalState.rawValue
            try await Task.sleep(for: .seconds(seconds))
            host.engine.frameBus.unregister("engv2-probe")
            let all = stamps.values
            if let summary = FrameIntervalSummary.of(timestamps: all) {
                let expected = 1_000 / max(camera.settings.frameRate, 1)
                let late = zip(all, all.dropFirst()).filter { ($0.1 - $0.0) * 1_000 > expected * 1.5 }.count
                rows.append(["metric": "preview_frames", "mode": "video", "seconds": String(seconds),
                             "frames": String(all.count), "median_ms": String(format: "%.2f", summary.medianMilliseconds),
                             "p95_ms": String(format: "%.2f", summary.p95Milliseconds),
                             "max_ms": String(format: "%.2f", summary.maxMilliseconds),
                             "gaps_over_1_5x": String(late), "expected_ms": String(format: "%.2f", expected),
                             "thermal_before": String(thermalBefore),
                             "thermal_after": String(ProcessInfo.processInfo.thermalState.rawValue),
                             "bus_copies": String(host.engine.frameBus.statistics.copies)])
            } else {
                errors.append("no_frames")
            }

            // Movie: 5 s in Video mode, then the saved copy.
            let movieURL = FileManager.default.temporaryDirectory.appendingPathComponent("engv2-\(runID).mov")
            let recordBegan = Date()
            try await host.engine.startRecording(to: movieURL)
            try await Task.sleep(for: .seconds(5))
            let recorded = try await host.engine.stopRecording()
            var movieRow = try await CaptureEngineV2Probe.describeMovie(recorded)
            let videosBefore = PHAsset.fetchAssets(with: .video, options: nil).count
            let saved = try await host.photoImporter.saveVideoToLibrary(recorded, metadataSnapshot: nil)
            movieRow["metric"] = "video_saved"
            movieRow["saved"] = String(saved)
            movieRow["library_video_count_delta"] = String(PHAsset.fetchAssets(with: .video, options: nil).count - videosBefore)
            movieRow.merge(CaptureEngineV2Probe.latestAsset(.video, since: recordBegan)) { $1 }
            rows.append(movieRow)

            // Photo: Photo mode, one shot, staged and committed, then the saved copy.
            camera.setMode(.photo)
            _ = try await wait("photo") { ready(.photo) }
            try await Task.sleep(for: .seconds(1))
            let codec: AVVideoCodecType = camera.settings.photoCodec == .jpeg ? .jpeg : .hevc
            let photo = try await host.engine.capturePhoto(CaptureEngine.PhotoOptions(codec: codec))
            let handle = try await host.photoImporter.stagePhotoToLibrary(photo.data, pairedVideoURL: nil,
                                                                          isDeferredProxy: false, metadataSnapshot: nil)
            let identifier = try await host.photoImporter.commitPhotoSave(handle)
            var photoRow = ["metric": "photo_saved", "bytes": String(photo.data.count),
                            "requested": "\(camera.settings.photoResolution.width)x\(camera.settings.photoResolution.height)",
                            "engine_max_photo": photo.dimensions.description,
                            "shutter_to_data_ms": String(format: "%.1f", photo.shutterToDataMilliseconds)]
            photoRow.merge(CaptureEngineV2Probe.asset(identifier)) { $1 }
            rows.append(photoRow)
        }

        func save() {
            var environment = CameraPerformanceProbe.environment()
            environment["arm"] = arm
            environment["arguments"] = ProcessInfo.processInfo.arguments.dropFirst().joined(separator: " ")
            environment["handed_back"] = String(CaptureEngineV2Host.shared.handedBack)
            let payload: [String: Any] = ["request": "ENGV2PRB01", "run": runID, "environment": environment,
                                          "rows": rows, "errors": errors]
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: directory.appendingPathComponent("measurements.json"), options: .atomic)
            }
            CameraDiagnostics.shared.record("engine_v2_probe_finished", fields: [
                "arm": arm, "run": runID, "rows": String(rows.count), "errors": errors.joined(separator: ";")
            ])
        }
    }

    final class TimestampSink: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [Double] = []
        func add(_ value: Double) { lock.withLock { stored.append(value) } }
        var values: [Double] { lock.withLock { stored } }
    }

    static func value(after flag: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    static func millisecondsSinceProcessStart() -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return -1 }
        let start = info.kp_proc.p_un.__p_starttime
        let started = Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
        return (Date().timeIntervalSince1970 - started) * 1_000
    }

    static func describeMovie(_ url: URL) async throws -> [String: String] {
        let asset = AVURLAsset(url: url)
        var row: [String: String] = ["duration_s": String(format: "%.3f", try await asset.load(.duration).seconds)]
        if let video = try await asset.loadTracks(withMediaType: .video).first {
            let size = try await video.load(.naturalSize)
            row["file_video"] = "\(Int(size.width))x\(Int(size.height))"
            row["file_fps"] = String(format: "%.2f", try await video.load(.nominalFrameRate))
            row["file_transform_angle"] = String(format: "%.0f", atan2(try await video.load(.preferredTransform).b,
                                                                       try await video.load(.preferredTransform).a) * 180 / .pi)
        }
        row["file_audio_tracks"] = String(try await asset.loadTracks(withMediaType: .audio).count)
        return row
    }

    static func asset(_ identifier: String) -> [String: String] {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
            return ["library_asset": "missing"]
        }
        return describe(asset)
    }

    static func latestAsset(_ type: PHAssetMediaType, since date: Date) -> [String: String] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 1
        guard let asset = PHAsset.fetchAssets(with: type, options: options).firstObject else {
            return ["library_asset": "missing"]
        }
        var row = describe(asset)
        row["library_created_after_start"] = String((asset.creationDate ?? .distantPast) >= date.addingTimeInterval(-2))
        return row
    }

    static func describe(_ asset: PHAsset) -> [String: String] {
        ["library_asset": "present",
         "library_pixels": "\(asset.pixelWidth)x\(asset.pixelHeight)",
         "library_duration_s": String(format: "%.3f", asset.duration),
         "library_created": asset.creationDate.map { ISO8601DateFormatter().string(from: $0) } ?? "nil"]
    }
}
#endif
